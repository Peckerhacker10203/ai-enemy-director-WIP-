-- Trail missions: a stocked scout follows rising pollution in 32-tile legs,
-- keeps reach + 8 tiles from the turrets it has seen, minds its budget and
-- walks home along its own leg endpoints. Every read lies inside its vision.
-- The looks here go as far as a scout sees everything, 40 tiles, as in a place too dense for the far ones
-- (scout_sight_spec has that).
require("campaign.brood_units").far_sight={guns=40,buildings=40}
local intel=require("field.intelligence")
local trail=require("field.trail")
local trip_caution=require("field.trip_caution")
local trail_legs=require("field.trail_legs")
local deadlines=require("field.deadlines")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function near(a,b) return dist(a,b)<1e-6 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

-- Part 1: the trail itself, on an open surface with a pollution field.
local observer,units,air,water
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
local function watched(p)
  if observer then
    assert(math.sqrt(dist(p,observer.position))<=40+1e-9,"Scout read pollution beyond its vision")
  end
end
-- The nest reads the air it stands in (contacts.air_source, rulings R0, R9), at its own
-- chunk and the eight around it: that is no reading of the scout's.
do
  local contacts=require('field.contact_map')
  local nest_air=contacts.air_source
  contacts.air_source=function(n)
    local scout=observer
    observer=nil
    local source,value=nest_air(n)
    observer=scout
    return source,value
  end
end
local surface={name="nauvis",index=1,count_tiles_filtered=function() return 0 end,is_chunk_generated=function() return true end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end}
surface.get_pollution=function(p) watched(p) return air(p) end
surface.entity_prototype_collides=function(name,p)
  watched(p)
  assert(name=="fed-scout-biter-1","Ground was checked for another prototype")
  return water~=nil and water(p)
end
-- Entities are returned in the order they were built, up to the query's limit.
-- A saturated view is sampled by quarter areas around the scout.
local function within(e,q)
  if q.area then
    local a,b=q.area[1],q.area[2]
    return e.position.x>=a[1] and e.position.x<=b[1] and e.position.y>=a[2] and e.position.y<=b[2]
  end
  return dist(e.position,q.position)<=q.radius^2
end
surface.find_entities_filtered=function(q)
  if observer and q.area then
    for _,corner in ipairs(q.area) do
      assert(math.abs(corner[1]-observer.position.x)<=40 and math.abs(corner[2]-observer.position.y)<=40,
        "Scout sampled beyond its view")
    end
  elseif observer then
    assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=40,
      "Scout queried beyond its vision")
  end
  local kinds={}
  for _,k in ipairs(type(q.type)=="table" and q.type or {q.type}) do kinds[k]=true end
  local result={}
  for _,e in ipairs(units) do
    if q.limit and #result>=q.limit then break end
    if e.valid and kinds[e.type] and within(e,q) then result[#result+1]=e end
  end
  return result
end
local n={name="biter-spawner",type="unit-spawner",unit_number=40,surface=surface,valid=true,active=true,
  force=enemy,position=point(0),prototype={vision_distance=36}}
local rules={difficulty="medium",alternate_route=true,experience=true}
local next_id=100
local function building(kind,name,x,y,prototype)
  next_id=next_id+1
  local e={type=kind,name=name,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=1,prototype=prototype or {is_building=true}}
  units[#units+1]=e
  return e
end
local function gun(x,y) return building("ammo-turret","gun-turret",x,y,{is_building=true,attack_parameters={range=18}}) end

-- A scout waits three tiles east of the nest; pollution rises toward +x unless a scene says otherwise.
local function fixture(field,kind,turn,tiles)
  game={forces={enemy=enemy,player=player,neutral={}}}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  storage={}
  units={}
  air=field or function(p) return math.max(0,p.x) end
  water=nil
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  require("field.bases").migrate(s)
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local spec={source="intel",kind=kind or "trail",nest=n,position=point(0),id="trail:40:scent",pursuit="trail:40",limit=1,
    turn=turn,tiles=tiles}
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u,group={valid=true,members={u}},
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),0)}
  observer=u
  local start=intel.begin(s,op,0)
  observer=nil
  op.destination=start.position
  return s,u,op,start
end
local function step(s,op,u,tick,arrived)
  observer=u
  local result=intel.step(s,op,u,tick,arrived,rules)
  observer=nil
  if result and result.position then op.destination=result.position end
  return result
end
-- Walk to the destination and arrive there.
local function reach(s,op,u,tick)
  u.position=point(op.destination.x,op.destination.y)
  return step(s,op,u,tick,true)
end

