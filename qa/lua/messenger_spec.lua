-- A messenger between two bases, and every other scout without a trail on its way home, keeps
-- out of the reach of the turrets it knows as a trail does. Measured on 2.1.28 (96 messengers
-- past a walled factory, scene wood): 77 gave up at the first turret beside the straight way,
-- 18 delivered, and 3 scouts died on the straight walk home that nobody watched.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local missions=require('field.missions')
local intel=require('field.intelligence')
local bridge=require('inference.map_session')
local bases=require('field.bases')
local exposure=require('field.walk_exposure')
local ended
bridge.finished=function(_,_,_,outcome,_,reason) ended={outcome=outcome,reason=reason} end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end

local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

-- Two bases 200 tiles apart; the first knows gun turrets at the places.
local function scene(guns,kind,spec)
  ended=nil
  local f=fixture()
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  defines.group_state={moving=1,finished=4}
  storage.fed_compatibility=require('compat.rules').describe({})
  f.map.get_pollution=function() return 0 end
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local far=f.entity('unit-spawner','biter-spawner',200,0,f.enemy)
  combat.on_spawned{spawner=nest}
  combat.on_spawned{spawner=far}
  local rules=budget.rules{difficulty='nightmare',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  rules.model_missions=true
  storage.fed_director=budget.new(0,rules)
  budget.advance(storage.fed_director,rules,120,combat.state())
  storage.fed_brood={research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},stock={},stock_size=0,local_count={},
    born=0,spent=0,research_spent=0,failed=0}
  local u=f.entity('unit','fed-scout-biter-1',3,0,f.enemy)
  u.prototype={vision_distance=40,speed=.3}
  u.commandable={set_command=function(c) u.commandable.command=c end}
  storage.fed_brood.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest}
  local s=combat.state()
  local book,base=bases.book(s,nest)
  local w={f=f,s=s,rules=rules,u=u,nest=nest,far=far,book=book,base=base,there=bases.of(s,far),guns={}}
  assert(w.there~=base,'the two nests are one base')
  for i,p in ipairs(guns) do
    local gun=f.entity('ammo-turret','gun-turret',p.x,p.y,f.player)
    gun.prototype={is_building=true,attack_parameters={range=18}}
    w.guns[i]=gun
    book.defenses[i]={id=gun.unit_number,name='gun-turret',type='ammo-turret',position=point(p.x,p.y),reach=18,seen=100}
  end
  function w.launch()
    local v={source='intel',nest=nest,kind=kind or 'relay',position=point(200),id='m',limit=1}
    if not kind then
      v.receiver=far
      v.payload={id=900,kind='lab',name='lab',position=point(100,150),origin=nest.unit_number,seen=150,hops=0,trail={nest.unit_number},purpose_rank=3}
    end
    for k,value in pairs(spec or {}) do v[k]=value end
    local eligible=intel.eligible
    intel.eligible=function() return true end
    w.id=assert(missions.launch(s,v,rules,200),'the trip did not leave')
    intel.eligible=eligible
    w.op=s.missions[w.id]
    w.tick=195
  end
  function w.at(p,centre)
    w.tick=w.tick+15
    u.position=point(p.x,p.y)
    w.op.group.position=point((centre or p).x,(centre or p).y)
    missions.update(s,w.tick,rules)
  end
  -- Walks from order to order until the test holds or the trip is over. No walk may come into
  -- a reach of a turret that stands.
  function w.walk(test)
    for _=1,60 do
      if not s.missions[w.op.id] or test and test() then return end
      local to=w.op.group.command and w.op.group.command.destination or w.op.destination
      for _,gun in ipairs(w.guns) do
        assert(not gun.valid or exposure.dist2(gun.position,u.position,to)>=(18+8)^2-1e-6,'a walk to '..to.x..','..to.y..' comes near a turret')
      end
      w.at(to)
    end
    error('the trip does not end')
  end
  return w
