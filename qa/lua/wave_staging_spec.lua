-- Staging, hold, dispatch, merge and split (spec 5.2.4, 5.2.5,
-- 5.2.7, 5.2.9 default), with the Review Focus cases owned here.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={['fed-role-units']={value='on'}}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.enemy.get_evolution_factor=function() return 0 end
f.map.peaceful_mode=false
-- A thin haze lies everywhere: a pollution trail has something to follow (ruling R5),
-- and as every heading reads alike it leaves on the first one, east.
f.map.get_pollution=function() return 1 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={['fed-turret-priors']=f.priors,['fed-roles']={data={units={['fed-biter-5']={slots=10},['fed-mite']={slots=0.5}}}}}

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
-- Water where the case says; the standable search finds land within 8
-- tiles or nothing.
local water=function() return false end
f.map.entity_prototype_collides=function(_,p) return water(p) end
f.map.find_non_colliding_position=function(_,p,radius)
  if not water(p) then return {x=p.x,y=p.y} end
  for r=1,radius do
    for _,d in ipairs{{r,0},{-r,0},{0,r},{0,-r}} do
      local q={x=p.x+d[1],y=p.y+d[2]}
      if not water(q) then return q end
    end
  end
end

local waves=require('campaign.waves')
local budget=require('campaign.wave_budget')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_dispatch=require('campaign.wave_dispatch')
local wave_watch=require('campaign.wave_watch')
local staging=require('campaign.wave_staging')
local orders=require('campaign.wave_orders')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
local s=engagements.state()
-- The waves of these cases come in on the straight line or beside it: their lone guns have
-- an open side each, and a way round them is the matter of the last cases.
local route=require('field.route')
local find=route.find
route.find=function() end

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- Vanilla groups; every command is logged, add_member moves a unit as the
-- engine does, destroy() only unlinks.
local next_group=700
local destroyed=0
local function group_of(members,x,y)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.destroy=function()
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
    destroyed=destroyed+1
  end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    if old then
      for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
    end
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
  end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function units(x,y,count,name)
  local list={}
  for i=1,count do
    local u=f.entity('unit',name or 'small-biter',x,y,f.enemy)
    u.commandable={}
    u.die=function() error('the Director killed a unit') end
    list[i]=u
  end
  return list
