-- Focus fire, the plan default, the repair abort and the re-plan (spec
-- 5.2.14 points 4-7): a wave kills the seen turrets covering its way one by
-- one with per-entity attacks (distraction none), then strikes its
-- objective and goes on to what is left; it suppresses only when that pays, aborts
-- when repair outpaces its damage, and re-plans on a newly seen turret at
-- most once per 120 ticks, keeping its corridor.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
-- The default order is the subject: with the operation model off no question
-- holds a wave at its staging point (wave_questions_spec).
storage.fed_link.roles.operation='off'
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
prototypes.mod_data={['fed-turret-priors']=f.priors}

local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
-- The bullet magazine: 5 physical per shot, the gun turret's prior.
local function turret_prototype(name,health,cooldown,own)
  prototypes.entity[name]={name=name,type='ammo-turret',get_max_health=function() return health end,
    attack_parameters={cooldown=cooldown,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}
  f.loads(name,cooldown,own)
end
turret_prototype('gun-turret',480,6)
turret_prototype('light-turret',240,6)
turret_prototype('frail-turret',120,6)
-- A turret no wave of this spec survives: 400 per shot every 6 ticks.
turret_prototype('heavy-turret',480,6,400)
turret_prototype('fort-turret',5000,6,400)

-- The turrets standing in this world, by unit number.
local live={}
f.placed=function() return live end

local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_watch=require('campaign.wave_watch')
local wave_completion=require('campaign.wave_completion')
local roster=require('campaign.wave_roster')
-- The first event of the kind in the wave's row of the support report's log.
local function happened(wave,what)
  for _,row in ipairs(require('campaign.wave_log').rows().waves) do
    if row.id==wave.id then
      for _,event in ipairs(row.events or {}) do
        if event.what==what then return event end
      end
    end
  end
end
local order=require('campaign.target_order')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
local weapons=require('compat.weapons')
local orders=require('campaign.wave_orders')
local deadlines=require('field.deadlines')
local work=require('campaign.work_phases')
local trail=require('field.trail')
local turret_cover=require('field.turret_cover')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- A member bites 60 physical every 30 ticks (120 per second) and has 300
-- health.
local function units(x,y,count)
  local list={}
  for i=1,count do
    local u=f.entity('unit','small-biter',x,y,f.enemy)
    u.health,u.commandable=300,{}
    u.prototype.speed=.25
    u.prototype.attack_parameters={cooldown=30,range=1,damage_modifier=1,ammo_type={action=damage(60,'physical')}}
    list[i]=u
  end
  return list
end
local next_group=900
local function vanilla(x,y,count)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=units(x,y,count),log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.destroy=function()
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
  end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    if old then
      for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
    end
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
  end
  for _,u in ipairs(g.members) do u.commandable.parent_group=g end
  return g
end
local function move(g,p)
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
end
-- The group is adopted and sets out at once (mass: wave_cycle_spec).
local function gathered(g,tick) return f.sets_out(waves,g,tick) end
-- Returns the group the wave goes on in: a new one after the first failure of an order.
local function complete(g,tick,result,homeless)
  local wave,before=roster.wave(g.unique_id),#g.log
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[result or 'success'],tick=tick}
  -- Binding rule: one next order in the same event. A wave without a home ends instead.
  if wave and wave.group~=g then g,before=wave.group,0 end
  assert(g.valid and #g.log==before+1 and g.command or homeless and not g.valid,'a completion did not give exactly one order')
  return g
end
-- A member's hit on the turret, which loses no health to it here.
local function bite(g,id,amount,tick)
  wave_watch.hit{cause=g.members[1],entity=live[id],final_damage_amount=amount,final_health=live[id].health,tick=tick}
end
local function arrive(g,tick)
  local c=g.command
  if c.type==defines.command.compound then c=c.commands[#c.commands] end
  if c.destination then move(g,c.destination) end
  complete(g,tick)
end
local function card(id,x,y,rank,name)
  return {id=id,name=name or 'assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=0,purpose_rank=rank}
end
-- A seen turret: a book sighting, standing in the world unless dead.
local function turret(id,name,x,y,health)
  live[id]={unit_number=id,name=name,type='ammo-turret',valid=true,position={x=x,y=y},health=health or 480,
    prototype=prototypes.entity[name]}
  return {id=id,name=name,type='ammo-turret',position={x=x,y=y},reach=18,seen=0}
end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points,base.book.breaches=cards,defenses or {},{},nil,nil
  base.book.repair,base.book.fire=nil,nil
end
local function reset()
  wave_steps.dissolve_all('disabled')
  f.awaited(12)
  live={}
end
local function finite(value,path,seen)
  seen=seen or {}
  if type(value)=='number' then
    assert(value==value and value~=math.huge and value~=-math.huge,'a non-finite number at '..path)
  elseif type(value)=='table' and not seen[value] then
    seen[value]=true
    for k,v in pairs(value) do finite(v,path..'.'..tostring(k),seen) end
  end
end
-- The plan options of the wave by kind, the default, and how many there are.
local function plans(wave,tick)
  local options,default=order.options(s,wave,tick)
  local out={}
  for _,o in ipairs(options) do out[o.kind]=o end
  return out,default,#options
end

-- The outpost of case 1: the objective (rank 3) at 200,0 and the other cards
-- around it, whose sectors cost the base heavy losses, so the wave
-- aims at the objective. Three turrets cover the objective: a light turret
-- (240 health), the first on the way, and two gun turrets.
local function outpost()
  book({card(50,200,0,3),card(53,230,0,5),card(54,240,4,5),card(52,200,40,5),card(51,160,0,5),card(55,180,-50,2),
    card(56,212,5,1),card(57,300,0,5),card(58,160,-40,1)},
    {turret(30,'light-turret',186,-12,240),turret(20,'gun-turret',188,10),turret(10,'gun-turret',215,8)})
  local own=contacts.sector({x=200,y=0})
  for _,c in ipairs(base.book.cards) do
    local sector=contacts.sector(c.position)
    if sector~=own then base.book.deaths[sector]={count=20,tick=0,by_type={}} end
  end
end

-- Point 5 and point 7: the suppress option kills the set one by one in
-- focus order (from the staging point the one it has killed first, then
-- on from there) with per-entity attacks, distraction none,
-- then strikes the objective (attack_area, radius 16, by_enemy). It is the
-- default: the highest destroyed value, then what costs the wave less, then
-- menu order.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.phase=='holding' and wave.plan=='suppress','the default plan is not the suppression: '..tostring(wave.plan))
  f.awaited()
  local options,default,n=plans(wave,300)
  local suppress,direct=options.suppress,options.direct
  assert(n==2 and suppress and direct and default==suppress,'the options are not suppress and direct with suppress as the default')
  assert(table.concat(suppress.estimate.focus,',')=='30,20,10','the focus order is '..table.concat(suppress.estimate.focus,','))
  assert(suppress.band=='high' and suppress.destroyed_value==6 and direct.destroyed_value==6,'the objective is not worth 6')
  -- The direct strike lets every turret of the set fire until the last dies.
  assert(direct.estimate.damage_taken>suppress.estimate.damage_taken,'an unfocused strike took no more fire')
  local steps=orders.plan_steps(wave,suppress)
  assert(steps[1].type=='go_to' and steps[1].destination.x==wave.corridor.staging.x and steps[1].distraction=='none'
    and steps[1].radius==8,'the plan does not start at the corridor staging point')
  for i,id in ipairs{30,20,10} do
    local step=steps[1+i]
    assert(step.type=='attack' and step.target_id==id and step.distraction=='none','focus step '..i..' is wrong')
  end
  local strike=steps[5]
  assert(strike.type=='attack_area' and strike.destination.x==200 and strike.radius==16 and strike.distraction=='by_enemy')
  -- What comes after the objective the wave decides when it is there.
  assert(#steps==5,'the plan goes on after its objective')
  finite(wave.corridor,'corridor')
  finite(options,'options')
end
print('PASS the suppression kills the covering turrets one by one, then strikes the objective')

-- The default takes a medium win chance too: under the turrets' observed
-- fire of 120 per second the suppression wins half the wave (medium), and
-- it stays the default over the peripheral strikes the base could make.
do
  reset()
  outpost()
  base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=120,tick=0}}
  local wave=gathered(vanilla(5,0,10),0)
  local options,default=plans(wave,100)
  assert(options.suppress.band=='medium' and default==options.suppress,'a medium win chance is not the default: '..default.kind)
end
print('PASS a medium win chance is enough for the default')

-- Point 5: each turret of the set dies in turn. The attack on a turret is
-- the per-entity command on it; its death gives the next attack from the
-- completion (success, or a failure once it no longer stands, without a
-- retry), or from the poll within 15 ticks; a turret already gone is
-- skipped.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  assert(wave.phase=='dispatched' and g.command.type==defines.command.go_to_location)
  arrive(g,3700)
  assert(g.command.type==defines.command.attack and g.command.target==live[30]
    and g.command.distraction==defines.distraction.none,'the first focus step is not the attack on the light turret')
  assert(wave.focus and wave.focus.id==30)
  live[30].valid=false
  complete(g,3800)
  assert(g.command.type==defines.command.attack and g.command.target==live[20],'the next turret was not attacked')
  live[20].valid=false
  complete(g,3900,'fail')
  assert(g.command.type==defines.command.attack and g.command.target==live[10] and wave.retry==nil,
    'a failed attack on a dead turret was retried')
  live[10].valid=false
  local before=#g.log
  waves.poll(3915,{})
  assert(#g.log==before+1 and g.command.type==defines.command.attack_area and g.command.destination.x==200
    and wave.focus==nil,'the poll did not give the strike after the last turret died')
  -- A plan whose first turret is gone when its turn comes skips it.
  reset()
  outpost()
  local h=vanilla(5,0,10)
  local other=gathered(h,0)
  arrive(h,300)
  complete(h,3600)
  live[30]=nil
  arrive(h,3700)
  assert(h.command.type==defines.command.attack and h.command.target==live[20] and other.focus.id==20,
    'a gone turret was not skipped')
end
print('PASS each covering turret dies in turn, from the completion or the poll')

-- Repair abort: a focused turret whose health has not fallen over 300 ticks
-- in which members hit it ends the attack on it: the wave files the repair rate it
-- saw (the damage done plus the health regained, per second) and takes its next step
-- (ruling WS-1: it does not turn back). The 300 ticks start with the first hit on the turret: in the engine a group that
-- attacks a turret behind a wall attacks its target from the moment it sees it
-- and while it tears the wall down. A fall, or more than 200 ticks without a
-- hit, starts them again. The group's state does not: one that attacks its
-- target reads finished and moving for 2 ticks of every 30.
do
  reset()
  outpost()
  live[30].health=200
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  g.state=defines.group_state.attacking_target
  -- A wall stands before the turret: what the members hit is another entity.
  for tick=3715,4075,30 do
    wave_watch.hit{cause=g.members[1],entity={unit_number=999},final_damage_amount=9,final_health=1,tick=tick}
    waves.poll(tick,{})
  end
  assert(wave.phase=='dispatched' and wave.focus,'the wave gave up on a turret it had not hit')
  bite(g,30,50,4080)
  waves.poll(4090,{})
  live[30].health=190
  bite(g,30,50,4200)
  waves.poll(4210,{})
  bite(g,30,50,4380)
  waves.poll(4390,{})
  assert(wave.phase=='dispatched' and wave.focus,'the wave aborted while the turret lost health')
  waves.poll(4581,{})
  bite(g,30,50,4582)
  waves.poll(4590,{})
  assert(wave.phase=='dispatched','more than 200 ticks without a hit did not start the 300 ticks again')
  live[30].health=220
  local from=wave.step
  for tick=4605,4875,30 do
    g.state=defines.group_state.finished
    if tick%180==105 then bite(g,30,35,tick) end
    waves.poll(tick,{})
    g.state=defines.group_state.attacking_target
    waves.poll(tick+15-(tick==4875 and 1 or 0),{})
  end
  assert(wave.phase=='dispatched','the wave aborted before its 300 ticks')
  waves.poll(4890,{})
  assert(wave.phase=='dispatched' and wave.step==from+1 and wave.focus.id==20 and g.command.target==live[20],
    'a repaired turret did not end the attack on it')
  local filed=notes.of(wave).repair['light-turret']
  -- 70 damage done and 30 health regained over 300 ticks; what was done
  -- before they started again does not count.
  assert(filed and math.abs(filed.rate-20)<1e-9 and filed.tick==4890,'the repair rate was not filed: '..tostring(filed and filed.rate))
end
print('PASS a turret repaired faster than it falls is left standing and files the repair rate')

-- T20-F c1: a wave plans with the units it has. Six members are too weak for
-- the outpost under 120 observed fire per second; with the six of the wave
-- that merges into them, the suppression wins, although the host planned for
-- the same turrets before. The halves of a split plan with their own size.
do
  reset()
  outpost()
  base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=120,tick=0}}
  local g,h=vanilla(5,0,6),vanilla(5,0,6)
  local wave=gathered(g,0)
  gathered(h,10)
  arrive(g,300)
  assert(wave.phase=='holding' and wave.merging and order.corridors(s,wave,300)[1].estimate.band=='low',
    'six members do not wait to merge: '..tostring(wave.plan))
  -- The host goes with the merge, the donor's group is unlinked.
  move(h,h.command.destination)
  h.command,game.tick=nil,400
  waves.on_command_completed{unit_number=h.unique_id,result=defines.behavior_result.success,tick=400}
  assert(not h.valid and wave.slots==12 and wave.phase=='dispatched' and wave.plan=='suppress',
    'the merged wave planned with its size before the merge: '..tostring(wave.plan))
  assert(wave.corridor.estimate.ttk[30]==10 and wave.corridor.estimate.band~='low')
  reset()
  turret_prototype('bunker-turret',240000,6)
  book({card(50,200,0,3)},{turret(31,'bunker-turret',190,0,240000)})
  local big=vanilla(5,0,160)
  local whole=gathered(big,0)
  arrive(big,300)
  assert(whole.slots==80 and whole.phase=='dispatched','the wave did not split')
  -- 160 members deal 19,200 per second, 80 half of it.
  assert(whole.corridor.estimate.ttk[31]==750 and order.corridors(s,whole,310)[1].estimate.ttk[31]==1500,
    'half a split plans with the size of the whole')
end
print('PASS a merge and a split make the wave plan again with the units it has')

