-- A wave on its way is deaf, and the Director answers for it (0.40, campaign/wave_march): the first bullet no longer
-- ends the plan of every animal by itself. The way and the guns are those of the live game of 2026-12-23: from the base
-- in the east round the north end of a wall, with guns behind it.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={['fed-role-units']={value='off'}}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
local registered=0
script.register_on_object_destroyed=function() registered=registered+1 return registered end
prototypes.mod_data={['fed-turret-priors']=f.priors}
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 400 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}
-- The gun of a mod with a range that nobody plans by. The artillery of the game has a type of its own and no attack.
prototypes.entity['far-turret']={name='far-turret',type='ammo-turret',get_max_health=function() return 400 end,
  attack_parameters={cooldown=200,damage_modifier=1,ammo_categories={'bullet'},range=224,min_range=0,turn_range=1}}
prototypes.entity['artillery-turret']={name='artillery-turret',type='artillery-turret',get_max_health=function() return 2000 end}
prototypes.entity['artillery-wagon']={name='artillery-wagon',type='artillery-wagon',get_max_health=function() return 600 end}

local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_march=require('campaign.wave_march')
local wave_dig=require('campaign.wave_dig')
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local chain=require('campaign.wave_chain')
local notes=require('campaign.wave_notes')
local engagements=require('field.engagements')
local bases=require('field.bases')
local s=engagements.state()
local G,C,D=defines.group_state,defines.command,defines.distraction

