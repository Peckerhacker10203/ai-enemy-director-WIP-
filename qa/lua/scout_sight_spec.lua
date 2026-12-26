-- What a scout makes of what it sees: which building behind a gun is open, and what a shot tells it.
local field=dofile("qa/lua/trail_fixture.lua")
local missions=require("field.missions")
local perimeter=require("field.perimeter")

local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

-- A solar panel that no gun covers, with a gun on the straight way to it: the trail goes on.
-- With the gun beside that way it turns home.
do
  local function outcome(gun_y,kind,known)
    local f=field()
    local op=f.trip(0,kind,{position=f.point(200)})
    op.scout.position=f.point(25,-11)
    if known then op.field_notes.caution.turrets[1]=known end
    if gun_y then f.turret('gun',40,gun_y) end
    f.building('solar-panel','solar-panel',55,11)
    f.step(op,30,false)
    assert(#op.field_notes.cards==1 and op.field_notes.cards[1].guns==0,'the scout did not see an unguarded panel')
    return op.field_notes.stage
  end
  equal(outcome(0),'out','a panel behind a gun')
  equal(outcome(-30),'home','a panel beside a gun')
  equal(outcome(),'home','a panel in the open')
  equal(outcome(0,'scout'),'out','a panel behind a gun, seen by a short scout')
  equal(outcome(nil,'scout'),'home','a panel in the open, seen by a short scout')
  -- A gun that only an earlier look showed fires on the way too.
  equal(outcome(nil,'scout',{id=7,position={x=60,y=-26},reach=36}),'out','a panel behind a gun the short scout knows')

  -- The reach a trip counts with for a gun near its nest is shorter than its fire.
  local cover=require('field.turret_cover')
  assert(not cover.free_way({{position={x=5,y=10},reach=2,actual=18}},{x=0,y=0},{x=10,y=0}),'a cut reach opened the way')
end
print("PASS a building behind a gun turns no scout home, one with an open way does")

-- The same rule for the gaps of a line: such a building is no weak point.
do
  local f=field()
  local op=f.trip(0)
  op.scout.position=f.point(25,-11)
  local function points(x,y)
    local t={turrets={{id=1,position=f.point(40),reach=18}},legs={},margin=8,heading=0,mean={x=1,y=0},flat=0,out=1}
    local notes={stage='out',trail=t,cards={{id=5,position=f.point(x,y),seen=1}}}
    perimeter.step(notes,op.scout,1,false,0)
    return #notes.weak_points
  end
  equal(points(55,11),0,'weak points behind the gun')
  equal(points(30,-30),1,'weak points beside the gun')
end
print("PASS a building behind a gun is no weak point")

-- A shot shows where the gun stands, however far off. A party on its way out stops short of it; one that
-- nobody can keep out of turns it home, but not a messenger; a trail files it and turns home as at any hit.
do
  local function shot(kind,range,spec)
    local f=field()
    local gun
    local op=f.trip(0,kind,spec)
    op.group.unique_id=op.id
    op.scout.commandable={parent_group=op.group}
    f.s.missions={[op.id]=op}
    gun=f.building('ammo-turret','far-gun-'..range,90,0,{is_building=true,attack_parameters={range=range}})
    prototypes.entity[gun.name]=gun.prototype
    op.scout.position=f.point(30)
    missions.wounded(f.s,{entity=op.scout,cause=gun,damage_type={name='physical'},tick=14},op.group)
    equal(op.field_notes.defenses[1] and op.field_notes.defenses[1].id,gun.unit_number,'the gun filed by '..kind)
    equal(op.field_notes.defenses[1].reach,range,'its reach')
    local result=f.step(op,15,false)
    return op,result,f
  end
  local op,result=shot('search',50,{position={x=200,y=0},contact_id=9})
  equal(op.field_notes.stage,'out','a search shot at by a gun it can keep out of')
  assert(op.field_notes.standoff and result.position.x<=90-58+.6,'the search did not stop short of the gun')
  op=shot('search',224,{position={x=200,y=0},contact_id=9})
  equal(op.field_notes.stage,'home','a search under a gun nobody can keep out of')
  local receiver=field().nest
  op=shot('relay',224,{position={x=200,y=0},receiver=receiver})
  equal(op.field_notes.stage,'out','a messenger under a gun nobody can keep out of')
  equal(#op.field_notes.caution.turrets,0,'the guns a messenger plans by')
  op=shot('trail',50)
  equal(op.field_notes.stage,'home','a trail that was hit')
  equal(#op.field_notes.trail.turrets,1,'the guns its trip knows')
end
print("PASS a shot files the gun it came from and turns the party aside or home")

-- A double wall hides nothing: with 150 pieces of it in view a scout and a wave still see the three drills
-- beside them, and the chest among forty belts. What a front key says stays: such a look is not
-- complete, and one that shows less than 48 walls and machines together is.
do
  local intel=require("field.intelligence")
  local function look(walls,machines,belts,sight)
    local f=field()
    prototypes.get_entity_filtered=function() return {{type='container',is_building=true},{type='transport-belt',is_building=true},{type='splitter',is_building=true}} end
    local u=f.trip(0).scout
    u.position=f.point(100)
    if sight then u.name,u.prototype='small-biter',{vision_distance=sight} end
    for i=0,walls-1 do f.building('wall','stone-wall',110+i%2,-math.floor(i/2)/3) end
    local wanted={}
    for i=1,machines do wanted[#wanted+1]=f.building('mining-drill','electric-mining-drill',112+i%3,i/8) end
    for i=1,belts do f.building(i%2==0 and 'transport-belt' or 'splitter','belt',90,-20+i) end
    wanted[#wanted+1]=f.building('container','steel-chest',95)
    local notes={cards={},defenses={}}
    local scan,cards=intel.wave_scan(notes,u,1,f.nest.position)
    local shown={}
    for _,card in ipairs(cards) do shown[card.id]=card end
    for _,e in ipairs(wanted) do assert(shown[e.unit_number],'a look past '..walls..' walls does not show the '..e.name) end
    local front=shown[wanted[1].unit_number].front
    assert(walls==0 or front:find('W1',1,true),'the look lost the wall beside a drill: '..front)
    return scan.crowded,front:sub(-1)=='+'
  end
  local function complete(v,...)
    local crowded,partial=look(...)
    assert((crowded or false)==not v and partial==not v,'the look with '..table.concat({...},', ')..' is not judged as it was')
  end
  complete(false,150,3,40)
  complete(false,150,3,40,30)
  complete(false,44,4,0)
  complete(true,44,2,0)
  complete(false,0,2,12)
  local f=field()
  local u=f.trip(0).scout
  for i=1,5 do f.building('transport-belt','belt',10,i) end
  for i=1,12 do f.building('container','steel-chest',12,i) end
  for _,e in ipairs(require("field.contact_map").infrastructure(u,40)) do assert(e.type=='container','a belt took a place') end
end
print("PASS walls and belts do not hide the machines beside them")

local intel=require("field.intelligence")
local units=require("campaign.brood_units")

-- The far look: a scout sees a turret 100 tiles away, once in 30 ticks and at the end of a walk, and dates one
-- it holds anew. What it cannot see from there it does not know, and an escort's biters see no farther than ever.
do
  local f=field(100)
  local op=f.trip(0)
  local u,notes=op.scout,op.field_notes
  u.position=f.point(20)
  local near,far=f.turret('gun',119,0),f.turret('gun',121,0)
  f.step(op,15,false)
  equal(#notes.defenses,0,'turrets at an update between two far looks')
  f.step(op,60,false)
  equal(#notes.defenses,1,'turrets of a far look')
  equal(notes.defenses[1].id,near.unit_number,'the turret within 100 tiles')
  equal(#notes.trail.turrets,1,'turrets the trip knows')
  f.step(op,90,false)
  equal(notes.defenses[1].seen,90,'the date of a turret seen again')
  u.position=f.point(22)
  f.reach(op,97)
  equal(#notes.defenses,2,'turrets at the end of a walk')
  u.name='small-biter'
  equal(units.gun_sight(u),36,'how far an ordinary unit sees a turret')
  assert(far.valid)
end
print("PASS a scout sees turrets 100 tiles away, once in 30 ticks and at the end of a walk")

-- A gun that shows it has nothing to fire with is filed so, as long as it shows that; the scout keeps out of its
-- reach all the same. One that hits somebody is not silent, whatever it shows.
do
  local defences=require("compat.defences")
  for name,silent in pairs{no_power=true,not_plugged_in_electric_network=true,no_ammo=true,no_fuel=true,no_input_fluid=true,
      low_power=false,working=false} do
    local f=field(100)
    local op=f.trip(0)
    local u,notes=op.scout,op.field_notes
    u.position=f.point(20)
    local laser=f.turret('laser',100,0)
    laser.status,laser.is_connected_to_electric_network=defines.entity_status[name],function() return true end
    f.step(op,60,false)
    equal(notes.defenses[1].silent,silent and 60 or nil,'the mark of a gun with the sign '..name)
    equal(notes.trail.turrets[1].reach,24,'the reach a scout keeps out of')
    game.tick=60
    equal(#defences.loud(notes.defenses),silent and 0 or 1,'the guns that fire')
    game.tick=1860
    equal(#defences.loud(notes.defenses),silent and 0 or 1,'the guns that fire 1,800 ticks later')
    game.tick=1861
    equal(#defences.loud(notes.defenses),1,'the guns that fire after 1,800 ticks')
    laser.status=silent and 1 or defines.entity_status.no_power
    f.step(op,90,false)
    equal(notes.defenses[1].silent,not silent and 90 or nil,'the mark once the sign changed')
    laser.status=defines.entity_status.no_power
    intel.shot_by(op,laser,100)
    equal(notes.defenses[1].seen,100,'the date of the gun that fired')
    equal(notes.defenses[1].silent,nil,'the mark of a gun that fired')
  end
  -- After its line is cut a laser shows low power until its store has drained, and fires no more. One that shoots or
  -- lies on a weak network shows the same.
  for connected,silent in pairs{[false]=true,[true]=false} do
    equal(defences.silent{status=defines.entity_status.low_power,is_connected_to_electric_network=function() return connected end},silent,
      'a laser of low power, with a plant on its network: '..tostring(connected))
  end
end
print("PASS a gun without power, ammunition, fuel or fluid is filed as silent until it fires")

-- A dense place. 200 turrets in view: the trip keeps and brings home 128, those with the least room to the
-- scout, and goes on. 256: the far look is full, so the scout reads the 40 tiles in view every 15 ticks, and
-- only that read, full in its turn, is blind and turns it home.
do
  local function dense(count,close)
    local f=field(100)
    local op=f.trip(0)
    op.scout.position=f.point(20)
    for i=0,count-1 do f.turret('gun',85+i%20,-40+4*math.floor(i/20)) end
    local mine=f.turret('gun',20,-32)
    for i=1,close or 0 do f.turret('gun',20+i%8,-32-math.floor(i/8)/2) end
    return f,op,mine
  end
  local f,op,mine=dense(200)
  f.step(op,60,false)
  local notes=op.field_notes
  local t=notes.trail
  equal(notes.stage,'out','the trip among 201 turrets')
  equal(#t.turrets,128,'turrets the trip keeps')
  equal(#notes.defenses,128,'turrets it brings home')
  local kept,least={},math.huge
  for _,turret in ipairs(t.turrets) do kept[turret.id]=f.dist2(op.scout.position,turret.position) end
  assert(kept[mine.unit_number] and t.turrets[1].id==mine.unit_number,'the trip forgot the turret beside the scout')
  local farthest=0
  for _,off in pairs(kept) do farthest=math.max(farthest,off) end
  for _,e in ipairs(f.units) do
    if not kept[e.unit_number] then least=math.min(least,f.dist2(op.scout.position,e.position)) end
  end
  assert(farthest<=least,'the trip kept a farther turret for a nearer one')
  local home=false
  for _,d in ipairs(notes.defenses) do home=home or d.id==mine.unit_number end
  assert(home,'the turret beside the scout does not go home with it')
  f.step(op,120,false)
  equal(#t.turrets,128,'turrets after the next far look')

  f,op,mine=dense(256)
  f.step(op,60,false)
  notes=op.field_notes
  equal(notes.stage,'out','the trip after a full far look')
  equal(#notes.trail.turrets,1,'turrets in the 40 tiles in view')
  local late=f.turret('gun',20,30)
  f.step(op,75,false)
  equal(#notes.trail.turrets,2,'turrets at the next update, 15 ticks later')
  equal(notes.trail.turrets[1].id,late.unit_number,'the last turret of the look, which leads the list')
  for i=1,100 do f.units[i].valid=false end
  f.step(op,120,false)
  assert(not notes.dense,'a far look with room left is still full')
  late.valid=false
  f.turret('gun',20,31)
  f.step(op,135,false)
  equal(#notes.trail.turrets,128,'turrets once the far look has room')

  f,op=dense(256,64)
  f.step(op,60,false)
  assert(op.field_notes.stage~='out' and op.field_notes.trail.ended=='blind','a full view did not turn the scout home')
end
print("PASS a dense place: the nearest 128 turrets stay, and a full far look gives way to the look of 40 tiles")

-- The turrets are searched once in an update, also where a full inspection and a look for turrets fall into the same
-- one; the 40 tiles in view apart only while the far look is full. The one look serves both: a building in view
-- keeps the gun over it, and a gun 90 tiles off is known.
do
  local types=require("compat.weapons").turrets
  local function searches(kind,tick,arrived,crowd)
    local f=field(100,80)
    local op=f.trip(0,kind,{position=f.point(60)})
    local notes=op.field_notes
    op.scout.position=f.point(arrived and op.destination.x or 40)
    local at=op.scout.position.x
    if arrived=='standoff' then notes.standoff=f.point(at) end
    local lab,over=f.building('lab','lab',at+20,-20),f.turret('gun',at+20,-30)
    local away=f.turret('gun',at,90)
    for i=1,crowd or 0 do f.turret('gun',at+(i%20)/2,-60-math.floor(i/20)) end
    local find,count=f.surface.find_entities_filtered,0
    f.surface.find_entities_filtered=function(q)
      if q.type==types then count=count+1 end
      return find(q)
    end
    f.step(op,tick,arrived and true or false)
    f.surface.find_entities_filtered=find
    local known={}
    for _,d in ipairs(notes.defenses) do known[d.id]=true end
    assert(known[over.unit_number] and (known[away.unit_number] or crowd),'a turret of the look is not known')
    local card=notes.cards[1]
    assert(card and card.id==lab.unit_number and card.guns==1 and not card.far,'the lab in view lost its gun')
    return count
  end
  equal(searches('trail',30),1,'searches of a trail beside a full inspection')
  equal(searches('trail',31,true),1,'searches of a trail at the end of a walk')
  equal(searches('scout',30),1,'searches of a short scout beside a full inspection')
  equal(searches('scout',45,'standoff'),1,'searches of a short scout that stands off')
  equal(searches('trail',30,false,260),2,'searches of a trail whose far look is full')
end
print("PASS a scout searches the turrets once in an update")

-- On its way out a search leaves out the turrets near home, but knows that they stand. It brings home as many as any
-- scout, and a look that is full shows nothing gone.
do
  local function search(count,close)
    local f=field(100)
    local op=f.trip(0,'search',{position=f.point(300),contact_id=9})
    op.scout.position=f.point(40)
    local mine=f.turret('gun',10,20)
    f.book.defenses={f.sighting('gun',mine.unit_number,10,20,0),f.sighting('gun',901,40,-30,0)}
    for i=0,count-1 do f.turret('gun',close and 60+i%8 or 90+i%20,math.floor(i/(close and 8 or 20))) end
    f.step(op,30,false)
    local gone=op.field_notes.gone or {}
    return #op.field_notes.defenses,gone[1] and gone[1].id,#gone
  end
  local known,gone,count=search(100)
  equal(known,100,'the turrets a search knows')
  assert(gone==901 and count==1,'a turret near home that stands is missed, or the one that is gone is not')
  equal(select(2,search(260,true)),nil,'a turret missed by a full look')
end
print("PASS a search leaves out the turrets near home and misses none that stands")

-- A flamethrower that the player turned: the scout learns it where it has the turret in view.
do
  local f=field(100)
  local op=f.trip(0)
  op.scout.position=f.point(20)
  local gun=f.building('fluid-turret','flamethrower-turret',55,0,{is_building=true,attack_parameters={range=30,turn_range=1/3}})
  gun.direction=0
  f.step(op,30,false)
  local before=op.field_notes.defenses[1].arc[1].y
  gun.direction=8
  f.step(op,60,false)
  assert(op.field_notes.defenses[1].arc[1].y*before<0,'the turret keeps the arc it had before it was turned')
end
print("PASS a turret in view that was turned is known by its new arc")

-- What the base knows is told and checked as far as the scout looks: a turret of 36 tiles counts from afar, one that
-- is gone from its spot 90 tiles off is unconfirmed. One that reaches 88 tiles lets nobody pass, so it closes nothing.
do
  local function told(guns)
    local f=field(guns)
    local stands=f.turret('rocket',95,60)
    local row=f.sighting('rocket',stands.unit_number,95,60,0)
    local gone,out=f.sighting('gun',901,60,60,0),f.sighting('rocket',902,95,-90,0)
    -- A gun of 88 tiles that the base knows closes nothing.
    local long=f.sighting('gun',903,3,140,0)
    long.name,long.reach='long-gun',88
    prototypes.entity['long-gun']={attack_parameters={range=88}}
    f.book.defenses={row,gone,out,long}
    local op=f.trip(10)
    local ids={}
    for _,turret in ipairs(op.field_notes.trail.turrets) do ids[#ids+1]=turret.id==stands.unit_number and 'stands' or turret.id==902 and 'out' or 'gone' end
    table.sort(ids)
    return table.concat(ids,' '),f.book.defenses[2].unconfirmed
  end
  local ids,unconfirmed=told(100)
  equal(ids,'out stands','turrets a trip starts with')
  equal(unconfirmed,10,'a turret gone from its spot')
  ids,unconfirmed=told(40)
  equal(ids,'gone','turrets a trip starts with that sees 40 tiles')
  equal(unconfirmed,nil,'a turret out of 40 tiles')

  local f=field(100)
  f.book.defenses={f.sighting('gun',905,120,60,0)}
  local op=f.trip(0)
  equal(#op.field_notes.trail.turrets,1,'a told turret 131 tiles away')
  op.scout.position=f.point(45)
  f.step(op,30,false)
  equal(#op.field_notes.trail.turrets,0,'the same once the scout has looked at its spot')

  f=field(100)
  op=f.trip(0)
  local gun=f.building('ammo-turret','long-gun',120,0,{is_building=true,attack_parameters={range=88}})
  prototypes.entity[gun.name]=gun.prototype
  op.scout.position=f.point(21)
  f.step(op,60,false)
  equal(op.field_notes.defenses[1].reach,88,'the reach of the long gun')
  equal(#op.field_notes.trail.turrets,0,'turrets that close the way')
  op.scout.position=f.point(85)
  f.step(op,90,false)
  equal(#op.field_notes.trail.turrets,0,'turrets that close the way from near')
end
print("PASS turrets are told and missed as far as the scout looks")

-- The end of a line and a gap in it are found sooner, and a view of an older save counts for the 40 tiles it
-- was. The scout sees the line out from in front of it: it walks on until it is past the end, and then goes
-- round.
do
  local function walks(guns,gap,old)
    local f=field(guns)
    f.line('gun',85,-200,60,20)
    if gap then f.line('gun',85,142,300,20) end
    local op=f.trip(0)
    local notes=op.field_notes
    local viewed=perimeter.viewed
    if old then perimeter.viewed=function(n,u) return viewed(n,u) end end
    for tick=1,20 do
      f.reach(op,tick)
      if gap and (notes.weak_points or {})[1] or notes.trail.rounded then
        perimeter.viewed=viewed
        return tick
      end
      equal(notes.stage,'out','the trip before it found the place')
    end
    error('the scout did not find the place')
  end
  equal(walks(40),11,'walks to an end with a look of 40 tiles')
  equal(walks(100),6,'walks to an end with a look of 100 tiles')
  equal(walks(100,false,true),8,'walks to an end with the views of an older save')
  equal(walks(40,true),10,'walks to a gap with a look of 40 tiles')
  equal(walks(100,true),7,'walks to a gap with a look of 100 tiles')
end
print("PASS the end of a line and a gap are seen from farther off")

-- From in front of rocket turrets, 44 tiles out, the middle of a gap is never in the 40 tiles in view.
do
  local f=field(100)
  f.line('rocket',95,-200,60,20)
  f.line('rocket',95,180,300,20)
  local op=f.trip(0)
  f.run_out(op,0)
  local gap
  for _,w in ipairs(op.field_notes.weak_points or {}) do gap=gap or w.span>=24 and w end
  assert(gap and gap.position.x==95 and gap.position.y==120,'the gap between the rocket turrets was not filed')
end
print("PASS a gap of long guns is found by the look for turrets")

-- A party on its way out judges its walk anew for a turret that is new to it, and for no other.
do
  local f=field(100)
  local gun=f.turret('gun',150,0)
  local op=f.trip(0,'search',{position=f.point(250),contact_id=9})
  op.scout.position=f.point(60)
  local result=f.step(op,30,false)
  assert(result and math.abs(result.position.x-124)<1,'the party does not stop short of the turret')
  op.scout.position=f.point(150,-40)
  equal(f.step(op,60,false),nil,'the order for a turret it knew')
  assert(gun.valid)
end
print("PASS a known turret gives a party no new order")

-- The look for buildings, 80 tiles far: one behind a line ranks behind an open one that stands nearer, the
-- straight way tells which is which, and only an open one ends the trip. Small poles are left out, those of a
-- power line are not.
local lookout=60
do
  local function pole(name,wire) return {name=name,type='electric-pole',is_building=true,get_max_wire_distance=function() return wire end} end
  local function world(line)
    local f=field(100,80)
    prototypes.get_entity_filtered=function(filter) return filter[1].type=='electric-pole' and {pole('big-electric-pole',32),pole('medium-electric-pole',9)} or {} end
    local op=f.trip(0)
    op.scout.position=f.point(40)
    if line then f.line('gun',85,-60,60,15) end
    return f,op,op.field_notes
  end
  local f,op,notes=world(true)
  local lab=f.building('lab','lab',111)
  local big,small=f.building('electric-pole','big-electric-pole',110,20),f.building('electric-pole','medium-electric-pole',110,25)
  local beyond,wall=f.building('lab','lab',121),f.building('wall','stone-wall',110,3)
  f.step(op,lookout,false)
  local seen={}
  for _,card in ipairs(notes.cards) do seen[card.id]=card end
  local card=seen[lab.unit_number]
  assert(card and card.far and not card.front and card.guns==0 and card.risk==4,'the lab behind the line is judged '..tostring(card and card.risk))
  assert(seen[big.unit_number],'the pole of a power line is not seen')
  assert(not seen[small.unit_number] and not seen[beyond.unit_number] and not seen[wall.unit_number],'more was seen than the look shows')
  equal(notes.stage,'out','the trip that sees a lab behind a line')
  local open=f.building('lab','lab',50,30)
  f.step(op,90,false)
  equal(notes.cards[1].id,open.unit_number,'the best card, an open lab nearby')
  -- The same lab under a gun.
  f,op,notes=world()
  f.building('lab','lab',111)
  f.turret('gun',118,10)
  f.step(op,lookout,false)
  assert(notes.cards[1].guns==1 and notes.cards[1].risk==1,'a gun over a building seen from afar was not counted')

  f,op,notes=world()
  f.building('solar-panel','solar-panel',111)
  f.step(op,lookout,false)
  equal(notes.stage~='out' and notes.trail.ended,'objective','the trip that sees an open panel from afar')

  f=field(100,80)
  op=f.trip(0,'scout',{position=f.point(200)})
  op.scout.position=f.point(40)
  f.building('solar-panel','solar-panel',111)
  f.step(op,lookout,false)
  equal(op.field_notes.stage,'home','a short scout that sees an open panel from afar')
  f=field(100,80)
  op=f.trip(0,'relay',{position=f.point(200),receiver=f.nest})
  op.scout.position=f.point(40)
  f.building('solar-panel','solar-panel',111)
  f.step(op,lookout,false)
  equal(#op.field_notes.cards,0,'what a messenger looks for')

  -- What the base knows from near is no news from afar, and keeps its front.
  f,op,notes=world()
  local panel=f.building('solar-panel','solar-panel',111)
  f.book.cards={{id=panel.unit_number,kind='solar-panel',name='solar-panel',position=f.point(111),origin=40,seen=10,hops=0,trail={},
    health=300,max_health=300,front='G0L0F0W0T0',guns=0,risk=0,purpose_rank=5,purpose='power supply'}}
  f.step(op,lookout,false)
  equal(notes.stage,'out','the trip that sees a panel its base knows')
  equal(notes.cards[1].front,'G0L0F0W0T0','the front its base read')
end
print("PASS a building 71 tiles away is judged by the straight way to it")

-- One scale of risk: a drill behind the same defence is worth the same seen from 35 tiles and from 70, so that no
-- book lets what was seen from near go for a building behind more guns that was seen from afar.
do
  local function judged(off,build)
    local f=field(100,80)
    local op=f.trip(0,'search',{position=f.point(400),contact_id=9})
    local drill,notes=f.building('mining-drill','electric-mining-drill',200,0),op.field_notes
    build(f)
    op.scout.position=f.point(200-off)
    if off>40 then f.step(op,lookout,false) else intel.wave_scan(notes,op.scout,1,f.nest.position) end
    for _,card in ipairs(notes.cards) do
      if card.id==drill.unit_number then
        assert((card.far==true)==(off>40),'the drill was seen from the wrong distance')
        return card.risk,card.guns
      end
    end
    error('the drill was not seen')
  end
  local function guns(kind,x,count) return function(f) for i=1,count do f.turret(kind,x,(i-(count+1)/2)*2) end end end
  local function walls(count) return function(f) for i=1,count do f.building('wall','stone-wall',195,(i-(count+1)/2)/8) end end end
  local function wet(f) f.wet=function(p) return p.x>150 and p.x<199 end end
  for _,row in ipairs{
    {'nothing',0},
    {'a wall',1,walls(1)},
    {'a wall too long for the look',2,walls(60)},
    {'a gun and a wall',2,guns('gun',190,1),walls(1)},
    {'three guns and a long wall',5,guns('gun',188,3),walls(60)},
    {'nine guns and a long wall',5,guns('gun',188,9),walls(60)},
    {'three guns, three lasers, three flamethrowers and a wall',10,guns('gun',188,3),guns('laser',190,3),guns('flame',192,3),walls(3)},
    {'nothing, in a large factory',1,function(f) for i=1,49 do f.building('lab','lab',200,1+i/4) end end},
    {'a gun on the way',1,guns('gun',178,1)},
    {'five guns on the way',3,guns('gun',178,5)},
    {'four special guns',4,function(f) for i=1,4 do f.building('turret','coil',190,i,{is_building=true,attack_parameters={range=36}}) end end},
    {'water',3,wet,far=2},
  } do
    local function build(f) for i=3,#row do row[i](f) end end
    local near,far=judged(35,build),judged(70,build)
    equal(near,row[2],'the risk from near behind '..row[1])
    equal(far,row.far or row[2],'the risk from afar behind '..row[1])
  end
end
print("PASS near and far looks judge a building on one scale of risk")

-- A scout knows guns 100 tiles off, but looks at buildings in its view of 40 more closely. A gun beyond that view that
-- fires at such a building counts on the same scale; what its base learned about the front there keeps its key.
do
  local function judged(...)
    local f=field(100,80)
    local op=f.trip(0,'trail',{position=f.point(400)})
    local drill=f.building('mining-drill','electric-mining-drill',200,0)
    for _,build in ipairs{...} do build(f) end
    op.scout.position=f.point(165)
    f.step(op,30,false)
    local card=op.field_notes.cards[1]
    assert(card.id==drill.unit_number and not card.far,'the drill was not seen from near')
    return card.front,card.risk,card.guns
  end
  local function guns(kind,x,count) return function(f) for i=1,count do f.turret(kind,x,(i-(count+1)/2)*2) end end end
  local function gun_of(range)
    return function(f)
      local gun=f.building('ammo-turret','gun-of-'..range,215,0,{is_building=true,attack_parameters={range=range}})
      prototypes.entity[gun.name]=gun.prototype
    end
  end
  local open=judged()
  for _,row in ipairs{
    {'a gun that does not reach it',0,0,guns('gun',219,1)},
    {'one gun at the edge of its reach',1,1,guns('gun',217.5,1)},
    {'a flamethrower',1,1,guns('flame',215,1)},
    {'four guns',3,4,guns('gun',215,4)},
    {'a gun of 45 tiles',1,1,gun_of(45)},
    {'a gun that covers the whole country',0,0,gun_of(100)},
  } do
    local front,risk,covering=judged(row[4])
    equal(risk,row[2],'the risk behind '..row[1])
    equal(covering,row[3],'the guns over it behind '..row[1])
    equal(front,open,'the front behind '..row[1])
  end
  local front,risk,covering=judged(guns('gun',190,2))
  local other,higher,more=judged(guns('gun',190,2),guns('gun',215,2))
  assert(front==other and risk==2 and covering==2 and higher==3 and more==4,'guns in view and beyond it are not counted together')
end
print("PASS guns beyond the view count for a building in it")

-- With 256 turrets in view the scout knows only those within 40 tiles: it files no building farther away, as
-- nobody could tell what covers it. Once a look for turrets has room again it does, at its next one.
do
  local f=field(100,80)
  local op=f.trip(0)
  local notes=op.field_notes
  op.scout.position=f.point(40)
  for i=0,255 do f.turret('gun',85+i%16,-40+5*math.floor(i/16)) end
  local lab=f.building('lab','lab',108,1)
  f.step(op,lookout,false)
  equal(notes.stage,'out','the trip after a full look for turrets')
  equal(#notes.cards,0,'buildings whose surroundings nobody could read')
  for i=1,100 do f.units[i].valid=false end
  f.step(op,120,false)
  equal(notes.cards[1] and notes.cards[1].id,lab.unit_number,'the building once the look for turrets has room')
  assert(notes.cards[1].guns>0,'the building stands under no gun')
end
print("PASS no building is filed beyond the last full read of the turrets")

-- When it looks: right after its look for turrets, in an update without a full inspection, 16 tiles on, and once
-- after the end of a walk, also on its way home. Twelve new buildings a look, the others the next time.
do
  local f=field(100,80)
  local op=f.trip(0)
  local u,notes=op.scout,op.field_notes
  f.line('gun',85,-60,60,15)
  for i=1,44 do f.building('lab','lab',104+i%10,-8+4*math.floor(i/10)) end
  local last=f.building('solar-panel','solar-panel',104,4)
  u.position=f.point(40)
  f.step(op,45,false)
  equal(#notes.cards,0,'buildings at an update without a look for turrets')
  f.step(op,90,false)
  equal(#notes.cards,0,'far buildings at a full inspection')
  f.step(op,120,false)
  equal(#notes.cards,12,'new buildings of a look')
  u.position=f.point(40,15)
  f.step(op,180,false)
  equal(#notes.cards,12,'buildings 15 tiles on')
  u.position=f.point(40,16)
  f.step(op,240,false)
  equal(#notes.cards,24,'buildings 16 tiles on')
  local function holds(e)
    for _,card in ipairs(notes.cards) do if card.id==e.unit_number then return true end end
    return false
  end
  u.position=f.point(40)
  f.step(op,300,false)
  equal(#notes.cards,24,'buildings a trip carries')
  assert(not holds(last),'the last building was among the first 36')
  notes.looked=nil
  f.step(op,300,false)
  assert(holds(last),'the buildings a full trip lets go hide the last one')
  f.step(op,301,true)
  assert(notes.stage=='out' and not notes.looked,'the end of a walk asks for no look')
  local late=f.building('solar-panel','solar-panel',100,1)
  for _,e in ipairs(f.units) do if e.type=='lab' then e.valid=false end end
  notes.hit=true
  f.step(op,330,true)
  equal(notes.stage~='out',true,'the scout that was hit goes home')
  notes.looked=nil
  f.step(op,360,false)
  assert(holds(late),'no look on the way home after the last walk out')
  local another=f.building('solar-panel','solar-panel',100,3)
  u.position=f.point(38,40)
  f.step(op,420,false)
  assert(not holds(another),'a second look on the way home')
end
print("PASS a scout looks for buildings 16 tiles on and after a walk, twelve new ones at a time")

-- What stands within 40 tiles is for the full inspection, and keeps what that read. Nobody makes a card of a helper
-- nobody can select, nor of a building near home. A search looks after it stood at its goal.
do
  local f=field(100,80)
  local op=f.trip(0,'search',{position=f.point(100),contact_id=1})
  local u,notes=op.scout,op.field_notes
  u.position=f.point(60)
  local near=f.building('lab','lab',95)
  f.building('solar-panel','solar-panel',10)
  f.building('solar-panel','hidden-panel',125,0,{is_building=true,selectable_in_game=false})
  notes.dense=true
  f.step(op,75,false)
  f.step(op,90,false)
  assert(not notes.looked,'a look between two looks for turrets or beside a full inspection')
  f.step(op,120,false)
  equal(#notes.cards,0,'cards of what stands near, near home or hidden')
  assert(notes.looked,'no look at all')
  f.reach(op,121)
  equal(notes.cards[1].id,near.unit_number,'the lab seen at the goal')
  local front=notes.cards[1].front
  local far=f.building('solar-panel','solar-panel',170,5)
  u.position=f.point(110,45)
  f.turret('gun',95,10)
  f.step(op,180,false)
  local cards={}
  for _,card in ipairs(notes.cards) do cards[card.id]=card end
  assert(cards[far.unit_number],'a search does not look after it stood at its goal')
  local lab=cards[near.unit_number]
  assert(lab.front==front and lab.guns==0 and not lab.far,'a look from afar changed what was read from near')
end
print("PASS a far look leaves out what is near, near home or hidden")

-- The engine calls a walk done though the scout still stands where it began: that leg is not given again.
do
  local f=field(100)
  local op=f.trip(0)
  f.reach(op,1)
  local u,t,first=op.scout,op.field_notes.trail,f.point(op.destination.x,op.destination.y)
  u.position=f.point(u.position.x+3,u.position.y)
  f.step(op,2,true)
  assert(op.field_notes.stage=='out' and #t.failed==1 and f.dist2(t.failed[1],first)==0,'the leg that led nowhere is not remembered')
  assert(f.dist2(op.destination,first)>16^2,'the scout gets the same leg again: '..op.destination.x..','..op.destination.y)
  f.reach(op,3)
  equal(#t.failed,1,'failed legs after one that was walked')
end
print("PASS a leg that leaves the scout where it stood is not given again")

-- A gun of more than 40 tiles closes only its arc and the 8 tiles beside it to a scout, one of 40 the full circle.
do
  local trip_caution=require("field.trip_caution")
  local function trip(range,direction,told)
    local f=field(100)
    local gun=f.building('ammo-turret','narrow-gun-'..range,90,0,{is_building=true,attack_parameters={range=range,turn_range=1/7}})
    gun.direction=direction
    prototypes.entity[gun.name]=gun.prototype
    if told then
      local op=f.trip(0)
      op.scout.position=f.point(20)
      f.step(op,30,false)
      f.book.defenses=op.field_notes.defenses
      gun.position.x=1000
      f.book.defenses[1].position.x=104
    end
    local op=f.trip(told and 40 or 0)
    local first=op.field_notes.trail.turrets[1]
    assert(first and (first.arc~=nil)==(range>40),'the arc of a gun in view as the scout leaves')
    op.scout.position=f.point(20)
    if not told then f.step(op,30,false) end
    local t=op.field_notes.trail
    equal(#t.turrets,1,'the guns the trip knows')
    return t,f,op
  end
  local east,west=4,12
  local t,f=trip(75,east)
  local at=f.point
  assert(trip_caution.clear(t,at(20),at(60)) and not trip_caution.inside(t,at(60)) and not trip_caution.close_by(t,at(60)),'a gun that looks away closes the way')
  assert(not trip_caution.clear(t,at(120,-60),at(120,60)) and trip_caution.inside(t,at(150)) and trip_caution.close_by(t,at(150)),'the arc is open')
  -- Straight north of the gun the ground 8 tiles beside its arc is closed, a little farther it is not.
  assert(trip_caution.astray(t,{at(150)},at(20),at(20,1)) and not trip_caution.astray(t,{at(60)},at(20),at(20,1)),'astray into the arc')
  local edge=math.tan(math.rad(180/7))
  assert(trip_caution.inside(t,at(130,40*edge+7)) and not trip_caution.inside(t,at(130,40*edge+12)),'the margin beside the arc')
  t=trip(75,west)
  assert(not trip_caution.clear(t,at(20),at(60)),'a gun that looks at the scout lets it pass')
  t=trip(40,east)
  assert(not t.turrets[1].arc and not trip_caution.clear(t,at(20),at(60)),'a gun of 40 tiles closes its arc only')
  t=trip(75,east,true)
  assert(t.turrets[1].seeded and t.turrets[1].arc and trip_caution.clear(t,at(3),at(60)),'a told gun that looks away closes the way')

  -- Along a line the scout walks as near as the guns that look at it let it.
  f=field(100)
  f.line('gun',85,-200,200,20)
  local long=f.building('ammo-turret','narrow-gun-75',95,0,{is_building=true,attack_parameters={range=75,turn_range=1/7}})
  long.direction=east
  prototypes.entity[long.name]=long.prototype
  local op=f.trip(0)
  local steps=0
  for walks=1,12 do
    f.reach(op,walks)
    if op.field_notes.trail.walk and op.field_notes.trail.walk.kind=='step' then
      steps=steps+1
      assert(math.abs(op.destination.x-59)<1,'a gun that looks away keeps the scout from the line: '..op.destination.x)
    end
  end
  assert(steps>=8,'the scout does not follow the line')
end
print("PASS a long gun closes only its arc to a scout")

-- Whole trips with the sight that ships, walked 2 tiles an update: round a factory behind a ring of guns, some with
-- gaps, the scout comes home in time, never stands in a reach and brings home what it saw.
do
  local ranges={gun=18,laser=24,flame=30,rocket=36}
  local kinds={'gun','laser','flame','rocket'}
  for case=1,6 do
    local f=field(100,80)
    local x,y,wide=110+15*case,-40+15*case,20+3*case
    f.air=function(p) return math.max(0,400-math.sqrt(f.dist2(p,f.point(x,y)))) end
    local guns={}
    for i=0,359,8 do
      if case%2==0 or i%56~=0 then
        local kind=kinds[(i/8+case)%4+1]
        guns[#guns+1]={position=f.turret(kind,x+wide*math.cos(math.rad(i)),y+wide*math.sin(math.rad(i))).position,reach=ranges[kind]}
      end
    end
    for i=1,30 do f.building('assembling-machine','assembling-machine',x-10+i%6*4,y-10+math.floor(i/6)*4) end
    local op=f.trip(0)
    local u,tick,result=op.scout,0,nil
    while not (result and result.outcome) do
      tick=tick+15
      assert(tick<op.deadline,'trip '..case..' is late')
      local from,to=u.position,op.destination
      local left=math.sqrt(f.dist2(from,to))
      local step=left>0 and math.min(1,2.25/left) or 0
      u.position=f.point(from.x+(to.x-from.x)*step,from.y+(to.y-from.y)*step)
      for _,gun in ipairs(guns) do assert(f.dist2(gun.position,u.position)>=gun.reach^2,'trip '..case..' leads under fire') end
      result=f.step(op,tick,left*(1-step)<1)
    end
    equal(result.outcome,'success','trip '..case)
    assert(f.book.cards[1] and #f.book.defenses>0,'trip '..case..' brought nothing home')
  end
end
print("PASS whole trips with the far sight come home in time and never under fire")