end
local function vanilla(x,y,count,name) return group_of(units(x,y,count,name),x,y) end
local function move(g,p)
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
end
-- The group is adopted and sets out at once (mass: wave_cycle_spec).
local function gathered(g,tick) return f.sets_out(waves,g,tick) end
-- Returns the group the wave goes on in: a new one after the first failure of an order.
local function complete(g,tick,result)
  local wave,before=require('campaign.wave_roster').wave(g.unique_id),#g.log
  local was_valid=g.valid
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[result or 'success'],tick=tick}
  -- Binding rule: one next order in the same event, or the group unlinked.
  if wave and wave.group~=g then g,before=wave.group,0 end
  assert(not was_valid or not g.valid or (#g.log==before+1 and g.command),'a completion did not give exactly one order')
  return g
end
-- The group walked its order: it stands at the destination and reports.
local function arrive(g,tick)
  local c=g.command
  if c.type==defines.command.compound then c=c.commands[#c.commands] end
  if c.destination then move(g,c.destination) end
  complete(g,tick)
end
local function card(id,x,y,seen)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen or 0,purpose_rank=1}
end
local function gun(id,x,y,reach) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=reach or 18,seen=0} end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points=cards,defenses or {},{},nil
end
local function difficulty(name) require('campaign.map_rules').change('fed-difficulty',name) end
local function reset()
  wave_steps.dissolve_all('disabled')
  f.awaited(12)
  water=function() return false end
  difficulty('medium')
  game.map_settings.unit_group.max_unit_group_size=200
end
local function rules() return require('campaign.wave_budget').rules(require('campaign.map_rules').get()) end
local function never_on_water(g)
  for _,c in ipairs(g.log) do
    for _,x in ipairs(c.commands or {c}) do
      if x.destination then assert(not water(x.destination),'a wave was ordered onto water') end
    end
  end
end

-- Target size and hold deadline (5.2.4); the hold strategy is long on both
-- engines.
do
  local medium,nightmare={difficulty='medium'},{difficulty='nightmare'}
  assert(budget.target_slots(medium,0)==12 and budget.target_slots(medium,1)==48)
  game.map_settings.unit_group.max_unit_group_size=50
  assert(budget.target_slots(nightmare,1)==50,'the target size ignored max_unit_group_size')
  game.map_settings.unit_group.max_unit_group_size=200
  assert(budget.target_slots(nightmare,1)==112)
  for name,ticks in pairs{easy=1800,medium=3600,hard=5400,nightmare=7200} do
    assert(wave_dispatch.hold_deadline({difficulty=name},100)==100+ticks,name..' hold deadline')
  end
end
print('PASS target size and hold deadline by difficulty')

-- Staging lies outside reach + 12 of every seen turret, before the first the walk from the
-- base enters, nearest the goal.
-- Flanks are rotated 60 degrees around the goal and exist only on standable
-- ground and when less exposed than the direct approach.
do
  local seen={gun(1,180,0),gun(2,100,0)}
  local p=staging.point(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(p and math.abs(p.x-70)<1e-6 and p.y==0,'the staging point is not the nearest clear point before the turrets: '..p.x)
  for _,t in ipairs(seen) do assert(dist(p,t.position)>=t.reach+12-1e-6,'the staging point lies inside reach + 12') end
  -- A base that met guns of 45 tiles and more stages their reach + 12 before a goal where it knows of none (0.40),
  -- as the rocket turret of Rampant Arsenal (fork 1.0.4), not the laser artillery of Krastorio 2.
  prototypes.entity['kr-laser-artillery-turret']={attack_parameters={range=224}}
  for reach,x in pairs{[30]=160,[44]=160,[52]=136,[224]=160} do
    local met=gun(3,-300,-400)
    met.reach,met.name=reach,reach==224 and 'kr-laser-artillery-turret' or met.name
    assert(math.abs(staging.point(s,base.id,{x=200,y=0},'small-biter',{met}).x-x)<1e-6,'after a gun of '..reach)
    assert(math.abs(staging.point(s,base.id,{x=200,y=0},'small-biter',{met},12).x-188)<1e-6,'a stand-off given')
  end
  local c=staging.corridors(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(c.direct.exposure==2 and c.left and c.right and c.left.exposure==1 and c.right.exposure==1,'flanks missing')
  assert(math.abs(c.left.staging.x-175)<1e-6 and math.abs(c.left.staging.y+50*math.sin(math.rad(60)))<1e-6)
  water=function(q) return dist(q,c.left.staging)<12 end
  local wet=staging.corridors(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(wet.direct and not wet.left and wet.right,'a flank on water was kept')
  water=function() return false end
  -- Ground in an ungenerated chunk is no staging point: the search steps
  -- back along the line, past both turrets' reach + 12, into the generated chunk.
  f.map.is_chunk_generated=function(c) return not (c.x==4 and c.y==0) end
  local back=staging.point(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(back and back.x==70 and back.y==0,'a staging point in an ungenerated chunk')
  f.map.is_chunk_generated=function() return true end
  -- One that faces the goal fires on the walk behind it: the wave stages in its back, 12 tiles from its fire.
  local function faced(direction)
    local t=gun(3,100,0,30)
    t.arc=require('compat.weapons').edges({turn_range=1/3},direction)
    return staging.point(s,base.id,{x=200,y=0},'small-biter',{seen[1],t})
  end
  assert(faced(12).x==58 and faced(4).x==86,'it stages at '..faced(12).x..' and '..faced(4).x)
  -- Without the turret on the direct line the flanks are no less exposed.
  local plain=staging.corridors(s,base.id,{x=200,y=0},'small-biter',{seen[1]})
  assert(plain.direct and not plain.left and not plain.right,'a flank as exposed as direct was kept')
end
print('PASS staging outside reach + 12; flanks only on standable ground and less exposed')

-- A wave walks to its staging point, holds there while another is on its way to it with a
-- stop of 600 ticks renewed in every completion until its deadline, then
-- goes with its default plan (5.2.14): the seen turret covers the goal, so
-- the wave walks to the staging point (deaf, 8), kills the turret
-- (attack, distraction none), then attacks the goal (attack_area, 16,
-- by_enemy).
do
  reset()
  book({card(31,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  assert(wave.phase=='staging' and g.command.type==defines.command.go_to_location and g.command.destination.x==150)
  arrive(g,300)
  -- It fights back only: by_enemy its members leave for a turret they see 30
  -- tiles off, the distance a wave may hold at (engine-calls, holds).
  assert(wave.phase=='holding' and g.command.type==defines.command.stop and g.command.ticks_to_wait==600
    and g.command.distraction==defines.distraction.by_damage)
  for tick=900,3500,600 do
    complete(g,tick)
    assert(wave.phase=='holding' and g.command.type==defines.command.stop and g.command.ticks_to_wait<=600,'the hold was not renewed')
  end
  complete(g,3600)
  local walk=g.command
  assert(wave.phase=='dispatched' and wave.dispatch_slots==3,'the wave did not go at its deadline with what it has')
  assert(walk.type==defines.command.go_to_location and walk.destination.x==150 and walk.radius==8
    and walk.distraction==defines.distraction.none)
  local kill,strike=wave.steps[wave.step+1],wave.steps[wave.step+2]
  assert(kill.type=='attack' and kill.target_id==1 and kill.distraction=='none','the covering turret is not attacked first')
  -- It comes head-on: the reach beside the goal does not hold it back.
  assert(strike.type=='attack_area' and strike.destination.x==200 and strike.radius==16 and strike.distraction=='by_enemy')
  -- A wave that reaches its staging point after its deadline goes at once.
  local late=vanilla(5,0,3)
  local tardy=gathered(late,0)
  arrive(late,3700)
  assert(tardy.phase=='dispatched' and late.command.type==defines.command.go_to_location,'a wave past its deadline held')
  -- The poll's decision at the deadline goes the same way.
  local h=vanilla(5,0,3)
  local held=gathered(h,0)
  arrive(h,300)
  waves.decide(3540,rules())
  assert(held.phase=='holding')
  waves.decide(3600,rules())
  assert(held.phase=='dispatched' and h.command.type==defines.command.go_to_location,'decide did not send the wave at its deadline')
end
print('PASS a wave holds at staging until its deadline and goes with its default plan')

-- A wave stages 40 tiles before its target, or at its base where that is nearer.
do
  reset()
  local far,close=staging.point(s,base.id,{x=300,y=0},'small-biter',{}),staging.point(s,base.id,{x=30,y=0},'small-biter',{})
  assert(far.x==260 and close and close.x==0,'the staging point lies at '..far.x..' and '..tostring(close and close.x))
  assert(staging.point(s,base.id,{x=300,y=0},'small-biter',{},12).x==288,'the way before a hole')
end
print('PASS a wave keeps 40 tiles from a target it knows no turret of')

-- A walk is cut into legs the wave walks in at most 3,000 ticks at its
-- group pace, so no order outlives the 3,600-tick stale window.
do
  reset()
  book({card(32,900,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  local pace=0.2*0.5
  assert(#wave.steps==3,'a 900-tile walk was not cut into three legs')
  local from=g.position
  for i,step in ipairs(wave.steps) do
    assert(dist(from,step.destination)/pace<=3000+1e-6,'a leg takes longer than 3,000 ticks')
    from=step.destination
    if i<#wave.steps then arrive(g,i*3000) end
  end
  assert(wave.phase=='staging' and g.command.destination.x==860)
end
print('PASS every walk is cut into legs of at most 3,000 ticks')

-- A unit of another mod that cannot move makes its group's walk one leg.
do
  reset()
  book({card(32,900,0)})
  local g=vanilla(5,0,3)
  local u=g.members[2]
  u.name,u.prototype='medium-biter',setmetatable({speed=0},{__index=u.prototype})
  debug.sethook(function() error('the walk of a group that cannot move is cut without end') end,'',1e7)
  local wave=gathered(g,0)
  debug.sethook()
  assert(wave.phase=='staging' and #wave.steps==1)
end
print('PASS a group that cannot move gets one leg')

-- Two waves of one base for the same sector: the smaller merges into the
-- larger at the staging point by unit number; the donor is unlinked, never
-- killed; the merged wave keeps the earlier deadline. The merged wave that no
-- other is on its way to goes at once.
do
  reset()
  book({card(33,200,0)})
  local big=vanilla(5,0,5)
  local host=gathered(big,1000)
  arrive(big,1100)
  assert(host.phase=='holding')
  local small=vanilla(5,0,3)
  local donor=gathered(small,0)
  assert(donor.staging.x==host.staging.x and donor.target==host.target,'the second wave did not share the staging point')
  local moved_units={}
  for _,u in ipairs(small.members) do moved_units[#moved_units+1]=u.unit_number end
  local before=destroyed
  arrive(small,1200)
  assert(not small.valid and destroyed==before+1 and not wave_registry.state().records[donor.id] and donor.phase=='merged',
    'the donor was not unlinked')
  assert(host.slots==8 and #big.members==8,'the host did not take the donor units')
  for i=1,3 do
    assert(big.members[5+i].unit_number==moved_units[i],'the units did not move by unit number')
    assert(host.members[moved_units[i]]==big.members[5+i],'the host does not track a unit it took')
  end
  assert(host.hold_from==0 and host.hold_deadline==3600,'the merged wave did not keep the earlier deadline')
  assert(host.phase=='holding' and big.command.type==defines.command.stop)
  -- A larger arrival takes the holding wave in.
  local third=vanilla(5,0,9)
  local larger=gathered(third,1300)
  arrive(third,1400)
  assert(not big.valid and larger.slots==17 and larger.phase=='dispatched' and third.command.type==defines.command.compound,
    'the larger arrival did not take the holder in and go')
end
print('PASS the smaller wave merges into the larger at staging and keeps the earlier deadline')

-- A wave above 150 slots splits into two groups with the same target; the
-- second's first step follows 60 ticks later.
do
  reset()
  book({card(34,200,0)})
  local g=vanilla(5,0,16,'fed-biter-5')
  local wave=gathered(g,0)
  arrive(g,100)
  local second
  for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do
    local w=wave_registry.state().records[id]
    if w~=wave then second=w end
  end
  assert(wave.phase=='dispatched' and second and second.target==wave.target,'the 160-slot wave did not split')
  assert(second.aim==wave.target,'the second group does not know the target the wave came for')
  assert(wave.slots==80 and second.slots==80 and wave.dispatch_slots==80 and second.dispatch_slots==80)
  assert(g.command.type==defines.command.compound)
  local c=second.group.command
  assert(c.type==defines.command.stop and c.ticks_to_wait==60,'the second group did not wait 60 ticks')
  second.group.command=nil
  game.tick=160
  waves.on_command_completed{unit_number=second.id,result=defines.behavior_result.success,tick=160}
  assert(second.group.command.type==defines.command.compound)
end
print('PASS a wave above 150 slots splits; the second group follows 60 ticks later')

-- Merges and clutches may bring small units together: more units than
-- max_unit_group_size split as well, whatever their slots.
do
  for count,split in pairs{[200]=false,[202]=true} do
    reset()
    book({card(34,200,0)})
    local g=vanilla(5,0,count,'fed-mite')
    local wave=gathered(g,0)
    arrive(g,100)
    assert(wave.phase=='dispatched' and table_size(wave_registry.state().records)==(split and 2 or 1),count..' units of half a slot')
    assert(#g.members==(split and 101 or 200),'the wave leaves with '..#g.members..' of '..count..' units')
  end
end
print('PASS a wave of more units than max_unit_group_size splits')

-- A wave that learns at its staging point of a standing turret whose reach
-- covers the point stages again by the same rule, without fighting, at most
-- twice per target; then it goes (ruling N-3). Its hold is not renewed.
do
  local function staged(count)
    reset()
    book({card(38,200,0)},{gun(1,180,0)})
    local g=vanilla(5,0,count or 3)
    local wave=gathered(g,0)
    arrive(g,100)
    assert(wave.phase=='holding' and wave.staging.x==150)
    return wave,g
  end
  -- The new staging point is the nearest to the goal 30 tiles from both guns.
  local function moved(wave,g,x,what)
    local c=g.command
    assert(wave.phase=='staging' and wave.staging.x==x and c.type==defines.command.go_to_location
      and c.distraction==defines.distraction.none,what..': the wave did not stage again')
  end
  local function learn(id,x) base.book.defenses[#base.book.defenses+1]=gun(id,x,10) end
  local wave,g=staged()
  learn(2,123)
  waves.decide(160,rules())
  assert(wave.phase=='holding','a turret that does not reach the staging point moved the wave')
  base.book.defenses[2]=nil
  learn(2,150)
  base.book.defenses[2].destroyed=150
  waves.decide(220,rules())
  assert(wave.phase=='holding','a turret that fell moved the wave')
  -- From its base's book, at the minute.
  base.book.defenses[2].destroyed=nil
  local before=#g.log
  waves.decide(280,rules())
  moved(wave,g,121,'book')
  assert(#g.log==before+1,'staging again gave more than one order')
  arrive(g,400)
  assert(wave.phase=='holding' and wave.hold_deadline==3600 and g.command.type==defines.command.stop,'the wave does not hold again')
  -- As its hold is renewed, in that completion.
  learn(3,121)
  complete(g,1000)
  moved(wave,g,92,'completion')
  arrive(g,1100)
  assert(wave.phase=='holding')
  -- The third time it goes with what it has.
  learn(4,92)
  complete(g,1700)
  assert(wave.phase=='dispatched' and wave.dispatch_slots==3,'the wave staged a third time for its target')
  -- In a fight a group takes no order before that is over: it moves off, and goes at its deadline, in a new one.
  for _,row in ipairs{{160,'staging'},{3600,'dispatched'},{160,'holding'}} do
    wave,g=staged()
    if row[2]=='staging' then learn(2,150) end
    g.state=defines.group_state.attacking_distraction
    waves.decide(row[1],rules())
    assert(wave.phase==row[2] and (wave.group~=g)==(row[2]~='holding') and g.valid==(row[2]=='holding'),
      'the order of a wave that fights as it holds: '..row[2]..' in '..wave.phase)
    assert(wave.group==g or wave.group.command.type~=defines.command.stop,row[2]..': its new group has no order')
  end
  -- What its own members see counts as well, as it arrives there.
  wave,g=staged()
  local front=f.entity('ammo-turret','gun-turret',180,0,f.player)
  front.prototype={is_building=true,attack_parameters={range=18}}
  base.book.defenses[1]=gun(front.unit_number,180,0)
  local tower=f.entity('ammo-turret','gun-turret',150,10,f.player)
  tower.prototype={is_building=true,attack_parameters={range=18}}
  waves.poll(150,{})
  assert(#notes.of(wave).defenses>0,'the wave does not see the turret')
  complete(g,700)
  assert(wave.phase=='staging' and wave.staging.x<130,'a turret its members saw did not move the wave')
  front.valid,tower.valid=false,false
  -- Another target counts anew.
  wave,g=staged()
  learn(2,150)
  waves.decide(160,rules())
  arrive(g,300)
  learn(3,121)
  waves.decide(360,rules())
  base.book.cards={card(39,0,200)}
  arrive(g,500)
  assert(wave.target.card.id==39 and wave.staging.y==160)
  arrive(g,700)
  base.book.defenses[4]=gun(4,10,160)
  waves.decide(780,rules())
  assert(wave.phase=='staging' and wave.staging.y<160,'the wave did not stage again for its new target')
  -- Past its deadline a wave goes; it does not move first.
  wave,g=staged()
  learn(2,150)
  complete(g,3600)
  assert(wave.phase=='dispatched','a wave at its deadline staged again')
  -- No ground for another staging point: the wave goes.
  wave,g=staged()
  learn(2,150)
  base.book.cards[2]=card(37,0,-200)
  water=function(p) return dist(p,{x=150,y=0})>2 end
  waves.decide(160,rules())
  assert(wave.phase=='dispatched' and wave.target.card.id==38,'a wave without another staging point stays under fire')
  -- Ground only at the next candidate: the wave goes there, with no claim on
  -- its turns for the target it left.
  wave,g=staged()
  learn(2,150)
  base.book.cards[2]=card(37,0,-200)
  water=function(p) return (p.y>-40 or p.x>50) and dist(p,{x=150,y=0})>2 end
  waves.decide(160,rules())
  assert(wave.phase=='staging' and wave.target.card.id==37 and wave.staging.y==-160 and wave.restaged==0,
    'the wave did not turn to the target it can stage for')
  -- A wave on its way to the point comes to the new one, and the two merge.
  local lg
  wave,g=staged()
  lg=vanilla(5,0,2)
  local late=gathered(lg,150)
  assert(late.staging.x==150 and late.phase=='staging')
  learn(2,150)
  waves.decide(160,rules())
  moved(wave,g,121,'first')
  assert(late.staging.x==121 and late.phase=='staging' and lg.command.destination.x==121
    and lg.command.distraction==defines.distraction.by_damage,'the wave on its way was not sent to the new point')
  arrive(g,300)
  arrive(lg,400)
  assert(late.phase=='merged' and wave.slots==5 and wave.phase=='holding','the two did not merge at the new point')
  -- One that fights on its way takes its new walk in a new group.
  wave,g=staged()
  lg=vanilla(5,0,2)
  late=gathered(lg,150)
  lg.state=defines.group_state.attacking_distraction
  learn(2,150)
  waves.decide(160,rules())
  assert(late.group~=lg and not lg.valid and late.group.command.destination.x==121,'a wave that fights on its way does not hear of the new point')
  -- One on its way to another point keeps it.
  local from={x=160,y=0}
  wave,g=staged()
  lg=vanilla(5,0,2)
  late=gathered(lg,150)
  late.staging=from
  local orders_before=#lg.log
  learn(2,150)
  waves.decide(160,rules())
  assert(late.staging==from and #lg.log==orders_before,'a wave on its way to another point was sent elsewhere')
end
print('PASS a wave under a turret it learned of stages again, at most twice, then goes')

-- The walk to a staging point the wave was moved to fails for good (ruling
-- N-3): it keeps what it has. It takes its decision where it stands and moves no
-- more for its target: it holds to its deadline, past it or in reach of a turret
-- it goes. The same for a wave that was on its way and sent to the new point, and
-- for one that found ground only at another target. A walk that fails on an
-- earlier leg goes on with the next one.
do
  local function learn(id,x) base.book.defenses[#base.book.defenses+1]=gun(id,x,10) end
  -- Three failures of the wave's walk with its group at x; returns the tick and the group it goes on in.
  local function lost(g,x,tick)
    move(g,{x=x,y=0})
    for i=1,3 do
      g=complete(g,tick,'fail')
      tick=tick+60
      if i<3 then
        -- Before the guns the first try comes at once.
        if g.command.type==defines.command.stop then complete(g,tick) end
        assert(g.command.type~=defines.command.stop,'the failed order was not given again')
        tick=tick+60
      end
    end
    return tick,g
  end
  local function moving()
    reset()
    book({card(38,200,0)},{gun(1,180,0)})
    local g=vanilla(5,0,3)
    local wave=gathered(g,0)
    arrive(g,100)
    learn(2,150)
    waves.decide(160,rules())
    assert(wave.phase=='staging' and wave.staging.x==121)
    return wave,g
  end
  local function holds(wave,g,x,what)
    assert(wave.phase=='holding' and wave.staging.x==x and g.command.type==defines.command.stop,
      what..': the wave does not hold where it stands: '..wave.phase)
  end
  local wave,g=moving()
  local tick
  tick,g=lost(g,128,200)
  holds(wave,g,128,'in the open')
  assert(wave.target.card.id==38 and wave.hold_deadline==3600)
  complete(g,tick)
  waves.decide(tick+60,rules())
  holds(wave,g,128,'renewed')
  complete(g,3600)
  assert(wave.phase=='dispatched','the wave did not go at its deadline')
  -- From then on it is as any wave: its attack done, or failed for good, it goes
  -- home.
  wave.step=#wave.steps
  wave_steps.advance(wave,3700)
  complete(g,4000)
  assert(wave.phase=='home','the wave did not go home after its attack: '..wave.phase)
  wave,g=moving()
  tick,g=lost(g,128,200)
  complete(g,3600)
  wave.step=#wave.steps
  wave_steps.advance(wave,3700)
  tick,g=lost(g,200,4000)
  assert(wave.phase=='home','the wave did not go home after its failed attack: '..wave.phase)
  -- A turret that reaches it there: it has no point to move to.
  wave,g=moving()
  tick,g=lost(g,128,200)
  learn(3,128)
  complete(g,tick)
  assert(wave.phase=='dispatched','the wave moved again')
  wave,g=moving()
  tick,g=lost(g,145,200)
  assert(wave.phase=='dispatched','the wave holds in reach of the turret it left')
  wave,g=moving()
  tick,g=lost(g,128,3500)
  assert(wave.phase=='dispatched','the wave holds past its deadline')
  -- The failed leg is not the last.
  wave,g=moving()
  table.insert(wave.steps,1,{type='go_to',destination={x=140,y=0},radius=8,distraction='none'})
  wave_steps.advance(wave,170)
  tick,g=lost(g,145,200)
  assert(wave.phase=='staging' and g.command.destination.x==wave.steps[2].destination.x,'the wave gave up on its way')
  -- Sent to the new point on the way; on the way to its own it goes home.
  for _,sent in ipairs{true,false} do
    reset()
    book({card(38,200,0)},{gun(1,180,0)})
    g=vanilla(5,0,3)
    wave=gathered(g,0)
    arrive(g,100)
    local lg=vanilla(5,0,2)
    local late=gathered(lg,150)
    if sent then
      learn(2,150)
      waves.decide(160,rules())
    end
    tick,lg=lost(lg,60,200)
    if sent then holds(late,lg,60,'sent on its way') else assert(late.phase=='home') end
  end
  -- Ground only at another target.
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  g=vanilla(5,0,3)
  wave=gathered(g,0)
  arrive(g,100)
  learn(2,150)
  base.book.cards[2]=card(37,0,-200)
  water=function(p) return (p.y>-40 or p.x>50) and dist(p,{x=150,y=0})>2 end
  waves.decide(160,rules())
  assert(wave.phase=='staging' and wave.target.card.id==37)
  water=function() return false end
  tick,g=lost(g,100,200)
  holds(wave,g,100,'turned')
end
print('PASS a wave that does not reach the point it was moved to holds where it stands, or goes')

-- A wave comes to its staging point from a march on the turret's side, and the
-- engine ends its walk short of it. Where it stands in reach of a turret it
-- falls back to the point without fighting, its centre all the way.
do
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  move(g,{x=165,y=0})
  complete(g,100)
  local c=g.command
  assert(wave.phase=='staging' and wave.staging.x==150 and c.distraction==defines.distraction.none and c.destination.x<150,
    'the wave holds in reach of the turret')
  arrive(g,200)
  assert(wave.phase=='holding' and wave.staging.x==150 and wave.hold_deadline==3600)
  -- Outside the reach it stays where its walk ended.
  g=vanilla(5,0,3)
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  wave=gathered(g,0)
  move(g,{x=161,y=0})
  complete(g,100)
  assert(wave.phase=='holding','a wave out of reach fell back')
  -- A turret that reaches the point moves it, though it stands short of the point
  -- and out of reach.
  move(g,{x=130,y=0})
  base.book.defenses[2]=gun(2,150,17)
  waves.decide(160,rules())
  assert(wave.phase=='staging' and wave.staging.x<150,'the wave holds on at a point under a turret')
end
print('PASS a wave that stands in reach of a turret before its staging point falls back to it')

-- A turret learned of on the way: the wave moves as it arrives.
do
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  base.book.defenses[2]=gun(2,150,10)
  arrive(g,200)
  assert(wave.phase=='staging' and wave.staging.x==121,'the wave holds under the turret it learned of')
end
print('PASS a wave moves off as it arrives under a turret')

-- No retreat (ruling WS-1): a wave that was sent fights on with whatever is left of it.
do
  reset()
  book({card(35,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,6)
  local wave=gathered(g,0)
  arrive(g,100)
  complete(g,3600)
  assert(wave.phase=='dispatched' and wave.dispatch_slots==6)
  move(g,{x=190,y=0})
  local command=g.command
  for i=1,5 do
    local u=table.remove(g.members)
    waves.entity_died{entity=u,damage_type={name='bullet'},tick=4000+i}
    u.valid=false
    waves.poll(4005+15*i,{})
  end
  assert(wave.phase=='dispatched' and wave.slots==1 and g.command==command,'a wave under fire turned back: '..wave.phase)
end
print('PASS a wave that was sent does not turn back whatever it loses')

-- A wave falls back until its centre stands at the point, on a walk in legs too:
-- 700 tiles at 300 tiles a leg are three legs, and the last goes on past the
-- point by what the engine leaves out.
do
  reset()
  local wave=wave_registry.register(vanilla(800,0,4),base.id,0)
  local steps=require('campaign.wave_orders').withdraw(wave,{x=100,y=0})
  assert(#steps==3 and math.abs(steps[3].destination.x-(100-8-1.4*2))<.01,'the last leg stops short of the point')
  for i,step in ipairs(steps) do
    assert(step.distraction=='none' and (i==3 or step.destination.x>300),'leg '..i..' is none of a fall back')
  end
end
print('PASS a wave falls back until its centre stands at the point')

-- Merge partner vanishes (Review Focus 2): the host turns invalid after 3 of
-- 7 units moved, so the donor keeps the other 4 and gets its next step; the
-- donor turns invalid mid-merge, so the host keeps what it took. A removed
-- member recounts the slots; an engine deleted completion re-issues our step
-- after the 60-tick wait; a command the engine put in place of ours is
-- replaced by ours in the same event.
do
  reset()
  book({card(36,200,0)})
  local hg=vanilla(5,0,8)
  local host=gathered(hg,0)
  arrive(hg,100)
  local dg=vanilla(5,0,7)
  local donor=gathered(dg,50)
  local add,moves=hg.add_member,0
  hg.add_member=function(u)
    add(u)
    moves=moves+1
    if moves==3 then hg.valid=false end
  end
  arrive(dg,200)
  assert(moves==3 and #dg.members==4 and donor.slots==4 and wave_registry.state().records[donor.id],'the donor lost its other units')
  assert(not wave_registry.state().records[host.id],'the invalid host kept its record')
  assert(dg.command.type==defines.command.stop and donor.phase=='holding','the donor got no next step')
  -- The donor turns invalid mid-merge.
  local bg=vanilla(5,0,9)
  local big=gathered(bg,60)
  moves=0
  local add2=bg.add_member
  bg.add_member=function(u)
    add2(u)
    moves=moves+1
    if moves==2 then dg.valid=false end
  end
  arrive(bg,300)
  assert(moves==2 and big.slots==11 and not wave_registry.state().records[donor.id],'the host did not keep what it took')
  assert(bg.command.type==defines.command.stop and big.phase=='holding')
  -- A member leaves: the slots are recounted.
  local leaver=table.remove(bg.members)
  waves.unit_removed{group=bg,unit=leaver,tick=310}
  waves.poll(315,{})
  assert(big.slots==10,'a removed member was not recounted')
  -- An engine deleted completion re-issues the hold after the wait.
  bg=complete(bg,400,'deleted')
  assert(bg.command.type==defines.command.stop and bg.command.ticks_to_wait<=60)
  complete(bg,460)
  assert(bg.command.type==defines.command.stop and bg.command.ticks_to_wait==600 and big.phase=='holding',
    'the deleted order was not re-issued')
  -- The engine replaced our order: the completion arrives while its command
  -- stands, and the wave takes its own order back in the same event.
  local orders_before=#bg.log
  bg.command={type=defines.command.wander}
  game.tick=500
  assert(waves.on_command_completed{unit_number=bg.unique_id,result=defines.behavior_result.deleted,tick=500})
  assert(#bg.log==orders_before+1 and bg.command.type==defines.command.stop,'the engine order was not replaced')
  -- Our own replaced order reports while our next one stands: ignored.
  assert(waves.on_command_completed{unit_number=bg.unique_id,result=defines.behavior_result.deleted,tick=501}==false)
end
print('PASS a merge partner vanishing leaves each wave what it holds; engine-replaced orders come back')

-- A holding wave whose group the engine deleted keeps its record until the next
-- check, which forms the group anew. Until then no other wave merges with it, before and after
-- on_object_destroyed, and the minute gives it no order past its deadline.
do
  for _,told in ipairs{false,true} do
    reset()
    book({card(39,200,0)})
    local lg=vanilla(5,0,3)
    local lost=gathered(lg,0)
    arrive(lg,100)
    local ng=vanilla(5,0,5)
    local wave=gathered(ng,110)
    assert(wave.staging.x==lost.staging.x and lost.phase=='holding')
    for _,u in ipairs(lg.members) do u.commandable.parent_group=nil end
    lg.valid=false
    if told then waves.on_destroyed{registration_number=lost.registration} end
    arrive(ng,200)
    assert(wave.phase=='holding' and wave.slots==5 and wave.hold_from==110 and lost.phase~='merged',
      'a wave merged with one whose group is gone')
    waves.decide(lost.hold_deadline,rules())
    assert(wave_registry.state().records[lost.id]==lost and lost.phase=='holding','the minute sent a wave whose group is gone')
    waves.poll(lost.hold_deadline+15,{})
    assert(lost.group~=lg and lost.group.valid and lost.slots==3 and lost.phase=='holding','the check did not form the group anew')
    assert(lost.group.command.type==defines.command.stop and wave_registry.state().records[wave.id]==wave)
  end
end
print('PASS no wave merges with one whose group is gone, and the minute gives that one no order')

-- Island goal (Review Focus 3): no standable staging point on any corridor:
-- the wave is released home (or dissolved without a base) and never ordered
-- onto water.
do
  reset()
  book({card(37,300,0)})
  water=function(p) return p.x>40 end
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  assert(wave.phase=='home' and wave_registry.state().released.no_staging==1,'the island goal was not released')
  never_on_water(g)
  water=function() return false end
end
print('PASS an island goal releases the wave, never onto water')

-- A wave whose base fell has no line to stage on and attacks what it came for with
-- what it has: as it arrives at its staging point, as it finds its target on a trail
-- march, and at its deadline when its plan waits to merge.
for _,case in ipairs{'staging','march','merging'} do
  reset()
  wave_registry.state().looked=nil
  book(case=='march' and {} or {card(37,200,0)})
  local trail=require('campaign.wave_trail')
  local begin,step=trail.begin,trail.step
  trail.begin=function(_,wave) wave.march={} return {position={x=30,y=0}} end
  trail.step=function() return {target={kind='trail',card=card(37,200,0),sector=contacts.sector{x=200,y=0},goal={x=200,y=0}}} end
  local g=vanilla(5,0,case=='merging' and 5 or 30)
  local wave=gathered(g,0)
  local function falls()
    bases.remove(s,home.unit_number)
    home.valid=false
  end
  if case~='merging' then falls() end
  arrive(g,900)
  if case=='merging' then
    -- It has learned of a turret since it planned.
    wave.merging,wave.planned=true,nil
    falls()
    waves.decide(wave.hold_deadline,rules())
  end
  local c=g.command
  assert(wave.phase=='dispatched' and wave.target.card.id==37 and c.type==defines.command.attack_area and c.destination.x==200
    and c.distraction==defines.distraction.by_enemy,case..': the wave of a fallen base does not attack')
  trail.begin,trail.step=begin,step
  -- Razed, it has no home to walk to.
  arrive(g,5000)
  assert(not g.valid and wave_registry.state().released.home_unreachable,case)
  home.valid=true
  bases.migrate(s)
  base=bases.of(s,home)
end
-- While its base stands it walks home when no corridor is left.
do
  reset()
  book({card(37,200,0)})
  local decisions=require('campaign.wave_decisions')
  local at_staging,released=decisions.at_staging,wave_registry.state().released.no_staging or 0
  decisions.at_staging=function() return {} end
  local g=vanilla(5,0,30)
  local wave=gathered(g,0)
  arrive(g,900)
  assert(wave.phase=='home' and wave_registry.state().released.no_staging==released+1,'a wave without a corridor attacks while its base stands')
  decisions.at_staging=at_staging
end
print('PASS a wave whose base fell attacks its target')

-- Difficulty lowered while holding (Review Focus 1): Hard to Easy at tick
-- 2,000 for a wave adopted at 0: the new deadline 1,800 has passed, so the
-- wave goes at once.
do
  reset()
  difficulty('hard')
  book({card(38,200,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  arrive(g,100)
  assert(wave.hold_deadline==5400 and wave.phase=='holding')
  difficulty('easy')
  waves.decide(2000,rules())
  assert(wave.hold_deadline==1800 and wave.phase=='dispatched',
    'a lowered difficulty did not send the wave past its new deadline')
  assert(g.command.type==defines.command.compound)
end
print('PASS a lowered difficulty recomputes the deadline and sends a wave past its new deadline')

-- A trail wave whose card a poll visit delivered mid-leg goes at the base's
-- now witnessed target (T8 M1); a stale verdict on a marching wave scans
-- once (M2).
do
  reset()
  book({})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  assert(wave.march,'the wave did not march')
  local own=notes.of(wave)
  own.cards={card(39,60,0,10)}
  notes.deliver(s,wave,20)
  assert(#own.cards==0 and base.book.cards[1].id==39,'the delivery did not reach the book')
  arrive(g,100)
  assert(wave.march==nil and wave.phase=='staging' and wave.target.card.id==39,'the delivered card was not the target')
  -- M2: one scan per visit.
  reset()
  book({})
  local h=vanilla(5,0,3)
  local marcher=gathered(h,0)
  local intel=require('field.intelligence')
  local scan,scans=intel.wave_scan,0
  intel.wave_scan=function(...) scans=scans+1 return scan(...) end
  h.command=nil
  h.state=defines.group_state.finished
  wave_registry.state().cursor=0
  waves.poll(15,{})
  intel.wave_scan=scan
  assert(marcher.stale==1 and scans==1,'a stale marching wave scanned '..scans..' times')
end
print('PASS a delivered card still becomes the marching wave\'s target; a stale march scans once')

-- Ruling R10: a cardless wave formed among its nests, where every probe falls in a chunk
-- whose spawner absorbs the plume, marches toward the polluted chunk beside its nearest
-- nest as a trail scout does (R9): here the chunk north-west of the nest (centre -16,-16),
-- from the members by 5,0 at about 217 degrees, so 210. With the nest's 3x3 clean too it
-- goes home (R5).
do
  local haze=f.map.get_pollution
  f.map.get_pollution=function(p) return p.x==-32 and p.y==-32 and 20 or 0 end
  reset()
  book({})
  local wave=gathered(vanilla(5,0,3),0)
  local t=wave.march and wave.march.trail
  assert(t and t.sent.heading==210,'a cardless wave beside a polluted chunk did not march toward it: '..tostring(t and t.sent.heading))
  f.map.get_pollution=function() return 0 end
  reset()
  book({})
  local clean=gathered(vanilla(5,0,3),0)
  assert(not clean.march and clean.phase=='home','a cardless wave in clean air marched')
  f.map.get_pollution=haze
end
print('PASS a cardless wave among its nests marches toward the polluted chunk beside them')

-- A march that ends without anything to attack is a dead end for its base (field.dead_ends): the next wave, like the
-- next scout, takes another heading and goes on without a gain. One whose base knows a turret ends at that, and
-- one that ran out of time while it still climbed is no dead end.
do
  local trail=require('campaign.wave_trail')
  local haze=f.map.get_pollution
  reset()
  book({})
  f.map.get_pollution=function(p) return p.x>0 and p.x<=40 and p.y>-5 and p.y<5 and 9 or 1 end
  local wave=gathered(vanilla(5,0,3),0)
  assert(wave.march and wave.march.trail.sent.heading==0 and not wave.march.trail.roam,'the case')
  wave.march.deadline=100
  assert(trail.step(s,wave,100).home and not base.book.dead_ends,'a march out of time on its way up the smoke is a dead end')
  wave.march.deadline=1000
  local over,legs=nil,0
  repeat over,legs=trail.step(s,wave,100),legs+1 until over.home or legs==5
  assert(over.home and wave.march.trail.ended=='no_gain' and #base.book.dead_ends==1 and base.book.dead_ends[1].heading==0 and base.book.dead_ends[1].seen==100,'the base does not mind where its march came to nothing')
  local again=trail.begin(s,wave,200)
  assert(again.position and wave.march.trail.sent.heading==180 and wave.march.trail.roam,'the next march takes the same way')
  -- The next one roams, and time or its reach ends that: nothing lies there either.
  wave.march.deadline=250
  assert(trail.step(s,wave,250).home and #base.book.dead_ends==2 and base.book.dead_ends[1].heading==180,'a march that roamed to no end is no dead end')
  book({},{gun(10,-60,0)})
  wave.march.deadline=300
  local other=trail.step(s,wave,300)
  assert(other.target and #base.book.dead_ends==2,'a march that ends at a turret is a dead end')
  f.map.get_pollution,base.book.dead_ends=haze,nil
end
-- A march keeps out of the guns it saw and can keep out of, each with the reach felt.
do
  local trail=require('campaign.wave_trail')
  -- The rocket turret of Krastorio 2 (2.1.5): too long for a wave, not for a scout.
  local ROCKETS='kr-rocket-turret'
  prototypes.entity[ROCKETS]={name=ROCKETS,type='electric-turret',attack_parameters={range=80}}
  local function long(id) local g=gun(id,30,200,80) g.name,g.type=ROCKETS,'electric-turret' return g end
  local haze=f.map.get_pollution
  reset()
  book({})
  f.map.get_pollution=function(p) return p.x>0 and p.x or 0 end
  local wave=gathered(vanilla(5,0,3),0)
  local own=notes.of(wave)
  own.defenses,own.scanned={gun(72,150,60),long(73)},100
  own.reaches={['gun-turret']={factor=1.5,tick=0}}
  wave.march.deadline=1000
  trail.step(s,wave,100)
  local kept=wave.march.trail.turrets
  assert(#kept==1 and kept[1].id==72 and kept[1].reach==27,'the guns the march keeps out of')
  f.map.get_pollution=haze
end
print('PASS a march that comes to nothing sends the next one elsewhere')

-- A wave falling under 1 slot inside the call radius delivers before it
-- dissolves.
do
  reset()
  book({})
  local g=vanilla(5,0,1,'fed-mite')
  local wave=gathered(g,0)
  notes.of(wave).cards={card(40,70,0,5)}
  wave_registry.state().marked[wave.id]=true
  waves.poll(15,{})
  assert(not g.valid and wave_registry.state().released.small==1,'the wave under 1 slot did not dissolve')
  local found=false
  for _,c in ipairs(base.book.cards) do found=found or c.id==40 end
  assert(found,'the dissolving wave did not deliver first')
end
print('PASS a wave under 1 slot delivers inside the call radius before it dissolves')

-- T23 c2: a wave that ends without coming home still reports its outcome to
-- the cycle: dissolved under one slot it was destroyed, with its home out of
-- reach or its units in other groups it is done, and a switch of the map rules ends it
-- without a verdict.
do
  local function outcomes() return waves.status().cycle.outcomes end
  reset()
  book({})
  local before=outcomes()
  local g=vanilla(5,0,1,'fed-mite')
  local wave=gathered(g,0)
  wave_registry.state().marked[wave.id]=true
  waves.poll(15,{})
  assert((outcomes().destroyed or 0)==(before.destroyed or 0)+1,'a wave dissolved under one slot reported no loss')
  before=outcomes()
  local h=vanilla(5,0,3)
  local lost=gathered(h,0)
  wave_steps.dissolve(lost,'home_unreachable')
  assert((outcomes().done or 0)==(before.done or 0)+1,'a wave dissolved short of home reported no end')
  before=outcomes()
  local other=vanilla(5,0,1)
  local function scattered(k)
    for _,u in ipairs(k.members) do u.commandable.parent_group=other end
    k.valid=false
  end
  local k=vanilla(5,0,3)
  local gone_wave=gathered(k,0)
  scattered(k)
  waves.poll(30,{})
  assert(not wave_registry.state().records[gone_wave.id] and (outcomes().done or 0)==(before.done or 0)+1,
    'a wave whose units went to another group reported no end')
  -- The same when on_object_destroyed comes before a check visits the wave.
  before=outcomes()
  k=vanilla(5,0,3)
  gone_wave=gathered(k,40)
  scattered(k)
  waves.on_destroyed{registration_number=gone_wave.registration}
  waves.poll(45,{})
  assert(not wave_registry.state().records[gone_wave.id] and (outcomes().done or 0)==(before.done or 0)+1,
    'a wave reported gone before its check reported no end')
  before=outcomes()
  gathered(vanilla(5,0,3),0)
  wave_steps.dissolve_all('disabled')
  assert((outcomes().dissolved or 0)==(before.dissolved or 0)+1,'a switched-off wave reported no outcome')
end
print('PASS a wave that ends away from home reports its outcome to the cycle')

-- Fix round 1 (I1): the first clear point lies in a lake with land behind
-- it on the line: the search steps back in 8-tile steps and stages there.
-- A top candidate on a true island gives way to the next; three
-- unstageable candidates release the wave, within a bounded number of
-- position searches.
do
  reset()
  local searches=0
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(...) searches=searches+1 return find(...) end
  book({card(41,200,0)},{gun(1,180,0)})
  water=function(p) return p.x>=138 and p.x<=160 and math.abs(p.y)<=60 end
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  -- The first step back, 142, finds the shore at 137.
  assert(wave.phase=='staging' and wave.staging.x==137 and wave.staging.y==0,'the lake did not move the staging point back')
  never_on_water(g)
  -- The steps never pass the base.
  water=function(p) return p.x>=-12 end
  assert(staging.point(s,base.id,{x=40,y=0},'small-biter',{})==nil,'the search stepped past the base')
  reset()
  -- The best card stands on an island; the second is reachable.
  local island=card(42,0,-300)
  island.purpose_rank=5
  book({island,card(43,200,0)})
  water=function(p) return p.y<-100 end
  g=vanilla(5,0,3)
  wave=gathered(g,0)
  assert(wave.phase=='staging' and wave.target.card.id==43,'the wave did not stage for the next candidate')
  never_on_water(g)
  reset()
  -- Three islands: released after at most three corridor searches, even
  -- with a reachable fourth candidate.
  book({card(44,0,-300,0),card(45,-300,0,0),card(46,0,300,0),card(51,100,0,0)})
  for i=1,3 do base.book.cards[i].purpose_rank=3 end
  water=function(p) return math.abs(p.x)>100 or math.abs(p.y)>100 end
  g=vanilla(5,0,3)
  searches=0
  local released=wave_registry.state().released.no_staging or 0
  wave=gathered(g,0)
  assert(wave.phase=='home' and wave_registry.state().released.no_staging==released+1,'three unstageable candidates were not released')
  -- Three corridor searches, then the home tile of the walk home.
  assert(searches>0 and searches<=3*staging.searches+1,'adoption made '..searches..' position searches')
  never_on_water(g)
  f.map.find_non_colliding_position=find
end
print('PASS a lake steps the staging point back; an island target gives way to the next candidate, at most three')

-- Fix round 1 (I2): a wave fighting at its goal is not stale; without a
-- completed order for 18,000 ticks it is, whatever its state.
do
  reset()
  book({card(47,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  arrive(g,100)
  complete(g,3600)
  assert(wave.phase=='dispatched')
  g.state=defines.group_state.attacking_target
  for tick=3615,3600+5000,15 do waves.poll(tick,{}) end
  assert(wave.phase=='dispatched' and wave.stale==0,'a fighting wave was sent home')
  g.state=defines.group_state.attacking_distraction
  for tick=8615,3600+17985,15 do waves.poll(tick,{}) end
  assert(wave.phase=='dispatched' and wave.stale==0,'a wave under distraction was sent home')
  waves.poll(3600+18000,{})
  -- The next step of its plan: the attack on the goal (the turret's attack
  -- is skipped, since this world holds no turret entity).
  assert(wave.stale==0 and wave.phase=='dispatched' and g.command.type==defines.command.attack_area,
    '18,000 ticks without a completion did not give the next step')
end
print('PASS a fighting wave is not stale until 18,000 ticks without a completed order')

-- Ruling T9-I2b: inside one attack_area the group passes through moving
-- between targets. A poll visit that sees the fight refreshes the quiet
-- clock, so a wave alternating attacking and moving for 6,000 ticks without
-- a completion stays; 3,600 ticks after the last seen fight it is stale.
do
  reset()
  book({card(53,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  arrive(g,100)
  complete(g,3600)
  assert(wave.phase=='dispatched')
  for tick=3615,3600+6000,15 do
    g.state=math.floor(tick/600)%2==0 and defines.group_state.attacking_target or defines.group_state.moving
    waves.poll(tick,{})
  end
  assert(wave.phase=='dispatched' and wave.stale==0,'a wave between the targets of its fight was sent home')
  g.state=defines.group_state.moving
  for tick=9615,9600+3585,15 do waves.poll(tick,{}) end
  assert(wave.stale==0,'a wave went stale before 3,600 ticks after its last seen fight')
  waves.poll(9600+3600,{})
  assert(wave.stale==1 and g.command.type==defines.command.attack_area,
    '3,600 ticks after the last seen fight the wave was not stale')
end
print('PASS a seen fight refreshes the quiet clock; 3,600 ticks after the last one the wave is stale')

-- An attacking group reads moving for 2 ticks of every 30. With eight waves
-- every wave is visited in each second slot, so each visit of a wave may meet
-- these ticks: the slots between show the fight.
do
  reset()
  book({card(47,200,0)},{})
  local list={}
  for i=1,8 do
    local g=vanilla(5,0,3)
    list[i]=wave_registry.register(g,base.id,0)
    list[i].phase='dispatched'
    list[i].steps={{type='attack_area',destination={x=200,y=0},radius=16,distraction='by_enemy'}}
    wave_steps.advance(list[i],0)
  end
  for tick=15,7200,15 do
    for _,wave in ipairs(list) do
      wave.group.state=tick%30==0 and defines.group_state.moving or defines.group_state.attacking_target
      wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=1,type='rocket-silo',position={x=200,y=0},prototype={}},final_damage_amount=1,
        final_health=8000-tick,tick=tick}
    end
    game.tick=tick
    waves.poll(tick,{})
  end
  for i,wave in ipairs(list) do assert(wave.stale==0 and wave.phase=='dispatched','fighting wave '..i..' of eight was found stale') end
end
print('PASS a fight that every visit meets in its gap does not go stale')

-- Fix round 1 (M2, M3): a merged donor's notes go to the host, which
-- delivers the donor's card later; holders 40 tiles apart do not merge.
do
  reset()
  book({card(49,200,0)})
  local hg=vanilla(5,0,5)
  local host=gathered(hg,0)
  arrive(hg,100)
  local dg=vanilla(5,0,3)
  local donor=gathered(dg,10)
  notes.of(donor).cards={card(50,220,30,5)}
  notes.of(donor).deaths={['nauvis/6,0']={bullet=2}}
  notes.of(host).deaths={['nauvis/6,0']={bullet=1}}
  arrive(dg,200)
  assert(not dg.valid and host.slots==8,'the donor did not merge')
  local carried=false
  for _,c in ipairs(notes.of(host).cards) do carried=carried or c.id==50 end
  assert(carried,'the donor card did not reach the host notes')
  assert(notes.of(host).deaths['nauvis/6,0'].bullet==3,'the donor deaths were not summed')
  move(hg,{x=5,y=0})
  assert(notes.deliver(s,host,300))
  local filed=false
  for _,c in ipairs(base.book.cards) do filed=filed or c.id==50 end
  assert(filed,'the host did not deliver the donor card')
  -- A second wave staged 40 tiles away holds on its own.
  local og=vanilla(5,0,3)
  local other=gathered(og,400)
  other.staging={x=host.staging.x,y=host.staging.y+40}
  other.steps={{type='go_to',destination=other.staging,radius=8,distraction='by_damage'}}
  wave_steps.advance(other,400)
  arrive(og,500)
  assert(og.valid and other.phase=='holding' and host.slots==8,'holders 40 tiles apart merged')
end
print('PASS a merged donor\'s notes reach the base through the host; distant holders do not merge')

-- T9 re-review N2, N3: a merge keeps a destroyed mark unless a later
-- sighting saw the turret standing after the destruction, whichever wave
-- held which; above 24 cards the host keeps the best-ranked, as a trip does.
do
  reset()
  book({card(54,200,0)})
  local hg=vanilla(5,0,5)
  local host=gathered(hg,0)
  arrive(hg,100)
  local dg=vanilla(5,0,3)
  local donor=gathered(dg,10)
  local function turret(id,seen,destroyed)
    local d=gun(id,150,id)
    d.seen,d.destroyed=seen,destroyed
    return d
  end
  -- 7: the host saw it later, the donor saw it destroyed after that.
  -- 8: both saw it at the same tick, the donor saw it destroyed after.
  -- 9: the host saw it standing after the donor saw it destroyed.
  -- 10: the donor saw it later, the host saw it destroyed after that.
  notes.of(host).defenses={turret(7,500),turret(8,500),turret(9,700),turret(10,400,900)}
  notes.of(donor).defenses={turret(7,400,600),turret(8,500,600),turret(9,400,600),turret(10,600)}
  local mine,theirs={},{}
  for i=1,20 do mine[i]=card(1000+i,250,i,1000) end
  for i=1,10 do
    theirs[i]=card(2000+i,250,-i,100)
    theirs[i].purpose_rank=5
  end
  notes.of(host).cards,notes.of(donor).cards=mine,theirs
  arrive(dg,200)
  assert(not dg.valid and wave_registry.state().records[host.id] and not wave_registry.state().records[donor.id],'the donor did not merge')
  local marks={}
  for _,d in ipairs(notes.of(host).defenses) do marks[d.id]=d.destroyed or false end
  assert(marks[7]==600 and marks[8]==600,'the donor\'s destroyed mark was lost')
  assert(marks[9]==false,'a later sighting of the standing turret was overruled')
  assert(marks[10]==900,'the host\'s destroyed mark was lost to an earlier sighting')
  local kept=0
  for _,c in ipairs(notes.of(host).cards) do if c.id>2000 then kept=kept+1 end end
  assert(#notes.of(host).cards==24 and kept==10,'the merge kept the newest cards, not the best-ranked: '..kept)
end
print('PASS a merge keeps destroyed marks unless seen standing later, and the best-ranked cards')

-- T9 re-review N1: when the host turns invalid mid-merge, the donor keeps
-- its own units and its own notes; it takes nothing from the host's.
do
  reset()
  book({card(55,200,0)})
  local hg=vanilla(5,0,8)
  local host=gathered(hg,0)
  arrive(hg,100)
  notes.of(host).cards={card(56,220,30,5)}
  local dg=vanilla(5,0,7)
  local donor=gathered(dg,50)
  local add,moves=hg.add_member,0
  hg.add_member=function(u)
    add(u)
    moves=moves+1
    if moves==3 then hg.valid=false end
  end
  arrive(dg,200)
  assert(wave_registry.state().records[donor.id] and not wave_registry.state().records[host.id])
  for _,c in ipairs(notes.of(donor).cards) do assert(c.id~=56,'the donor took the invalid host\'s notes') end
end
print('PASS a donor whose host turned invalid mid-merge takes none of the host\'s notes')

-- Ways round (route_spec holds the search itself). A line of gun pairs every 16 tiles on
-- x = 300 from y = -200 to 72, one gun alone at y = 40; the factory lies behind it.
route.find=find
local function line(last)
  local list={}
  for y=-200,last or 72,16 do
    list[#list+1]=gun(1000+#list,300,y)
    if y~=40 then list[#list+1]=gun(1000+#list,302,y) end
  end
  return list
end
-- The least distance from the straight walk over the points to a reach of the turrets.
local function clearance(points,turrets)
  local least=math.huge
  for i=1,#points-1 do
    for k=0,40 do
      local a,b=points[i],points[i+1]
      local p={x=a.x+(b.x-a.x)*k/40,y=a.y+(b.y-a.y)*k/40}
      for _,t in ipairs(turrets) do least=math.min(least,dist(p,t.position)-t.reach) end
    end
  end
  return least
end

-- The wave walks all the legs to its staging point.
local function to_staging(wave,g,tick)
  while wave.phase=='staging' do
    arrive(g,tick)
    tick=tick+100
  end
end

-- H1: the straight approach stages before the line, however far behind it the goal lies,
-- and so do the flanks. The way round is offered where it is clearer, and stages at its
-- first corner outside every reach.
do
  reset()
  local seen=line()
  for _,case in ipairs{{330,0},{330,40},{400,60}} do
    local goal={x=case[1],y=case[2]}
    local c=staging.corridors(s,base.id,goal,'small-biter',seen,9)
    assert(c.direct.staging.x<272 and c.direct.staging.x>260 and c.direct.exposure>=3,'the direct staging point is '..c.direct.staging.x)
    for _,side in ipairs{'left','right'} do
      assert(not c[side] or clearance({base.anchor,c[side].staging},seen)>=0,'a wave walks to a flank through the line')
    end
    local way=c.around
    assert(way and way.exposure==0 and #way.near<#c.direct.near and way.staging==way.path[2] and way.path[#way.path].x==goal.x,'no way round to '..case[1]..','..case[2])
    assert(way.staging.y>72+18+12,'the way round stages at '..way.staging.y)
    assert(clearance({way.path[1],way.path[2]},seen)>=12+9-3,'the walk to the staging point comes near the line')
  end
  -- Two guns stand on the straight way, one on the walk to the flank, which would be under
  -- less fire in all: a wave would meet that one on the way to where it holds.
  local alone=staging.corridors(s,base.id,{x=200,y=0},'small-biter',{gun(1,180,0),gun(2,120,10),gun(3,60,10)},2)
  local met=staging.corridors(s,base.id,{x=200,y=0},'small-biter',{gun(1,180,0),gun(2,120,10),gun(3,60,10),gun(4,100,-25)},2)
  assert(alone.left and alone.direct.exposure==3 and alone.left.exposure==1 and not met.left,'a wave holds on a flank behind a gun')
  -- Behind the open end nothing stands in the way: no search and no way round.
  local searched=0
  route.find=function(...) searched=searched+1 return find(...) end
  local open=staging.corridors(s,base.id,{x=330,y=130},'small-biter',seen,9)
  assert(open.direct.exposure==0 and math.abs(dist(open.direct.staging,{x=330,y=130})-40)<1e-6 and not open.around and searched==0)
  -- Where the goal alone is covered, the way round is no clearer.
  open=staging.corridors(s,base.id,{x=200,y=0},'small-biter',{gun(1,200,0)},9)
  assert(searched==1 and not open.around and open.direct.staging.x==160,'a way round that is no clearer was kept')
  -- A walk outside the reach whose edge lies inside is no free way.
  open=staging.corridors(s,base.id,{x=200,y=0},'small-biter',{gun(1,100,22)},9)
  assert(open.direct.exposure==0 and #open.direct.near==1 and open.around and #open.around.near==0,'the group is led past a reach its edge comes into')
  route.find=find
  -- Its corners lie where the largest unit can stand.
  local free=staging.corridors(s,base.id,{x=400,y=60},'small-biter',seen,9).around.path
  local corner=free[2]
  water=function(p) return dist(p,corner)<2 end
  local moved=staging.corridors(s,base.id,{x=400,y=60},'small-biter',seen,9).around.path[2]
  assert(dist(moved,corner)>=2 and dist(moved,corner)<=4,'a corner of the way lies in water')
  water=function() return false end
  free=staging.corridors(s,base.id,{x=344,y=0},'small-biter',seen,9).around.path
  assert(#free>=4)
  corner=free[3]
  water=function(p) return dist(p,corner)<2 end
  moved=staging.corridors(s,base.id,{x=344,y=0},'small-biter',seen,9).around.path[3]
  assert(dist(moved,corner)>=2 and dist(moved,corner)<=4,'a later corner of the way lies in water')
  water=function() return false end
end
print('PASS the straight approach stages before a line, and the way round its end is an approach where it is clearer')

-- The operator's case: the wave goes to the corner before the end of the line, holds there,
-- and walks round it to the goal: every leg keeps all its members out of reach, and its
-- order at the goal is the strike. Each corner is a leg that brings its centre there.
do
  reset()
  book({card(60,400,0)},line())
  base.book.cards[1].position={x=344,y=0}
  local g=vanilla(5,0,40)
  local wave=gathered(g,0)
  local spread=1.4*math.sqrt(40)
  assert(wave.phase=='staging' and wave.staging.y>72+18+12,'the wave stages at '..wave.staging.y)
  local track={{x=5,y=0},wave.staging}
  f.awaited(100)
  to_staging(wave,g,300)
  assert(wave.phase=='holding')
  f.awaited()
  complete(g,900)
  assert(wave.phase=='dispatched' and wave.corridor.kind=='around' and #wave.corridor.set==0)
  local legs=#wave.steps-wave.step
  assert(legs>=1,'no leg to a corner')
  for i=wave.step,#wave.steps-1 do
    local step,corner=wave.steps[i],wave.corridor.path[#wave.corridor.path-1-(#wave.steps-1-i)]
    assert(step.type=='go_to' and step.through and step.plan and step.distraction=='none' and dist(step.to,corner)<1e-9,
      'step '..i..' is no leg to a corner of the way')
    assert(dist(step.destination,step.to)>=8+spread-1e-6,'the centre of the group stops short of the corner')
    track[#track+1]=step.to
  end
  local strike=wave.steps[#wave.steps]
  assert(strike.type=='attack_area' and strike.strike and strike.destination.x==344 and strike.plan)
  track[#track+1]=strike.destination
  assert(clearance(track,base.book.defenses)>=spread,'a member of the wave comes into a reach: '..clearance(track,base.book.defenses))
  while wave.phase=='dispatched' and wave.steps[wave.step].type=='go_to' do
    move(g,wave.steps[wave.step].to)
    complete(g,game.tick+100)
  end
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==344,'the wave does not strike behind the line')
end
print('PASS a wave walks round the end of a line it knows, out of reach with every member, and strikes behind it')

-- A wave that waits before the line elsewhere, or comes from beside it, goes to its staging
-- point round the line as well, and so does one that moves off to another.
do
  reset()
  book({card(60,400,60)},line())
  local g=vanilla(5,0,9)
  local wave=gathered(g,0)
  move(g,{x=400,y=-150})
  for _,walk in ipairs{{orders.walk(wave,{x=200,y=0},'by_damage'),'by_damage'},{orders.withdraw(wave,{x=200,y=0}),'none'}} do
    local points={{x=400,y=-150}}
    for _,step in ipairs(walk[1]) do
      assert(step.type=='go_to' and step.distraction==walk[2] and not step.through)
      points[#points+1]=step.to or step.destination
    end
    assert(#points>=3 and clearance(points,base.book.defenses)>=1.4*3,'the walk leads through the line')
  end
  local straight=orders.walk(wave,{x=400,y=0},'by_damage')
  assert(#straight==1 and straight[1].destination.y==0 and not straight[1].to,'a free walk is no straight leg')
  -- A wave whose base is gone knows what its own members saw.
  wave.base=nil
  assert(#orders.walk(wave,{x=200,y=0},'by_damage')==1)
  notes.of(wave).defenses=line()
  assert(#orders.walk(wave,{x=200,y=0},'by_damage')>=3,'a wave without a base walks into the turrets it saw')
  for _,u in ipairs(g.members) do u.prototype=setmetatable({speed=0},{__index=u.prototype}) end
  assert(#orders.walk(wave,{x=200,y=0},'by_damage')==1,'a group that cannot move looks for a way')
end
print('PASS a walk to a staging point goes round a known line')

-- A line that is closed as far as a wave may walk: it goes to the place with one gun instead
-- of two, kills what covers it there, one after another, and strikes.
do
  reset()
  local guns={}
  for y=-600,600,16 do
    guns[#guns+1]=gun(2000+#guns,300,y)
    if y~=40 then guns[#guns+1]=gun(2000+#guns,302,y) end
  end
  book({card(60,400,0)},guns)
  local g=vanilla(5,0,60)
  local wave=gathered(g,0)
  wave.staging={x=5,y=0}
  local c=staging.corridors(s,base.id,{x=400,y=0},'small-biter',guns,1.4*math.sqrt(60))
  assert(c.around and c.around.exposure<c.direct.exposure,'the weakest place is no approach')
  local crossed
  for i=1,#c.around.path-1 do
    local a,b=c.around.path[i],c.around.path[i+1]
    if a.x<=300 and b.x>300 then crossed=a.y+(b.y-a.y)*(300-a.x)/(b.x-a.x) end
  end
  assert(math.abs(crossed-40)<=12,'the wave crosses at '..crossed)
  local order=require('campaign.target_order')
  c.around.kind='around'
  local corridor=order.refresh(s,wave,c.around,0)
  local steps=orders.plan_steps(wave,{kind='suppress',corridor=corridor})
  local first
  for i,step in ipairs(steps) do
    assert(step.plan,'a step is no part of the plan')
    if step.type=='attack' then first=first or i else assert(not first or i==#steps,'a walk among the attacks') end
    if step.type=='go_to' then assert(clearance({step.to,step.to},guns)>=12,'a leg ends under fire') end
  end
  assert(first>1 and #steps-first==#corridor.set and steps[#steps].strike,'the turrets at the weakest place are not attacked first')
end
print('PASS a closed line is attacked at its weakest place')

-- A wave does not wait among buildings its base or its own notes know of: its point moves back toward the base.
do
  local function stages(cards,own)
    reset()
    table.insert(cards,1,card(70,200,0))
    base.book.traps=nil
    book(cards)
    local wave=wave_registry.register(vanilla(5,0,3),base.id,0)
    if own then notes.of(wave).cards={own} end
    wave_dispatch.start(wave,0,rules())
    assert(wave.phase=='staging' and wave.target.card.id==70)
    return wave.staging.x
  end
  local function plain(id,x,y)
    local c=card(id,x,y)
    c.purpose_rank=0
    return c
  end
  assert(stages{}==160 and stages{plain(71,160,13)}==160,'a building farther off than 12 tiles moves it')
  assert(stages{plain(71,158,0)}==144,'it waits among the machines its base knows')
  assert(stages({},plain(72,158,0))==144,'it waits among the machines it saw itself')
  local row={}
  for i=4,20 do row[i-3]=plain(80+i,i*8,0) end
  assert(stages(row)==160,'without a free place within 16 steps it lost its point')
  -- The place it moves back to is ground, and lies out of the reaches and traps.
  local corridor={staging={x=160,y=0}}
  local function apart(seen) return staging.apart(base,corridor,{card(71,158,0)},'small-biter',seen).x end
  corridor.staging={x=24,y=0}
  assert(staging.apart(base,corridor,{card(71,24,0),card(72,8,0)},'small-biter',{}).x==24,'it waits behind its base')
  corridor.staging={x=160,y=0}
  water=function(p) return p.x>130 and p.x<150 end
  assert(apart{}==130,'it waits in the water or beside the machines again')
  water=function() return false end
  assert(apart{gun(1,130,0,5)}==112,'it waits in a reach')
  base.book.traps={{position={x=110,y=0},seen=0,lost=5}}
  assert(apart{}==72,'it waits in a trap')
  base.book.traps=nil
end
print('PASS a wave waits beside the machines it knows, not among them')

-- The halves of a wave share the steps of the way; one that takes over a leg fits a copy.
do
  reset()
  book({card(60,344,0)},line())
  local g=vanilla(5,0,16,'fed-biter-5')
  local wave=gathered(g,0)
  to_staging(wave,g,300)
  local second
  for _,w in pairs(wave_registry.state().records) do if w~=wave then second=w end end
  assert(second and wave.steps[wave.step].through and second.steps[2]==wave.steps[wave.step] and second.corridor==wave.corridor,
    'the halves do not go the same way')
  local shared=second.steps[2]
  local aimed=shared.destination
  orders.refit(wave)
  assert(wave.steps[wave.step]~=shared and shared.destination==aimed and wave.steps[wave.step].plan and wave.steps[wave.step].to.x==shared.to.x,
    'the step of the other half was changed')
end
print('PASS the halves of a split wave go round on the same steps')
