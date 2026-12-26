-- Attack chains (spec 5.6): a dispatched wave with melee and ranged members
-- moves its spitters and artillery into a support group that follows the
-- front group at range and fires from behind it. The support group's orders,
-- completions, losses and its end belong to the one wave.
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
local registered=0
script.register_on_object_destroyed=function() registered=registered+1 return registered end
-- Behemoths of a mod that explode.
prototypes.mod_data={['fed-species']={data={units={['behemoth-biter']={explodes=true}}}},['fed-turret-priors']=f.priors,['fed-roles']={data={units={
  ['fed-far-spitter-1']={role='far',tier=1,chassis='spitter',slots=1},
  ['fed-far-spitter-3']={role='far',tier=3,chassis='spitter',slots=1},
  ['fed-far-spitter-4']={role='far',tier=4,chassis='spitter',slots=1},
  ['fed-slow-biter-1']={role='slow',tier=1,chassis='biter',slots=1},
  ['fed-slow-biter-3']={role='slow',tier=3,chassis='biter',slots=10},
  ['fed-slow-biter-4']={role='slow',tier=4,chassis='biter',slots=1}}}}}

local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
for _,name in ipairs{'medium-biter','big-biter','behemoth-biter','medium-spitter','big-spitter','small-spitter'} do prototypes.entity[name]=prototypes.entity[name] or prototypes.entity['small-biter'] end
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 480 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}

-- The turrets standing in this world, by unit number.
local live={}
f.placed=function() return live end

local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_watch=require('campaign.wave_watch')
local chain=require('campaign.wave_chain')
local order=require('campaign.target_order')
local weapons=require('compat.weapons')
local breach=require('field.breach')
local notes=require('campaign.wave_notes')
local engagements=require('field.engagements')
local bases=require('field.bases')
local s=engagements.state()
local G,C,D=defines.group_state,defines.command,defines.distraction

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)
-- The stub map's area search shows no placed turret; a scan sees them stand.
local intel=require('field.intelligence')
local wave_scan=intel.wave_scan
intel.wave_scan=function(...)
  local defenses,cards=wave_scan(...)
  for id in pairs(live) do defenses.standing[id]=true end
  return defenses,cards
end

-- A biter bites 60 physical every 30 ticks (120 per second); a spitter spits
-- 36 acid every 60 ticks (36 per second) at 13 tiles, one that reaches farther
-- at 20.
local function unit(name,x,y)
  local u=f.entity('unit',name,x,y,f.enemy)
  u.health,u.commandable=300,{}
  if name:find('spitter') then
    u.prototype.attack_parameters={cooldown=60,damage_modifier=36,range=name:find('far') and 20 or 13}
  else u.prototype.attack_parameters={cooldown=30,damage_modifier=1,range=1,ammo_type={action=damage(60,'physical')}} end
  return u
end

-- The engine reports a unit that changes groups as removed from the old one
-- and added to the new one: at once, or when flush() runs, both with
-- deferred 'both' or only one with 'added' or 'removed'. No event names a unit that is gone.
local deferred,queue=false,{}
local function raise(handler,event)
  if deferred=='both' or (deferred=='added' and handler==waves.unit_added)
      or (deferred=='removed' and handler==waves.unit_removed) then queue[#queue+1]={handler,event} else handler(event) end
end
local function flush()
  local list=queue
  queue={}
  for _,row in ipairs(list) do row[1](row[2]) end
end
local function leave(u)
  local old=u.commandable.parent_group
  u.commandable.parent_group=nil
  if not old then return end
  for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
  if old.valid then raise(waves.unit_removed,{group=old,unit=u}) end
end
local next_group=700
local function group_of(members,x,y,scripted)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=scripted or false,force=f.enemy,surface=f.map,
    position={x=x,y=y},state=G.moving,members=members,log={},started=0,joined=0,command=not scripted and {type=C.attack_area} or nil}
  g.set_autonomous=function() error('set_autonomous() was called') end
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.start_moving=function() assert(g.command,'the group started without an order') g.started=g.started+1 end
  g.destroy=function()
    assert(g.valid,'an invalid group was destroyed')
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
  end
  g.add_member=function(u)
    assert(g.valid,'a unit joined an invalid group')
    g.joined=g.joined+1
    leave(u)
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
    raise(waves.unit_added,{group=g,unit=u})
  end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
-- A gun turret the units see with the reach the base knows of it.
local function gun_at(x,y)
  local gun=f.entity('ammo-turret','gun-turret',x,y,f.player)
  gun.prototype.attack_parameters={range=18}
  return gun