end
local function delivered(w)
  for _,card in ipairs(w.there.book.cards) do if card.id==900 then return true end end
  return false
end
local function status(key,kind)
  local row=storage.fed_funnel and storage.fed_funnel.by_kind[key]
  return row and row[kind] or 0
end

-- Round a turret on the straight way, there and back. The trip lasts until the scout is home.
do
  local w=scene{point(100)}
  w.launch()
  w.walk(function() return delivered(w) end)
  assert(delivered(w) and w.s.missions[w.op.id],'the messenger did not get round one turret, or was let go far from home')
  assert(dist(w.u.position,point(200))<8)
  w.walk()
  assert(ended.outcome=='success' and dist(w.u.position,point(0))<8 and status('recon_returned','relay')==1,'the messenger did not come home')
  assert(not w.base.unheard,'a base that was told counts as one no messenger reaches')
end
-- A turret nobody knew comes into sight on the way: from then on it goes round that too.
do
  local w=scene{point(100)}
  w.book.defenses={}
  w.launch()
  assert(math.abs(w.op.destination.y)<1e-6)
  for x=10,64,6 do w.at(point(x)) end
  assert(w.op.field_notes.stage=='out' and math.abs(w.op.destination.y)>8,'the messenger gives up at the first turret it sees')
  w.walk(function() return delivered(w) end)
  assert(delivered(w))
end
print('PASS a messenger goes round the turrets it knows and comes home round them')

