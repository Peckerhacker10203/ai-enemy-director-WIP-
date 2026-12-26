-- Commanded waves (spec 5.2.2): the registry by unique_id, the next order in
-- every completion event, death by member tracking, the bounded poll, release
-- by the walk home or in place, the bound, unknown unit slots and the runtime
-- switches. Groups are stubs: set_autonomous() and is_script_driven error.
package.path='mod/?.lua;'..package.path
storage={}
defines={
  command={attack=1,go_to_location=2,compound=3,group=4,attack_area=5,wander=6,flee=7,stop=8,build_base=9},
  distraction={none=0,by_enemy=1,by_anything=2,by_damage=3},
  compound_command={logical_and=0,logical_or=1,return_last=2},
  behavior_result={in_progress=0,fail=1,success=2,deleted=3},
  group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4,pathfinding=5,wander_in_group=6},
  moving_state={stale=0,moving=1,adaptive=2,stuck=3}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local registered=0
script.register_on_object_destroyed=function(object)
  registered=registered+1
  return registered,object.unique_id,1
end
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}},mod_data={['fed-roles']={data={units={
  ['small-biter']={slots=1},['fed-biter-5']={slots=3},['fed-mite']={slots=0.5}}}}}}
local surface={name='nauvis',index=1,peaceful_mode=false}
surface.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
surface.is_chunk_generated=function() return true end
surface.get_tile=function() return {name='grass-1',collides_with=function() return false end} end
surface.entity_prototype_collides=function() return false end
surface.get_pollution=function() return 0 end
game={tick=0,connected_players={},forces={enemy={name='enemy'}},surfaces={nauvis=surface},map_settings={unit_group={max_unit_group_size=200}}}
local enemy=game.forces.enemy
enemy.get_evolution_factor=function() return 0 end
local nest={valid=true,name='biter-spawner',type='unit-spawner',unit_number=1,active=true,force=enemy,surface=surface,prototype={radius=3.1},
  position={x=50,y=0}}
storage.fed_combat={nests={{id=1,nest=nest,base=1}},index={[1]=1},
  bases={[1]={id=1,anchor={x=50,y=0},members={1},book={cards={},defenses={},visits={},radars={}}}}}
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
surface.find_entities_filtered=function() return {} end
surface.count_entities_filtered=function() return 0 end
local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_home=require('campaign.wave_home')
local wave_watch=require('campaign.wave_watch')
local order=require('campaign.target_order')
local R=defines.behavior_result

local unit_number=1000
local function unit(name)
  unit_number=unit_number+1
  local u={valid=true,type='unit',name=name or 'small-biter',unit_number=unit_number,position={x=0,y=0},surface=surface,
    force=enemy,commandable={},prototype={speed=0.2,collision_mask={layers={player=true}},collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}}}
  u.die=function() error('the Director killed a unit') end
  u.destroy=function() error('the Director destroyed a unit') end
  return u
end

-- A vanilla group: reading members counts a touch, destroy() only unlinks.
local function group(id,units)
  local g={unique_id=id,valid=true,position={x=0,y=0},state=defines.group_state.moving,orders=0,destroyed=0,touched=0,list=units or {unit()}}
  local proxy=setmetatable(g,{__index=function(t,k)
    if k=='members' then rawset(t,'touched',t.touched+1) return t.list end
    if k=='is_script_driven' then error('is_script_driven was read after adoption') end
  end})
  g.set_autonomous=function() error('set_autonomous() was called') end
  g.set_command=function(c)
    assert(g.valid,'a command for an invalid group')
    g.command=c
    g.orders=g.orders+1
  end
  g.destroy=function()
    g.valid,g.command,g.destroyed=false,nil,g.destroyed+1
    for _,u in ipairs(g.list) do u.commandable.parent_group=nil end
    g.list={}
  end
  for _,u in ipairs(g.list) do u.commandable.parent_group=proxy end
  return proxy
end

-- Every group the Director makes, oldest first.
local made={}
surface.create_unit_group=function(q)
  registered=registered+1
  local g=group(10000+registered,{})
  g.start_moving=function() assert(g.command,'a new group started without an order') g.started=(g.started or 0)+1 end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    for i,e in ipairs(old and old.list or {}) do if e==u then table.remove(old.list,i) break end end
    u.commandable.parent_group=g
    g.list[#g.list+1]=u
    waves.unit_added{group=g,unit=u}
  end
  assert(q.force==enemy and q.position)
  made[#made+1]=g
  return g
end
-- The engine clears the group's command, then reports the completion.
local function complete(g,result,tick)
  game.tick=tick
  g.command=nil
  return waves.on_command_completed{unit_number=g.unique_id,result=R[result],tick=tick,was_distracted=false}
end

local function fresh()
  storage.fed_waves,game.tick=nil,0
  storage.fed_funnel=nil
  nest.active=true
  surface.peaceful_mode=false
  return wave_registry.state()
end

local function at(x) return {x=x,y=0} end
local function walk(x) return {type='go_to',destination=at(x),radius=8,distraction='by_damage'} end

-- Unknown unit slots (Review Focus 4): a unit fed-roles does not list counts
-- one slot, a role unit its table slots.
do
  fresh()
  local bob,tank=unit('bob-big-piercing-biter'),unit('fed-biter-5')
  assert(wave_registry.slots(bob)==1 and wave_registry.slots(tank)==3)
  local wave=wave_registry.register(group(7,{bob,tank}),1,0)
  assert(wave.slots==4 and wave.members[bob.unit_number] and wave.members[tank.unit_number])
  assert(wave.registration==registered and wave_registry.state().registrations[registered]==7)
  local extra=unit('fed-mite')
  waves.unit_added{group=wave.group,unit=extra}
  assert(wave.slots==4.5 and wave.members[extra.unit_number]==extra,'an added member was not tracked')
  -- What the Director does not lead goes again as the engine adds it.
  local flyer,order=unit('strange-flyer'),nil
  flyer.commandable.set_command=function(c) order=c end
  waves.unit_added{group=wave.group,unit=flyer,tick=5}
  assert(order.type==defines.command.stop and not wave.members[flyer.unit_number] and wave.slots==4.5,'a flyer joined a wave')
end
print('PASS unknown units count one slot and role units their table slots')

-- Tracking by unique_id: two groups with the same members are two waves.
do
  local s=fresh()
  local a,b=unit(),unit()
  local first=wave_registry.register(group(11,{a,b}),1,0)
  local second=wave_registry.register(group(12,{a,b}),1,0)
  assert(table_size(s.records)==2 and s.records[11]==first and s.records[12]==second and first~=second)
end
print('PASS waves are tracked by group unique_id')

-- Success advances; fail and deleted wait as a stop of at most 60 ticks, are
-- re-issued at most twice, then the next step follows.
do
  fresh()
  local g=group(20)
  local wave=wave_registry.register(g,1,0)
  wave.phase='dispatched'
  wave.steps={walk(-60),{type='attack_area',destination=at(-120),radius=16,distraction='by_enemy'},walk(-180)}
  wave_steps.advance(wave,0)
  assert(g.command.type==defines.command.go_to_location and g.command.destination.x==-60)
  assert(g.command.distraction==defines.distraction.by_damage and g.command.radius==8)
  assert(complete(g,'success',50)==true and wave.step==2 and g.command.type==defines.command.attack_area)
  assert(g.command.destination.x==-120 and g.command.radius==16 and g.command.distraction==defines.distraction.by_enemy)
  complete(g,'fail',100)
  -- After the first failure of an order the wave goes on in a new group.
  assert(wave.group~=g and not g.valid,'a wave whose order failed did not form anew')
  g=wave.group
  assert(wave.step==2 and g.command.type==defines.command.stop and g.command.ticks_to_wait==60,'a failed order did not wait')
  complete(g,'success',130)
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==30,'a re-issue came before 60 ticks')
  complete(g,'success',160)
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==-120,'the first re-issue is missing')
  complete(g,'deleted',200)
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==60,'deleted is not treated like fail')
  complete(g,'success',260)
  assert(g.command.type==defines.command.attack_area,'the second re-issue is missing')
  complete(g,'fail',300)
  assert(wave.step==3 and g.command.type==defines.command.go_to_location and g.command.destination.x==-180,
    'the third failure did not give the next step')
  assert(storage.fed_funnel.by_kind.command_failures.wave==3 and storage.fed_funnel.by_kind.command_reissues.wave==2)
  -- A group that already holds a newer command reports an order it replaced.
  local before=g.orders
  assert(waves.on_command_completed{unit_number=g.unique_id,result=R.deleted,tick=310,was_distracted=false}==false)
  assert(g.orders==before,'a replaced order was answered')
  assert(waves.on_command_completed{unit_number=999,result=R.success,tick=310}==false,'an unknown group was handled')