-- The scans of this spec: each wave reports the sightings given for it once,
-- as new to its notes.
local sightings={}
notes.observe=function(_,wave,tick)
  if not notes.observer(wave) then return {} end
  local new=sightings[wave.id] or {}
  sightings[wave.id]=nil
  local own=notes.of(wave)
  own.scanned=tick
  for _,d in ipairs(new) do own.defenses[#own.defenses+1]=d end
  return new
end
-- The wave's steps from the current one on, as "attack 40" or
-- "attack_area 200,0".
local function ahead(wave)
  local out={}
  for i=wave.step,#wave.steps do
    local step=wave.steps[i]
    local p=step.destination
    out[#out+1]=step.type..(step.target_id and ' '..step.target_id or p and string.format(' %.0f,%.0f',p.x,p.y) or '')
  end
  return table.concat(out,'; ')
end

-- Point 6: a turret a member newly sees re-plans a wave on a focus plan at
-- once, then at most once per 120 ticks; the wave keeps its corridor and
-- only its focus steps change.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  local corridor=wave.corridor
  sightings[wave.id]={turret(40,'light-turret',196,-14,240)}
  local before=#g.log
  waves.poll(3715,{})
  local focus={}
  for i=wave.step,#wave.steps do
    if wave.steps[i].type=='attack' then focus[#focus+1]=wave.steps[i].target_id end
  end
  assert(table.concat(focus,',')=='30,40,20,10','the re-plan focus is '..table.concat(focus,','))
  assert(wave.corridor.kind==corridor.kind and wave.corridor.path==corridor.path and #wave.corridor.set==4,
    'the suppressing wave changed its corridor')
  assert(#g.log==before and g.command.target==live[30],'the re-plan gave the running attack again')
  local replan=happened(wave,'replan')
  assert(replan and replan.tick==3715 and replan.n==#focus+1,'the re-plan is not in the wave log')
  sightings[wave.id]={turret(41,'light-turret',196,14,240)}
  waves.poll(3730,{})
  for i=wave.step,#wave.steps do assert(wave.steps[i].target_id~=41,'a second re-plan came within 120 ticks') end
  waves.poll(3834,{})
  for i=wave.step,#wave.steps do assert(wave.steps[i].target_id~=41,'a second re-plan came within 120 ticks') end
  waves.poll(3835,{})
  local found=false
  for i=wave.step,#wave.steps do found=found or wave.steps[i].target_id==41 end
  assert(found,'the second new turret did not re-plan after 120 ticks')
  finite(wave.corridor,'corridor')
end
print('PASS a newly seen turret re-plans the focus at most once per 120 ticks on the same corridor')

-- A re-plan whose first target is the running one leaves the attack and its
-- 300-tick repair window alone, so turrets coming into sight one after
-- another never defer the repair abort; a new turret that comes first in
-- the focus order is attacked at once.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  g.state=defines.group_state.attacking_target
  bite(g,30,50,3710)
  waves.poll(3715,{})
  local before,focus=#g.log,wave.focus
  for i,tick in ipairs{3835,3955} do
    bite(g,30,50,tick)
    sightings[wave.id]={turret(40+i,'gun-turret',196,-14*i+21)}
    waves.poll(tick,{})
    assert(ahead(wave):find('attack '..40+i,1,true),'the re-plan did not add turret '..40+i)
  end
  assert(#g.log==before and wave.focus==focus,'a re-plan started the running attack again')
  waves.poll(4015,{})
  assert(wave.focus~=focus and notes.of(wave).repair[next(notes.of(wave).repair)].tick==4015,'turrets coming into sight deferred the repair abort')
  reset()
  outpost()
  g=vanilla(5,0,10)
  wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  before=#g.log
  sightings[wave.id]={turret(40,'frail-turret',180,-6,120)}
  waves.poll(3715,{})
  assert(#g.log==before+1 and g.command.target==live[40] and wave.focus.id==40,'a new first target was not attacked at once')
end
print('PASS a re-plan keeps the running attack while its first target is unchanged')

-- Point 6 on the direct plan: an outpost no seen turret covers. The one
-- known gun (175,13) covers the straight way from the staging point (147,0)
-- but not the left flank (173.5,-45.9), so the wave strikes directly along
-- the flank, one compound order. A turret its members then see covering the
-- objective turns the order into focus fire: on the way to the flank the
-- wave walks on to it first, past it the wave attacks the turret at once. Without a way
-- round, which would be as free as the flank.
local route=require('field.route')
local find=route.find
route.find=function() end
local function open_outpost(count)
  reset()
  book({card(50,200,0,3)},{turret(10,'gun-turret',175,13)})
  local g=vanilla(5,0,count)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.plan=='direct' and wave.corridor.kind=='left' and #wave.corridor.set==0,'the outpost is not struck along the open flank')
  return g,wave
end
do
  local g,wave=open_outpost(12)
  assert(wave.phase=='dispatched' and g.command.type==defines.command.compound)
  move(g,{x=160,y=-23})
  -- A new turret that does not cover the corridor changes nothing.
  local before=#g.log
  sightings[wave.id]={turret(39,'light-turret',100,-60,240)}
  waves.poll(400,{})
  assert(#g.log==before and ahead(wave)=='compound','a turret off the corridor changed the strike: '..ahead(wave))
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(600,{})
  assert(#g.log==before+1 and g.command.type==defines.command.go_to_location
    and g.command.distraction==defines.distraction.none,'a new turret on the corridor did not re-plan the direct strike')
  assert(ahead(wave)=='go_to 174,-46; attack 40; attack_area 200,0','the re-plan is '..ahead(wave))
  -- A second new turret on the way to the flank keeps that walk, and dies first as the
  -- nearer one to it.
  sightings[wave.id]={turret(41,'gun-turret',200,-12)}
  waves.poll(720,{})
  assert(#g.log==before+1 and ahead(wave)=='go_to 174,-46; attack 41; attack 40; attack_area 200,0','the second re-plan is '..ahead(wave))
  arrive(g,800)
  assert(g.command.type==defines.command.attack and g.command.target==live[41] and wave.focus.id==41)
  -- Past the flank the wave does not walk back to it.
  g,wave=open_outpost(12)
  move(g,{x=187,y=-23})
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(g.command.type==defines.command.attack and g.command.target==live[40] and ahead(wave)=='attack 40; attack_area 200,0',
    'past its staging point the wave does not attack the turret at once: '..ahead(wave))
  -- A wave still holding keeps its hold and goes with the new steps.
  g,wave=open_outpost(10)
  before=#g.log
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(wave.phase=='holding' and #g.log==before and ahead(wave)=='stop; go_to 174,-46; attack 40; attack_area 200,0',
    'the holding wave did not re-plan its strike: '..ahead(wave))
end
print('PASS a newly seen turret turns a direct strike into focus fire')

-- The first wave against an outpost of which its base knows no turret: it
-- strikes directly, and the turrets its members then see covering the
-- objective die one by one, the shortest time to kill first, before it.
do
  reset()
  book({card(50,200,0,3)},{})
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.plan=='direct' and wave.phase=='dispatched' and g.command.type==defines.command.compound)
  sightings[wave.id]={turret(20,'gun-turret',205,10),turret(30,'light-turret',195,-10,240)}
  waves.poll(315,{})
  assert(g.command.type==defines.command.attack and g.command.target==live[30]
    and g.command.distraction==defines.distraction.none and ahead(wave)=='attack 30; attack 20; attack_area 200,0',
    'the first wave at an outpost does not focus the turrets it meets: '..ahead(wave))
end
print('PASS the first wave at an unscouted outpost kills the turrets it meets one by one')

-- The two halves of a split start from one corridor, as a wave and its plan
-- cache do; a re-plan changes only the corridor of the wave that saw the
-- turret.
do
  local _,wave=open_outpost(160)
  local second
  for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do
    if id~=wave.id then second=wave_registry.state().records[id] end
  end
  local shared=wave.corridor
  assert(second and second.corridor==shared,'the halves do not start from one corridor')
  local estimate=shared.estimate
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(#wave.corridor.set==1 and wave.corridor.staging.x==shared.staging.x
    and wave.corridor.cost==wave.corridor.estimate.time_under_fire,'the wave did not re-plan on its corridor')
  assert(#second.corridor.set==0 and second.corridor.estimate==estimate and ahead(second)=='stop; compound',
    'the re-plan rewrote the other half\'s corridor')
  local _,single=open_outpost(12)
  local cached=single.planned.corridors[1]
  assert(cached==single.corridor,'the wave does not start from the planned corridor')
  estimate=cached.estimate
  sightings[single.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(#single.corridor.set==1 and #cached.set==0 and cached.estimate==estimate,'the re-plan rewrote the planned corridor')
end
print('PASS a re-plan leaves the plan cache and the other half of a split as they are')

-- Only a standing turret new to the corridor's set re-plans. A turret the
-- plan already counts, first seen by the wave's own eyes, leaves the focus
-- as it runs, also when it is now the weakest; a turret gone by the time of
-- the re-plan leaves the strike as it is.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  move(g,{x=195,y=0})
  live[20].health=100
  local before,steps=#g.log,ahead(wave)
  sightings[wave.id]={base.book.defenses[2]}
  waves.poll(3715,{})
  assert(#g.log==before and ahead(wave)==steps,'a turret the plan counts changed the focus: '..ahead(wave))
  g,wave=open_outpost(12)
  before=#g.log
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  live[40]=nil
  waves.poll(400,{})
  assert(#g.log==before and ahead(wave)=='compound','a turret already gone re-planned the strike: '..ahead(wave))
end
print('PASS only a standing turret new to the corridor re-plans the wave')

-- Point 6 on a breach option without a set: the re-plan replaces its one
-- compound order, so the new turret dies before the gap and the objective.
do
  reset()
  book({card(91,200,0,3)},{})
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  orders.hold(wave,orders.take(wave,plans(wave,300).breach))
  complete(g,3600)
  assert(wave.plan=='breach' and g.command.type==defines.command.compound)
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(3615,{})
  -- It stands 40 tiles before its target and not yet at the gap.
  assert(g.command.type==defines.command.go_to_location and ahead(wave)=='go_to 169,56; attack 40; attack_area 180,60; attack_area 200,0',
    'the re-planned breach is '..ahead(wave))
end
print('PASS a newly seen turret re-plans a breach whose corridor had no set')

-- The default without a medium or high win chance: wait and merge while
-- another wave of the base walks to the same staging point and the hold
-- deadline is ahead; the waiting wave holds even at its target size. At the
-- deadline it takes the default again, which no longer offers the merge.
do
  reset()
  -- The objective lies under a turret no wave survives; a second card of
  -- the base lies far off its reach, in a sector of heavy losses, so the
  -- wave targets the covered card first.
  local peripheral=card(70,0,300,1,'radar')
  book({card(60,200,0,3),peripheral},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(peripheral.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local h=vanilla(5,0,3)
  local other=gathered(h,10)
  assert(other.phase=='staging' and other.target.card.id==60)
  arrive(g,300)
  local options,default=plans(wave,300)
  assert(default==options.merge and #orders.plan_steps(wave,default)==0,'the default is not to wait and merge: '..default.kind)
  for _,o in pairs(options) do
    assert(o.kind=='merge' or o.band=='low','an option of '..o.kind..' is not low')
  end
  assert(wave.phase=='holding' and wave.merging,'the wave at its target size did not hold to merge')
  waves.decide(1200,{difficulty='medium'})
  assert(wave.phase=='holding','the wave waiting to merge went at its target size')
  -- At the deadline the wave goes with the peripheral strike: the far card
  -- no seen turret covers.
  complete(g,3600)
  assert(wave.phase=='dispatched' and not wave.merging and wave.plan=='peripheral' and wave.target.card.id==70,
    'the wave did not strike the peripheral target at its deadline: '..tostring(wave.plan))
  local last=wave.steps[#wave.steps]
  assert(last.type=='attack_area' and last.destination.y==300 and last.radius==16,'the strike does not end at the peripheral card')
end
print('PASS without a winnable option the wave waits to merge while allowed, then strikes the peripheral target')

-- The operation model launches a wave (5.2.4 go, 5.2.9) whose plan waits to
-- merge: it holds while its reply may come, and the go answer sends it now
-- at the sector chosen, not at a peripheral target (ruling T37-6). An answer
-- for the outpost brings it there, and it goes as it arrives: the base learned by then of
-- turrets here that weigh more than its losses there.
for _,turned in ipairs{false,true} do
  reset()
  storage.fed_link.roles.operation='ready'
  local far=card(70,0,300,1,'radar')
  book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  gathered(vanilla(5,0,3),10)
  -- What the base learns while they walk.
  if turned then
    for i=1,10 do table.insert(base.book.defenses,turret(61+i,'heavy-turret',190,i)) end
  end
  arrive(g,300)
  local p=assert(storage.fed_link.pending['operation:wave:'..wave.id],'the wave that waits to merge was not asked')
  complete(g,330)
  assert(wave.phase=='holding' and wave.merging,'the wave did not wait for its reply')
  require('inference.map_session').receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',role='operation',
    group='wave:'..wave.id,request=p.request,generation=1,tick=p.tick,expires=p.expires,
    option='wave:'..wave.id..':'..(turned and 'outpost:70' or 'go:'..contacts.sector{x=200,y=0})},source_port=10,player_index=1,tick=340}
  complete(g,360)
  if turned then
    assert(wave.phase=='staging' and wave.target.card.id==70,'the wave that waits to merge did not turn: '..wave.phase)
    arrive(g,600)
  end
  assert(wave.phase=='dispatched' and not wave.merging and wave.target.card.id==(turned and 70 or 60)
    and wave.plan==(turned and 'direct' or 'suppress'),
    'the go answer did not send the wave that waits to merge: '..wave.phase..' '..tostring(wave.plan))
  storage.fed_link.roles.operation='off'
end
print('PASS a go answer sends a wave whose plan waits to merge')

-- The peripheral strike as the menu's default when no wave comes: offered
-- as its own option, labelled with its target and estimate.
do
  reset()
  local peripheral=card(70,0,300,1,'radar')
  book({card(60,200,0,3),peripheral},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(peripheral.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local options,default,n=plans(wave,100)
  local strike=options.peripheral
  assert(strike and default==strike and n<=4,'the peripheral strike is not the default')
  assert(strike.target.card==peripheral and strike.destroyed_value==2 and strike.band=='high','the strike is not at the radar')
  -- A wave at its target size takes it as it reaches its staging point.
  arrive(g,300)
  assert(wave.phase=='dispatched' and wave.plan=='peripheral' and wave.target.card.id==70,'the wave did not take the strike')
  -- With no other target either, the default is the option with the best
  -- win chance: the wave still attacks. Under 175 per second of observed
  -- fire the suppression keeps a tenth of the wave, the unfocused strike
  -- none.
  reset()
  f.awaited()
  book({card(50,200,0,3)},
    {turret(30,'light-turret',190,-12,240),turret(20,'gun-turret',215,8),turret(10,'gun-turret',188,10)})
  base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=175,tick=0}}
  local lone=gathered(vanilla(5,0,10),0)
  options,default,n=plans(lone,100)
  local suppress,direct=options.suppress,options.direct
  assert(n==2 and suppress.band=='low' and direct.band=='low' and suppress.estimate.win>direct.estimate.win)
  assert(default==suppress,'a wave with no winnable option did not take its best chance')
end
print('PASS the peripheral strike is the default when no option wins and no wave comes')

-- A wave that holds on a peripheral strike stages again for the target it came
-- for (ruling N-3). Without another staging point it goes with the strike.
for _,ground in ipairs{true,false} do
  reset()
  local far=card(70,0,300,1,'radar')
  book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,8)
  local wave=gathered(g,0)
  f.awaited()
  -- It waits for the answer to its question.
  storage.fed_link.roles.operation='ready'
  arrive(g,300)
  storage.fed_link.roles.operation='off'
  local from=wave.staging
  assert(wave.phase=='holding' and wave.plan=='peripheral' and wave.target.card.id==70,'the wave does not hold on the strike')
  base.book.defenses[2]=turret(62,'gun-turret',from.x,from.y+10)
  local find=f.map.find_non_colliding_position
  if not ground then f.map.find_non_colliding_position=function() end end
  waves.decide(360,{difficulty='medium'})
  f.map.find_non_colliding_position=find
  if ground then
    local p,off=wave.staging,math.huge
    for _,t in ipairs(base.book.defenses) do off=math.min(off,math.sqrt((p.x-t.position.x)^2+(p.y-t.position.y)^2)-t.reach) end
    assert(wave.phase=='staging' and wave.target.card.id==60 and (p.x~=from.x or p.y~=from.y) and off>=12 and wave.restaged==1,
      'the wave does not stage again for the target it came for: '..wave.target.card.id)
  else
    assert(wave.phase=='dispatched' and wave.target.card.id==70,'the wave did not go with the strike')
  end
end
print('PASS a wave on a peripheral strike stages again for its own target')

-- The peripheral target (point 4): of at most three other candidates, the
-- first whose objective no seen turret covers, before one the wave would
-- only beat; with no uncovered one, the first it beats with at least a
-- medium chance. The cards' sectors hold losses that order them after the
-- wave's own target.
do
  local function losses(c,n) base.book.deaths[contacts.sector(c.position)]={count=n,tick=0,by_type={}} end
  local function peripheral(cards,defenses,counts)
    reset()
    book(cards,defenses)
    for i,c in ipairs(cards) do
      if counts[i] then losses(c,counts[i]) end
    end
    local wave=gathered(vanilla(5,0,12),0)
    assert(wave.target.card.id==cards[1].id,'the wave does not aim at the covered target')
    local _,default=order.options(s,wave,100)
    return default.kind=='peripheral' and default.target.card.id
  end
  local own,guarded,open=card(60,200,0,3),card(71,0,-300,1,'radar'),card(72,0,300,1,'radar')
  -- A card under a gun the wave beats comes first, the uncovered card after
  -- it: the uncovered one is taken.
  assert(peripheral({own,guarded,open},{turret(61,'heavy-turret',190,0),turret(62,'gun-turret',0,-290)},{nil,8,20})==72,
    'the uncovered card was not the peripheral target')
  -- Without the uncovered card, the beaten one.
  assert(peripheral({own,guarded},{turret(61,'heavy-turret',190,0),turret(62,'gun-turret',0,-290)},{nil,8})==71,
    'a card under a beatable turret was not the peripheral target')
  -- Three other candidates are tried, the wave's own target not among them:
  -- two under turrets no wave survives, then the uncovered card.
  local hidden=card(73,-300,0,1,'radar')
  assert(peripheral({own,guarded,hidden,open},{turret(61,'heavy-turret',190,0),turret(62,'heavy-turret',0,-290),
    turret(63,'heavy-turret',-290,0)},{nil,4,8,20})==72,'the third other candidate was not tried')
end
print('PASS the peripheral strike takes an uncovered card first, else one the wave beats, of three others')

-- The default is the highest destroyed value among the options with a
-- medium or high win chance: a line of heavy turrets covers the approach,
-- and on the corridor through the filed gap the wave is under the fire of the
-- one turret that covers the objective for a shorter time: killed first, then the gap, then the
-- objective.
do
  reset()
  local line={}
  for i,y in ipairs{-60,-40,-20,0} do line[i]=turret(80+i,'heavy-turret',180,y) end
  book({card(90,200,0,3)},line)
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
  local g=vanilla(5,0,40)
  local wave=gathered(g,0)
  local options,default=plans(wave,100)
  local breach=options.breach
  assert(options.suppress.band=='low' and options.direct.band=='low')
  assert(breach and default==breach and breach.corridor.section=='180,60' and breach.band~='low' and breach.destroyed_value==6,
    'the winnable breach is not the default: '..default.kind)
  local steps=orders.plan_steps(wave,breach)
  assert(steps[1].type=='go_to' and steps[2].type=='attack' and steps[2].target_id==84
    and steps[3].type=='attack_area' and steps[3].destination.y==60 and steps[4].destination.x==200,
    'the breach does not kill its turret, pass the gap, then strike')
end
print('PASS the default is the highest destroyed value with at least a medium win chance')

-- At the same value the way that costs the wave less goes first: the higher win chance, then
-- fewer slots lost in traps, then less damage, whatever the time under fire, then less time.
do
  reset()
  book({card(90,200,0,3)},{})
  local wave=gathered(vanilla(5,0,12),0)
  local corridors=order.corridors
  local function chosen(approach,weak)
    order.corridors=function()
      return {{kind='direct',set={},estimate=approach},{kind='weak',set={},section='180,60',estimate=weak}}
    end
    local _,default=order.options(s,wave,100)
    order.corridors=corridors
    return default.kind
  end
  local function way(win,damage,time,value,lost)
    return {win=win,band=win>=.6 and 'high' or 'medium',prior_known=true,trapped=lost or 0,damage_taken=damage,
      time_under_fire=time,destroyed_value=value or 6}
  end
  assert(chosen(way(.5,10,60),way(.9,90,900))=='breach','the medium chance on the approach went first')
  assert(chosen(way(.9,90,900),way(.5,10,60))=='direct','the medium chance through the gap went first')
  assert(chosen(way(.9,90,60),way(.9,10,900))=='breach' and chosen(way(.9,10,900),way(.9,90,60))=='direct',
    'at the same chance the way with more damage went first')
  assert(chosen(way(.9,10,900),way(.9,10,60))=='breach' and chosen(way(.5,10,60),way(.5,10,900))=='direct',
    'at the same damage the longer time under fire went first')
  assert(chosen(way(.9,10,60,6,3),way(.9,90,900))=='breach','the way with more slots lost in traps went first')
  assert(chosen(way(.5,10,60,8),way(.9,10,900))=='direct','the lower value went first')
end
print('PASS at the same value the way that costs the wave less goes first')

-- A corridor through a filed weak point that no seen turret covers is one
-- compound order through the weak point to the goal (5.2.5), then the
-- razing.
do
  reset()
  book({card(91,200,0,3)},{})
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
  local wave=gathered(vanilla(5,0,12),0)
  local options=plans(wave,100)
  local breach=options.breach
  assert(breach and #breach.corridor.set==0,'the open corridor through the gap is not offered')
  assert(not options.suppress,'an approach no turret covers offers a suppression')
  local steps=orders.plan_steps(wave,breach)
  local c=steps[1]
  assert(#steps==1 and c.type=='compound' and c.commands[1].type=='go_to' and c.commands[2].type=='attack_area'
    and c.commands[2].destination.y==60 and c.commands[3].destination.x==200,
    'the open breach is not one compound order through the weak point')
end
print('PASS an open corridor through a filed weak point is one compound order')

-- T37-1: a wave with a focus step on a turret that stands keeps its plan when a
-- turret of it or a wall on the way falls: it takes no move at that breach, is
-- asked none, and is not called to another wave's breach. The breach is filed and
-- still calls other waves. Once no turret of its set stands the wave takes its
-- move as any witness, the push by default.
do
  local breach=require('field.breach')
  local rules={difficulty='medium'}
  -- A wave at the outpost, on its attack on turret 30, and one of the same base
  -- without a plan that the call reaches.
  local function suppressing()
    reset()
    outpost()
    storage.fed_breaches=nil
    local g=vanilla(5,0,20)
    local wave=gathered(g,0)
    arrive(g,300)
    if wave.phase~='dispatched' then complete(g,3600) end
    arrive(g,3700)
    assert(wave.plan=='suppress' and wave.focus and wave.focus.id==30,'the wave is not in focus fire')
    local hg=vanilla(150,40,4)
    local helper=wave_registry.register(hg,base.id,3700)
    helper.phase,helper.sent,helper.dispatch_slots='dispatched',true,4
    helper.steps,helper.step={{type='attack_area',destination={x=150,y=40},radius=16,distraction='by_enemy'}},1
    wave_steps.advance(helper,3700)
    return g,wave,helper
  end
  -- The entity still stands while its death is reported, as in the engine.
  local function fall(e,g,tick)
    e.surface,e.force,e.force_index,e.prototype=f.map,f.player,f.player.index,e.prototype or {}
    game.tick=tick
    waves.entity_died{entity=e,cause=g.members[1],tick=tick}
    e.valid=false
  end
  for _,kind in ipairs{'turret','wall'} do
    local g,wave,helper=suppressing()
    fall(kind=='turret' and live[30] or f.entity('wall','stone-wall',180,0,f.player),g,3800)
    assert(#notes.of(wave).breaches==1 and #breach.state().queue==1,kind..': the breach was not filed')
    local next_turret=30
    if kind=='turret' then
      complete(g,3801)
      next_turret=20
    end
    local before,steps=#g.log,ahead(wave)
    waves.field(3840,rules)
    assert(wave.phase=='dispatched' and not wave.breach and #g.log==before and ahead(wave)==steps
      and g.command.type==defines.command.attack and g.command.target==live[next_turret] and wave.focus.id==next_turret,
      'a wave in focus fire left its plan as a '..kind..' fell: '..ahead(wave))
    assert(helper.phase=='breach' and helper.breach.entry==breach.state().queue[1].id,kind..': the breach called no other wave')
  end
  -- A breach of another wave does not call it either, until its set is down.
  local g,wave,helper=suppressing()
  breach.state().queue[1]={id=1,position={x=170,y=20},tick=3790,type='wall',wave=helper.id,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  waves.field(3800,rules)
  assert(wave.phase=='dispatched' and not wave.breach and helper.phase=='breach','a wave in focus fire was called away')
  for _,id in ipairs{30,20,10} do live[id].valid=false end
  breach.state().queue[1]={id=2,position={x=170,y=20},tick=3860,type='wall',wave=helper.id,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  waves.field(3870,rules)
  assert(wave.phase=='breach' and wave.breach.entry==2,'a wave whose set is down was not called')
  -- So is one that gave up on a turret and went on to its objective.
  g,wave,helper=suppressing()
  while wave.steps[wave.step].type~='attack_area' do wave.step=wave.step+1 end
  wave_steps.advance(wave,3790)
  breach.state().queue[1]={id=3,position={x=170,y=20},tick=3790,type='wall',wave=helper.id,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  waves.field(3800,rules)
  assert(wave.phase=='breach' and wave.breach.entry==3,'a wave past its turrets was not called')
  -- The last turret stands behind the objective: the wave pushes at the objective,
  -- not past it.
  g,wave=suppressing()
  live[30].valid,live[20].valid=false,false
  complete(g,3750)
  assert(wave.focus.id==10 and live[10].position.x>200)
  fall(live[10],g,3800)
  complete(g,3801)
  waves.field(3930,rules)
  assert(wave.phase=='breach' and wave.breach.pushed and g.command.destination.x==200 and g.command.destination.y==0,
    'the wave ran past its objective to '..g.command.destination.x)
  -- The last turret of the set falls: the wave is no more in focus fire, also while
  -- its death is reported.
  g,wave=suppressing()
  live[30].valid,live[10].valid=false,false
  complete(g,3750)
  assert(wave.focus.id==20)
  fall(live[20],g,3800)
  complete(g,3801)
  waves.field(3930,rules)
  -- It walks its way through the hole first, then pushes.
  local hole=wave.steps[#wave.steps-1]
  assert(wave.phase=='breach' and wave.breach.pushed and g.command.type==defines.command.go_to_location and hole.through
    and hole.to.x==wave.breach.point.x and hole.to.y==wave.breach.point.y,
    'the witness of the last turret did not go to the hole')
  local tick=3950
  while wave.steps[wave.step].through do
    arrive(g,tick)
    tick=tick+1
  end
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==200,'the witness of the last turret did not push')
  -- T37-1b: after the push the wave goes on with what it knows within 64 tiles of where
  -- it stands, one after another by purpose rank, then distance, without the building
  -- it saw missing, then it looks for more inside (wave_search).
  base.book.defenses={}
  table.remove(base.book.cards,1)
  base.book.cards[7].position,base.book.cards[7].purpose_rank={x=200,y=-60},4
  notes.of(wave).missing={[51]=4000}
  local razed={}
  for tick=4000,4900,100 do
    arrive(g,tick)
    if wave.searched then break end
    local c=g.command
    assert(wave.phase=='dispatched' and not wave.breach and c.type==defines.command.attack_area and c.radius==16
      and c.distraction==defines.distraction.by_enemy)
    razed[#razed+1]=string.format('%.0f,%.0f',c.destination.x,c.destination.y)
  end
  assert(table.concat(razed,';')=='230,0;240,4;200,40;212,5;180,-50;200,-60;160,-40','after its push the wave razed '..table.concat(razed,';'))
  assert(wave.searched==1 and g.command.type==defines.command.go_to_location,'the wave did not look further inside after the razing')
end
print('PASS a wave in focus fire keeps its plan at a breach, and goes on after a push')

-- T37-2: a sector a wave could not walk to ranks behind all others for 18,000
-- ticks, once that wave told its base: the walk to its staging point or its strike
-- failed for good. Card 50 stands on an island, card 60 can be reached.
do
  local far,reachable=card(50,200,0,5),card(60,0,300,3)
  local island=contacts.sector(far.position)
  -- The group's walks to a place that is lost fail, every other arrives.
  -- Returns the tick it was unlinked at home, and the failures on its way. untold:
  -- its base learns of it only there. After the first failure of an order the wave goes on in a new group.
  local function play(g,wave,tick,out,untold)
    local fails=0
    for _=1,60 do
      g=wave.group
      if not g.valid then break end
      local c=g.command
      local to=c.type==defines.command.compound and c.commands[#c.commands].destination or c.destination
      local lost=to and out(to)
      if lost then fails=fails+1 elseif to then move(g,to) end
      tick=tick+(c.ticks_to_wait or 60)
      game.tick,g.command=tick,nil
      local before=#g.log
      waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[lost and 'fail' or 'success'],tick=tick}
      if wave.group~=g then g,before=wave.group,0 end
      assert(not g.valid or (#g.log==before+1 and g.command),'a completion did not give exactly one order')
      if untold and g.valid then assert(not base.book.unreachable,'the base learned of it before the wave came home') end
    end
    assert(not g.valid,'the wave did not come home')
    return tick,fails
  end
  local function beyond(x) return function(to) return to.x>x end end
  -- The strike fails, or the walk to the staging point 40 tiles before the target
  -- (none). A turret beside each card, so many tiles off, moves that point
  -- on. The wave kills the nearer one first, and strikes past the other at once.
  for off,plan in pairs{[-1]='none',[0]='direct',[25]='suppress',[27]='direct'} do
    local guarded=off>0
    reset()
    book({far,reachable},guarded and {turret(41,'gun-turret',200,off),turret(42,'gun-turret',off,300)} or nil)
    base.book.unreachable=nil
    local g=vanilla(5,0,10)
    local wave=gathered(g,0)
    local line=beyond(plan=='none' and 150 or 190)
    assert(wave.target.card==far and line(wave.staging)==(plan=='none'),'the island is not the best target, or the wave stages at '..wave.staging.x)
    local tick,fails=play(g,wave,0,line,true)
    assert(wave.plan==(plan~='none' and plan or nil),'the wave went by '..tostring(wave.plan))
    assert(fails==3 and base.book.unreachable[island],'the base does not know the sector its wave could not walk to')
    local learned=base.book.unreachable[island].seen
    assert(learned<tick)
    g=vanilla(5,0,10)
    wave=gathered(g,tick+60)
    assert(wave.target.card==reachable,'the next wave went for the island again')
    play(g,wave,tick+60,line)
    assert(not base.book.unreachable[contacts.sector(reachable.position)],'a sector a wave reached counts as out of reach')
    local targets=require('campaign.wave_targets')
    local function first(at) return targets.candidates(s,base.id,at,10)[1] end
    assert(first(learned+17999).card==reachable and first(learned+18000).card==far,'the island does not rank last for 18,000 ticks')
    -- With nothing else known it stays a target.
    base.book.cards={far}
    assert(first(learned+60).card==far and first(learned+60).last=='unreachable')
    local near=card(61,0,100,1)
    near.guns=0
    base.book.cards={far,reachable,near}
    base.book.lures={{position={x=10,y=90},seen=0}}
    local list=targets.candidates(s,base.id,learned+60,10)
    assert(list[1].card==reachable and list[2].card==near and list[3].card==far,'a lured card came after the island')
    base.book.cards,base.book.lures={far,reachable},nil
    base.book.deaths[contacts.sector(reachable.position)]={count=20,tick=learned,by_type={}}
    -- A wave that cannot win at the other target does not strike the island.
    base.book.defenses={turret(61,'heavy-turret',0,290)}
    local other=gathered(vanilla(5,0,12),learned+120)
    assert(other.target.card==reachable)
    local options=plans(other,learned+200)
    assert(options.direct.band=='low' and not options.peripheral,
      'the peripheral strike goes at the island')
  end
  -- A leg on the way to the staging point, or a place the wave goes on to, says nothing
  -- about the target's sector: only that place's own is out of reach.
  for _,part in ipairs{'leg','raze'} do
    reset()
    book({far,card(51,230,0,1)},{})
    base.book.unreachable=nil
    local g=vanilla(5,0,10)
    for _,u in ipairs(g.members) do u.prototype.speed=.02 end
    local wave=gathered(g,0)
    local first=wave.steps[1].destination
    assert(wave.target.card==far and #wave.steps>1,'the walk to the staging point has no legs')
    local _,fails=play(g,wave,0,function(to)
      if part=='leg' then return to.x==first.x end
      return to.x==230
    end)
    local lost=base.book.unreachable
    assert(fails==3 and not (lost and lost[island]),part..': a walk elsewhere put the sector out of reach')
    assert((lost~=nil)==(part=='raze') and (not lost or lost[contacts.sector({x=230,y=0})]),part..': the wrong sector is out of reach')
  end
  -- A place that nothing can be reached from (0.40): 14 animals on a shore gave up four targets there, could not walk
  -- home either, and the base took its whole west for closed. The walk home tells such a place from an island with
  -- several targets on it: a wave that gets away from there leaves its notes with the base. Red on 0.35: they stay
  -- in the book in both cases.
  local at_fault=card(52,220,45,2)
  for _,case in ipairs{'stuck','newer','moved','leaves','drifts','alone'} do
    reset()
    book({far},{})
    base.book.unreachable=nil
    local g=vanilla(5,0,10)
    local wave=gathered(g,0)
    local tick=0
    local function sector_of(c) return contacts.sector(c.position) end
    local function noted(c) return wave.notes.unreachable and wave.notes.unreachable[sector_of(c)] end
    -- The order fails until the wave gives it up.
    local function fail()
      local target=wave.target
      while wave.target==target and wave.phase=='dispatched' do
        tick=tick+60
        g=complete(wave.group,tick,wave.waiting and 'success' or 'fail')
      end
    end
    while wave.phase~='dispatched' do
      tick=tick+60
      if g.command.destination then move(g,g.command.destination) end
      g=complete(g,tick)
    end
    move(wave.group,{x=180,y=0})
    book({far,at_fault,card(53,190,-50,1)},{})
    local first=wave.target
    fail()
    assert(wave.target.card==at_fault and noted(far),case..': the first failure notes nothing')
    if case=='moved' then move(wave.group,{x=185,y=0}) end
    -- With one target alone the way there may end for good.
    if case=='alone' then
      book({far},{})
      wave.phase,wave.target,wave.steps,wave.step='dispatched',first,{orders.strike_at(wave,first.goal)},1
      wave_steps.advance(wave,tick)
    end
    fail()
    if wave.phase=='dispatched' then fail() end
    assert(wave.phase=='home' and noted(far) and (case=='alone' or noted(at_fault)),case..': two targets on an island are not noted')
    -- Its base learns of it, and of another sector before.
    base.book.unreachable={x={seen=1}}
    for sector,row in pairs(wave.notes.unreachable) do base.book.unreachable[sector]={seen=row.seen} end
    local lost=base.book.unreachable
    if case=='newer' then lost[sector_of(far)].seen=tick+1 end
    if case=='leaves' then
      tick=tick+60
      wave.steps={wave.steps[wave.step],{type='go_to',destination={x=50,y=0},radius=8,distraction='none'}}
      wave.step=1
      g=complete(wave.group,tick)
      assert(not wave.blocked,'a wave that walks is caught')
    end
    if case=='drifts' then move(wave.group,{x=175,y=0}) end
    while wave_registry.state().records[wave.id] do
      tick=tick+60
      complete(wave.group,tick,wave.waiting and 'success' or 'fail',true)
    end
    local kept={stuck={},newer={far=true},alone={far=true},moved={far=true},leaves={far=true,at_fault=true},drifts={far=true,at_fault=true}}
    assert((lost[sector_of(far)]~=nil)==(kept[case].far==true) and (lost[sector_of(at_fault)]~=nil)==(kept[case].at_fault==true) and lost.x,
      case..': the book holds the wrong notes')
    base.book.unreachable=nil
  end
  -- A stop that ends proves nothing, and a newer note of a sector stays.
  local waits={steps={{type='stop'}},step=1,blocked={}}
  wave_completion.succeeded(waits)
  assert(waits.blocked,'a stop frees the wave')
  local holder={unreachable={a={seen=2},b={seen=1}}}
  bases.forget_unreachable(holder,'a',1)
  bases.forget_unreachable(holder,'b',1)
  assert(holder.unreachable.a and not holder.unreachable.b,'the wrong note went')
  -- The notes of a merged wave go along; the newest 32 sectors are kept.
  local a,b={base=base.id,group={position={x=0,y=0}}},{base=base.id,group={position={x=0,y=0}}}
  for i=1,33 do bases.note_unreachable(notes.of(b),'nauvis/'..i..',0',i) end
  notes.absorb(s,a,b)
  assert(table_size(a.notes.unreachable)==32 and not a.notes.unreachable['nauvis/1,0'] and a.notes.unreachable['nauvis/33,0'].seen==33)
end
print('PASS a sector a wave could not walk to comes last for the next waves of its base')

-- From here on a look also shows the observer the placed cards (sights) in its view,
-- as the real scan does, and that a building in its view is gone.
local sights={}
do
  local turrets=notes.observe
  notes.observe=function(state,wave,tick)
    local new=turrets(state,wave,tick)
    local own,unit=notes.of(wave),notes.observer(wave)
    if not unit then return new end
    for _,row in ipairs(sights) do
      local seen,e=contacts.look(unit,row)
      if e then
        for i=#own.cards,1,-1 do
          if own.cards[i].id==row.id then table.remove(own.cards,i) end
        end
        row.seen=tick
        table.insert(own.cards,row)
      end
    end
    for i=#own.cards,1,-1 do
      if contacts.vanished(unit,own.cards[i]) then table.remove(own.cards,i) end
    end
    for _,row in ipairs(base.book.cards) do
      if contacts.vanished(unit,row) then
        own.missing=own.missing or {}
        own.missing[row.id]=tick
      end
    end
    return new
  end
end

-- T37-9: the engine ends an attack_area once the members struck once, whatever still
-- stands. The wave then attacks each target within the strike's 16 tiles that a member
-- sees standing, with an attack on the building itself: the one at its goal first,
-- then in the razing order. The same goes for each target it goes on to.
do
  local place=f.entity
  -- A card of a building that stands in this world.
  local function standing(x,y,rank,name)
    name=name or 'assembling-machine-1'
    prototypes.entity[name]=prototypes.entity[name] or {}
    local e=place('assembling-machine',name,x,y,f.player)
    return card(e.unit_number,x,y,rank,e.name),e
  end
  -- The wave strikes the cards directly; it is on its compound order.
  local function striking(cards,count,defenses)
    reset()
    storage.fed_breaches=nil
    book(cards,defenses or {})
    local g=vanilla(5,0,count or 12)
    local wave=gathered(g,0)
    arrive(g,300)
    assert(wave.plan=='direct' and wave.phase=='dispatched' and g.command.type==defines.command.compound,'the wave does not strike directly')
    return g,wave
  end
  local function razes(g,wave,e,what)
    local c=g.command
    assert(c and c.type==defines.command.attack and c.target==e and c.distraction==defines.distraction.by_enemy,
      what..' is not attacked: '..ahead(wave))
  end
  -- The objective at 200,0, two cards beside it, one that fell in the strike, one
  -- that only the wave's own notes hold, and one 30 tiles off, which is razed next.
  local goal,assembler=standing(200,0,3)
  local pole_card,pole=standing(205,6,1,'small-electric-pole')
  local chest_card,chest=standing(196,-5,1,'iron-chest')
  local fallen,ruin=standing(204,-8,2)
  local own_card,belt=standing(190,0,9,'transport-belt')
  local far_card,far=standing(230,0,1)
  local far_side=standing(230,14,0)
  local g,wave=striking({goal,pole_card,chest_card,fallen,far_card,far_side})
  notes.of(wave).cards={own_card}
  -- The objective left the book on the way; a turret beside it is no target.
  table.remove(base.book.cards,1)
  notes.of(wave).defenses={turret(46,'gun-turret',209,0)}
  place('ammo-turret','gun-turret',209,0,f.player).unit_number=46
  ruin.valid=false
  arrive(g,900)
  razes(g,wave,assembler,'the objective')
  assert(wave.phase=='dispatched' and ahead(wave)==string.format('attack %d; attack %d; attack %d; attack %d',
    goal.id,own_card.id,chest_card.id,pole_card.id),'after the strike the wave goes on with '..ahead(wave))
  -- It counts as no turret: repair or a standstill does not abort it, and its wave is
  -- open to the call of a breach.
  for tick=915,1515,30 do
    wave_watch.hit{cause=g.members[1],entity=assembler,final_damage_amount=5,final_health=assembler.health,tick=tick}
    waves.poll(tick,{})
  end
  razes(g,wave,assembler,'the repaired objective')
  assert(wave.phase=='dispatched' and not next(notes.of(wave).repair),'the wave gave up a building it could not kill in 300 ticks')
  assert(require('field.breach').callable(wave,{},1515),'a wave that razes is not open to the call of a breach')
  -- The next one follows from the completion or the poll; one that fell is skipped.
  assembler.valid=false
  chest.valid=false
  waves.poll(1530,{})
  razes(g,wave,belt,'a target of its own notes')
  belt.valid=false
  complete(g,1600)
  razes(g,wave,pole,'a target of the book')
  pole.valid=false
  notes.of(wave).defenses={}
  complete(g,1700)
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==230,'the razing did not go on: '..ahead(wave))
  arrive(g,1800)
  razes(g,wave,far,'the next target')
  far.valid=false
  complete(g,1900)
  assert(g.command.type==defines.command.attack and g.command.target.unit_number==far_side.id,'the next strike left a target')
  g.command.target.valid=false
  complete(g,2000)
  assert(wave.phase=='home','the wave did not go home with nothing left')

  -- Only what a member sees: the group may end its strike short of it. One building
  -- beside the strike's area is none of its targets.
  local near_card,near=standing(190,0,1)
  local goal_card,objective=standing(200,0,3)
  local beyond=standing(212,0,1)
  local outside=standing(200,17,1)
  g,wave=striking({near_card,goal_card,beyond,outside})
  move(g,{x=172,y=0})
  complete(g,900)
  assert(ahead(wave)==string.format('attack %d; attack %d',goal_card.id,near_card.id),
    'the wave razes what it cannot see: '..ahead(wave))

  -- Nor does it raze the buildings of a force that keeps a cease fire by then.
  g,wave=striking({near_card,goal_card})
  near.force={name='neighbour',index=4}
  local cease=f.enemy.get_cease_fire
  f.enemy.get_cease_fire=function(force) return force==near.force end
  arrive(g,900)
  assert(ahead(wave)=='attack '..goal_card.id,'the wave razes under a cease fire: '..ahead(wave))
  f.enemy.get_cease_fire,near.force=cease,f.player
  g,wave=striking({near_card,goal_card,beyond,outside})
  move(g,{x=172,y=0})
  complete(g,900)

  -- A target out of reach is given up after its retries, and an attack without an end
  -- by the stale rule; a stale strike goes on as well, with no more attacks.
  for tick=1000,1300,60 do
    if g.command.target~=objective and g.command.type~=defines.command.stop then break end
    g=complete(g,tick,g.command.type==defines.command.attack and 'fail' or 'success')
  end
  razes(g,wave,near,'the next target after one out of reach')
  g.state=defines.group_state.attacking_target
  for passed=0,17940,60 do
    wave_watch.hit{cause=g.members[1],entity=near,final_damage_amount=1,final_health=20000-passed,tick=wave.completed+passed}
    waves.poll(wave.completed+passed,{})
  end
  razes(g,wave,near,'a target in a long fight')
  waves.poll(wave.completed+18000,{})
  assert(g.command.type==defines.command.attack_area and g.command.destination.y==17,'an attack without an end went on: '..ahead(wave))
  g,wave=striking({near_card,goal_card,beyond,outside})
  move(g,{x=200,y=0})
  waves.poll(wave.completed+3600,{})
  assert(ahead(wave)=='attack_area 200,17','a stale strike was followed by '..ahead(wave))

  -- A turret newly seen while the wave razes gets the same answer as in the strike:
  -- it dies first, then the wave strikes again. Half the wave lost is no retreat.
  g,wave=striking({goal_card,near_card})
  arrive(g,900)
  razes(g,wave,objective,'the objective')
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(1020,{})
  assert(ahead(wave)=='attack 40; attack_area 200,0' and g.command.target==live[40] and g.command.distraction==defines.distraction.none,
    'a turret seen while the wave razes does not re-plan it: '..ahead(wave))
  live[40].valid=false
  complete(g,1100)
  arrive(g,1200)
  razes(g,wave,objective,'the objective after the turret')
  for i=1,10 do
    local u=g.members[1]
    table.remove(g.members,1)
    waves.entity_died{entity=setmetatable({commandable={parent_group=g}},{__index=u}),tick=1210+i}
    u.valid=false
  end
  waves.poll(1230,{})
  assert(wave.phase=='dispatched' and g.command.target==objective,'a wave with a sixth of its slots does not raze on')

  -- The other strikes: after a suppression, at a breach and where the wave goes on.
  -- A widening and a weak point name a place on the way, not a target.
  local breach=require('field.breach')
  g,wave=striking({goal_card,near_card},12)
  breach.state().queue[1]={id=1,position={x=170,y=0},tick=900,type='wall',wave=0,base=base.id,turrets={turret(44,'gun-turret',188,10)},
    near={},waves=0,assigned={}}
  move(g,{x=160,y=0})
  waves.field(960,{difficulty='medium'})
  assert(wave.phase=='breach' and g.command.radius==breach.widen_radius,'the wave was not called')
  wave.notes.defenses[1].destroyed=1000
  arrive(g,1000)
  -- It goes in through the hole first.
  for tick=1010,1050,10 do
    if g.command.type==defines.command.go_to_location then arrive(g,tick) end
  end
  assert(g.command.type==defines.command.attack_area and g.command.radius==16 and g.command.destination.x==200,
    'the widening was followed by '..ahead(wave))
  arrive(g,1100)
  razes(g,wave,objective,'the target of a push')
  base.book.cards[3]=outside
  objective.valid=false
  complete(g,1200)
  razes(g,wave,near,'the second target of a push')
  assert(wave.phase=='breach' and not wave.steps[wave.step].plan,'a re-plan would lead back to the corridor')
  near.valid=false
  -- It was called before it took a decision at its staging point, and pushed at a card.
  wave.breach_sector=contacts.sector{x=170,y=0}
  complete(g,1300)
  assert(wave.phase=='dispatched' and not wave.breach and not wave.breach_sector and ahead(wave)=='attack_area 200,17',
    'after the push the wave goes on with '..ahead(wave))
  arrive(g,1400)
  assert(g.command.type==defines.command.attack and g.command.target.unit_number==outside.id,'the strike after a push left its target')

  -- A wave without a base that ends its march at a turret kills it.
  reset()
  book({},{})
  g=vanilla(5,0,8)
  wave=wave_registry.register(g,nil,0)
  local gun=turret(45,'gun-turret',100,0)
  notes.of(wave).defenses={gun}
  local gun_entity=place('ammo-turret','gun-turret',100,0,f.player)
  gun.id=gun_entity.unit_number
  wave.march={trail={},deadline=0}
  wave.target={kind='trail'}
  local trail=require('campaign.wave_trail')
  local step=trail.step
  trail.step=function() return {target={kind='trail',sector=contacts.sector(gun.position),goal={x=100,y=0}}} end
  g.command=nil
  complete(g,10)
  trail.step=step
  arrive(g,600)
  razes(g,wave,gun_entity,'the turret at the end of a march')
end
print('PASS a strike is done when its targets are gone')

-- A building with its card, and a wave that strikes the base's cards directly.
local function built(x,y,rank,kind)
  prototypes.entity['assembling-machine-1']=prototypes.entity['assembling-machine-1'] or {}
  local e=f.entity(kind or 'assembling-machine','assembling-machine-1',x,y,f.player)
  return card(e.unit_number,x,y,rank),e
end
local function sent(cards,defenses,count)
  local turrets=live
  reset()
  live=turrets
  storage.fed_breaches,wave_registry.state().looked=nil,nil
  sights={}
  book(cards,defenses)
  local g=vanilla(5,0,count or 12)
  local wave=gathered(g,0)
  arrive(g,300)
  if wave.phase=='holding' then complete(g,3600) end
  assert(wave.phase=='dispatched' and wave.sent,'the wave was not sent')
  return g,wave
end
-- The wave's orders from now on: what it strikes or attacks falls at the next
-- completion. Returns them until it goes home.
local function play(g,wave,tick)
  local list={}
  for _=1,40 do
    if not g.valid or wave.phase~='dispatched' and wave.phase~='breach' then break end
    local c=g.command
    if c.type==defines.command.attack then
      local e=c.target
      list[#list+1]=string.format('kill %.0f,%.0f',e.position.x,e.position.y)
      move(g,e.position)
      if live[e.unit_number]==e then
        e.valid=false
        for _,d in ipairs(notes.of(wave).defenses) do
          if d.id==e.unit_number then d.destroyed=tick end
        end
        for _,d in ipairs(base.book.defenses) do
          if d.id==e.unit_number then d.destroyed=tick end
        end
      else e.valid=false end
      complete(g,tick,nil,wave.base==nil)
    else
      if c.type==defines.command.compound then c=c.commands[#c.commands] end
      if c.type==defines.command.attack_area then list[#list+1]=string.format('strike %.0f,%.0f',c.destination.x,c.destination.y) end
      arrive(g,tick)
    end
    tick=tick+60
  end
  return table.concat(list,'; '),tick
end
local function lose(g,n,tick)
  for i=1,n do
    local u=g.members[1]
    table.remove(g.members,1)
    waves.entity_died{entity=setmetatable({commandable={parent_group=g}},{__index=u}),tick=tick+i}
    u.valid=false
  end
end

-- T37-10: a wave does not stop at its first target. With its steps done it looks
-- around and goes on to the cards it knows within 64 tiles.
do
  -- One beyond the first one's area that the base knows, one the wave sees only from
  -- there, one that has been known too long and one too far away.
  local first,second,third=built(200,0,9),built(230,0,1),built(255,0,5)
  local old,far=built(200,40,5),built(330,0,8)
  local g,wave=sent{first,second,far}
  sights={third}
  local given=play(g,wave,900)
  assert(given=='strike 200,0; kill 200,0; strike 230,0; kill 230,0; strike 255,0; kill 255,0' and wave.phase=='home',
    'the wave razed '..given)
  assert(wave.target.kind=='further' and wave.target.card==third)
  first,second,old=built(200,0,9),built(230,0,1),built(200,40,5)
  g,wave=sent{first,old,second}
  old.seen=-36000+1000
  given=play(g,wave,1060)
  assert(given=='strike 200,0; kill 200,0; strike 230,0; kill 230,0','a card that expired is a target: '..given)

  -- Purpose rank first, then the distance from where it stands, then the lower id.
  local a,b,c,d=built(200,0,9),built(200,30,1),built(170,0,2),built(230,0,2)
  local e=built(200,-40,2)
  g,wave=sent({a,b,e,d,c})
  given=play(g,wave,900)
  assert(given=='strike 200,0; kill 200,0; strike 170,0; kill 170,0; strike 200,-40; kill 200,-40; strike 230,0; kill 230,0; strike 200,30; kill 200,30',
    'the order is '..given)

  -- What no seen turret covers comes first, then what it wins with the best chance for the
  -- slots it has left, its turrets one by one, and in the end what it cannot win: it goes
  -- home from nothing it can attack (ruling WS-1).
  local goal,covered,open,hopeless=built(200,0,9),built(200,50,5),built(170,0,1),built(235,0,8)
  g,wave=sent({goal,covered,open,hopeless},{turret(70,'gun-turret',200,60),turret(71,'heavy-turret',252,0)},5)
  given=play(g,wave,900)
  assert(given=='strike 200,0; kill 200,0; strike 170,0; kill 170,0; kill 200,60; strike 200,50; kill 200,50; strike 235,0; kill 235,0','the covered targets went '..given)
  assert(wave.phase=='home' and base.book.cards[4]==hopeless)
  -- Medium is enough, and it counts the slots left: with fewer members the chance is low.
  for left,expected in pairs{[5]=true,[2]=false} do
    goal,covered=built(200,0,9),built(200,50,5)
    g,wave=sent({goal,covered},{turret(72,'gun-turret',200,60)},5)
    base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=200,tick=0}}
    lose(g,5-left,400)
    given=play(g,wave,900)
    assert((given:find('kill 200,60; strike 200,50',1,true)~=nil)==expected and given:find('strike 200,50',1,true),left..' members: '..given)
    assert(wave.corridor.estimate.band==(expected and 'medium' or 'low'),'the chance is '..wave.corridor.estimate.band)
  end
  -- A turret beside its straight way counts as well, though none covers the target: it
  -- comes last.
  goal,open=built(200,0,9),built(255,0,5)
  local clear=built(200,-28,1)
  g,wave=sent({goal,open,clear},{turret(73,'heavy-turret',232,10)})
  given=play(g,wave,900)
  assert(given=='strike 200,0; kill 200,0; strike 200,-28; kill 200,-28; strike 255,0; kill 255,0','the turret beside the way does not count: '..given)

  -- Turrets it sees only on the way: it goes on to a target it cannot win, and takes one
  -- it can by its turrets.
  for _,name in ipairs{'fort-turret','gun-turret'} do
    local hopeless=name=='fort-turret'
    goal,second,open=built(200,0,9),built(255,0,5),built(200,30,1)
    g,wave=sent{goal,second,open}
    for _,u in ipairs(g.members) do u.prototype.speed=hopeless and .01 or .25 end
    arrive(g,900)
    g.command.target.valid=false
    complete(g,960)
    assert((#wave.steps>1)==hopeless and wave.target.card==second,'the way there has no legs')
    sightings[wave.id]={turret(74,name,255,8)}
    waves.poll(1080,{})
    assert(wave.target.card==second and wave.steps[#wave.steps].destination.x==255,name..' on the way: '..ahead(wave))
    assert(hopeless~=(ahead(wave):find('attack 74',1,true)~=nil),name..' on the way gives '..ahead(wave))
    assert(hopeless or ahead(wave):find('attack 74; attack_area 255,0',1,true),name..' on the way gives '..ahead(wave))
  end

  -- The target it came for it does not drop so: its plan was chosen for it.
  goal,open=built(200,0,9),built(200,30,1)
  g,wave=sent{goal,open}
  sightings[wave.id]={turret(75,'fort-turret',200,8)}
  waves.poll(1080,{})
  assert(wave.target.kind~='further' and ahead(wave):find('attack 75; attack_area 200,0',1,true),'a wave dropped its first target: '..ahead(wave))

  -- A turret its members see is a target too, after the buildings, and the last one.
  goal=built(200,0,9)
  g,wave=sent{goal}
  sightings[wave.id]={turret(76,'gun-turret',225,20)}
  arrive(g,900)
  g.command.target.valid=false
  complete(g,960)
  assert(wave.target.card.id==76 and ahead(wave):find('attack_area 225,20',1,true),'a turret in its sight is no target: '..ahead(wave))

  -- So a wave that is too weak for the building next to it does not leave it for a lone
  -- turret of the line that it could take. That one comes next.
  local guarded=built(222,0,8)
  goal=built(200,0,9)
  local guns={turret(91,'gun-turret',185,-45)}
  for i=1,6 do guns[i+1]=turret(91+i,'gun-turret',224,5*i-18) end
  g,wave=sent({goal,guarded},nil,8)
  notes.of(wave).defenses=guns
  given=play(g,wave,900)
  assert(given:find('^strike 200,0; kill 200,0; strike 222,0; kill 222,0; .*kill 185,%-45'),'a weak wave left a building for a turret: '..given)

  -- A place out of reach is set aside with what stands around it, a building out of
  -- reach alone, and no building is a goal twice, also when the wave cannot see it.
  goal=built(200,0,9)
  local islet,beside,past,hidden=built(230,0,5),built(240,0,4),built(215,30,3),card(9500,168,10,2)
  g,wave=sent{goal,islet,beside,past,hidden}
  arrive(g,900)
  g.command.target.valid=false
  complete(g,960)
  assert(g.command.destination.x==230)
  local tick=1020
  while g.command.type==defines.command.stop or g.command.destination.x==230 do
    g=complete(g,tick,g.command.type==defines.command.stop and 'success' or 'fail')
    tick=tick+60
    assert(tick<1500,'the wave does not give up the place it cannot reach')
  end
  local sector=contacts.sector(islet.position)
  assert(notes.of(wave).unreachable[sector],'the wave did not note the sector')
  local look=contacts.look
  contacts.look=function(unit,row) if row==hidden then return false end return look(unit,row) end
  local vanished=contacts.vanished
  contacts.vanished=function(unit,row) return row~=hidden and vanished(unit,row) end
  given=play(g,wave,tick)
  contacts.look,contacts.vanished=look,vanished
  assert(given=='strike 215,30; kill 215,30; strike 168,10','the wave went on with '..given)
  for i=1,70 do orders.give_up(wave,{raze=true,target_id=i}) end
  assert(#wave.aside==64 and wave.aside[64].id==70 and wave.aside[1].id==7,'the list of targets set aside has no bound')

  -- So does a wave of a trail without a base, which has no home.
  reset()
  second=built(130,0,1)
  local seen_now=built(100,0,1)
  sights={second}
  g=vanilla(80,0,8)
  wave=wave_registry.register(g,nil,0)
  wave.phase,wave.sent,wave.target='dispatched',true,{kind='trail',card=seen_now,sector='s',goal={x=100,y=0}}
  wave.steps,wave.step={orders.strike_at(wave,wave.target.goal)},1
  wave_steps.advance(wave,0)
  given=play(g,wave,60)
  assert(given=='strike 100,0; kill 100,0; strike 130,0; kill 130,0','a wave without a base goes on with '..given)
  -- A group that lost its last member in this tick looks for nothing.
  goal,second=built(200,0,9),built(230,0,5)
  g,wave=sent{goal,second}
  g.members={}
  assert(not orders.further(s,wave,900),'a wave without a member chose a target')

  -- One wave looks in a tick. The others stop, in order of their ids a tick apart, with an
  -- order each; one whose turn has come goes before those with a higher id, for 5 ticks.
  local pairs_of,cards_of={},{}
  for i=1,4 do
    cards_of[2*i-1],cards_of[2*i]=built(200,40*i,9),built(230,40*i,5)
  end
  g,wave=sent(cards_of)
  pairs_of[1]={g=g,wave=wave}
  for i=2,4 do
    local other=vanilla(5,0,12)
    pairs_of[i]={g=other,wave=wave_registry.register(other,base.id,0)}
  end
  for i,row in ipairs(pairs_of) do
    move(row.g,{x=200,y=40*i})
    row.wave.phase,row.wave.sent,row.wave.staging,row.wave.dispatch_slots='dispatched',true,{x=100,y=0},12
    row.wave.steps,row.wave.step,row.wave.target={{type='stop',ticks=60,distraction='none'}},1,nil
  end
  local function waits(i,ticks,until_tick)
    local row=pairs_of[i]
    assert(row.g.command.type==defines.command.stop and row.g.command.ticks_to_wait==ticks and row.wave.turn==until_tick
      and row.g.command.distraction==defines.distraction.by_enemy,'wave '..i..' waits '..tostring(row.g.command.ticks_to_wait)..' until '..tostring(row.wave.turn))
  end
  local function looked(i) return pairs_of[i].wave.target~=nil and not pairs_of[i].wave.turn end
  complete(pairs_of[3].g,1000)
  complete(pairs_of[4].g,1000)
  complete(pairs_of[1].g,1000)
  complete(pairs_of[2].g,1000)
  assert(looked(3) and pairs_of[3].wave.phase=='dispatched','the first that is done does not look')
  waits(4,1,1001)
  waits(1,1,1001)
  waits(2,2,1002)
  complete(pairs_of[4].g,1001)
  waits(4,3,1004)
  complete(pairs_of[1].g,1001)
  assert(looked(1) and not looked(2))
  -- Its stop may end 4 ticks late: then its turn is not lost. Later it holds up nobody
  -- (review 7).
  complete(pairs_of[4].g,1006)
  waits(4,2,1008)
  complete(pairs_of[4].g,1007)
  assert(looked(4),'a wave waits for one that does not come')
  complete(pairs_of[2].g,1007)
  waits(2,1,1008)
  -- What else it is ordered ends its turn; its release comes first.
  pairs_of[2].wave.release_due='bound'
  complete(pairs_of[2].g,1008)
  assert(pairs_of[2].wave.phase=='home' and not pairs_of[2].wave.turn)

  -- The stop of a turn completes nothing: outside, the second attack without headway in a
  -- row ends the attacks, also when the wave waited between them (review 7).
  do
    local first,near=built(200,0,9),built(230,0,5)
    g,wave=sent{first,near}
    move(g,{x=200,y=0})
    wave.stale,wave.steps,wave.step=1,{},1
    wave_registry.state().looked=1500
    wave_steps.advance(wave,1500)
    assert(wave.turn==1501 and wave.stale==1)
    complete(g,1501)
    assert(wave.target.card and not wave.turn and wave.stale==1,'the stop of a turn ended the count of '..wave.stale)
    complete(g,1560)
    assert(wave.stale==0,'a completed order does not end the count')
  end

  -- A way that more than 48 turrets can fire on is not weighed: its chance is low.
  do
    local goal,near=built(200,0,9),built(230,0,5)
    for count=48,49 do
      g,wave=sent{goal}
      local guns={}
      for i=1,count do guns[i]=turret(900+i,'frail-turret',230,i/8) end
      base.book.cards,base.book.defenses={near},guns
      wave.inside={position={x=170,y=0},tick=300,slots=12}
      sights={near}
      move(g,{x=200,y=0})
      wave.steps,wave.step={},1
      local n,refresh=0,order.refresh
      order.refresh=function(...) n=n+1 return refresh(...) end
      wave_steps.advance(wave,900+count)
      order.refresh=refresh
      assert(wave.target.card==near and (n>0)==(count==48) and (#wave.corridor.set>0)==(count==48),count..' turrets: '..ahead(wave))
      if count==49 then assert(ahead(wave)=='attack_area 230,0' and wave.corridor.estimate.band=='low') end
      sights={}
    end
  end

  -- At most 6 places are estimated, a target within 16 tiles of one shares its chance.
  local cards,guns={},{}
  for i=0,9 do
    local angle=i*math.pi/5
    local x,y=200+50*math.cos(angle),50*math.sin(angle)
    cards[#cards+1]=built(x,y,5)
    cards[#cards+1]=built(x+3,y,4)
    guns[#guns+1]=turret(80+i,'heavy-turret',x,y+1)
  end
  local refresh=order.refresh
  for places,estimates in pairs{[3]=3,[10]=6} do
    goal=built(200,0,9)
    g,wave=sent({goal},{})
    base.book.cards,base.book.defenses={goal},guns
    for i=1,2*places do base.book.cards[i+1]=cards[i] end
    arrive(g,900)
    g.command.target.valid=false
    local n=0
    order.refresh=function(...) n=n+1 return refresh(...) end
    complete(g,960)
    order.refresh=refresh
    assert(wave.target.kind=='further' and n==estimates,'at '..places..' places the look estimated '..n)
    local further=happened(wave,'further')
    assert(further and further.at.x==math.floor(wave.target.goal.x+.5),'the wave log does not know where the wave went on')
  end
end
print('PASS a wave goes on to the targets around it until nothing is left')

-- T37-11: a wave that stands behind a hole of the line does not turn back.
do
  local breach=require('field.breach')
  -- The wave is on its first target at 200,0 with the cards around it; a hole lies at
  -- 170,0, on its way from the staging point it held at.
  local function behind(cards,defenses,count,hole)
    local g,wave=sent(cards,nil,count)
    base.book.defenses=defenses or {}
    if hole~=false then base.book.breaches={hole or {position={x=170,y=0},tick=10,type='wall',near={}}} end
    wave.staging,wave.track={x=100,y=0},{{x=100,y=0}}
    move(g,{x=200,y=0})
    return g,wave
  end
  local goal=built(200,0,9)

  -- Inside from the first look behind the hole: of the base's book, its own notes, the
  -- scouts' gaps, or the breach it was called to; not before it, beside it, at a hole
  -- that is closed or an open target, nor in focus fire.
  local passer
  local function passes(x,y,setup)
    local g,wave=behind({goal},nil,12,false)
    passer=wave
    setup(wave)
    move(g,{x=x,y=y})
    waves.poll(1000,{})
    return wave.inside
  end
  local function known(px,py,tick) return function() base.book.breaches={{position={x=px,y=py},tick=tick or 900,type='wall',near={}}} end end
  local function gap(span) return function() base.book.weak_points={{id='g',position={x=170,y=0},span=span,seen=900}} end end
  local way=passes(200,0,known(170,0))
  assert(way and way.position.x==170 and way.position.y==0 and way.tick==1000 and way.slots==12 and not way.razed,'a wave behind a hole its base knows is not inside')
  local inside=happened(passer,'inside')
  assert(inside and inside.at.x==170 and inside.at.y==0 and inside.tick==1000,'the wave log does not know that the wave is inside')
  -- It files the breach it came in through anew, as the one it was (ruling T37-13), but
  -- no scout's gap.
  local function through(setup)
    local wave
    passes(200,0,function(w) wave=w setup(w) end)
    return notes.of(wave).breaches
  end
  local anew=through(function() base.book.breaches={{position={x=170,y=0},tick=900,type='gate',near={[7]=true}}} end)
  assert(#anew==1 and anew[1].position.x==170 and anew[1].tick==1000 and anew[1].type=='gate' and anew[1].near[7],
    'the wave does not file the breach it came through anew')
  anew=through(function(wave) notes.of(wave).breaches={{position={x=170,y=0},tick=900,type='ammo-turret',near={}}} end)
  assert(#anew==1 and anew[1].tick==1000,'its own breach is in its notes '..#anew..' times')
  assert(#through(gap(30))==0,'a gap of the scouts became a breach')
  anew=through(function(wave)
    wave.phase,wave.breach='breach',{entry=1,point={x=170,y=0},from={x=100,y=0},tick=900,type='wall',near={[8]=true},done={},pushed=true}
  end)
  assert(#anew==1 and anew[1].tick==1000 and anew[1].type=='wall' and anew[1].near[8],'the called wave does not file its breach')
  assert(passes(200,0,function(wave) notes.of(wave).breaches={{position={x=170,y=0},tick=900,type='ammo-turret',near={}}} end),
    'a wave behind its own hole is not inside')
  assert(passes(200,0,gap(30)) and not passes(200,0,gap(0)),'a scout\'s gap, or an open target for one')
  assert(passes(174,0,known(170,0)) and not passes(172,0,known(170,0)) and not passes(150,0,known(170,0)),'the wave is inside before it stands behind the hole')
  -- Its members crossed the line there, or it is at no hole (review 6): nothing of a line
  -- stands here, so the hole is as wide as it is known to be, with 6 tiles beside.
  local function gap_at(y) return function() base.book.weak_points={{id='g',position={x=170,y=y},span=30,seen=900}} end end
  assert(passes(200,0,known(170,5)) and not passes(200,0,known(170,7)),'a hole beside its way let the wave in')
  assert(passes(200,0,gap_at(19)) and not passes(200,0,gap_at(23)),'a gap beside its way let the wave in')
  assert(not passes(200,0,function(wave) notes.of(wave).breaches={{position={x=170,y=7},tick=900,type='wall',near={}}} end),
    'its own hole beside its way let the wave in')
  -- A line across the way with the hole in it: from aside the wave comes to an intact part
  -- of it, and is not behind it.
  local line={}
  for y=-30,30 do if math.abs(y)>2 then line[#line+1]=f.entity('wall','stone-wall',170,y,f.player) end end
  local function from(x,y) return function(wave) wave.track=known(170,0)() or {{x=x,y=y}} end end
  for _,y in ipairs{-30,-60,-90} do
    assert(not passes(168,20,from(130,y)) and passes(174,3,function(wave)
      from(130,y)(wave)
      wave.track[2]={x=168,y=0}
    end),'from aside, '..y)
  end
  -- Through another hole of that line it is inside, and is evidence for none.
  local beside=passes(200,20,from(100,20))
  assert(beside.beside and beside.position.x==170 and beside.position.y==20 and beside.slots==12,'a wave behind the line is outside')
  beside=passes(200,25,from(100,25))
  assert(beside and beside.beside,'a wave that came through a hole of the same breach is outside')
  assert(not passes(200,0,from(100,0)).beside)
  for _,e in ipairs(line) do e.valid=false end
  -- Around the line and in from its far side.
  assert(passes(240,0,function(wave)
    known(260,0)()
    wave.track={{x=300,y=0}}
  end),'a hole on the far side')
  -- Of two holes the nearer to its way; what one crossing proves of neither, nobody asks again.
  for _,first in ipairs{180,170} do
    assert(passes(200,0,function()
      local holes={[180]={position={x=180,y=5},tick=900,type='wall',near={}},[170]={position={x=170,y=3},tick=900,type='wall',near={}}}
      base.book.breaches={holes[first],holes[350-first]}
    end).position.x==170,'the wave came in through the farther hole')
  end
  do
    local g,wave=behind({goal},nil,12)
    move(g,{x=165,y=0})
    local find,looks=f.map.find_entities_filtered,0
    f.map.find_entities_filtered=function(q) if q.radius==38 then looks=looks+1 end return find(q) end
    for tick=1000,1150,15 do waves.poll(tick,{}) end
    assert(looks==1 and #wave.track==2,'a wave that stands before the line looked at it '..looks..' times')
    move(g,{x=172,y=0})
    waves.poll(1165,{})
    assert(looks==2 and not wave.inside)
    -- Farther than 30 tiles from its way it looks at no hole.
    for i,y in ipairs{30.1,30,-30.1,-30} do
      base.book.breaches={{position={x=130,y=y},tick=900,type='wall',near={}}}
      move(g,{x=160-2*i,y=0})
      waves.poll(1165+15*i,{})
    end
    assert(looks==4,'it looked at holes '..looks..' times')
    for i,x in ipairs{69.9,70,202.1,202} do
      base.book.breaches={{position={x=x,y=0},tick=900,type='wall',near={}}}
      move(g,{x=172-i%2*4,y=0})
      waves.poll(1240+15*i,{})
    end
    assert(looks==6,'it looked at holes before and behind it '..looks..' times')
    -- Nor at one that lies within the bend of its way.
    local walked=wave.track
    for i,y in ipairs{60,29} do
      base.book.breaches={{position={x=120,y=y},tick=900,type='wall',near={}}}
      wave.track={{x=60,y=100},{x=60,y=0}}
      waves.poll(1310+15*i,{})
      assert(looks==5+i,'it looked at holes within the bend '..looks..' times')
    end
    wave.track=walked
    f.map.find_entities_filtered=find
    -- It learns of the hole 130 tiles after it went through (review 7), and behind the line
    -- it keeps no track.
    base.book.breaches=nil
    for x=176,300,4 do
      move(g,{x=x,y=0})
      waves.poll(1000+2*x,{})
    end
    assert(not wave.inside)
    base.book.breaches={{position={x=170,y=0},tick=900,type='wall',near={}}}
    move(g,{x=302,y=0})
    waves.poll(1620,{})
    assert(wave.inside and wave.inside.position.x==170 and not wave.track,'a wave learns too late of the hole it went through')
    -- Every wave that is out is followed in every slot, however many there are, and one
    -- that is not has no track.
    local all={}
    for i=1,6 do
      local h=vanilla(100,10*i,2)
      all[i]=wave_registry.register(h,base.id,2000)
      all[i].phase,all[i].steps='dispatched',{{type='stop',ticks=600,distraction='none'}}
    end
    waves.poll(2010,{})
    for i,w in ipairs(all) do
      assert(w.track and #w.track==1,'wave '..i..' is not followed')
      w.phase='home'
    end
    waves.poll(2025,{})
    for i,w in ipairs(all) do assert(not w.track,'wave '..i..' on its way home has a track') end
  end
  assert(passes(200,0,known(170,0,-34999)) and not passes(200,0,known(170,0,-35000)),'a breach is known for 36,000 ticks')
  assert(not passes(200,0,function(wave)
    known(170,0)()
    turret(90,'gun-turret',210,0)
    table.insert(wave.steps,{type='attack',target_id=90,name='gun-turret',position={x=210,y=0},surface='nauvis',distraction='none',plan=true})
  end),'a wave in focus fire is inside')
  local called=passes(200,0,function(wave)
    wave.phase,wave.breach='breach',{entry=1,point={x=170,y=0},from={x=100,y=0},tick=900,done={},pushed=true}
  end)
  assert(called and called.position.x==170,'a wave that pushed through its breach is not inside')
  assert(passes(240,0,function(wave)
    wave.phase,wave.breach='breach',{entry=1,point={x=260,y=0},from={x=300,y=0},tick=900,done={},pushed=true}
    wave.track={{x=300,y=0}}
  end),'a wave called from the far side is not inside')
  local g,wave=behind({goal})
  wave.phase='home'
  wave.steps={{type='go_to',destination={x=0,y=0},radius=8}}
  wave.left=200
  waves.poll(1000,{})
  assert(not wave.inside,'a wave on its way home is inside')

  -- With a low chance it goes straight at the building, inside and outside alike. What no
  -- turret covers comes first, then the better chance, higher ranks first among equals.
  for _,inside in ipairs{true,false} do
    local near,farther,unseen,easy=built(225,0,5),built(200,27,5),built(200,-50,9),built(176,-16,1)
    goal=built(200,0,9)
    g,wave=behind({goal,unseen},{turret(91,'fort-turret',240,8),turret(92,'fort-turret',200,42),turret(93,'fort-turret',200,-60),
      turret(94,'gun-turret',164,-24)},12)
    if not inside then base.book.breaches=nil end
    sights={farther,near,easy}
    arrive(g,900)
    g.command.target.valid=false
    complete(g,960)
    assert(wave.steps[1].type=='attack' and wave.steps[1].target_id==94 and wave.target.card==easy,'the better chance did not come first: '..ahead(wave))
    live[94].valid=false
    notes.of(wave).defenses={}
    base.book.defenses[4].destroyed=1000
    complete(g,1000)
    arrive(g,1060)
    g.command.target.valid=false
    move(g,{x=200,y=0})
    complete(g,1120)
    local function strikes(x,y,why)
      assert(ahead(wave)==string.format('attack_area %d,%d',x,y) and g.command.distraction==defines.distraction.by_enemy
        and wave.corridor.estimate.band=='low',why..': '..ahead(wave))
    end
    strikes(200,-50,'the highest rank does not come first')
    game.surfaces.nauvis.find_entities_filtered{position={x=200,y=-50},radius=1}[1].valid=false
    move(g,{x=200,y=0})
    complete(g,1180)
    strikes(225,0,'the nearer building does not come next')
    -- A turret it newly sees does not change that.
    sightings[wave.id]={turret(95,'fort-turret',228,10)}
    waves.poll(1240,{})
    strikes(225,0,'a turret newly seen led the wave away')
    -- A breach calls only the one outside.
    wave.redirected=nil
    assert(breach.callable(wave,{dead=0},1240)==not inside,'a breach calls a wave that is inside')
    game.surfaces.nauvis.find_entities_filtered{position={x=225,y=0},radius=1}[1].valid=false
    move(g,{x=200,y=0})
    complete(g,1300)
    strikes(200,27,'the last building is not its target')
    sights={}
  end

  -- A turret that repair keeps up with ends the attack on it, not the wave.
  for _,inside in ipairs{true,false} do
    goal=built(200,0,9)
    local guarded=built(230,0,5)
    g,wave=behind({goal,guarded},{turret(96,'gun-turret',230,8)},12)
    if not inside then base.book.breaches=nil end
    arrive(g,900)
    g.command.target.valid=false
    complete(g,960)
    assert(wave.focus and wave.focus.id==96)
    g.state=defines.group_state.attacking_target
    for tick=975,1290,15 do
      bite(g,96,5,tick)
      waves.poll(tick,{})
    end
    g.state=defines.group_state.moving
    assert(next(notes.of(wave).repair),'the wave did not file the repair it saw')
    assert(wave.phase=='dispatched' and g.command.type==defines.command.attack_area and g.command.destination.x==230,(inside and 'inside' or 'outside')..' the repair abort gives '..wave.phase)
  end

  -- Its plan goes through the hole after the turrets. A wave that stands behind it by then
  -- does not turn back to tear at the wall.
  for x,to in pairs{[200]=230,[150]=170} do
    g,wave=behind({goal},{turret(97,'gun-turret',230,8)},12)
    wave.corridor={kind='weak',staging={x=100,y=0},weak_point={position={x=170,y=0},radius=8},set={{id=97,name='gun-turret',position={x=230,y=8}}},
      estimate={focus={97}},path={{x=0,y=0},{x=100,y=0},{x=170,y=0},{x=230,y=0}}}
    wave.steps,wave.step=orders.focus_steps(wave,wave.corridor),1
    wave_steps.advance(wave,900)
    assert(g.command.target==live[97])
    live[97].valid=false
    move(g,{x=x,y=0})
    complete(g,960)
    assert(g.command.type==defines.command.attack_area and g.command.destination.x==to and (wave.inside~=nil)==(x==200),
      'at '..x..' it goes on at '..g.command.destination.x)
  end

  -- What it destroyed behind the hole stays with its way in: a building, not a turret,
  -- and not before it is inside.
  g,wave=behind({goal})
  local function hit(kind,health,owner)
    wave_watch.hit{cause=g.members[1],entity={valid=true,unit_number=1,type=kind,name=kind,force=owner or f.player,position={x=200,y=0},prototype={is_building=kind~='character'}},
      final_damage_amount=5,final_health=health,tick=1000}
  end
  move(g,{x=150,y=0})
  hit('assembling-machine',0)
  assert(not wave.inside,'a building before the line')
  move(g,{x=200,y=0})
  hit('assembling-machine',1)
  hit('ammo-turret',0)
  hit('character',0)
  hit('assembling-machine',0,{index=9,players={}})
  assert(not (wave.inside and wave.inside.razed),'a damaged building, a turret, a player or a ruin counts as destroyed')
  hit('assembling-machine',0)
  assert(wave.inside.razed and wave.inside.position.x==170,'the wave does not know that it destroyed a building inside')

  -- A march that led it inside ends in an attack, not at a staging point outside.
  local trail=require('campaign.wave_trail')
  for _,inside in ipairs{true,false} do
    goal=built(200,0,9)
    g,wave=behind({goal},nil,12,inside and nil)
    if not inside then base.book.breaches=nil end
    wave.corridor,wave.staging,wave.march,wave.target=nil,nil,{trail={},deadline=9999},{kind='trail'}
    move(g,{x=190,y=0})
    local step=trail.step
    trail.step=function() return {target={kind='trail',card=goal,sector=contacts.sector(goal.position),goal={x=200,y=0}}} end
    complete(g,1000)
    trail.step=step
    assert(wave.phase==(inside and 'dispatched' or 'staging') and (g.command.type==defines.command.attack_area)==inside,
      (inside and 'inside' or 'outside')..' the march ends in '..wave.phase)
  end
end
print('PASS a wave that is inside goes on to the end')

-- T37-15: an attack that makes no headway over 1,200 ticks of fighting is given up. A
-- new lowest health of anything a member hit is headway, and so is its end; walls alone
-- only for the stale time (below).
do
  local D=defines.group_state
  local function hit(g,id,health,tick,kind)
    wave_watch.hit{cause=g.members[1],entity={valid=true,unit_number=id,type=kind or 'ammo-turret',name=kind or 'gun-turret',position={x=200,y=0},prototype={}},final_damage_amount=5,final_health=health,tick=tick}
  end
  -- The wave fights on in every slot from one tick to the other, and its members bite; each(tick) comes first.
  local function fights(g,from,to,each)
    g.state=D.attacking_target
    for tick=from,to,15 do
      if each then each(tick) end
      local wave=roster.wave(g.unique_id)
      if wave then wave.struck=tick end
      waves.poll(tick,{})
    end
  end
  local function razing()
    local goal,e=built(200,0,9)
    local second,e2=built(205,0,5)
    local g,wave=sent{goal,second}
    base.book.unreachable=nil
    arrive(g,900)
    assert(g.command.type==defines.command.attack and g.command.target==e)
    return g,wave,e,e2
  end
  local sector=contacts.sector({x=200,y=0})

  -- Its health does not fall: the next target comes, and the base learns of the sector
  -- with the notes alone. Nobody goes home for it (ruling WS-1): once each target is out
  -- the wave attacks what it sees once more.
  local g,wave,e,e2=razing()
  fights(g,915,2115,function(tick) hit(g,e.unit_number,300+(tick-930)%7,tick) end)
  assert(g.command.target==e and wave.phase=='dispatched','the attack was given up before its time')
  fights(g,2130,2130)
  assert(g.command.target==e2 and wave.phase=='dispatched' and wave.aside[#wave.aside].id==e.unit_number,
    'a building nothing can hurt is attacked on: '..ahead(wave))
  assert(notes.of(wave).unreachable[sector].seen==2130 and not base.book.unreachable,'the base knows it before the wave is back')
  fights(g,2145,3330)
  assert(g.command.target==e2,'the next attack did not get its own time')
  fights(g,3345,3345)
  assert(wave.phase=='home' and wave.stale==0,'nothing it sees is left: '..ahead(wave))
  g.state=D.moving
  move(g,{x=0,y=0})
  waves.poll(3360,{})
  assert(base.book.unreachable[sector].seen==2130,'the wave told its base nothing')

  -- A wave called to a hole says nothing about the sector behind it.
  g,wave,e,e2=razing()
  wave.breach={entry=1,point={x=180,y=0},from={x=60,y=0},tick=900,type='turret',done={},pushed=true}
  fights(g,915,2130)
  assert(g.command.target==e2 and not notes.of(wave).unreachable,'a fight at a hole counts as a sector out of reach')

  -- Headway: a new low, or the end of something else in the way.
  for _,how in ipairs{'low','other','ends'} do
    g,wave,e=razing()
    fights(g,915,3000,function(tick)
      if tick==2070 then
        if how=='low' then hit(g,e.unit_number,299,tick) else hit(g,77,how=='ends' and 0 or 340,tick) end
      else hit(g,e.unit_number,300,tick) end
    end)
    assert(g.command.target==e,how..': an attack that makes headway was given up')
    fights(g,3015,3285,function(tick) hit(g,how=='low' and e.unit_number or 77,350,tick) end)
    assert((g.command.target==e)==(how=='ends'),how..': the 1,200 ticks did not start with the headway')
  end

  -- A target that fell leaves the next one its whole time; a fight that rested for more
  -- than 200 ticks starts anew, a shorter rest does not.
  g,wave,e,e2=razing()
  fights(g,915,2000)
  e.valid=false
  g.state=D.moving
  complete(g,2010)
  assert(g.command.target==e2)
  fights(g,2025,3210)
  assert(g.command.target==e2,'the time of the last target counts for the next')
  for _,rest in ipairs{195,225} do
    g,wave,e=razing()
    fights(g,915,1500)
    fights(g,1500+rest,2130)
    assert((g.command.target==e)==(rest>200),'a rest of '..rest..' ticks')
  end

  -- The turret it suppresses stands behind a wall that is repaired: no member hits the
  -- turret, and the repair abort never comes.
  reset()
  outpost()
  base.book.unreachable=nil
  g=vanilla(5,0,10)
  wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  local target=wave.target.sector
  assert(wave.focus and wave.focus.id==30)
  fights(g,3715,4930,function(tick) hit(g,77,100,tick,'wall') end)
  assert(wave.focus and wave.focus.id==20 and notes.of(wave).unreachable[target],'the wall won and the wave fights on: '..ahead(wave))
  assert(happened(wave,'gave_up'),'the wave log does not know that the wave gave an attack up')
  fights(g,4945,6160,function(tick) hit(g,77,100,tick,'wall') end)
  assert(wave.phase=='dispatched' and wave.focus.id==10,'the wave did not go on to the next: '..ahead(wave))

  -- Each target without headway is out, and once none is left the wave attacks what it
  -- sees once more, one after the other.
  local goal,first=built(200,0,9)
  local near,second=built(225,0,5)
  local last=built(200,40,3)
  g,wave=sent{goal,near,last}
  arrive(g,900)
  assert(g.command.target==first)
  sights={goal,near}
  local given,tick={},900
  for _=1,7 do
    given[#given+1]=ahead(wave)
    fights(g,tick+15,tick+1245)
    tick=tick+1245
    assert(wave.phase=='dispatched' and wave.stale==0,'a wave goes home for lack of headway: '..table.concat(given,'; '))
  end
  given=table.concat(given,'; ')
  assert(given=='attack '..first.unit_number..'; attack_area 225,0; attack_area 200,40; attack_area 200,0; attack_area 225,0; attack_area 200,0; attack_area 225,0',
    'the wave attacks '..given)
  -- Nor after 18,000 ticks in which it got no order done, however much falls.
  local standing=wave.steps[wave.step]
  fights(g,tick+15,tick+40000,function(now) hit(g,now,0,now) end)
  assert(wave.phase=='dispatched' and wave.steps[wave.step]~=standing,'the ceiling sent a fighting wave home')
  -- What it only knows it does not go back for.
  sights={}
  fights(g,tick+40015,tick+46000)
  assert(wave.phase=='home','a wave that sees nothing attacks on: '..ahead(wave))

  -- It does not go back for what it gave up for another reason as well, whichever came
  -- first.
  local strange={position={x=205,y=0}}
  for _,row in ipairs{{true},{false,strange},{false,strange,true}} do
    g,wave=sent{goal}
    wave.aside={{id=goal.id,held=true},row[2]}
    if row[3] then wave.aside[1],wave.aside[2]=wave.aside[2],wave.aside[1] end
    sights={goal}
    move(g,{x=180,y=0})
    local option=orders.further(s,wave,900)
    assert((option~=nil)==row[1],'given up twice: '..tostring(row[2]~=nil))
    sights={}
  end
  -- A turret it gave up without headway comes after the others.
  do
    g,wave=sent{goal}
    local given_up,other=turret(96,'gun-turret',200,20),turret(97,'gun-turret',200,-45)
    given_up.seen,other.seen=900,900
    notes.of(wave).defenses,notes.of(wave).scanned={given_up,other},900
    wave.aside={{id=goal.id},{id=given_up.id,held=true}}
    move(g,{x=200,y=0})
    assert(orders.further(s,wave,900).target.card.id==97,'a wave goes back to a turret it gave up before another one')
  end
  -- One that neither fights nor gets an order done goes home at the second time.
  g,wave=sent{goal,near,last}
  g.state=D.moving
  waves.poll(wave.completed+3600,{})
  assert(wave.phase=='dispatched' and wave.stale==1)
  waves.poll(wave.completed+7200,{})
  assert(wave.phase=='home','a wave that stands there stays there')

  -- A wave that fights on its way strikes nothing.
  g=vanilla(5,0,10)
  wave=gathered(g,0)
  assert(wave.phase=='staging')
  fights(g,15,2400)
  assert(wave.phase=='staging' and wave.stale==0,'a fight on the way was given up')

  -- At most 64 damaged things are kept; beyond them only an end is headway.
  g,wave,e=razing()
  g.state=D.attacking_target
  waves.poll(915,{})
  for i=1,70 do hit(g,1000+i,50,920) end
  assert(table_size(wave.siege.lows)==64)
  fights(g,930,2100,function(tick) hit(g,1070,40,tick) end)
  assert(g.command.target==e)
  hit(g,1001,0,2105)
  assert(table_size(wave.siege.lows)==63)
  fights(g,2115,3300)
  assert(g.command.target==e,'an end is no headway')
end
print('PASS an attack that makes no headway for 1,200 ticks is given up')

-- On a way round the wave re-plans the way (wave_staging, around). Gun pairs every 16 tiles
-- on x = 300; the wave knows the line as far as 72 and walks round that end. What it sees
-- on the way of a line that goes on moves the way outward; a turret that stands off it
-- changes nothing; and once the end is farther than the wave may walk it takes the place
-- with one gun instead of two, turret by turret.
local function wall(from,to,single)
  local list={}
  for y=from,to,16 do
    for x=300,y==single and 300 or 302,2 do
      local id=100000+(y+1000)*10+x-300
      list[#list+1]=turret(id,'gun-turret',x,y)
    end
  end
  return list
end
route.find=find
local function on_the_way()
  reset()
  f.awaited()
  book({card(50,344,0,3)},wall(-600,72))
  local g=vanilla(5,0,20)
  local wave=gathered(g,0)
  while wave.phase=='staging' do arrive(g,game.tick+100) end
  assert(wave.phase=='dispatched' and wave.corridor.kind=='around' and wave.steps[wave.step].through,'the wave is on no way round')
  return wave,g
end
local function corners(steps)
  local list={}
  for _,step in ipairs(steps) do
    if step.through and step.to then list[#list+1]=step.to end
  end
  return list
end
do
  local wave,g=on_the_way()
  -- It left for the end of the line from a place before it.
  move(g,{x=230,y=60})
  wave.steps,wave.step=orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}),1
  local old,step=wave.corridor,wave.steps[wave.step]
  local limit=2*344
  assert(math.abs(old.limit-limit)<1e-6)
  -- A turret far off the way.
  local function searches() return work.status().route_searches end
  local searched=searches()
  notes.of(wave).defenses={turret(7,'gun-turret',100,300)}
  assert(orders.replan(s,wave,step,1000)==nil and wave.corridor.kind=='around','a turret off the way re-plans it')
  assert(searches()==searched,'a turret off the way is searched a way for')
  -- The line goes on to 120.
  for _,t in ipairs(wall(88,120)) do table.insert(notes.of(wave).defenses,t) end
  local steps=orders.replan(s,wave,step,1120)
  local way=corners(steps)
  local out=0
  for _,p in ipairs(way) do out=math.max(out,p.y) end
  assert(out>=120+18+9,'the wave does not go round the new end: '..out)
  assert(#wave.corridor.set==0 and steps[#steps].strike and steps[1].plan and wave.corridor.path[1].x==g.position.x)
  for _,p in ipairs(way) do
    for _,t in ipairs(order.seen(s,wave)) do
      assert(math.sqrt((p.x-t.position.x)^2+(p.y-t.position.y)^2)-t.reach>=12+1.4*math.sqrt(20)-3,'a corner lies too near to a turret')
    end
  end
  -- What it walked is gone from what it may walk.
  assert(wave.corridor.limit<limit-200 and wave.corridor.limit>=deadlines.length(wave.corridor.path),'the wave may still walk '..wave.corridor.limit)
  -- Behind the end it goes in, also when more is seen: nothing new is on its way.
  wave.steps,wave.step=steps,1
  assert(orders.replan(s,wave,steps[1],1240)==nil,'the same turrets re-plan the way again')
  finite(wave.corridor,'corridor')
  -- The line has no end it may walk to: it goes through where one gun stands.
  for _,t in ipairs(wall(136,1000,168)) do table.insert(notes.of(wave).defenses,t) end
  steps=orders.replan(s,wave,steps[1],1360)
  assert(steps and wave.corridor.kind=='around' and #wave.corridor.set>0,'the wave goes on into the line')
  local killed,crossed={},nil
  for i,st in ipairs(steps) do
    if st.type=='attack' then killed[#killed+1]=st.target_id end
    if st.type=='go_to' then assert(#killed==0,'the wave walks on before the turrets are dead') end
  end
  local path=wave.corridor.path
  for i=1,#path-1 do
    if path[i].x<=300 and path[i+1].x>300 then crossed=path[i].y+(path[i+1].y-path[i].y)*(300-path[i].x)/(path[i+1].x-path[i].x) end
  end
  assert(math.abs(crossed-168)<=12,'the wave crosses at '..crossed)
  assert(#killed==#wave.corridor.set and steps[#steps].strike,'the turrets that cover the crossing are not killed first')
  assert(deadlines.length(path)<=wave.corridor.limit+1e-6,'the wave walks farther than it may')
  -- A wave that is inside goes on.
  wave.inside={tick=1}
  wave.steps,wave.step=steps,1
  table.insert(notes.of(wave).defenses,turret(8,'gun-turret',path[2].x+5,path[2].y))
  searched=searches()
  orders.replan(s,wave,steps[1],1480)
  assert(searches()==searched,'a wave that is inside looks for a way round')
end
print('PASS a wave on its way round follows a line it sees go on, and takes its weakest place once the end is too far')

-- The wave layer gives the new way at once: the leg under way leads into the line.
do
  local wave,g=on_the_way()
  move(g,{x=230,y=60})
  wave.steps,wave.step=orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}),1
  wave_steps.advance(wave,2000)
  local before=#g.log
  sightings[wave.id]={turret(7,'gun-turret',100,300)}
  waves.poll(2015,{})
  assert(#g.log==before,'a turret off the way gave the leg again')
  sightings[wave.id]=wall(88,120)
  waves.poll(2145,{})
  local first=corners(wave.steps)[1]
  assert(#g.log==before+1 and wave.steps[wave.step].to==first and g.command.type==defines.command.go_to_location and wave.corridor.path[2].x==first.x
    and wave.corridor.path[2].y==first.y,'the wave walks on to the old corner')
  -- The support report knows what the search came to.
  local row=wave.corridor.route
  assert(row.cells>row.expanded and row.expanded>0 and row.length>=row.straight and row.entered==0,'the route of the corridor')
  -- A new plan whose first leg leads to the same corner leaves the order as it is.
  wave.steps,wave.step=orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}),1
  wave_steps.advance(wave,2400)
  before=#g.log
  local replan=orders.replan
  orders.replan=function() return orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}) end
  wave.replan=true
  waves.poll(2415,{})
  orders.replan=replan
  assert(#g.log==before and not wave.replan,'a leg to the same corner was given again')
end
print('PASS a re-planned way round starts at once')

-- The wave walks the way round to the end of the line at 72 from a place before it.
local function under_way()
  local wave,g=on_the_way()
  move(g,{x=230,y=60})
  wave.steps,wave.step=orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}),1
  wave_steps.advance(wave,2000)
  return wave,g
end
local function targets_of(wave)
  local list={}
  for i=wave.step,#wave.steps do list[#list+1]=wave.steps[i].target_id end
  return list
end

-- Its base is gone by then: the wave still goes round what it sees, and knows of no trap.
do
  local wave=under_way()
  s.bases[base.id]=nil
  local ok,err=pcall(function()
    sightings[wave.id]=wall(-600,120)
    waves.poll(2145,{})
    assert(wave.corridor.kind=='around' and #targets_of(wave)==0 and corners(wave.steps)[1].y>120,'the wave without a base walks on into the line')
    sightings[wave.id]=wall(136,1000,168)
    waves.poll(2415,{})
    assert(#targets_of(wave)>0 and wave.steps[#wave.steps].strike,'the wave without a base does not cross the line')
  end)
  s.bases[base.id]=base
  assert(ok,err)
end
print('PASS a wave whose base is gone re-plans its way round')

-- Drawn off its way by 290 tiles, it stands farther from its goal than it may still walk.
do
  local wave,g=under_way()
  for hop=0,2 do
    local tick=2145+hop*135
    sightings[wave.id]=wall(88+hop*48,120+hop*48)
    waves.poll(tick,{})
    local to=corners(wave.steps)[1]
    if to then move(g,{x=to.x-5,y=to.y-25}) end
  end
  wave.corridor.limit=deadlines.length(wave.corridor.path)
  local p,to=g.position,corners(wave.steps)[1]
  move(g,{x=p.x-260,y=p.y+130})
  p=g.position
  local post=turret(5000,'gun-turret',(p.x+to.x)/2,(p.y+to.y)/2+3)
  sightings[wave.id]={post}
  waves.poll(2700,{})
  assert(deadlines.length{p,{x=344,y=0}}>wave.corridor.limit,'the wave may still walk to its goal')
  assert(targets_of(wave)[1]==post.id,'without a way round the wave does not attack what stands on its way')
end
print('PASS a wave that may not walk as far as its goal any more takes the way it has')

-- At its last corner, and on any plan whose way it did not know closed, the wave still goes
-- round a line it meets: a second one 42 tiles behind that corner, across its way to a goal
-- at 560, or the line itself, when its base knew only the gun at the goal at 400. A wave that stands under
-- the line by then, or is inside, fights on.
do
  local function met(knows,case,o)
    o=o or {}
    reset()
    f.awaited()
    local post=turret(9,'gun-turret',400,10)
    book({card(50,knows and 560 or 400,0,3)},knows and wall(-600,72) or {post})
    local g=vanilla(5,0,20)
    local wave=gathered(g,0)
    while wave.phase=='staging' do arrive(g,game.tick+100) end
    if knows then
      while wave.steps[wave.step].through do
        move(g,wave.steps[wave.step].to or wave.steps[wave.step].destination)
        complete(g,game.tick+200)
      end
    else
      move(g,{x=262,y=0})
      wave.steps,wave.step=orders.plan_steps(wave,{kind='suppress',corridor=wave.corridor}),1
      wave_steps.advance(wave,2000)
    end
    assert(wave.phase=='dispatched' and not wave.steps[wave.step].through and wave.corridor.kind==(knows and 'around' or 'direct'),
      'the wave has a corner before it')
    local x=g.position.x+42
    if o.worn then wave.march_loss={tick=2100,slots=wave.slots+2,left=wave.slots+2} end
    -- The steps of an older save.
    for _,step in ipairs(o.listens and wave.steps or {}) do
      for _,part in ipairs(step.commands or {step}) do
        if part.type=='go_to' then part.distraction='by_damage' end
      end
    end
    if case=='under fire' then move(g,knows and {x=x-12,y=g.position.y} or {x=290,y=0}) end
    if case=='inside' then wave.inside={position={x=0,y=0},tick=1} end
    local line=wall(-600,72)
    if knows then
      line={}
      for y=-600,120,16 do line[#line+1]=turret(300000+y,'gun-turret',x,y) end
    end
    sightings[wave.id]=line
    waves.poll(2145,{})
    return wave,line
  end
  for _,knows in ipairs{true,false} do
    local wave,line=met(knows)
    assert(wave.corridor.kind=='around' and corners(wave.steps)[1],'the wave attacks the line it met: '..ahead(wave))
    assert(turret_cover.exposure(line,wave.corridor.path)==0,'the way leads into the line')
    for _,id in ipairs(targets_of(wave)) do assert(id==9,'it attacks a turret of the line') end
    assert(wave.corridor.limit<=(knows and 1120 or 800) and deadlines.length(wave.corridor.path)<=wave.corridor.limit,'the wave walks farther than it may')
    -- In a fight it stays, and so does one on its march in the fire once a tenth of it is lost. Before that, and out of
    -- the fire, it goes round the line as well (0.40).
    if not knows then
      for case,o in pairs{['under fire']={},['before the fire']={worn=true}} do
        wave=met(knows,case,o)
        assert(wave.corridor.kind=='around' and corners(wave.steps)[1],'a wave on its march '..case..' attacks the line: '..ahead(wave))
      end
      assert(not met(knows,'under fire',{worn=true}).steps[1].through,'a worn wave looks for a way from the fire')
    end
    for _,case in ipairs{'under fire','inside'} do
      wave=met(knows,case,{listens=true})
      assert(wave.corridor.kind==(knows and 'around' or 'direct') and not wave.steps[wave.step].through and (targets_of(wave)[2] or not knows),'a wave '..case..' leaves the line it fights: '..ahead(wave))
    end
  end
end
print('PASS a wave that meets a line behind its last corner goes round it')

-- A wave on its way through a gap its base filed keeps it: a turret it meets there dies
-- first, also where a way round that turret is open.
do
  reset()
  f.awaited()
  local line={}
  for _,t in ipairs(wall(-600,600)) do
    if math.abs(t.position.y)>=48 then line[#line+1]=t end
  end
  book({card(50,400,0,3)},line)
  base.book.weak_points={{id='300,0',position={x=300,y=0},span=60,seen=0}}
  local g=vanilla(5,0,20)
  local wave=gathered(g,0)
  while wave.phase=='staging' do arrive(g,game.tick+100) end
  wave.corridor=order.corridors(s,wave,game.tick)[1]
  for _,c in ipairs(order.corridors(s,wave,game.tick)) do
    if c.kind=='weak' then wave.corridor=c end
  end
  assert(wave.corridor.kind=='weak','the gap is no way')
  move(g,{x=240,y=0})
  wave.steps,wave.step=orders.plan_steps(wave,{kind='breach',corridor=wave.corridor}),1
  wave_steps.advance(wave,2000)
  -- It has not been through the line yet, wherever this spec put it before.
  wave.inside,wave.track=nil,nil
  local post=turret(9,'gun-turret',345,0)
  sightings[wave.id]={post}
  waves.poll(2145,{})
  assert(not wave.inside and wave.corridor.kind=='weak' and targets_of(wave)[1]==9,'the wave leaves the gap: '..ahead(wave))
end
print('PASS a wave on its way through a gap keeps it')

-- A line without an end: at its weakest place, one gun at 200 instead of two, the wave has no
-- corner before it. Another turret it sees there changes nothing about the place.
do
  reset()
  f.awaited()
  book({card(50,400,0,3)},wall(-600,600,200))
  local g=vanilla(5,0,20)
  local wave=gathered(g,0)
  while wave.phase=='staging' do arrive(g,game.tick+100) end
  while wave.steps[wave.step].type=='go_to' do
    move(g,wave.steps[wave.step].to or wave.steps[wave.step].destination)
    complete(g,game.tick+200)
  end
  local chosen=table.concat(targets_of(wave),',')
  assert(#targets_of(wave)==#wave.corridor.set and #wave.corridor.set<=4,'the wave does not stand at the weakest place')
  local far=turret(7,'gun-turret',g.position.x-29,g.position.y)
  far.reach=1
  sightings[wave.id]={far}
  waves.poll(game.tick+500,{})
  assert(table.concat(targets_of(wave),',')==chosen,'the wave turns on the strong part of the line: '..ahead(wave))
end
print('PASS a wave at the weakest place of a line stays there whatever else it sees')

-- A leg that is no corner itself, on the long way to one: a slow wave. The line goes on, the
-- leg leads elsewhere, and the wave takes the new one at once.
do
  reset()
  f.awaited()
  local line={}
  for y=-1400,760,16 do line[#line+1]=turret(200000+y,'gun-turret',700,y) end
  local known,new={},{}
  for _,t in ipairs(line) do table.insert(t.position.y<=600 and known or new,t) end
  book({card(50,1300,0,3)},known)
  local g=vanilla(5,0,20)
  for _,u in ipairs(g.members) do u.prototype.speed=.08 end
  local wave=gathered(g,0)
  while wave.phase=='staging' do arrive(g,game.tick+100) end
  move(g,{x=300,y=200})
  wave.steps,wave.step=orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}),1
  wave_steps.advance(wave,5000)
  wave.completed=5000
  assert(wave.corridor.kind=='around' and not wave.steps[1].to,'the first leg leads to a corner itself')
  sightings[wave.id]=new
  waves.poll(5200,{})
  local leg=wave.steps[wave.step].destination
  assert(g.command.destination.x==leg.x and g.command.destination.y==leg.y,'the wave walks on on the old leg')
end
print('PASS a re-planned leg on the way to a corner starts at once')

-- A save of the version before: what a wave weighed goes, what it walks stays its plan and
-- is planned again like any other.
do
  local wave=under_way()
  wave.planned={tick=0,target=wave.target,corridors={}}
  wave.corridor.near=nil
  wave.siege={step=wave.steps[wave.step],from=2000,last=2000,lows={}}
  waves.migrate()
  assert(wave.planned==nil and not wave.siege and wave.corridor.kind=='around','the migration keeps what the wave weighed')
  sightings[wave.id]=wall(88,120)
  waves.poll(2145,{})
  assert(corners(wave.steps)[1].y>120,'the migrated wave does not plan again')
end
print('PASS the migration drops the corridors a wave weighed')

-- On its walk to the staging point. The base knows the line as far as y = 0 and a way round
-- that end: the line goes on to 72 across the walk, and the wave stages anew beyond it, at
-- most twice; then it walks on to the same point round what it knows. A called clutch does
-- that at once. Nothing changes for a turret off the walk, nor for a line the base knew
-- nothing of: the wave attacks that one (scene blind of engine-calls).
do
  local function walking(known)
    reset()
    f.awaited()
    book({card(50,400,0,3)},known)
    local g=vanilla(5,0,20)
    local wave=gathered(g,0)
    assert(wave.phase=='staging','the wave does not walk to a staging point')
    return wave,g
  end
  local function walk(wave)
    local path={wave.group.position}
    for i=wave.step,#wave.steps do path[#path+1]=wave.steps[i].to or wave.steps[i].destination end
    return path
  end
  local line=wall(-600,0)
  local wave,g=walking(line)
  local old=wave.staging
  assert(old.y>0 and old.y<72,'the first corner lies at '..old.y)
  move(g,{x=old.x-30,y=old.y-10})
  local before=#g.log
  sightings[wave.id]={turret(7,'gun-turret',320,-40)}
  waves.poll(1000,{})
  assert(#g.log==before and wave.staging==old,'a turret of the line off the walk moves the staging point')
  local rest=wall(16,72)
  sightings[wave.id]=rest
  waves.poll(1135,{})
  assert(wave.phase=='staging' and wave.restaged==1 and #g.log==before+1 and wave.staging.y>=72+18+12,
    'the wave walks on to the old staging point: '..wave.staging.y)
  assert(turret_cover.exposure(rest,walk(wave))==0,'its new walk leads into the line')
  -- Moved twice already, and a called clutch: a new walk to the same point.
  for _,case in ipairs{'moved twice','clutch'} do
    wave,g=walking(wall(-600,0))
    old=wave.staging
    move(g,{x=old.x-60,y=old.y-10})
    if case=='clutch' then wave.clutch={} else wave.restaged=2 end
    before=#g.log
    sightings[wave.id]=wall(16,72)
    waves.poll(1000,{})
    assert(wave.staging==old and wave.restaged==(case~='clutch' and 2 or nil),'the '..case..' wave chooses another point')
    local path=walk(wave)
    assert(#g.log==before+1 and path[#path].x==old.x and path[#path].y==old.y,'the '..case..' wave does not look at its walk again')
  end
  -- A line nobody knew.
  wave,g=walking({})
  move(g,{x=262,y=0})
  before=#g.log
  sightings[wave.id]=wall(-600,72)
  waves.poll(1000,{})
  assert(#g.log==before and not wave.restaged,'a wave that knew nothing of the line turns before it')
end
print('PASS a wave stages anew when a line its base knows goes on across its walk')

-- The strike of a wave that avoided the line keeps out of the fire beside its goal: its radius ends at the nearest
-- seen reach, but never holds less than the building and the member that comes nearest to
-- it. A goal under fire itself is fought for with all 16 tiles, and so is one far from any.
-- What it left standing is razed within the same radius.
do
  prototypes.entity['assembling-machine-1']={name='assembling-machine-1',type='assembling-machine',radius=1.5}
  local function strike(defenses,ranges)
    reset()
    f.awaited()
    local goal=card(50,200,0,3)
    book({goal},defenses)
    local g=vanilla(5,0,#ranges)
    for i,u in ipairs(g.members) do
      u.prototype.attack_parameters.range=ranges[i]
      if ranges[i]>1 then u.name='small-spitter' end
    end
    local wave=gathered(g,0)
    wave.corridor={kind='weak'}
    return orders.strike_at(wave,{x=200,y=0}).radius,wave,goal
  end
  for _,case in ipairs{{{},{1},16},{{turret(1,'gun-turret',200,50)},{1},16},{{turret(1,'gun-turret',200,27)},{1},9},
      {{turret(1,'gun-turret',200,27),turret(2,'gun-turret',226,0)},{1},8},{{turret(1,'gun-turret',200,19)},{1},3},
      {{turret(1,'gun-turret',200,19)},{13,1},3},{{turret(1,'gun-turret',200,19)},{13},15},
      {{turret(1,'gun-turret',200,17)},{1},16},{{turret(1,'gun-turret',200,17),turret(2,'gun-turret',200,27)},{1},16}} do
    local radius=strike(case[1],case[2])
    assert(radius==case[3],'a strike of '..radius..' tiles, not '..case[3])
  end
  -- A wave that attacks head-on or from a flank strikes with all 16 tiles; so does not one
  -- that came through a hole or round an end, or was called to a breach.
  local _,wave=strike({turret(1,'gun-turret',200,27)},{1,1,1})
  local function radius(kind,field,value)
    wave.corridor,wave.inside,wave.breach=kind and {kind=kind},nil,nil
    if field=='avoided' then wave.corridor.avoided=value elseif field then wave[field]=value end
    return orders.strike_at(wave,{x=200,y=0}).radius
  end
  for _,kind in ipairs{'direct','left','right','peripheral'} do
    assert(radius(kind)==16,kind..': the wave holds back from the fire beside its goal')
    assert(radius(kind,'inside',{})==9 and radius(kind,'breach',{})==9 and radius(kind,'avoided',true)==9,
      kind..': a wave that came past the line strikes into it')
  end
  assert(radius()==16 and radius('around')==9 and radius('weak')==9)
  -- Every strike of a plan, and what it leaves.
  wave.corridor={kind='around'}
  for _,option in ipairs(order.options(s,wave,0)) do
    if option.kind~='merge' then
      local steps=orders.plan_steps(wave,option)
      local last=steps[#steps].commands and steps[#steps].commands[#steps[#steps].commands] or steps[#steps]
      assert(last.strike and last.radius==9,option.kind..': the plan strikes with '..tostring(last.radius))
    end
  end
  local looked={}
  local look=contacts.look
  contacts.look=function(_,sighting) looked[sighting.id]=true return false end
  base.book.cards[2],base.book.cards[3]=card(51,206,0,1),card(52,212,0,1)
  orders.left_standing(s,wave,orders.strike_at(wave,{x=200,y=0}))
  contacts.look=look
  assert(looked[50] and looked[51] and not looked[52],'the wave razes what lies outside its strike')
end
-- It stays one that came past the line when it goes on to its next target.
do
  reset()
  f.awaited()
  local first,second=card(50,200,0,3),card(51,200,40,2)
  book({first,second},{turret(1,'gun-turret',232,40)})
  for kind,expected in pairs{around=true,direct=false} do
    local g=vanilla(5,0,5)
    local wave=gathered(g,0)
    move(g,{x=200,y=0})
    wave.phase,wave.sent,wave.inside='dispatched',true,nil
    wave.corridor={kind=kind,path={{x=0,y=0},{x=100,y=0},{x=200,y=0}},set={}}
    orders.give_up(wave,{raze=true,target_id=50})
    local option=orders.further(s,wave,900)
    assert(option and option.target.card==second,'the case needs a next target')
    local steps=orders.take(wave,option)
    assert(wave.corridor.kind=='peripheral' and (wave.corridor.avoided==true)==expected,kind..': the wave forgot how it came')
    assert(steps[#steps].radius==(expected and 14 or 16),kind..': the next strike has '..steps[#steps].radius..' tiles')
  end
end
print('PASS a strike keeps out of the reach beside it for a wave that avoided the fire')

-- A fight at nothing but walls goes stale like a walk: after 3,600 ticks the next order
-- follows, and the second time in a row the wave goes home. A group that digs its way in
-- fights on while its walls fall; a building or a turret that takes harm gives the time
-- again, and every wall that falls 300 ticks.
do
  local D=defines.group_state
  -- The wave scratches at walls from 915 on, one after another down by so much in a slot; at
  -- 3000 it harms something else. Returns the tick its order changed, and the wave.
  local function dig(by,kind)
    reset()
    f.awaited()
    book({card(50,200,0,3)},{})
    local g=vanilla(5,0,6)
    local wave=gathered(g,0)
    wave.phase,wave.sent,wave.arrival='dispatched',true,nil
    -- A strike at walls ends at once (attack_chain_spec): these are attacks on two buildings behind them.
    turret(50,'gun-turret',200,0)
    turret(51,'gun-turret',240,0)
    wave.steps,wave.step={},1
    for i,x in ipairs{200,240} do
      wave.steps[i]={type='attack',target_id=49+i,name='gun-turret',position={x=x,y=0},surface='nauvis',distraction='by_enemy',raze=true}
    end
    wave_steps.advance(wave,900)
    wave.completed=900
    local health,id,fell,first=350,7000,0
    for tick=915,18000,15 do
      -- A fight that is called off goes on in a new group.
      wave.group.state=D.attacking_target
      health=health-by
      wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=id,type=id%2==0 and 'wall' or 'gate',position={x=180,y=0},prototype={}},
        final_damage_amount=by,final_health=health,tick=tick}
      if health<=0 then health,id,fell=350,id+1,fell+1 end
      if kind and tick==3000 then
        wave_watch.hit{cause=wave.group.members[1],entity={valid=true,unit_number=6000,type=kind,position={x=180,y=0},prototype={}},final_damage_amount=10,final_health=50,tick=tick}
      end
      waves.poll(tick,{})
      if not first and wave.step>1 then first=tick end
      if wave.phase=='home' then return first,wave,fell,tick end
    end
    return first,wave,fell
  end
  local first,wave,_,home=dig(1)
  -- The first of those walls falls in the second order's time.
  assert(first==915+3600 and home==first+15+3600+300 and wave.stale==2,'scratching at a wall holds the wave until '..tostring(first)..' and '..tostring(home))
  -- A wall every 1,755 ticks: two fall in time, and put it off by 300 each.
  local put_off,_,fell=dig(3)
  assert(put_off==915+3600+600 and fell>=2,'two walls that fall put it off until '..tostring(put_off))
  for _,kind in ipairs{'assembling-machine','ammo-turret'} do
    assert((dig(1,kind))==3000+3600+300,'harm to a '..kind..' does not count')
  end
  first,wave=dig(40)
  assert(not first and wave.phase=='dispatched','a wave that digs its way in was called off at '..tostring(first))
end
print('PASS a fight at walls alone goes stale, one that gets through them does not')