local home=f.entity('unit-spawner','biter-spawner',128,-70,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

local function unit(name,x,y)
  local u=f.entity('unit',name,x,y,f.enemy)
  u.commandable={}
  u.prototype.attack_parameters=name=='small-spitter' and {cooldown=100,damage_modifier=12,range=13}
    or {cooldown=35,damage_modifier=1,range=1,ammo_type={action={{type='direct',action_delivery={{type='instant',
      target_effects={{type='damage',damage={amount=7,type='physical'}}}}}}}}}
  return u
end
local function move(g,x,y)
  g.position={x=x,y=y}
  for _,u in ipairs(g.members) do u.position={x=x,y=y} end
end
local function gun(x,y,name)
  local e=f.entity('ammo-turret',name or 'gun-turret',x,y,f.player)
  e.prototype=prototypes.entity[e.name]
  return e
end
local function sighting(e) return {id=e.unit_number,name=e.name,type=e.type,position={x=e.position.x,y=e.position.y},reach=18,seen=0} end
local pole=f.entity('electric-pole','small-electric-pole',-18.5,-31.5,f.player)
local card={id=pole.unit_number,name=pole.name,kind=pole.type,position={x=-18.5,y=-31.5},seen=0,purpose_rank=2}
local guns={gun(9,-55),gun(6,-57),gun(6,-54)}
local STEPS={{72,-72},{40,-104},{24,-104},{8,-104},{-1,-96}}

-- A wave that was sent, on the leg to the second corner of its way, with a support group when it has spitters.
local function marching(o)
  o=o or {}
  wave_steps.dissolve_all('disabled')
  storage.fed_wave_log,storage.fed_breaches=nil,nil
  for _,e in ipairs(guns) do e.valid=true end
  local known={}
  for i,e in ipairs(guns) do known[i]=sighting(e) end
  base.book.cards,base.book.defenses,base.book.traps={card},known,nil
  local g=f.map.create_unit_group{position={x=72,y=-72},force=f.enemy}
  for _=1,o.biters or 30 do g.add_member(unit('small-biter',72,-72)) end
  for _=1,o.spitters or 0 do g.add_member(unit('small-spitter',72,-72)) end
  local wave=wave_registry.register(g,base.id,0)
  g.state=G.moving
  wave.staging={x=100,y=-70}
  wave.target={kind='sector',card=card,sector='s',goal={x=card.position.x,y=card.position.y}}
  local path={{x=128,y=-70},{x=100,y=-70}}
  for _,p in ipairs(STEPS) do path[#path+1]={x=p[1],y=p[2]} end
  path[#path+1]=wave.target.goal
  wave.corridor=require('campaign.wave_staging').corridor(base,path,order.seen(s,wave),7)
  wave.corridor.kind,wave.corridor.limit='around',600
  wave.corridor.set,wave.corridor.estimate={},{focus={}}
  wave.plan='direct'
  wave.steps,wave.step=orders.plan_steps(wave,{kind='direct',corridor=wave.corridor}),1
  while (wave.steps[wave.step].to or {}).x~=40 do wave.step=wave.step+1 end
  wave.phase,wave.dispatch_slots,wave.way='dispatched',wave.slots,{position={x=-1,y=-96},slots=wave.slots}
  wave_steps.leave(wave,0)
  move(wave.group,60,-84)
  return wave
end
-- A member of the group is hit by the building or by somebody.
local function shoot(wave,cause,tick,group)
  local u=(group or wave.group).members[1]
  notes.hit({entity=u,cause=cause,tick=tick,original_damage_amount=5,final_damage_amount=5,damage_type={name='physical'}},group or wave.group)
end
local function lose(wave,n,tick)
  for _=1,n do
    local g=wave.group
    local u=g.members[#g.members]
    waves.entity_died{entity=u,damage_type={name='physical'},tick=tick}
    table.remove(g.members)
    u.valid=false
  end
end
-- The slots of the wave alone, from tick to tick: it moves that far in each.
local function slots(wave,from,to,dx)
  for tick=from,to,15 do
    game.tick=tick
    if dx then move(wave.group,wave.group.position.x+dx,wave.group.position.y) end
    wave_dig.watch(wave,tick)
    wave_march.watch(wave,tick)
  end
end
-- The same with all that a slot does.
local function polls(wave,from,to,dx)
  for tick=from,to,15 do
    game.tick=tick
    if dx then move(wave.group,wave.group.position.x+dx,wave.group.position.y) end
    waves.poll(tick,{})
  end
end
local function events(wave)
  local list={}
  for _,row in ipairs(require('campaign.wave_log').rows().waves) do
    if row.id==wave.id then for _,e in ipairs(row.events or {}) do list[#list+1]=e.what end end
  end
  return table.concat(list,' ')
end
local function log_it(wave) require('campaign.wave_log').sent(wave,nil,{},nil,nil,0) end

-- Which walks are deaf: those of a sent wave, to its staging point, over its corners and to a push, of the front and the
-- support group. Not the walk to a staging point before it was sent, a hold or a march on a trail (ruling N-8).
do
  local wave=marching{spitters=10}
  for _,step in ipairs(wave.steps) do
    if step.type=='go_to' then assert(step.distraction=='none','a leg of the plan listens to every bullet') end
  end
  assert(wave.group.command.distraction==D.none and orders.marches(wave))
  local support=wave.support.group.command
  assert(support.type==C.go_to_location and support.distraction==D.none,'the support group listens on its walk')
  assert(orders.walk(wave,{x=100,y=0},'by_damage')[1].distraction=='by_damage')
  orders.hold(wave,{})
  assert(wave.steps[1].distraction=='by_damage','a hold is deaf')
  local direct=order.approaches(s,wave,{},0).direct
  local steps=orders.plan_steps(wave,{kind='direct',corridor=direct})
  assert(steps[#steps].type=='compound' and steps[#steps].commands[1].distraction=='none' and steps[#steps].commands[2].distraction=='by_enemy',
    'the walk in a compound order listens, or its strike is deaf')
  -- It is on its march in the first part of such an order, and not in the attack.
  wave.phase,wave.steps,wave.step,wave.corridor='dispatched',steps,#steps,direct
  wave.staging={x=128,y=-70}
  move(wave.group,128,-70)
  assert(orders.marches(wave),'the walk of a compound order is no march')
  move(wave.group,direct.staging.x-10,direct.staging.y+10)
  assert(not orders.marches(wave),'the attack of a compound order is a march')
  -- A widening has no walk of its own before it, a push the legs through the hole.
  local push=wave_steps.breach_steps(wave,{kind='push',position={x=0,y=0},way={{x=20,y=-40}}})
  assert(push[1].distraction=='none' and push[#push].distraction=='by_enemy')
  local far=orders.strike(wave,{type='attack_area',destination={x=2000,y=0},radius=16})
  assert(#far>1 and far[1].distraction=='none','a leg before a strike listens')
  local strike={kind='peripheral',set={},estimate={focus={}},path={{x=60,y=0},{x=60,y=0},{x=2000,y=0}}}
  far=orders.plan_steps(wave,{kind='peripheral',corridor=strike,target={kind='sector'}})
  assert(#far>1 and far[1].distraction=='none','a leg to a target beside listens')
  -- The way home and the walk away from a staging point are no march, though they are deaf.
  wave=marching()
  wave.phase='home'
  assert(not orders.marches(wave),'the way home is a march')
  -- The support group gets the same walk again when it is to listen.
  wave=marching{spitters=10}
  chain.follow(wave_registry.state(),wave,0)
  local group=wave.support.group
  local before=#group.log
  chain.follow(wave_registry.state(),wave,15)
  assert(#group.log==before)
  wave.answers=true
  chain.follow(wave_registry.state(),wave,30)
  assert(#group.log==before+1 and group.command.distraction==D.by_damage,'the support group stays deaf')
end
print('PASS the walks of a wave that was sent are deaf, for the front and its support group')

-- One bullet, or many that cost little: it walks on, whatever it knows, with the order it has.
do
  local wave=marching{spitters=10}
  local front=#wave.group.log
  for tick=15,600,15 do
    shoot(wave,guns[1],tick)
    slots(wave,tick,tick,-.5)
  end
  assert(#wave.group.log==front and not wave.broke,'a bullet changes the order of the front')
  chain.follow(wave_registry.state(),wave,600)
  assert(wave.support.group.command.distraction==D.none,'a bullet opens the ears of the support group')
  lose(wave,3,600)
  slots(wave,615,615,-.5)
  assert(not wave.broke,'less than a tenth ends the way')

  -- What it lost long after the last shot, and a tenth of what is left of a wave that was twice as large.
  wave=marching()
  move(wave.group,8,-38)
  shoot(wave,guns[1],15)
  slots(wave,15,15)
  lose(wave,4,300)
  slots(wave,300,300,1)
  assert(not wave.broke,'a shot of long ago counts')
  wave=marching()
  wave.dispatch_slots=60
  move(wave.group,8,-38)
  slots(wave,15,15)
  lose(wave,4,20)
  shoot(wave,guns[1],20)
  slots(wave,30,30,1)
  assert(not wave.broke,'the tenth is not one of what it left with')
end
print('PASS a wave under fire keeps its way')

-- A tenth of it is lost. While it gets on and its walk leads out of the fire within 24 tiles it walks on; where it does
-- not, or stands, it breaks in: one order for all, the guns that have it under fire first, once.
do
  local function worn(x,y,o)
    local wave=marching(o)
    log_it(wave)
    move(wave.group,x,y)
    slots(wave,15,15)
    shoot(wave,guns[1],20)
    lose(wave,4,20)
    return wave
  end
  -- 24 tiles north of the guns in the west, on its way out to (40,-104).
  local wave=worn(20,-66)
  slots(wave,30,30,1)
  assert(not wave.broke,'a wave that is nearly out of the fire turns on the guns')
  -- The same place, but nobody has moved for 60 ticks.
  slots(wave,45,75)
  shoot(wave,guns[1],80)
  slots(wave,90,90)
  assert(wave.broke==90,'a wave that stands in the fire waits for its end')

  -- Nor does it wait while it only bites at a wall there.
  wave=worn(20,-66)
  for tick=30,75,15 do
    wave.struck=tick
    slots(wave,tick,tick)
  end
  assert(wave.broke==75,'a wave that bites at a wall in the fire waits for its end')

  -- Out of the fire means all of it, not its centre; and a walk that ends within the tiles leads to its attack.
  wave=marching()
  local function out(from,to)
    move(wave.group,from[1],from[2])
    wave.steps,wave.step={{type='go_to',destination={x=to[1],y=to[2]},distraction='none'},{type='attack_area'}},1
    return orders.leaves(s,wave,24)
  end
  assert(not out({30,-65},{30,20}),'a walk three tiles beside the reach is clear of it')
  assert(out({9,-50},{9,-38}),'a walk that ends in the fire within the tiles goes on')
  wave.steps={{type='compound',commands={{type='go_to',destination={x=9,y=-38}},{type='attack_area'}}}}
  assert(orders.leaves(s,wave,24),'nor does the walk of a compound order')
  assert(not out({9,-70},{9,0}),'a walk through the fire goes on for ever')
  -- A support group on an attack of its own goes there, not to its front.
  for _,row in ipairs{{0,-60,true},{-100,0,false}} do
    assert(out({9,-70},{9,row[1]})==not row[3])
    local support={group=wave.group,step={type='attack_area',destination={x=9,y=row[2]}}}
    assert(orders.leaves(s,wave,24,support)==row[3],'the attack of the support group at '..row[2])
  end

  -- Deep in the fire, with its spitters.
  wave=worn(8,-38,{spitters=10})
  local old,support=wave.group,wave.support
  wave.group.state=G.attacking_distraction
  move(support.group,9,-37)
  slots(wave,30,30,1)
  assert(wave.broke==30 and not wave.way,'a wave that lost a tenth walks on through the fire')
  assert(wave.group~=old and wave.group.command.type==C.attack and wave.group.command.distraction==D.none and wave.group.command.target==guns[3],
    'it does not break in at the gun that holds it')
  assert(wave.support.from.x==wave.group.position.x and wave.support.followed==30,'the support group follows the old way')
  local rows={}
  for i,step in ipairs(wave.steps) do rows[i]=step.type..(step.target_id and '' or ' '..step.destination.x) end
  local once={}
  for _,step in ipairs(wave.steps) do
    assert(not (step.target_id and once[step.target_id]),'it goes at a gun twice')
    once[step.target_id or 0]=true
  end
  assert(rows[#rows]=='attack_area -18.5' and rows[#rows-1]=='attack','it breaks in for nothing: '..table.concat(rows,', '))
  assert(events(wave)=='breaks_in','the wave log does not know that it broke in: '..events(wave))
  -- After that it is an attack like any other: no second time, and its walks listen.
  assert(orders.strike(wave,{type='attack_area',destination={x=-18.5,y=-31.5},radius=16},{{x=100,y=-100}})[1].distraction=='by_damage')
  local before=#wave.group.log
  lose(wave,8,40)
  shoot(wave,guns[1],40)
  slots(wave,45,45,1)
  assert(#wave.group.log==before and wave.broke==30,'it breaks in twice')

  -- Only its spitters are under fire: the gun that has them is the first all the same.
  wave=worn(60,-84,{spitters=10})
  move(wave.support.group,-10,-70)
  local far=base.book.defenses
  far[#far+1]=sighting(gun(-14,-72))
  wave.steps[wave.step].to,wave.steps[wave.step].destination=nil,{x=9,y=-54}
  wave.group.position={x=20,y=-50}
  slots(wave,30,30,-1)
  local seen={}
  for _,step in ipairs(wave.steps) do seen[step.target_id or 0]=true end
  assert(wave.broke and seen[far[#far].id],'the gun that fires at the spitters is left out')

  -- The tenth counts within 900 ticks.
  wave=marching()
  move(wave.group,8,-38)
  slots(wave,15,15)
  lose(wave,2,20)
  slots(wave,915,915,1)
  lose(wave,2,920)
  shoot(wave,guns[1],920)
  slots(wave,930,930,1)
  assert(not wave.broke,'losses of long ago count')
  lose(wave,1,940)
  shoot(wave,guns[1],940)
  slots(wave,945,945,1)
  assert(wave.broke==945,'a tenth in 900 ticks does not count')
end
print('PASS a wave that lost a tenth under fire breaks in once, with one order, unless it is nearly out')

-- A wave whose plan leads through a hole breaks in at a gun it meets before that, and goes on through the hole: the
-- straight way to its target would lead it along the line. The guns on its way there come first, from where it stands.
-- Where a gun it knows covers the hole it is none any more.
do
  local function broken(covered)
    local wave=marching()
    local staging,hole={x=2,y=-78},{x=-1,y=-96}
    local c={kind='weak',weak_point={position=hole,radius=16},staging=staging,path={{x=128,y=-70},staging,hole,wave.target.goal},
      near={},exposure=0,set={},estimate={focus={}}}
    wave.plan,wave.corridor,wave.way='breach',c,{position=hole,slots=wave.slots}
    wave.steps=orders.plan_steps(wave,{kind='breach',corridor=c})
    wave.step=#wave.steps
    local behind=sighting(gun(-12,-72))
    base.book.defenses[4]=behind
    if covered then base.book.defenses[5]=sighting(gun(-1,-112)) end
    move(wave.group,20,-66)
    slots(wave,15,15)
    shoot(wave,guns[1],20)
    lose(wave,4,20)
    slots(wave,30,60)
    shoot(wave,guns[1],70)
    slots(wave,75,90)
    assert(wave.broke,'a wave that stands in the fire waits for its end')
    local rows,at={},{}
    for i,step in ipairs(wave.steps) do
      rows[i]=step.type..(step.target_id and '' or ' '..step.destination.x)
      at[step.target_id or 0]=i
    end
    return wave,rows,at[guns[2].unit_number],at[behind.id]
  end
  local wave,rows,near,behind=broken()
  assert(rows[1]=='attack' and rows[#rows-1]=='attack_area -1' and rows[#rows]=='attack_area -18.5',
    'it forgets the hole it was sent through: '..table.concat(rows,', '))
  assert(near and behind and near<behind,'it leaves out a gun on its way, or goes for the far one first')
  assert(wave.corridor.weak_point and wave.way,'its plan does not lead through the hole any more')
  wave,rows=broken(true)
  assert(rows[1]=='attack' and rows[#rows-1]=='attack' and not (wave.corridor.weak_point or wave.way),
    'it goes through a hole that a gun covers: '..table.concat(rows,', '))
end
print('PASS a wave that breaks in before the hole of its plan goes on through that')

-- Its spitters in the fire alone, while the front walks on far from there: the same two questions are asked for them.
do
  -- They walk that far in a slot from their place, on an order to go there, and lose one in every fourth slot.
  local function alone(o)
    local wave=marching{biters=39,spitters=13}
    local group=wave.support.group
    move(group,o.at[1],o.at[2])
    wave.support.step=o.to and {type='go_to',destination={x=o.to[1],y=o.to[2]},radius=8,distraction='none'}
    local front=o.front or {100,-104}
    move(wave.group,front[1],front[2])
    for tick=15,720,15 do
      game.tick=tick
      if wave.broke then break end
      move(group,group.position.x+(o.dx or 0),group.position.y+(o.dy or 0))
      if o.hits~=false and (group.position.x-9)^2+(group.position.y+55)^2<18^2 then
        shoot(wave,guns[1],tick,group)
        if tick%(o.every or 60)==0 then
          local u=group.members[#group.members]
          waves.entity_died{entity=u,damage_type={name='physical'},tick=tick}
          table.remove(group.members)
          u.valid=false
        end
      end
      slots(wave,tick,tick,-1)
    end
    return wave,#group.members
  end
  local wave,left=alone{at={12,-66},to={40,-104}}
  assert(wave.broke and left==7,'the spitters die deaf while the front walks on: '..left..' of 13 left')
  wave,left=alone{at={10,-50},to={40,-104},dx=1,dy=-1.5,every=15}
  assert(left<=4 and not wave.broke,'spitters that get out of the fire are held in it')
  -- What they have before them is the way behind their front, and not that of the front alone.
  wave,left=alone{at={9,-72},to={9,-20},dy=1.5,every=15}
  assert(wave.broke and left>=6,'spitters on a way through the fire walk on: '..left..' of 13 left')
  wave,left=alone{at={9,-72},front={30,-20},dy=1.5,every=15}
  assert(wave.broke and left>=6,'spitters on their way through the fire to their front walk on: '..left..' of 13 left')
  -- Only the front is under fire, or the spitters were long ago: they may stand and wait.
  wave=marching{spitters=10}
  move(wave.group,20,-66)
  move(wave.support.group,9,-50)
  slots(wave,15,15)
  wave.fire={support=20}
  for tick=240,300,15 do
    lose(wave,2,tick)
    shoot(wave,guns[1],tick)
    slots(wave,tick,tick,1)
  end
  assert(orders.worn(wave) and wave.fire.support==20 and not wave.broke,'spitters that nobody fires at hold their front in the fire')
end
print('PASS the spitters of a wave do not die in the fire alone')

-- A gun that reaches farther than its members see is in no notes, and the wave looks clear of every fire. What hits it
-- twice where nothing it knows reaches anybody of it says otherwise; once, it was the last shot of a gun it has just left.
do
  local wave=marching{biters=52}
  base.book.defenses={}
  local far=gun(20,-50)
  wave.steps,wave.step={{type='go_to',destination={x=-400,y=-100},distraction='none',through=true},{type='attack_area',destination={x=-400,y=-100},distraction='by_enemy',radius=16}},1
  move(wave.group,60,-100)
  for tick=15,600,15 do
    if wave.broke then break end
    game.tick=tick
    move(wave.group,wave.group.position.x-3,-100)
    shoot(wave,far,tick)
    lose(wave,2,tick)
    polls(wave,tick,tick)
  end
  assert(wave.broke and not notes.of(wave).defenses[1] and wave.slots>=40,'a wave dies under a gun it does not see: '..wave.slots..' of 52 left')
  assert(wave.steps[1].type=='attack_area' and wave.group.command.distraction~=D.none,'it does not go at its target')
  far.valid=false

  for _,shots in ipairs{1,2} do
    wave=marching()
    move(wave.group,20,-66)
    slots(wave,15,15)
    shoot(wave,guns[1],20)
    lose(wave,4,20)
    move(wave.group,40,-90)
    slots(wave,30,30)
    if shots==2 then shoot(wave,guns[1],40) end
    slots(wave,45,180,1)
    assert((wave.broke~=nil)==(shots==2),shots..' shots from beyond every reach: it broke in at '..tostring(wave.broke))
  end
  -- Two that lie farther apart are two last shots.
  wave=marching()
  move(wave.group,40,-90)
  slots(wave,15,15)
  wave.dispatch_slots=10
  for tick=20,260,240 do
    lose(wave,2,tick)
    shoot(wave,guns[1],tick)
    slots(wave,tick+10,tick+100,1)
    assert(not wave.broke,'the last shot of another gun counts')
  end
end
print('PASS a wave breaks in under a gun that it does not see')

-- The count starts anew once no gun has hit it for 200 ticks: what it lost at one gun is no part of the tenth at the next.
do
  local wave=marching{biters=52}
  local first,second=gun(-90,-100),gun(-200,-100)
  base.book.defenses={sighting(first),sighting(second)}
  notes.of(wave).defenses={sighting(first),sighting(second)}
  wave.steps,wave.step={{type='go_to',destination={x=-2000,y=-110},distraction='none',through=true},{type='attack_area',destination={x=-2000,y=-110},distraction='by_enemy',radius=16}},1
  move(wave.group,-60,-110)
  local tick,hits=0,{[first]=0,[second]=0}
  while wave.group.position.x>-240 do
    tick=tick+15
    move(wave.group,wave.group.position.x-3,-110)
    for turret,n in pairs(hits) do
      if math.abs(turret.position.x-wave.group.position.x)<15 then
        shoot(wave,turret,tick)
        hits[turret]=n+1
        -- Six slots of 52 at the first, one at the second.
        if n<(turret==first and 6 or 1) then lose(wave,1,tick) end
      end
    end
    slots(wave,tick,tick)
    assert(not (wave.broke and hits[second]==0),'it breaks in at the first gun, which it leaves')
  end
  assert(hits[second]>0 and not wave.broke,'one bullet of the next gun ends the way of a wave that got out of the fire of the first')

  -- But a quarter of it lost on one march counts, however many guns took part, each less than a tenth.
  wave=marching{biters=52}
  local row={}
  for i=1,12 do row[i]=gun(-90*i,-100) end
  base.book.defenses={}
  for i,turret in ipairs(row) do base.book.defenses[i],notes.of(wave).defenses[i]=sighting(turret),sighting(turret) end
  wave.steps,wave.step={{type='go_to',destination={x=-2000,y=-110},distraction='none',through=true},{type='attack_area',destination={x=-2000,y=-110},distraction='by_enemy',radius=16}},1
  move(wave.group,-20,-110)
  local at,lost={},0
  for slot=1,400 do
    move(wave.group,wave.group.position.x-3,-110)
    for i,turret in ipairs(row) do
      if not wave.broke and math.abs(turret.position.x-wave.group.position.x)<15 then
        shoot(wave,turret,slot*15)
        at[i]=(at[i] or 0)+1
        if at[i]<=5 then lose(wave,1,slot*15) lost=lost+1 end
      end
    end
    if not wave.broke then slots(wave,slot*15,slot*15) end
  end
  assert(wave.broke and lost>=13 and lost<=16,'a deaf wave dies gun by gun: '..lost..' of 52 lost')
end
print('PASS the losses at one gun do not count at the next')

-- A wave at a breach goes on with what it was to attack there.
do
  local wave=marching()
  wave.phase,wave.plan='breach',nil
  wave.breach={entry=1,point={x=0,y=-20},from={x=60,y=-60},type='wall',near={},done={},pushed=true}
  wave.steps,wave.step=wave_steps.breach_steps(wave,{kind='push',position={x=-10,y=0},way={{x=30,y=-40},{x=5,y=-22}}}),1
  wave_steps.advance(wave,0)
  move(wave.group,8,-38)
  slots(wave,15,15)
  lose(wave,4,20)
  shoot(wave,guns[1],20)
  slots(wave,30,30,-.5)
  if not wave.broke then slots(wave,45,105) shoot(wave,guns[1],110) slots(wave,120,120) end
  local last=wave.steps[#wave.steps]
  assert(wave.broke and wave.phase=='breach' and last.type=='attack_area' and last.destination.x==-10 and wave.steps[1].target_id==guns[3].unit_number
    and not wave.steps[1].plan and wave.way,'a wave at a breach forgets its push')
end
print('PASS a wave at a breach breaks in to its push')

-- A gun that nobody knew: the member it hits sees it, far from the middle of the wave, and the wave bends round it at
-- once. Through the poll, whose full check looks from the middle in every slot of up to four waves.
do
  local wave=marching()
  wave.replanned=nil
  local sixth=gun(18,-95)
  local member=wave.group.members[1]
  local looks,scan,intel=0,nil,require('field.intelligence')
  scan=intel.wave_scan
  intel.wave_scan=function(own,unit,...)
    if unit==member then looks=looks+1 end
    return scan(own,unit,...)
  end
  local function hit(tick)
    member.position={x=sixth.position.x+16,y=sixth.position.y}
    shoot(wave,sixth,tick)
  end
  move(wave.group,56,-90)
  polls(wave,15,15)
  assert(not notes.of(wave).defenses[1],'the middle of the wave sees the gun')
  hit(20)
  assert(wave.fire.unknown==member)
  looks=0
  local before=#wave.group.log
  polls(wave,30,30)
  assert(looks==1 and not wave.fire.unknown and #wave.group.log==before+1 and wave.group.command.type==C.go_to_location,'it does not bend round the gun')
  local path={wave.group.position}
  for _,step in ipairs(wave.steps) do path[#path+1]=step.to or step.destination end
  assert(not wave.broke and require('field.turret_cover').exposure({sighting(sixth)},{table.unpack(path,3)})==0,'its new way leads past the gun')
  -- What it knows it does not ask for again, and two ways lie 120 ticks apart.
  local asked,way_round={},orders.replan
  orders.replan=function(_,w,_,tick) asked[#asked+1]=tick end
  for tick=45,165,15 do
    shoot(wave,sixth,tick)
    assert(not wave.fire.unknown,'it asks for a gun it knows')
    polls(wave,tick,tick)
  end
  assert(#asked==0,'it plans anew for a gun it knows')
  sixth=gun(18,-85)
  wave.replanned=100
  looks=0
  -- Among more than four waves the march looks itself where the full check is not due.
  for tick=180,240,15 do
    hit(tick)
    slots(wave,tick,tick)
  end
  assert(looks==1 and #asked==1 and asked[1]==225,'it asks for a way at '..table.concat(asked,', '))
  -- Nobody looks for the wave who is dead, or of another by now.
  local number=member.unit_number
  for _,left in ipairs{true,false} do
    wave.fire.unknown=member
    if left then wave.members[number]=nil else member.valid=false end
    looks=0
    notes.observe(s,wave,250)
    assert(looks==0 and not wave.fire.unknown,'one who left looks for the wave')
    wave.members[number]=member
  end
  member.valid,intel.wave_scan,orders.replan=true,scan,way_round
  -- In the reach a wave that marches looks for one as long as no tenth of it is lost, whatever its corridor, and one that
  -- does not march not at all. Out of the reach both do: it says of a wave that is worn only that it is in a fight.
  local refresh=order.way_round
  for _,case in ipairs{{x=8,looks=1},{x=8,worn=true,looks=0},{x=8,listens=true,looks=0},
      {x=60,looks=1},{x=60,worn=true,looks=1},{x=60,listens=true,looks=1}} do
    for _,kind in ipairs(case.listens and {'left'} or {'left','around'}) do
      wave=marching()
      move(wave.group,case.x,-38)
      wave.corridor.kind,wave.corridor.near=kind,{}
      -- A gun beside its way that the plan did not count.
      wave.steps[wave.step].distraction=case.listens and 'by_damage' or 'none'
      wave.march_loss=case.worn and {tick=390,slots=wave.slots+4,left=wave.slots+4} or nil
      looks=0
      order.way_round=function() looks=looks+1 end
      orders.replan(s,wave,wave.steps[wave.step],400)
      assert(looks==case.looks,'at '..case.x..' on the way '..kind..(case.worn and ' a worn' or ' a')..' wave looked '..looks..' times for a way round')
    end
  end
  order.way_round=refresh
end
print('PASS a wave learns of an unknown gun from the member that is hit, and bends round it')

-- A strike at another target than its own leads from where the wave stands straight there, 200 tiles on. It is a march as
-- well, to 32 tiles before the target: a gun beside it that nobody knew turns nobody by one hit, and the wave looks for a
-- way round it. Where there is none it walks on.
do
  local rank={id=901,name='lab',kind='lab',position={x=60,y=600},seen=0,purpose_rank=5}
  local beside={id=902,name='stone-furnace',kind='furnace',position={x=-140,y=0},seen=0,purpose_rank=3}
  local round=order.way_round
  for _,shut in ipairs{false,true} do
    local wave=marching()
    move(wave.group,60,0)
    base.book.cards,base.book.defenses,wave.notes,wave.inside,wave.track={rank,beside},{},nil,nil,nil
    wave.target={kind='sector',card=rank,sector='r',goal={x=60,y=600}}
    -- One that left on a trail never had a staging point.
    if shut then wave.staging=nil end
    local strike=order.peripheral(s,wave,0)
    assert(strike.target.card==beside and strike.corridor.kind=='peripheral' and #strike.corridor.set==0,'the case needs an open straight way')
    wave.steps,wave.step=orders.take(wave,{kind='peripheral',corridor=strike.corridor,target=strike.target}),1
    wave_steps.advance(wave,0)
    local step=wave.steps[1]
    assert(step.type=='go_to' and step.to.x==-108 and orders.marches(wave) and wave.group.command.distraction==D.none,
      'the whole way to a target beside is one attack')
    assert(#wave.steps==2 and wave.steps[2].type=='attack_area' and wave.steps[2].destination.x==-140)
    order.way_round=shut and function() end or round
    polls(wave,15,30,-3)
    -- It was built just now.
    local by=gun(40,10)
    shoot(wave,by,40)
    polls(wave,45,60,-3)
    order.way_round=round
    assert(orders.marches(wave) and not wave.broke,'one hit turns a strike at a target beside from its way')
    assert(wave.corridor.kind==(shut and 'peripheral' or 'around'),'it looks for no way round the gun')
    assert((wave.steps[wave.step].to.x==-108)==shut,'the way round comes after the straight one')
    by.valid=false
  end
  -- The way may lead into a known trap: no gun stands on it, but it is no open way. The gun nobody knew ends no game there.
  local wave=marching()
  move(wave.group,60,0)
  base.book.cards,base.book.defenses,wave.notes,wave.inside,wave.track={rank,beside},{},nil,nil,nil
  base.book.traps={{position={x=-140,y=0},seen=0,lost=1}}
  wave.target={kind='sector',card=rank,sector='r',goal={x=60,y=600}}
  local strike=order.peripheral(s,wave,0)
  assert(strike.target.card==beside and #strike.corridor.set==0 and strike.corridor.estimate.trapped>0,'the case needs a way into a trap')
  wave.steps,wave.step=orders.take(wave,{kind='peripheral',corridor=strike.corridor,target=strike.target}),1
  wave_steps.advance(wave,0)
  assert(orders.marches(wave))
  polls(wave,15,30,-3)
  local by=gun(40,10)
  shoot(wave,by,40)
  polls(wave,45,60,-3)
  assert(orders.marches(wave) and not wave.broke,'one hit turns a strike into a trap from its way')
  by.valid,base.book.traps=false,nil
  -- Near by there is nothing to march to, and a gun it means to kill on the way comes before the target.
  wave=marching()
  move(wave.group,60,0)
  local function first(x,set)
    local way={kind='peripheral',set=set or {},near={},estimate={focus=set and {guns[1].unit_number} or {}},path={{x=60,y=0},{x=60,y=0},{x=x,y=0}}}
    return orders.plan_steps(wave,{kind='peripheral',corridor=way,target={kind='sector'}})[1].type
  end
  assert(first(-4)=='attack_area' and first(-5)=='go_to' and first(-140,{sighting(guns[1])})=='attack')
end
print('PASS a strike at a target beside is a march, and bends round a gun nobody knew')

-- Somebody who follows it: once he has cost a tenth the wave turns on him, until he is gone or a gun fires. Artillery that covers the
-- country, and a shot of its own side, decide nothing.
do
  local player=f.entity('character','character',60,-70,f.player)
  local wave=marching{spitters=10}
  log_it(wave)
  slots(wave,15,15)
  shoot(wave,player,20)
  slots(wave,30,30,-1)
  assert(not wave.answers,'one shot of a player turns the wave')
  local steps=wave.steps
  lose(wave,4,40)
  shoot(wave,player,40)
  slots(wave,45,45,-1)
  assert(wave.answers and not wave.broke and wave.group.command.type==C.go_to_location and wave.group.command.distraction==D.by_damage,
    'the wave lets a player shoot it down')
  assert(wave.support.group.command.distraction==D.by_damage and events(wave)=='answers')
  for i=wave.step,#wave.steps-1 do assert(wave.steps[i].distraction=='by_damage') end
  local before=#wave.group.log
  slots(wave,60,240,-1)
  assert(wave.answers and #wave.group.log==before,'it gets its order again and again')
  slots(wave,255,255,-1)
  assert(not wave.answers and not orders.worn(wave) and wave.group.command.distraction==D.none and #wave.group.log==before+1,'it stays drawn off')
  -- A gun fires while it turns on him, and nothing was lost since the count began anew.
  slots(wave,270,285,-1)
  lose(wave,5,300)
  shoot(wave,player,300)
  slots(wave,300,300,-1)
  assert(wave.answers)
  wave.march_loss={tick=300,slots=wave.slots,left=wave.slots}
  shoot(wave,guns[1],310)
  slots(wave,315,315,-1)
  assert(not wave.answers and not wave.broke and wave.group.command.distraction==D.none,'a player draws the wave to the guns')
  -- The walk is over.
  slots(wave,317,317,-1)
  lose(wave,5,320)
  wave.fire.gun=nil
  shoot(wave,player,320)
  slots(wave,330,330,-1)
  assert(wave.answers)
  wave.step=#wave.steps
  before=#wave.group.log
  shoot(wave,guns[1],340)
  slots(wave,345,345)
  assert(not wave.answers and not wave.broke and #wave.group.log==before,'an attack is broken off for a gun')
  -- A player beside his guns: what they cost while it turns on him counts on, and it breaks in at the first shot of a
  -- gun once that is a tenth, also where it could get out: he would only draw it in again.
  wave=marching{biters=52}
  move(wave.group,60,-84)
  local since=0
  for tick=15,1500,15 do
    if wave.answers then
      since=since+15
      if since>=60 then shoot(wave,guns[1],tick) lose(wave,1,tick) end
    elseif not wave.broke then
      since=0
      shoot(wave,player,tick)
      if tick%60==0 then lose(wave,1,tick) end
    end
    if not wave.broke then slots(wave,tick,tick,-.5) end
  end
  assert(wave.broke and not wave.answers and wave.slots>=42,'a player beside his guns keeps the wave turning: '..wave.slots..' of 52 left')
  -- On its way home it is none of this.
  wave=marching()
  before=#wave.group.log
  wave.answers,wave.phase=true,'home'
  slots(wave,360,360)
  assert(not wave.answers and #wave.group.log==before)

  local function artillery(kind)
    local e=f.entity(kind,kind,100,100,f.player)
    e.prototype=prototypes.entity[kind]
    return e
  end
  for _,cause in ipairs{gun(100,100,'far-turret'),artillery('artillery-turret'),artillery('artillery-wagon'),unit('small-spitter',60,-80)} do
    wave=marching()
    move(wave.group,8,-38)
    slots(wave,15,15)
    before=#wave.group.log
    lose(wave,10,20)
    shoot(wave,cause,20)
    slots(wave,30,30,-1)
    assert(#wave.group.log==before and not wave.broke and not wave.answers,cause.name..' turns the wave')
  end
end
print('PASS a wave turns on a player who follows it, and on no artillery')

-- Before a line (wave_dig). A deaf wave that stands under fire breaks in at once, where a wall lies across its way it tears a gap into
-- it, and as long as it bites and gets on its order is not given again.
do
  local function stand()
    local wave=marching()
    wave_registry.state().dug=nil
    move(wave.group,8,-38)
    wave.steps[wave.step].to,wave.steps[wave.step].destination=nil,{x=8,y=-10}
    wave_steps.advance(wave,0)
    shoot(wave,guns[1],50)
    slots(wave,15,75)
    return wave
  end
  local wave=stand()
  assert(wave.broke==75 and wave.group.command.type==C.attack,'a deaf wave stands under fire')

  local function closed(y)
    local line={}
    for x=-40,60 do
      local e=f.entity('wall','stone-wall',x+.5,y,f.player)
      prototypes.entity['stone-wall']=prototypes.entity['stone-wall'] or {name='stone-wall'}
      e.prototype.is_building=true
      line[#line+1]=e
    end
    return line
  end
  -- The gun it breaks in at stands behind a wall: units do not move toward it, so the next slot sends them at the wall.
  local line=closed(-45.5)
  wave=marching()
  wave_registry.state().dug=nil
  move(wave.group,8,-38)
  wave.steps[wave.step].to,wave.steps[wave.step].destination=nil,{x=8,y=-20}
  wave_steps.advance(wave,0)
  -- It has seen the guns before: no new sight of them changes its plan.
  for i,e in ipairs(guns) do notes.of(wave).defenses[i]=sighting(e) end
  local tears
  for tick=15,300,15 do
    shoot(wave,guns[1],tick)
    polls(wave,tick,tick)
    if wave.steps[wave.step].dig then tears=tears or tick end
  end
  assert(wave.broke==75 and tears==90,'it stands before the wall of the gun until '..tostring(tears))
  for _,e in ipairs(line) do e.valid=false end

  -- A closed line across its way: a gap first, and no break-in.
  line=closed(-29.5)
  wave=stand()
  assert(not wave.broke and wave.steps[wave.step].dig and wave.group.command.target.type=='wall','a deaf wave does not tear a gap into the line on its way')
  assert(wave.dug==75,'a way in counts as a repeated order')
  for _,e in ipairs(line) do e.valid=false end

  -- It bit at a wall beside its open way, and gets on.
  local function bites(o)
    local w=marching()
    wave_registry.state().dug=nil
    move(w.group,8,-38)
    w.steps[w.step].to,w.steps[w.step].destination,w.steps[w.step].distraction=nil,{x=8,y=-10},o.distraction or 'none'
    if not o.hole then w.steps[w.step].through,w.way=nil,nil end
    wave_steps.advance(w,0)
    if o.fire then shoot(w,o.fire,10) end
    w.torn,w.torn_wall,w.struck=10,not o.other and 10 or nil,10
    local before=#w.group.log
    game.tick=15
    wave_dig.watch(w,15)
    return w,#w.group.log-before
  end
  local w,given=bites{fire=guns[1]}
  assert(given==0 and not w.broke,'the same leg is given again under fire')
  w,given=bites{}
  assert(given==1 and w.dug==15,'without fire it does not get its walk again')
  -- An attack that is not deaf: it turns on the gun, though it still bites (repair 4).
  w,given=bites{fire=guns[1],distraction='by_damage'}
  assert(given==1 and w.group.command.type==C.attack and w.group.command.target.type=='ammo-turret','it gets the same order again under fire')
  w,given=bites{fire=guns[1],distraction='by_damage',other=true}
  assert(given==0,'a building beside an open way sends it at the gun')
  w,given=bites{fire=guns[1],distraction='by_damage',hole=true}
  assert(given==1 and w.group.command.type==C.go_to_location,'a gun draws the wave from its hole')
  -- The same order over and over would keep the units looking for their way: before its hole, where it does not turn on
  -- the gun, a wave gets it every 300 ticks.
  wave=marching()
  wave_registry.state().dug=nil
  wave.phase='breach'
  wave.breach={entry=1,point={x=0,y=-20},from={x=60,y=-60},type='wall',near={},done={},pushed=true}
  wave.steps,wave.step={orders.strike_at(wave,{x=-10,y=0})},1
  move(wave.group,8,-38)
  wave_steps.advance(wave,0)
  local groups,last=0,wave.group
  for tick=15,900,15 do
    wave.group.state=G.attacking_distraction
    shoot(wave,guns[1],tick)
    wave.torn,wave.torn_wall,wave.struck=tick,tick,tick
    slots(wave,tick,tick)
    if wave.group~=last then groups,last=groups+1,wave.group end
  end
  assert(groups==3,'a wave before its hole gets the same order '..groups..' times in 900 ticks')
  -- Nor does it where it knows no gun.
  for _,e in ipairs(guns) do e.valid=false end
  local known=base.book.defenses
  w=marching()
  base.book.defenses={}
  wave_registry.state().dug=nil
  w.steps[w.step].distraction='by_damage'
  wave_steps.advance(w,0)
  shoot(w,guns[1],10)
  w.torn,w.torn_wall=10,10
  wave_dig.watch(w,15)
  assert(w.dug==15,'under fire the same order comes sooner: '..tostring(w.dug))
  base.book.defenses=known
end
print('PASS a deaf wave stands before nothing under fire')

-- A save from the middle of a march: the steps it holds were given to listen, and stay so. The poll serves the march.
do
  local wave=marching()
  for i,step in ipairs(wave.steps) do if step.type=='go_to' then step.distraction='by_damage' end end
  move(wave.group,8,-38)
  slots(wave,15,15)
  lose(wave,10,20)
  shoot(wave,guns[1],20)
  local before=#wave.group.log
  slots(wave,30,30,1)
  assert(#wave.group.log==before and not wave.broke,'a wave of an older save gets another order')

  wave=marching()
  local watched
  local watch=wave_march.watch
  wave_march.watch=function(w,tick) watched=w==wave and tick end
  waves.poll(15,{})
  wave_march.watch=watch
  assert(watched==15,'the poll leaves out the march')
end
print('PASS a wave of an older save goes on as it was')

-- The rules that hold for every march, seen through the slots of the game: the groups walk and bite as they are ordered.
do
  local pace=3
  -- One slot of a group: toward its place, 3 tiles, or not at all; an order that is done is reported.
  local function step(group,holds,tick)
    local c=group.valid and group.command
    if not c or holds or #group.members==0 then return end
    local first=c.commands and c.commands[1] or c
    local to=first.destination or first.target and first.target.valid and first.target.position
    if not to then return end
    local dx,dy=to.x-group.position.x,to.y-group.position.y
    local off=math.sqrt(dx*dx+dy*dy)
    local near=first.type==C.go_to_location and first.radius+1.4*math.sqrt(#group.members) or 1
    if off<=near then
      if first.type~=C.go_to_location or c.commands then return end
      group.command=nil
      waves.on_command_completed{unit_number=group.unique_id,result=defines.behavior_result.success,tick=tick}
    else
      local go=math.min(pace,off)
      move(group,group.position.x+dx*go/off,group.position.y+dy*go/off)
    end
  end
  -- The game from 15 on, in which the wave or its support group may hold where it is: fires(tick) gives {turret, group, killed} for the slot. Returns the tick it broke in at.
  local function play(wave,till,fires,holds)
    for tick=15,till,15 do
      game.tick=tick
      step(wave.group,holds and holds~='support',tick)
      if wave.support then step(wave.support.group,holds,tick) end
      local by,at,killed=fires(tick)
      if by then
        local group=at or wave.group
        shoot(wave,by,tick,group)
        for _=1,killed or 0 do
          local u=group.members[#group.members]
          waves.entity_died{entity=u,damage_type={name='physical'},tick=tick}
          table.remove(group.members)
          u.valid=false
        end
      end
      waves.poll(tick,{})
      if tick%60==0 then waves.field(tick,{difficulty='medium'}) end
      if wave.broke or wave.slots<20 then return wave.broke end
    end
  end
  local function knows(wave,list)
    for _,e in ipairs(list) do
      table.insert(notes.of(wave).defenses,sighting(e))
      table.insert(base.book.defenses,sighting(e))
    end
  end
  local function widening(wave)
    wave.phase,wave.plan='breach',nil
    wave.breach={entry=1,point={x=-1,y=-60},from={x=60,y=-100},type='wall',near={},done={}}
    local id=guns[2].unit_number
    wave.steps,wave.step=wave_steps.breach_steps(wave,{kind='widen',position={x=6,y=-57},gun=id,way={{x=20,y=-100}}}),1
    wave_steps.advance(wave,0)
  end

  -- One hit never turns a wave from its way: it is on a deaf walk before and after, whoever it was that fired and
  -- whether there is another way or not.
  local player=f.entity('character','character',60,-70,f.player)
  local round=order.way_round
  for _,case in ipairs{{'a known gun'},{'an unknown gun',unknown=true},{'an unknown gun without a way round it',unknown=true,shut=true},
      {'an unknown gun on a straight way',unknown=true,shut=true,kind='direct'},{'a gun at its spitters',support=true},{'a player',by=player},
      {'a gun on its way to a widening',widening=true}} do
    local wave=marching{spitters=case.support and 10 or 0}
    if case.widening then widening(wave) end
    wave.corridor.kind=case.kind or 'around'
    order.way_round=case.shut and function() end or round
    move(wave.group,56,-90)
    local by=case.by or not case.unknown and gun(45,-100)
    if by and not case.by then knows(wave,{by}) end
    local broke=play(wave,90,function(tick)
      if tick~=30 then return end
      -- Nobody has seen an unknown one before it fires: it was built just now.
      by=by or gun(40,-100)
      return by,case.support and wave.support.group
    end)
    local c=wave.group.command
    assert(not broke and orders.marches(wave) and (c.commands and c.commands[1] or c).type==C.go_to_location,case[1]..' turns the wave with one hit')
    if by~=player then by.valid=false end
  end
  order.way_round=round
  -- A plan that attacks at once is not taken under fire on the march alone: not once the fire is over, not in an attack,
  -- and what comes after its walk may change at any time. Another walk is.
  local anew=orders.replan
  for _,case in ipairs{{gun=790,kept=true},{gun=599},{gun=790,attacks=true},{gun=790,later=true},{gun=790,walk=true}} do
    local wave=marching()
    move(wave.group,8,-38)
    wave.steps,wave.step={{type='go_to',destination={x=8,y=0},radius=8,distraction='none',plan=not case.later or nil},{type='attack_area',destination={x=8,y=9},radius=16,plan=true}},1
    if case.attacks then wave.step=2 end
    wave.fire,wave.replan,wave.replanned={gun=case.gun},true,nil
    local step={type=case.walk and 'go_to' or 'attack',destination={x=0,y=0},target_id=guns[1].unit_number,name='gun-turret',position=guns[1].position,surface='nauvis',radius=8,plan=true}
    orders.replan=function() return {step} end
    wave_march.replan(wave,800)
    assert((wave.steps[#wave.steps]~=step)==(case.kept==true),'the plan is taken or left wrongly')
  end
  orders.replan=anew
  print('PASS one hit never turns a wave from its way')

  -- A deaf wave never dies without a decision: whatever shoots at it kills one in every second slot, and before half of it is
  -- dead it has broken in. And nobody stands in the fire of a gun for 300 ticks, also where that kills nobody.
  local function row(from,to)
    local list={}
    for x=from,to,-20 do list[#list+1]=gun(x,-100) end
    return list
  end
  local function nearest(list,p)
    for _,e in ipairs(list) do
      if (e.position.x-p.x)^2+(e.position.y-p.y)^2<18^2 then return e end
    end
  end
  for _,case in ipairs{'a line it walks along','a gun it stands before','a gun that kills nobody','a gun beyond its sight','a gun at its spitters',
      'a player and a gun','a gun before a widening'} do
    local wave=marching{biters=42,spitters=10}
    base.book.defenses={}
    if case=='a gun before a widening' then widening(wave)
    else
      wave.steps,wave.step={{type='go_to',destination={x=-2000,y=-110},distraction='none',radius=8},
        {type='attack_area',destination={x=-2000,y=-110},distraction='by_enemy',radius=16}},1
    end
    move(wave.group,56,-110)
    move(wave.support.group,70,-110)
    wave_steps.advance(wave,0)
    local list=case=='a line it walks along' and row(40,-600) or case=='a gun beyond its sight' and {gun(20,-55)} or {gun(50,-100)}
    if case~='a gun beyond its sight' then knows(wave,list) end
    if case=='a gun at its spitters' then list[1].position={x=70,y=-100} base.book.defenses,notes.of(wave).defenses={},{} knows(wave,list) end
    local stands=case=='a gun at its spitters' and 'support' or case:find('^a gun') and case~='a gun beyond its sight'
    local broke=play(wave,1800,function(tick)
      local kills=case~='a gun that kills nobody' and tick%30==0 and 1 or 0
      if case=='a gun at its spitters' then return list[1],wave.support.group,kills end
      if case=='a player and a gun' then return wave.answers and tick%60==0 and list[1] or player,nil,kills end
      if case=='a gun beyond its sight' then return list[1],nil,kills end
      local by=nearest(list,wave.group.position)
      return by,nil,by and kills
    end,stands)
    assert(broke and wave.slots>=26,'a deaf wave dies under '..case..': '..wave.slots..' of 52 left, broke in at '..tostring(broke))
    if case=='a gun that kills nobody' or case=='a gun it stands before' then assert(broke<=300,'it stands before '..case..' for '..broke..' ticks') end
    for _,e in ipairs(list) do e.valid=false end
  end
end
print('PASS a deaf wave never dies without a decision, and stands under no fire')

-- What a wave asks of its members it asks each of them once: its numbers however they are sorted, the range of a kind
-- however many there are of it, and where they stand however many guns it knows.
do
  local roster=require('campaign.wave_roster')
  local reads
  local function counted(u)
    return setmetatable({},{__index=function(_,key) reads[key]=(reads[key] or 0)+1 return u[key] end,
      __newindex=function(_,key,value) u[key]=value end})
  end
  local members,tracked={},{}
  for i=1,40 do
    local u=counted(unit(i%2==0 and 'small-spitter' or 'small-biter',0,0))
    reads={}
    members[41-i],tracked[u.unit_number]=u,u
  end
  local wave={group={valid=true,members=members,position={x=0,y=0}},members=tracked,base=base.id}
  reads={}
  local list=roster.units(wave)
  for i=2,40 do assert(rawequal(list[i],members[41-i]),'the members are not in the order of their numbers') end
  reads={}
  roster.units(wave)
  assert(reads.unit_number<=80,'40 members told their numbers '..reads.unit_number..' times')
  reads={}
  assert(roster.shortest(list)==1 and roster.shortest({list[2]})==13 and roster.shortest({})==math.huge,'not the shortest range')
  assert(reads.prototype==3,'two kinds told their range '..reads.prototype..' times')

  local steps=orders.break_in
  local shown
  orders.break_in=function(_,_,turrets) shown=turrets return {} end
  local groups=require('campaign.wave_groups')
  local pull=groups.pull_out
  groups.pull_out=function() end
  local function broken(known)
    base.book.defenses=known
    reads={}
    wave_march.break_in(wave,0)
    return reads.position
  end
  local near={id=2,name='gun-turret',type='ammo-turret',position={x=10,y=0},reach=18,seen=0}
  local first={id=3,name='gun-turret',type='ammo-turret',position={x=0,y=5},reach=18,seen=0}
  local once=broken{near}
  assert(#shown==1 and shown[1]==near and once==40,'40 members told where they stand '..once..' times')
  local far={near,first}
  for i=1,30 do far[#far+1]={id=100+i,name='gun-turret',type='ammo-turret',position={x=200,y=10*i},reach=18,seen=0} end
  assert(broken(far)==once,'each gun asks the members anew where they stand')
  assert(#shown==2 and shown[1]==first and shown[2]==near,'the turrets that fire at it are not the nearest first')
  orders.break_in,groups.pull_out=steps,pull
end
print('PASS a wave asks each of its members once')