end
print('PASS success advances, fail and deleted re-issue twice after 60 ticks, then the next step')

-- Within 30 tiles beyond the reach of a turret that it knows, a wave whose order fails does not wait for the first try: it
-- comes at once. The second waits, so that nothing runs in circles.
do
  for _,row in ipairs{{47,'near'},{49,'far'}} do
    fresh()
    local g=group(20)
    local wave=wave_registry.register(g,1,0)
    wave.phase,require('campaign.wave_notes').of(wave).defenses[1]='dispatched',{id=5,name='gun-turret',type='ammo-turret',position=at(row[1]),reach=18,seen=0}
    wave.steps={{type='attack_area',destination=at(-120),radius=16,distraction='by_enemy'},walk(-180)}
    wave_steps.advance(wave,0)
    complete(g,'fail',100)
    g=wave.group
    assert(g.command.type==(row[2]=='near' and defines.command.attack_area or defines.command.stop),'the first try, '..row[2]..' from a gun')
    if row[2]=='near' then
      complete(g,'fail',101)
      assert(wave.step==1 and g.command.type==defines.command.stop and g.command.ticks_to_wait==60,'the second try does not wait')
      complete(g,'success',161)
      complete(g,'fail',170)
      assert(wave.step==2,'the third failure did not give the next step')
    end
  end
end
print('PASS before the guns the first try comes at once')