-- A line it cannot get round within its way: it goes as far as is safe, comes home, and its base
-- sends none there again for a while. The report stays with the base.
do
  local line={}
  for y=-400,400,20 do line[#line+1]=point(100,y) end
  local w=scene(line)
  w.launch()
  w.walk()
  assert(ended.outcome=='failure' and dist(w.u.position,point(0))<8 and not delivered(w),'the messenger did not come home')
  assert(w.base.unheard and w.base.unheard[w.there.id],'the base does not know that its report did not arrive')
end
-- Lost on the way there it is one that was not heard; lost on the way back its report arrived.
for _,after in ipairs{false,true} do
  local w=scene{point(100)}
  w.launch()
  if after then w.walk(function() return delivered(w) end) end
  w.u.valid=false
  missions.update(w.s,w.tick+15,w.rules)
  assert(not w.s.missions[w.op.id] and (w.base.unheard~=nil)==not after and #w.book.lost_routes==1,'lost '..(after and 'after' or 'before')..' the delivery')
end
print('PASS a messenger that does not get through comes home, and its base knows')

-- The engine leads the centre into the reach: the group comes back to the scout, which takes
-- another walk, on the way there and on the way home.
for _,homeward in ipairs{false,true} do
  local w=scene{point(100,-40)}
  w.launch()
  if homeward then w.walk(function() return delivered(w) end) end
  local old,to,from=w.op.group,w.op.destination,homeward and 130 or 62
  w.op.walk_from=point(homeward and 134 or 58)
  w.at(point(from),point(homeward and 116 or 84,-26))
  assert(not old.valid and w.u.commandable.parent_group==w.op.group and dist(w.op.group.position,point(from))<1e-6,'the scout runs after its centre')
  assert(dist(w.op.destination,to)>8,'the messenger was sent the same way again')
end
print('PASS a messenger the engine leads astray takes another walk')

-- A search that saw its goal from beyond a turret comes home round one that stands on the
-- straight way back, and brings what it saw.
do
  local w=scene({point(60,30)},'search',{position=point(120,60),contact_id=77,seen=100})
  w.launch()
  w.u.position=point(120,60)
  w.op.field_notes.standoff=nil
  w.op.destination,w.op.command_point=point(120,60),point(120,60)
  w.op.group.set_command{type=defines.command.go_to_location,destination=point(120,60),radius=2}
  w.at(point(120,60))
  assert(w.op.field_notes.stage~='out','the search did not look')
  w.walk()
  assert(ended.outcome=='success' and dist(w.u.position,point(0))<8,'the search did not come home round the turret')
end
print('PASS every scout without a trail goes home round the turrets it knows')

-- A scout whose time is over far from home is let go. Alone it walks from corner to corner
-- round the turrets its party knew, and straight home where nothing stands between.
for _,between in ipairs{true,false} do
  local w=scene({point(100,between and 0 or 90)},'search',{position=point(180),contact_id=77,seen=100})
  defines.behavior_result={success=1,fail=2,deleted=3}
  local brood=require('campaign.brood')
  w.launch()
  w.u.position=point(180)
  w.op.overtime,w.op.deadline=true,w.tick+15
  missions.update(w.s,w.tick+15,w.rules)
  assert(ended.reason:find('mission deadline',1,true) and not w.s.missions[w.op.id])
  local walks=0
  while true do
    local command=assert(w.u.commandable.command,'the scout stands')
    local to=command.destination
    assert(exposure.dist2(w.guns[1].position,w.u.position,to)>=18^2,'the scout let go walks into a reach its party knew')
    w.u.position=point(to.x,to.y)
    w.u.commandable.command=nil
    brood.command_completed{unit_number=w.u.unit_number,result=defines.behavior_result.success,tick=w.tick}
    walks=walks+1
    if dist(w.u.position,point(0))<8 then break end
    assert(walks<20,'the scout does not come home')
  end
  assert((walks>1)==between and storage.fed_brood.stock[w.u.unit_number].homing.walked,'the way of a scout let go')
end
print('PASS a scout let go far from home walks round the turrets its party knew')

-- The parts one by one.
local way_home,trip_caution,route=require('field.way_home'),require('field.trip_caution'),require('field.route')
local retry_events=require('field.command_retry')

-- A walk of the group is over where it stands: the scout is to be asked for its next one.
local function finished(w,p)
  w.op.group.command,w.op.group.state=nil,defines.group_state.finished
  w.op.group.position,w.u.position=point(p.x,p.y),point(p.x,p.y)
  defines.behavior_result={success=1,fail=2,deleted=3}
  retry_events.on_completed{unit_number=w.op.id,result=defines.behavior_result.success,tick=w.tick,was_distracted=false}
end

-- The first walk already leads round, and the trip has the time of a way twice as long.
do
  local w=scene{point(100)}
  w.launch()
  assert(math.abs(w.op.destination.y)>8,'the messenger sets out straight at a turret its base knows')
  assert(w.op.deadline-200>=2*400/.15,'the time of a messenger ends on its way round')
end
-- The farthest corner in a clear line is taken, a leg is no longer than 32 tiles and no
-- shorter than 16: the engine calls a shorter walk done on the spot.
do
  local w=scene{point(100)}
  w.launch()
  local t={margin=8,turrets={{id=1,position=point(100),reach=18}}}
  local find=route.find
  local function toward(way)
    route.find=function() return {way=way} end
    local p=way_home.passage(t,w.u,point(200))
    route.find=find
    return p
  end
  w.u.position=point(40)
  local p=toward{point(40),point(41,-6),point(80,-60),point(200)}
  assert(math.abs(dist(p,point(40))-32)<1e-6 and math.abs((p.y)/(p.x-40)+1.5)<1e-6,'the leg does not lead to the farthest corner it can')
  p=toward{point(40),point(40,-9),point(130,-31),point(200)}
  assert(math.abs(p.x-40)<1e-6 and math.abs(p.y+16)<1e-6,'a leg of '..dist(p,point(40))..' tiles')
end
-- Half its time is for the way home.
do
  local w=scene{point(100)}
  w.launch()
  w.at(w.op.destination)
  assert(w.op.field_notes.stage=='out')
  w.op.started,w.op.deadline=0,2*w.tick+10
  w.at(w.op.destination)
  assert(w.op.field_notes.stage~='out' and w.base.unheard[w.there.id],'the messenger goes on until its time is over')
  assert(not w.op.field_notes.standoff,'the place it walked to on its way there still counts')
end
-- Near its nest a turret keeps the scout less far off: it would find no way in else.
do
  local w=scene({point(30)},'search',{position=point(0,120),contact_id=77,seen=100})
  w.launch()
  w.u.position=point(0,120)
  way_home.go_home(w.s,w.op,w.u)
  local turret=w.op.field_notes.caution.turrets[1]
  assert(turret.actual==18 and trip_caution.kept(w.op.field_notes.caution,turret)==22,'the turret near the nest')
end
-- On its way home it sees a turret nobody knew: it goes round it, and its base hears of it. One
-- the engine led astray is given another walk even where its home tile lies apart from the nest.
do
  local w=scene({},'search',{position=point(180),contact_id=77,seen=100})
  w.launch()
  w.u.position=point(180)
  w.op.group.set_command{type=defines.command.go_to_location,destination=w.op.destination,radius=2}
  w.at(point(180))
  assert(w.op.field_notes.stage=='home')
  local gun=w.f.entity('ammo-turret','gun-turret',100,0,w.f.player)
  gun.prototype={is_building=true,attack_parameters={range=18}}
  w.guns[1]=gun
  w.at(point(150))
  w.at(point(136))
  assert(w.op.field_notes.stage=='back' and math.abs(w.op.destination.y)>8,'the scout goes on into a reach it sees')
  w.walk()
  assert(#w.book.defenses==1,'the base does not hear of the turret')
end
do
  local w=scene({point(100,-60)},'search',{position=point(180),contact_id=77,seen=100})
  w.f.map.find_non_colliding_position=function(_,p) return point(p.x+10,p.y) end
  w.launch()
  w.at(point(180))
  assert(w.op.field_notes.stage=='home' and w.op.destination.x==10)
  w.op.walk_from=point(150)
  w.at(point(140),point(110,-37))
  assert(w.op.field_notes.stage=='home','a walk 7 tiles off the reach ended')
  w.at(point(140),point(108,-38))
  assert(w.op.field_notes.stage=='back' and dist(w.op.destination,point(10))>8,'the scout was sent the same way again')
end
-- Where every walk leads astray the scout stands, and tries them again.
do
  local w=scene({point(100)},'search',{position=point(180),contact_id=77,seen=100})
  w.launch()
  w.u.position=point(150)
  local c=w.op.field_notes.caution
  c.strayed={{from=point(150),to=point(0)}}
  local clear=trip_caution.clear
  trip_caution.clear=function() return false end
  game.tick=1000
  local result=way_home.go_home(w.s,w.op,w.u)
  assert(dist(result.position,point(150))<1e-6 and not c.strayed,'a scout without a way keeps the walks it does not take')
  -- For 600 ticks: then it dashes home. One that came more than 8 tiles away meanwhile has its 600 ticks anew.
  game.tick=1599
  assert(dist(way_home.go_home(w.s,w.op,w.u).position,point(150))<1e-6,'a scout dashes before its 600 ticks')
  w.u.position=point(159)
  game.tick=1600
  assert(dist(way_home.go_home(w.s,w.op,w.u).position,point(159))<1e-6,'the time it stood elsewhere counts')
  game.tick=2200
  -- The trip was over by then, and its time is made long enough for the way it takes.
  w.op.deadline=2200
  result=way_home.go_home(w.s,w.op,w.u)
  assert(dist(result.position,point(159))>8 and not way_home.guard(w.s,w.op,w.u,false),'a scout without a way stands for good')
  local length,from=0,w.u.position
  for _,p in ipairs{result.position,c.dash[1] or point(0),c.dash[2] or point(0),point(0)} do length,from=length+dist(from,p),p end
  assert(w.op.deadline>=2200+length/.15,'its time ends on the dash: '..w.op.deadline)
  -- A clear walk leads it back between them: it keeps to its dash.
  trip_caution.clear=function() return true end
  c.dash={point(120,40)}
  assert(dist(way_home.go_home(w.s,w.op,w.u).position,point(120,40))<1e-6,'it leaves its dash')
  trip_caution.clear=clear
end
-- Where the engine leads every walk that it finds astray at once, it does not try them until its time is over.
do
  local w=scene({point(100)},'search',{position=point(180),contact_id=77,seen=100})
  w.launch()
  w.u.position=point(150)
  local c,dashed=w.op.field_notes.caution,nil
  for tick=1000,3000,15 do
    game.tick=tick
    local p=way_home.go_home(w.s,w.op,w.u).position
    if c.dash then dashed=tick break end
    if dist(p,w.u.position)>1 then
      w.op.destination=p
      way_home.stray(w.op,w.u)
    end
  end
  assert(dashed and dashed>=1600 and dashed<2000,'led astray on each walk it dashes at '..tostring(dashed))
end
-- A turret it sees only on its dash: it works out the rest of the way anew, and one it knew changes nothing.
do
  local w=scene({point(100)},'search',{position=point(180),contact_id=77,seen=100})
  w.launch()
  w.u.position=point(150)
  local notes=w.op.field_notes
  local c=notes.caution
  c.dash={}
  local home=way_home.go_home(w.s,w.op,w.u)
  assert(notes.stage=='home' and dist(home.position,point(0))<1e-6)
  c.turrets={}
  local function see(id,x) trip_caution.sight(notes,{sight=40,{id=id,name='gun-turret',type='ammo-turret',position=point(x),reach=18}},w.nest.position) end
  see(9001,114)
  local round=way_home.guard(w.s,w.op,w.u,false)
  assert(round and notes.stage=='back' and math.abs(round.position.y)>18,'on its dash it runs into a turret that it sees only then')
  assert(not way_home.guard(w.s,w.op,w.u,false),'it works out its way again and again')
  see(9001,114)
  assert(not way_home.guard(w.s,w.op,w.u,false),'a turret it knew turns it from its dash')
end
-- A search the engine leads astray on its way there looks from nearer or elsewhere.
do
  local w=scene({point(100,-40)},'search',{position=point(180),contact_id=77,seen=100})
  w.launch()
  w.op.walk_from=point(58)
  w.at(point(62),point(84,-26))
  assert(dist(w.op.destination,point(180))>8,'the search was sent the same way again')
end
-- A walk that is done without moving the messenger is not given a third time.
do
  local w=scene{point(100)}
  w.launch()
  local to=w.op.destination
  for _=1,3 do
    local here=point(w.u.position.x,w.u.position.y)
    finished(w,here)
    w.at(here)
  end
  assert(dist(w.op.destination,to)>8,'the messenger stands before the same walk for ever')
end
-- Alone, at a corner near its home tile, it still has the rest of its way, and it keeps off the
-- actual reach of a turret its party counted with less.
do
  local w=scene({point(100)},'search',{position=point(180),contact_id=77,seen=100})
  defines.behavior_result={success=1,fail=2,deleted=3}
  w.launch()
  w.u.position=point(180)
  local turret=w.op.field_notes.caution.turrets[1]
  turret.reach,turret.actual=0,18
  w.op.overtime,w.op.deadline=true,w.tick+15
  missions.update(w.s,w.tick+15,w.rules)
  local homing=storage.fed_brood.stock[w.u.unit_number].homing
  assert(homing.via and #homing.via>0,'the scout let go walks into the actual reach')
  homing.via={point(6,40)}
  homing.tile=point(3)
  w.u.position=point(5,2)
  w.u.commandable.command=nil
  require('campaign.brood').command_completed{unit_number=w.u.unit_number,result=defines.behavior_result.success,tick=w.tick}
  assert(not homing.walked and homing.failed_at,'a walk that did not reach its corner counts as the way home')
end
print('PASS the walks of a scout without a trail, one by one')