end
-- Every script group the Director makes, oldest first.
local made={}
f.map.create_unit_group=function(q)
  local g=group_of({},q.position.x,q.position.y,true)
  made[#made+1]=g
  return g
end
local function mixed(x,y,melee,spitters,artillery,exploding)
  local list={}
  for _=1,melee do list[#list+1]=unit('small-biter',x,y) end
  for _=1,spitters do list[#list+1]=unit('small-spitter',x,y) end
  for _=1,artillery or 0 do list[#list+1]=unit('fed-far-spitter-1',x,y) end
  for _=1,exploding or 0 do list[#list+1]=unit('behemoth-biter',x,y) end
  return group_of(list,x,y)
end
local function move(g,x,y)
  g.position={x=x,y=y or 0}
  for _,u in ipairs(g.members) do u.position={x=x,y=y or 0} end
end
local function gathered(g,tick)
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return wave_registry.state().records[g.unique_id]
end
local function complete(g,tick,result)
  local before=#g.log
  g.command=nil
  game.tick=tick
  local own=waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[result or 'success'],tick=tick}
  -- Binding rule: one next order in the same event, or the group unlinked.
  assert(own and (not g.valid or (#g.log==before+1 and g.command)),'a completion did not give exactly one order')
end
local function arrive(g,tick)
  local c=g.command
  if c.type==C.compound then c=c.commands[1] end
  if c.destination then move(g,c.destination.x,c.destination.y) end
  complete(g,tick)
end
local function die(u,tick)
  local g=u.commandable.parent_group
  waves.entity_died{entity=u,damage_type={name='physical'},tick=tick}
  leave(u)
  flush()
  u.valid=false
  return g
end
-- The engine deletes the group; its members live on in none.
local function delete(g)
  for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
  g.valid=false
end
local function field(tick) waves.field(tick,{difficulty='medium'}) end
local function turret(id,x,y,standing)
  if standing then
    live[id]={unit_number=id,name='gun-turret',type='ammo-turret',valid=true,position={x=x,y=y},health=480,
      prototype=prototypes.entity['gun-turret']}
  end
  return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0}
end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points,base.book.breaches=cards,defenses or {},{},nil,nil
end
local function reset()
  wave_steps.dissolve_all('disabled')
  live,made,queue,deferred={},{},{},false
  storage.fed_breaches,storage.fed_cycle=nil,nil
  f.map.find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end
end
local function near(a,b) return math.abs(a-b)<1e-6 end
local function at(c,x,y) return near(c.destination.x,x) and near(c.destination.y,y or 0) end
-- The group falls back along y=0 toward lower x until its centre stands at x: a
-- walk ends 8 + 1.4 x sqrt(members) tiles before its destination.
local function reaches(g,x)
  local c=g.command.destination
  return math.abs(x-c.x-8-1.4*math.sqrt(#g.members))<.01 and near(c.y,0)
end
local function count(t) return table_size(t) end

-- A wave of 12 that went at its target size from its staging point at 160,0
-- at the card at 200,0, under a turret at 190,0 whose reach is 18: the front
-- walks to the staging point, then attacks the turret while it stands, then
-- the area at the card.
local function sent(standing,melee,spitters,artillery,exploding)
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},
    {turret(10,190,0,standing)})
  local g=mixed(5,0,melee or 8,spitters or 3,artillery or 1,exploding)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.phase=='dispatched' and near(wave.staging.x,160),'the wave did not go from 160,0')
  return wave,g,wave.support and wave.support.group
end
-- The same wave whose front has left its staging point.
local function marching(standing,...)
  local wave,g,support=sent(standing,...)
  arrive(g,310)
  return wave,g,support
end

-- One whose front has made its attack and is on a walk to a further target: only then the support group follows it.
local function onward(...)
  local wave,g,support=marching(...)
  wave.steps={{type='attack_area',destination={x=200,y=0},radius=16,distraction='by_enemy'},
    {type='go_to',destination={x=260,y=0},radius=8,distraction='none'},
    {type='attack_area',destination={x=300,y=0},radius=16,distraction='by_enemy'}}
  wave.step,wave.focus=2,nil
  return wave,g,support
end

-- A chain arrives together (5.6). A world in which both groups walk their own
-- orders at the pace of their real units: the front has made contact when it
-- stands at what it attacks first.
-- Besides the units of the game, slow biters and spitters that reach farther.
local roles=require('campaign.roles')
local ODD={slow={[1]={speed=.17,range=.75},[3]={speed=.19,range=1.5},[4]={speed=.24,range=1.5}},
  far={[3]={speed=.11,range=20},[4]={speed=.11,range=22}}}
local NAMES={slow='fed-slow-biter-',far='fed-far-spitter-'}
local deadlines=require('field.deadlines')
local function squad(x,y,rows)
  local list={}
  for _,row in ipairs(rows) do
    local stats=ODD[row[1]] and ODD[row[1]][row[2]] or roles.row(row[1],row[2])
    for _=1,row[3] do
      local u=unit(NAMES[row[1]] and NAMES[row[1]]..row[2] or roles.name(row[1],row[2]),x,y)
      u.prototype.speed,u.prototype.attack_parameters.range=stats.speed,stats.range
      list[#list+1]=u
    end
  end
  return group_of(list,x,y)
end
local function walk(g,p,radius)
  local dx,dy=p.x-g.position.x,p.y-g.position.y
  local d=math.sqrt(dx*dx+dy*dy)
  local m=math.max(0,math.min(deadlines.pace(g.members),d-radius))
  if m>0 then move(g,g.position.x+dx/d*m,g.position.y+dy/d*m) end
  return d-m<=radius+1e-9
end
-- One tick of the group's command. True when it stands at what it attacks.
local function obey(g,tick)
  local c=g.command
  if c.type==C.stop then
    g.waited=(g.waited or 0)+1
    if g.waited>=c.ticks_to_wait then
      g.waited=nil
      complete(g,tick)
    end
    return false
  end
  local compound=c.type==C.compound
  if compound then
    c.at=c.at or 1
    c=c.commands[c.at]
  end
  if c.type~=C.go_to_location then return walk(g,c.target and c.target.position or c.destination,1) end
  -- A leg that goes past its place to bring the group's centre there (orders.leg) ends at
  -- the place, as the engine ends it: the walk here leaves out the group's spread.
  local wave=require('campaign.wave_roster').wave(g.unique_id)
  local step=not compound and wave and (wave.group==g and wave.steps[wave.step] or wave.support and wave.support.step)
  local to=step and step.type=='go_to' and step.to
  if walk(g,to or c.destination,to and 0 or c.radius) then
    if compound then g.command.at=g.command.at+1 else complete(g,tick) end
  end
  return false
end
-- Runs the chain from the tick to at most 1,200 ticks after the contact.
-- Returns the ticks from the contact until the support group has the goal in
-- range (nil: never), and the tick each group first stood in the turret's
-- reach, or behind the hole. watch is called in every tick.
local function approach(g,support,start,goal,gun,hole,watch)
  local range=math.huge
  for _,u in ipairs(support.members) do range=math.min(range,u.prototype.attack_parameters.range) end
  local contact,in_range,entered=nil,nil,{}
  local function far(group,p) return math.sqrt((group.position.x-p.x)^2+(group.position.y-p.y)^2) end
  for tick=start+1,start+12000 do
    game.tick=tick
    if not contact then
      if obey(g,tick) or far(g,goal)<=1+1e-6 then contact,g.state=tick,G.attacking_target end
    end
    obey(support,tick)
    if watch then watch() end
    if gun then
      for name,group in pairs{front=g,support=support} do
        if not entered[name] and far(group,gun.position)<gun.reach then entered[name]=tick end
      end
    end
    if hole then
      for name,group in pairs{front=g,support=support} do
        if not entered[name] and group.position.x>hole then entered[name]=tick end
      end
    end
    if tick%60==0 then field(tick) end
    if not in_range and far(support,goal)<=range+1e-6 then in_range=tick end
    if contact and (in_range or tick>=contact+1200) then break end
  end
  assert(contact,'the front never made contact')
  return in_range and in_range-contact,entered
end
local SQUADS={
  {'small',{{'biter',1,8},{'spitter',1,4}}},
  {'medium',{{'biter',2,8},{'spitter',2,4}}},
  {'slow-1',{{'slow',1,8},{'spitter',1,4}}},
  {'slow-3',{{'slow',3,8},{'spitter',3,4}}},
  {'big',{{'biter',3,8},{'spitter',3,4}}},
  {'big, far-3',{{'biter',3,8},{'spitter',3,2},{'far',3,2}}},
  {'behemoth',{{'biter',4,8},{'spitter',4,4}}},
  {'slow-4, far-4',{{'slow',4,8},{'spitter',4,2},{'far',4,2}}},
  {'behemoth, far-4',{{'biter',4,8},{'spitter',4,2},{'far',4,2}}}}
-- A way of 30, 60 and 120 tiles: to an area without a seen turret, through a
-- hole the front meets its first enemy at, or the one 32 tiles behind it, and
-- to a turret with the reach of a gun or a laser turret.
-- Or from the staging point at 160,0 to a standing gun turret at 190,0. With
-- ground that is how the map finds free ground.
local function departed(way,kind,rows,ground)
  reset()
  f.map.find_non_colliding_position=ground or f.map.find_non_colliding_position
  local x=60+way
  if kind=='staged' then
    book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},{turret(10,190,0,true)})
    local g=squad(5,0,rows)
    local wave=gathered(g,0)
    arrive(g,10)
    assert(wave.phase=='dispatched' and near(wave.staging.x,160))
    return wave,g,{x=190,y=0},base.book.defenses[1]
  end
  if kind=='area' then
    book({})
    local g=squad(500,0,rows)
    local wave=gathered(g,0)
    local trail=require('campaign.wave_trail')
    local step=trail.step
    trail.step=function() return {target={kind='sector',card={id=9,position={x=500+way,y=0}},goal={x=500+way,y=0}}} end
    complete(g,10)
    trail.step=step
    return wave,g,{x=500+way,y=0}
  end
  local gun=type(kind)=='number' and {id=10,name='gun-turret',type='ammo-turret',position={x=x,y=0},reach=kind,seen=0}
  book({},{gun or nil})
  breach.state().queue[1]={id=1,position={x=x,y=0},tick=0,type='wall',base=base.id,turrets={gun or nil},near={},waves=0,
    assigned={},called=0}
  local g=squad(60,0,rows)
  local wave=gathered(g,10)
  assert(wave.phase=='breach' and (wave.breach.pushed==true)==not gun)
  return wave,g,kind=='push' and {x=x+32,y=0} or {x=x,y=0},gun
end
-- Where the first reach or the hole begins within 30 tiles both groups set out together, the support group at its next
-- look, and a slow one is late by what it needs longer to its range over the length.
local function together(wave,length)
  local ranged,range=wave.support.group.members,math.huge
  for _,u in ipairs(ranged) do range=math.min(range,u.prototype.attack_parameters.range) end
  return (length-range)/deadlines.pace(ranged)-length/deadlines.pace(wave.group.members)+30
end
for _,row in ipairs(SQUADS) do
  for _,run in ipairs{{30,'staged',60},{30,'area',60},{30,'hole',60},{30,18,60},{30,24,60},{60,'area',60},{60,'hole',60},{60,18,60},
      {60,24,60},{120,'area',120},{120,'hole',120},{120,18,120},{120,24,120},{30,'push',150},{120,'push',150}} do
    local way,kind,most=run[1],run[2],run[3]
    local wave,g,goal,gun=departed(way,kind,row[2])
    assert(wave.support,'no chain')
    local late,entered=approach(g,wave.support.group,10,goal,gun,kind=='push' and 60+way)
    local name=row[1]..', '..way..' tiles, '..kind
    assert(late,name..': the support group never came in range')
    if way<=30 and (kind=='push' or kind=='hole') or gun and way-gun.reach<=30 then
      most=math.max(most,together(wave,way+(kind=='push' and 32 or 0)))
    end
    assert(late<=most,name..': the support group came in range '..late..' ticks after the contact')
    if gun or kind=='push' then
      assert(entered.front and (not entered.support or entered.support>=entered.front),name..': the support group went in first')
    end
  end
end
print('PASS a chain arrives together: in range at most 60 ticks after the contact over 30 tiles, 120 over 120')

-- The head start is finite: stops of at most 600 ticks, 2,400 in all, less
-- what the wave waits anyway, before its own steps; a chain no slower than
-- its front has none.
do
  local function heads(wave)
    local list={}
    for _,step in ipairs(wave.steps) do
      if not step.head then break end
      assert(step.type=='stop' and step.distraction=='by_damage','a front that waits runs at what it sees')
      list[#list+1]=step.ticks
    end
    return list
  end
  local slow={{'biter',4,8},{'far',4,4}}
  -- (120 - (22 - 2)) / 0.055 - 120 / 0.15 = 1,018.2 ticks.
  local wave,g=departed(120,'area',slow)
  local list=heads(wave)
  assert(#list==2 and list[1]==419 and list[2]==600 and g.command.type==C.stop and g.command.ticks_to_wait==419,'the head start is '..table.concat(list,', '))
  complete(g,429)
  assert(g.command.type==C.stop and g.command.ticks_to_wait==600)
  complete(g,1029)
  assert(g.command.type==C.attack_area,'the front did not leave after its head start')
  list=heads((departed(400,'area',slow)))
  assert(#list==4 and list[4]==600,'the head start is not bounded')
  assert(#heads((departed(120,'area',{{'slow',1,8},{'spitter',1,4}})))==0,'a front that is slower waits')
  -- A chain called again starts again from where both groups stand: the
  -- support group is 20 tiles behind, and 60 ticks of waiting stand ahead.
  wave,g=departed(120,'area',slow)
  move(g,520)
  wave.steps,wave.step={{type='stop',ticks=60},{type='attack_area',destination={x=620,y=0},radius=16,distraction='by_enemy'}},1
  assert(not chain.depart(wave_registry.state(),wave,2000),'the chain split again')
  -- (100 - 20 + 20) / 0.055 - 100 / 0.15 - 60 = 1,091.5 ticks.
  list=heads(wave)
  assert(#list==2 and list[1]+list[2]==1092 and wave.support.from.x==520,'the second head start is '..table.concat(list,', '))
end
-- What the wave waited before it left is none of it; a seen reach lies 2
-- tiles behind where the support group waits; the way goes around corners.
do
  local slow={{'biter',4,8},{'far',4,4}}
  local wave=departed(30,'staged',slow)
  assert(wave.steps[1].type=='stop' and wave.step==2,'the hold before the dispatch is gone')
  -- Its reach begins 12 tiles ahead, and nobody waits in sight of it.
  assert(not wave.steps[2].head,'the front waits within 30 tiles of a reach')
  -- To the reach 42 tiles ahead: 40 / 0.055 - 42 / 0.15 = 447.3.
  wave=departed(60,18,slow)
  assert(wave.steps[1].head and wave.steps[1].ticks==448 and not wave.steps[2].head,'the head start to a reach is '..tostring(wave.steps[1].ticks))
  -- A support group ahead of the front on the way needs less.
  wave=departed(120,'area',slow)
  move(wave.group,520)
  move(wave.support.group,550)
  wave.steps,wave.step={{type='attack_area',destination={x=620,y=0},radius=16,distraction='by_enemy'}},1
  chain.depart(wave_registry.state(),wave,2000)
  -- (100 - 20 - 30) / 0.055 - 100 / 0.15 = 242.4.
  assert(wave.steps[1].head and wave.steps[1].ticks==243,'the head start ignores where the support group stands')
  assert(wave.support.group.command.type==C.attack_area and at(wave.support.group.command,620),'the support group did not turn to the new target at once')
  -- Around a corner: 60 down, then 60 across, through a leg that is walked.
  wave=departed(120,'area',slow)
  move(wave.group,500)
  move(wave.support.group,500)
  wave.steps,wave.step={{type='go_to',destination={x=500,y=60},radius=8,distraction='by_damage'},
    {type='attack_area',destination={x=560,y=60},radius=16,distraction='by_enemy'}},1
  chain.depart(wave_registry.state(),wave,2000)
  assert(wave.steps[1].ticks==419 and at(wave.support.group.command,560,60),'the way cuts the corner')
  -- A support group beside the way walks to it first: past the corner, and
  -- behind where the front leaves.
  for _,row in ipairs{{500,80,291},{485,-20,1473}} do
    move(wave.support.group,row[1],row[2])
    wave.steps,wave.step={wave.steps[#wave.steps-1],wave.steps[#wave.steps]},1
    chain.depart(wave_registry.state(),wave,2000)
    local ticks=0
    for _,head in ipairs(wave.steps) do ticks=ticks+(head.head and head.ticks or 0) end
    assert(ticks==row[3],'the head start from beside the way is '..ticks)
  end
  -- A push goes through the hole, whatever legs its straight walk has: the support group waits 30 tiles before that.
  local quick={{'biter',1,8},{'spitter',1,4}}
  wave=departed(60,'push',quick)
  wave.steps,wave.step={{type='go_to',destination={x=90,y=40},radius=8,distraction='by_damage'},
    {type='attack_area',destination={x=120,y=80},radius=16,distraction='by_enemy'}},1
  chain.follow(wave_registry.state(),wave,2000)
  assert(at(wave.support.group.command,90),'the support group does not wait before the hole')
  move(wave.group,121)
  chain.follow(wave_registry.state(),wave,2100)
  assert(at(wave.support.group.command,120,80),'the support group does not go on with the front in the hole')
  -- One with a way through the passage follows that way, and not the straight walk.
  wave=departed(60,'push',quick)
  wave.steps,wave.step={{type='go_to',destination={x=90,y=40},radius=8,distraction='by_damage',through=true},
    {type='attack_area',destination={x=120,y=80},radius=16,distraction='by_enemy'}},1
  chain.follow(wave_registry.state(),wave,2000)
  -- From 60,0 to the passage at 90,40, which is 50 tiles.
  assert(at(wave.support.group.command,72,16),'the support group does not follow the way through the passage')
  -- Nobody waits for a support group that is gone.
  wave=departed(120,'area',slow)
  wave.support.group.valid,wave.support.group.position=false,nil
  wave.steps,wave.step={wave.steps[#wave.steps]},1
  chain.depart(wave_registry.state(),wave,2000)
  assert(#wave.steps==1,'the front waits for a support group that is gone')
  -- A wave with nothing to attack has no head start.
  wave=departed(120,'area',slow)
  wave.steps,wave.step={{type='stop',ticks=60}},1
  chain.depart(wave_registry.state(),wave,2000)
  assert(#wave.steps==1)
end
print('PASS the head start is worked out from both paces and the way, and finite')

-- The support group on the way to the first target.
do
  -- It waits 30 tiles before the first reach, in stops of 15 to 60 ticks that end when the front is so near that it
  -- enters first: the support group has 28 tiles to go to 2 before the reach, the faster front 30.27 to the reach.
  local seen={{id=10,name='gun-turret',type='ammo-turret',position={x=150,y=0},reach=18,seen=0},
    {id=11,name='gun-turret',type='ammo-turret',position={x=180,y=0},reach=18,seen=0}}
  local function before_guns(rows)
    reset()
    book({},seen)
    breach.state().queue[1]={id=1,position={x=180,y=0},tick=0,type='wall',base=base.id,turrets={seen[2]},near={},waves=0,assigned={},called=0}
    local wave=gathered(squad(60,0,rows),10)
    return wave,wave.group,wave.support.group
  end
  local wave,g,support=before_guns{{'biter',1,8},{'spitter',1,4}}
  assert(support.command.type==C.go_to_location and support.command.radius==1 and at(support.command,102)
    and support.command.distraction==D.none,'the support group does not go to 30 tiles before the first reach')
  for _,row in ipairs{{60,60},{97,48},{101.6,15}} do
    move(g,row[1])
    if support.command.type==C.go_to_location then arrive(support,100) else complete(support,200) end
    assert(support.command.type==C.stop and support.command.ticks_to_wait==row[2],'at '..row[1]..' the support group waits '..support.command.ticks_to_wait)
  end
  move(g,101.8)
  complete(support,300)
  assert(at(support.command,132),'the way did not open with the front so near that it enters first')
  -- Nothing is before it after the second reach: it makes the attack of the front, while that still walks to it.
  move(g,131.6)
  chain.follow(wave_registry.state(),wave,400)
  assert(support.command.type==C.go_to_location,'the second reach holds nobody')
  move(g,131.8)
  chain.follow(wave_registry.state(),wave,500)
  assert(support.command.type==C.attack_area and at(support.command,180),'the support group does not go at what the front is sent to')
  -- One that is faster than its front walks no farther than that stands, until it has entered the last reach.
  wave,g,support=before_guns{{'slow',1,8},{'spitter',1,4}}
  assert(at(support.command,60),'a faster support group does not wait for its front')
  for _,x in ipairs{100,131,161} do
    move(g,x)
    -- Past its walk it is on the attack.
    if x>144 then wave.step=#wave.steps end
    chain.follow(wave_registry.state(),wave,600+x)
    assert(support.command.type==C.go_to_location and at(support.command,x),'a faster support group goes ahead of its front at '..x)
  end
  move(g,163)
  chain.follow(wave_registry.state(),wave,800)
  assert(support.command.type==C.attack_area and at(support.command,180),'a faster support group does not attack with the front in the reach')
  -- Where the first reach or the hole begins within 30 tiles of where they leave, it stays there until the front has gone
  -- a tile, however late that is, in stops of 15 ticks. The last is a front hardly faster than its spitters.
  for _,row in ipairs{{30,'hole',{{'biter',1,8},{'spitter',1,4}}},{47.5,18,{{'slow',1,8},{'spitter',2,4}}}} do
    wave=departed(row[1],row[2],row[3])
    g,support=wave.group,wave.support.group
    for tick=25,625,15 do
      assert(support.command.type==C.stop and support.command.ticks_to_wait==15 and support.command.distraction==D.by_damage,
        row[2]..': the support group does not wait where it stands')
      if tick==610 then move(g,60.9) elseif tick==625 then move(g,61.1) end
      complete(support,tick)
    end
    assert(support.command.type==C.attack_area,row[2]..': the support group does not go with its front')
  end
  -- So it does while a head start is left that a save of 0.41 brings, and with another reach farther on.
  seen[1].position.x=90
  wave,g,support=before_guns{{'biter',1,8},{'spitter',1,4}}
  table.insert(wave.steps,wave.step,{type='stop',ticks=600,distraction='by_damage',head=true})
  complete(support,100)
  assert(support.command.type==C.stop,'the support group goes alone through the first reach to its place before the second')
  move(g,62)
  complete(support,115)
  assert(at(support.command,132),'the support group does not go on to its place before the second reach')
  seen[1].position.x=150
  -- Where there is no reach it attacks at once.
  support=departed(30,'area',{{'biter',1,8},{'spitter',1,4}}).support.group
  assert(#support.log==1 and support.command.type==C.attack_area and support.command.distraction==D.by_enemy,'the support group does not attack at once')
  -- A front that fights on its way is not waited for, and nobody is sent past it: neither to the place before the next
  -- reach nor to where it leaves from.
  for _,x in ipairs{60,80} do
    wave,g,support=before_guns{{'biter',1,8},{'spitter',1,4}}
    move(g,x)
    g.state=G.attacking_distraction
    chain.follow(wave_registry.state(),wave,400)
    assert(support.command.type==C.attack_area and at(support.command,math.max(60,x-11)) and support.command.distraction==D.by_enemy,
      'the support group leaves a front that fights at '..x)
  end
  -- On a walk on which the front is deaf the support group is deaf too: a gun beside the way draws neither off. Once the
  -- front attacks it gets the order again.
  wave=departed(60,'area',{{'biter',1,8},{'spitter',1,4}})
  g,support=wave.group,wave.support.group
  for _,attack in ipairs{{type='attack_area',destination={x=560,y=0},radius=16,distraction='by_enemy'},
      {type='attack',target_id=12,name='gun-turret',position={x=560,y=0},surface='nauvis',distraction='by_enemy'}} do
    turret(12,560,0,true)
    wave.steps,wave.step,wave.focus={{type='go_to',destination={x=540,y=0},radius=8,distraction='none'},attack},1,nil
    chain.follow(wave_registry.state(),wave,700)
    assert(support.command.type==C[attack.type] and support.command.distraction==D.none,'the support group is not deaf on the walk of its front')
    local before=#support.log
    wave.step=2
    chain.follow(wave_registry.state(),wave,820)
    assert(#support.log==before+1 and support.command.type==C[attack.type] and support.command.distraction==D.by_enemy,
      'the support group stays deaf while the front attacks')
  end
  -- The running walk stays the same when only the ground it found differs.
  wave,g,support=before_guns{{'biter',1,8},{'spitter',1,4}}
  local orders=#support.log
  f.map.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
  chain.follow(wave_registry.state(),wave,600)
  assert(#support.log==orders,'the ground it found gave the same walk again')
  -- Its attack stays the same wherever the front stands by now.
  wave=departed(60,'area',{{'biter',1,8},{'spitter',1,4}})
  move(wave.group,600)
  chain.follow(wave_registry.state(),wave,600)
  assert(#wave.support.group.log==1 and at(wave.support.group.command,560),'the running attack was given again')
  -- A turret of the plan that fell is none of its targets.
  wave=departed(30,'staged',{{'biter',1,8},{'spitter',1,4}})
  live[10]=nil
  arrive(wave.group,590)
  move(wave.group,162)
  chain.follow(wave_registry.state(),wave,600)
  assert(wave.support.group.command.type==C.attack_area and at(wave.support.group.command,200),'a fallen turret ends the way')
end
print('PASS the support group waits 30 tiles before a reach until its front enters it first, and makes the same attack at once')

-- The ground there is blocked: the support group waits on ground outside every
-- seen reach the front has not entered, if need be up to 32 tiles back along
-- the way, else where the front stands.
do
  -- A gun turret at 150,0 (reach from 132,0: it waits at 102,0), one at 180,0
  -- (reach from 162,0: at 132,0) and more of them, and where blocked ground
  -- sends it: to ground(p), else p is free.
  local function blocked(ground,more,first)
    reset()
    local seen={{id=10,name='gun-turret',type='ammo-turret',position={x=first or 150,y=0},reach=18,seen=0},
      {id=11,name='gun-turret',type='ammo-turret',position={x=180,y=0},reach=18,seen=0}}
    for _,t in ipairs(more or {}) do seen[#seen+1]=t end
    book({},seen)
    breach.state().queue[1]={id=1,position={x=180,y=0},tick=0,type='wall',base=base.id,turrets={seen[2]},near={},waves=0,assigned={},called=0}
    f.map.find_non_colliding_position=function(_,p,radius)
      -- The place before the hole, where the front goes first, is free (radius 4).
      if radius~=8 then return {x=p.x,y=p.y} end
      return ground(p)
    end
    local wave=gathered(squad(60,0,{{'biter',1,8},{'spitter',1,4}}),10)
    return wave.support.group,wave.group
  end
  -- Blocked from the given x on to 1.5 tiles inside the reach, where the
  -- nearest free ground is.
  local function border(from,to)
    return function(p) return p.x>from and p.x<to and {x=to,y=0} or {x=p.x,y=p.y} end
  end
  local support,front=blocked(border(98,133.5))
  assert(at(support.command,98),'blocked ground sends the support group to '..support.command.destination.x..' before the front')
  -- No ground at all there is the same.
  support=blocked(function(p) return p.x<=98 and {x=p.x,y=p.y} or nil end)
  assert(at(support.command,98),'without ground at its place it does not wait farther back')
  -- Ground in another seen reach, though the way never enters that one.
  local beside={id=12,name='gun-turret',type='ammo-turret',position={x=102,y=-25},reach=18,seen=0}
  local function aside(p) return p.x>98 and p.x<106 and {x=102,y=-8} or {x=p.x,y=p.y} end
  support=blocked(aside,{beside})
  assert(at(support.command,98),'it waits in the reach beside the way')
  support=blocked(aside)
  assert(at(support.command,102,-8),'free ground outside every reach was not taken')
  -- In the back of one that fires into an arc.
  beside.arc=weapons.edges({turn_range=1/3},0)
  support=blocked(aside,{beside})
  assert(at(support.command,102,-8),'it does not wait behind a turret that faces away')
  beside.arc=nil
  support=blocked(function(p) return p.x==102 and {x=102,y=-6.9} or {x=p.x,y=p.y} end,{beside})
  assert(at(support.command,102,-6.9),'free ground just outside the reach was not taken')
  -- The front is through the first reach before the support group comes to its place before the second: that one is open.
  support,front=blocked(function(p) return p.x==132 and {x=133,y=5} or {x=p.x,y=p.y} end)
  move(front,110)
  chain.follow(wave_registry.state(),wave_registry.state().records[front.unique_id],300)
  assert(at(support.command,133,5),'the reach before its place is still closed')
  -- 32 tiles back and no farther; never behind where it left.
  support=blocked(border(70,133.5))
  assert(at(support.command,70),'it does not look 32 tiles back')
  support=blocked(border(69,133.5))
  assert(at(support.command,60),'without ground it does not stay with the front')
  local looked={}
  blocked(function(p) looked[#looked+1]=p.x end,nil,120)
  assert(table.concat(looked,' ')=='72 68 64 60','it looks for ground at '..table.concat(looked,' '))
end
-- On its own orders, with an obstacle from 6 tiles before the border of the
-- reach to 1.5 behind it.
for _,row in ipairs(SQUADS) do
  for _,run in ipairs{{30,18},{60,18},{60,24},{120,18},{120,24}} do
    local way,reach=run[1],run[2]
    local from,to=60+way-reach-6,60+way-reach+1.5
    local wave,g,goal,gun=departed(way,reach,row[2],function(_,p)
      return p.x>from and p.x<to and {x=to,y=0} or {x=p.x,y=p.y}
    end)
    local late,entered=approach(g,wave.support.group,10,goal,gun)
    local name=row[1]..', '..way..' tiles, blocked before a reach of '..reach
    assert(entered.front and (not entered.support or entered.support>=entered.front),name..': the support group went in first')
    assert(late and late<=(way==30 and math.max(60,together(wave,way)) or 120),name..': the support group came in range '..tostring(late)..' ticks after the contact')
  end
end
print('PASS where the ground before a reach is blocked the support group waits farther back, never inside')

-- The split: the spitters and the artillery go into one script group made
-- where the wave stands at dispatch; everything else stays in the wave's own
-- group, which gets the dispatch order. The wave still counts and tracks all
-- of them, whenever the engine reports the change of groups.
for _,late in ipairs{false,'both','added','removed'} do
  reset()
  deferred=late
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},{turret(10,190,0)})
  local g=mixed(5,0,8,3,1)
  local wave=gathered(g,0)
  assert(not wave.support and #made==0,'a wave split before its dispatch')
  arrive(g,300)
  assert(wave.slots==12 and count(wave.members)==12,'the split lost units before the engine reported them')
  flush()
  local support=made[1]
  assert(#made==1 and wave.support and wave.support.group==support and wave.support.id==support.unique_id,'the mixed wave did not split')
  assert(near(support.position.x,160) and support.started==1 and support.is_script_driven,'the support group does not start at the staging point')
  assert(#g.members==8 and #support.members==4,'the halves are '..#g.members..' and '..#support.members)
  for _,u in ipairs(g.members) do assert(u.name=='small-biter') end
  for i,u in ipairs(support.members) do
    assert(u.name~='small-biter' and (i==1 or u.unit_number>support.members[i-1].unit_number),'the units did not change by unit number')
  end
  assert(wave.slots==12 and wave.dispatch_slots==12 and count(wave.members)==12,'the support group left the wave')
  assert(g.command.type==C.go_to_location and at(g.command,160),'the front did not get the dispatch order')
  assert(count(wave_registry.state().records)==1 and waves.is_wave(support),'the support group is a wave of its own')
  -- The engine reports the started script group as gathered: no second wave,
  -- whatever its script flag says.
  waves.on_gathered{group=support,tick=301}
  support.is_script_driven=false
  waves.on_gathered{group=support,tick=301}
  assert(count(wave_registry.state().records)==1 and wave.support.group==support,'the support group was adopted as a wave')
end
print('PASS a dispatched wave\'s spitters and artillery become its support group, never a wave of its own')

do
  local wave=sent(false,12,0,0)
  assert(not wave.support and #made==0,'a wave of biters split')
  wave=sent(false,0,12,0)
  assert(not wave.support and #made==0,'a wave of spitters split')
end
print('PASS a wave of one kind does not split')

-- Following, while its front walks to a further target: 120 ticks after the last follow step the support group gets
-- go_to_location, by_damage, to the point on the approach that lies its
-- shortest range - 2 (13 - 2) behind the front, at most back at the start
-- of the approach.
do
  local wave,g,support=onward()
  move(g,185)
  local before=#support.log
  field(360)
  assert(#support.log==before,'a follow step came before 120 ticks')
  field(420)
  local c=support.command
  assert(#support.log==before+1 and c.type==C.go_to_location and at(c,174) and c.distraction==D.none,
    'the support group does not follow 11 tiles behind the front')
  move(g,198)
  field(480)
  assert(#support.log==before+1,'a follow step came before 120 ticks')
  field(540)
  assert(#support.log==before+2 and at(support.command,187),'the second follow step is missing')
  -- A step that changes nothing leaves the running order alone.
  move(g,203)
  field(660)
  assert(#support.log==before+2,'the running walk was given again')
  -- A command of the engine's in its place is replaced by the next step.
  support.command={type=C.wander}
  field(780)
  assert(#support.log==before+3 and support.command.type==C.go_to_location,'the engine\'s command was left')
  -- Near the start of the approach it stays there.
  move(g,165)
  field(900)
  assert(at(support.command,160),'the support group goes behind the start of the approach')
  -- Around a corner the stand-off runs along the approach.
  wave.staging={x=100,y=0}
  wave.corridor={path={{x=0,y=0},{x=160,y=0},{x=160,y=60},{x=200,y=60}}}
  move(g,163,60)
  field(1020)
  assert(at(support.command,160,52),'the follow point leaves the approach at its corner')
  -- Only ground the members can stand on, else the front's own place.
  f.map.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
  move(g,190,60)
  field(1140)
  assert(at(support.command,182,60),'the follow point is not standable ground')
  f.map.find_non_colliding_position=function() end
  move(g,160,30)
  field(1260)
  assert(at(support.command,160,30),'without ground the support group does not go to the front')
end
print('PASS every 120 ticks the support group goes to the approach at its range - 2 behind the front')

-- While the front fights on such a walk (attacking_target or attacking_distraction) the
-- support group attacks the area at that point, radius its shortest range -
-- 2, by_enemy. The shortest range is that of its living members.
for _,state in ipairs{'attacking_target','attacking_distraction'} do
  local wave,g,support=onward()
  move(g,188)
  g.state=G[state]
  field(420)
  local c=support.command
  assert(c.type==C.attack_area and at(c,177) and c.radius==11 and c.distraction==D.by_enemy,'the support group does not fight with the front: '..state)
  local before=#support.log
  move(g,189.5)
  field(540)
  assert(#support.log==before,'the running attack was given again for a step of the front')
  move(g,191)
  field(660)
  assert(#support.log==before+1 and at(support.command,180),'the attack did not move with the front')
  for _,u in ipairs{table.unpack(support.members)} do
    if u.name=='small-spitter' then die(u,700) end
  end
  waves.poll(705,{})
  field(780)
  assert(support.command.radius==18 and at(support.command,173),'the stand-off is not the artillery\'s once the spitters died')
  g.state=G.moving
  field(900)
  assert(support.command.type==C.go_to_location,'the support group does not follow on after the fight')
  assert(wave.support)
end
-- At the start of the approach the point stays while the range changes, and a
-- stand-off as long as a walk's radius is still an attack.
do
  local wave,g,support=onward()
  g.state=G.attacking_target
  field(420)
  assert(support.command.radius==11 and at(support.command,160))
  for _,u in ipairs{table.unpack(support.members)} do
    if u.name=='small-spitter' then die(u,430) end
  end
  waves.poll(435,{})
  field(540)
  assert(support.command.radius==18 and at(support.command,160),'the attack kept the range of dead spitters')
  g.state=G.moving
  for _,u in ipairs(support.members) do u.prototype.attack_parameters.range=10 end
  field(660)
  assert(support.command.type==C.go_to_location)
  g.state=G.attacking_target
  field(780)
  assert(support.command.type==C.attack_area and support.command.radius==8,'the support group walks on while the front fights')
  assert(wave.support)
end
print('PASS while the front fights the support group attacks the area at that point with its range')

-- A focus step (5.2.14 point 5): the support group gets the same attack (distraction none) as soon as nothing holds it
-- back, also while the front still walks to it, and keeps to it while the turret stands.
do
  local wave,g,support=marching(true)
  assert(wave.focus and wave.focus.id==10 and g.command.target==live[10])
  assert(support.command.type==C.stop)
  -- One that is at its target without a step, as at a wall before it, has set out.
  g.state=G.attacking_target
  complete(support,330)
  g.state=G.moving
  move(g,162)
  local c=support.command
  assert(g.state==G.moving and c.type==C.attack and c.target==live[10] and c.distraction==D.none,'the support group does not attack the focused turret')
  local before=#support.log
  move(g,180)
  g.state=G.attacking_target
  waves.poll(450,{})
  g.state=G.moving
  field(540)
  field(660)
  assert(#support.log==before,'the support group left or repeated its attack while the turret stands')
  -- The turret falls: the support group's own completion gives its next
  -- order, also when it is reported before the front's.
  g.state=G.attacking_target
  live[10]=nil
  complete(support,700)
  assert(support.command.type==C.attack_area and at(support.command,169),'the support group did not go on after the turret fell')
  complete(g,700)
  assert(g.command.type==C.attack_area and at(g.command,200))
end
print('PASS in a focus step the support group makes the same attack as the front')

-- A front that hunts a player is followed: the support group neither hunts with it nor goes on alone to what comes after.
do
  local wave,g,support=marching()
  local hunted=f.entity('character','character',185,30,f.player)
  table.insert(wave.steps,wave.step,{type='attack',hunt=1,target_id=hunted.unit_number,name='character',position={x=185,y=30},
    surface='nauvis',distraction='by_enemy'})
  move(g,180)
  field(420)
  assert(support.command.type==C.go_to_location and at(support.command,169),'the support group leaves a front that hunts a player')
  g.state=G.attacking_target
  field(540)
  assert(support.command.type==C.attack_area and at(support.command,169),'it does not fight with a front that hunts a player')
end
print('PASS the support group follows a front that hunts a player')

-- So it does when the front razes what its strike left standing (ruling T37-9), with
-- the same distraction.
do
  local wave,g,support=marching()
  prototypes.entity['assembling-machine-1']=prototypes.entity['assembling-machine-1'] or {}
  local e=f.entity('assembling-machine','assembling-machine-1',200,0,f.player)
  base.book.cards[1].id=e.unit_number
  move(g,200)
  g.state=G.attacking_target
  complete(g,400)
  assert(g.command.type==C.attack and g.command.target==e,'the front does not raze its target')
  waves.poll(405,{})
  local c=support.command
  assert(c.type==C.attack and c.target==e and c.distraction==D.by_enemy,'the support group does not raze with the front')
  e.valid=false
  -- The wave goes on to the next target as a chain, from where its front stands.
  local next_one=f.entity('assembling-machine','assembling-machine-1',240,0,f.player)
  base.book.cards[2]={id=next_one.unit_number,name=next_one.name,kind='assembling-machine',position={x=240,y=0},seen=0,purpose_rank=1}
  base.book.defenses={}
  g.state=G.moving
  game.tick,g.command=500,nil
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=500}
  assert(wave.target.card==base.book.cards[2] and wave.support and wave.support.from.x==200 and wave.support.followed==500
    and support.command.type==C.go_to_location,'the support group does not go on with the front')
  next_one.valid=false
  base.book.cards={}
  while wave.steps[wave.step].type~='attack_area' do wave.step=wave.step+1 end
  move(g,240)
  complete(g,600)
  assert(wave.phase=='home' and not wave.support)
end
print('PASS the support group razes a building with the front, and goes on with it')

-- Animals that explode (compat.species) are the front alone, and the other melee keep away with the support group. Once they
-- are gone the rest is a chain of its own.
do
  local function names(group)
    local n={}
    for _,u in ipairs(group.members) do n[u.name]=(n[u.name] or 0)+1 end
    return (n['behemoth-biter'] or 0)..' '..(n['small-biter'] or 0)..' '..(n['small-spitter'] or 0)
  end
  local function groups(melee,spitters,exploding)
    local wave,g,support=sent(true,melee,spitters,0,exploding)
    return names(g)..' | '..(support and names(support) or 'none'),wave,g,support
  end
  for _,case in ipairs{{8,3,1,'1 8 0 | 0 0 3'},{8,3,2,'2 0 0 | 0 8 3'},{10,0,2,'2 0 0 | 0 10 0'},{0,3,9,'9 0 0 | 0 0 3'},{0,0,12,'12 0 0 | none'}} do
    local got=groups(case[1],case[2],case[3])
    assert(got==case[4],case[1]..' melee, '..case[2]..' spitters and '..case[3]..' that explode: '..got)
  end
  -- Melee behind them follow 12 tiles off, spitters among them by their own range.
  for _,case in ipairs{{0,12},{3,11}} do
    local _,wave,g,support=groups(10,case[1],2)
    wave.steps={{type='go_to',destination={x=260,y=0},radius=8,distraction='none'},{type='attack_area',destination={x=300,y=0},radius=16,distraction='by_enemy'}}
    wave.step,wave.focus=1,nil
    wave.support.from={x=160,y=0}
    move(g,250)
    g.state=G.attacking_target
    wave.support.missed=wave.steps[1]
    chain.follow(wave_registry.state(),wave,400)
    assert(support.command.type==C.attack_area and support.command.radius==case[2],case[1]..' spitters: '..support.command.radius..' tiles off')
  end
  -- They wait until the exploding ones are in the reach of the first turret, or 12 tiles before what they attack where none is
  -- known. A chain without such animals sets out with its front.
  local function goes(exploding,known,from,front,pace)
    local _,wave,g,support=groups(8,3,exploding)
    arrive(g,310)
    if not known then
      base.book.defenses,wave.notes.defenses={},{}
      wave.steps[wave.step]={type='attack_area',destination={x=200,y=0},radius=16,distraction='by_enemy'}
      wave.focus=nil
    end
    wave.support.from={x=from,y=0}
    for _,u in ipairs(g.members) do u.prototype=setmetatable({speed=pace},{__index=u.prototype}) end
    move(g,front)
    move(support,from)
    g.state,wave.support.step,support.command=G.moving,nil,nil
    chain.follow(wave_registry.state(),wave,400)
    local c=support.command
    return c.type==C.stop and 'stays' or c.type==C.go_to_location and 'to '..c.destination.x or 'attacks'
  end
  for _,row in ipairs{{0,true,160,162,'attacks'},{2,true,160,171,'stays'},{2,true,160,173,'attacks'},
      {2,true,100,171,'to 142'},{2,true,100,173,'attacks'},{0,true,100,150,'attacks'},
      -- Slower than the others, which do not overtake them.
      {2,true,100,110,'to 110',.1},{2,true,100,171,'to 142',.1},{2,true,160,171,'stays',.1},{2,true,100,173,'attacks',.1},
      {2,false,160,187,'stays'},{2,false,160,189,'attacks'},{2,false,100,187,'to 158'},{0,false,160,162,'attacks'}} do
    local got=goes(row[1],row[2],row[3],row[4],row[6])
    assert(got==row[5],row[1]..' that explode, '..(row[2] and 'a known gun' or 'no known gun')..', from '..row[3]..', front at '..row[4]..': '..got)
  end
  local _,wave,g,support=groups(8,3,2)
  arrive(g,310)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(names(wave.group)=='0 8 0' and wave.support and names(wave.support.group)=='0 0 3' and count(wave.members)==11,
    'the rest is no chain once the exploding ones are gone')
  assert(wave.group.command and wave.support.group.command and wave_registry.state().groups[wave.support.id]==wave.id
    and wave_registry.state().groups[wave.group.unique_id]==wave.id,'a group of it has no order, or its wave is unknown')
  -- The rest goes on along the way it has walked, and its spitters are not sent back to its first corner.
  _,wave,g,support=groups(10,3,2)
  arrive(g,310)
  live[10].position={x=190,y=80}
  book({},{turret(10,190,80,true)})
  wave.notes.defenses={}
  local function corner(x,y) return {type='go_to',to={x=x,y=y},destination={x=x,y=y},radius=8,distraction='none'} end
  wave.steps={corner(60,0),corner(60,80),corner(160,80),
    {type='attack',target_id=10,name='gun-turret',position={x=190,y=80},surface='nauvis',distraction='by_enemy'}}
  wave.step,wave.support.from=4,{x=5,y=0}
  for x,group in pairs{[185]=g,[167]=support} do
    group.position={x=x,y=80}
    for _,u in ipairs(group.members) do u.position={x=x,y=80} end
  end
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.support.group.command.type==C.attack,'the spitters walk back as the exploding ones are gone')
  live[10].position={x=190,y=0}
  -- One that goes home as they die does not split.
  _,wave,g=groups(8,3,2)
  arrive(g,310)
  book({})
  wave.steps,wave.step={{type='attack',target_id=999,name='gun-turret',position={x=190,y=0},surface='nauvis'}},1
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.phase=='home' and not wave.support and #wave.group.members==11,'a wave on its way home is split')
  _,wave,g=groups(8,3,2)
  wave_steps.walk_home(wave,320)
  assert(not wave.support and #wave.group.members==13,'the way home is walked apart')
end
print('PASS exploding animals go first, and the others keep away from them')

-- The next focused turret: the support group's attack goes over to it.
do
  local wave,g,support=marching(true)
  live[11]={unit_number=11,name='gun-turret',type='ammo-turret',valid=true,position={x=195,y=0},health=480,
    prototype=prototypes.entity['gun-turret']}
  table.insert(wave.steps,wave.step+1,{type='attack',target_id=11,name='gun-turret',position={x=195,y=0},surface='nauvis',
    distraction='none',plan=true})
  move(g,180)
  g.state=G.attacking_target
  waves.poll(315,{})
  assert(support.command.target==live[10])
  live[10]=nil
  complete(g,400)
  waves.poll(405,{})
  assert(support.command.type==C.attack and support.command.target==live[11],'the support group did not go over to the next turret')
end
print('PASS the support group goes over to the next turret with the front')

-- The support group's completions (5.2.2): each gives exactly one next order
-- in the same event.
do
  local wave,g,support=onward()
  move(g,185)
  field(420)
  -- Arrived, and the front stands: it waits in stops of 60 ticks.
  arrive(support,450)
  assert(support.command.type==C.stop and support.command.ticks_to_wait==60 and support.command.distraction==D.by_damage,
    'the support group does not wait at its point')
  complete(support,510)
  assert(support.command.type==C.stop,'the wait was not renewed')
  -- The front went on: the next order follows it at once.
  move(g,198)
  complete(support,570)
  assert(support.command.type==C.go_to_location and at(support.command,187),'the support group does not follow on from its completion')
  -- A failed order waits 60 ticks, whatever the follow step says, and is
  -- given again.
  complete(support,580,'fail')
  support=wave.support.group
  assert(support.command.type==C.stop and support.command.ticks_to_wait==60,'a failed order did not wait')
  local before=#support.log
  chain.follow(wave_registry.state(),wave,639)
  assert(#support.log==before,'a failed order came again within 60 ticks')
  complete(support,640)
  assert(support.command.type==C.go_to_location and at(support.command,187),'a failed order was not given again')
  complete(support,650,'deleted')
  chain.follow(wave_registry.state(),wave,710)
  assert(support.command.type==C.go_to_location,'a follow step does not give a failed order again after 60 ticks')
  -- The event of an order the Director replaced changes nothing.
  before=#support.log
  assert(not waves.on_command_completed{unit_number=support.unique_id,result=defines.behavior_result.deleted,tick=720})
  assert(#support.log==before,'a replaced order\'s event gave an order')
  -- A command the engine gave in its place is replaced by the group's own.
  support.command={type=C.wander}
  assert(waves.on_command_completed{unit_number=support.unique_id,result=defines.behavior_result.deleted,tick=730})
  assert(#support.log==before+1 and support.command.type==C.go_to_location,'the support group did not get its order back')
  -- Left without a command, it gets one with the next follow step.
  support.command=nil
  field(900)
  assert(support.command and support.command.type==C.go_to_location,'a support group without an order was left so')
  -- While the front fights it attacks the area round it. The engine ends such an attack after one round of blows: the
  -- support group gets it again at once, but one that is over within 15 ticks found nothing: it waits 60.
  g.state=G.attacking_target
  chain.follow(wave_registry.state(),wave,960)
  assert(support.command.type==C.attack_area)
  before=#support.log
  complete(support,975)
  assert(#support.log==before+1 and support.command.type==C.attack_area,'an attack on an area that is over is not given again at once')
  complete(support,989)
  assert(support.command.type==C.stop and support.command.ticks_to_wait==60 and support.command.distraction==D.by_enemy,
    'an attack that ends at once comes again and again')
  complete(support,1049)
  assert(support.command.type==C.attack_area,'the attack does not go on after the stop')
  -- One that failed waits as any other order.
  complete(support,1080,'fail')
  support=wave.support.group
  assert(support.command.type==C.stop and support.command.ticks_to_wait==60,'a failed attack comes again at once')
  -- The front died this tick and the poll has not seen it yet.
  for _,u in ipairs{table.unpack(g.members)} do die(u,980) end
  complete(support,981)
  assert(support.command.type==C.stop,'without a front the support group got no order')
  -- So did the engine's end of the front, and the support group's last member.
  wave,g,support=marching()
  g.valid,g.position,g.state=false,nil,nil
  complete(support,320)
  assert(support.command.type==C.stop,'with an invalid front the support group got no order')
  wave,g,support=marching()
  for _,u in ipairs{table.unpack(support.members)} do die(u,320) end
  complete(support,321)
  assert(support.command.type==C.stop)
  -- The event of a group whose last member died ends the chain and gives no order.
  local id,orders=support.unique_id,#g.log
  support.valid,support.command=false,nil
  assert(waves.on_command_completed{unit_number=id,result=defines.behavior_result.deleted,tick=322})
  assert(not wave.support and wave.slots==8 and #g.log==orders)
end
print('PASS every completion of the support group gives its next order in the same event')

-- The support group is made in the middle of another group, where perhaps none of its units has room, and there every
-- order it gets may fail. So when one fails it goes on in a new group, made where one of its largest members stands,
-- the nearest to the middle of all. Another one would not help: only after an order that succeeded a failure forms it
-- once more.
do
  local function spread(group,x)
    for i,u in ipairs(group.members) do
      u.position={x=x+i,y=i}
      local size=i==4 and .4 or .2
      u.prototype.collision_box={left_top={x=-size,y=-size},right_bottom={x=size,y=size}}
    end
    group.position={x=x+2.5,y=2.5}
  end
  local wave,g,support=onward()
  spread(support,150)
  local front,old=wave.group,support.unique_id
  chain.follow(wave_registry.state(),wave,400)
  complete(support,410,'fail')
  local new=wave.support.group
  assert(new~=support and not support.valid and wave.group==front,'a support group whose order failed stays where it is')
  assert(new.position.x==154 and new.position.y==4 and #new.members==4 and new.started==1,'the new group is not made at its largest, or does not set out')
  assert(wave.support.id==new.unique_id and waves.is_wave(new) and wave_registry.state().groups[old]==nil and count(wave.members)==12,
    'the wave does not know its new support group')
  assert(new.command.type==C.stop and new.command.ticks_to_wait==60,'it does not wait before it tries again')
  complete(new,470)
  assert(wave.support.group==new and new.command.type==C.go_to_location,'it does not get its order again')
  -- However long it goes on, and wherever the engine sees the middle of the group.
  local before=#made
  for tick=480,6000,120 do
    new=wave.support.group
    new.position={x=150+tick%50,y=0}
    complete(new,tick,'fail')
    complete(wave.support.group,tick+60)
  end
  assert(#made==before and wave.support.group==new,'a support group whose orders all fail made '..#made-before..' more groups')
  -- It got somewhere, and may stand at another cliff now.
  complete(new,6100)
  spread(new,170)
  move(g,240)
  chain.follow(wave_registry.state(),wave,6200)
  complete(new,6210,'fail')
  assert(wave.support.group~=new and wave.support.group.position.x==174,'after an order that succeeded it does not form anew')
  -- On the march each order replaces the last before that is done. When the next one takes the group out of a fight,
  -- its new group stands where it was made again, so it has its way out again: one, however many orders fail there.
  wave,g,support=onward()
  spread(support,150)
  chain.follow(wave_registry.state(),wave,400)
  complete(support,410,'fail')
  support=wave.support.group
  complete(support,470)
  for i=1,3 do
    move(g,170+i*12)
    chain.follow(wave_registry.state(),wave,600+i*120)
  end
  support.state,wave.support.torn=G.attacking_distraction,960
  move(g,300)
  chain.follow(wave_registry.state(),wave,1020)
  new=wave.support.group
  assert(new~=support,'the support group does not leave the fight')
  spread(new,190)
  before=#made
  for tick=1080,6000,120 do
    complete(wave.support.group,tick,'fail')
    complete(wave.support.group,tick+60)
  end
  assert(#made==before+1 and made[#made].position.x==194,'after a fight that it left, orders that all fail made '..#made-before..' groups instead of one')
  -- Where the front went on meanwhile, the next order follows at once, in the new group too.
  wave,g,support=onward()
  spread(support,150)
  chain.follow(wave_registry.state(),wave,400)
  move(g,198)
  complete(support,410,'fail')
  new=wave.support.group
  assert(new~=support and new.command.type==C.go_to_location and new.started==1,'the new group does not set out on the next order')
  -- An attack that failed since its turret fell, and an order the engine replaced, need no other group.
  wave,g,support=marching(true)
  move(g,175)
  g.state=G.attacking_target
  field(420)
  if support.command.type~=C.attack then
    support.state=G.moving
    chain.follow(wave_registry.state(),wave,540)
  end
  assert(support.command.type==C.attack,'the support group does not attack with the front')
  live[wave.focus.id].valid=false
  complete(support,550,'fail')
  assert(wave.support.group==support,'an attack whose turret fell forms the support group anew')
  support.command={type=C.wander}
  assert(waves.on_command_completed{unit_number=support.unique_id,result=defines.behavior_result.fail,tick=560})
  assert(wave.support.group==support,'an order the engine replaced forms the support group anew')
end
print('PASS a support group whose order failed goes on from where it has room')

-- The support group's losses are the wave's: slots and notes. The wave fights on with
-- what is left, whatever it lost (ruling WS-1).
for _,late in ipairs{false,'both','added','removed'} do
  local wave,g,support=marching(false,4,8,0)
  deferred=late
  move(g,185)
  move(support,174)
  for i=1,5 do die(support.members[1],400+i) end
  flush()
  assert(wave.slots==7,'the support group\'s losses are not the wave\'s')
  local row=notes.of(wave).deaths[wave.target.sector]
  assert(row and row.physical==5,'the support group\'s deaths are not in the wave\'s notes')
  waves.poll(405,{})
  local command=g.command
  for i=1,2 do die(support.members[1],410) die(g.members[1],410) end
  waves.poll(420,{})
  flush()
  waves.poll(435,{})
  assert(wave.phase=='dispatched' and wave.support and g.command==command and wave.slots==3 and count(wave.members)==3,
    'a wave with a quarter of its slots does not fight on')
end
print('PASS the support group\'s losses are the wave\'s, and the wave fights on')

-- A unit that goes over to a group of no wave or of another wave has left; a
-- unit that stands in a wave's group without being its member never counts.
do
  local wave,_,support=marching()
  local other=gathered(mixed(5,0,3,0),300)
  deferred='both'
  other.group.add_member(support.members[1])
  mixed(0,0,1,0).add_member(support.members[1])
  flush()
  assert(wave.slots==10 and count(wave.members)==10 and other.slots==4,'a unit that left the chain still counts')
  deferred=false
  local stray=unit('small-spitter',160,0)
  stray.commandable.parent_group=support
  support.members[#support.members+1]=stray
  wave_registry.state().marked[wave.id]=true
  waves.poll(315,{})
  assert(wave.slots==10 and not wave.members[stray.unit_number],'a unit that is no member counts')
end
print('PASS a unit that leaves the chain is lost to the wave')

-- The filed rate and a re-plan's estimate count the support group's damage
-- (5.2.14 point 4).
do
  local wave,g,support=marching(true)
  g.state=G.attacking_target
  -- 8 biters deal 960 per second, 4 spitters 144.
  local e=order.refresh(s,wave,wave.corridor,320).estimate
  assert(e.ttk[10]==math.ceil(480/1104*60),'the support group\'s damage is not in the estimate: '..e.ttk[10])
end
-- The filed rate is what the members of both groups did to the turret, from
-- the watch's start on.
do
  local wave,g,support=marching(true)
  move(g,189)
  g.state=G.attacking_target
  waves.poll(330,{})
  assert(support.command.type==C.attack)
  local function bite(u,amount,tick) wave_watch.hit{cause=u,entity=live[10],final_damage_amount=amount,final_health=live[10].health,tick=tick} end
  bite(g.members[1],1000,340)
  waves.poll(345,{})
  for tick=495,645,150 do
    bite(g.members[1],400,tick-5)
    bite(support.members[1],80,tick-5)
    if tick<645 then waves.poll(tick,{}) end
  end
  assert(wave.phase=='dispatched')
  waves.poll(645,{})
  assert(wave.phase=='dispatched' and wave.support and not wave.focus and g.command.type==C.attack_area,
    'a turret that repair keeps up with ended more than the attack on it')
  local _,rate=next(notes.of(wave).repair)
  assert(near(rate.rate,2*480/5),'the filed repair rate is '..rate.rate)
end
print('PASS the support group\'s damage counts in the estimate and in the repair rate')

-- The front dies: the support group is the wave now and goes on with its current step,
-- however few it is (ruling WS-1).
do
  local wave,g,support=marching(false,1,11,0)
  move(g,188)
  move(support,177)
  g.state=G.attacking_target
  field(420)
  local registered_as=wave.registration
  die(g.members[1],430)
  waves.poll(435,{})
  assert(wave.group==support and not wave.support and wave.slots==11 and wave.phase=='dispatched','one dead biter turned eleven spitters back')
  assert(wave_registry.state().records[wave.id]==wave and wave.registration~=registered_as and not g.valid)
  assert(support.command.type==C.attack_area and at(support.command,wave.steps[wave.step].destination.x),'the support group did not take the wave\'s step')
  -- Its completions are the wave's now.
  local step=wave.step
  complete(support,500)
  assert(wave.step==step+1 or wave.phase=='home','the taken step did not go on')
end
-- The turret the front attacked is the support group's focus.
do
  local wave,g,support=marching(true,1,11,0)
  die(g.members[1],430)
  waves.poll(435,{})
  assert(wave.phase=='dispatched' and wave.focus and wave.focus.id==10 and support.command.target==live[10],'the focused turret was dropped')
end
-- The compound dispatch goes on without the walk back to a staging point that
-- lies behind, and the other half of a split wave keeps its own.
for _,behind in ipairs{true,false} do
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}})
  local g=mixed(5,0,1,11,0)
  local wave=gathered(g,0)
  arrive(g,300)
  local support,compound=wave.support.group,wave.steps[wave.step]
  assert(compound.type=='compound' and #compound.commands==2)
  -- The staging point at 200,60 lies behind the support group, or ahead.
  local corner,goal={x=200,y=60},{x=300,y=60}
  wave.corridor={staging=corner,path={wave.staging,corner,goal}}
  if behind then move(support,220,60) else move(support,200,5) end
  die(g.members[1],430)
  waves.poll(435,{})
  local c=support.command
  assert(c.type==C.compound and #c.commands==(behind and 1 or 2) and c.commands[#c.commands].type==C.attack_area,'the dispatch taken over walks back to the staging point')
  assert(#compound.commands==2 and wave.steps[wave.step].plan,'the shared step was changed')
end
-- Nobody waits for a group that is gone: the head start ends with the front or the
-- support group.
do
  local wave,g,support=marching(false,10,2,0)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.phase=='dispatched' and wave.group==support and wave.slots==2,'the last two did not go on')
  -- Also without a staging point.
  wave=departed(30,'hole',{{'biter',1,4},{'spitter',1,4}})
  for _,u in ipairs{table.unpack(wave.group.members)} do die(u,20) end
  waves.poll(30,{})
  assert(wave.phase=='breach','the support group did not go on in the breach')
  wave,g=departed(120,'area',{{'biter',4,8},{'far',4,4}})
  waves.poll(30,{})
  assert(g.command.type==C.stop and wave.step==1,'the head start ended with both groups there')
  for _,front in ipairs{true,false} do
    wave,g=departed(120,'area',{{'biter',4,front and 1 or 8},{'far',4,4}})
    support=wave.support.group
    assert(g.command.type==C.stop)
    local steps=#wave.steps
    for _,u in ipairs{table.unpack(front and g.members or support.members)} do die(u,20) end
    local orders=#wave.group.log
    waves.poll(30,{})
    assert(not wave.support and wave.group==(front and support or g) and wave.group.command.type==C.attack_area,'the head start went on alone')
    assert(wave.step==steps and (front or #g.log==orders+1))
  end
end
print('PASS when the front dies the support group goes on with the wave\'s step')

-- The record keeps its id, and nothing of the old front reaches it any more.
do
  local wave,g,support=marching()
  move(g,185)
  move(support,174)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  local old,front=wave.registration,g.unique_id
  waves.poll(405,{})
  assert(wave_registry.state().records[wave.id]==wave and wave.group==support and not wave.support and wave.slots==4,
    'the support group did not take over')
  assert(not g.valid,'the empty front group was left')
  assert(not waves.status().cycle.outcomes.destroyed,'the dead front was reported as the dead wave')
  local orders=#support.log
  support.command=nil
  assert(not waves.on_command_completed{unit_number=front,result=defines.behavior_result.deleted,tick=420})
  support.command=support.log[orders]
  waves.on_destroyed{registration_number=old,useful_id=front}
  assert(#support.log==orders and wave_registry.state().records[wave.id]==wave,'the old front\'s end reached the wave')
end
print('PASS the end of the old front does not reach the support group')

-- The wave its support group took over is a wave like any other: it dies once, with one
-- loss record, and its last registration cleans up.
do
  local wave,g,support=marching()
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  local own=wave.registration
  for _,u in ipairs{table.unpack(support.members)} do die(u,500) end
  waves.poll(510,{})
  assert(not wave_registry.state().records[wave.id] and next(wave_registry.state().groups)==nil,'the dead chain is still a wave')
  assert(waves.status().cycle.outcomes.destroyed==1,'the dead chain did not report one loss')
  local total=0
  for _,row in pairs(base.book.deaths) do total=total+row.count end
  assert(total==12,'the loss record is not the 12 slots sent: '..total)
  waves.on_destroyed{registration_number=own}
  assert(wave_registry.state().registrations[own]==nil)
  -- The end of its group ends the record; another chain stays indexed.
  wave,g,support=marching()
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  local other=wave_registry.register(mixed(0,0,2,2),base.id,405)
  other.steps[1]={type='stop',ticks=60}
  chain.split(wave_registry.state(),other,405)
  support.valid=false
  for _,u in pairs(wave.members) do u.valid=false end
  waves.on_destroyed{registration_number=wave.registration}
  waves.poll(420,{})
  assert(not wave_registry.state().records[wave.id] and count(wave_registry.state().groups)==1
    and wave_registry.state().groups[other.support.id]==other.id,'the end of one wave\'s group is not its own')
  -- Both groups dead at once: the wave is dead.
  wave,g,support=marching()
  for _,h in ipairs{g,support} do
    for _,u in ipairs{table.unpack(h.members)} do die(u,400) end
  end
  waves.poll(405,{})
  assert(not wave_registry.state().records[wave.id] and next(wave_registry.state().groups)==nil and waves.status().cycle.outcomes.destroyed==1,
    'a chain dead as a whole did not end as one dead wave')
end
print('PASS a chain dies once, with one loss record')

-- The engine deleted the front with its members alive (ruling T37-14): they are the
-- front again in a new group, on the order they had, and the support group stays. With
-- both groups deleted the wave is one group.
do
  for _,both in ipairs{false,true} do
    local wave,g,support=marching()
    local front,x,groups=table.unpack(g.members),g.command.destination.x,#made
    delete(g)
    if both then delete(support) end
    waves.poll(405,{})
    local new=made[#made]
    assert(#made==groups+1 and wave.group==new and new.valid and new.started==1,'the front has no new group')
    assert(wave.phase=='dispatched' and wave.slots==12 and count(wave.members)==12 and new.command.destination.x==x,'the front does not go on')
    if both then assert(not wave.support and #new.members==12 and count(wave_registry.state().groups)==1)
    else assert(wave.support.group==support and #support.members==4 and #new.members==8 and front.commandable.parent_group==new
      and count(wave_registry.state().groups)==2) end
  end
end
print('PASS a front the engine deleted is formed anew, and its support group stays')


-- The support group dies or the engine deletes it: the front goes on with its order,
-- and what lives joins it, at the next check or as the engine reports the order failed.
for _,how in ipairs{'dead','deleted','failed'} do
  local wave,g,support=marching()
  local command,id=g.command,support.unique_id
  -- The waves behind it are visited first.
  for _=1,5 do wave_registry.register(mixed(0,0,1,0),base.id,400) end
  wave_registry.state().cursor,wave_registry.state().marked=wave.id,{}
  if how=='dead' then for _,u in ipairs{table.unpack(support.members)} do die(u,400) end
  else delete(support) end
  if how=='failed' then
    assert(waves.on_command_completed{unit_number=id,result=defines.behavior_result.fail,tick=405}==true)
  else waves.poll(405,{}) end
  local slots=how=='dead' and 8 or 12
  assert(not wave.support and next(wave_registry.state().groups)==nil and not support.valid,'the lost support group is still the wave\'s')
  assert(wave.phase=='dispatched' and wave.slots==slots and count(wave.members)==slots and #g.members==slots and g.command==command,
    how..': the front did not go on with what lives')
  field(420)
end
print('PASS a lost support group leaves the front on its order')

-- Release (5.2.2): the chain walks home as one wave and is unlinked there;
-- with home out of reach, or when the map is switched off, both groups are
-- unlinked in place. set_autonomous() raises an error in this world.
do
  local wave,g,support=marching()
  wave_steps.release(wave,'stale')
  assert(wave.phase=='home' and not wave.support and not support.valid and #g.members==12,'the support group does not go home with the wave')
  assert(wave.slots==12 and count(wave.members)==12)
  wave.steps={wave.steps[#wave.steps]}
  wave.step=1
  arrive(g,900)
  assert(not g.valid and not wave_registry.state().records[wave.id],'the wave did not end at home')
  wave,g,support=marching()
  deferred='added'
  wave_steps.release(wave,'stale')
  assert(wave.slots==12,'the wave on its way home lost count')
  flush()
  -- The units of a support group the engine deleted come with the front.
  wave,g,support=marching()
  delete(support)
  wave_steps.release(wave,'stale')
  assert(wave.phase=='home' and #g.members==12 and wave.slots==12)
  wave,g,support=marching()
  home.active=false
  wave_steps.release(wave,'stale')
  home.active=true
  assert(not g.valid and not support.valid and not wave_registry.state().records[wave.id],'a wave without a home left a group')
  wave,g,support=marching()
  wave_steps.dissolve_all('disabled')
  assert(g.joined==0,'units joined a group that dissolves')
  assert(not g.valid and not support.valid and next(wave_registry.state().records)==nil and next(wave_registry.state().groups)==nil,
    'the switch left a group commanded')
end
print('PASS a chain is released home as one wave or unlinked in place')

-- A breach (5.2.6): a turret the support group kills is witnessed by its
-- wave; a chain called into a breach keeps its support group, which follows
-- the front along the way to the breach; when its front dies there the support group
-- goes on at the breach.
do
  local wave,g,support=marching()
  -- The front stands far off: only the support group saw it.
  move(g,185,200)
  move(support,174)
  local gun=gun_at(186,0)
  waves.entity_died{entity=gun,cause=support.members[1],tick=400}
  gun.valid=false
  move(g,185)
  local entry=breach.state().queue[1]
  assert(entry and entry.wave==wave.id,'the support group\'s kill was not its wave\'s')
  field(420)
  assert(wave.phase=='breach' and wave.support and wave.support.group==support and #made==1,'the breach took the chain apart')
  -- The call found it elsewhere: it follows on the way from there.
  wave.breach.from,wave.support.from={x=186,y=-60},{x=186,y=-60}
  -- It has made one attack there and walks on to the next: only then it is followed.
  local made_one={type='attack_area',destination={x=186,y=-60},radius=12,distraction='by_enemy'}
  table.insert(wave.steps,1,made_one)
  table.insert(wave.steps,2,{type='go_to',destination={x=186,y=0},radius=8,distraction='by_damage'})
  wave.step=2
  move(g,186,-20)
  field(540)
  assert(support.command.type==C.go_to_location and at(support.command,186,-31),'the support group does not follow on the way to the breach')
  g.state=G.attacking_distraction
  field(660)
  assert(support.command.type==C.attack_area and at(support.command,186,-31),'the support group does not fight on the way to the breach')
  -- On a way through the passage it fights behind the front on that way, not on the
  -- straight line to the hole, nor past the places of the way the legs go to (orders.leg).
  local kept=wave.steps
  wave.steps,wave.step={made_one,{type='go_to',destination={x=166-10/math.sqrt(5),y=-20+20/math.sqrt(5)},to={x=166,y=-20},radius=8,
      distraction='by_damage',through=true},
    {type='go_to',destination={x=186+10/math.sqrt(2),y=10/math.sqrt(2)},to={x=186,y=0},radius=8,distraction='by_damage',through=true},
    kept[#kept]},3
  move(g,176,-10)
  field(780)
  -- 11 tiles back along the leg from 166,-20 to 186,0.
  assert(support.command.type==C.attack_area and at(support.command,176-11/math.sqrt(2),-10-11/math.sqrt(2)),'the support group fights off the way through the passage')
  -- The same on the way to widen the hole, whose legs end at the place before it.
  wave.steps,wave.step,wave.breach.pushed={made_one,wave.steps[2],kept[#kept]},2,nil
  move(g,180,-6)
  field(900)
  assert(at(support.command,180-11/math.sqrt(2),-6-11/math.sqrt(2)),'the support group fights off the way to the gun beside the hole')
  move(g,176,-10)
  wave.breach.pushed=true
  wave.steps,wave.step=kept,2
  move(g,186,-20)
  -- Behind the hole the way goes on to the push point, also at an angle.
  assert(wave.breach.pushed)
  wave.steps[#wave.steps].destination={x=226,y=30}
  wave.steps[#wave.steps+1]={type='attack',target_id=1,distraction='by_enemy',raze=true}
  move(g,226,30)
  field(1020)
  assert(at(support.command,217.2,23.4),'the follow point leaves the way through the hole')
  move(g,190,3)
  field(1140)
  assert(at(support.command,186,-6),'the follow point does not go back through the hole')
  for _,u in ipairs{table.unpack(g.members)} do die(u,550) end
  waves.poll(555,{})
  assert(wave.phase=='breach' and wave.breach and wave.group==support,'the support group left the breach')
end
-- A wave that joins a breach before it staged goes as a chain from where it
-- stands, and its support group goes on without a staging point too.
do
  reset()
  book({})
  breach.state().queue[1]={id=1,position={x=90,y=0},tick=0,type='wall',base=base.id,turrets={},near={},waves=0,assigned={},called=0}
  local g=mixed(60,0,8,4)
  local wave=gathered(g,10)
  assert(wave.phase=='breach' and wave.support and near(made[1].position.x,60),'a wave that joined a breach is no chain')
  -- The halves of a split wave hold the same steps: the leg fitted to the support group is
  -- a new one.
  local leg=wave.steps[wave.step]
  local planned=leg.destination
  for _,u in ipairs{table.unpack(g.members)} do die(u,20) end
  waves.poll(30,{})
  assert(wave.steps[wave.step]~=leg and leg.destination==planned,'the leg was fitted in the step another half holds')
  -- It forms up 8 tiles before the hole, goes through it, then pushes behind it. Its leg
  -- goes 8 tiles and the spread of its 4 units past the place, so that its centre comes
  -- there.
  local hole=wave.steps[#wave.steps-1]
  assert(wave.group==made[1] and wave.phase=='breach' and made[1].command.type==C.go_to_location
    and at(made[1].command,92.8,0) and near(wave.steps[wave.step].to.x,82)
    and hole.through and near(hole.to.x,90) and wave.steps[#wave.steps].type=='attack_area','a support group without a staging point does not go on')
end
-- A wave out on its trail march, sent whole, goes into a breach as a chain.
do
  reset()
  book({})
  local g=mixed(60,0,8,4)
  local wave=gathered(g,10)
  assert(wave.march and wave.sent and not wave.support)
  breach.state().queue[1]={id=1,position={x=90,y=0},tick=0,type='wall',base=base.id,turrets={},near={},waves=0,assigned={}}
  field(60)
  assert(wave.phase=='breach' and wave.support and #wave.support.group.members==4,'a marching wave went into the breach whole')
end
print('PASS a breach keeps the chain, and its support group is a witness of the wave')

-- A wave without a base attacks its target as a chain too.
do
  reset()
  book({})
  local g=mixed(500,0,8,4)
  local wave=gathered(g,0)
  assert(wave.base==nil and wave.march and not wave.support)
  local trail=require('campaign.wave_trail')
  local step=trail.step
  trail.step=function() return {target={kind='sector',card={id=9,position={x=560,y=0}},goal={x=560,y=0}}} end
  arrive(g,100)
  trail.step=step
  assert(g.command.type==C.attack_area and wave.support and #made[1].members==4,'a wave without a base did not attack as a chain')
  assert(made[1].command.type==C.attack_area and at(made[1].command,560),'its support group does not attack with it')
end
print('PASS a wave without a base attacks as a chain')

-- Bounds: one support group per wave, at most 64 chains; the 65th wave goes
-- whole, and a chain that ended makes room. A wave above 150 slots splits
-- into two waves, each a chain of its own.
do
  reset()
  local st=wave_registry.state()
  local list={}
  for i=1,65 do
    local g=mixed(i,0,1,1)
    list[i]=wave_registry.register(g,base.id,0)
    list[i].steps[1]={type='stop',ticks=60}
    chain.split(st,list[i],0)
    assert(not chain.split(st,list[i],0),'a wave split twice')
  end
  assert(list[64].support and not list[65].support and #made==64 and count(st.groups)==64,'the 65th chain was split')
  chain.finish(st,list[1],'home')
  assert(chain.split(st,list[65],0) and #made==65,'an ended chain made no room')
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},{turret(10,190,0)})
  -- The split takes the highest unit numbers: 10 spitters and 8 tanks.
  local list_of={}
  for i=1,35 do list_of[i]=unit(i>10 and i<=25 and 'fed-slow-biter-3' or 'small-spitter',5,0) end
  local g=group_of(list_of,5,0)
  local wave=gathered(g,0)
  arrive(g,300)
  local second
  for _,other in pairs(wave_registry.state().records) do if other~=wave then second=other end end
  assert(second and second.support and wave.support,'a half of the split is no chain')
  assert(#second.support.group.members==10 and #wave.support.group.members==10)
  assert(wave.slots+second.slots==170 and count(wave_registry.state().groups)==2)
  assert(second.dispatch_slots==second.slots and wave.dispatch_slots==wave.slots)
end
print('PASS at most one support group per wave and 64 chains; both halves of a split are chains')

-- A save without waves (0.20) gets the empty index with the registry.
do
  reset()
  storage.fed_waves=nil
  waves.migrate()
  assert(storage.fed_waves.groups and next(storage.fed_waves.groups)==nil)
  local wave=sent()
  assert(wave.support,'a wave of a migrated save is no chain')
  reset()
end
print('PASS a migrated save forms chains')

-- A wave on its way round the end of a line (wave_staging, around): its support group goes
-- the same way, corner by corner. The engine would lead a group sent straight to its
-- place behind the line through the guns. Both stay 8 tiles out of every reach with all
-- their members, for the engine lets some stray, and the support group has the goal in range as the front strikes. One that is not
-- slower follows the front closely enough to need no corner.
local passed=0
for _,rows in ipairs{{{'biter',1,12},{'spitter',1,8}},{{'slow',1,8},{'spitter',1,30}},{{'biter',4,20},{'far',4,12}}} do
  reset()
  local guns={}
  for y=-200,72,16 do
    guns[#guns+1]=turret(3000+#guns,300,y)
    guns[#guns+1]=turret(3000+#guns,302,y)
  end
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=350,y=-40},seen=0,purpose_rank=3}},guns)
  local g=squad(5,0,rows)
  local wave=gathered(g,0)
  local tick=0
  while wave.phase=='staging' do
    tick=tick+10
    arrive(g,tick)
  end
  local support=wave.support and wave.support.group
  assert(wave.corridor.kind=='around' and support,'the wave is no chain on a way round')
  local corners=#wave.corridor.path-2
  assert(corners>=2,'the way has one corner')
  local least={front=math.huge,support=math.huge}
  local function watch(name,group)
    local spread=1.4*math.sqrt(#group.members)
    for _,t in ipairs(guns) do
      least[name]=math.min(least[name],math.sqrt((group.position.x-t.position.x)^2+(group.position.y-t.position.y)^2)-t.reach-spread)
    end
  end
  local in_range=approach(g,support,tick,{x=350,y=-40},nil,nil,function()
    watch('front',g)
    watch('support',support)
    local c=support.command
    if c.type==C.go_to_location and wave.support.step and wave.support.step.to then passed=passed+1 end
  end)
  local what=rows[1][1]..' and '..rows[2][3]..' '..rows[2][1]
  assert(least.front>=8 and least.support>=8,what..': the edge of a group came '..least.front..' / '..least.support..' to a reach')
  assert(in_range and in_range<=600,what..': the support group comes '..tostring(in_range)..' ticks after the front')
end
assert(passed>0,'no support group was sent to a corner')
print('PASS the support group goes round a line by the corners of its wave')

-- A leg that ends short of its corner, as without ground past it, is done: the support group goes on to the
-- next place and does not stand there waiting for the same order to be another.
do
  reset()
  local guns={}
  for y=-200,72,16 do guns[#guns+1]=turret(3000+#guns,300,y) end
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=350,y=-40},seen=0,purpose_rank=3}},guns)
  local g=squad(5,0,{{'biter',1,12},{'spitter',1,30}})
  local wave=gathered(g,0)
  while wave.phase=='staging' do arrive(g,game.tick+10) end
  local support=wave.support.group
  move(support,wave.staging.x-60,wave.staging.y-30)
  field(game.tick+120)
  local corner=wave.support.step.to
  assert(corner,'the support group goes to no corner')
  local from=support.position
  local far=math.sqrt((corner.x-from.x)^2+(corner.y-from.y)^2)
  move(support,corner.x-(corner.x-from.x)*25/far,corner.y-(corner.y-from.y)*25/far)
  complete(support,game.tick+10)
  assert(support.command.type==C.go_to_location and (not wave.support.step.to or wave.support.step.to.x~=corner.x or wave.support.step.to.y~=corner.y),
    'the support group stops before its corner')
end
print('PASS a support group whose leg ends short of a corner goes on')

-- The way ends at a turret that stands between the support group and that end: it fires there in any case, and all the same the
-- group does not cut the corners through its reach. In a wood it stood in it for 4,000 ticks and died.
do
  local wave,g,support=marching(true)
  book({},{turret(10,230,0,true)})
  wave.steps={}
  for i,p in ipairs{{260,60},{200,60},{200,10}} do
    wave.steps[i]={type='go_to',destination={x=p[1],y=p[2]},radius=8,distraction='by_damage',through=true}
  end
  wave.steps[4]={type='attack',target_id=10,name='gun-turret',position={x=230,y=0},surface='nauvis',distraction='none'}
  wave.step=1
  move(support,260)
  move(g,260,30)
  -- A slower group goes on before its front.
  for _,u in ipairs(support.members) do u.prototype.speed=.1 end
  g.state,support.state,wave.focus,wave.support.passed=G.moving,G.moving,nil,nil
  wave.support.from,wave.support.step={x=260,y=0},nil
  chain.follow(wave_registry.state(),wave,500)
  local to=wave.support.step.to
  assert(to and to.y==60,'the support group is sent through the reach to '..wave.support.step.destination.x..','..wave.support.step.destination.y)
end
print('PASS a support group cuts no corner through the reach its way ends in')

-- The way round the north end of the live game of 2026-12-23: from (128,-70) over the corners to the guns behind the line. The
-- straight walk of the spitters to their place passed guns, and they drew the first shot; and with the front drawn off its
-- way to the wall, nearest to the last stretch, they were sent there alone.
do
  local wave,g,support=marching(true)
  book({},{turret(10,6,-57,true),turret(11,9,-55,true),turret(12,6,-54,true)})
  local function guns_way(step)
    wave.steps={}
    for i,p in ipairs{{72,-72},{40,-104},{24,-104},{8,-104},{-1,-96}} do
      wave.steps[i]={type='go_to',destination={x=p[1],y=p[2]},to={x=p[1],y=p[2]},radius=8,distraction='by_damage',through=true}
    end
    wave.steps[6]={type='attack',target_id=10,name='gun-turret',position={x=6,y=-57},surface='nauvis',distraction='none'}
    wave.step=step
    g.state,support.state,wave.focus,wave.support.passed=G.moving,G.moving,nil,nil
    wave.support.from,wave.support.step={x=128,y=-70},nil
    -- Slower than the front, they go ahead of it.
    for _,u in ipairs(support.members) do u.prototype.speed=.1 end
    chain.follow(wave_registry.state(),wave,500)
    return wave.support.step
  end
  -- A gun beside the straight walk, far from the way of the wave.
  base.book.defenses[4]=turret(13,30,-70,true)
  move(support,60,-62)
  move(g,120,-70)
  local step=guns_way(1)
  assert(step.to and step.to.x==40 and step.to.y==-104,'the spitters pass the gun beside their walk, to '..step.destination.x..','..step.destination.y)
  -- The front has left its way for the wall: the spitters that wait before the reach stay there.
  base.book.defenses[4]=nil
  move(support,2.5,-77)
  move(g,19,-64)
  step=guns_way(2)
  local to=step.destination
  assert((to.x-6)^2+(to.y+57)^2>=18^2,'the spitters go in ahead of a front that left its way, to '..to.x..','..to.y)
end
-- In a compound order the front has its staging point before it, and then behind it: only then the spitters go past that.
-- These are faster than their front, so they walk as far as it stands.
do
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}})
  local g=squad(5,0,{{'slow',1,8},{'spitter',1,4}})
  local wave=gathered(g,0)
  while wave.phase=='staging' do arrive(g,game.tick+10) end
  local staging=wave.corridor.staging.x
  assert(wave.steps[wave.step].type=='compound' and wave.support,'the wave takes no compound order')
  -- A turret it hears of only now.
  base.book.defenses={turret(10,190,0)}
  move(g,staging+5)
  move(wave.support.group,staging)
  chain.follow(wave_registry.state(),wave,2000)
  assert(near(wave.support.step.aim.x,staging+5),'the spitters stay at the staging point, at '..wave.support.step.aim.x)
end

-- From (0,0) to a place at (80,10), straight or over the corners (0,40) and (80,40), with one gun. Whether they go straight.
do
  local wave,g,support=marching(true)
  local function straight(x,y)
    book({},{turret(10,x,y,true)})
    turret(11,80,10,true)
    wave.steps={{type='go_to',destination={x=0,y=40},radius=8,through=true},{type='go_to',destination={x=80,y=40},radius=8,through=true},
      {type='attack',target_id=11,name='gun-turret',position={x=80,y=10},surface='nauvis',distraction='none'}}
    wave.step=3
    move(support,0,0)
    move(g,80,12)
    g.state,support.state,wave.focus,wave.support.passed=G.attacking_target,G.moving,nil,nil
    wave.support.from,wave.support.step={x=0,y=0},nil
    chain.follow(wave_registry.state(),wave,500)
    return wave.support.step.to==nil
  end
  assert(not straight(60,-15),'they pass a gun nearer than they will stand')
  assert(straight(75,-12.45),'they go round a gun that is as near to their place')
  assert(straight(40,23),'they go round over corners that lie nearer to the gun')
  assert(not straight(74.5,-1.8),'they walk long through the fire that reaches their place')
end
print('PASS the spitters keep the margin on a walk of their own, and count no stretch the front has not begun')

-- The front came in through a hole and died behind the line; the support group never did.
-- The wave is inside no more, and goes through that hole, in place of the order that leads
-- straight across the wall. What its front did there stays known for the base. A support
-- group that came in as well goes on with its order inside.
do
  local crossing=require('field.line_crossing')
  local of=crossing.of
  -- The line lies on x = 176, with the hole at 176,20.
  crossing.of=function(track,hole)
    local crossed=track[1].x<176 and track[#track].x>179
    return crossed and 'through' or nil,crossed and hole.position or nil
  end
  local hole={position={x=176,y=20},tick=400,type='wall',near={}}
  local function beaten(kind,support_x)
    local wave,g,support=marching(true)
    notes.of(wave).breaches={hole}
    if kind=='breach' then
      wave.phase,wave.breach='breach',{entry=1,point={x=176,y=20},from={x=160,y=0},type='wall',near={},done={}}
      wave.steps,wave.step={{type='attack_area',destination={x=183,y=40},radius=12,distraction='by_damage'}},1
      wave.corridor=nil
    else wave.steps,wave.step={{type='attack_area',destination={x=200,y=0},radius=16,distraction='by_enemy',strike=true}},1 end
    wave_steps.advance(wave,400)
    move(g,185,20)
    waves.poll(415,{})
    assert(wave.inside and wave.inside.position.y==20,'the front is not inside')
    wave.inside.razed=true
    local way=wave.inside
    -- Its own way, not the straight line from where it left.
    move(support,165,60)
    waves.poll(425,{})
    move(support,support_x,support_x>176 and 20 or 13)
    waves.poll(430,{})
    local before=#support.log
    while g.valid and g.members[1] do die(g.members[1],440) end
    waves.poll(445,{})
    assert(wave.group==support and not wave.support and #support.log==before+1,'the support group does not go on with one order')
    return wave,support,way
  end
  for _,kind in ipairs{'breach','dispatched'} do
    local wave,support,way=beaten(kind,170)
    assert(not wave.inside and wave.entered==way and wave.phase=='breach' and wave.breach.pushed,kind..': the rest of the wave counts as inside')
    local bent=false
    for _,q in ipairs(wave.track) do bent=bent or q.x==165 and q.y==60 end
    assert(bent,kind..': the way of the support group is not its own')
    assert(not way.known)
    -- Told at home, as its notes are.
    move(support,5,0)
    notes.deliver(storage.fed_combat,wave,446)
    move(support,170,13)
    assert(way.known,kind..': the base does not learn what the front destroyed behind the hole')
    local step=wave.steps[1]
    assert(step.type=='go_to' and step.through and support.command.type==C.go_to_location,kind..': it does not walk to the hole')
    local last
    for _,s in ipairs(wave.steps) do if s.through then last=s.to or s.destination end end
    assert(near(last.x,176) and near(last.y,20) and wave.steps[#wave.steps].strike and near(wave.steps[#wave.steps].destination.x,200),
      kind..': its way to the goal does not lead through the hole: '..last.x..','..last.y..' '..wave.steps[#wave.steps].destination.x)
    -- Through it, the wave is inside by its own way.
    move(support,170,20)
    waves.poll(460,{})
    move(support,190,20)
    waves.poll(475,{})
    assert(wave.inside and wave.inside~=way and wave.inside.slots==wave.slots,kind..': it did not come in itself')
    wave,support,way=beaten(kind,185)
    assert(wave.inside==way and not wave.entered and wave.phase==kind,kind..': a support group behind the line goes back out')
  end
  crossing.of=of
end
print('PASS the support group of a front that died inside goes in through the hole itself')

-- A group in a fight at walls takes no order any more (2.1.25). A support group that takes
-- the wave over out of one does so in a new group, with all its units and under the same
-- record; so does a wave whose fight at walls is called off.
do
  local wave,g,support=marching(true)
  local id,units=wave.id,{}
  for i,u in ipairs(support.members) do units[i]=u end
  support.state=defines.group_state.attacking_target
  while g.members[1] do die(g.members[1],440) end
  waves.poll(445,{})
  local new=wave.group
  assert(new~=support and new.valid and not support.valid and new.command and wave_registry.state().records[id]==wave,'the group that fights at walls got the order')
  assert(#new.members==#units and count(wave.members)==#units and waves.is_wave(new),'units were lost on the way to the new group')
  -- An attack on an area at walls ends at once (below); one on a building behind them
  -- lasts as long as the wave gets on with the wall.
  live[78]={unit_number=78,name='gun-turret',type='ammo-turret',valid=true,position={x=200,y=0},health=480,prototype=prototypes.entity['gun-turret']}
  wave.steps,wave.step={{type='attack',target_id=78,name='gun-turret',position={x=200,y=0},surface='nauvis',distraction='by_enemy',raze=true},
    {type='attack_area',destination={x=240,y=0},radius=3,distraction='by_enemy',strike=true}},1
  wave_steps.advance(wave,900)
  wave.completed=900
  for tick=915,915+3600+30,15 do
    wave.group.state=defines.group_state.attacking_target
    wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=77,type='wall',position={x=180,y=0},prototype={}},final_damage_amount=1,final_health=5000-tick,tick=tick}
    waves.poll(tick,{})
  end
  assert(wave.group~=new and not new.valid and wave.step==2 and at(wave.group.command,240) and #wave.group.members==#units,
    'the fight at walls was not called off in a new group')
end
print('PASS a wave leaves a fight at walls in a new group')

-- The way in through a closed line (wave_dig). A wall runs from y=-70 to y=70 between the wave and what it
-- attacks, and a second one behind it.
do
  local wave_dig=require('campaign.wave_dig')
  local orders=require('campaign.wave_orders')
  prototypes.entity['stone-wall'],prototypes.entity['assembling-machine-1']={name='stone-wall'},{name='assembling-machine-1'}
  local placed={}
  local function raise_walls(...)
    for _,e in ipairs(placed) do e.valid=false end
    placed={}
    for _,x in ipairs{...} do
      for y=-70,70 do
        local e=f.entity('wall','stone-wall',x+.5,y+.5,f.player)
        e.prototype.is_building=true
        placed[#placed+1]=e
      end
    end
  end
  -- Whatever is hit loses health with the tick.
  local function hit(unit,id,kind,tick)
    for _,e in ipairs(placed) do if e.valid and e.unit_number==id then e.health=100-tick/1000 end end
    wave_watch.hit{cause=unit,entity={valid=true,unit_number=id,type=kind,name=kind,position={x=200,y=0},prototype={}},final_damage_amount=5,final_health=100-tick/1000,tick=tick}
  end
  -- The wave fights in every slot of the time; each(tick) comes before the slot.
  local function fights(wave,from,to,each)
    for tick=from,to,15 do
      wave.group.state=G.attacking_target
      if each then each(tick) end
      waves.poll(tick,{})
    end
  end
  local function digging(g) return g.command.type==C.attack and g.command.target.type=='wall' and g.command.target end
  local function fall(e,g,tick)
    e.valid=false
    complete(g,tick)
  end

  -- It stands before a wall on its way to a turret: after 60 ticks it goes in, in a new group,
  -- all at one wall, then at the one behind it, and then its order goes on.
  local function before_walls(...)
    raise_walls(...)
    local wave,g,support=marching(true)
    wave_registry.state().dug=nil
    move(g,175)
    move(support,168)
    assert(g.command.type==C.attack and g.command.target.unit_number==wave.focus.id and wave.ordered==310)
    return wave,g,support
  end
  local wave,g,support=before_walls(180,182)
  local units,plan,turret_id=#g.members,#wave.steps,wave.focus.id
  fights(wave,315,360)
  assert(wave.group==g,'it goes in before it stood for 60 ticks')
  fights(wave,375,375)
  local front=wave.group
  local first=digging(front)
  assert(front~=g and not g.valid and #front.members==units and front.started==1 and waves.is_wave(front),'the front did not go in with a new group')
  assert(first and first.position.x==180.5 and math.abs(first.position.y)<=1 and front.command.distraction==D.none,'it does not tear down the wall before it')
  assert(#wave.steps==plan+2 and wave.focus.dig and not wave.focus.raze,'its way in is no part of its plan')
  local events
  for _,row in ipairs(require('campaign.wave_log').rows().waves) do events=row.id==wave.id and row.events or events end
  assert(events and events[#events].what=='dig','the wave log does not know the way in')
  -- The spitters tear at the same wall, and shoot at a turret in their range first.
  fights(wave,390,390)
  assert(digging(wave.support.group)==first and wave.support.group.command.distraction==D.by_enemy,'the support group does not help')
  -- No breach calls it away, and it does not look for another way.
  assert(not breach.callable(wave,{dead=first.unit_number},400),'a breach calls the wave off its way in')
  -- A wall that gets weaker holds it.
  fights(wave,405,900,function(tick) hit(front.members[1],first.unit_number,'wall',tick) end)
  assert(wave.group==front and digging(front)==first,'a wave on its way in left it')
  fall(first,front,905)
  local second=digging(front)
  assert(second and second.position.x==182.5,'the wall behind the first')
  -- Its wall falls to somebody else.
  fall(second,front,910)
  assert(front.command.target.unit_number==turret_id and front.command.distraction==D.none,'its order does not go on')
  assert(not breach.callable(wave,{},915),'a breach calls it from its own hole')
  wave.step=#wave.steps+1
  assert(breach.callable(wave,{},915),'a wave whose plan is over is not called')
  print('PASS a wave that stands before a closed line goes in at one place')

  -- The front razes one building after another, and each is gone before the spitters are there: so they begin at the other
  -- end of the plan and stay at theirs. Not at one that a gun covers, and at the front's once no other is left.
  do
    local wave=before_walls(180,181)
    local works,steps={},{}
    for i,y in ipairs{0,10,20,30} do
      local e=f.entity('assembling-machine','assembling-machine-1',170,y,f.player)
      e.prototype.is_building=true
      prototypes.entity[e.name]=e.prototype
      works[i],steps[i]=e,{type='attack',target_id=e.unit_number,name=e.name,position={x=170,y=y},surface='nauvis',distraction='by_enemy',raze=true}
    end
    wave.steps,wave.step=steps,1
    require('campaign.wave_steps').advance(wave,320)
    local tick=330
    local function razing(g) return g.command.type==C.attack and g.command.target end
    local function follows()
      tick,wave.group.state=tick+120,G.attacking_target
      chain.follow(wave_registry.state(),wave,tick)
      return razing(wave.support.group)
    end
    assert(razing(wave.group)==works[1] and follows()==works[4],'the spitters do not begin at the other end')
    works[4].valid=false
    assert(follows()==works[3] and follows()==works[3],'the spitters leave a building that stands')
    works[3].valid=false
    wave.notes={cards={},defenses={{id=9001,name='gun-turret',type='ammo-turret',position={x=170,y=20},reach=12,seen=tick}},breaches={},deaths={},repair={}}
    assert(follows()==works[1],'the spitters go alone at what a gun covers')
    wave.notes.defenses={}
    works[2].valid=false
    assert(follows()==works[1],'the spitters raze nothing')
    works[1].valid=false
  end
  print('PASS the support group razes from the other end of the plan')

  -- What holds it back: a tile of way, a hit by the front. A hit by the support group does not.
  for _,how in ipairs{'moves','front','support'} do
    wave,g,support=before_walls(180)
    fights(wave,315,900,function(tick)
      if how=='moves' then move(g,175-(tick/15)%2*1.5)
      elseif wave.group==g then hit(how=='front' and g.members[1] or support.members[1],turret_id,'ammo-turret',tick) end
    end)
    assert((wave.group==g)==(how~='support'),how..': a wave that gets on goes in all the same')
  end
  -- A few that walk on, or die, draw the centre of the front along: under fire it stands all the same while most of it
  -- does, and goes in from where those stand. While most walk, or nobody fires, the centre tells.
  for _,row in ipairs{{9,true,true},{18,true,false},{9,false,false}} do
    local walkers,fire,stands=row[1],row[2],row[3]
    raise_walls(180)
    wave,g,support=marching(true,27)
    wave_registry.state().dug=nil
    move(g,175)
    move(support,168)
    local away=0
    fights(wave,315,405,function(tick)
      if wave.group~=g then return end
      wave.hurt=fire and tick or nil
      away=away+3
      local sum=0
      for i=1,walkers do
        g.members[i].position={x=175,y=away*i/5}
        sum=sum+away*i/5
      end
      g.position={x=175,y=sum/27}
    end)
    local wall=digging(wave.group)
    assert((wall and true or false)==stands,walkers..' of 27 walk'..(fire and ' under fire' or ''))
    assert(not wall or math.abs(wall.position.y)<=1,'it goes in from '..(wall and wall.position.y or 0))
  end
  -- Only who is in the front tells: not the spitters that stand and shoot as its support group, nor who was thrown out
  -- of it or left in another half. Who joins it does not make one walk that stands.
  for _,how in ipairs{'split','thrown out','halved','merged'} do
    raise_walls()
    reset()
    book({},{})
    g=mixed(150,0,4,8)
    wave=wave_registry.register(g,base.id,0)
    wave.phase,wave.sent='dispatched',true
    wave.steps={{type='go_to',destination={x=400,y=0},radius=8,distraction='by_damage'}}
    wave_steps.advance(wave,900)
    wave.hurt=915
    wave_dig.watch(wave,915)
    local walkers,standing={table.unpack(g.members,1,4)},{table.unpack(g.members,5,12)}
    if how=='split' then
      chain.split(wave_registry.state(),wave,920)
      assert(#g.members==4 and #wave.support.group.members==8)
    elseif how=='merged' then
      local donor=wave_registry.register(mixed(190,0,12,0),base.id,300)
      orders.merge(wave,donor,920)
      assert(#g.members==24)
    else
      local other=how=='halved' and wave_registry.register(mixed(150,0,1,0),base.id,300)
      for _,u in ipairs(standing) do if other then other.group.add_member(u) else leave(u) end end
      assert(#g.members==4)
    end
    for tick=930,1020,15 do
      if how~='merged' then for _,u in ipairs(walkers) do u.position={x=u.position.x+3,y=0} end end
      local sum=0
      for _,u in ipairs(g.members) do sum=sum+u.position.x end
      g.position={x=sum/#g.members,y=0}
      wave.hurt=tick
      wave_dig.watch(wave,tick)
    end
    assert(wave.stands.tick==(how=='merged' and 915 or 1020),how..': it stands since '..wave.stands.tick)
  end
  -- Nor does a front get on that shuffles before the wall.
  wave,g=before_walls(180)
  fights(wave,315,390,function(tick)
    for i,u in ipairs(wave.group==g and g.members or {}) do u.position={x=175,y=(tick/15+i)%2*3-1.5} end
  end)
  assert(digging(wave.group),'a front that shuffles before a wall gets on')
  -- What distracts a group holds it as well.
  wave,g=before_walls(180)
  g.state=G.attacking_distraction
  for tick=315,375,15 do wave_dig.watch(wave,tick) end
  assert(wave.group~=g and digging(wave.group),'a front that something distracts got the order')
  -- Without a wall on the way it waits for the engine, and asks once in 300 ticks.
  local search,asked=require('field.dig').way,{}
  require('field.dig').way=function(...) asked[#asked+1]=game.tick return search(...) end
  local function count_searches(wave,from,to)
    asked={}
    fights(wave,from,to,function(tick) game.tick=tick end)
    return table.concat(asked,' ')
  end
  -- Not for ever under fire: something holds it that it does not know, and it attacks the area.
  wave,g=before_walls()
  base.book.defenses={}
  move(g,150)
  assert(count_searches(wave,315,990)=='375 675 975' and wave.group==g,'searches at '..table.concat(asked,' '))
  wave,g=before_walls()
  assert(count_searches(wave,315,570)=='375' and wave.group==g)
  assert(count_searches(wave,585,990)=='585' and wave.group~=g and wave.group.command.type==C.attack_area
    and wave.group.command.destination.x==190,'under fire before an open way: '..table.concat(asked,' ')..' '..wave.group.command.type)
  -- One wave looks in a slot.
  wave,g=before_walls()
  local other=wave_registry.register(mixed(170,0,4,0),base.id,300)
  other.phase,other.sent='dispatched',true
  other.steps={{type='go_to',destination={x=200,y=0},radius=8,distraction='by_damage'}}
  wave_steps.advance(other,310)
  assert(count_searches(wave,315,390)=='375 390','two waves look in one slot: '..table.concat(asked,' '))
  -- A wave that holds, waits at its nests or fights for one does not go in.
  for _,phase in ipairs{'holding','gathering','defending'} do
    wave,g=before_walls(180)
    wave.phase=phase
    for tick=315,615,15 do wave_dig.watch(wave,tick) end
    assert(not digging(g),phase..': it goes in')
  end
  -- One on its way home does, and walks on.
  wave,g=before_walls(180)
  wave.phase='home'
  wave.steps,wave.step={{type='go_to',destination={x=200,y=0},radius=8,distraction='none'}},1
  wave_steps.advance(wave,310)
  fights(wave,315,375)
  assert(digging(wave.group) and wave.phase=='home','a wave on its way home stands before a wall')
  local completion=require('campaign.wave_completion')
  completion.failed(wave,400)
  completion.failed(wave,470)
  assert(wave.phase=='home' and wave.group.valid,'a wall it cannot tear down ends its way home')
  -- A group that walks needs a hole of three tiles.
  wave_steps.advance(wave,530)
  local fell=0
  while digging(wave.group) do
    fell=fell+1
    fall(digging(wave.group),wave.group,540+fell)
  end
  assert(fell==3 and wave.group.command.type==C.go_to_location and wave.group.command.destination.x==200,'it forgot its way home')
  -- A wave of an older save does not know when it got its order.
  wave,g=before_walls(180)
  wave.ordered=nil
  for tick=1000,1045,15 do wave_dig.watch(wave,tick) end
  assert(not digging(wave.group))
  wave_dig.watch(wave,1060)
  assert(digging(wave.group),'a wave of an older save stands before the wall')
  wave,g=before_walls(180)
  wave.ordered,wave.issued=nil,C.attack_area
  hit(g.members[1],placed[1].unit_number,'wall',400)
  wave_dig.watch(wave,405)
  assert(digging(wave.group),'a wave of an older save tears at the wall')
  wave,g=before_walls(180)
  wave.steps[wave.step]={type='attack',target_id=turret_id}
  for tick=315,615,15 do wave_dig.watch(wave,tick) end
  assert(wave.group==g,'an attack of an older save, which does not say where')
  require('field.dig').way=search
  print('PASS it looks for the way in only where it stands still, and seldom')

  -- The way is open, and nobody fires: an attack that does not come on for 300 ticks, 1,200 toward a far goal, is over, and
  -- the next one begins in a new group. A strike ends like one that the engine ended: what stands there is next.
  live={}
  local mill=f.entity('assembling-machine','assembling-machine-1',200,0,f.player)
  mill.prototype.is_building=true
  local function idle(case)
    raise_walls()
    local wave,g=marching(false)
    wave_registry.state().dug=nil
    move(g,case.x or 185)
    move(wave.support.group,170)
    base.book.defenses={}
    base.book.cards={{id=mill.unit_number,position={x=200,y=0},kind='assembling-machine',name='assembling-machine-1',seen=0,purpose_rank=2}}
    wave.target.card={id=mill.unit_number,position={x=200,y=0}}
    local strike=orders.strike_at(wave,{x=200,y=0})
    wave.steps,wave.step={case.one and {type='attack',target_id=mill.unit_number,name=mill.name,position={x=200,y=0},surface='nauvis',
      distraction='by_enemy',raze=true} or case.walk and {type='go_to',destination={x=200,y=0},radius=8,distraction='none'} or strike,
      orders.strike_at(wave,{x=260,y=0})},1
    wave.hurt=nil
    wave_steps.advance(wave,900)
    for tick=915,1200,15 do
      wave.group.state=G.attacking_target
      if case.bites and tick==1005 then hit(g.members[1],mill.unit_number,'assembling-machine',tick) end
      if case.walks and tick==1005 then move(g,180) end
      wave_dig.watch(wave,tick)
    end
    assert(wave.group==g and wave.step==1,(next(case) or 'strike')..': it did not get its 300 ticks')
    for tick=1215,1290,15 do
      wave.group.state=G.attacking_target
      wave_dig.watch(wave,tick)
    end
    return wave,g
  end
  wave,g=idle{}
  assert(wave.group~=g and wave.step==2 and wave.group.command.target==mill,'a strike that hits nothing goes on')
  assert(#wave.steps==3 and at(wave.steps[3],260),'its plan is lost')
  wave,g=idle{one=true}
  assert(wave.group~=g and wave.step==2 and at(wave.group.command,260),'an attack on one thing that does not come on goes on')
  assert(orders.gave_up(wave,{id=mill.unit_number,position=mill.position}),'what it could not attack is not given up')
  -- One that bit or walked meanwhile goes on; so does a walk, and an attack on what is far: the engine may look for its way.
  for _,case in ipairs{{bites=true},{walks=true},{walk=true},{x=165}} do
    wave,g=idle(case)
    assert(wave.group==g and wave.step==1,(next(case))..': its attack ends')
    if case.x then
      for tick=1305,2475,15 do
        wave.group.state=G.attacking_target
        wave_dig.watch(wave,tick)
        assert(wave.group==g or tick>=2100,'its far attack ends at '..tick)
      end
      assert(wave.group~=g,'its far attack does not end')
    end
  end
  mill.valid=false
  print('PASS an attack that nothing holds and that does not come on is over')

  -- The front stands in a wood while the centre of its group has gone ahead: after 1,800 ticks it walks on in a new group,
  -- once at a place. pace: the tiles a tick at which it squeezes on.
  local function in_wood(off,step,pace)
    raise_walls()
    local wave,g=marching(false)
    wave_registry.state().dug,base.book.defenses,wave.hurt=nil,{},nil
    move(g,175)
    move(wave.support.group,165)
    for _,u in ipairs(g.members) do u.position={x=175-off,y=0} end
    wave.steps,wave.step={step or {type='go_to',destination={x=260,y=0},radius=8,distraction='none'}},1
    wave_steps.advance(wave,900)
    for tick=915,2790,15 do
      for _,u in ipairs(pace and g.members or {}) do u.position={x=u.position.x+15*pace,y=0} end
      assert(wave.group==g or tick>2700,'it did not get its 1,800 ticks')
      -- It may look in every slot.
      wave.dug=nil
      wave_dig.watch(wave,tick)
    end
    return wave,g
  end
  wave,g=in_wood(8)
  local fresh=wave.group
  assert(fresh~=g and not g.valid and fresh.started==1 and at(fresh.command,260) and #wave.steps==1,'its group has left it behind')
  assert(fresh.position.x==167,'the new group is made at '..fresh.position.x)
  move(fresh,175)
  for _,u in ipairs(fresh.members) do u.position={x=167,y=0} end
  for tick=2805,6000,15 do wave_dig.watch(wave,tick) end
  assert(wave.group==fresh,'it gets one new group after another at one place')
  move(fresh,195)
  for _,u in ipairs(fresh.members) do u.position={x=185,y=0} end
  for tick=6015,8400,15 do wave_dig.watch(wave,tick) end
  assert(wave.group~=fresh,'it is left behind at the next wood')
  wave,g=in_wood(30,nil,.012)
  assert(wave.group==g,'a front that squeezes through a wood gets a new group')
  wave,g=in_wood(3)
  assert(wave.group==g,'a front that looks for its way loses its group')
  wave,g=in_wood(8,{type='stop',ticks=600,distraction='by_damage'})
  assert(wave.group==g,'a front that waits gets a new group')
  print('PASS a front that its group left behind walks on in a new one')

  -- Every unit of the front is wedged between trees, with its centre beside it, and the wave is barred: no order leads it on.
  -- After 600 ticks it steps back 16 tiles and gets its order again, and the second time there it goes home.
  local function wedged(case)
    raise_walls()
    local wave,g=marching(false)
    wave_registry.state().dug,base.book.defenses,wave.hurt=nil,{},nil
    move(g,175)
    move(wave.support.group,165)
    wave.steps,wave.step={orders.strike_at(wave,{x=260,y=0})},1
    wave_steps.advance(wave,900)
    wave.breakin={goal={x=260,y=0},shut={},failed=0,open={},barred=true}
    for tick=915,case.till or 1530,15 do
      wave.group.state=G.attacking_target
      for i,u in ipairs(g.valid and g.members or {}) do
        u.commandable.moving_state=(i==1 and case.one or defines.moving_state.stuck)
      end
      if case.hit then wave.hurt=tick end
      if tick==1200 and case.bites then hit(g.members[1],77,'assembling-machine',tick) end
      if case.support then hit(wave.support.group.members[1],77,'assembling-machine',tick) end
      -- Its units are gone, and nobody has settled the wave yet.
      if tick==1500 and case.gone then for _,u in ipairs(g.members) do wave.members[u.unit_number]=nil end end
      wave_dig.watch(wave,tick)
      assert(wave.group==g or tick>=1515,'it did not get its 600 ticks: '..tick)
    end
    return wave,g
  end
  wave,g=wedged{}
  fresh=wave.group
  assert(fresh~=g and fresh.position.x==175 and fresh.started==1 and #wave.steps==2 and wave.step==1,'a wedged front stands on')
  assert(fresh.command.type==C.go_to_location and fresh.command.distraction==D.none and near(wave.steps[1].to.x,159)
    and at(wave.steps[2],260),'it does not step back from its goal: '..wave.steps[1].to.x)
  -- Whether it looks in each slot until then, wedged still. Returns the first tick at which the test holds.
  local function stands(wave,from,to,test)
    for tick=from,to,15 do
      for _,u in ipairs(wave.group.valid and wave.group.members or {}) do u.commandable.moving_state=defines.moving_state.stuck end
      wave_dig.watch(wave,tick)
      if test() then return tick end
    end
  end
  assert(not stands(wave,1530,2100,function() return wave.steps[wave.step].type~='go_to' or wave.group~=fresh end),
    'a barred wave loses its step back')
  complete(fresh,2100)
  assert(at(wave.group.command,260) and wave.phase=='dispatched','after its step back it does not go on')
  -- It gets there again.
  local function homeward() return wave.phase~='dispatched' end
  assert(stands(wave,2115,2700,homeward)==2130 and wave.phase=='home','a front that is wedged again at the same place goes on for ever')
  -- On its way home it has its time anew, and ends where it stands.
  assert(stands(wave,2145,2800,function() return wave.phase~='home' end)==2745 and not waves.is_wave(wave.group),
    'on its way home it does not get its 600 ticks, or goes on for ever')
  -- Between two places it goes to and fro only once.
  wave,g=wedged{}
  local tick,x=1515,175
  for turn=1,3 do
    complete(wave.group,tick+15)
    x=x==175 and 183 or 175
    move(wave.group,x)
    tick=stands(wave,tick+30,tick+900,function() return wave.phase=='home' or wave.wedged.x==x end)
    assert(tick and (wave.phase=='home')==(turn==2),'wedged at one place after the other it is '..wave.phase..' after turn '..turn)
    if wave.phase=='home' then break end
  end
  -- On a way home round something the step back is a part of that way: when it fails, it goes the straight way.
  raise_walls()
  wave,g=marching(false)
  base.book.defenses,wave.hurt={},nil
  wave_steps.release(wave,'stale')
  wave.steps,wave.step={{type='go_to',destination={x=60,y=40},radius=8,distraction='none',around=true}},1
  wave_steps.advance(wave,900)
  move(wave.group,100)
  assert(stands(wave,915,1600,function() return #wave.steps==2 end) and wave.steps[1].around,'its step back is none of its way round')
  -- Not one that a unit of can still move, that is under fire, that bit meanwhile or whose support group hits something,
  -- and not a group that is empty.
  for name,case in pairs{one={one=defines.moving_state.moving},hit={hit=true},bites={bites=true},support={support=true},gone={gone=true}} do
    wave,g=wedged(case)
    assert(wave.group==g and #wave.steps==1,name..': it steps back')
  end
  print('PASS a wedged front steps back and goes on, or goes home')

  -- The spitters of a front that is no chain do not count for its biters, only for themselves.
  for _,melee in ipairs{4,0} do
    raise_walls(180)
    wave,g=marching(true)
    wave_registry.state().dug=nil
    local other=wave_registry.register(mixed(175,0,melee,4),base.id,300)
    other.phase,other.sent='dispatched',true
    other.steps={{type='attack',target_id=wave.focus.id,name='gun-turret',position={x=190,y=0},surface='nauvis',distraction='none'}}
    wave_steps.advance(other,310)
    local group=other.group
    wave.phase='holding'
    fights(other,315,600,function(tick)
      if other.group==group then hit(group.members[#group.members],wave.focus.id,'ammo-turret',tick) end
    end)
    assert((other.group~=group)==(melee>0),melee..' biters and spitters that shoot over the wall')
  end

  -- A strike in which its front hits a wall ends in the next slot: it goes in at one place and
  -- attacks what stands at the goal one by one.
  local function striking(x,goal)
    local wave,g,support=marching(false)
    -- The scenes use the same ticks over again.
    wave_registry.state().dug=nil
    move(g,x)
    move(support,x-8)
    wave.steps,wave.step={orders.strike_at(wave,{x=goal or 200,y=0})},1
    wave_steps.advance(wave,900)
    assert(g.command.type==C.attack_area)
    return wave,g,support
  end
  live={}
  raise_walls(185)
  wave,g,support=striking(180)
  local mill=f.entity('assembling-machine','assembling-machine-1',200,0,f.player)
  mill.prototype.is_building=true
  wave.target.card.id=mill.unit_number
  base.book.cards[1].id=mill.unit_number
  hit(support.members[1],placed[1].unit_number,'wall',910)
  fights(wave,915,915)
  assert(wave.group==g,'a wall that only the spitters hit ends the strike')
  hit(g.members[1],mill.unit_number,'assembling-machine',920)
  fights(wave,930,930)
  assert(wave.group==g,'a strike that hits what it came for was ended')
  hit(g.members[1],placed[1].unit_number,'wall',940)
  fights(wave,945,945)
  assert(digging(wave.group) and #wave.steps==2 and wave.steps[2].raze and wave.steps[2].target_id==mill.unit_number,'the strike at walls goes on')
  assert(not breach.callable(wave,{},945),'a breach calls the wave off its way in')
  fall(digging(wave.group),wave.group,950)
  assert(wave.group.command.target==mill,'behind the wall it does not go for the building')
  assert(not breach.callable(wave,{},955),'a breach calls the wave that came through its own hole')
  -- Where the way is open it leaves the wall and goes for the building at once.
  raise_walls()
  wave,g=striking(180)
  hit(g.members[1],77,'wall',910)
  fights(wave,915,915)
  assert(wave.group~=g and #wave.steps==1 and wave.steps[1].raze,'it tears at a wall beside its way')
  -- One that razes a building and hits only walls, not the building for more than 200 ticks, tears at
  -- something beside its way: it gets the same order in a new group.
  for _,row in ipairs{{1115,false,false},{1135,true,false},{1135,false,true}} do
    raise_walls()
    wave,g=striking(180)
    hit(g.members[1],77,'wall',910)
    fights(wave,915,915)
    local razing=wave.group
    assert(wave.focus.raze and wave.focus.tick==915)
    if row[2] then hit(razing.members[1],mill.unit_number,'assembling-machine',1000) end
    hit(razing.members[1],77,'wall',row[1])
    wave_registry.state().dug,wave.dug=nil,nil
    fights(wave,1140,1140)
    assert((wave.group~=razing)==row[3],'a wall hit at '..row[1]..(row[2] and ', the building at 1000' or ''))
    assert(#wave.steps==1 and wave.group.command.target==mill,'it does not raze on')
  end
  -- The first hit on what it razes says nothing of the kind, however late it comes.
  raise_walls()
  wave,g=striking(180)
  hit(g.members[1],77,'wall',910)
  fights(wave,915,915)
  hit(wave.group.members[1],mill.unit_number,'assembling-machine',1300)
  assert(wave.torn==910,'it tears at what it came for')
  -- Far from its goal it goes on with the strike, in a new group; there, with nothing
  -- standing, it is done.
  mill.valid=false
  wave,g=striking(120)
  hit(g.members[1],77,'wall',910)
  fights(wave,915,915)
  assert(wave.group~=g and wave.group.command.type==C.attack_area and wave.step==1,'far from its goal the strike is over')
  wave,g=striking(190)
  table.insert(wave.steps,orders.strike_at(wave,{x=260,y=0}))
  hit(g.members[1],77,'wall',910)
  fights(wave,915,915)
  assert(wave.group.command.destination.x==260 and #wave.steps==1,'a strike at nothing goes on at the walls')
  -- So it is when only its support group is there, and the front tears at walls far off.
  wave,g,support=striking(160)
  table.insert(wave.steps,orders.strike_at(wave,{x=260,y=0}))
  move(support,190)
  hit(g.members[1],77,'wall',910)
  fights(wave,915,915)
  assert(wave.group.command.destination.x==260 and #wave.steps==1,'a front far off tears at walls for a goal where nothing stands')
  -- An attack on the area of a turret becomes one on the turret.
  wave,g=striking(180)
  local gun=gun_at(200,4)
  gun.prototype.is_building=true
  base.book.defenses={turret(gun.unit_number,200,4)}
  wave.steps,wave.step={{type='attack_area',destination={x=200,y=4},radius=12,distraction='by_damage'}},1
  hit(g.members[1],77,'wall',910)
  fights(wave,915,915)
  assert(#wave.steps==1 and wave.steps[1].type=='attack' and wave.steps[1].target_id==gun.unit_number,'the turret it widens the hole at')
  gun.valid=false
  print('PASS a strike that hits walls goes in at one place and razes what it came for')

  -- The front fights beside its goal and makes headway there, and its spitters hit nothing at the goal: after the first
  -- attack of theirs that ends so they fight where the front does, until that has another order.
  live={}
  raise_walls()
  wave,g,support=striking(192)
  g.state=G.attacking_target
  local function aim() return wave.support.step.aim end
  local function follow(tick) game.tick=tick chain.follow(wave_registry.state(),wave,tick) end
  follow(1000)
  assert(wave.support.step.type=='attack_area' and aim().x==200 and aim().y==0,'the scene needs spitters at the goal')
  move(g,230,40)
  hit(support.members[1],77,'assembling-machine',1100)
  complete(wave.support.group,1300)
  assert(aim().x==200 and aim().y==0,'spitters that hit something at the goal leave it')
  complete(wave.support.group,1600)
  local function beside() return wave.support.step.type=='attack_area' and (aim().x-230)^2+(aim().y-40)^2<=20^2 end
  assert(beside(),'spitters that hit nothing at the goal stay there, at '..aim().x..','..aim().y)
  hit(wave.support.group.members[1],77,'assembling-machine',1700)
  follow(1720)
  complete(wave.support.group,1900)
  assert(beside(),'their first hit beside the front sends them back to the goal')
  wave.steps[2]=orders.strike_at(wave,{x=260,y=0})
  wave_steps.next_step(wave,2000)
  follow(2000)
  assert(aim().x==260,'they do not make the next attack of the front')
  print('PASS spitters that hit nothing at the goal fight where their front does')

  -- What a strike left standing gets attacks of its own, but not a rail: a group that is told to attack one it does not
  -- reach yet never sets out (2.1.28).
  raise_walls()
  wave,g=striking(180)
  local rail,press=f.entity('straight-rail','straight-rail',200,3,f.player),f.entity('assembling-machine','assembling-machine-1',200,-4,f.player)
  rail.prototype.is_building,press.prototype.is_building=true,true
  base.book.cards={{id=rail.unit_number,position={x=200,y=3},kind='straight-rail',name='straight-rail',seen=0,purpose_rank=0},
    {id=press.unit_number,position={x=200,y=-4},kind='assembling-machine',name='assembling-machine-1',seen=0,purpose_rank=2}}
  complete(g,905)
  assert(wave.group.command.target==press and #wave.steps==2,'what the strike left standing: '..#wave.steps..' steps')
  rail.valid,press.valid=false,false
  print('PASS a wave does not go for a single rail')

  -- A front that waits for its support group does not wait at a wall.
  raise_walls()
  wave,g=striking(180)
  wave.steps,wave.step={{type='stop',ticks=600,distraction='by_damage',head=true},orders.strike_at(wave,{x=200,y=0})},1
  wave_steps.advance(wave,900)
  fights(wave,915,1200)
  assert(wave.group==g and wave.step==1,'a front that waits in the open leaves')
  hit(wave.group.members[1],77,'wall',1210)
  fights(wave,1215,1215)
  assert(wave.group~=g and wave.step==2 and wave.group.command.type==C.attack_area,'it waits at a wall')
  -- Nor under fire: hit since its order it leaves at once, whatever is left of its head start. A hit from before does
  -- not count, and neither does one while it waits for something else.
  for _,row in ipairs{{true,899,1},{true,1210,3},{false,1210,1}} do
    wave,g=striking(180)
    wave.hurt=nil
    wave.steps,wave.step={{type='stop',ticks=600,distraction='by_damage',head=row[1]},{type='stop',ticks=600,distraction='by_damage',head=true},
      orders.strike_at(wave,{x=200,y=0})},1
    wave_steps.advance(wave,900)
    wave.hurt=row[2]
    for tick=1215,1245,15 do wave_dig.watch(wave,tick) end
    assert(wave.step==row[3],'a head start under fire: step '..wave.step..' instead of '..row[3])
    assert((wave.group.command.type==C.attack_area)==(row[3]==3),'its order under fire')
  end
  -- One that was sent before waits only on a march: it has hit nothing yet, and no turret it knows is within 30 tiles beyond
  -- its reach, here from x=142 on. The first time it waits also where it has hit something, but not within 30 tiles of a reach on its way.
  for _,row in ipairs{{120,nil,false,true},{141,nil,false,true},{143,nil,false,false},{120,890,false,false},
      {141,nil,true,true},{143,nil,true,false},{120,890,true,true},{176,nil,true,false}} do
    local x,struck,first,waits=table.unpack(row,1,4)
    wave,g=sent(true)
    move(g,x)
    wave.steps,wave.step={orders.strike_at(wave,{x=200,y=0})},1
    move(wave.support.group,x-60)
    wave.struck=struck
    chain.depart(wave_registry.state(),wave,900,first)
    assert((wave.steps[1].head==true)==waits,x..(struck and ', it has struck' or '')..(first and ', the first time' or '')..': its head start')
  end

  -- A wave that leaves from where it met a line, before its staging point, waits only where that is safe. Here a gun
  -- stands beside it.
  for _,beside in ipairs{300,30} do
    reset()
    book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},
      {turret(10,190,0,true),turret(11,5,beside,true)})
    wave=gathered(squad(5,0,{{'biter',4,8},{'far',4,4}}),0)
    local dispatch=require('campaign.wave_dispatch')
    dispatch.strike(wave,60,dispatch.rules_now(60))
    local waits=false
    for _,step in ipairs(wave.steps) do waits=waits or step.head==true end
    assert(wave.support and waits==(beside==300),'a gun '..beside..' tiles beside: its head start')
  end

  -- The support group leaves a fight for the attack on one thing, and for a walk only where it tears at walls.
  for _,torn in ipairs{true,false} do
    wave,g,support=onward(true)
    move(g,175)
    support.state,wave.support.issued,wave.support.step=G.attacking_target,C.attack_area,{type='attack_area'}
    support.command={type=C.attack_area}
    if torn then hit(support.members[1],77,'wall',400) end
    g.state=G.moving
    chain.follow(wave_registry.state(),wave,405)
    assert((wave.support.group~=support)==torn,'the support group '..(torn and 'stays at the walls' or 'leaves its fight for a walk'))
    assert(waves.is_wave(wave.support.group) and wave.support.group.valid and count(wave.members)==12,'units were lost')
    assert(not wave.support.torn and (not torn or wave.support.group.started==1),'the new group does not set out, or leaves the next fight as well')
  end
  wave,g,support=marching(true)
  move(g,175)
  local old=support.unique_id
  g.state,support.state,wave.support.issued=G.attacking_target,G.attacking_target,C.attack_area
  support.command,wave.support.step={type=C.attack_area},{type='attack_area'}
  chain.follow(wave_registry.state(),wave,405)
  assert(wave.support.group~=support and wave.support.group.command.type==C.attack and not support.valid
    and wave_registry.state().groups[old]==nil,'the support group fights on beside the front')
  -- The engine looks for the way of a group from where that was made, with the body of its largest member: where a
  -- smaller one stands close to a cliff there may be none for that, and every order fails. So a wave whose order
  -- failed goes on in a group made where one of its largest members stands, the nearest to the middle of all, and gets
  -- the order again after its wait, which it has where it knows of no guns. Once for each order, on the way home as well, and where all are of one size, for
  -- their middle may lie on the cliff; not for an attack that fails since its turret fell.
  for _,row in ipairs{{{[1]=true,[6]=true},6},{{[4]=true,[5]=true},4},{{[8]=true},8},{{},4},{{[6]=true},nil,true},{{[6]=true},6,nil,true}} do
    local large,at,fallen,home=row[1],row[2],row[3],row[4]
    wave,g,support=marching(true,8,8,0)
    base.book.defenses={}
    if home then wave_steps.release(wave,'stale') end
    local count=#g.members
    for i,u in ipairs(g.members) do
      u.position={x=170+i,y=i}
      local size=large[i] and .4 or .2
      u.prototype.collision_box={left_top={x=-size,y=-size},right_bottom={x=size,y=size}}
    end
    g.position={x=171,y=1}
    local order=g.command
    if fallen then live[wave.focus.id].valid=false end
    complete(g,400,'fail')
    local after=wave.group
    assert((after~=g)==(at~=nil) and #after.members==count,'after a failure')
    assert((after.command.type==C.stop and wave.waiting==true)==not fallen,'it does not wait before it tries again')
    if at then
      assert(after.position.x==170+at and after.position.y==at,'made at member '..after.position.y..' instead of '..at)
      assert(after.started==1 and not g.valid and waves.is_wave(after),'the new group does not set out')
      complete(after,460)
      assert(wave.group==after and after.command.type==order.type and after.command.target==order.target
        and (wave.phase=='home')==(home==true),'it does not get its order again')
      complete(after,470,'fail')
      if home then assert(not after.valid and not waves.is_wave(after),'a way home that is shut does not end the wave')
      else assert(wave.group==after and after.command.type==C.stop,'the same order fails again, and it forms once more') end
    end
  end
  -- Where every order fails for good, the wave of one size comes to its end all the same: a new group for each of its
  -- orders at most, never two in one tick, and a wait after each failure.
  for _,home in ipairs{false,true} do
    wave,g=marching(true,8,8,0)
    base.book.defenses={}
    if home then wave_steps.release(wave,'stale') end
    local before,failures,orders,tick,last,same=#made,0,0,400,nil,nil
    while waves.is_wave(wave.group) and failures<100 do
      local group=wave.group
      if group.command.type==C.stop then tick=tick+group.command.ticks_to_wait complete(group,tick)
      else
        local step=wave.steps[wave.step]
        if step~=last then last,orders=step,orders+1 end
        tick,failures,same=tick+1,failures+1,#made
        complete(group,tick,'fail')
        assert(#made<=same+1,'one failure made '..#made-same..' groups')
        assert(not wave.group.valid or wave.group.command.type==C.stop or wave.steps[wave.step]~=step,'a failed order came again at once')
      end
    end
    assert(failures<100 and #made-before<=orders,'after '..failures..' failures of '..orders..' orders the wave made '..#made-before..' groups')
  end
  -- A called wave takes the order out of the fight it is in, at once and again with the next waves.
  for _,later in ipairs{false,true} do
    wave,g=striking(180)
    g.state=G.attacking_target
    breach.state().queue={{id=1,position={x=185,y=0},tick=895,type='wall',wave=later and -1 or wave.id,base=wave.base,turrets={},near={},assigned={}}}
    if later then
      breach.state().calls={entry=1,waves={wave.id}}
      waves.call(900,{difficulty='nightmare'})
    else waves.field(900,{difficulty='nightmare'}) end
    assert(wave.phase=='breach' and wave.group~=g and wave.group.command and wave.group.started==1,'a called wave fights on where it is')
  end
  print('PASS nobody waits at a wall, and the support group comes along')

  -- On a trail march the leg goes on once the wall has fallen, or the attack on it failed for good.
  for _,fails in ipairs{false,true} do
    raise_walls(180)
    wave,g=marching(true)
    wave_registry.state().dug=nil
    base.book.defenses={}
    move(g,175)
    wave.march={}
    wave.steps,wave.step={{type='go_to',destination={x=200,y=0},radius=8,distraction='by_damage'}},1
    wave_steps.advance(wave,900)
    fights(wave,915,975)
    assert(digging(wave.group) and wave.march,'a march stands before the wall')
    while digging(wave.group) do
      if fails then require('campaign.wave_completion').give_up(wave,1000) else fall(digging(wave.group),wave.group,1000) end
    end
    assert(wave.group.command.type==C.go_to_location and wave.group.command.destination.x==200 and wave.march
      and not wave.march.deadline,'the march forgot its leg')
  end
  raise_walls()
  print('PASS a trail march goes on through a closed line')

  -- A wave that has not been sent meets a line on its walk to the staging point: in the reach of a
  -- turret, or before a wall, it leaves for its target from where it stands, out of whatever distracts
  -- it. Where neither is, it waits for the engine's way.
  local function walking(x,defenses)
    reset()
    wave_registry.state().dug=nil
    book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=240,y=0},seen=0,purpose_rank=3}},defenses)
    local g=mixed(5,0,8,4)
    local wave=gathered(g,0)
    assert(wave.phase=='staging' and near(wave.staging.x,200),'the wave stages at '..wave.staging.x)
    move(g,x)
    for tick=15,75,15 do
      g.state=G.attacking_distraction
      wave_dig.watch(wave,tick)
    end
    return wave,g
  end
  local function log_of(wave)
    local names={}
    for _,row in ipairs(require('campaign.wave_log').rows().waves) do
      if row.id==wave.id then for i,event in ipairs(row.events or {}) do names[i]=event.what end end
    end
    return table.concat(names,' ')
  end
  wave,g=walking(175)
  assert(wave.phase=='staging' and wave.group==g,'it leaves where nothing holds it')
  -- One that tears at a wall beside its way gets the same walk in a new group.
  wave.torn=380
  g.state=G.attacking_distraction
  wave_dig.watch(wave,390)
  assert(wave.group~=g and wave.phase=='staging' and at(wave.group.command,200),'it tears at a wall beside its way to the staging point')
  wave,g=walking(175)
  notes.of(wave).defenses={turret(12,194,0,true)}
  for tick=390,450,15 do wave_dig.watch(wave,tick) end
  assert(wave.phase=='staging' and wave.group==g,'it leaves for a turret that does not reach it')
  -- One that has it in its reach and faces the other way.
  wave,g=walking(175)
  local away=turret(13,185,0,true)
  away.arc=weapons.edges({turn_range=1/3},4)
  notes.of(wave).defenses={away}
  for tick=390,450,15 do wave_dig.watch(wave,tick) end
  assert(wave.phase=='staging' and wave.group==g,'it leaves for a turret that faces away')
  raise_walls(180)
  wave,g=walking(175)
  assert(wave.phase=='dispatched' and wave.sent and wave.group~=g and wave.support and log_of(wave)=='met','it stands before the wall in phase '..wave.phase..' '..log_of(wave))
  assert(not wave.arrival and wave.aim==wave.target)
  raise_walls()
  wave,g=walking(175)
  wave.notes={cards={},defenses={turret(10,190,0,true),turret(11,230,0,true)},breaches={}}
  for tick=90,390,15 do
    if wave.phase=='staging' then wave_dig.watch(wave,tick) end
  end
  assert(wave.phase=='dispatched' and wave.group~=g,'it stands in the reach of a turret in phase '..wave.phase)
  -- It walks to no staging point any more: the turrets on its way first, then its target.
  local names={}
  for _,step in ipairs(wave.steps) do if step.type~='stop' then names[#names+1]=step.type..' '..(step.target_id or step.destination.x) end end
  assert(table.concat(names,', ')=='attack 10, attack 11, attack_area 240','its plan is '..table.concat(names,', '))
  assert(wave.plan=='suppress' and wave.corridor.path[1].x==175)
  -- It looks for the way in in the next slot, and does not stand for another 60 ticks.
  raise_walls(180)
  wave,g=walking(175)
  local met=wave.group
  wave.notes={cards={},defenses={turret(10,190,0,true)},breaches={}}
  wave.steps,wave.step={{type='attack',target_id=10,name='gun-turret',position={x=190,y=0},surface='nauvis',distraction='none'}},1
  wave_steps.advance(wave,75)
  met.state=G.attacking_target
  wave_dig.watch(wave,90)
  assert(wave.group~=met and digging(wave.group) and not wave.met,'it stands before the wall once more')
  -- A called clutch goes as a wave of its own.
  raise_walls(180)
  reset()
  wave_registry.state().dug=nil
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=240,y=0},seen=0,purpose_rank=3}})
  g=mixed(5,0,12,0)
  wave=gathered(g,0)
  wave.clutch={bought=0}
  move(g,175)
  for tick=15,75,15 do wave_dig.watch(wave,tick) end
  assert(wave.phase=='dispatched' and not wave.clutch,'a clutch waits before the wall')
  -- The window tells a wave under fire by the last hit on a member.
  notes.hit({entity=wave.group.members[1],cause={valid=true,type='ammo-turret',name='gun-turret',force=f.player,force_index=1,position={x=500,y=0}},tick=77},wave.group)
  assert(wave.hurt==77,'the wave does not know that it is shot at')
  -- A wave whose march found a line, or that starts in the reach of a turret, stages nowhere.
  raise_walls()
  for _,x in ipairs{60,170} do
    reset()
    book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=240,y=0},seen=0,purpose_rank=3}},{turret(10,186,0,true)})
    g=mixed(x,0,8,0)
    wave=wave_registry.register(g,base.id,0)
    wave.phase,wave.sent,wave.march='dispatched',true,{turrets={}}
    require('campaign.wave_dispatch').march(wave,{target={kind='sector',card=base.book.cards[1],sector='nauvis/7,0',goal={x=240,y=0}}},900)
    assert((wave.phase=='staging')==(x==60) and not wave.march,x..': the march led to phase '..wave.phase)
  end
  -- One on a march in the reach of a turret ends the march there, and one that nobody fires at goes on.
  for _,fired in ipairs{true,false} do
    reset()
    wave_registry.state().dug=nil
    book({},fired and {turret(10,186,0,true)} or {})
    g=mixed(170,0,8,0)
    wave=wave_registry.register(g,base.id,0)
    wave.phase,wave.sent='dispatched',true
    wave.steps={{type='go_to',destination={x=170,y=-40},radius=8,distraction='by_damage'}}
    wave_steps.advance(wave,900)
    wave.march={}
    local own=notes.of(wave)
    own.defenses,own.scanned=fired and {turret(10,186,0)} or {},975
    for tick=915,975,15 do wave_dig.watch(wave,tick) end
    assert((wave.march==nil)==fired and (not fired or wave.target.goal.x==186),'a march '..(fired and 'stands under fire' or 'ends where nobody fires'))
  end

  -- A wave that was sent, whose way is open and who stands in the reach of a turret, goes at the
  -- nearest one that reaches it, through the walls before that, and then on.
  raise_walls(180)
  reset()
  wave_registry.state().dug=nil
  local tower=gun_at(190,0)
  local far=gun_at(190,6)
  tower.prototype.is_building,far.prototype.is_building=true,true
  book({},{turret(far.unit_number,190,6),turret(tower.unit_number,190,0)})
  g=mixed(175,0,8,0)
  wave=wave_registry.register(g,base.id,0)
  wave.phase,wave.sent='dispatched',true
  wave.steps={{type='go_to',destination={x=150,y=0},radius=8,distraction='by_damage'}}
  wave_steps.advance(wave,900)
  fights(wave,915,975)
  assert(wave.group.command.type==C.attack and wave.group.command.target==tower and wave.met,'it does not turn on the turret')
  -- One search a slot: the way to it comes in the next.
  fights(wave,990,990)
  names={}
  for _,step in ipairs(wave.steps) do names[#names+1]=step.dig and 'dig' or step.type..' '..(step.target_id or step.destination.x) end
  assert(table.concat(names,', ')=='dig, attack '..tower.unit_number..', go_to 150','under fire it does '..table.concat(names,', '))
  -- With an open way it goes on with the turret it attacks already.
  raise_walls()
  wave.steps,wave.step={{type='attack',target_id=tower.unit_number,name='gun-turret',position={x=190,y=0},surface='nauvis',distraction='none'}},1
  wave_steps.advance(wave,1300)
  g=wave.group
  for tick=1315,1375,15 do wave_dig.watch(wave,tick) end
  assert(wave.breakin.open[tower.unit_number]==1 and #wave.steps==1 and wave.group==g,'it goes at the same turret twice')
  -- A turret nobody sees stand, or none in reach: it goes on as it was.
  tower.valid,far.valid=false,false
  wave.steps,wave.step={{type='go_to',destination={x=150,y=0},radius=8,distraction='by_damage'}},1
  wave_steps.advance(wave,1500)
  g=wave.group
  for tick=1515,1575,15 do wave_dig.watch(wave,tick) end
  assert(#wave.steps==1 and wave.group==g,'it goes at a turret that is gone')
  raise_walls()
  print('PASS no wave stands under fire before a line, whatever its phase')

  -- A way in that fails: nobody of the front hits what it was sent at for 200 ticks, or it makes no
  -- headway for 1,200. Then it goes in elsewhere, once, and after that it attacks the area.
  local function dug_at(wave) local e=digging(wave.group) return e and e.position.y end
  local function told(wave,what)
    local n=0
    for _,row in ipairs(require('campaign.wave_log').rows().waves) do
      if row.id==wave.id then for _,event in ipairs(row.events or {}) do n=n+(event.what==what and 1 or 0) end end
    end
    return n
  end
  local function gave_up(wave) return told(wave,'gave_up') end
  wave,g=before_walls(180)
  fights(wave,315,570)
  local place=dug_at(wave)
  assert(place and wave.focus.tick==375,'the case')
  fights(wave,585,590)
  assert(#wave.breakin.shut==1 and wave.met,'it stands before a wall that nobody hits')
  fights(wave,600,615)
  local elsewhere=dug_at(wave)
  assert(elsewhere and math.abs(elsewhere-place)>8 and gave_up(wave)==1,'it goes in at the same place again: '..tostring(elsewhere))
  -- What the front hits is no reason to leave, what only its spitters hit is.
  local at_wall=digging(wave.group)
  fights(wave,630,1005,function(tick) hit(wave.group.members[1],at_wall.unit_number,'wall',tick) end)
  assert(digging(wave.group)==at_wall,'it leaves a wall that it hits')
  fights(wave,1020,1320)
  assert(wave.breakin.barred and wave.group.command.type==C.attack_area and wave.group.command.destination.x==190
    and wave.steps[wave.step].strike and gave_up(wave)==2,'after two ways it does not turn on the area')
  assert(told(wave,'barred')==1,'the wave log tells '..told(wave,'barred')..' times that it is barred')
  -- It looks for no third way, whatever it hits, until it has razed something behind the line.
  local settled=wave.group
  fights(wave,1335,2000,function(tick) hit(wave.group.members[1],at_wall.unit_number,'wall',tick) end)
  assert(wave.group==settled and #wave.breakin.shut==2,'a barred wave looks for a way in')
  wave_watch.hit{cause=settled.members[1],entity={valid=true,unit_number=5,type='furnace',force=f.player,position={x=190,y=0},prototype={}},final_damage_amount=5,final_health=0,tick=2005}
  assert(not wave.breakin,'it never breaks in again')

  -- What falls on the way in is not behind the line.
  wave,g=before_walls(180)
  fights(wave,315,375)
  wave.breakin={shut={{x=0,y=0}},failed=1,open={}}
  wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=wave.focus.id,type='solar-panel',force=f.player,position={x=180,y=0},prototype={}},
    final_damage_amount=5,final_health=0,tick=380}
  assert(wave.breakin and wave.focus.dig,'a panel in the line gives it two ways more')
  -- A walk is left out for what comes after it.
  wave,g=before_walls(180)
  wave.breakin={shut={},failed=1,open={}}
  wave.steps,wave.step={{type='go_to',destination={x=200,y=0},radius=8,distraction='by_damage'},orders.strike_at(wave,{x=240,y=0})},1
  wave_steps.advance(wave,310)
  fights(wave,315,375)
  assert(digging(wave.group),'the case')
  fights(wave,390,600)
  assert(wave.breakin.barred and at(wave.group.command,240) and #wave.steps==1,'it goes on with a walk through the line')
  -- One on its way home attacks nothing.
  wave,g=before_walls(180)
  wave.phase,wave.breakin='home',{shut={},failed=2,open={},barred=true}
  wave.steps,wave.step={{type='go_to',destination={x=200,y=0},radius=8,distraction='none'}},1
  wave_steps.advance(wave,310)
  for tick=315,600,15 do wave_dig.watch(wave,tick) end
  assert(wave.group==g and wave.group.command.type==C.go_to_location,'a wave on its way home attacks the area')
  -- Nor does one on a trail march, whose legs the trail gives.
  wave,g=before_walls(180)
  wave.march,wave.breakin={},{shut={},failed=2,open={},barred=true}
  wave.steps,wave.step={{type='go_to',destination={x=200,y=0},radius=8,distraction='by_damage'}},1
  wave_steps.advance(wave,310)
  for tick=315,600,15 do wave_dig.watch(wave,tick) end
  assert(wave.group==g and wave.group.command.type==C.go_to_location,'a march attacks the area at the end of its leg')
  -- Walls alone for 3,600 ticks end the way in and its order at once: that one counts as stale.
  wave,g=before_walls(180)
  fights(wave,315,375)
  local after=wave.steps[#wave.steps]
  wave_watch.lift(wave,400,'walls')
  assert(wave.stale==1 and wave.breakin.barred and wave.steps[wave.step]==after and wave.group.command.type==C.attack_area
    and at(wave.group.command,200),'after 3,600 ticks at walls it goes on as before')
  assert(not wave.aside,'it gave up an attack on the area it was never given')

  -- What a barred wave gives up counts as stale, though it fights, and a wall that falls to it opens
  -- no new way.
  wave,g=striking(180)
  wave.breakin={shut={},failed=2,open={},barred=true}
  wave_watch.hit{cause=g.members[1],entity={valid=true,unit_number=78,type='wall',position={x=185,y=0},prototype={}},
    final_damage_amount=5,final_health=0,tick=905}
  assert(wave.breakin,'a wall that fell lets a barred wave look again')
  table.insert(wave.steps,orders.strike_at(wave,{x=260,y=0}))
  fights(wave,915,2115,function(tick)
    wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=77,type='wall',position={x=185,y=0},prototype={}},
      final_damage_amount=5,final_health=90,tick=tick}
  end)
  assert(wave.stale==0)
  fights(wave,2130,2160)
  assert(wave.stale==1 and at(wave.group.command,260) and wave.group~=g,'a barred wave fights on at '..tostring(wave.group.command.destination.x)..' stale '..wave.stale)

  -- A front of spitters alone hits it with what it spits.
  wave,g=before_walls(180)
  for i=#g.members,1,-1 do g.members[i]=nil end
  local spitters=mixed(175,0,0,4)
  for i,u in ipairs(spitters.members) do g.members[i],wave.members[u.unit_number]=u,u u.commandable.parent_group=g end
  fights(wave,315,375)
  local spat_at=digging(wave.group)
  fights(wave,390,900,function(tick) if tick%90==0 then hit(wave.group.members[1],spat_at.unit_number,'wall',tick) end end)
  assert(digging(wave.group)==spat_at and not wave.breakin,'spitters give up the wall they spit at')
  -- It may walk to the wall as long as it takes.
  wave,g=before_walls(180)
  fights(wave,315,375)
  local far_wall=digging(wave.group)
  fights(wave,390,900,function(tick) move(wave.group,175-(tick/15)%2*1.5) end)
  assert(digging(wave.group)==far_wall and not wave.breakin,'it gives up a wall on its way there')

  -- The clocks run on over the walls: no headway at the first way for 1,200 ticks, none at the second,
  -- then none at the area, which counts as stale. What falls or gets weaker is headway.
  wave,g=before_walls(180)
  local ended
  local function scratch(wave,tick,health)
    local e=digging(wave.group)
    local id=e and e.unit_number or 4711
    if e then e.health=health or 90 end
    wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=id,type='wall',position={x=180,y=0},prototype={}},
      final_damage_amount=5,final_health=health or 90,tick=tick}
  end
  local ways,seen,barred_at={},{},nil
  for tick=315,12000,15 do
    if not wave_registry.state().records[wave.id] or wave.phase=='home' then ended=tick break end
    -- It mills about before the wall, and hits it only after it has walked there.
    local walks=ways[2] and tick<=ways[2]+90
    fights(wave,tick,tick,function()
      if digging(wave.group) then move(wave.group,175+(tick/15)%2*1.5) end
      if not walks and (digging(wave.group) or barred_at) then scratch(wave,tick) end
    end)
    local y=dug_at(wave)
    if y and not seen[y] then
      ways[#ways+1],seen[y]=tick,true
      assert(wave.steps[wave.step].serves.target_id==turret_id,'way '..#ways..' leads to something else')
    end
    if wave.breakin and wave.breakin.barred then barred_at=barred_at or tick end
  end
  assert(#ways==2 and ways[2]>=ways[1]+1200 and ways[2]<=ways[1]+1290,'the ways in begin at '..table.concat(ways,', '))
  assert(barred_at>=ways[2]+1200,'the second way got '..barred_at-ways[2]..' ticks')
  assert(ended and ended<8000 and wave.breakin.barred and gave_up(wave)==4,'a wave that cannot get in ends at '..tostring(ended)..' after '..gave_up(wave))
  -- A wall that falls now and then keeps it at the line for 300 ticks more, not for good.
  wave,g=before_walls(180,182,184)
  ended=nil
  local walls_down=0
  for tick=315,30000,15 do
    if not wave_registry.state().records[wave.id] or wave.phase=='home' then ended=tick break end
    fights(wave,tick,tick,function() scratch(wave,tick,90-(tick%1125)/30) end)
    local e=digging(wave.group)
    -- As fast as one falls another is built.
    if e and tick%1125==0 then
      walls_down=walls_down+1
      local p=e.position
      scratch(wave,tick,0)
      fall(e,wave.group,tick)
      local new=f.entity('wall','stone-wall',p.x,p.y,f.player)
      new.prototype.is_building=true
      placed[#placed+1]=new
      wave.dug=nil
    end
  end
  assert(ended and walls_down>=2 and ended>315+3600,'a line that is built again holds the wave until '..tostring(ended)..', '..walls_down..' walls fell')
  print('PASS a wave that cannot get in tries two ways and goes home in the end')

  -- What a building costs is the time to tear it down: 12 biters get at a tile, more at a larger
  -- building, every spitter hits, and what resists all they have is closed.
  local function ticks(melee,spitters,health,size,resistances)
    local list={}
    for i=1,melee do list[i]=unit('small-biter',0,0) end
    for _=1,spitters do list[#list+1]=unit('small-spitter',0,0) end
    return order.felling(list)({get_max_health=function() return health end,tile_width=size,tile_height=size,resistances=resistances})
  end
  assert(ticks(10,0,1200,1)==60 and ticks(24,0,1200,1)==50 and ticks(24,0,1200,3)==25,'biters at a building')
  assert(ticks(0,40,1440,1)==60 and ticks(24,40,2880,1)==60,'spitters at a building')
  local asked_for
  order.felling({unit('small-biter',0,0)})({get_max_health=function(quality) asked_for=quality return 1 end,tile_width=1,tile_height=1},'rare')
  assert(asked_for=='rare','a building of a quality has the health of a normal one')
  local hard={physical={decrease=0,percent=1}}
  assert(ticks(10,0,1200,1,hard)==nil and ticks(10,10,360,1,hard)==60 and ticks(10,0,nil,1)==nil,'what they cannot hurt')

  -- What it cannot get at: a turret it gave up is not the next it turns on, and before one whose way
  -- is closed in every direction it attacks the area at once.
  raise_walls()
  reset()
  wave_registry.state().dug=nil
  local left,right=gun_at(190,0),gun_at(190,6)
  left.prototype.is_building,right.prototype.is_building=true,true
  book({},{turret(left.unit_number,190,0),turret(right.unit_number,190,6)})
  g=mixed(175,0,8,0)
  wave=wave_registry.register(g,base.id,0)
  wave.phase,wave.sent,wave.aside='dispatched',true,{{id=left.unit_number,held=true,gave=true}}
  wave.steps={{type='go_to',destination={x=150,y=0},radius=8,distraction='by_damage'}}
  wave_steps.advance(wave,900)
  fights(wave,915,975)
  assert(wave.group.command.target==right,'it turns on the turret it has given up')
  local ways_of=require('field.dig')
  local find_way=ways_of.way
  ways_of.way=function() end
  fights(wave,990,990)
  ways_of.way=find_way
  assert(wave.breakin.barred and wave.group.command.type==C.attack_area,'it stands before a turret it has no way to')
  left.valid,right.valid=false,false

  -- In an attack on an area every building outside of it is in the way, and one inside is what it
  -- came for; a turret never is.
  local function hits(kind,x)
    local wave,g=striking(150)
    wave_watch.hit{cause=g.members[1],entity={valid=true,unit_number=77,type=kind,position={x=x,y=0},prototype={}},final_damage_amount=5,final_health=50,tick=910}
    return wave.torn==910
  end
  assert(hits('solar-panel',180) and hits('wall',195) and not hits('solar-panel',190) and not hits('ammo-turret',180),'what stands in the way of a strike')
  print('PASS it turns on what it can get at, and knows what stands in its way')

  -- Inside a factory whose way is open the buildings it hits on its way are no line: its strike goes on, also
  -- in the reach of a turret. A wall beside the open way ends it, and so does what closes the way.
  local near_gun=gun_at(160,10)
  near_gun.prototype.is_building=true
  local function through_factory(kind,to,...)
    raise_walls(...)
    wave_registry.state().dug=nil
    wave,g=striking(150)
    base.book.defenses={turret(near_gun.unit_number,160,10)}
    fights(wave,915,to,function(tick)
      wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=77,type=kind,position={x=165,y=0},prototype={}},
        final_damage_amount=5,final_health=50,tick=tick-5}
    end)
    return wave.group~=g
  end
  assert(not through_factory('furnace',1515) and g.command.type==C.attack_area,'its strike ends at the first building it hits')
  assert(through_factory('wall',915),'it tears at a wall beside its open way')
  assert(through_factory('furnace',915,155) and digging(wave.group),'it does not dig through what closes its way')
  near_gun.valid=false
  print('PASS a strike inside a factory goes on')

  -- A wave at a breach that digs is not called to its own hole, and what falls on its way in does not
  -- clear the stale orders it has.
  wave,g=before_walls(180)
  wave.phase,wave.stale='breach',1
  fights(wave,315,375)
  assert(digging(wave.group) and not breach.callable(wave,{},4000),'a breach calls a wave at a breach off its way in')
  fall(digging(wave.group),wave.group,400)
  assert(wave.stale==1,'a wall that fell is an order done')
  complete(wave.group,410)
  assert(wave.stale==0)

  -- The poll leaves a wave alone that ended as it left the line.
  raise_walls()
  wave,g=striking(190)
  wave.focus={id=4712,name='gun-turret',position={x=200,y=0},surface='nauvis',tick=900,raze=true}
  local leave_home=bases.home
  bases.home=function() end
  hit(g.members[1],77,'wall',910)
  local outcomes=0
  local cycle=require('campaign.wave_cycle')
  local on_outcome=cycle.on_outcome
  cycle.on_outcome=function(...) outcomes=outcomes+1 return on_outcome(...) end
  fights(wave,915,915)
  cycle.on_outcome,bases.home=on_outcome,leave_home
  assert(not wave_registry.state().records[wave.id] and outcomes==1,'a wave that ended is polled on: '..outcomes)
  print('PASS a way in is one fight, and its end the end')

  -- Headway, not hits, holds a wave to its way in. A wood of trees between it and the wall: no event tells of a
  -- hit on them, and as long as they fall it goes on; once they do not, it has 200 ticks.
  local trees={}
  local function plant(n)
    for _,e in ipairs(trees) do e.valid=false end
    trees={}
    for i=1,n do trees[i]=f.entity(i%2==0 and 'tree' or 'simple-entity',i%2==0 and 'tree-01' or 'big-rock',177,i%9-4,game.forces.neutral) end
  end
  local function fell() for _,e in ipairs(trees) do if e.valid then e.valid=false return end end end
  wave,g=before_walls(180)
  plant(12)
  fights(wave,315,375)
  local behind_trees=digging(wave.group)
  fights(wave,390,1050,function(tick) if tick%60==30 then fell() end end)
  assert(digging(wave.group)==behind_trees and not wave.breakin,'it leaves a wall it clears its way to')
  local last_tree=game.tick
  for tick=1065,1500,15 do
    if wave.breakin then break end
    last_tree=tick
    fights(wave,tick,tick)
  end
  assert(last_tree>=1200 and last_tree<=1335,'without headway it leaves the wall at '..last_tree)
  -- Neither do the clocks of its fight run out over the trees: 1,200 ticks without a hit, 3,600 at walls.
  wave,g=before_walls(180)
  fights(wave,315,375)
  wave.siege.from,wave.siege.beyond=375-1170,375-3570
  plant(20)
  fights(wave,390,390)
  local eats=wave.group
  assert(digging(eats) and wave.siege.from==375-1170,'the case')
  plant(19)
  wave.gain.looked=nil
  wave_dig.watch(wave,391)
  assert(wave.siege.from==391 and wave.siege.beyond==375-3570+60,'a tree that fell is no headway')
  wave.siege.beyond=390
  plant(18)
  wave.gain.looked=nil
  wave_dig.watch(wave,392)
  assert(wave.siege.beyond==392,'the time at walls begins later than now')
  plant(0)
  -- It counts the trees once in 60 ticks.
  wave,g=before_walls(180)
  local count_trees,counted=f.map.count_entities_filtered,0
  f.map.count_entities_filtered=function(q)
    counted=counted+1
    assert(q.collision_mask==prototypes.entity['small-biter'].collision_mask.layers,'it counts trees that units walk through')
    return count_trees(q)
  end
  for tick=315,555,15 do wave_dig.watch(wave,tick) end
  f.map.count_entities_filtered=count_trees
  assert(counted>=4 and counted<=6,'it counts trees '..counted..' times in 240 ticks')
  -- The quality of a wall is part of what it costs.
  wave,g=before_walls(180)
  local graded
  for _,e in ipairs(placed) do
    e.quality={name='rare'}
    e.prototype.get_max_health=function(quality) graded=quality return 100 end
  end
  fights(wave,315,375)
  assert(graded and graded.name=='rare','a rare wall costs as much as a normal one')
  -- What the spitters of a mixed front do to the wall is headway as well.
  wave,g=before_walls(180)
  local shooters=mixed(175,0,0,4)
  for _,u in ipairs(shooters.members) do g.members[#g.members+1],wave.members[u.unit_number]=u,u u.commandable.parent_group=g end
  fights(wave,315,375)
  local shot_at=digging(wave.group)
  fights(wave,390,900,function(tick) hit(shooters.members[1].valid and wave.group.members[#wave.group.members],shot_at.unit_number,'wall',tick) end)
  assert(digging(wave.group)==shot_at and not wave.breakin,'it leaves a wall that its spitters bring down')
  -- So is one of the front that comes nearer while the others stand, a tile at a time.
  for _,by in ipairs{1,.2} do
    wave,g=before_walls(180)
    fights(wave,315,375)
    local n=0
    fights(wave,390,675,function(tick)
      if tick%60==30 and digging(wave.group) and not wave.breakin then
        n=n+1
        wave.group.members[1].position={x=175+n*by,y=0}
      end
    end)
    assert((wave.breakin==nil)==(by==1),'nearer by '..by..' in 60 ticks')
  end
  -- A wall that is repaired as fast as it is hit is no headway.
  wave,g=before_walls(180)
  fights(wave,315,375)
  local mended=digging(wave.group)
  fights(wave,390,630,function(tick) hit(wave.group.members[1],mended.unit_number,'wall',tick) mended.health=100 end)
  assert(wave.breakin and wave.breakin.failed==1,'it stays at a wall that does not get weaker')
  print('PASS headway holds a wave to its way in, through trees as well')

  -- Under fire with an open way: the turret it was sent on to is no turret it gave up (orders.further sets
  -- each goal aside).
  local function under_fire(aside,steps,...)
    raise_walls(...)
    reset()
    wave_registry.state().dug=nil
    local gun=gun_at(190,0)
    gun.prototype.is_building=true
    book({},{turret(gun.unit_number,190,0)})
    local g=mixed(175,0,8,0)
    local wave=wave_registry.register(g,base.id,0)
    wave.phase,wave.sent,wave.aside='dispatched',true,aside and {aside(gun)}
    wave.steps=steps(wave,gun)
    wave_steps.advance(wave,900)
    return wave,g,gun
  end
  local function strike(x) return function(wave) return {orders.strike_at(wave,{x=x,y=0})} end end
  local function at_gun(_,gun)
    return {{type='attack',target_id=gun.unit_number,name='gun-turret',position={x=190,y=0},surface='nauvis',distraction='by_enemy',raze=true}}
  end
  local gun
  local function on_way(gun) return {id=gun.unit_number} end
  wave,g,gun=under_fire(on_way,strike(185))
  for tick=915,975,15 do wave_dig.watch(wave,tick) end
  assert(wave.group.command.target==gun,'it stands under the fire of the turret it was sent at')
  gun.valid=false
  -- One it gave up is none it turns on again, by itself or with the place around it; but it is told from its goal.
  for _,row in ipairs{{function(gun) return {id=gun.unit_number,gave=true} end,true},{function() return {position={x=200,y=0},gave=true} end,true},
      {function() return {position={x=207,y=0},gave=true} end,false}} do
    wave,g,gun=under_fire(row[1],strike(185))
    assert(orders.gave_up(wave,{id=gun.unit_number,position={x=190,y=0}})==row[2],'what it gave up')
    wave.target={card={id=gun.unit_number,position={x=190,y=0}}}
    assert(orders.gave_up(wave,{id=gun.unit_number,position={x=190,y=0}})==(row[2] and wave.aside[1].id~=nil),'its own target')
    wave.target=nil
    -- It ends all the same: the area after two looks, home after the clocks of its fight.
    for tick=915,1185,15 do wave_dig.watch(wave,tick) end
    assert(wave_dig.barred(wave)==row[2] and (wave.group.command.type==C.attack_area)==row[2],'under the fire of a turret it gave up: '..tostring(wave_dig.barred(wave))..' '..wave.group.command.type..' '..tostring(wave.aside[1].position and wave.aside[1].position.x))
    gun.valid=false
  end
  orders.give_up(wave,at_gun(nil,{unit_number=4712})[1])
  assert(wave.aside[#wave.aside].gave and orders.gave_up(wave,{id=4712,position={x=0,y=0}}),'what it gives up is not marked')
  wave,g,gun=under_fire(function(gun) return {id=gun.unit_number,gave=true} end,at_gun)
  assert(not orders.gave_up(wave,{id=gun.unit_number,position={x=190,y=0}}),'it has given up what it attacks')
  gun.valid=false
  -- A turret it has not given up comes first, however far.
  wave,g,gun=under_fire(function(gun) return {id=gun.unit_number,gave=true} end,strike(185))
  local farther=gun_at(190,6)
  farther.prototype.is_building=true
  for _,rows in ipairs{{gun,farther},{farther,gun}} do
    base.book.defenses={turret(rows[1].unit_number,190,rows[1].position.y),turret(rows[2].unit_number,190,rows[2].position.y)}
    wave.steps,wave.step,wave.dug,wave.breakin={orders.strike_at(wave,{x=185,y=0})},1,nil,nil
    wave_registry.state().dug=nil
    wave_steps.advance(wave,1500)
    for tick=1515,1575,15 do wave_dig.watch(wave,tick) end
    assert(wave.group.command.target==farther,'it does not turn on the turret it has not given up')
  end
  gun.valid,farther.valid=false,false
  -- While trees fall before the turret it stays with it. Then it has 200 ticks and two looks.
  wave,g,gun=under_fire(nil,at_gun)
  plant(12)
  local cut=0
  for tick=915,1500,15 do
    if tick%60==30 then fell() cut=cut+1 end
    wave_dig.watch(wave,tick)
  end
  assert(wave.group==g and not wave.breakin and cut>5,'it leaves a turret it clears its way to')
  local logged
  local log_event=require('campaign.wave_log').event
  require('campaign.wave_log').event=function(w,what,...) logged=logged or w==wave and what return log_event(w,what,...) end
  for tick=1515,2200,15 do wave_dig.watch(wave,tick) end
  require('campaign.wave_log').event=log_event
  assert(wave_dig.barred(wave) and wave.group.command.type==C.attack_area,'before trees that do not fall it stands')
  assert(logged=='barred','the wave log does not tell that an open way barred it')
  gun.valid=false
  plant(0)
  -- Each turret has its own two looks.
  wave,g,gun=under_fire(nil,at_gun)
  wave.breakin={goal={x=190,y=0},shut={},failed=0,open={[4711]=1}}
  for tick=915,1100,15 do wave_dig.watch(wave,tick) end
  assert(wave.breakin.open[gun.unit_number]==1 and not wave_dig.barred(wave),'the looks at one turret count for the next')
  gun.valid=false
  -- A barred one that stands before what it finds no way to leaves after 200 ticks under fire, whatever its units read
  -- as. Where nobody fires, or while it bites, it has the clocks of any fight; so has one that is not barred.
  for _,row in ipairs{{{},200},{{calm=true},nil},{{bites=true},1200},{{free=true},1200}} do
    local case,after=row[1],row[2]
    wave,g,gun=under_fire(nil,strike(185))
    wave.breakin={goal={x=185,y=0},shut={},failed=0,open={},barred=not case.free}
    wave.dug,wave_registry.state().dug=99999,nil
    wave_steps.advance(wave,1200)
    local given
    for tick=1215,2700,15 do
      if not wave_registry.state().records[wave.id] or wave.stale>0 or wave.aside then given=tick break end
      g=wave.group
      g.state,wave.hurt=G.moving,not case.calm and tick or nil
      if case.bites then wave.struck=tick end
      waves.poll(tick,{})
    end
    assert(after and given and given>=1200+after and given<=1260+after or not after and not given,
      'a front before no way '..tostring(next(case))..' leaves at '..tostring(given))
    gun.valid=false
  end
  -- It tore at the wall before the turret, and its way leads elsewhere: under fire it goes at the turret and does not get
  -- the same order again. While it still bites, on its way through a hole its base knows, or before a turret it gave
  -- up or attacks already, the order stands.
  for _,case in ipairs{{},{bites=true},{hole=true},{hole=true,inside=true},{breach=true},{through=true},{gave=true},{mine=true}} do
    wave,g,gun=under_fire(case.gave and function(gun) return {id=gun.unit_number,gave=true} end or nil,
      case.mine and at_gun or strike(150),case.mine and 170 or 180)
    wave.steps[1].through=case.through
    wave.way,wave.breach,wave.inside=case.hole and {position={x=180,y=30}} or nil,case.breach and {done={}} or nil,case.inside and {} or nil
    wave.torn,wave.torn_wall,wave.dug,g.state=905,905,900,G.attacking_distraction
    for tick=915,1200,15 do
      if case.bites then wave.struck=tick end
      if wave.group==g then wave_dig.watch(wave,tick) end
    end
    local name=next(case) or 'under fire'
    assert(wave.group~=g,name..': no order')
    local turned=wave.group.command.target==gun and #wave.steps==2
    assert(turned==(next(case)==nil or case.inside==true),name..': '..wave.group.command.type..', '..#wave.steps..' steps')
    assert(turned or #wave.steps==1,name..': its order is gone')
    gun.valid=false
  end
  raise_walls()
  print('PASS a wave under fire has something it can do, or goes')

  -- What failed belongs to the goal: behind another line it tries again, but not where it failed.
  wave,g=before_walls(180)
  wave.breakin={goal={x=0,y=0},shut={{x=180,y=0}},failed=2,open={},barred=true}
  assert(not wave_dig.barred(wave))
  fights(wave,315,375)
  local anew=digging(wave.group)
  assert(anew and math.abs(anew.position.y)>=8,'barred at one line it does not dig at the next, or where it failed')
  fights(wave,390,630)
  assert(wave.breakin.failed==1 and #wave.breakin.shut==2 and wave.breakin.goal.x==200,'the failures of the last goal count for this one')
  wave,g=before_walls(180)
  wave.breakin={goal={x=215,y=0},shut={},failed=2,open={},barred=true}
  fights(wave,315,375)
  assert(wave_dig.barred(wave) and not digging(wave.group),'16 tiles on it is another line')
  print('PASS a way that failed belongs to its goal')

  -- No way at all: with a turret in reach or after a way that failed it attacks the area at once, else at the
  -- second look.
  local find=require('field.dig').way
  for _,row in ipairs{{true,0,975},{false,1,975},{false,0,1175}} do
    wave,g,gun=under_fire(nil,row[1] and at_gun or strike(240),180)
    if not row[1] then gun.valid,base.book.defenses=false,{} end
    wave.breakin={goal=orders.goal(wave.steps[1]),shut={},failed=row[2],open={}}
    require('field.dig').way=function() end
    local barred_when
    for tick=915,1500,15 do
      wave_dig.watch(wave,tick)
      if wave_dig.barred(wave) then barred_when=tick break end
    end
    require('field.dig').way=find
    assert(barred_when and math.abs(barred_when-row[3])<=15,'without a way it is barred at '..tostring(barred_when)..', not at '..row[3])
    gun.valid=false
  end
  -- A march ends there and goes for what it has found.
  wave,g,gun=under_fire(nil,strike(240),180)
  gun.valid,base.book.defenses=false,{}
  wave.march,wave.breakin={turrets={}},{goal={x=240,y=0},shut={},failed=1,open={}}
  local ends=require('campaign.wave_completion').end_march
  local ended_march
  require('campaign.wave_completion').end_march=function(w,tick) ended_march=tick w.march=nil end
  require('field.dig').way=function() end
  for tick=915,1200,15 do if wave.march then wave_dig.watch(wave,tick) end end
  require('field.dig').way,require('campaign.wave_completion').end_march=find,ends
  assert(ended_march==975,'a march without a way ends at '..tostring(ended_march))
  print('PASS a wave without any way does not wait for one')

  -- Another wave has the slot: it looks in the next one, and the one that waited longest goes first.
  wave,g,gun=under_fire(nil,strike(185))
  wave.met,wave_registry.state().dug=900,915
  wave_dig.watch(wave,915)
  assert(wave.met and not wave.dug)
  wave_dig.watch(wave,930)
  assert(not wave.breakin and wave.group.command.target==gun,'it forgets in a taken slot that it stands')
  -- So does one whose turn another kind of work takes with a large factory.
  gun.valid=false
  wave_registry.remove(wave)
  wave,g,gun=under_fire(nil,strike(185))
  wave.met,wave_registry.state().dug=900,nil
  local work=require('campaign.work_phases')
  local claim=work.claim
  work.claim=function() return false end
  wave_dig.watch(wave,915)
  work.claim=claim
  wave_dig.watch(wave,930)
  assert(wave.group.command.target==gun,'it forgets with a lost turn that it stands')
  gun.valid=false
  wave.met=100
  wave_steps.advance(wave,930)
  wave_dig.watch(wave,945)
  assert(wave.met==100 and not wave.dug,'it stands for ever after its order changed')
  assert(table.concat(wave_dig.turns{[7]={dug=30},[3]={dug=60},[9]={},[5]={dug=30},[8]={}},' ')=='8 9 5 7 3','the turns of the waves')
  local asked_by={}
  local watch_wave=wave_dig.watch
  wave_dig.watch=function(w,tick) asked_by[#asked_by+1]=w.id return watch_wave(w,tick) end
  local later_one=wave_registry.register(mixed(170,0,4,0),base.id,300)
  later_one.phase,later_one.sent,later_one.steps='dispatched',true,{orders.strike_at(later_one,{x=185,y=0})}
  wave_steps.advance(later_one,930)
  wave.dug,later_one.dug=900,800
  waves.poll(960,{})
  wave_dig.watch=watch_wave
  assert(asked_by[1]==later_one.id and #asked_by==2,'the poll does not go by the oldest look')
  raise_walls()
  print('PASS every wave at a line gets its look')

  -- A barred wave that sees what it came for is turned round for good: the engine ends each attack on the area
  -- after 90 ticks, the wave goes for a building behind the wall, stands, and attacks the area again. The turns are one
  -- fight, which ends like that of a wave that sees nothing; a building that falls is headway.
  local function besieges(case)
    live={}
    raise_walls(185)
    local wave=striking(180)
    local mills={}
    for i=1,case.mills or 1 do
      local mill=f.entity('assembling-machine','assembling-machine-1',192,(i-1)*4,f.player)
      mill.prototype.is_building=true
      mills[i]=mill
      base.book.cards[i]={id=mill.unit_number,name=mill.name,kind=mill.type,position={x=192,y=(i-1)*4},seen=0,purpose_rank=3}
    end
    wave.target.card,wave.target.goal=base.book.cards[1],{x=192,y=0}
    wave.steps,wave.step={orders.strike_at(wave,{x=192,y=0})},1
    wave_steps.advance(wave,900)
    if case.unseen then for _,mill in ipairs(mills) do mill.position={x=2000,y=0} end end
    if case.barred then wave.breakin={goal={x=192,y=0},shut={},failed=2,open={},barred=true} end
    local last,since,areas,ended
    for tick=915,9000,15 do
      if not wave_registry.state().records[wave.id] or wave.phase=='home' then ended=tick break end
      game.tick=tick
      local group=wave.group
      if group.command~=last then
        last,since=group.command,tick
        if last.type==C.attack_area then areas=(areas or 0)+1 end
      end
      group.state=case.quiet and G.moving or G.attacking_target
      local serves=wave.steps[wave.step].serves
      assert(not (serves and serves.serves),'a turn or a way in serves another one, and its clocks start anew')
      local wall=last.type==C.attack and last.target.type=='wall' and last.target
      if wall or last.type==C.attack_area or case.bites then
        wave_watch.hit{cause=group.members[1],entity=wall or placed[1],final_damage_amount=5,final_health=95,tick=tick}
      end
      for i,at in pairs(case.falls or {}) do
        if tick==at then
          wave_watch.hit{cause=group.members[1],entity=mills[i],final_damage_amount=5,final_health=0,tick=tick}
          mills[i].valid=false
        end
      end
      if last.type==C.attack_area and tick-since>=90 then complete(group,tick) end
      waves.poll(tick,{difficulty='medium'})
    end
    for _,mill in ipairs(mills) do mill.valid=false end
    return ended,areas
  end
  for _,row in ipairs{
    {'before one building',{barred=true},2300},{'before six',{barred=true,mills=6},2330},{'barred on its way',{mills=3},2640},
    {'which looks for a way all the time',{barred=true,mills=3,quiet=true},2600},{'which bites',{barred=true,bites=true},2300},
    {'which sees nothing',{barred=true,unseen=true},1100},
    {'that razed one',{barred=true,mills=2,falls={2010}},3800,2010},{'that razes on',{barred=true,mills=4,falls={2010,3015,4020}},5800,4020}} do
    local ended,areas=besieges(row[2])
    assert(ended and ended<=row[3] and areas>=1 and (not row[4] or ended>=row[4]+1200),
      'a barred wave '..row[1]..' goes home at '..tostring(ended)..' after '..areas..' attacks on the area')
  end
  -- Only before the building it was turned to does a wave count as fighting that does not read so: not on its walk to
  -- the area, and not at a building it razes on its own order.
  for _,row in ipairs{{'raze',true,1},{'raze',false,0},{'strike',true,0}} do
    raise_walls()
    local wave=striking(180)
    local mill=f.entity('assembling-machine','assembling-machine-1',192,0,f.player)
    local origin=wave.steps[1]
    local step=orders.strike_at(wave,{x=192,y=0})
    if row[1]=='raze' then
      step={type='attack',target_id=mill.unit_number,name=mill.name,position={x=192,y=0},surface='nauvis',distraction='by_enemy',raze=true}
    end
    step.serves=row[2] and origin or nil
    wave.steps={step,orders.strike_at(wave,{x=260,y=0})}
    wave_steps.advance(wave,3000)
    wave.siege={step=row[2] and origin or step,from=1000,beyond=1000,last=2990,lows={}}
    wave.group.state=G.moving
    waves.poll(3015,{})
    assert(gave_up(wave)==row[3],row[1]..(row[2] and ' of a turn' or '')..': a wave that looks for a way gives up '..gave_up(wave)..' times')
    mill.valid=false
  end
  raise_walls()
  print('PASS the turns of a barred wave end like any fight without headway')

  -- At its next target a wave looks for a way in at once: the ticks between two looks do not run on from the last.
  do
    live={}
    raise_walls(185)
    local wave=striking(180)
    local mill=f.entity('assembling-machine','assembling-machine-1',200,20,f.player)
    mill.prototype.is_building=true
    prototypes.entity[mill.name]=mill.prototype
    base.book.cards,wave.target.card={{id=mill.unit_number,name=mill.name,kind=mill.type,position={x=200,y=20},seen=900,purpose_rank=3}},nil
    wave.step,wave.dug=#wave.steps+1,910
    wave_registry.state().looked=nil
    wave_steps.advance(wave,915)
    assert(wave.target.card and wave.target.card.id==mill.unit_number and not wave.dug,'at its next target it waits for as long as at the last before it looks for a way')
    mill.valid=false
    raise_walls()
  end
  print('PASS a wave looks for a way in at once at its next target')
end