-- Binding rule: every completion of every phase gives exactly one next order
-- in the same call: the next step, a renewed hold, a re-issue wait, the way
-- home or destroy().
do
  local phases={'adopted','gathering','defending','staging','holding','dispatched','breach','home'}
  local id=100
  -- Another wave counts as on its way to the one that holds.
  local coming=order.coming
  order.coming=function() return true end
  for _,phase in ipairs(phases) do
    for _,result in ipairs{'success','fail','deleted'} do
      for _,variant in ipairs{'middle','last','due','homeless'} do
        fresh()
        id=id+1
        local g=group(id)
        local wave=wave_registry.register(g,variant~='homeless' and 1 or nil,0)
        wave.phase=phase
        wave.hold_deadline=phase=='holding' and 5000 or nil
        local stop={type='stop',ticks=600,distraction='by_enemy'}
        wave.gathers=(phase=='gathering' or phase=='defending') and 0 or nil
        wave.defense=phase=='defending' and {base=1,sector='nauvis/0,0',from=0,post=at(0)} or nil
        wave.steps=phase=='holding' and {stop,walk(-60)} or phase=='gathering' and {stop} or {walk(-60),walk(-120)}
        wave.step=variant=='last' and #wave.steps or 1
        if variant=='due' then wave.release_due='bound' end
        wave_steps.advance(wave,0)
        local orders=g.orders
        assert(complete(g,result,1000)==true)
        -- A new group for an order that failed, or its own.
        if wave.group~=g then g,orders=wave.group,0 end
        local given=g.orders-orders+g.destroyed
        local label=phase..'/'..result..'/'..variant
        assert(given==1,label..': '..given..' orders instead of one')
        assert(not g.valid or g.command,label..': the group was left without a command')
        local c=g.command
        if c and c.type==defines.command.stop then
          assert(c.ticks_to_wait<=600,label..': an endless hold')
          if result~='success' then assert(c.ticks_to_wait<=60,label..': a re-issue waits longer than 60 ticks') end
        end
        if phase=='holding' and result=='success' and variant=='middle' then
          assert(c.type==defines.command.stop and wave.step==1,label..': the hold was not renewed')
        end
        if phase=='gathering' and result=='success' and (variant=='middle' or variant=='last') then
          assert(wave.phase=='gathering' and c.type==defines.command.go_to_location and #wave.steps==2,label..': the wait was not renewed')
        end
      end
    end
  end
  order.coming=coming
end
print('PASS every completion in every phase gives exactly one next order in the same event')

-- Wave death: the last tracked member dying or leaving marks the wave, and the
-- next 15-tick check finds it dead outside the 4-record budget.
local wave_notes=require('campaign.wave_notes')
local file_loss=wave_notes.file_loss
for _,how in ipairs{'died','removed','vanished'} do
  local s=fresh()
  local losses=0
  wave_notes.file_loss=function(...) losses=losses+1 return file_loss(...) end
  for i=1,10 do wave_registry.register(group(i),1,0) end
  local last=unit()
  local g=group(50,{last})
  local wave=wave_registry.register(g,1,0)
  wave_steps.advance(wave,0)
  s.cursor=0
  rawset(g,'list',{})
  if how=='removed' then waves.unit_removed{group=g,unit=last,tick=10}
  else waves.entity_died{entity=last,tick=10} end
  -- The engine may drop the emptied group before the next check.
  if how=='vanished' then rawset(g,'valid',false) end
  assert(s.marked[50] and not wave.members[last.unit_number],how..': the member event did not mark the wave')
  assert(waves.poll(15,{})==5,how..': the marked wave was not checked beside the 4-record budget')
  assert(not s.records[50] and wave.phase=='dead' and not s.marked[50],how..': the dead wave kept its record')
  assert(g.destroyed==0,how..': a dead wave group was destroyed')
  assert(losses==1,how..': the dead wave did not file its loss record once')
  -- The later on_object_destroyed only cleans up; an unknown one does nothing.
  waves.on_destroyed{registration_number=wave.registration,useful_id=50,tick=60}
  assert(not s.registrations[wave.registration] and not s.records[50])
  waves.on_destroyed{registration_number=wave.registration,useful_id=50,tick=61}
  waves.on_destroyed{registration_number=424242,useful_id=1,tick=61}
  assert(table_size(s.records)==10 and losses==1,how..': on_object_destroyed filed a second loss')
  wave_notes.file_loss=file_loss
end
print('PASS the last tracked member dying or leaving makes the wave dead at the next check')

-- The poll: each 15-tick slot touches exactly 4 records in unique_id order
-- and wraps; a record with an invalid group goes.
do
  local s=fresh()
  local groups={}
  for i=1,10 do
    groups[i]=group(i)
    local wave=wave_registry.register(groups[i],1,0)
    wave.steps={walk(-60),walk(-120)}
    wave_steps.advance(wave,0)
  end
  local function touched()
    local list={}
    for i=1,10 do
      if groups[i].touched>0 then list[#list+1]=i end
      rawset(groups[i],'touched',0)
    end
    return table.concat(list,',')
  end
  touched()
  for slot,expected in ipairs{'1,2,3,4','5,6,7,8','1,2,9,10','3,4,5,6'} do
    assert(waves.poll(slot*15,{})==4)
    local seen=touched()
    assert(seen==expected,'slot '..slot..' touched '..seen)
  end
  rawset(groups[7],'valid',false)
  for _,u in ipairs(groups[7].list) do u.valid=false end
  waves.poll(75,{})
  assert(not s.records[7] and table_size(s.records)==9,'a record with an invalid group stayed')
end
print('PASS the poll touches 4 records per slot in unique_id order and drops invalid groups')

-- The scan and the delivery run only on the budgeted visits: with 256 waves
-- marked by member losses a slot still scans at most 4 waves, and the marked
-- visits only settle the members.
do
  local s=fresh()
  local wave_notes=require('campaign.wave_notes')
  local observe,scans=wave_notes.observe,0
  wave_notes.observe=function(...) scans=scans+1 return observe(...) end
  for i=1,260 do
    local a,b=unit(),unit()
    local g=group(7000+i,{a,b})
    local wave=wave_registry.register(g,1,0)
    wave.steps={walk(-60)}
    wave_steps.advance(wave,0)
    if i<=256 then
      rawset(g,'list',{a})
      waves.unit_removed{group=g,unit=b,tick=5}
    end
  end
  assert(table_size(s.marked)==256)
  -- The 4 budgeted visits go to the first marked waves: 256 distinct waves.
  assert(waves.poll(15,{})==256,'the marked waves were not all settled')
  assert(scans==4,'a slot scanned '..scans..' waves')
  wave_notes.observe=observe
end
print('PASS a slot scans at most 4 waves however many are marked')

-- Stale: finished without a command, or 3,600 ticks (the time of a longer walk) without a completed
-- order; only a completion resets the count, so a stuck wave polled in every
-- 15-tick slot is released at its second verdict. A stale walk home ends in
-- place as home_unreachable.
do
  local s=fresh()
  local g=group(30)
  local wave=wave_registry.register(g,1,0)
  wave.phase='dispatched'
  wave.steps={walk(-60),walk(-120),walk(-180),walk(-240)}
  wave_steps.advance(wave,0)
  rawset(g,'state',defines.group_state.finished)
  g.command=nil
  waves.poll(15,{})
  assert(wave.stale==1 and wave.step==2 and g.command.destination.x==-120,'a finished group without a command was not stale')
  rawset(g,'state',defines.group_state.moving)
  complete(g,'success',20)
  assert(wave.stale==0 and wave.step==3,'a completion did not reset the stale count')
  local seen={}
  for tick=30,15000,15 do
    local step,phase=wave.step,wave.phase
    waves.poll(tick,{})
    if wave.step~=step or wave.phase~=phase then seen[#seen+1]=tick..':'..wave.phase..':'..wave.step end
    if not s.records[30] then break end
  end
  local trace=table.concat(seen,' ')
  assert(trace=='3630:dispatched:4 7590:home:1 11190:released:1',trace)
  assert(s.released.stale==1 and s.released.home_unreachable==1 and not g.valid and g.destroyed==1,
    'a stuck wave was not released as stale and dissolved after its stale walk home')
  s=fresh()
  g=group(31)
  wave=wave_registry.register(g,nil,0)
  wave.steps={walk(-60),walk(-120),walk(-180)}
  wave_steps.advance(wave,0)
  for tick=15,8000,15 do waves.poll(tick,{}) end
  assert(not g.valid and s.released.stale==1 and s.released.home_unreachable==1 and not s.records[31],
    'a stale wave without a home was not dissolved in place')
end
print('PASS a wave stale twice in a row is released')

-- A completion before the first step (the group's own vanilla order) gets
-- exactly one order and no script error: the failed order cannot be re-issued,
-- so the wave walks home.
do
  fresh()
  local g=group(32)
  local wave=wave_registry.register(g,1,0)
  complete(g,'fail',10)
  g=wave.group
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==60)
  local orders=g.orders
  complete(g,'success',70)
  assert(g.orders==orders+1 and g.command.type==defines.command.go_to_location and g.command.destination.x==53,
    'a failed order with no step of its own was not followed by the walk home')
end
print('PASS a failed order before the first step sends the wave home')

-- Release: the walk home, destroy() on its completion; in place with no
-- living member nest or after two failed walks home.
do
  local s=fresh()
  local g=group(40)
  local wave=wave_registry.register(g,1,0)
  wave_steps.release(wave,'stale')
  assert(wave.phase=='home' and g.command.type==defines.command.go_to_location)
  assert(g.command.destination.x==53 and g.command.destination.y==0,'the walk home missed the home tile')
  assert(g.command.distraction==defines.distraction.none,'a released wave fights on its way home')
  complete(g,'success',500)
  assert(not g.valid and g.destroyed==1 and not s.records[40] and s.released.stale==1,'the arrival did not dissolve the wave')
  fresh()
  nest.active=false
  g=group(41)
  wave=wave_registry.register(g,1,0)
  wave_steps.release(wave,'stale')
  assert(not g.valid and wave_registry.state().released.home_unreachable==1,'a wave without a living nest was not dissolved')
  s=fresh()
  g=group(42)
  wave=wave_registry.register(g,1,0)
  wave_steps.release(wave,'stale')
  complete(g,'fail',100)
  g=wave.group
  assert(g.valid and g.command.type==defines.command.stop and g.command.ticks_to_wait==60)
  complete(g,'success',160)
  assert(g.command.type==defines.command.go_to_location,'the failed walk home was not given again')
  complete(g,'fail',400)
  assert(not g.valid and s.released.home_unreachable==1 and not s.records[42],'two failed walks home did not dissolve')
end
print('PASS a released wave walks home and dissolves there, or in place when home is out of reach')

-- The group and its units stand at x.
local function moves(g,x)
  rawset(g,'position',{x=x,y=0})
  for _,u in ipairs(g.list) do u.position={x=x,y=0} end
end

-- A walk home under way for 3,600 ticks goes on while the wave came at least 16
-- tiles nearer to its home since the last verdict; else its home is out of reach.
do
  local s=fresh()
  local g=group(44)
  rawset(g,'position',{x=153,y=0})
  local wave=wave_registry.register(g,1,0)
  wave_steps.release(wave,'stale')
  local function waits(to,tick)
    moves(g,to)
    for t=tick-3585,tick,15 do waves.poll(t,{}) end
  end
  waits(137,3600)
  local orders=g.orders
  assert(s.records[44] and orders==2 and g.command.destination.x==53,'a wave on its way home was dissolved, or not sent on')
  waits(121,7200)
  assert(s.records[44] and g.orders==3 and s.released.home_unreachable==nil,'a wave that came nearer again was dissolved')
  waits(106,10800)
  assert(not g.valid and s.released.home_unreachable==1,'a wave that came no nearer still walks')
end
print('PASS a slow walk home goes on while it comes nearer')

-- Nearer counts from the last completed leg: a wave stuck after one has gained
-- nothing since.
do
  local s=fresh()
  local g=group(45)
  rawset(g,'position',{x=753,y=0})
  local wave=wave_registry.register(g,1,0)
  wave_steps.release(wave,'stale')
  assert(#wave.steps==3,'the way home is not three legs')
  moves(g,500)
  complete(g,'success',2000)
  for t=2010,5595,15 do waves.poll(t,{}) end
  assert(s.records[45] and wave.step==2)
  waves.poll(5610,{})
  assert(not g.valid and s.released.home_unreachable==1,'a wave stuck since its last leg still walks')
end
print('PASS a walk home that came no nearer since its last leg ends')

-- The engine, or a script of another mod, deletes the group of a living wave (ruling
-- T37-14). The engine reports the order as failed for a group that is invalid by then;
-- a script that destroys it reports nothing of the order, and every member as removed
-- from a group that is gone on 2.0, nothing on 2.1. The members form a new group under
-- the same record, and go on with the order they had.
do
  local losses=0
  wave_notes.file_loss=function(...) losses=losses+1 return file_loss(...) end
  local function sent(id)
    local s=fresh()
    storage.fed_cycle=nil
    losses,made=0,{}
    local units={unit(),unit(),unit()}
    local g=group(id,units)
    local wave=wave_registry.register(g,1,0)
    wave.phase,wave.target,wave.dispatch_slots='dispatched',{kind='sector',goal=at(-300)},3
    wave.steps={walk(-60),walk(-120),walk(-300)}
    wave_steps.advance(wave,0)
    complete(g,'success',10)
    assert(wave.step==2)
    return s,wave,g,units
  end
  local function gone(g,units,how)
    rawset(g,'valid',false)
    for _,u in ipairs(units) do
      u.commandable.parent_group=nil
      if how=='script 2.0' then waves.unit_removed{group=g,unit=u,tick=20} end
    end
    if how=='engine' then
      assert(waves.on_command_completed{unit_number=43,result=R.fail,tick=20,was_distracted=false}==true,'the order of the lost group is nobody\'s')
      assert(#made==1,'the members waited for a check')
    end
  end
  for _,how in ipairs{'engine','script 2.0','script 2.1'} do
    local s,wave,g,units=sent(43)
    local first=wave.registration
    local own=wave_notes.of(wave)
    gone(g,units,how)
    waves.poll(30,{})
    local new=made[1]
    assert(#made==1 and s.records[43]==wave and wave.group==new,how..': the living wave has no new group')
    for i,u in ipairs(units) do assert(new.list[i]==u,how..': the members join in no order') end
    assert(#new.list==3 and wave.slots==3 and table_size(wave.members)==3,how..': the wave lost living members')
    assert(wave.phase=='dispatched' and wave.step==2 and wave.dispatch_slots==3 and wave.target.goal.x==-300 and wave_notes.of(wave)==own,
      how..': the wave lost what it was doing')
    assert(new.orders==1 and new.started==1 and new.command.destination.x==-120,how..': the new group did not get the order once')
    -- The engine reports the old group late; the wave is the new one's.
    waves.on_destroyed{registration_number=first,useful_id=43,tick=60}
    assert(not s.marked[43] and s.registrations[wave.registration]==43 and waves.is_wave(new),how)
    assert(complete(new,'success',100) and wave.step==3 and new.command.destination.x==-300,how..': the wave does not go on')
    assert(waves.status().cycle.outcomes.done==nil and losses==0)
    -- A death in the new group is one of the wave.
    waves.entity_died{entity=units[1],tick=110}
    assert(wave.slots==2 and s.marked[43],how..': the wave does not count a death any more')
  end

  -- Only what still lives and stands in no other group: the rest is not its own any more.
  do
    local s,wave,g,units=sent(43)
    gone(g,units)
    units[1].valid=false
    units[2].commandable.parent_group=group(99,{})
    waves.poll(30,{})
    assert(wave.group==made[1] and #made[1].list==1 and wave.slots==1 and not wave.members[units[2].unit_number])
    s,wave,g,units=sent(43)
    gone(g,units)
    local other=group(99,{})
    for _,u in ipairs(units) do u.commandable.parent_group=other end
    waves.poll(30,{})
    assert(#made==0 and not s.records[43] and waves.status().cycle.outcomes.done==1 and losses==0,
      'a wave whose members live in other groups is not at its end')
    s,wave,g,units=sent(43)
    gone(g,units)
    for _,u in ipairs(units) do u.valid=false end
    waves.poll(30,{})
    assert(#made==0 and not s.records[43] and waves.status().cycle.outcomes.destroyed==1 and losses==1,
      'a wave without a living member is not dead')
  end

  -- With many waves the next slot finds it, whichever waves it visits.
  do
    local s,wave,g,units=sent(43)
    for i=1,10 do wave_registry.register(group(i),1,0) end
    s.cursor=0
    gone(g,units)
    waves.poll(30,{})
    assert(wave.group==made[1],'the lost group waits for its turn')
  end

  -- A wave that waits for the re-issue of its order waits on.
  do
    local _,wave,g,units=sent(43)
    complete(g,'fail',20)
    gone(wave.group,units)
    waves.poll(45,{})
    assert(#made==2 and made[2].command.type==defines.command.stop and made[2].command.ticks_to_wait==35,'the wait began anew')
    complete(made[2],'success',80)
    assert(made[2].command.destination.x==-120 and made[2].orders==2)
  end

  -- The second time within 600 ticks the wave walks home, and one on its way home is
  -- dissolved in place; later it goes on again.
  do
    local s,wave,g,units=sent(43)
    gone(g,units)
    waves.poll(30,{})
    gone(made[1],units)
    waves.poll(630,{})
    assert(#made==2 and wave.phase=='dispatched' and made[2].command.destination.x==-120,'600 ticks later the wave did not go on')
    assert(table_size(s.groups)==1 and s.groups[made[2].unique_id]==43,'the index kept a group that is gone')
    gone(made[2],units)
    waves.poll(1215,{})
    assert(#made==3 and wave.phase=='home' and s.released.group_lost==1 and made[3].command.distraction==defines.distraction.none
      and made[3].started==1 and made[3].orders==1,'the second lost group did not send the wave home')
    gone(made[3],units)
    waves.poll(1800,{})
    assert(not s.records[43] and not made[4].valid and s.released.home_unreachable==1 and losses==1
      and not made[4].started,'a wave that lost its group again on its way home was not dissolved')
    for _,u in ipairs(units) do assert(u.valid and not u.commandable.parent_group) end
  end
  wave_notes.file_loss=file_loss
end
print('PASS a living wave whose group is deleted goes on in a new one, once in 600 ticks')

-- A wave below 1 slot dissolves in place; its units are never killed.
do
  local s=fresh()
  local small=unit('fed-mite')
  local g=group(60,{small,unit()})
  local wave=wave_registry.register(g,1,0)
  wave_steps.advance(wave,0)
  rawset(g,'list',{small})
  waves.unit_removed{group=g,unit={unit_number=small.unit_number+1,name='small-biter'},tick=5}
  waves.poll(15,{})
  assert(not g.valid and g.destroyed==1 and not s.records[60] and s.released.small==1,'a wave under 1 slot stayed')
  assert(small.valid,'a member was killed')
end
print('PASS a wave under 1 slot dissolves in place')

-- A member that another mod sent off to wander comes back to its wave at the next look, a few at each, and the same one not again
-- within 600 ticks. The engine's own wander, any other order and a wave that is gone bring nobody back.
do
  local s=fresh()
  local units={}
  for i=1,12 do units[i]=unit() end
  local g=group(70,{table.unpack(units)})
  local joined={}
  g.add_member=function(u)
    joined[#joined+1]=u.unit_number
    u.commandable.parent_group,u.commandable.command=g,nil
    g.list[#g.list+1]=u
    waves.unit_added{group=g,unit=u,tick=game.tick}
  end
  local wave=wave_registry.register(g,1,0)
  local function send(u,order,tick)
    for i,e in ipairs(g.list) do if e==u then table.remove(g.list,i) break end end
    u.commandable.parent_group,u.commandable.command=nil,order
    waves.unit_removed{group=g,unit=u,tick=tick}
  end
  local function poll(tick) game.tick=tick waves.poll(tick,{}) return #joined end
  local wander={type=defines.command.wander,ticks_to_wait=4294967295,radius=10}
  send(units[1],wander,10)
  assert(wave.slots==11 and poll(15)==1 and joined[1]==units[1].unit_number and wave.members[joined[1]]==units[1] and wave.slots==12,
    'the member did not come back')
  send(units[1],wander,20)
  assert(poll(600)==1,'it came back again too soon')
  assert(poll(615)==2 and not s.strays,'it did not come back a second time')
  send(units[2],{type=defines.command.wander,radius=10},616)
  send(units[3],{type=defines.command.stop,ticks_to_wait=60},616)
  assert(poll(630)==2,'an animal of the engine or with an order was taken back')
  for i=4,12 do send(units[i],wander,640) end
  assert(poll(645)==10 and poll(660)==11,'the look is not bounded')
  -- An animal that is gone by the time its leaving is told is found missing.
  waves.unit_removed{group=g,unit={valid=false},tick=661}
  assert(s.marked[70],'the wave is not checked')
  send(units[4],wander,1300)
  s.records[70]=nil
  assert(poll(1305)==11 and not s.strays,'an animal of no wave came back')
end
print('PASS members that another mod sends off come back')

-- Another mod commands groups of the enemy: from the third on the state says so. A party of the Director's is none.
do
  fresh()
  local function other(change)
    local g=setmetatable({unique_id=900,valid=true,is_unit_group=true,is_script_driven=true,force=enemy,surface=surface,members={unit()}},nil)
    if change then change(g) end
    waves.on_gathered{group=g,tick=5}
    return g
  end
  local own=unit()
  storage.fed_combat=storage.fed_combat or {}
  local operations=storage.fed_combat.operations
  storage.fed_combat.operations={[1]={recruits={[own.unit_number]='melee'}}}
  -- Where the Director commands nothing nobody would count them.
  surface.peaceful_mode=true
  other()
  assert(not (storage.fed_waves and storage.fed_waves.sighted),'a group is kept though nobody looks at it')
  surface.peaceful_mode=false
  other(function(g) g.members={own} end)
  other(function(g) g.surface={name='vulcanus',index=2} end)
  other(function(g) g.force={name='player'} end)
  other(function(g) g.valid=false end)
  -- One that is over by the next look was nothing.
  other().valid=false
  other() other()
  assert(not storage.fed_waves.others,'a group is counted before it is looked at')
  waves.poll(15,{})
  assert(storage.fed_waves.others==2 and not waves.status().other_groups,'two groups are enough')
  other()
  waves.poll(30,{})
  waves.poll(45,{})
  assert(waves.status().other_groups==3,'the groups of another mod are not told of')
  storage.fed_combat.operations=operations
end
print('PASS groups of another mod are noted')

-- Bound: with 256 records a new group is still registered, and the oldest
-- dispatched wave is released when its current order completes.
do
  local s=fresh()
  local oldest
  for i=1,256 do
    local g=group(1000+i)
    local wave=wave_registry.register(g,1,300-i)
    wave.phase=i<=250 and 'dispatched' or 'holding'
    wave.steps={walk(-60),walk(-120)}
    wave_steps.advance(wave,0)
    if i==250 then oldest=wave end
  end
  local newest=wave_registry.register(group(2000),1,400)
  assert(s.records[2000]==newest and table_size(s.records)==257,'the 257th group was not registered')
  assert(oldest.release_due=='bound','the oldest dispatched wave was not chosen')
  for id,wave in pairs(s.records) do assert(wave==oldest or not wave.release_due,'wave '..id..' was chosen too') end
  assert(oldest.group.command.destination.x==-60,'the bound cut the current order short')
  complete(oldest.group,'success',500)
  assert(oldest.phase=='home' and s.released.bound==1 and oldest.group.command.destination.x==53)
end
print('PASS above 256 records the oldest dispatched wave is released when its order completes')

-- The bound always holds: with no wave sent at a target, the oldest wave in
-- any phase is released when its current order completes.
do
  local s=fresh()
  local oldest
  for i=1,256 do
    local wave=wave_registry.register(group(3000+i),1,300-i)
    wave.phase='holding'
    wave.hold_deadline=99999
    wave.steps={{type='stop',ticks=600},walk(-60)}
    wave_steps.advance(wave,0)
    if i==256 then oldest=wave end
  end
  wave_registry.register(group(4000),1,400)
  assert(oldest.release_due=='bound','with no dispatched wave the bound released nothing')
  for id,wave in pairs(s.records) do assert(wave==oldest or not wave.release_due,'wave '..id..' was chosen too') end
  complete(oldest.group,'success',500)
  assert(oldest.phase=='home' and s.released.bound==1)
end
print('PASS above 256 records the oldest wave of any phase goes when no wave is dispatched')

-- The bound never picks a wave already walking home: a released wave would
-- otherwise be sent home twice.
do
  local s=fresh()
  local walking,next_oldest
  for i=1,256 do
    local wave=wave_registry.register(group(5000+i),1,300-i)
    wave.phase='holding'
    wave.hold_deadline=99999
    wave.steps={{type='stop',ticks=600},walk(-60)}
    wave_steps.advance(wave,0)
    if i==256 then walking=wave end
    if i==255 then next_oldest=wave end
  end
  wave_steps.release(walking,'stale')
  assert(walking.phase=='home')
  wave_registry.register(group(6000),1,400)
  assert(not walking.release_due and next_oldest.release_due=='bound','the bound chose a wave walking home')
  complete(walking.group,'fail',500)
  complete(walking.group,'success',560)
  assert(walking.group.command.type==defines.command.go_to_location and s.released.stale==1 and not s.released.bound)
end
print('PASS the bound skips a wave already walking home')

-- Switches under load (Review Focus 1): the map switched off, reference mode
-- or peaceful mode dissolves every wave in place in that tick; no group stays
-- on stop and no unit is killed.
do
  local options={enabled=true,recruitment='free-units',reference=false}
  for _,case in ipairs{
    {reason='disabled',set=function() options.enabled=false end},
    {reason='reference',set=function() options.reference=true end},
    {reason='peaceful',set=function() surface.peaceful_mode=true end}} do
    local s=fresh()
    options.enabled,options.reference=true,false
    local groups,units={},{}
    for i,phase in ipairs{'holding','dispatched','breach','home','staging'} do
      local u=unit()
      units[i]=u
      groups[i]=group(70+i,{u})
      local wave=wave_registry.register(groups[i],1,0)
      wave.phase=phase
      wave.hold_deadline=phase=='holding' and 3000 or nil
      wave.steps=phase=='holding' and {{type='stop',ticks=600}} or {walk(-60)}
      wave_steps.advance(wave,0)
    end
    local failing=wave_registry.state().records[72]
    complete(groups[2],'fail',100)
    groups[2]=failing.group
    assert(groups[2].command.type==defines.command.stop,'no wave waited for a re-issue')
    assert(waves.switch(options)==true and table_size(s.records)==5,'an enabled map dissolved waves')
    case.set()
    assert(waves.switch(options)==false,case.reason..': the Director still commands waves')
    assert(next(s.records)==nil and s.released[case.reason]==5,case.reason..': not every wave was dissolved')
    for i,g in ipairs(groups) do
      assert(not g.valid and g.destroyed==1 and not g.command,case.reason..': a group stayed')
      assert(units[i].valid,case.reason..': a unit was killed')
    end
  end
end
print('PASS switching the map off, reference mode or peaceful mode dissolves every wave in that tick')

-- A wave that gathers at home answers a fight at a nest near it (update 0.33, topic E): it
-- attacks around the fight, walks back and waits on, and its wait runs on meanwhile.
do
  local engagements=require('field.engagements')
  local breach=require('field.breach')
  local cycle=require('campaign.wave_cycle')
  local deaths=require('campaign.death_memory')
  local wave_log=require('campaign.wave_log')
  local combat=storage.fed_combat
  local base=combat.bases[1]
  local rules={difficulty='medium'}
  -- The waves are sent along the pollution, which rises to the east.
  local clean=surface.get_pollution
  surface.get_pollution=function(p) return 1000+p.x end
  local function fight(at_x,last) combat.fights={[1]={from=last-120,last=last,at=at(at_x),sector='nauvis/1,0'}} return combat.fights[1] end
  -- A wave of the units that waits at its base since the tick.
  local function waiting(id,since,units,base_id)
    local g=group(id,units or {unit(),unit(),unit(),unit()})
    local wave=wave_registry.register(g,base_id or 1,since)
    wave.phase,wave.gathers='gathering',since
    wave.steps={{type='stop',ticks=600,distraction='by_enemy'}}
    wave_steps.advance(wave,since)
    return wave,g
  end
  local function quiet(tick) combat.fights=nil game.tick=tick end

  fresh()
  storage.fed_wave_log=nil
  local wave,g=waiting(100,0)
  game.tick=1000
  assert(wave_home.defend_home(base,{base},fight(40,1000),0,1000)==wave and wave.phase=='defending')
  local c=g.command
  assert(c.type==defines.command.attack_area and c.destination.x==40 and c.radius==24 and c.distraction==defines.distraction.by_enemy,
    'the wave does not attack around the fight')
  assert(not wave_home.defend_home(base,{base},combat.fights[1],0,1060),'a wave that defends was called again')
  -- The engine ends an attack on an area after one round.
  fight(45,1200)
  complete(g,'success',1210)
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==45,'the wave did not go on where the fight is')
  -- The fight is over: 600 ticks without a hit and the wave in no fight of its own.
  waves.decide(1800,rules)
  assert(wave.defense.base==1,'the wave left before the fight was over')
  wave_watch.hit{cause=g.list[1],entity={valid=true,type='car',name='car',position={x=0,y=0}},final_damage_amount=1,final_health=9,tick=1780}
  wave.fought=1860
  waves.decide(1860,rules)
  assert(wave.defense.base==1,'the wave turned its back on an attacker')
  wave.fought=1981
  waves.decide(1981,rules)
  c=g.command
  assert(wave.phase=='defending' and not wave.defense.base and c.type==defines.command.go_to_location and c.destination.x==0
    and c.distraction==defines.distraction.by_damage,'the wave did not walk back to its place')
  complete(g,'success',2300)
  assert(wave.phase=='gathering' and g.command.type==defines.command.go_to_location and g.command.distraction==defines.distraction.by_enemy and wave.gathers==0,
    'the wave does not wait on, or its wait began anew')
  -- 1,800 ticks after its call it may be called again.
  assert(not wave_home.defend_home(base,{base},fight(40,2790),0,2799) and wave_home.defend_home(base,{base},fight(40,2790),0,2800)==wave)
  -- Its time at the fight is 1,800 ticks, and as long again while that goes on and the wave
  -- would only wait at home.
  fight(40,4599)
  wave.fought=4599
  waves.decide(4599,rules)
  assert(wave.defense.base==1)
  waves.decide(4600,rules)
  assert(wave.defense.base==1 and wave.defense.from==4600,'the wave walks home from a fight that goes on')
  quiet(4601)
  waves.decide(4601,rules)
  assert(not wave.defense.base,'the wave stays without a fight')
  -- One that lost half of what it came with goes: its nest is a killing ground.
  for _,lost in ipairs{1,2} do
    local d,slots=wave.defense,wave.slots
    d.base,d.from,d.slots=1,2800,slots
    wave.slots=slots-lost
    fight(40,4600)
    waves.decide(4600,rules)
    assert((d.base==1)==(2*wave.slots>slots),'a wave of '..slots..' that lost '..lost..' at the fight: '..tostring(d.base))
    wave.slots=slots
  end
  quiet(4601)
  wave.defense.base=nil
  -- The support report shows both calls once the wave is sent.
  quiet(10800)
  complete(g,'success',4900)
  game.tick=10800
  waves.decide(10800,rules)
  assert(wave.phase=='dispatched','the wave that waited long enough was not sent: '..wave.phase)
  local events=storage.fed_wave_log[1].events
  assert(#events==2 and events[1].what=='defend' and events[1].tick==1000 and events[1].at.x==40 and events[1].n==4
    and events[2].tick==2800 and wave.early==nil,'the report does not show the calls')

  -- Whoever pokes the nest for ever holds the wave back by 1,800 ticks at most.
  for _,walks in ipairs{30,400} do
    fresh()
    local held,hg=waiting(101,0)
    local given,left=0,nil
    for tick=60,16000,60 do
      game.tick=tick
      fight(40,tick)
      if wave_home.defend_home(base,{base},combat.fights[1],0,tick) then given=given+1 end
      local order=hg.command
      if order and order.type~=defines.command.stop and tick%walks<60 then complete(hg,'success',tick) end
      waves.decide(tick,rules)
      if held.phase~='gathering' and held.phase~='defending' then left=tick break end
    end
    assert(given>=1 and left and left<=10800+1800+60,'a wave called '..given..' times left at '..tostring(left))
  end

  -- A wave whose wait is over, or with its mass, goes from the fight, not back first.
  fresh()
  wave,g=waiting(102,0)
  wave_home.defend_home(base,{base},fight(40,10700),0,10700)
  quiet(10860)
  waves.decide(10860,rules)
  assert(wave.phase=='dispatched','the wave walked back although its wait was over')
  fresh()
  wave,g=waiting(102,0)
  wave_home.defend_home(base,{base},fight(40,10000),0,10000)
  quiet(10620)
  waves.decide(10620,rules)
  assert(wave.phase=='defending' and g.command.type==defines.command.go_to_location)
  waves.decide(10800,rules)
  assert(wave.phase=='dispatched','the wave went back to its place although its wait was over')

  -- A fight it cannot get to, and then not back either: it waits on where it stands.
  fresh()
  wave,g=waiting(103,0)
  wave_home.defend_home(base,{base},fight(40,1000),0,1000)
  for i=1,3 do
    complete(g,'fail',1000+100*i)
    g=wave.group
    if i<3 then complete(g,'success',1060+100*i) end
  end
  assert(wave.phase=='defending' and not wave.defense.base and g.command.type==defines.command.go_to_location,
    'a wave that cannot get to the fight did not turn back')
  for i=1,3 do
    complete(g,'fail',1400+100*i)
    g=wave.group
    if i<3 then complete(g,'success',1460+100*i) end
  end
  assert(wave.phase=='gathering' and g.command.type==defines.command.go_to_location and wave_registry.state().records[103],'the wave was lost on its way back')

  -- Which waves come: only those that gather, at the bases given, the one that is there
  -- first, in time, not on call for something else, and not where half of it would have died.
  fresh()
  combat.bases[2]={id=2,anchor={x=90,y=0},members={},book={cards={},defenses={},visits={},radars={}}}
  local both={base,combat.bases[2]}
  for i,phase in ipairs{'adopted','staging','holding','dispatched','breach','home'} do
    local other=waiting(200+i,0)
    other.phase=phase
  end
  local f=fight(40,1000)
  assert(not wave_home.defend_home(base,both,f,0,1000),'a wave that does not gather left its order')
  local far,fg=waiting(210,0,nil,2)
  rawset(fg,'position',at(131))
  assert(not wave_home.defend_home(base,both,f,0,1000),'a wave came that is there after half its time')
  rawset(fg,'position',at(129))
  assert(not wave_home.defend_home(base,{base},f,0,1000),'a wave of a base out of the radius came')
  assert(not wave_home.defend_home(base,both,f,2,1000),'a wave of four went where two had died')
  far.release_due='bound'
  assert(not wave_home.defend_home(base,both,f,0,1000),'a wave that is to be released came')
  far.release_due=nil
  local near,ng=waiting(211,0)
  rawset(ng,'position',at(10))
  assert(wave_home.defend_home(base,both,f,1,1000)==near and wave_home.defend_home(base,both,f,1,1000)==far,'not the wave that is there first')
  combat.bases[2]=nil

  -- A breach call takes a wave out of the fight; a hit of a wave that defends starts no pause.
  local entry={id=1,position=at(-60),dead=1}
  assert(breach.callable(near,entry,1000),'a wave that defends misses a breach call')
  local hunter=near.group.members[1]
  storage.fed_brood={stock={[hunter.unit_number]={origin=1}}}
  local wall={valid=true,type='radar',unit_number=9999,force={name='player',players={{}}}}
  enemy.get_friend,enemy.get_cease_fire=function() return false end,function() return false end
  game.forces.neutral={}
  assert(not cycle.strikes(hunter,wall),'a wave that defends a nest starts the pause')
  near.phase='dispatched'
  assert(cycle.strikes(hunter,wall),'a wave that attacks starts no pause any more')
  near.phase='defending'
  storage.fed_brood=nil

  -- What it loses counts for the sector of the fight.
  for _,u in ipairs(ng.list) do
    u.commandable.parent_group=ng
    u.position=at(300)
    waves.entity_died{entity=u,tick=1010}
    u.valid=false
  end
  rawset(ng,'list',{})
  waves.poll(1020,{})
  assert(not wave_registry.state().records[211] and deaths.count(combat,1,'nauvis/1,0',1020)==4,'the dead of the wave were not filed at the fight')
  combat.bases[1].book.deaths=nil

  -- It comes back while another waits: they merge, and the report knows both calls.
  fresh()
  storage.fed_wave_log=nil
  wave,g=waiting(104,0)
  wave_home.defend_home(base,{base},fight(40,1000),0,1000)
  local more,mg=waiting(105,500,{unit(),unit(),unit(),unit(),unit()})
  mg.add_member=function(u)
    for i,e in ipairs(g.list) do if e==u then table.remove(g.list,i) break end end
    u.commandable.parent_group=mg
    mg.list[#mg.list+1]=u
  end
  wave_log.event(more,'defend',at(7),5,900)
  quiet(1700)
  waves.decide(1700,rules)
  complete(g,'success',1900)
  assert(not wave_registry.state().records[104] and more.slots==9 and more.phase=='gathering' and more.gathers==0,'the waves did not merge')
  assert(#more.early==2 and more.early[1].tick==900 and more.early[2].tick==1000,'the merged wave forgot a call')

  -- A group of the engine took in more units, gathered again and was sent at what pollutes: its wave gets its own
  -- order back, also where that is of the same type. A group the Director made starts on the order it has.
  local boiler={type=defines.command.attack_area,destination=at(24),radius=10,distraction=defines.distraction.by_enemy}
  for phase,order_type in pairs{gathering=defines.command.go_to_location,defending=defines.command.attack_area,recovers=defines.command.stop} do
    fresh()
    wave,g=waiting(106,0)
    if phase=='gathering' then complete(g,'success',60)
    elseif phase=='defending' then wave_home.defend_home(base,{base},fight(40,1000),0,1000)
    else
      wave.phase,wave.steps='dispatched',{walk(-60)}
      wave_steps.advance(wave,0)
      complete(g,'fail',100)
      -- What failed goes on in a group of the Director; here it is still the one the wave came with.
      g=wave.group
      g.unique_id=106
    end
    local own=g.command
    assert(own.type==order_type)
    g.command=boiler
    waves.on_gathered{group=g,tick=phase=='recovers' and 110 or 1010}
    assert(g.command~=boiler and g.command.type==order_type,phase..': the wave goes at the boiler')
    assert(order_type==defines.command.stop or g.command.destination.x==own.destination.x)
    g.unique_id=107
    wave_registry.state().groups[107]=106
    local orders=g.orders
    waves.on_gathered{group=g,tick=1020}
    assert(g.orders==orders,phase..': a group that starts got its order twice')
  end
  combat.fights=nil

  -- A group in a fight takes no order. What waits no longer leaves it in a new group, and so does one that turns back
  -- from a nest and a clutch whose wave is gone. One that waits on leaves it once nobody has hit anything for 200 ticks.
  local fighting=defines.group_state.attacking_target
  local function left(what,phase)
    assert(wave.group~=g and not g.valid and wave.group.started==1 and wave.phase==phase,what..': '..wave.phase..' in the fight it was in')
  end
  fresh()
  wave,g=waiting(108,0)
  g.state=fighting
  quiet(10740)
  waves.decide(10740,rules)
  assert(wave.group==g and wave.phase=='gathering')
  game.tick=10800
  waves.decide(10800,rules)
  left('a wave whose wait is over','dispatched')
  fresh()
  wave,g=waiting(109,0)
  wave_home.defend_home(base,{base},fight(40,1000),0,1000)
  g.state=fighting
  quiet(1800)
  waves.decide(1800,rules)
  left('a wave that turns back','defending')
  assert(wave.group.command.destination.x==0)
  fresh()
  wave,g=waiting(110,0)
  wave.phase,wave.clutch,wave.staging,wave.target='staging',{bought=0},at(200),{sector='nauvis/12,0'}
  g.state=fighting
  waves.decide(1800,rules)
  left('a clutch without its wave','home')
  for _,hits in ipairs{false,true} do
    fresh()
    wave,g=waiting(111,0)
    g.state=fighting
    for tick=15,600,15 do
      game.tick=tick
      if hits and tick%150==0 then
        wave_watch.hit{cause=g.list[1],entity={valid=true,type='car',name='car',position=at(0)},final_damage_amount=1,final_health=9,tick=tick}
      end
      waves.poll(tick,{})
      if tick%60==30 then waves.decide(tick,rules) end
      if wave.group~=g then break end
    end
    if hits then assert(wave.group==g,'the wave leaves a fight in which it hits')
    else
      left('a wave that waits','gathering')
      assert(game.tick==270 and wave.group.command.type==defines.command.go_to_location,'it left after '..game.tick)
    end
  end
  combat.fights,surface.get_pollution=nil,clean
end
print('PASS a wave at home answers a fight, waits on and is sent in its time')

-- Decisions due: a holding wave goes at its hold deadline, also when another is still on
-- its way to it.
do
  fresh()
  order.coming=function() return true end
  local g=group(80)
  local wave=wave_registry.register(g,1,0)
  wave.phase,wave.hold_deadline='holding',1800
  wave.steps={{type='stop',ticks=600},walk(-90)}
  wave_steps.advance(wave,0)
  waves.decide(1740,{})
  assert(wave.phase=='holding' and g.command.type==defines.command.stop)
  waves.decide(1800,{})
  assert(wave.phase=='dispatched' and wave.step==2 and g.command.destination.x==-90,'the hold outlived its deadline')
  local status=waves.status()
  assert(status.commanded==1 and status.holding==0 and status.engaged==0 and status.breaches==0)
end
print('PASS a holding wave goes at its hold deadline')

-- The completed order of a wave whose last unit died, while its group is still there: a wave
-- that waited at home, or walked to its staging point, plans nothing for nobody. The next check
-- ends it.
do
  local free_spot,machine=surface.find_non_colliding_position,prototypes.entity['assembling-machine-1']
  surface.find_non_colliding_position=function(name,p)
    assert(type(name)=='string','the engine was asked for a free place without a unit name')
    return {x=p.x+3,y=p.y}
  end
  prototypes.entity['assembling-machine-1']={name='assembling-machine-1',radius=1.5}
  local book=storage.fed_combat.bases[1].book
  local cards,director=book.cards,storage.fed_director
  local budget=require('campaign.wave_budget')
  storage.fed_director=budget.new(0,budget.rules(require('campaign.map_rules').get()))
  local goal={id=9,name='assembling-machine-1',kind='assembling-machine',position=at(400),seen=0,delivered=0,hops=0,
    trail={1},risk=0,guns=0,purpose_rank=3}
  book.cards={goal}
  for case,set in pairs{
    ['that waited at home']=function(wave)
      wave.phase,wave.gathers,wave.steps='gathering',0,{{type='stop',ticks=600,distraction='by_enemy'}}
    end,
    ['on its way to its staging point']=function(wave)
      wave.phase,wave.arrival,wave.staging,wave.steps='staging','staging',at(200),{walk(200)}
      wave.hold_from,wave.hold_deadline=0,99999
      wave.target={kind='sector',card=goal,sector='nauvis/12,0',goal=at(400)}
    end} do
    fresh()
    local g=group(95,{unit(),unit()})
    local wave=wave_registry.register(g,1,0)
    set(wave)
    wave_steps.advance(wave,0)
    for _,u in ipairs(g.list) do
      waves.entity_died{entity=u,tick=100}
      u.valid=false
    end
    rawset(g,'list',{})
    assert(next(wave.members)==nil)
    assert(complete(g,'success',18000) and g.orders==1,'an emptied wave '..case..' got an order')
    waves.poll(18015,{})
    assert(not wave_registry.state().records[95],'an emptied wave '..case..' goes on')
  end
  book.cards,storage.fed_director=cards,director
  surface.find_non_colliding_position,prototypes.entity['assembling-machine-1']=free_spot,machine
end
print('PASS the completed order of an emptied wave plans nothing')

-- A compound step is one set_command with return_last.
do
  fresh()
  local g=group(90)
  local wave=wave_registry.register(g,1,0)
  wave.steps={{type='compound',commands={walk(-40),{type='attack_area',destination=at(-100),radius=16,distraction='by_enemy'}}}}
  wave_steps.advance(wave,0)
  local c=g.command
  assert(g.orders==1 and c.type==defines.command.compound and c.structure_type==defines.compound_command.return_last)
  assert(#c.commands==2 and c.commands[1].type==defines.command.go_to_location and c.commands[2].type==defines.command.attack_area)
  assert(wave.command_point.x==-100,'a compound order is not named by its last step')
end
print('PASS a compound step is issued as one return_last command')