-- Rising pollution toward +x: heading 0 for six planned legs; the factory comes into view at leg seven.
do
  local s,u,op,start=fixture()
  local t=op.field_notes.trail
  assert(start.position and near(start.position,point(35)),"The first leg did not leave toward the highest probe")
  assert(t.heading==0 and #t.legs==0 and #t.turrets==0 and t.flat==0,"The trail did not start at heading 0")
  local factory=building("assembling-machine","assembling-machine-1",3+7*32+30,0)
  local result
  for leg=1,7 do
    result=reach(s,op,u,leg)
    equal(#t.legs,leg,"leg count")
    assert(near(t.legs[leg],point(3+32*leg)),"Leg "..leg.." did not end on the rising axis")
    if leg<7 then
      assert(op.field_notes.stage=="out" and t.heading==0 and near(result.position,point(3+32*(leg+1))),
        "Leg "..leg.." did not keep heading 0")
    end
  end
  assert(op.field_notes.stage=="back" and t.ended=="objective","The unguarded factory did not turn the scout back")
  assert(op.field_notes.cards[1].id==factory.unit_number,"The factory is not in the field notes")
  -- The return walks the leg endpoints in reverse, then home.
  assert(near(result.position,t.legs[6]),"The return did not start at the previous endpoint")
  for back=5,1,-1 do
    result=reach(s,op,u,8+back)
    assert(near(result.position,t.legs[back]),"The return skipped endpoint "..back)
  end
  result=reach(s,op,u,20)
  assert(op.field_notes.stage=="home" and near(result.position,n.position),"The return did not end at the nest")
  result=reach(s,op,u,21)
  assert(result.outcome=="success" and result.reason:find("Trail of 7 legs ended (objective)",1,true),
    "The scout did not deliver its trail")
  local book=require("field.bases").book(s,n)
  assert(book.cards[1].id==factory.unit_number,"The factory card did not reach the notebook")
end
print("PASS rising pollution: heading 0 for six legs, the factory at leg seven, home along the trail")

-- Twelve legs are the most a trail walks out.
do
  local s,u,op=fixture()
  local result
  for leg=1,12 do result=reach(s,op,u,leg) end
  local t=op.field_notes.trail
  assert(#t.legs==12 and t.ended=="budget" and op.field_notes.stage=="back","The trail walked past twelve legs")
  assert(near(result.position,t.legs[11]),"The twelfth leg did not turn home along the trail")
end
print("PASS twelve legs at most")

-- A flat field: two legs without a gain end the outbound trip.
do
  local s,u,op=fixture(function() return 10 end)
  local t=op.field_notes.trail
  local result=reach(s,op,u,1)
  assert(op.field_notes.stage=="out" and t.flat==1 and t.heading==0 and near(result.position,point(67)),
    "The first leg without a gain did not keep its heading")
  result=reach(s,op,u,2)
  assert(op.field_notes.stage=="back" and t.ended=="no_gain" and #t.legs==2,"Two flat legs did not end the trip")
  assert(near(result.position,t.legs[1]),"The flat trip did not return along its trail")
end
print("PASS two legs without a gain turn home")

-- Ruling R5: where none of the twelve probes reads any pollution the trail has nothing to
-- follow. It ends at the nest as no_gain and plans no leg, rather than leaving on the first
-- heading, east. One probe above zero is enough to leave toward it.
do
  local _,_,op,start=fixture(function() return 0 end)
  assert(start.outcome=='no_gain' and not start.position and not op.field_notes.trail,
    "A trail without pollution around it left on a heading")
  local _,_,_,south=fixture(function(p) return p.y>20 and 1 or 0 end)
  assert(south.position and south.position.y>20,"A trail with one polluted probe did not leave toward it")
end
print("PASS a trail without pollution around it does not leave")

-- A scout that roams needs no pollution: it leaves in the direction whose turn it is, of eight,
-- and walks straight on for the tiles of its trip, home again. The base remembers the next turn.
do
  local clean=function() return 0 end
  for turn,heading in pairs{[0]=0,[1]=45,[6]=270,[8]=0,[11]=135} do
    local s,u,op,start=fixture(clean,'roam',turn,192)
    local t=op.field_notes.trail
    assert(start.position and t.sent.heading==heading,'turn '..turn..' left on heading '..tostring(t and t.sent.heading))
    equal(require("field.bases").book(s,n).roams,turn+1,'the next turn')
    local from,r=point(3),math.rad(heading)
    for leg=1,6 do
      assert(op.field_notes.stage=='out','turn '..turn..' turned home after '..(leg-1)..' legs: '..tostring(t.ended))
      reach(s,op,u,leg)
      assert(dist(t.legs[leg],point(from.x+32*leg*math.cos(r),32*leg*math.sin(r)))<.01,'turn '..turn..': leg '..leg..' left its heading')
    end
    assert(#t.legs==6 and t.ended=='budget' and op.field_notes.stage=='back','turn '..turn..' did not end after six legs: '..tostring(t.ended))
  end
  -- Walks that end short of their points take more legs for the same distance.
  do
    local s,u,op=fixture(clean,'roam',0,192)
    local t,legs=op.field_notes.trail,0
    while op.field_notes.stage=='out' do
      legs=legs+1
      u.position=point(op.destination.x-12)
      step(s,op,u,legs,true)
    end
    assert(legs==9 and t.ended=='budget' and u.position.x==183,'short walks: '..legs..' legs to '..u.position.x)
  end
  -- It turns home for a factory it sees, as any trail does: from half of its way on for
  -- every one, also for a single building that may be a decoy.
  for _,trip in ipairs{6,12} do
    local s,u,op=fixture(clean,'roam',0,32*trip)
    building("assembling-machine","assembling-machine-1",3+2*32+30,0)
    local t,legs=op.field_notes.trail,0
    while op.field_notes.stage=='out' and legs<20 do legs=legs+1 reach(s,op,u,legs) end
    equal(t.ended,trip==6 and 'objective' or 'budget','a single building on a trip of '..trip..' legs')
    equal(legs,trip==6 and 3 or 12,'the legs of a trip of '..trip)
  end
  -- Pollution that a probe reads on the way makes it a trail like any other: it follows the
  -- smoke for up to twelve legs and ends after two flat ones.
  local s,u,op=fixture(function(p) return p.y>20 and p.x>120 and math.min(p.y,100) or 0 end,'roam',0,192)
  local t,tick=op.field_notes.trail,0
  while op.field_notes.stage=='out' do tick=tick+1 reach(s,op,u,tick) end
  assert(not t.roam and t.ended=='no_gain' and #t.legs>6 and #t.legs<12 and t.legs[#t.legs].y>100,
    'the roaming scout did not follow the smoke: '..t.ended..' after '..#t.legs..' legs at '..t.legs[#t.legs].y)
  -- Its twelve legs count from where it found the smoke, not from its nest.
  s,u,op=fixture(function(p) return math.max(0,p.x-250) end,'roam',0,384)
  t,tick=op.field_notes.trail,0
  while op.field_notes.stage=='out' do tick=tick+1 reach(s,op,u,tick) end
  assert(t.ended=='budget' and #t.legs==19,'the trail behind a long way: '..t.ended..' after '..#t.legs..' legs')
  -- A scout that is lost leaves its base the route and the place it went to, as any does.
  s,u,op=fixture(clean,'roam',1,192)
  u.valid=false
  local book,base=require("field.bases").book(s,n)
  op.base=base.id
  intel.record_loss(s,op,600)
  assert(book.lost_routes[1].heading==45 and #book.overdue_scouts==1,'the loss of a roaming scout')
  -- Where a probe beside the nest reads pollution it follows that from the start.
  local ahead
  s,u,op,ahead=fixture(function(p) return p.x<-20 and 5 or 0 end,'roam',0,192)
  assert(ahead.position.x<-20 and not op.field_notes.trail.roam,'a roaming scout walked away from smoke at its nest')
  equal(require("field.bases").book(s,n).roams,1,'the next turn after a trail')
end
print("PASS a roaming scout walks straight out in each direction in turn and follows smoke it finds")

-- It passes over a direction without ground and one where a scout was lost lately; when all
-- were, it takes the one whose turn it is.
do
  local clean=function() return 0 end
  local function leaves(turn,wet,losses)
    local s,u,op=fixture(clean,'trail')
    local book=require("field.bases").book(s,n)
    book.lost_routes={}
    for i,heading in ipairs(losses) do book.lost_routes[i]={heading=heading,seen=0,sector='nauvis/0,0'} end
    water=wet
    op.spec.kind,op.spec.turn,op.spec.tiles='roam',turn,192
    observer=u
    local start=intel.begin(s,op,0)
    observer=nil
    water=nil
    return op.field_notes.trail and op.field_notes.trail.sent.heading,book.roams,start
  end
  local heading,roams=leaves(0,function(p) return p.x>20 end,{})
  assert(heading==90 and roams==3,'a direction without ground: '..heading..', '..roams)
  heading,roams=leaves(0,nil,{0})
  assert(heading==90 and roams==3,'a direction with a loss: '..heading..', '..roams)
  heading,roams=leaves(3,nil,{0,90,180,270})
  assert(heading==135 and roams==4,'all directions with a loss: '..heading..', '..roams)
  local _,none,start=leaves(0,function() return true end,{})
  assert(start.outcome=='failure' and not none,'a scout without ground around it took its turn')
end
print("PASS a roaming scout passes over water and the routes of lost scouts")

-- Ruling R9: the nest has scent from a chunk next to its own while every probe point falls
-- in chunks whose spawners absorb the plume. Here the plume reads only where the nest reads
-- its air, in the chunk north-west of its own (centre -16,-16): no probe reads above 0, the
-- nest's own chunk reads 0, and the trail leaves on the heading of the twelve nearest that
-- chunk's centre as seen from the scout at 3,0 (220 degrees: 210). With the whole 3x3 clean
-- R5 stands (above).
do
  local _,_,op,start=fixture(function(p) return p.x==-32 and p.y==-32 and 20 or 0 end)
  local t=op.field_notes.trail
  assert(start.position and t and t.sent.heading==210,
    "A trail with scent only in a chunk next to its nest did not leave toward it: "..tostring(t and t.sent.heading))
  -- Two chunks alike: the first in row order, north-west before north-east (300), wins.
  local _,_,tied=fixture(function(p) return p.y==-32 and (p.x==-32 or p.x==32) and 20 or 0 end)
  assert(tied.field_notes.trail.sent.heading==210,
    "A tie between two polluted chunks did not keep the first: "..tied.field_notes.trail.sent.heading)
end
print("PASS a nest with scent beside it starts its trail toward the polluted chunk")

-- Dead ends. The smoke that reaches the nest lies thickest 60 tiles east of it, and the factory stands 300 tiles
-- west, behind woods that swallow what it gives off. Each trail climbed to that spot in the east, for ever. A base whose
-- trail came to nothing sends the next one on another heading, on without a gain, until one finds the factory.
do
  local bases=require("field.bases")
  local function swallowed(p)
    return math.max(0,10-math.sqrt((p.x-60)^2+p.y^2)/8)+math.max(0,-p.x-150)
  end
  local s,u,op=fixture(swallowed)
  building("assembling-machine","assembling-machine-1",-300,0)
  local book,tick,trips=bases.book(s,n),0,{}
  local function trip()
    while op.field_notes.stage~='home' and tick<1e6 do tick=tick+60 reach(s,op,u,tick) end
    tick=tick+60
    local result=reach(s,op,u,tick)
    assert(result.outcome=='success')
    local t=op.field_notes.trail
    trips[#trips+1]={heading=t.sent.heading,ended=t.ended,cards=#op.field_notes.cards,out=#t.legs}
  end
  local function leave(kind)
    u.position=point(3)
    op={id=op.id+1,nest=n,spec={source="intel",kind=kind or 'trail',nest=n,position=point(0),id="trail:40:scent",pursuit="trail:40",limit=1,heading=0},
      origin=n.position,started=tick,cost=1,scout=u,group={valid=true,members={u}},deadline=tick+deadlines.at(trail.route,deadlines.group_pace(.3),0)}
    observer=u
    local start=intel.begin(s,op,tick)
    observer=nil
    op.destination=start.position
    return op.field_notes.trail
  end
  trip()
  assert(trips[1].heading==0 and trips[1].ended=='no_gain' and #book.dead_ends==1 and book.dead_ends[1].heading==0 and book.dead_ends[1].seen==tick,
    'the first trail does not come to nothing')
  repeat
    leave()
    trip()
  until trips[#trips].cards>0 or #trips==12
  assert(trips[#trips].cards==1 and #trips==2,'the factory is found after '..#trips..' trips, the second on '..trips[2].heading)
  assert(#book.dead_ends==#trips-1,'a trip that saw the factory is a dead end')
  for i=2,#trips do
    for k=1,i-1 do assert(math.abs((trips[i].heading-trips[k].heading+180)%360-180)>45,'trip '..i..' leaves where trip '..k..' did') end
    if i<#trips then assert(trips[i].out>=11 and trips[i].ended=='budget','trip '..i..' turned home after '..trips[i].out..' legs: '..trips[i].ended) end
  end
  -- When all headings have been tried it is the turn of the oldest one, and after 36,000 ticks none counts.
  book.dead_ends={}
  for i,heading in ipairs{0,90,180,270} do table.insert(book.dead_ends,1,{heading=heading,seen=tick-1000+i}) end
  local function beside(heading) local h=leave().sent.heading return math.abs((h-heading+180)%360-180)==30 end
  assert(beside(0),'not beside the heading tried longest ago')
  book.dead_ends[4].seen=tick-10
  assert(beside(90),'not beside the heading tried longest ago')
  for _,row in ipairs(book.dead_ends) do row.seen=tick-36000 end
  local t=leave()
  assert(t.sent.heading==0 and not t.roam,'an old dead end still counts')
  for _,row in ipairs(book.dead_ends) do row.seen=tick-35999 end
  assert(leave().roam,'a dead end counts too short')
  -- An escort keeps its heading, and a loss is worse than a dead end.
  assert(not leave('escort').roam and op.field_notes.trail.sent.heading==0)
  book.dead_ends={{heading=180,seen=tick}}
  book.lost_routes={{heading=0,seen=tick,sector='nauvis/0,0'}}
  local away=leave().sent.heading
  assert(away==90 or away==270 or away==60 or away==300,'it left on '..away)
  book.lost_routes=nil
  -- Without any smoke at the probes the heading of the nest's air counts only for the first trail.
  air=function(p) return p.x==-32 and p.y==-32 and 20 or 0 end
  book.dead_ends={}
  assert(leave().sent.heading==210)
  book.dead_ends={{heading=210,seen=tick}}
  local other=leave().sent.heading
  assert(math.abs((other-210+180)%360-180)>45,'it follows the air of its nest again')
  -- Eight are kept. One that saw a turret, or knew one on its way, is no dead end.
  local dead_ends=require('field.dead_ends')
  book.dead_ends=nil
  local sent={sent={heading=30,position=point(1)},turrets={}}
  for i=1,9 do dead_ends.file(book,{trail=sent,cards={},defenses={}},i) end
  assert(#book.dead_ends==8 and book.dead_ends[1].seen==9 and book.dead_ends[8].seen==2)
  dead_ends.file(book,{trail=sent,cards={},defenses={{id=1}}},10)
  dead_ends.file(book,{trail=sent,cards={{id=1}},defenses={}},10)
  dead_ends.file(book,{trail={sent=sent.sent,turrets={{id=1}}},cards={},defenses={}},10)
  dead_ends.file(book,{cards={},defenses={}},10)
  assert(book.dead_ends[1].seen==9,'a trip that saw something of the player is a dead end')
  -- The smoke rises all the way west and the factory lies out of reach: the trip ends for its budget on the right heading,
  -- and the next one leaves the same way.
  air=function(p) return math.max(0,200-p.x) end
  units,book.dead_ends={},nil
  for i=1,2 do
    trips={}
    leave()
    trip()
    assert(trips[1].heading==180 and trips[1].ended=='budget' and trips[1].cards==0 and trips[1].out>=11,'the case')
    assert(not book.dead_ends,'trip '..i..' ran out of time on the right heading and is a dead end')
  end
end
print("PASS a base whose trails come to nothing looks elsewhere and finds the factory")

-- The best-reading probe lies in ground nobody can stand on: the best ground probe is chosen.
do
  local s,u,op=fixture()
  u.position=point(100)
  local readings={[-60]=12,[-30]=14,[0]=13,[30]=20,[60]=11}
  local function angle(p) return math.floor(math.deg(math.atan2(p.y-u.position.y,p.x-u.position.x))+.5) end
  air=function(p) if near(p,u.position) then return 10 end return readings[angle(p)] end
  water=function(p) return not near(p,u.position) and math.abs(angle(p)-30)<=8 end
  observer=u
  local p,reason=trail_legs.plan_leg(op.field_notes,u)
  observer=nil
  local t=op.field_notes.trail
  assert(p and not reason and t.heading==330,"The scout did not take the best ground probe")
  assert(near(p,{x=100+32*math.cos(math.rad(-30)),y=32*math.sin(math.rad(-30))}),"The leg does not end at the ground probe")
end
print("PASS a probe on water gives way to the best ground probe")

-- A gun turret seen mid-leg cancels the leg; the new leg keeps 18 + 8 tiles from it.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  reach(s,op,u,2)
  local t=op.field_notes.trail
  u.position=point(110)
  op.field_notes.trail.goal=point(131)
  assert(not step(s,op,u,89,false),"The scout re-planned between checks")
  local turret=gun(148,0)
  assert(not step(s,op,u,121,false) and #t.legs==2,"The scout re-planned outside the 60-tick check")
  local result=step(s,op,u,150,false)
  assert(#t.turrets==1 and t.turrets[1].id==turret.unit_number and t.turrets[1].reach==18,"The turret was not recorded")
  assert(result and result.position and #t.legs==3 and near(t.legs[3],point(110)),"The leg was not cancelled where the scout stood")
  -- Heading 0 and the 30-degree turns pass within 26 tiles of the turret (19 tiles); 60 degrees left clears it.
  equal(t.heading,300,"heading after the turret")
  assert(near(result.position,{x=110+16,y=-32*math.sin(math.rad(60))}),"The new leg does not turn 60 degrees left")
  assert(dist(result.position,turret.position)>=26^2,"The new leg ends within reach + 8 of the turret")
end
print("PASS a turret seen mid-leg cancels the leg and re-plans at reach + 8")

-- The same turret, with more pollution to the right: the leg turns right. For a scout a leg
-- turned by 60 degrees is a detour: its course stays. From the end of it the trail goes on
-- along the course past a turret that stands alone, and where the course is closed there too
-- it is blocked, also when the air reads no gain. A wave on the march, which cannot probe,
-- takes the next turned leg.
do
  for _,case in ipairs{{0.01,60},{-0.01,300}} do
    local s,u,op=fixture(function(p) return math.max(0,p.x+case[1]*p.y) end)
    reach(s,op,u,1)
    reach(s,op,u,2)
    u.position=point(110)
    op.field_notes.trail.goal=point(131)
    gun(148,0)
    step(s,op,u,150,false)
    equal(op.field_notes.trail.heading,case[2],"heading toward the higher pollution")
  end
  for _,case in ipairs{{probing=true},{probing=true,line=true},{line=true}} do
    local s,u,op=fixture(function(p) return case.line and 10 or p.x end)
    local notes=op.field_notes
    local t=notes.trail
    u.position=point(110)
    t.turrets={{id=1,position=point(148),reach=18}}
    if case.line then
      for i=1,4 do
        t.turrets[2*i]={id=2*i,position=point(148,-16*i),reach=18}
        t.turrets[2*i+1]={id=2*i+1,position=point(148,16*i),reach=18}
      end
    end
    observer=u
    local p=trail_legs.plan_leg(notes,u,32,case.probing)
    assert(p and t.heading==(case.line and 270 or 300) and t.out==2,"No detour beside the turret")
    u.position=p
    local reason
    p,reason=trail_legs.plan_leg(notes,u,32,case.probing)
    observer=nil
    if not case.probing then assert(not p and reason=="no_gain","A march without a gain went on")
    elseif case.line then assert(not p and reason=="blocked" and t.out==2,"A line was not met from the end of the detour")
    else assert(p and p.x>u.position.x+16 and t.heading==0 and not t.aside,"The trail did not go on past the lone turret") end
  end
end
-- A turret of a long reach takes more than one leg to get past. The smoke rises toward what stands behind it, so from the
-- end of each leg the other side reads higher: the scout stays on the side it began on, else it walks to and fro.
for _,side in ipairs{-1,1} do
  local s,u,op=fixture(function(p) return 500+p.x-math.abs(p.y) end)
  local notes=op.field_notes
  local t=notes.trail
  u.position=point(80,-side)
  t.turrets={{id=1,position=point(150),reach=60}}
  local legs=0
  while u.position.x<150 or t.aside do
    legs=legs+1
    observer=u
    local p=trail_legs.plan_leg(notes,u,32,true)
    observer=nil
    assert(p and p.y*side>0 and legs<=7,"The scout walks to and fro before a turret of a long reach")
    assert(dist(p,point(150))>=68^2-1e-6 and p.y*side<80,"It cuts through the reach, or turns aside farther than it must")
    u.position=p
  end
end
-- A scout that leaves from inside a margin takes turned legs until it is out; the twelve legs
-- are those that follow the pollution, without the ones to a place the trail was led to.
do
  local s,u,op=fixture(function(p) return p.x end)
  local notes=op.field_notes
  local t=notes.trail
  u.position=point(110)
  t.turrets={{id=1,position=point(148),reach=18},{id=2,position=point(148,-16),reach=18},{id=3,position=point(148,16),reach=18}}
  t.aside,t.leaving={heading=0,mean=point(1),way=270,past=point(148)},true
  observer=u
  assert(trail_legs.plan_leg(notes,u,32,true),"A scout on its way out of a margin probed")
  t.turrets,t.aside,t.leaving,t.out,t.led={},nil,nil,13,8
  assert(trail_legs.plan_leg(notes,u,32,true),"Legs the trail was led on ended the trip")
  t.out,t.led=13,1
  local p,reason=trail_legs.plan_leg(notes,u,32,true)
  observer=nil
  assert(not p and reason=="budget","The trail followed the pollution for more than twelve legs")
end
print("PASS a turned leg takes the side with more pollution, and a detour tells a lone turret from a line")

-- Every heading within 90 degrees of the mean passes the turret line: the
-- scout probes the line instead of turning home, first backing out to reach + 8.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  for y=-60,60,12 do gun(67+18,y) end
  local result=reach(s,op,u,2)
  local t=op.field_notes.trail
  assert(op.field_notes.stage=="out" and t.perimeter and not t.ended,"A defended line did not start a perimeter probe")
  assert(near(result.position,point(85-26)),"The scout did not back out to reach + 8 from the line")
end
print("PASS a defended line within 90 degrees starts a perimeter probe")

-- Without a seen turret a blocked trail still turns home: water on every heading.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  water=function(p) return not near(p,u.position) end
  local result=reach(s,op,u,2)
  local t=op.field_notes.trail
  assert(op.field_notes.stage=="back" and t.ended=="blocked" and not t.perimeter,"A blocked trail without turrets did not turn home")
  assert(near(result.position,t.legs[1]),"The blocked scout did not return along its trail")
end
print("PASS a trail blocked by terrain turns home")

-- The budget: elapsed + trail / group pace x 1.25 + 300 >= deadline - 600 turns the scout home.
-- A lone 0.30 scout walks at a group pace of 0.15 tiles/tick.
do
  for _,row in ipairs{{820,"out"},{821,"back"}} do
    local s,u,op=fixture()
    op.deadline=2279
    reach(s,op,u,1)
    -- At the second leg end the trail home is 67 tiles: 67/0.15*1.25+300 = 858.4 ticks.
    reach(s,op,u,row[1])
    equal(op.field_notes.stage,row[2],"stage at tick "..row[1])
    if row[2]=="back" then equal(op.field_notes.trail.ended,"budget","reason") end
  end
end
print("PASS the return budget turns the scout home")

-- The first damage returns the scout at once, along its trail.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  reach(s,op,u,2)
  u.position=point(80)
  op.field_notes.hit=true
  local t=op.field_notes.trail
  local result=step(s,op,u,77,false)
  assert(op.field_notes.stage=="back" and t.ended=="hit" and near(result.position,t.legs[2]),
    "The first damage did not turn the scout home along its trail")
end
print("PASS the first damage returns the scout at once")

-- Sixty walls listed before two gun turrets fill the mixed scan; the turret
-- scan still sees both guns and the re-planned leg keeps 18 + 8 tiles from them.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  for y=-29,30 do building("wall","stone-wall",60,y) end
  local guns={gun(70,-8),gun(70,8)}
  local t=op.field_notes.trail
  local result=step(s,op,u,90,false)
  equal(#t.turrets,2,"turrets seen behind the walls")
  assert(result and result.position and op.field_notes.stage=="out","The scout did not re-plan its leg")
  for _,g in ipairs(guns) do
    assert(dist(result.position,g.position)>=26^2-1e-6,"The new walk ends within reach + 8 of a gun behind the walls")
  end
end
print("PASS a wall-saturated view still shows the turrets behind it")

-- A turret the trip saw earlier still covers a factory that comes into view
-- without it: the factory is no unguarded news and does not turn the scout home.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  local t=op.field_notes.trail
  t.turrets={{id=999,position=point(88),reach=18}}
  local factory=building("assembling-machine","assembling-machine-1",73,0)
  step(s,op,u,90,false)
  assert(op.field_notes.cards[1] and op.field_notes.cards[1].id==factory.unit_number,"The factory was not seen")
  assert(t.ended~="objective","A factory in the reach of a turret seen earlier turned the scout home")
end
print("PASS an objective covered by a turret seen earlier is no reason to turn home")

-- A turret scan that fills its 64-turret guard is blind: the scout turns home.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  for y=-32,31 do gun(55,y) end
  step(s,op,u,90,false)
  local t=op.field_notes.trail
  assert(op.field_notes.stage~="out" and t.ended=="blind","A blind turret scan did not turn the scout home")
end
print("PASS a full turret scan turns the scout home")

-- One cover list per scan gives every card the front, risk and gun counts
-- the full mixed scan gave it, on a saturated scene of guns, walls and machines.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  local contacts=require("field.contact_map")
  for _,y in ipairs{-12,-4,4,12} do gun(66,y) end
  for y=-10,9 do building("wall","stone-wall",62,y) end
  for x=50,59 do
    for y=-1,1 do building("assembling-machine","assembling-machine-1",x,y*3) end
  end
  observer=u
  local seen=contacts.scout_contacts(u,40)
  observer=nil
  assert(#seen>=48,"The scene does not fill the mixed scan")
  local before,look,shown={},contacts.look_from(u,40),{}
  for _,e in ipairs(seen) do
    if contacts.in_look(look,e) then shown[#shown+1]=e end
  end
  local rows=contacts.cover_rows(look,shown)
  for _,e in ipairs(units) do
    if e.type=="assembling-machine" then
      observer=u
      local front,risk,count=contacts.front_in(look,e,rows,true)
      observer=nil
      before[e.unit_number]={front=front,risk=risk,guns=count}
    end
  end
  step(s,op,u,90,false)
  local cards,guarded=op.field_notes.cards,0
  assert(#cards==24,"The scan did not fill the trip's cards")
  for _,card in ipairs(cards) do
    local old=assert(before[card.id],"A card has no full-scan reading")
    assert(card.front==old.front and card.risk==old.risk and card.guns==old.guns,
      "Card "..card.id.." changed: "..tostring(card.front).." vs "..tostring(old.front))
    if card.guns>0 then guarded=guarded+1 end
  end
  assert(guarded>0 and cards[1].front:sub(-1)=="+","The comparison saw no covered card or no partial scan")
end
print("PASS one cover list per scan keeps every card's front")

-- Part 2: offer, launch and release through the planner's real modules.
local fixture2=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local brood=require('campaign.brood')
local brood_units=require('campaign.brood_units')
local missions=require('field.missions')
local bridge=require('inference.map_session')
bridge.finished=function() end

local function world(difficulty)
  local f=fixture2()
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe({})
  f.map.is_chunk_generated=function() return true end
  f.map.get_pollution=function(p) return math.max(0,p.x+50) end
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  -- The plain nest stands upwind, where its chunk and the eight around it read 0.
  local plain=f.entity('unit-spawner','biter-spawner',-300,0,f.enemy)
  combat.on_spawned{spawner=nest}
  combat.on_spawned{spawner=plain}
  local rules=budget.rules{difficulty=difficulty,experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  rules.model_missions=true
  storage.fed_director=budget.new(0,rules)
  budget.advance(storage.fed_director,rules,120,combat.state())
  storage.fed_brood={research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},stock={},stock_size=0,local_count={},
    born=0,spent=0,research_spent=0,failed=0}
  local function scout(at,x)
    local u=f.entity('unit','fed-scout-biter-1',x,0,f.enemy)
    u.prototype={vision_distance=40,speed=.3}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    storage.fed_brood.stock[u.unit_number]={unit=u,origin=at.unit_number,home=at}
    return u
  end
  return {f=f,nest=nest,plain=plain,rules=rules,s=combat.state(),scout=scout}
end
local function trails(w,n,tick)
  local list={}
  for _,v in ipairs(intel.propose(w.s,n,tick,w.rules)) do if v.kind=='trail' then list[#list+1]=v end end
  return list
end

-- Medium offers a trail from a scent-list nest with a stocked scout; Easy never does.
do
  local w=world('medium')
  equal(#trails(w,w.nest,200),0,"a nest without a stocked scout offered a trail")
  local far=w.scout(w.nest,25)
  equal(#trails(w,w.nest,200),0,"a scout outside the guard area stocked a trail")
  far.position=point(3)
  local v=trails(w,w.nest,200)[1]
  assert(v and v.id=='trail:'..w.nest.unit_number..':scent' and v.limit==1,"the trail lost its identity")
  w.scout(w.plain,-297)
  equal(#trails(w,w.plain,200),0,"a nest outside the scent list offered a trail")
  local easy=world('easy')
  easy.scout(easy.nest,3)
  equal(#trails(easy,easy.nest,200),0,"Easy offered a trail")
end
print("PASS trails are offered on Medium from scent nests with a stocked scout")

-- The launch takes the stocked scout and plans twelve legs out and back; the
-- scout's first damage is noted; the finished trip parks the scout at its nest.
do
  local w=world('hard')
  local u=w.scout(w.nest,3)
  local v=trails(w,w.nest,200)[1]
  local id,count=missions.launch(w.s,v,w.rules,200)
  assert(id and count==1,"the trail did not launch")
  local op=w.s.missions[id]
  assert(op.scout==u and u.commandable.parent_group==op.group,"the trail did not take the stocked scout")
  -- Twelve legs out and back, 768 tiles at the group pace 0.15: 7,168 ticks + 600.
  equal(op.deadline,200+7768,"trail deadline")
  assert(op.field_notes.trail and near(op.destination,point(35)),"the first leg does not lead up the gradient")
  assert(#brood.scouts(w.nest)==0,"a scout in a party was still offered")
  missions.wounded(w.s,{entity=u},op.group)
  assert(op.field_notes.hit,"the first damage was not noted")
  -- A turret that hits it twice from beyond its reach: the trip carries that home.
  local shots=require('compat.defences').shots()
  shots.lengths,shots.stray={['long-cannon']={1.5}},{['long-cannon']={}}
  for i,off in ipairs{50,51} do
    missions.wounded(w.s,{entity=u,tick=200+120*i,damage_type={name='physical'},cause={valid=true,unit_number=77,name='long-cannon',type='ammo-turret',force=game.forces.player,
      force_index=1,prototype={attack_parameters={range=36}},position={x=u.position.x+off,y=0}}},op.group)
  end
  assert(op.field_notes.reaches['long-cannon'].factor==1.5,"the scout did not feel how far the turret fires")
  missions.suspend(w.s,260)
  assert(not w.s.missions[id] and not u.commandable.parent_group,"the trip did not release its scout")
  assert(brood_units.standby(u,u.commandable.command),"the released scout does not wait at its nest")
  equal(brood.take_scout(w.nest),u,"the released scout is not stocked again")
end
-- In the reach of a gun nobody can keep out of, as the laser artillery of Krastorio 2 (2.1.5), it leaves all the same, and
-- takes along how far its base felt guns to fire.
do
  local w=world('hard')
  w.scout(w.nest,3)
  local LASER='kr-laser-artillery-turret'
  local proto={is_building=true,attack_parameters={range=224}}
  prototypes.entity[LASER]=proto
  w.f.entity('electric-turret',LASER,20,20,w.f.player).prototype=proto
  require('field.bases').book(w.s,w.nest).reaches={['gun-turret']={factor=1.25,tick=100}}
  local id=missions.launch(w.s,trails(w,w.nest,200)[1],w.rules,200)
  local t=id and w.s.missions[id].field_notes.trail
  assert(t and near(w.s.missions[id].destination,point(35)) and #t.turrets==0,"the scout keeps out of a gun that covers the country")
  assert(t.reaches['gun-turret'].factor==1.25,"the scout was not told how far guns fire")
end
print("PASS a trail takes a stocked scout, plans its budget and releases the scout")

-- A drafted trail whose scout finds no ground to walk out over, as on the
-- megabase island, does not launch: the scout stays stocked, the recon
-- credits stay in the bank for the scouts the colony then breeds, and the funnel
-- counts the trail as unlaunched.
-- Its origin then offers no trail for one credit period (R71).
do
  local w=world('medium')
  local u=w.scout(w.nest,3)
  local planner=require('campaign.operation_planner')
  local funnel=require('field.funnel')
  local top_up=brood.top_up_scouts
  local bred=0
  brood.top_up_scouts=function() bred=bred+1 end
  local opts={difficulty='medium',experience=false}
  local state=storage.fed_director
  state.recon_credits,state.grace_until=3,0
  w.f.map.entity_prototype_collides=function() return true end
  -- The trail takes the reconnaissance place once the scent list holds the nest.
  local tick=210
  while #trails(w,w.nest,tick)==0 do
    tick=tick+60
    assert(tick<=630,"no trail on offer")
    budget.advance(state,w.rules,tick,w.s)
  end
  assert(not planner.launch(assert(budget.offer(state,w.rules,tick,0,false)),tick),"a trail without ground launched")
  brood.top_up_scouts=top_up
  equal(bred,1,"scouts bred while no mission leaves")
  local c=funnel.status()
  assert(c.recon_unlaunched==1 and c.by_kind.recon_unlaunched.trail==1 and c.recon_launched==0,
    "the trail that did not launch was not counted")
  assert(state.recon_credits==3 and brood.take_scout(w.nest)==u and next(w.s.missions)==nil,
    "the unlaunched trail spent its credit or kept its scout")
  w.f.map.entity_prototype_collides=function() return false end
  local held=tick+1800
  for _,at in ipairs{tick+1,held-1} do
    equal(#trails(w,w.nest,at),0,"the origin offered a trail "..(at-tick).." ticks after an unlaunched one")
  end
  local entry=w.s.nests[w.s.index[w.nest.unit_number]]
  equal(entry.trail_held_until,held,"the hold on the registry entry")
  equal(#trails(w,w.nest,held),1,"the origin offered no trail once the credit period passed")
  -- A save from before the hold has none: the trail is offered.
  entry.trail_held_until=nil
  equal(#trails(w,w.nest,tick+1),1,"an origin without a hold offered no trail")
end
print("PASS a trail that does not launch is counted as unlaunched and holds its origin's trails")

-- Every other reconnaissance kind takes a stocked scout of its nest first and
-- an ordinary unit when none is stocked; the scout goes back to stock after.
do
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local played={scout={'easy','medium'},relay={'hard'},search={'medium'},probe={'medium'}}
  for _,kind in ipairs{'scout','relay','search','probe'} do
    for _,difficulty in ipairs(played[kind]) do
      for _,stocked in ipairs{true,false} do
        local w=world(difficulty)
        for _=1,4 do w.f.guard(w.nest,'small-biter') end
        local u=stocked and w.scout(w.nest,3)
        local v={source='intel',nest=w.nest,kind=kind,position=point(60),id=kind..':'..w.nest.unit_number..':t',
          pursuit=kind..':t',label=kind,limit=1}
        local label=kind..' on '..difficulty..(stocked and ' with' or ' without')..' a stocked scout'
        local id,count=missions.launch(w.s,v,w.rules,200)
        assert(id and count==1,label..' did not launch')
        local op=w.s.missions[id]
        if stocked then
          assert(op.scout==u and #op.group.members==1,label..' did not take the stocked scout alone')
          missions.suspend(w.s,260)
          equal(brood.take_scout(w.nest),u,label..': the scout was not stocked again')
        else
          equal(op.scout.name,'small-biter',label..': carrier')
        end
      end
    end
  end
  intel.eligible=eligible
end
print("PASS other reconnaissance prefers a stocked scout and falls back to an ordinary unit")

-- After repeated failures the engine dissolves a scout's group while the scout
-- lives. The trip re-forms around the scout and its living escort under the
-- new group, keeps its booking, counts one failed command and, past its two
-- re-issues, observes where it stands. It records no lost route.
do
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local w=world('medium')
  for _=1,4 do w.f.guard(w.nest,'small-biter') end
  local u=w.scout(w.nest,3)
  local v={source='intel',nest=w.nest,kind='scout',position=point(60),id='scout:'..w.nest.unit_number..':t',
    pursuit='scout:t',label='scout',limit=1}
  local id=missions.launch(w.s,v,w.rules,200)
  local op=w.s.missions[id]
  local escort=w.f.guard(w.nest,'small-biter')
  op.group.add_member(escort)
  op.recruits[escort.unit_number]=true
  storage.fed_director.recon_booked[id]=2
  op.retry={point={x=op.command_point.x,y=op.command_point.y},reissues=2,kind='scout'}
  op.group.destroy()
  local live=missions.update(w.s,260,w.rules)
  local new=op.id
  assert(new~=id and w.s.missions[new]==op and not w.s.missions[id] and live[new],'the trip was not re-keyed to its new group')
  assert(op.group.valid and u.commandable.parent_group==op.group and escort.commandable.parent_group==op.group,
    'the new group lost the scout or its escort')
  assert(storage.fed_director.recon_booked[new]==2 and not storage.fed_director.recon_booked[id],'the booking did not follow the party')
  equal(storage.fed_funnel.by_kind.command_failures.scout,1,'the dissolution as a failed command')
  missions.update(w.s,330,w.rules)
  assert(w.s.missions[new] and op.field_notes.stage=='home' and op.destination.x<10,
    'the third failure did not make the scout observe where it stands and turn home')
  local book=require('field.bases').book(w.s,w.nest)
  assert(not book.lost_routes or #book.lost_routes==0,'a living scout filed a lost route')
  assert(not (storage.fed_funnel.recon_lost or storage.fed_funnel.recon_timeout),'a living scout counted as lost')
  -- A scout that cannot form a group ends the trip as group lost, without a loss.
  w.f.map.create_unit_group=function() end
  op.group.destroy()
  missions.update(w.s,400,w.rules)
  assert(not w.s.missions[new] and storage.fed_funnel.by_kind.recon_failed.scout==1 and not storage.fed_funnel.recon_lost,
    'a living scout without a group was not ended as group lost')
  intel.eligible=eligible
end
print("PASS a dissolved group re-forms around its living scout and keeps the trip")

-- Ruling R73, the 2.1 megabase stall: on the way home a walk to a trail point
-- completes with the group centre 6.9 tiles from the point and the scout 17
-- tiles behind it, and walks to the same point complete at once without
-- moving the scout. The trail point counts as reached, a party whose centre
-- stopped short re-forms around its scout after two such walks and goes on
-- to the next point, and the party never stands without a command.
do
  local retry=require('field.command_retry')
  -- The fixture's defines lack the engine's group states and walk results.
  local function engine_states()
    defines.group_state=defines.group_state or {moving=1,finished=4}
    defines.behavior_result=defines.behavior_result or {fail=1,success=2,deleted=3}
  end
  local function homebound(w,offered)
    engine_states()
    local u=w.scout(w.nest,3)
    local v=offered and offered(w) or trails(w,w.nest,200)[1]
    local id=assert(missions.launch(w.s,v,w.rules,200),'the '..v.kind..' did not launch')
    local op=w.s.missions[id]
    local t=op.field_notes.trail
    t.legs={point(32),point(64),point(96),point(128)}
    op.field_notes.stage,t.ended,t.back='back','perimeter',2
    -- The walk to the trail point at 64 started where the scout stands, 17 tiles behind it.
    op.destination,op.command_point,op.walk_from=point(64),point(64),point(64+17)
    u.position=point(64+17)
    return u,op
  end
  -- The engine finishes the walk: no command, the group parked at centre.
  local function finished(op,u,centre,scout)
    op.group.command,op.group.state=nil,defines.group_state.finished
    op.group.position,u.position=point(centre),point(scout)
    retry.on_completed{unit_number=op.id,result=defines.behavior_result.success,tick=0,was_distracted=false}
  end
  local eligible=intel.eligible
  intel.eligible=function() return true end
  -- (a) The centre within 10 tiles: the point is reached and the scout walks on.
  local w=world('hard')
  local u,op=homebound(w)
  finished(op,u,64+6.9,64+17)
  missions.update(w.s,1000,w.rules)
  assert(near(op.destination,point(32)) and op.group.command and op.group.command.destination.x==32,
    'a trail point the group reached with its scout 17 tiles behind was not passed')
  -- (b) The centre stopped short: two walks that leave the scout where it
  -- stands re-form the party around the scout, which walks on to the next point.
  w=world('hard')
  u,op=homebound(w)
  local first=op.id
  for i,tick in ipairs{1000,1060} do
    finished(op,u,64+12,64+17)
    missions.update(w.s,tick,w.rules)
    if i==1 then
      assert(op.id==first and near(op.destination,point(64)) and op.group.command,
        'the first walk that left the scout in place was not walked again')
    end
  end
  assert(op.id~=first and w.s.missions[op.id]==op and u.commandable.parent_group==op.group,
    'the stalled party did not re-form around its scout')
  assert(near(op.destination,point(32)) and op.group.command and op.group.command.destination.x==32,
    'the re-formed party did not go on to the next trail point')
  equal(storage.fed_funnel.by_kind.command_failures.trail,1,'the stall as one failed command')
  -- A scout that moved between the walks is no stall.
  w=world('hard')
  u,op=homebound(w)
  first=op.id
  for i,tick in ipairs{1000,1060} do
    finished(op,u,64+12,64+17-i*2)
    missions.update(w.s,tick,w.rules)
  end
  assert(op.id==first and near(op.destination,point(64)),'a scout that kept moving was re-formed')
  -- (c) A party whose last walk ended with no next order gets one, at most
  -- every 60 ticks. Only a trail or an escort party gets it.
  local function idle(w,op,tick)
    op.group.command,op.group.state=nil,defines.group_state.finished
    missions.update(w.s,tick,w.rules)
    return op.group.command
  end
  w=world('hard')
  u,op=homebound(w)
  op.approaches=3
  op.group.position,u.position=point(64+12),point(64+17)
  local command=idle(w,op,1000)
  assert(command and command.destination.x==64,'a trail party stood without a command')
  assert(not idle(w,op,1059),'a trail party was walked again 59 ticks after its last idle walk')
  command=idle(w,op,1060)
  assert(command and command.destination.x==64,'a trail party stood without a command 60 ticks after its last idle walk')
  -- An escort party, offered after two close losses, walks again the same way.
  local function escort(w)
    for _=1,4 do w.f.guard(w.nest,'small-biter') end
    w.rules.recruit_limit=6
    local sector=require('field.contact_map').sector(w.nest.position)
    require('field.bases').book(w.s,w.nest).lost_routes={{heading=30,sector=sector,seen=150},{heading=0,sector=sector,seen=100}}
    for _,v in ipairs(intel.propose(w.s,w.nest,200,w.rules)) do if v.kind=='escort' then return v end end
    error('no escort was offered after two close losses')
  end
  w=world('hard')
  u,op=homebound(w,escort)
  assert(op.spec.kind=='escort' and #op.group.members>1,'the escort party did not form')
  op.approaches=3
  op.group.position,u.position=point(64+12),point(64+17)
  command=idle(w,op,1000)
  assert(command and command.destination.x==64,'an escort party stood without a command')
  assert(not idle(w,op,1059),'an escort party was walked again 59 ticks after its last idle walk')
  command=idle(w,op,1060)
  assert(command and command.destination.x==64,'an escort party stood without a command 60 ticks after its last idle walk')
  -- A short scouting party that stands without an order is left to its own
  -- arrival rules: no idle walk.
  w=world('hard')
  engine_states()
  for _=1,4 do w.f.guard(w.nest,'small-biter') end
  w.scout(w.nest,3)
  local v={source='intel',nest=w.nest,kind='scout',position=point(60),id='scout:'..w.nest.unit_number..':t',
    pursuit='scout:t',label='scout',limit=1}
  local id=assert(missions.launch(w.s,v,w.rules,200),'the scouting trip did not launch')
  op=w.s.missions[id]
  op.approaches=3
  assert(not idle(w,op,1000),'a short scouting party was given an idle walk')
  intel.eligible=eligible
end
print("PASS a trail scout lagging behind its group passes its trail points, a stalled party re-forms, a standing trail party walks again at most every 60 ticks")

-- Ruling R96, the 2.1 megabase stand: on its way home the scout stands inside
-- a seen gun's reach + 8 and backs out. In both engines a group's walk ends
-- up to 7 tiles short of its point, so a back-out walk to the first tile
-- outside the margin (4 tiles here, 6 on the megabase) completed at once and
-- left the scout where it stood; judged from there, it got the same point
-- again. The back-out walk now runs a perimeter step at least. A scout left
-- where the walk began behind a group that finished short of the point is
-- given the same point again, and the re-walk does not move it either: the
-- group's arrival is no arrival of the scout. The second such walk is a
-- stall, and the party re-forms around its scout and walks out.
do
  local retry=require('field.command_retry')
  local function inside_gun(w,scout_at)
    -- The fixture's defines lack the engine's group states and walk results.
    defines.group_state=defines.group_state or {moving=1,finished=4}
    defines.behavior_result=defines.behavior_result or {fail=1,success=2,deleted=3}
    local u=w.scout(w.nest,3)
    local id=assert(missions.launch(w.s,trails(w,w.nest,200)[1],w.rules,200),'the trail did not launch')
    local op=w.s.missions[id]
    local t=op.field_notes.trail
    t.legs={point(32),point(64),point(96),point(128)}
    t.turrets={{id=999,name='gun-turret',position=point(70,20),reach=18}}
    op.field_notes.stage,t.ended,t.back='back','perimeter',2
    op.destination,op.command_point=point(64),point(64)
    u.position=scout_at
    -- The walk to the trail point at 64 is under way.
    op.group.command={type=defines.command.go_to_location,destination=point(64)}
    op.group.position=point(scout_at.x,scout_at.y)
    return u,op
  end
  local function finished(op,u,centre,scout)
    op.group.command,op.group.state=nil,defines.group_state.finished
    op.group.position,u.position=point(centre.x,centre.y),point(scout.x,scout.y)
    retry.on_completed{unit_number=op.id,result=defines.behavior_result.success,tick=0,was_distracted=false}
  end
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local w=world('hard')
  local here=point(81,0)
  local u,op=inside_gun(w,here)
  missions.update(w.s,1000,w.rules)
  local out=op.destination
  local gun=op.field_notes.trail.turrets[1].position
  assert(not near(out,point(64)) and dist(out,gun)>=26^2-1e-3,'the scout inside the gun\'s reach + 8 did not back out')
  assert(dist(out,here)>=16^2-1e-3,'the back-out walk is shorter than a perimeter step: '..math.sqrt(dist(out,here)))
  -- The group finishes 7 tiles short of the point; the scout stays put.
  local d=math.sqrt(dist(out,here))
  local short=point(out.x-(out.x-here.x)*7/d,out.y-(out.y-here.y)*7/d)
  local first=op.id
  for _,tick in ipairs{1015,1030,1045,1060} do
    if op.id~=first then break end
    finished(op,u,short,here)
    missions.update(w.s,tick,w.rules)
  end
  assert(op.id~=first and w.s.missions[op.id]==op and u.commandable.parent_group==op.group,
    'a scout left behind a group that finished its back-out walk stood: its party was not re-formed')
  assert(near(op.group.position,here) and near(op.destination,out) and op.group.command
    and near(op.group.command.destination,out),'the re-formed party does not walk its scout out of the margin')
  equal(storage.fed_funnel.by_kind.command_failures.trail,1,'the stall as one failed command')
  -- A scout that stands with no way at all is at the point it was given: its
  -- walks complete where it stands, and that is no stall.
  w=world('hard')
  u,op=inside_gun(w,here)
  op.field_notes.trail.turrets={{id=999,name='gun-turret',position=point(70,20),reach=18},
    {id=998,name='gun-turret',position=point(92,-20),reach=18},{id=997,name='gun-turret',position=point(100,10),reach=18}}
  game.tick=1000
  missions.update(w.s,1000,w.rules)
  assert(near(op.destination,here),'the scene needs a scout with no way at all')
  first=op.id
  for _,tick in ipairs{1015,1030,1045,1060} do
    finished(op,u,here,here)
    missions.update(w.s,tick,w.rules)
  end
  assert(op.id==first,'a scout standing at its own point was re-formed')
  -- After 600 ticks of that it dashes home by the way that the fewest turrets fire on, and what it
  -- knows of them turns it back no more.
  local shut=trip_caution.clear
  trip_caution.clear=function() return false end
  local left
  for tick=1075,1900,15 do
    game.tick=tick
    finished(op,u,here,here)
    -- A walk that it finds once and that brings it nowhere, to a trail point or round, does not start its time anew.
    local found=tick==1300 or tick==1360
    trip_caution.clear=function(...) return found and (select('#',...)==5)==(tick==1300) end
    missions.update(w.s,tick,w.rules)
    assert(not found or not near(op.destination,here),'the scene needs a walk')
    trip_caution.clear=function() return false end
    if not (found or near(op.destination,here)) then left=tick break end
  end
  assert(left and left>=1600 and left<=1630,'a scout without a way stands until '..tostring(left))
  local t=op.field_notes.trail
  local corners=t.dash
  assert(#corners>0,'the scene needs a dash with corners')
  assert(not trip_caution.astray(t,{point(75,15)},here,point(60,-20)),'on its dash it is led astray')
  t.dash=nil
  assert(trip_caution.astray(t,{point(75,15)},here,point(60,-20)),'the scene needs a place that leads astray')
  t.dash=corners
  -- A clear walk at a corner would lead it back between them.
  trip_caution.clear=function() return true end
  for _=1,20 do
    if op.field_notes.stage=='home' then break end
    local goal=point(op.destination.x,op.destination.y)
    game.tick=game.tick+15
    op.group.position,u.position=point(100,2),point(100,2)
    missions.update(w.s,game.tick,w.rules)
    assert(near(op.destination,goal),'the reach it dashes through turned the scout back')
    finished(op,u,goal,goal)
    game.tick=game.tick+15
    local onward=corners[1]
    missions.update(w.s,game.tick,w.rules)
    assert(op.field_notes.stage=='home' or near(op.destination,onward),'it leaves its dash')
  end
  assert(op.field_notes.stage=='home' and #t.dash==0,'its dash does not lead home')
  trip_caution.clear=function() return false end
  u.position,op.group.position=point(70,10),point(70,10)
  game.tick=game.tick+15
  missions.update(w.s,game.tick,w.rules)
  assert(op.field_notes.stage=='home','its last walk is judged by the turrets')
  trip_caution.clear=shut
  -- A scout that jitters under a tile gets a back-out point a little apart
  -- each time (M-3): within a tile it is the same point, and a stall.
  w=world('hard')
  u,op=inside_gun(w,here)
  missions.update(w.s,1000,w.rules)
  first=op.id
  local points={}
  for i,tick in ipairs{1015,1030,1045,1060} do
    if op.id~=first then break end
    points[i]=point(op.destination.x,op.destination.y)
    local at=point(here.x+0.3*i,here.y)
    local p=op.destination
    finished(op,u,point(p.x-(p.x-at.x)*7/16,p.y-(p.y-at.y)*7/16),at)
    missions.update(w.s,tick,w.rules)
  end
  assert(points[2] and not near(points[1],points[2]),'the scene needs back-out points a little apart')
  assert(op.id~=first and u.commandable.parent_group==op.group,
    'a scout jittering under a tile behind its finished group was not re-formed')
  intel.eligible=eligible
end
print("PASS a scout backs out a perimeter step at least; one behind a group that finished short is re-formed and walks out, also when it jitters; one with no way stands for 600 ticks and dashes home")

-- The base dissolves while its trail is out: the trip ends as origin
-- unavailable, without a loss and without an error.
do
  local w=world('hard')
  local u=w.scout(w.nest,3)
  local id=missions.launch(w.s,trails(w,w.nest,200)[1],w.rules,200)
  assert(id,'the trail did not launch')
  local reasons={}
  bridge.finished=function(_,_,_,_,_,summary) reasons[#reasons+1]=summary end
  require('field.bases').remove(w.s,w.nest.unit_number)
  w.nest.valid=false
  assert(not missions.update(w.s,230,w.rules)[id] and not w.s.missions[id],'the trip outlived its base')
  assert(reasons[1]:find('origin unavailable',1,true),'the trip did not end as origin unavailable')
  assert(storage.fed_funnel.by_kind.recon_failed.trail==1 and not storage.fed_funnel.recon_lost,'the ended trip counted as a loss')
  assert(not u.commandable.parent_group,'the scout stayed in a dead party')
  bridge.finished=function() end
end
print("PASS a base dissolving mid-trip ends the trail as origin unavailable")

-- The planner sends the trail on a recon slot although the nest has no ordinary
-- unit to spare. The stocked scout can also carry the nest's frontier scouting,
-- but while the trail is available it takes the single reconnaissance place
-- on every draft (R70); without it the frontier scouting has the place again.
do
  local planner=require('campaign.operation_planner')
  local colonies=require('campaign.colonies')
  colonies.propose=function() return {} end
  bridge.request=function(role) error('the '..role..' model was asked for a mission') end
  bridge.take=function() end
  local tried={}
  local launch=missions.launch
  missions.launch=function(_,v) tried[#tried+1]=v.id return 90,1 end
  local w=world('medium')
  w.scout(w.nest,3)
  local account=storage.fed_director
  account.income_tick,account.recon_credits=630,2
  local offer=assert(budget.offer(account,w.rules,630,0,false,0))
  assert(offer.recon_open,'the scene has no recon slot')
  local id='trail:'..w.nest.unit_number..':scent'
  local play={difficulty='medium',experience=false}
  for i,tick in ipairs{630,690,750} do
    planner.launch(offer,tick)
    assert(#tried==i and tried[i]==id,'the trail did not take the reconnaissance place at tick '..tick..': '..table.concat(tried,','))
  end
  account.scent={}
  planner.launch(offer,810)
  assert(#tried==4 and tried[4]:find('^scout:'..w.nest.unit_number..':'),
    'without a trail the draft did not send the scout-carried frontier scouting')
  missions.launch=launch
end
print("PASS the planner sends a trail from a scent nest without spare recruits")

-- Ruling R79, all scouts must survive: a search led by a scout toward a goal
-- its base saw under a gun turret stops reach + 8 tiles from the turret on
-- the line to the goal, sees the goal from there and delivers its card.
do
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local w=world('medium')
  local u=w.scout(w.nest,3)
  local target=w.f.entity('assembling-machine','assembling-machine-2',110,0,w.f.player)
  target.status=defines.entity_status.working
  local book=require('field.bases').book(w.s,w.nest)
  book.cards={{id=target.unit_number,kind=target.type,name=target.name,position=point(110),origin=w.nest.unit_number,
    seen=100,delivered=100,hops=0,trail={},health=100,max_health=100,force_index=1,purpose_rank=5,front='G1L0F0W0T0',risk=1,guns=1}}
  book.defenses={{id=9900,name='gun-turret',type='ammo-turret',position=point(100,4),reach=18,seen=3000}}
  local v={source='intel',nest=w.nest,kind='search',position=point(110),id='search:'..w.nest.unit_number..':t',
    pursuit='card:'..target.unit_number,contact_id=target.unit_number,seen=100,label='search',limit=1}
  local id=assert(missions.launch(w.s,v,w.rules,4000),'the search did not launch')
  local op=w.s.missions[id]
  assert(op.scout==u,'the search is not led by the scout')
  local stand=op.destination
  local gap=math.sqrt((stand.x-100)^2+(stand.y-4)^2)
  assert(gap>=26-0.01 and stand.x<110,'the search walks into the seen turret\'s reach + 8: '..stand.x..','..stand.y)
  assert(math.abs(stand.y)<1e-6 and gap<26.6,'the stand-off is not the farthest clear point on the line: '..gap)
  -- Its time covers the way to the goal: the turret may turn out to be gone.
  equal(op.deadline,missions.deadline(220,deadlines.pace(op.group.members),4000),'the deadline of a search that stands off')
  -- At the stand-off the scout sees the goal 36 tiles away and turns home with it.
  op.group.position,u.position=point(stand.x,stand.y),point(stand.x,stand.y)
  missions.update(w.s,4600,w.rules)
  assert(op.field_notes.stage=='home' and op.field_notes.cards[1] and op.field_notes.cards[1].id==target.unit_number,
    'the search did not observe its goal from the stand-off')
  assert(not op.field_notes.missing,'a goal seen from the stand-off was reported missing')
  op.group.position,u.position=point(op.destination.x,op.destination.y),point(op.destination.x,op.destination.y)
  missions.update(w.s,5200,w.rules)
  assert(not w.s.missions[id],'the search did not end at home')
  equal(book.cards[1].seen,4600,'the delivered card')
  -- A turret first seen on the walk (the 15-tick read) moves the stand-off.
  book.defenses={}
  local gun=w.f.entity('ammo-turret','gun-turret',100,4,w.f.player)
  gun.prototype={is_building=true,attack_parameters={range=18}}
  v.id=v.id..':2'
  id=assert(missions.launch(w.s,v,w.rules,6000),'the second search did not launch')
  op=w.s.missions[id]
  assert(near(op.destination,point(110)),'with nothing seen the search goes to its goal')
  op.group.position,u.position=point(65),point(65)
  missions.update(w.s,6015,w.rules)
  gap=math.sqrt((op.destination.x-100)^2+(op.destination.y-4)^2)
  assert(gap>=26-0.01 and op.destination.x<75,'a turret seen on the walk did not stop the search outside reach + 8')
  -- A search carried by an ordinary unit (no scout in stock) keeps the same
  -- margin (2.1 megabase: two searches carried by spitters were lost).
  w.s.missions[id]=nil
  u.valid=false
  storage.fed_brood.stock={}
  for _=1,5 do w.f.guard(w.nest,'small-biter') end
  gun.valid=false
  book.defenses={{id=9900,name='gun-turret',type='ammo-turret',position=point(100,4),reach=18,seen=6000}}
  v.id=v.id..':3'
  id=assert(missions.launch(w.s,v,w.rules,6100),'the ordinary search did not launch')
  op=w.s.missions[id]
  assert(op.scout.name=='small-biter','the scene needs an ordinary carrier')
  gap=math.sqrt((op.destination.x-100)^2+(op.destination.y-4)^2)
  assert(gap>=26-0.01,"a search carried by an ordinary unit walked into a seen turret's reach + 8")
  -- A party that stands at its goal itself has arrived, whatever its stand-off.
  for _,m in ipairs(op.group.members) do m.position=point(110) end
  op.group.position=point(110)
  missions.update(w.s,6600,w.rules)
  assert(op.field_notes.stage=='home','a party at its goal did not count as arrived because of its stand-off')
  intel.eligible=eligible
end
print("PASS a search observes a goal under a seen turret from reach + 8 and delivers it, whoever carries it")

-- On its way a scout looks at colonies once per cycle, in phase 2 (spec 5.9.1).
do
  local colonies=require('campaign.colonies')
  local observe,eligible=colonies.observe,intel.eligible
  intel.eligible=function() return true end
  local w=world('medium')
  w.scout(w.nest,3)
  local looks,now={}
  colonies.observe=function() looks[#looks+1]=now end
  local id=assert(missions.launch(w.s,{source='intel',nest=w.nest,kind='scout',position=point(200),
    id='scout:'..w.nest.unit_number..':t',pursuit='scout:t',label='scout',limit=1},w.rules,0),'the scout did not launch')
  for tick=15,240,15 do
    now=tick
    missions.update(w.s,tick,w.rules)
    assert(w.s.missions[id] and w.s.missions[id].field_notes.stage=='out','the scout is not on its way at tick '..tick)
  end
  equal(table.concat(looks,' '),'30 90 150 210','ticks of the looks at colonies')
  colonies.observe,intel.eligible=observe,eligible
end
print("PASS a scout on its way looks at colonies once per cycle, in phase 2")
