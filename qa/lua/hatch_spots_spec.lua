-- One hatch-spot cursor per nest (spec 5.8): every clutch of a nest, scouts and
-- composition alike, takes its hatch spots from the nest's own cursor in
-- storage.fed_brood.spots. The spots come from the spawner's spawning_radius and
-- spawning_spacing, a spot is reused only after a full cycle, and each
-- placement is checked with find_non_colliding_position. Cursors of dead nests
-- go, and a save from before the field plays on.
local function equal(v,w,label) assert(v==w,(label or "")..": expected "..tostring(w)..", got "..tostring(v)) end
local function size(t) local n=0 for _ in pairs(t) do n=n+1 end return n end

local brood=require("campaign.brood")
local budget=require("campaign.wave_budget")

local enemy={index=2,get_evolution_factor=function() return 0.5 end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local player_force={index=1,recipes={}}
game={tick=0,forces={enemy=enemy,player=player_force},players={{force=player_force}},print=function() end}
settings={global={["fed-experience"]={value=true},["fed-difficulty"]={value="medium"}}}
defines={command={stop=6,go_to_location=7,compound=8},compound_command={return_last=2},distraction={by_enemy=3}}
prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}

-- The ground: every search is logged; a search finds the point it was given
-- moved by two thousandths of a tile (inside the rim tolerance), so a placement can be told from its spot.
-- The searches for the posts the hatchlings go to (nest_posts, precision .5) are no part of the log.
local searches,blocked,births={},false,{}
local surface={name="nauvis",
  find_non_colliding_position=function(name,center,radius,precision)
    if precision~=.5 then searches[#searches+1]={name=name,x=center.x,y=center.y,radius=radius,precision=precision} end
    if not blocked then return {x=center.x+0.002,y=center.y+0.002} end
  end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=1000+#births,name=args.name,position=args.position,force=args.force}
    u.destroy=function() u.valid=false end
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}

-- A 2.1.28 spawner (radius 2, spacing 1) or a 2.0.77 one (10 and 3).
local next_number=80
local function nest(x,spawning_radius,spacing,edge)
  next_number=next_number+1
  return {valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=x,y=0},
    unit_number=next_number,prototype={spawning_radius=spawning_radius,spawning_spacing=spacing,radius=edge,
      spawn_cooldown={min=360,max=150},
      result_units={{unit="big-biter",spawn_points={{evolution_factor=0.5,weight=1}}}}}}
end

local rules
local function reset()
  storage={fed_director={credits=500,income_tick=0,booked={},recon_credits=20,recon_booked={}}}
  rules=budget.rules{experience=true,difficulty="nightmare",economy={start_credits=500,credit_cap=500}}
  rules.model_missions=true
  rules.scout_minimum=2
  searches,blocked,births={},false,{}
end
local function distance(p,c) return math.sqrt((p.x-c.x)^2+(p.y-c.y)^2) end
local function key(p) return string.format("%.6f,%.6f",p.x,p.y) end
local function from(list,first) -- the searches from the index on, as a list of spots
  local spots={}
  for i=first,#list do spots[#spots+1]=list[i] end
  return spots
end

