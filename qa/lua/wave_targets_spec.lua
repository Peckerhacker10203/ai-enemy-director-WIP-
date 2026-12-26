-- The default order (spec 5.2.3): a wave goes at the weakest sector its base
-- has witnessed, or marches the pollution trail when it has no witnessed
-- target. Also: a wave marked in every slot still gets its full poll check.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,finished=4}
defines.compound_command={return_last=2}
defines.entity_status.no_ammo=2
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
-- Waves read the evolution for their target size.
f.enemy.get_evolution_factor=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={['fed-turret-priors']=f.priors}

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function gap(a,b) return math.abs((a-b+180)%360-180) end
local function heading(from,to) return math.deg(math.atan2(to.y-from.y,to.x-from.x))%360 end

-- The map: pollution, water and generated chunks are set per case. Every
-- pollution read away from the probing member is a probe; probes are logged.
local pollution=function(p) return 0 end
local water=function(p) return false end
local probes={}
f.map.get_pollution=function(p)
  probes[#probes+1]={x=p.x,y=p.y}
  return pollution(p)
end
f.map.entity_prototype_collides=function(_,p) return water(p) end

local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local engagements=require('field.engagements')
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- A vanilla group of small biters, who see 36 tiles, or of another kind with the given vision; its commands are logged.
local next_group=700
local function vanilla(x,y,count,vision)
  next_group=next_group+1
  local members={}
  for i=1,count or 3 do
    local u=f.entity('unit',vision and vision~=36 and 'big-biter' or 'small-biter',x,y,f.enemy)
    u.prototype={vision_distance=vision or 36,speed=.2,attack_parameters={range=1,cooldown=0},collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    members[i]=u
  end
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) g.command=c g.log[#g.log+1]=c end
  g.destroy=function() g.valid=false end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function move(g,p)
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
end
-- The group is adopted and sets out at once (mass: wave_cycle_spec).
local function gathered(g,tick) return f.sets_out(waves,g,tick) end
-- The group walked its leg and reports success. Both engines end the walk once
-- the centre is the radius and 1.4 times the root of the number of members
-- from the destination.
local function short(g) return g.command.radius+1.4*math.sqrt(#g.members) end
local function arrive(g,tick)
  local command=g.command
  local from,to=g.position,command.destination
  local d=dist(from,to)
  local left=math.min(d,short(g))
  move(g,{x=to.x+(from.x-to.x)*left/d,y=to.y+(from.y-to.y)*left/d})
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
  assert(not g.valid or g.command,'a completion left the wave without an order')
  return command
end
local function card(id,x,y,seen,rank)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen,purpose_rank=rank or 1}
end
-- Pollution rising eastward by more than the 1 % a leg must gain.
local function rising(p) return math.exp(p.x/16) end
local function gun(id,x,y,reach) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=reach or 10,seen=1} end
local function reset_book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points=cards,defenses or {},{},nil
end

-- A wave that a member event marks in every slot still gets its full check
-- within ceil(n/4) slots: marked waves stay in the round-robin.
do
  local observed={}
  local observe=notes.observe
  notes.observe=function(_,wave) observed[wave.id]=true return {} end
  local list={}
  for i=1,8 do list[i]=wave_registry.register(vanilla(2000+i*10,0,1),nil,0) end
  local marked=list[1].id
  for slot=1,math.ceil(8/4) do
    wave_registry.state().marked[marked]=true
    waves.poll(15*slot,{})
  end
  notes.observe=observe
  assert(observed[marked],'a wave marked in every slot never got its full check')
  for _,wave in ipairs(list) do assert(observed[wave.id],'a wave was not checked within ceil(n/4) slots') end
  wave_steps.dissolve_all('disabled')
end
print('PASS a wave marked in every slot gets its full check within ceil(n/4) slots')

local targets=require('campaign.wave_targets')
-- The wave rules the runtime hands the default order (waves.on_gathered).
local function rules()
  local budget=require('campaign.wave_budget')
  return budget.wave_rules(storage.fed_director,budget.rules(require('campaign.map_rules').get()),game.tick)
end

local function sector_score(sector,tick)
  for _,t in ipairs(targets.candidates(s,base.id,tick)) do
    if t.sector==sector then return t.score end
  end
end
-- Cards older than 36,000 ticks are ignored. The lowest sector score wins:
-- 1 seen turret beats 3; 6 recent deaths in the 1-turret sector (score
-- 1 + 0.5 x 6 = 4) flip the choice; a filed weak point subtracts 2. The turrets stand at
-- the cards, so no way leads round them.
do
  local east,south,north=card(1,100,0,30000),card(2,0,100,30000),card(3,0,-100,0,5)
  reset_book({east,south,north},{gun(11,95,5),gun(12,100,5),gun(13,105,5),gun(14,5,100)})
  local wave={base=base.id,group={position={x=0,y=0}}}
  assert(targets.choose(s,wave,36000,rules()).card==north,'a card seen 36,000 ticks ago was not current')
  local target=targets.choose(s,wave,36001,rules())
  assert(target.kind=='sector' and target.card==south and target.score==1 and target.seen_turrets==1,
    'the 1-turret sector did not beat the 3-turret sector')
  assert(target.sector==contacts.sector(south.position) and target.goal.x==0 and target.goal.y==100 and target.deaths==0)
  assert(sector_score(contacts.sector(east.position),36001)==3)
  assert(sector_score(contacts.sector(north.position),36001)==nil,'a sector of stale cards scored')
  deaths.record(s,base.id,target.sector,'physical',6,36001)
  target=targets.choose(s,wave,36001,rules())
  assert(target.card==east and target.score==3,'six recent deaths did not flip the choice')
  local list=targets.candidates(s,base.id,36001)
  assert(#list==2 and list[2].card==south and list[2].score==4 and list[2].deaths==6 and list[2].seen_turrets==1)
  -- A weak point leads to the east card only while the book holds it.
  east.weak_point={id='70,0',position={x=70,y=0},seen=5}
  assert(sector_score(contacts.sector(east.position),36001)==3,'a weak point the book lacks counted')
  base.book.weak_points={{id='70,0',position={x=70,y=0},span=30,seen=5}}
  assert(sector_score(contacts.sector(east.position),36001)==1,'a filed weak point did not subtract 2')
  -- Destroyed turrets no longer count.
  base.book.defenses[4].destroyed=20
  assert(sector_score(contacts.sector(south.position),36001)==3)
  -- Nor does a turret whose spot a scout saw empty.
  base.book.defenses[1].unconfirmed=20
  assert(sector_score(contacts.sector(east.position),36001)==0,'an unconfirmed turret counted as standing')
end
print('PASS the weakest witnessed sector wins: turrets, recent deaths, weak points, 36,000-tick cards')

-- Ties go to the higher purpose rank, then the nearer goal, then the lower
-- card id. A sector is represented by its best card by the same order.
do
  local wave={base=base.id,group={position={x=0,y=0}}}
  reset_book({card(21,100,0,10,2),card(22,0,100,10,3)})
  assert(targets.choose(s,wave,20,rules()).card.id==22,'the higher purpose rank did not win the tie')
  reset_book({card(23,0,100,10,3),card(24,0,-50,10,3)})
  assert(targets.choose(s,wave,20,rules()).card.id==24,'the nearer goal did not win the tie')
  reset_book({card(26,-50,0,10,3),card(25,0,-50,10,3)})
  assert(targets.choose(s,wave,20,rules()).card.id==25,'the lower card id did not win the tie')
  reset_book({card(27,100,1,10,1),card(28,101,2,10,4),card(29,102,3,10,4)})
  local list=targets.candidates(s,base.id,20)
  assert(#list==1 and list[1].card.id==28,'a sector was not represented by its best card')
end
print('PASS ties go to purpose rank, then the nearer goal, then the lower card id')

-- A belt behind a gun comes after every sector with something better, however many guns stand there, but before a
-- decoy. In the open it keeps its place, and a wave that knows nothing else goes for it. A hit building whose worth
-- nobody saw is no belt.
do
  local belt,lab,decoy=card(51,100,0,10,0),card(52,0,100,10,1),card(53,0,-200,10,3)
  local east,south={gun(11,95,5)},{gun(14,5,100),gun(15,0,95),gun(16,-5,100)}
  local function order_of()
    local ids={}
    for i,t in ipairs(targets.candidates(s,base.id,20)) do ids[i]=t.card.id end
    return table.concat(ids,' ')
  end
  reset_book({belt,lab},{east[1],south[1],south[2],south[3]})
  assert(order_of()=='52 51','a belt behind one gun goes before a building behind three: '..order_of())
  base.book.defenses=south
  assert(order_of()=='51 52','a belt in the open lost its place: '..order_of())
  base.book.defenses={east[1],south[1],south[2],south[3]}
  belt.purpose_rank=nil
  assert(order_of()=='51 52','a building that was only hit counts as a belt: '..order_of())
  belt.purpose_rank=0
  decoy.guns=0
  reset_book({belt,decoy},east)
  base.book.lures={{position={x=0,y=-200},seen=10}}
  assert(order_of()=='51 53','a belt comes after a decoy: '..order_of())
  base.book.lures=nil
  reset_book({belt},east)
  assert(order_of()=='51','a wave that knows only a belt has no target')
end
print('PASS a belt behind guns comes after every better sector')

-- Heavy losses at every sector: a wave still goes, at the least-bad one.
do
  local east,south=card(1,100,0,10),card(2,0,100,10)
  reset_book({east,south},{gun(11,95,5),gun(12,100,5),gun(13,105,5),gun(14,5,100)})
  deaths.record(s,base.id,contacts.sector(east.position),'physical',8,20)
  deaths.record(s,base.id,contacts.sector(south.position),'physical',6,20)
  assert(targets.choose(s,{base=base.id,group={position={x=0,y=0}}},20,rules()).card==south,'a wave does not go at the least-bad sector')
end
print('PASS with heavy losses everywhere a wave goes at the least-bad sector')

-- A card that stands alone and unguarded near a lure (5.7.6) comes after every
-- other target, whatever its sector scores: it is a wave's target only when
-- nothing else is left. It does not stand for its sector while another card of
-- it does.
do
  local decoy,east=card(41,0,-100,10,9),card(42,100,0,10)
  decoy.guns,east.guns=0,2
  reset_book({decoy,east},{gun(11,40,5),gun(12,60,5),gun(13,80,5)})
  local wave={base=base.id,slots=34,group={position={x=0,y=0}}}
  assert(targets.choose(s,wave,20,rules()).card==decoy,'the lone card was not the best target before its lure')
  base.book.lures={{position={x=10,y=-110},seen=5}}
  local list=targets.candidates(s,base.id,20,wave.slots)
  assert(list[1].card==east and not list[1].last and list[2].card==decoy and list[2].last=='lured','a lured card was not ranked last')
  deaths.record(s,base.id,contacts.sector(east.position),'physical',8,20)
  assert(targets.choose(s,wave,20,rules()).card==east,'a lured card beat a sector with many deaths')
  base.book.cards={decoy}
  assert(targets.choose(s,wave,20,rules()).card==decoy,'a base with nothing else left had no target')
  -- A lure older than 36,000 ticks is forgotten.
  base.book.cards={decoy,east}
  decoy.seen,east.seen=36000,36000
  assert(targets.candidates(s,base.id,36006,wave.slots)[1].card==decoy,'a forgotten lure still counted')
  -- Two cards of one sector, too far apart to stand together.
  local lone,plain=card(44,65,-65,10,9),card(45,94,-94,10,1)
  lone.guns,plain.guns=0,1
  assert(contacts.sector(lone.position)==contacts.sector(plain.position))
  reset_book({lone,plain})
  base.book.lures={{position={x=60,y=-60},seen=5}}
  assert(targets.candidates(s,base.id,20)[1].card==plain,'a lured card stood for its sector')
  base.book.lures=nil
end
print('PASS a lured card is the target of a wave only when nothing else is left')

-- Adopted with a witnessed target: the first order, in the adoption tick, is
-- the walk to the target's staging point (go_to, radius 8, by_damage); with
-- no seen turret that is 40 tiles before the card.
do
  local target=card(31,0,100,90)
  reset_book({target})
  local g=vanilla(5,0,3)
  local wave=gathered(g,100)
  local c=g.command
  assert(wave and wave.phase=='staging' and wave.target.card==target,'the wave did not stage for its target')
  assert(c.type==defines.command.go_to_location and c.destination.x==0 and c.destination.y==60 and c.radius==8
    and c.distraction==defines.distraction.by_damage,'the first order is not the walk to the staging point')
  -- With another wave on its way to it the wave holds there.
  f.awaited(12)
  arrive(g,200)
  f.awaited()
  assert(wave.phase=='holding' and g.command.type==defines.command.stop)
  wave_steps.dissolve_all('disabled')
end
print('PASS a wave with a witnessed target walks to its staging point from the adoption tick')

-- No witnessed target: the wave marches the pollution trail. Its observing
-- member reads pollution only inside its own sight: vision 30 gives 30-tile
-- probes and legs, vision 36 gives the 32-tile scout legs. Every probe after
-- the first leg lies within 90 degrees of the mean heading; each leg is a
-- go_to (radius 8, by_damage) given in the completion event.
do
  for _,case in ipairs{{vision=30,leg=30},{vision=36,leg=32}} do
    reset_book({})
    pollution=rising
    local g=vanilla(300,0,3,case.vision)
    probes={}
    local wave=gathered(g,10)
    assert(wave.target.kind=='trail' and wave.march,'a wave without cards did not march the trail')
    local start=g.members[1].position
    local c=g.command
    assert(c.type==defines.command.go_to_location and c.radius==8 and c.distraction==defines.distraction.by_damage)
    assert(math.abs(dist(start,c.destination)-case.leg-short(g))<1e-6 and math.abs(c.destination.y)<1e-6,'the first leg is wrong')
    for _,p in ipairs(probes) do
      assert(dist(p,start)<1e-6 or dist(p,start)<=case.vision+1e-6,'a probe lay outside the prober\'s sight')
    end
    for leg=2,4 do
      probes={}
      arrive(g,10+leg*100)
      local from=g.position
      assert(math.abs(dist(start,from)-case.leg*(leg-1))<1e-6,'leg '..(leg-1)..' did not bring the wave to its end')
      local mean=heading(start,from)
      for _,p in ipairs(probes) do
        if dist(p,from)>1e-6 then
          assert(math.abs(dist(p,from)-case.leg)<1e-6,'a probe was not one leg out')
          assert(gap(heading(from,p),mean)<=90+1e-6,'a probe lay more than 90 degrees off the mean heading')
        end
      end
      assert(math.abs(dist(from,g.command.destination)-case.leg-short(g))<1e-6,'leg '..leg..' has the wrong length')
    end
    wave_steps.dissolve_all('disabled')
  end
end
print('PASS the trail march probes inside the prober\'s sight, one leg out, within 90 degrees of the mean')

-- A wave of 200 comes to the end of its leg too. Where the ground past it is
-- no place for the largest member, or not generated, the order goes to the
-- nearest spot before it that is, at the least to the end of the leg.
do
  for _,case in ipairs{{past=90,to=32+8+1.4*math.sqrt(200)},{past=50,to=50},{past=10,to=32},{past=42,to=42,chunks=true}} do
    reset_book({})
    pollution=rising
    local find=f.map.find_non_colliding_position
    f.map.find_non_colliding_position=function(name,p,radius,precision)
      if p.x>310+case.past+1e-6 and not case.chunks then return end
      return find(name,p,radius,precision)
    end
    -- The chunk from x=352 on is not generated; the search finds a place there.
    if case.chunks then f.map.is_chunk_generated=function(c) return c.x<11 end end
    local g=vanilla(310,0,200,36)
    gathered(g,10)
    local to=g.command.destination.x-310
    assert(to<=case.to+1e-6 and to>case.to-8 and to>=32-1e-6,'ground up to '..case.past..' gave a walk of '..to)
    f.map.find_non_colliding_position=find
    f.map.is_chunk_generated=function() return true end
    wave_steps.dissolve_all('disabled')
  end
end
print('PASS a large wave walks its whole leg, as far as the ground carries it')

-- A turret a member sees joins the march's caution: the next leg keeps reach
-- + 8 from it.
local function place_gun(x,y)
  local t=f.entity('ammo-turret','gun-turret',x,y,f.player)
  t.prototype={is_building=true,attack_parameters={range=18}}
  return t
end
do
  reset_book({})
  pollution=rising
  local g=vanilla(500,0,3,36)
  gathered(g,10)
  local turret=place_gun(562,0)
  arrive(g,100)
  local wave=wave_registry.state().records[g.unique_id]
  local seen=wave.notes.defenses[1]
  assert(seen and seen.reach,'the wave did not see the turret')
  local p=g.command.destination
  assert(dist(p,turret.position)>=seen.reach+8-1e-6,'the leg came within reach + 8 of a seen turret')
  turret.valid=false
  wave_steps.dissolve_all('disabled')
end
print('PASS a trail leg keeps reach + 8 from every turret the wave has seen')

-- So does the first one from those its base knows, while the base holds no building: after a
-- scout that saw the line and nothing behind it. A gap of the base near the heading comes
-- first, the places where its scouts stopped are none for a wave, and a turret whose spot the
-- wave finds empty is in the way no more.
do
  pollution=rising
  local function first_leg(prepare)
    reset_book({},{gun(1,40,0,18)})
    prepare()
    local g=vanilla(6,0,3,36)
    local wave=gathered(g,10)
    assert(wave.march,'the wave does not march')
    return g.command.destination,wave,g
  end
  local p,wave,g=first_leg(function() end)
  assert(dist(p,{x=40,y=0})>=18+8-1e-6,'the march leads into a reach its base knows')
  assert(#wave.march.trail.turrets==1 and wave.march.trail.turrets[1].seeded)
  notes.of(wave).gone={[1]=90}
  move(g,p)
  g.command.destination={x=p.x,y=p.y+.01}
  arrive(g,100)
  assert(#wave.march.trail.turrets==0,'the march goes round a turret that is gone')
  wave_steps.dissolve_all('disabled')
  local straight=first_leg(function() base.book.defenses={} end)
  wave_steps.dissolve_all('disabled')
  p=first_leg(function() base.book.defenses,base.book.weak_points={},{{id='90,60',position={x=90,y=60},span=30,seen=5}} end)
  assert(math.abs(straight.y)<1e-6 and heading({x=6,y=0},p)>25 and heading({x=6,y=0},p)<45,'the march does not head for the gap')
  wave_steps.dissolve_all('disabled')
  p=first_leg(function() base.book.defenses,base.book.stops={},{{position={x=90,y=60},dir={x=1,y=0},side=1,seen=5}} end)
  assert(math.abs(p.y)<1e-6 and #base.book.stops==1,'the march took the place where a scout goes on')
  base.book.stops=nil
  wave_steps.dissolve_all('disabled')
end
print('PASS a march knows the turrets and gaps of its base')

-- The weakest place of a line: the turret with the least fire on the way to it, its own
-- included, of two alike the nearer one, then the lower unit number.
do
  reset_book({})
  local function weakest(list) base.book.defenses=list return targets.weakest(s,base.id,list,100) end
  local pair={gun(1,60,0,18),gun(2,60,10,18),gun(3,0,90,18)}
  assert(weakest(pair).id==3,'the wave goes where two turrets fire')
  assert(weakest{gun(4,0,90,18),gun(5,0,-60,18)}.id==5,'the farther of two alike')
  assert(weakest{gun(7,0,60,18),gun(6,0,-60,18)}.id==6,'the higher number of two alike')
  -- Beyond the 48 nearest it looks at none.
  local many={}
  for i=1,48 do many[i]=gun(i,60,i%2,18) end
  many[49]=gun(49,0,300,18)
  assert(weakest(many).id~=49,'the whole book was weighed')
  table.remove(many,48)
  assert(weakest(many).id==49,'the 48th was not weighed')
  assert(not weakest{} and not targets.weakest(s,99999,{gun(1,0,60)},100),'a place without a turret or a base')
  reset_book({})
end
print('PASS a wave without a known building goes at the weakest place of the known line')

-- The first player building a member sees becomes the target: a wave
-- without a base, which has no line to stage on, attacks it like a lead, and
-- its loss would be filed in that sector.
do
  reset_book({})
  pollution=rising
  local sent=require('field.funnel').status().waves_dispatched
  local g=vanilla(400,0,3,36)
  local wave=gathered(g,10)
  local factory=f.entity('assembling-machine','assembling-machine-1',450,0,f.player)
  factory.prototype={is_building=true}
  arrive(g,100)
  local c=g.command
  assert(wave.march==nil and wave.target.kind=='trail' and wave.target.card.id==factory.unit_number,
    'the building the wave saw did not become its target')
  assert(wave.target.sector==contacts.sector(factory.position) and wave.dispatch_slots==3)
  assert(c.type==defines.command.attack_area and c.destination.x==450 and c.radius==16)
  assert(require('field.funnel').status().waves_dispatched==sent+1,'the trail wave was not counted dispatched once')
  factory.valid=false
  wave_steps.dissolve_all('disabled')
end
print('PASS the first building a member sees becomes the wave\'s target')

-- The turrets such a wave saw on its march are in its own notes alone: its
-- base has no sighting yet. Its staging point still keeps reach + 12 from them.
do
  reset_book({})
  pollution=rising
  local g=vanilla(6,0,3,36)
  local wave=gathered(g,10)
  assert(wave.base==base.id and wave.march,'the wave did not march from its base')
  local factory=f.entity('assembling-machine','assembling-machine-1',60,0,f.player)
  factory.prototype={is_building=true}
  local guard=place_gun(62,10)
  arrive(g,100)
  local c=g.command
  assert(wave.phase=='staging' and wave.target.card.id==factory.unit_number,'the wave did not stage for the building it saw')
  assert(#base.book.defenses==0 and #wave.notes.defenses==1,'the turret is not in the notes of the wave alone')
  assert(dist(c.destination,guard.position)>=wave.notes.defenses[1].reach+12,'the wave staged under a turret it had seen')
  factory.valid,guard.valid=false,false
  wave_steps.dissolve_all('disabled')
end
print('PASS a wave stages clear of the turrets it saw on its march')

-- A building a member sees that may be a decoy (5.7.6) becomes the target
-- only while the base has nothing better: its own sighting of another
-- building, then a target of the base go first.
do
  for _,case in ipairs{'nothing else','a card of the base','another lure','seen too'} do
    reset_book({})
    pollution=rising
    local g=vanilla(6,0,3,36)
    local wave=gathered(g,10)
    assert(wave.march and wave.base==base.id,'the wave does not march for its base')
    local decoy=f.entity('assembling-machine','assembling-machine-1',60,0,f.player)
    decoy.prototype={is_building=true}
    base.book.lures={{position={x=60,y=0},seen=5}}
    local expected,other=decoy.unit_number
    if case=='a card of the base' then base.book.cards,expected={card(1,0,100,50)},1
    elseif case=='another lure' then
      base.book.cards={card(1,0,100,50)}
      base.book.cards[1].guns=0
      base.book.lures[2]={position={x=0,y=100},seen=5}
    elseif case=='seen too' then
      other=f.entity('lab','lab',38,28,f.player)
      other.prototype={is_building=true}
      base.book.cards,expected={card(1,0,100,50)},other.unit_number
    end
    arrive(g,100)
    assert(wave.target.card and wave.target.card.id==expected,case..': the march chose '..tostring(wave.target.card and wave.target.card.id))
    decoy.valid=false
    if other then other.valid=false end
    base.book.lures=nil
    wave_steps.dissolve_all('disabled')
  end
end
print('PASS a march takes a building near a lure only when its base has nothing better')

-- A march that ends with turrets in its notes attacks the weakest of them
-- (ruling N-1): the shortest time to kill, its health as seen, ties to the
-- lower unit number. It stages for it like for any target. Its notes alone
-- hold them, and one that fell no longer counts.
do
  prototypes.entity['medium-biter']={collision_mask={layers={player=true}}}
  prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 400 end,
    attack_parameters={cooldown=6,range=18,ammo_type={action={{action_delivery={{type='instant',
      target_effects={{type='damage',damage={amount=5,type='physical'}}}}}}}}}}
  local function marching(x,y)
    reset_book({})
    pollution=rising
    local g=vanilla(x,y,3,36)
    for _,u in ipairs(g.members) do
      u.name='medium-biter'
      u.prototype.attack_parameters={cooldown=35,range=1,ammo_type={action={{action_delivery={{type='instant',
        target_effects={{type='damage',damage={amount=15,type='physical'}}}}}}}}}
    end
    local wave=gathered(g,10)
    assert(wave.march,'the wave does not march')
    return wave,g
  end
  for _,how in ipairs{'deadline','no leg'} do
    local wave,g=marching(6,0)
    local first,weak=place_gun(50,22),place_gun(52,-22)
    weak.health=40
    -- The turrets leave no leg between them that keeps reach + 8.
    arrive(g,how=='deadline' and wave.march.deadline or 100)
    local c=g.command
    assert(wave.phase=='staging' and not wave.march and c.type==defines.command.go_to_location,how..': the wave did not stage')
    assert(wave.target.kind=='trail' and not wave.target.card and wave.target.goal.x==52 and wave.target.goal.y==-22
      and wave.target.sector==contacts.sector(weak.position),how..': the weakest turret is not the target')
    for _,d in ipairs(wave.notes.defenses) do
      assert(dist(c.destination,d.position)>=d.reach+12,how..': the wave stages under a turret')
    end
    -- It suppresses what covers its way and strikes at the turret's place.
    arrive(g,3000)
    local strike
    for _,step in ipairs(wave.steps) do
      for _,row in ipairs(step.commands or {step}) do
        if row.type=='attack_area' then strike=strike or row end
      end
    end
    assert(wave.phase=='dispatched' and strike.destination.x==52 and strike.destination.y==-22,how..': the wave did not attack the turret')
    first.valid,weak.valid=false,false
    wave_steps.dissolve_all('disabled')
  end
  -- A turret the wave saw fall is none to attack.
  local wave,g=marching(6,0)
  local fallen=place_gun(38,32)
  arrive(g,100)
  assert(#wave.notes.defenses==1)
  wave.notes.defenses[1].destroyed=120
  fallen.valid=false
  arrive(g,wave.march.deadline)
  assert(wave.phase=='home','a wave attacked a turret it saw fall')
  wave_steps.dissolve_all('disabled')
  -- One that saw none goes at the line its base knows, and not at a turret somebody saw gone.
  for _,gone in ipairs{false,true} do
    wave,g=marching(6,0)
    arrive(g,100)
    base.book.defenses={gun(1,0,200)}
    base.book.defenses[1].unconfirmed=gone and 50 or nil
    arrive(g,wave.march.deadline)
    if gone then assert(wave.phase=='home','a wave attacked a turret a scout found gone')
    else
      assert(wave.phase=='staging' and wave.target.kind=='trail' and not wave.target.card and wave.target.goal.y==200,
        'a wave went home although its base knows where the line stands')
    end
    wave_steps.dissolve_all('disabled')
  end
  -- A wave whose card left the book and that finds no first leg of a march.
  reset_book({card(1,0,100,0)})
  g=vanilla(6,0,3,36)
  wave=gathered(g,10)
  fallen=place_gun(20,110)
  base.book.cards={}
  move(g,{x=0,y=90})
  waves.poll(150,{})
  water=function(p) return dist(p,g.position)>2 end
  arrive(g,200)
  assert(wave.phase=='staging' and wave.target.goal.x==20 and wave.target.goal.y==110,
    'a wave that could not start its march did not attack the turret it saw')
  water=function() return false end
  fallen.valid=false
  wave_steps.dissolve_all('disabled')
  -- A building comes first.
  wave,g=marching(6,0)
  local turret=place_gun(50,22)
  local factory=f.entity('assembling-machine','assembling-machine-1',60,0,f.player)
  factory.prototype={is_building=true}
  arrive(g,wave.march.deadline)
  assert(wave.target.card and wave.target.card.id==factory.unit_number,'a turret went before a building')
  factory.valid,turret.valid=false,false
  wave_steps.dissolve_all('disabled')
  -- A gun without ammunition fires at nobody: the wave goes at it where it saw no other, and at one that fires first.
  for _,loaded in ipairs{false,true} do
    wave,g=marching(6,0)
    local empty,other=place_gun(50,22),place_gun(52,-22)
    empty.status,other.valid=defines.entity_status.no_ammo,loaded
    arrive(g,wave.march.deadline)
    assert(wave.phase=='staging' and wave.target.goal.y==(loaded and -22 or 22),
      'a wave that saw an empty gun'..(loaded and ' and a loaded one' or '')..' is '..wave.phase)
    empty.valid,other.valid=false,false
    wave_steps.dissolve_all('disabled')
  end
  -- A leg that fails for good ends the march as well: at the weakest turret the
  -- wave saw, at a building first, and without either at home.
  for _,seen in ipairs{'turrets','building','nothing'} do
    wave,g=marching(6,0)
    local first,weak=place_gun(50,22),place_gun(52,-22)
    weak.health=40
    factory=f.entity('assembling-machine','assembling-machine-1',60,0,f.player)
    factory.prototype={is_building=true}
    if seen~='building' then factory.valid=false end
    if seen=='nothing' then first.valid,weak.valid=false,false end
    move(g,{x=30,y=0})
    waves.poll(60,{})
    for i=1,3 do
      local at=100+i*120
      game.tick,g.command=at,nil
      waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.fail,tick=at}
      -- After its first failure it stands in a new group.
      g=wave.group
      if i<3 then
        assert(wave.march and wave.phase=='dispatched','the march ended before its leg was given twice again')
        -- Before the guns the first try comes at once.
        if g.command.type==defines.command.stop then
          g.command=nil
          waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=at+60}
        end
      end
    end
    assert(not wave.march,seen..': the march goes on')
    if seen=='nothing' then assert(wave.phase=='home','the wave did not turn home')
    else
      assert(wave.phase=='staging' and g.command.type==defines.command.go_to_location,seen..': the wave did not stage: '..wave.phase)
      if seen=='building' then assert(wave.target.card and wave.target.card.id==factory.unit_number,'a turret went before a building')
      else assert(wave.target.goal.x==52 and wave.target.goal.y==-22,'the weakest turret is not the target') end
    end
    first.valid,weak.valid,factory.valid=false,false,false
    wave_steps.dissolve_all('disabled')
  end
  -- Without a base there is no line to stage on: the wave attacks at once.
  wave,g=marching(400,0)
  turret=place_gun(440,20)
  arrive(g,wave.march.deadline)
  local c=g.command
  assert(not wave.base and c.type==defines.command.attack_area and c.destination.x==440 and c.destination.y==20,
    'a wave without a base did not attack the turret it saw')
  turret.valid=false
  wave_steps.dissolve_all('disabled')
end
print('PASS a march that ends at seen turrets attacks the weakest of them')

-- No gain: two legs without rising pollution end the trail and the wave walks
-- home. Twelve legs are the most a march walks out, and the mission deadline
-- ends it too.
do
  reset_book({})
  pollution=function() return 10 end
  local g=vanilla(6,0,3,36)
  local wave=gathered(g,10)
  assert(wave.march,'a flat field gave no first leg')
  arrive(g,100)
  assert(wave.march and wave.phase=='dispatched','the first flat leg ended the march')
  arrive(g,200)
  assert(wave.march==nil and wave.phase=='home' and g.command.type==defines.command.go_to_location,
    'two legs without a gain did not turn the wave home')
  wave_steps.dissolve_all('disabled')

  pollution=rising
  g=vanilla(300,0,3,36)
  wave=gathered(g,10)
  for leg=2,12 do arrive(g,leg*100) end
  assert(wave.march and wave.march.trail.out==12,'the march did not walk twelve legs')
  arrive(g,1300)
  assert(wave.march==nil and not g.valid,'the thirteenth leg was planned')
  -- Without a base the way home is out of reach: dissolved in place.

  g=vanilla(300,-200,3,36)
  wave=gathered(g,10)
  arrive(g,wave.march.deadline)
  assert(wave.march==nil and not g.valid,'the mission deadline did not end the march')
end
print('PASS no gain, twelve legs or the deadline end the march, and the wave turns home')

-- Trail at water (Review Focus 3): every probe on water or ungenerated gives
-- no leg; the wave turns home and is never ordered onto water.
do
  reset_book({})
  pollution=rising
  local function onto_water(g)
    for _,c in ipairs(g.log) do
      if c.destination then assert(not water(c.destination),'the wave was ordered onto water') end
    end
  end
  -- Water all around the gathering point: no first leg.
  water=function(p) return dist(p,{x=8,y=0})>2 and dist(p,home.position)>14 end
  local g=vanilla(8,0,3,36)
  local wave=gathered(g,10)
  assert(wave.march==nil and wave.phase=='home' and g.command.type==defines.command.go_to_location,
    'a wave at water did not turn home')
  onto_water(g)
  wave_steps.dissolve_all('disabled')
  -- No chunk generated around it after the first leg: the wave turns home.
  water=function() return false end
  g=vanilla(10,0,3,36)
  wave=gathered(g,10)
  f.map.is_chunk_generated=function() return false end
  arrive(g,100)
  assert(wave.march==nil and wave.phase=='home','a wave at ungenerated ground did not turn home')
  f.map.is_chunk_generated=function() return true end
  -- Water reached mid-march: only the shore behind it is land.
  g=vanilla(12,0,3,36)
  wave=gathered(g,10)
  local first=g.command.destination
  water=function(p) return dist(p,first)>2 and dist(p,home.position)>14 end
  arrive(g,100)
  assert(wave.march==nil and wave.phase=='home','a wave at water mid-march did not turn home')
  onto_water(g)
  water=function() return false end
  wave_steps.dissolve_all('disabled')
end
print('PASS a trail at water turns home and is never ordered onto water')

-- The score counts the turrets on the way round where fewer fire there: with a line of gun
-- pairs that ends at 72 a card deep behind its open end is guarded by nothing, and goes
-- before one whose own place a turret covers. A line that ends nowhere near counts as ever.
do
  local function wall(from,to)
    local list={}
    for y=from,to,16 do
      list[#list+1]=gun(3000+#list,300,y,18)
      list[#list+1]=gun(3000+#list,302,y,18)
    end
    return list
  end
  local open,covered=card(81,400,60,0),card(82,316,0,0)
  covered.purpose_rank=9
  local function scores(defenses)
    reset_book({open,covered},defenses)
    local by,list={},targets.candidates(s,base.id,10)
    for _,t in ipairs(list) do by[t.card.id]=t end
    return by[81].score,by[82].score,list[1].card.id
  end
  local deep,close,first=scores(wall(-200,72))
  assert(deep==0 and close>0 and first==81,'the cards score '..deep..' and '..close..', first '..first)
  deep,close=scores(wall(-900,900))
  assert(deep==4 and close>=4,'a closed line counts '..deep)
  -- What died there weighs on as before.
  deaths.record(s,base.id,contacts.sector(open.position),'physical',6,10)
  assert((scores(wall(-200,72)))==0,'the book was not reset')
  reset_book({open,covered},wall(-200,72))
  deaths.record(s,base.id,contacts.sector(open.position),'physical',6,10)
  assert(targets.candidates(s,base.id,10)[1].score==3,'the deaths behind the end of the line do not count')
  -- So do the waves that went into a trap on the straight walk, though a way leads round it.
  reset_book({open,covered},wall(-200,72))
  require('field.traps').file(base.book,{x=150,y=22},8,10)
  assert(targets.candidates(s,base.id,10)[1].score==4,'a trap on the straight walk is forgotten')
  base.book.traps=nil
end
print('PASS a card behind the open end of a line counts no turret of it')