-- A scout clutch and an assault clutch of one nest take their spots from one
-- cursor: the nest's spots run on across both clutches, never repeating, and the
-- nest has exactly one cursor entry.
do
  reset()
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a),"the scout clutch starts")
  brood.update(600,rules,a)
  equal(#births,2,"two scouts hatched")
  local after_scouts=#searches
  equal(after_scouts,2,"each scout searched once")
  local n,due=brood.start_assault(a,3,600,rules,a.unit_number,nil,100000)
  equal(n,3,"the assault clutch starts")
  brood.update(due,rules,a)
  equal(#births,5,"three more hatched")
  equal(#searches,5,"each hatchling searched once")
  local seen={}
  for _,q in ipairs(searches) do
    assert(not seen[key(q)],"a spot repeated within the first cycle")
    seen[key(q)]=true
  end
  equal(size(storage.fed_brood.spots),1,"one cursor for the nest")
  assert(storage.fed_brood.spots[a.unit_number],"the cursor is kept by the nest's unit number")
end
print("PASS scout and assault clutches of one nest share one cursor")

-- Another nest has its own cursor: its first hatchling takes the first spot of
-- its own area, whatever the first nest has used.
do
  reset()
  local a,b=nest(0,2,1,3.11),nest(100,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  equal(#searches,2,"two spots of the first nest")
  local used=#searches
  assert(brood.start_assault(b,1,600,rules,b.unit_number,nil,100000)==1)
  brood.update(900,rules,a)
  equal(#searches,used+1,"one spot of the second nest")
  local first,mine=searches[1],searches[#searches]
  equal(mine.x-100,first.x,"the second nest starts at the area's first spot (x)")
  equal(mine.y,first.y,"the second nest starts at the area's first spot (y)")
  equal(size(storage.fed_brood.spots),2,"a cursor per nest")
end
print("PASS another nest has its own cursor")

-- The spots come from the spawner's spawning_radius and spawning_spacing: they
-- lie between the area's inner ring and its rim, at least one spacing apart,
-- and the search is given the radius and the spacing.
for _,case in ipairs{{label="2.1.28 spawner",radius=2,spacing=1,edge=3.11},
    {label="2.0.77 spawner",radius=10,spacing=3,edge=3.11}} do
  reset()
  local a=nest(50,case.radius,case.spacing,case.edge)
  blocked=true
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  assert(#searches>=2,case.label..": the blocked hatchery searched")
  for _,q in ipairs(searches) do
    local d=distance(q,a.position)
    assert(d<=case.edge+case.radius+1e-9 and d>=case.edge+case.radius-math.ceil(case.radius/case.spacing-1e-9)*case.spacing
      +case.spacing-1e-9,case.label..": a spot lies in the spawning area, got "..d)
    equal(q.radius,case.radius,case.label..": the search radius")
    equal(q.precision,case.spacing,case.label..": the search precision")
  end
  local nearest=math.huge
  for i=1,#searches do
    for j=i+1,#searches do nearest=math.min(nearest,distance(searches[i],searches[j])) end
  end
  assert(nearest>=case.spacing-1e-9,case.label..": spots a spacing apart, nearest "..nearest)
end
print("PASS the spots come from the spawner's radius and spacing")

-- A spot is reused only after a full cycle. A blocked hatchery searches every
-- spot of its area, each once; its next try starts the cycle again, from the
-- cursor where the cycle ended. The cycle is the area's spot count (R88).
for _,case in ipairs{{radius=2,spacing=1},{radius=10,spacing=3}} do
  reset()
  local a=nest(0,case.radius,case.spacing,3.11)
  blocked=true
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  local cycle=#searches
  assert(cycle>=6,"a cycle holds several spots, got "..cycle)
  local seen={}
  for _,q in ipairs(searches) do
    assert(not seen[key(q)],"a spot repeated inside the cycle")
    seen[key(q)]=true
  end
  brood.update(660,rules,a)
  equal(#searches,2*cycle,"the second try searched a whole cycle again")
  local again=from(searches,cycle+1)
  equal(key(again[1]),key(searches[1]),"the second cycle starts where the first did")
  for i=1,cycle do equal(key(again[i]),key(searches[i]),"the cycle repeats in order") end
end
print("PASS a spot is reused only after a full cycle")

-- Hatching places each unit where find_non_colliding_position puts it, not on
-- the spot itself; a spot with no free ground gets no unit.
do
  reset()
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  equal(#births,2,"hatched")
  for i,u in ipairs(births) do
    equal(u.position.x,searches[i].x+0.002,"unit "..i.." stands where the search found ground")
    equal(u.position.y,searches[i].y+0.002,"unit "..i.." row")
  end
  reset()
  blocked=true
  local b=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,b))
  brood.update(600,rules,b)
  equal(#births,0,"no unit without free ground")
end
print("PASS each placement is the engine's non-colliding position")

-- The store is bounded: cursors of nests that no longer stand are dropped,
-- cursors of living nests stay and keep their place.
do
  reset()
  local list={}
  for i=1,5 do
    list[i]=nest(i*100,2,1,3.11)
    assert(brood.start_assault(list[i],1,0,rules,list[i].unit_number,nil,100000)==1)
  end
  brood.update(300,rules,list[1])
  equal(size(storage.fed_brood.spots),5,"five nests hatched")
  list[2].valid=false;list[4].valid=false
  brood.update(360,rules,list[1])
  equal(size(storage.fed_brood.spots),3,"the dead nests' cursors went")
  for _,i in ipairs{1,3,5} do assert(storage.fed_brood.spots[list[i].unit_number],"a living nest keeps its cursor") end
  local kept=#searches
  assert(brood.start_assault(list[3],1,360,rules,list[3].unit_number,nil,100000)==1)
  brood.update(700,rules,list[1])
  equal(#searches,kept+1,"the living nest hatched on")
  local second,first=searches[#searches],searches[3]
  assert(key({x=second.x-300,y=second.y})~=key({x=first.x-300,y=first.y}),"the living nest's cursor moved on")
end
print("PASS cursors of dead nests are dropped")

-- A 0.20 save counts spots in one number, and an older save has none: both
-- play on with per-nest cursors.
for _,old in ipairs{{label="a 0.20 counter",spots=9},{label="no field",spots=false}} do
  reset()
  storage.fed_brood={research=4,research_tick=0,unlocked={},scout_jobs={},assault_jobs={},stock={},stock_size=0,
    local_count={},born=9,spots=old.spots or nil,spent=0,research_spent=0,failed=0,lost=0}
  brood.migrate()
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a),old.label..": the scout clutch starts")
  brood.update(600,rules,a)
  equal(#births,2,old.label..": hatched")
  equal(size(storage.fed_brood.spots),1,old.label..": the update made the store, with the nest's cursor only")
  assert(storage.fed_brood.spots[a.unit_number],old.label..": the nest has a cursor")
  -- Without a migration the update reads the old shapes just the same.
  reset()
  storage.fed_brood={research=4,research_tick=0,unlocked={},scout_jobs={},assault_jobs={},stock={},stock_size=0,
    local_count={},born=9,spots=old.spots or nil,spent=0,research_spent=0,failed=0,lost=0}
  local b=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,b))
  brood.update(600,rules,b)
  equal(#births,2,old.label..": hatched without a migration")
end
print("PASS a save without cursors plays on")

-- The status counts the scouts the minimum is compared with: living scouts of
-- a living nest and queued scout eggs; other units do not count.
do
  reset()
  equal(brood.status(nil,nil,0,true).scouts,0,"no brood, no scouts")
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a))
  equal(brood.status(nil,nil,0,true).scouts,2,"queued scout eggs count")
  brood.update(600,rules,a)
  equal(brood.status(nil,nil,600,true).scouts,2,"living scouts count")
  equal(brood.status(nil,nil,600).scouts,2,"the full status says the same")
  local b=nest(100,2,1,3.11)
  assert(brood.start_assault(b,2,600,rules,b.unit_number,nil,100000)==2)
  brood.update(1200,rules,a)
  assert(#births>=4,"the assault units hatched")
  equal(brood.status(nil,nil,1000,true).scouts,2,"assault units are no scouts")
  a.valid=false
  equal(brood.status(nil,nil,1000,true).scouts,0,"scouts of a dead nest do not count")
end
print("PASS the status counts the scout stock")

-- A hatchling is placed on whatever it can walk on itself, the game's shallow water too, and never
-- on or behind what bars it.
do
  local walker=require("field.walker")
  local dry,scout=surface.get_tile,"fed-scout-biter-3"
  local walks=prototypes.entity[scout]
  -- The layers of the ground, of the scout, the one row of tiles that has them (nil: all), and the nest's radius.
  local function hatched(kind,layers,mask,column,radius)
    reset()
    prototypes.entity[scout]={collision_mask={layers=mask or {player=true}}}
    surface.get_tile=function(x,y)
      local there=not column or x==column and y==0
      return {name=there and kind or "grass-1",collides_with=function(layer) return there and layers[layer]==true end}
    end
    local a=nest(0,radius or 2,1,3.11)
    assert(brood.ensure_scouts(0,rules,a))
    brood.update(600,rules,a)
    local bars=walker.barred(surface.get_tile(column or 0,0))
    prototypes.entity[scout],surface.get_tile=walks,dry
    for _,u in ipairs(births) do equal(u.name,scout,"the case") end
    return #births,bars
  end
  equal(hatched("water-shallow",{water_tile=true,floor=true}),2,"scouts in shallow water")
  equal(hatched("water",{water_tile=true,player=true}),0,"scouts in deep water")
  local born,bars=hatched("bog",{bog=true},{bog=true})
  assert(born==0 and not bars,"what bars one kind of unit is not told from what bars another")
  -- The first spot lies east of the nest: behind the tile at 4, and with a wider area on the one at 6.
  for _,case in ipairs{{column=4},{column=6,radius=2.95}} do
    equal(hatched("bog",{bog=true},{bog=true},case.column,case.radius),2,"scouts beside the bog")
    for _,u in ipairs(births) do assert(math.floor(u.position.y)~=0 or u.position.x<case.column,"a scout on or behind the bog at "..u.position.x) end
  end
end
print("PASS a hatchling stands on what its own kind walks on")

-- The first post lies clear of the edge of a nest: 7 tiles off at those of the game, farther at a larger one of a mod.
for _,row in ipairs{{3.11,7,8},{3.5,7,8},{8.7,12.2,13},{17,17.5,18.1}} do
  local p=require("campaign.nest_posts").find(nest(0,2,1,row[1]),"big-biter",{},{})
  local off=distance(p,{x=0,y=0})
  assert(off>=row[2] and off<=row[3],"the first post of a nest of "..row[1].." tiles lies "..off.." off")
end

-- Who hatched for an attack waits at a post of its own (nest_posts): 4 tiles from every other of its base, 7 to 20 from
-- its nest, on ground that joins it and in no reach its base knows. A scout stays where it hatched.
do
  reset()
  local posts,units=require("campaign.nest_posts"),require("campaign.brood_units")
  local east,west=nest(8,2,1,3.11),nest(0,2,1,3.11)
  local guns={{position={x=0,y=30},reach=18}}
  local tile=surface.get_tile
  -- Water north of the nests, two tiles wide.
  surface.get_tile=function(_,y) return {name=(y==-10 or y==-11) and "water" or "grass-1",
    collides_with=function() return y==-10 or y==-11 end} end
  assert(brood.ensure_scouts(0,rules,east))
  brood.update(600,rules,east)
  for _,n in ipairs{east,west} do assert(brood.start_assault(n,14,600,rules,1,nil,100000)==14) end
  storage.fed_combat={nests={{id=east.unit_number,nest=east,base=1},{id=west.unit_number,nest=west,base=1}},
    index={[east.unit_number]=1,[west.unit_number]=2},bases={{id=1,anchor={x=4,y=0},book={defenses=guns}}}}
  -- The nests hatch in one update and share one look at the stock.
  local search,shared=posts.find,{}
  posts.find=function(n,name,held,...) shared[held]=true return search(n,name,held,...) end
  brood.update(4300,rules,east)
  posts.find=search
  local held=next(shared)
  assert(held and not next(shared,held),"each nest looks at the stock")
  equal(#births,30,"two clutches and the scouts hatched")
  local taken={}
  for _,u in ipairs(births) do
    local command,record=u.commandable.command,storage.fed_brood.stock[u.unit_number]
    if units.is_scout(u.name) then assert(command.type==defines.command.stop and not record.post,"a scout walks to a post")
    else
      local walk,wait=table.unpack(command.commands)
      local p=assert(record.post,"a hatchling has no post")
      local d=distance(p,record.home.position)
      assert(command.structure_type==defines.compound_command.return_last and walk.destination==p and wait.type==defines.command.stop,
        "it does not wait at its post")
      assert(units.standby(u,command) and units.standby(u,{type=defines.command.compound,commands={wait}}),"it does not count as waiting")
      assert(d>=6.9 and d<=20,"a post "..d.." tiles off")
      assert(p.y>-10,"a post across the water")
      assert(distance(p,guns[1].position)>=18,"a post under a gun")
      for _,q in ipairs(taken) do assert(distance(p,q)>=4,"two posts "..distance(p,q).." tiles apart") end
      taken[#taken+1]=p
    end
  end
  equal(#taken,28,"the posts")
  -- Who waits at its post does not ask the parties, which are read one by one.
  local recruitment=require("field.recruitment")
  local pledged,asked=recruitment.pledged,0
  recruitment.pledged=function(id) asked=asked+1 return pledged(id) end
  brood.update(4330,rules,east)
  recruitment.pledged=pledged
  equal(asked,0,"the waiting animals that asked the parties")
  -- One that is on its way with a wave holds none.
  local gone=births[#births-1]
  local free=storage.fed_brood.stock[gone.unit_number].post
  gone.commandable.parent_group={}
  local other=births[#births]
  storage.fed_brood.stock[other.unit_number].home.surface=surface
  other.surface=surface
  brood.release(other,4360)
  local now=storage.fed_brood.stock[other.unit_number].post
  assert(now and distance(now,free)<4,"the post of one that left stays taken")
  -- One of an older save that waits in a block goes to a post as well. It is asked once.
  other.commandable.parent_group,gone.commandable.parent_group=nil,nil
  local old=storage.fed_brood.stock[other.unit_number]
  units.wait_at_nest(other)
  for asked=0,1 do
    if asked==0 then old.post=false else old.post=nil end
    local find,times=posts.find,0
    posts.find=function(...) times=times+1 return find(...) end
    brood.update(4400,rules,east)
    posts.find=find
    equal(times,asked,"the posts looked for")
  end
  assert(old.post and other.commandable.command.type==defines.command.compound,"it stays in the block")
  -- Two whose groups ended in one step: the search of the second goes on where that of the first ended, and what
  -- they held before is free.
  local find,froms,held=posts.find,{},{}
  for _,u in ipairs{other,gone} do
    u.surface,u.commandable.command=surface,nil
    storage.fed_brood.stock[u.unit_number].home.surface=surface
    held[#held+1]=storage.fed_brood.stock[u.unit_number].post or nil
  end
  posts.find=function(n,name,taken,turrets,from)
    for _,p in ipairs(held) do
      for _,cell in pairs(#froms==0 and taken or {}) do
        for _,q in ipairs(cell) do assert(p~=q,"an animal without an order holds a post") end
      end
    end
    froms[#froms+1]=from or 0
    return find(n,name,taken,turrets,from)
  end
  brood.update(4460,rules,east)
  posts.find=find
  assert(#froms==2 and froms[1]==0 and froms[2]>0,"two that came back look for a post "..table.concat(froms," "))
  -- One that waits for company with its wave has no place in the stock until it is home again.
  local stock,origin=storage.fed_brood,storage.fed_brood.stock[other.unit_number].origin
  local size,here=stock.stock_size,stock.local_count[origin]
  brood.make_room{other}
  brood.make_room{other}
  assert(stock.stock_size==size-1 and stock.local_count[origin]==here-1,"it keeps its place, or gives two")
  brood.release(other,4520)
  brood.release(other,4520)
  assert(stock.stock_size==size and stock.local_count[origin]==here,"it does not take its place again, or takes two")
  -- Without room it waits where it stands.
  assert(not posts.find(west,"big-biter",{},{{position={x=0,y=0},reach=60}}),"a post in the reach of a gun")
  -- Where many nests stand in one place the posts lie closer, and still where the nest finds its animals. A block it
  -- is not: no more than 12 within 6 tiles.
  local grid,all={},{}
  for x=0,3 do
    for y=0,3 do
      local n,from=nest(10*x,2,1,3.11),nil
      n.position.y=100+10*y
      for _=1,16 do
        local p
        p,from=posts.find(n,"big-biter",grid,{},from)
        if p then
          assert(distance(p,n.position)<=20,"a post out of the nest's sight")
          posts.take(grid,p)
          all[#all+1]=p
        end
      end
    end
  end
  assert(#all>=250,"posts for "..#all.." of 256")
  for _,p in ipairs(all) do
    local near=0
    for _,q in ipairs(all) do if distance(p,q)<=6 then near=near+1 end end
    assert(near<=12,near.." in a block")
  end
  surface.get_tile=tile
end
print("PASS a clutch waits spread out at its nests")
