-- The wave cycle and Director clutches (spec 5.2.11, 5.5.4, 5.9.7 in-flight
-- assaults): a base's cycle runs from one dispatched wave to the next. At
-- dispatch the base buys the next cycle's clutch at
-- once; the clutch hatches ahead, waits at its nests and joins the wave that waits
-- there, the next adopted one, or one at its staging point. Without a wave it leaves
-- only for an open hole (ruling WS-1), or alone when no native group took it along within
-- 36,000 ticks (ruling WS-6). The 0.20 assault start rule is gone.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name,f.enemy.index='enemy','player',2
local evolution=0
f.enemy.get_evolution_factor=function() return evolution end
f.map.peaceful_mode=false
-- A thin haze lies everywhere: a pollution trail has something to follow (ruling R5),
-- and as every heading reads alike it leaves on the first one, east.
f.map.get_pollution=function() return 1 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
-- Vanilla big biters take 2 slots (2.1.25), small biters 1; a clutch pays
-- 1 credit for a small biter and 3 for a big one.
prototypes.mod_data={['fed-turret-priors']=f.priors,['fed-roles']={data={units={['small-biter']={role='biter',tier=1,slots=1,price=1,evolution=0},
  ['big-biter']={role='biter',tier=3,slots=2,price=3,evolution=.5},
  ['fed-scout-biter-1']={role='scout',tier=1,chassis='biter',slots=1,price=1,evolution=0}}}}}
prototypes.entity['small-biter'].speed=.2
prototypes.entity['big-biter']={speed=.15,collision_mask={layers={player=true}}}
-- The census reads whether a scout can walk away from a nest in the haze, and a clutch hatches on ground.
dofile('qa/lua/roles_fixture.lua').walkers(prototypes.entity)
storage.fed_compatibility=require('compat.rules').describe({})

local SMALL={unit='small-biter',spawn_points={{evolution_factor=0,weight=.3},{evolution_factor=.6,weight=0}}}
local BIG={unit='big-biter',spawn_points={{evolution_factor=.5,weight=0},{evolution_factor=1,weight=.4}}}

-- Groups as the engine keeps them: every command is logged, add_member moves
-- a unit, destroy() only unlinks and leaves the units without an order. Script groups are made the same way.
local next_group=700
local function group_of(members,x,y)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.start_moving=function() end
  g.destroy=function()
    for _,u in ipairs(g.members) do if u.valid then u.commandable.parent_group,u.commandable.command=nil,nil end end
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
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local made={}
f.map.create_unit_group=function(q)
  local g=group_of({},q.position.x,q.position.y)
  g.is_script_driven=true
  made[#made+1]=g
  return g
end
-- Hatchlings stand at their nest as the brood leaves them.
f.map.create_entity=function(q)
  local u=f.entity('unit',q.name,q.position.x,q.position.y,q.force)
  u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  u.commandable={set_command=function(c) u.commandable.command=c end}
  return u
end

local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local cycle=require('campaign.wave_cycle')
local brood=require('campaign.brood')
local budget=require('campaign.wave_budget')
local map_rules=require('campaign.map_rules')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local born=require('campaign.brood_units')
local session=require('inference.map_session')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
home.prototype.result_units={SMALL,BIG}
home.prototype.spawn_cooldown={min=360,max=150}
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
s.offer=1
-- The scout nursery is the home nest, as where the factory's plume reaches it;
-- the scent census that chooses it is scent_origin_spec's.
budget.scout_nursery=function() return home end
bases.migrate(s)
local base=bases.of(s,home)

-- How many clutches were bought.
local function bought() return storage.fed_cycle and storage.fed_cycle.bought or 0 end

local function units(x,y,count,name)
  local list={}
  for i=1,count do
    local u=f.entity('unit',name or 'small-biter',x,y,f.enemy)
    u.commandable,u.ai_settings={},{join_attacks=true,allow_try_return_to_spawner=true}
    list[i]=u
  end
  return list
end
local function vanilla(x,y,count,name) return group_of(units(x,y,count,name),x,y) end
local function move(g,p)
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
end
local function rules()
  local r=budget.rules(map_rules.get())
  r.model_missions=true
  return r
end
-- The group is adopted and sets out at once, as after its wait at the base.
local function gathered(g,tick) return f.sets_out(waves,g,tick) end
-- The group is adopted by the rules of mass: it waits at its base below 0.8 of the
-- target size. Nil when it joined another one.
local function musters(g,tick)
  local id=g.unique_id
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return wave_registry.state().records[id]
end
local function complete(g,tick)
  local before=#g.log
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
  assert(not g.valid or (#g.log==before+1 and g.command),'a completion did not give exactly one order')
end
local function arrive(g,tick)
  local c=g.command
  if c.type==defines.command.compound then c=c.commands[#c.commands] end
  if c.destination then move(g,c.destination) end
  complete(g,tick)
end
-- The 60-tick work as control does it: the brood hatches, then the cycle
-- and the waves decide under the budget's pause.
local function minute(tick)
  game.tick=tick
  storage.fed_director.income_tick=tick
  local r=rules()
  brood.update(tick,r,home)
  local paced=budget.wave_rules(storage.fed_director,r,tick)
  cycle.update(s,tick,paced)
  waves.decide(tick,paced)
end
local function card(id,x,y,seen)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen or 0,hops=0,trail={0},purpose_rank=1}
end
local function gun(id,x,y) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0} end
local function reset(o)
  o=o or {}
  wave_steps.dissolve_all('disabled')
  storage.fed_cycle,storage.fed_brood,storage.fed_assaults=nil,nil,nil
  map_rules.change('fed-difficulty',o.difficulty or 'medium')
  evolution=o.evolution or 0
  storage.fed_director=budget.new(0,rules())
  -- A mature colony: the bank's cap is the configured one.
  storage.fed_director.credits,storage.fed_director.grace_until,storage.fed_director.maturity=o.credits or 20,0,100
  base.book.cards,base.book.defenses,base.book.deaths=o.cards or {card(60,200,0)},o.defenses or {gun(1,180,0)},{}
  base.book.unreachable=nil
  -- The cases take the default decisions with the operation model off,
  -- unless they ask it (wave_questions_spec covers the questions).
  storage.fed_link.roles.operation=o.model and 'ready' or 'off'
  storage.fed_link.pending,storage.fed_questions=nil,nil
  storage.fed_link.pending={}
  -- A wave below the target size of Medium holds in front of the defence until its
  -- deadline, as with another one on its way to it.
  f.awaited(12)
end
-- The host's reply to the group's open question, else to the question closed
-- last, as the game reads it from a synchronized input.
local function answer(group,option,at)
  local p=storage.fed_link.pending['operation:'..group]
  session.receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',role='operation',
    group=group,request=p and p.request or storage.fed_link.closed[#storage.fed_link.closed].request,
    generation=1,option=option,tick=p and p.tick,expires=p and p.expires},source_port=10,player_index=1,tick=at}
end
local function eggs() return brood.assault_eggs(base.id) end
local function clutch_waves()
  local list={}
  for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do
    local w=wave_registry.state().records[id]
    if w.clutch then list[#list+1]=w end
  end
  return list
end

-- The base's cycle.
local function row() return storage.fed_cycle.bases[base.id] end
-- All waves.
local function units_out()
  local list={}
  for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do list[#list+1]=wave_registry.state().records[id] end
  return list
end
-- A hole in the defence that opened at the tick, which was called out already.
local function hole(x,tick)
  local st=require('field.breach').state()
  st.next_id=st.next_id+1
  st.queue[#st.queue+1]={id=st.next_id,position={x=x,y=0},tick=tick,type='wall',dead=9000,wave=0,turrets={},near={},assigned={},called=tick}
end
-- The living units hatched for the base, by unit number.
local function hatchlings()
  local list={}
  for _,id in ipairs(require('field.ordered').keys(storage.fed_brood.stock)) do
    local u=storage.fed_brood.stock[id].unit
    if u.valid and not born.is_scout(u.name) then list[#list+1]=u end
  end
  return list
end
-- The tick by which all eggs of the base are due, 0 without any.
local function due()
  local last=0
  for _,job in pairs(storage.fed_brood.assault_jobs) do
    if job.assault==base.id then last=math.max(last,job.due) end
  end
  return last
end
-- The minutes go by until the base's clutch is ready and waits, or was called at
-- once. Returns that tick; with before, the minute before it is the last to go by.
local function hatch(before)
  local tick=60*math.floor(game.tick/60)
  while true do
    tick=tick+60
    local clutch=row().clutch
    if before and clutch and tick>=due() then return tick end
    minute(tick)
    if not row().clutch or row().clutch.ready then return tick end
  end
end
-- The next wave of the base (o.wave, or one of o.size units adopted 600 ticks
-- before the clutch is due) is out when the clutch is ready, and calls it: the wave
-- holds at its staging point, or walks there (o.walks). Returns the clutch on its way and the wave.
local function called(o)
  o=o or {}
  local wave=o.wave
  if not wave then
    while game.tick+660<due() do minute(60*math.floor(game.tick/60)+60) end
    local g=vanilla(5,0,o.size or 3)
    wave=gathered(g,game.tick+10)
    if not o.walks then arrive(g,game.tick+10) end
    -- The wave holds for a strike at another sector than the one it came for.
    if o.peripheral then wave.target={kind='sector',card=card(68,-60,-200),sector=contacts.sector({x=-60,y=-200}),goal={x=-60,y=-200}} end
  end
  hatch()
  return clutch_waves()[1],wave
end

-- One more nest at the position, of the same base when that is near. Returns it and
-- what takes it off the map again, the last one first.
local function another_nest(x,y)
  -- The registry lines its nests up anew (nest_registry).
  local function relist()
    s.queues=nil
    for _,e in ipairs(s.nests) do e.older,e.newer=nil,nil end
  end
  local nest=f.entity('unit-spawner','biter-spawner',x,y,f.enemy)
  local number=nest.unit_number
  nest.prototype=home.prototype
  local at=#s.nests+1
  s.nests[at]={id=number,nest=nest}
  s.index[number]=at
  relist()
  bases.migrate(s)
  return nest,function()
    bases.remove(s,number)
    s.nests[at],s.index[number]=nil,nil
    relist()
  end
end

-- A wave adapts to the defence of its target as it sets out (campaign/adaptation): an adopted one, and a clutch
-- as it is called, once each.
do
  local adaptation=require('campaign.adaptation')
  local leaves,seen=adaptation.leaves,{}
  adaptation.leaves=function(wave,sector,tick) seen[#seen+1]=wave.id..' '..tostring(sector) return leaves(wave,sector,tick) end
  local ask,asked=adaptation.ask,{}
  adaptation.ask=function(base,tick) asked[#asked+1]=base.id..' '..tick return ask(base,tick) end
  reset()
  local sector=contacts.sector({x=200,y=0})
  local first=gathered(vanilla(5,0,5),0)
  adaptation.ask=ask
  assert(#asked==3 and asked[1]==first.base..' 0','as it buys, as a wave gathers and as it leaves a base asks its neighbours: '..table.concat(asked,', '))
  assert(#seen==1 and seen[1]==first.id..' '..sector,'the adopted wave: '..table.concat(seen,', '))
  local clutch,wave=called()
  assert(#seen==3 and seen[2]==wave.id..' '..sector and seen[3]==clutch.id..' '..sector,'the called clutch: '..table.concat(seen,', '))
  adaptation.leaves=leaves
end
print('PASS waves adapt to their target as they set out')

-- The first adopted wave of a base buys the
-- second wave's clutch: min(bank, target - its size) slots within the brood
-- room, here 12 - 5 = 7 small biters from a bank of 20.
do
  reset()
  gathered(vanilla(5,0,5),0)
  assert(eggs()==7 and storage.fed_director.credits==13,'the first clutch was not sized to the gap: '..eggs())
  -- A second wave of the same cycle buys nothing.
  gathered(vanilla(5,0,3),10)
  assert(bought()==1 and eggs()==7,'a second adopted wave of the first cycle bought again')
  -- A map without a bank buys no clutch.
  reset()
  storage.fed_director=nil
  gathered(vanilla(5,0,5),0)
  assert(eggs()==0,'a base without a bank bought a clutch')
end
print('PASS the first adopted wave buys a clutch sized to the gap')

-- The bank, the brood room (R85: the nursery keeps one scout batch of its
-- own room, 16 - 2) and the target's slots each bound the clutch.
do
  reset{credits=6}
  gathered(vanilla(5,0,5),0)
  assert(eggs()==6,'the bank did not bound the clutch: '..eggs())
  reset{credits=40,difficulty='hard',evolution=.3}
  gathered(vanilla(5,0,5),0)
  assert(eggs()==14,'the brood room did not bound the clutch: '..eggs())
  -- At evolution 0.9 the nest hatches only 2-slot big biters: a gap of 4 slots of a target of 7
  -- takes 2 of them, at 3 credits each.
  local group=game.map_settings.unit_group
  group.max_unit_group_size=7
  reset{evolution=.9}
  gathered(vanilla(5,0,3),0)
  assert(eggs()==2 and storage.fed_director.credits==14,'the clutch overran the slot gap: '..eggs())
  group.max_unit_group_size=200
end
print('PASS the bank, the brood room and the slot gap bound a clutch')

-- A clutch is never smaller than half the target size (ruling N-4), so a base
-- whose groups are larger than the target still adds to them: 6 of a
-- target of 12 after a wave of 40 and after one of 10, 4 of 7 (half is 3.5). The
-- bank and the brood room bound it as before.
do
  local group=game.map_settings.unit_group
  for _,case in ipairs{{last=40,size=6},{last=10,size=6},{last=5,size=7},{last=40,max=7,size=4},{last=3,credits=8,size=8}} do
    reset{credits=case.credits}
    group.max_unit_group_size=case.max or 200
    gathered(vanilla(5,0,case.last),0)
    assert(eggs()==case.size,'after a wave of '..case.last..' the clutch holds '..eggs()..' units')
  end
  group.max_unit_group_size=200
  -- The next large group takes the clutch in and goes with it.
  reset()
  local first=vanilla(5,0,40)
  local a=gathered(first,0)
  arrive(first,100)
  assert(a.phase=='dispatched','a wave above its target size did not go at once')
  local second=vanilla(5,0,40)
  local b=gathered(second,hatch()+10)
  arrive(second,game.tick+1500)
  assert(b.phase=='dispatched' and b.slots==46 and #second.members==46,'a large wave did not go with its clutch')
end
print('PASS a clutch is at least half the target size, also after a larger wave')

-- With the operation model ready the base buys at once as it does without a host, and asks nothing.
do
  reset{model=true}
  gathered(vanilla(5,0,5),0)
  assert(row().clutch and row().clutch.bought==0 and eggs()==7,
    'a base with a host did not buy its clutch at once')
  assert(next(storage.fed_link.pending)==nil,'a base asked a model for its clutch')
end
print('PASS a base with a host buys its clutch at once and asks nothing')

-- The wave question through the wave layer (5.2.9), at a base that knows two
-- sectors: a wave at its staging point holds while its reply may come, even
-- at its target size, and goes on a go answer below it; without a reply the
-- default sends a wave at its target size after the 300-tick window. A hold
-- answer holds the wave only while another wave of the base walks to its
-- staging point, never past its hold deadline.
do
  -- A timing of 1,000 ms leaves room for several waves. No turret covers the way to either
  -- sector, so each is a choice for a wave that came for the other; the gun beside the one
  -- in the east leaves only the one in the north an outpost.
  local function ask_model(defenses)
    reset{model=true,credits=0,cards={card(60,200,0),card(61,0,-200)},defenses=defenses or {gun(1,200,40)}}
    storage.fed_link.median_ms={operation=1000}
  end
  local g,wave
  -- A wave of the size adopted at the tick stands at its staging point 100
  -- ticks later and is asked.
  local function staged(size,tick)
    g=vanilla(5,0,size)
    wave=gathered(g,tick)
    arrive(g,tick+100)
    assert(wave.phase=='holding' and storage.fed_link.pending['operation:wave:'..wave.id],
      'the wave at its staging point was not asked')
  end
  ask_model()
  staged(5,0)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..wave.target.sector,120)
  minute(180)
  assert(wave.phase=='dispatched','the go answer did not send the wave below its target size')
  -- The completion of a hold decides as the minute does.
  ask_model()
  staged(5,500)
  complete(g,610)
  assert(wave.phase=='holding','a completed hold sent the wave before its reply')
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..wave.target.sector,620)
  complete(g,630)
  assert(wave.phase=='dispatched','the completed hold did not send the wave on its go answer')
  -- At its target size (12 slots on Medium at evolution 0) the wave waits
  -- for its reply, then goes by default.
  ask_model()
  staged(12,1000)
  minute(1380)
  assert(wave.phase=='holding','the wave at its target size did not wait for its reply')
  minute(1440)
  assert(wave.phase=='dispatched','the default did not send the wave after the window')
  -- A hold answer while another wave of the base walks to the staging point.
  ask_model()
  g=vanilla(5,0,12)
  wave=gathered(g,2000)
  local walker=gathered(vanilla(5,0,3),2010)
  arrive(g,2100)
  assert(walker.phase=='staging','the second wave does not walk to the staging point')
  answer('wave:'..wave.id,'wave:'..wave.id..':hold',2120)
  minute(2160)
  assert(wave.phase=='holding','the hold answer did not hold the wave')
  for tick=2220,wave.hold_deadline-60,60 do minute(tick) end
  assert(wave.phase=='holding','the hold ended before the deadline while the other wave walks here')
  minute(wave.hold_deadline)
  assert(wave.phase=='dispatched','a hold answer kept the wave past its hold deadline')
  print('PASS through the wave layer an asked wave waits for its reply, goes on its answer and holds no longer than its deadline')

  -- An answer for the other sector, as a sector and as the outpost the base
  -- knows there (the flag of wave_targets): the wave walks to that staging
  -- point and goes as it arrives, below its target size. The default target
  -- is the outpost in the north, which no turret covers; with losses of more than half
  -- the wave there it is the sector in the east, whose guns weigh as much as those losses.
  for _,kind in ipairs{'go','outpost'} do
    ask_model(kind=='outpost' and {gun(1,195,0),gun(2,195,8)} or nil)
    if kind=='outpost' then base.book.deaths[contacts.sector({x=0,y=-200})]={count=4,tick=3000,by_type={}} end
    staged(5,3000)
    local from=wave.target.card.id
    assert(from==(kind=='go' and 61 or 60),'the default target is card '..from)
    local other=kind=='go' and 60 or 61
    answer('wave:'..wave.id,'wave:'..wave.id..':'..(kind=='go' and 'go:'..contacts.sector({x=200,y=0}) or 'outpost:61'),3120)
    local orders=#g.log
    minute(3180)
    assert(wave.phase=='staging' and wave.target.card.id==other and #g.log==orders+1,'the answer did not turn the wave to card '..other)
    arrive(g,3400)
    -- The walk from the east to the north goes round the guns.
    if wave.phase=='staging' then arrive(g,3700) end
    assert(wave.phase=='dispatched' and wave.target.card.id==other,'the turned wave did not go at its new staging point')
  end
  -- The chosen sector has no staging point, so the wave stages elsewhere
  -- again: its answer is spent, and it goes by its hold deadline.
  ask_model()
  staged(5,4000)
  local here=wave.target.card.id
  assert(here==61)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..contacts.sector({x=200,y=0}),4120)
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(name,p,...) if p.x<20 then return find(name,p,...) end end
  minute(4180)
  assert(wave.phase=='staging' and wave.target.card.id==here,'the wave did not fall back to the target it can stage at')
  for tick=4200,wave.hold_deadline-60,60 do
    if wave.phase=='staging' then arrive(g,tick) else minute(tick) end
  end
  assert(wave.phase=='holding','the wave did not hold by default after its turn failed')
  minute(wave.hold_deadline)
  f.map.find_non_colliding_position=find
  assert(wave.phase=='dispatched','an answer without a staging point kept the wave past its hold deadline')
  print('PASS an answer turns a wave to another sector or an outpost once, and without a staging point there the default decides')

  -- What the wave was asked about ends before it went, and no other wave
  -- asks: its answer is spent.
  local east=contacts.sector({x=200,y=0})
  ask_model()
  staged(5,5000)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..east,5120)
  minute(5180)
  assert(wave.phase=='staging' and wave.target.card.id==60)
  waves.entity_died{entity=f.entity('ammo-turret','gun-turret',10,0,f.player),cause=g.members[1],tick=5190}
  waves.field(5220,rules())
  assert(wave.phase=='breach','the wave was not called to the breach')
  local q=storage.fed_questions.waves[wave.id]
  assert(not (q and (q.choice or q.turn or q.turned)),'the wave called to a breach keeps its answer')
  storage.fed_breaches=nil
  -- Its card left the book, so it turned to another sector: the answer for the
  -- first one closes unread, and the wave holds by default where it arrives.
  ask_model()
  g=vanilla(5,0,5)
  wave=gathered(g,4000)
  local second=vanilla(5,0,3)
  gathered(second,4010)
  arrive(g,4100)
  assert(storage.fed_link.pending['operation:wave:'..wave.id] and wave.target.card.id==61)
  base.book.cards={card(60,200,0)}
  arrive(second,4150)
  assert(wave.phase=='staging' and wave.target.card.id==60 and wave.slots==8,'the merged wave did not turn to the other card')
  assert(not storage.fed_link.pending['operation:wave:'..wave.id],'the question about the card that went stayed open')
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..east,4200)
  arrive(g,4300)
  minute(4380)
  assert(wave.phase=='holding','an answer asked for another card sent the wave')
  print('PASS an answer ends with what it was asked about: a breach call, a card that went')
end

-- The cycle: the first wave goes without its clutch, and its dispatch buys
-- nothing while that clutch waits. The clutch hatches and waits at its nests; the
-- next adopted wave takes it along as it is adopted, whatever their sectors, and
-- that dispatch buys the next cycle's clutch exactly once.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  assert(a.phase=='holding')
  local ready=hatch()
  for tick=ready+60,3540,60 do minute(tick) end
  local clutch=hatchlings()
  assert(#clutch==7 and not clutch_waves()[1],'the clutch left its nests')
  for _,u in ipairs(clutch) do
    assert(not u.commandable.parent_group and born.standby(u,u.commandable.command),'a hatchling does not wait at its nest')
  end
  -- The first wave goes at its deadline with its own units; the waiting
  -- clutch keeps the cycle's purchase.
  minute(3600)
  assert(a.phase=='dispatched' and a.dispatch_slots==5,'the first wave did not go with its own units')
  assert(bought()==1 and eggs()==0 and row().clutch,'the first dispatch bought while its clutch waited')
  -- The wave keeps its own default target, now in another sector. It goes with 10
  -- of its 12 slots at its own deadline, so its dispatch buys a clutch of half the
  -- target size, once.
  base.book.cards[2]=card(66,0,-200)
  local bg=vanilla(5,0,3)
  local b=gathered(bg,3700)
  assert(b.target.card.id==66 and b.slots==10 and not row().clutch,'the next wave did not take the clutch along')
  for _,u in ipairs(clutch) do assert(u.commandable.parent_group==bg) end
  arrive(bg,3800)
  for tick=3840,7260,60 do minute(tick) end
  assert(b.phase=='holding' and bought()==1,'the wave went before its hold deadline')
  minute(7320)
  assert(b.phase=='dispatched' and b.dispatch_slots==10,'the wave did not go at its deadline')
  assert(bought()==2 and eggs()==6 and storage.fed_cycle.bought==2,'the second dispatch did not buy the next clutch')
  for tick=7380,7920,60 do minute(tick) end
  assert(bought()==2 and storage.fed_cycle.bought==2,'the next clutch was bought more than once')
  assert(waves.status().cycle.alone==0,'a clutch that joined counted as going alone')
end
print('PASS the clutch waits at its nests, joins the next wave, and each dispatch buys once')

-- Mass (ruling WS-1): a clutch never leaves alone, but for ruling WS-6 below. Without a wave
-- it waits at its nests and the next wave of its base takes it along: whole, or what is left of it.
for _,case in ipairs{'whole','thinned'} do
  reset()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local ready=hatch()
  local list=hatchlings()
  assert(#list==7)
  if case=='thinned' then for i=1,3 do list[i].valid=false end end
  for tick=ready+60,ready+21600,60 do minute(tick) end
  assert(row().clutch and #units_out()==0 and waves.status().cycle.alone==0 and bought()==1,case..': a clutch left its nests alone')
  local wave=gathered(vanilla(5,0,3),ready+21610)
  assert(wave.slots==(case=='whole' and 10 or 7) and not row().clutch,case..': the next wave did not take the clutch')
end
print('PASS a clutch never leaves alone')

-- The one exception (ruling WS-6): a ready clutch that no native group of its base took along
-- within 36,000 ticks goes alone, as a wave of its own with one order, and frees its places in
-- the brood's stock, which all bases share. Until then it waits. It goes only when the budget
-- does not pause (the grace period, the rest after a heavy attack), and a save made while it
-- waits goes on: the wait counts from the tick it was ready.
local ALONE=36000
for _,case in ipairs{'plain','saved','grace','rest'} do
  reset()
  -- In front of the defence nobody is on its way to wait for.
  f.awaited()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local ready=hatch()
  assert(#hatchlings()==7 and brood.status().stock==7)
  local director,paced=storage.fed_director,rules()
  local goes=ready+ALONE
  if case=='grace' then director.grace_until=goes+6000 end
  if case=='rest' then director.peak_tick=goes-30 end
  while budget.defense_only(director,paced,goes) do goes=goes+60 end
  assert((goes>ready+ALONE)==(case~='plain' and case~='saved'),case..': the pause did not reach the limit')
  for tick=ready+60,goes-60,60 do
    -- The book sees its card at every minute.
    base.book.cards={card(60,200,0,tick)}
    minute(tick)
    if case=='saved' and tick==ready+19980 then
      local function reloaded(v)
        if type(v)~='table' then return v end
        local copy={}
        for key,value in pairs(v) do copy[key]=reloaded(value) end
        return copy
      end
      storage.fed_cycle=reloaded(storage.fed_cycle)
    end
  end
  assert(row().clutch and #units_out()==0 and waves.status().cycle.alone==0 and bought()==1,case..': a clutch left its nests before its time')
  base.book.cards={card(60,200,0,goes)}
  local clutch=hatchlings()
  minute(goes)
  local out=units_out()
  assert(#out==1 and out[1].slots==7 and not out[1].clutch and waves.status().cycle.alone==1,
    case..': the clutch did not go alone at its limit')
  assert(#out[1].group.log==1,case..': the lone wave was given '..#out[1].group.log..' orders')
  -- It walks to its staging point and goes on there, and its base buys the next clutch.
  arrive(out[1].group,goes+600)
  assert(out[1].phase=='dispatched' and bought()==2 and eggs()>0,case..': the lone wave did not go on')
  for tick=goes+660,goes+3000,60 do
    base.book.cards={card(60,200,0,tick)}
    minute(tick)
  end
  assert(#units_out()==1 and waves.status().cycle.alone==1,case..': the clutch went more than once')
  -- Its units are its wave's: they hold no place in the stock once they are spent.
  local held=brood.status().stock
  for _,u in ipairs(clutch) do u.valid=false end
  minute(goes+3060)
  assert(#clutch==7 and brood.status().stock==held-7,case..': the places of the clutch stay held')
end
print('PASS a clutch that no native group took along goes alone after 36,000 ticks')

-- Ruling R3: a card is current for 36,000 ticks, as long as the clutch waits, so a card
-- seen before the clutch was ready is never current when the wait ends. A clutch whose base
-- knows no current target then goes alone all the same, by the default order: a breach, a
-- current candidate, else the pollution trail. Its base saw its card once before the clutch
-- was ready and never again (unseen), or never saw one (unknown). The budget's pause still
-- holds it (paused) until the pause ends.
do
  local air=f.map.get_pollution
  -- The factory's plume rises to the east.
  f.map.get_pollution=function(p) return math.max(0,p.x+50) end
  for _,case in ipairs{'unseen','unknown','paused'} do
    reset()
    f.awaited()
    wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
    local ready=hatch()
    base.book.cards=case=='unknown' and {} or {card(60,200,0,ready-60)}
    local director=storage.fed_director
    local goes=ready+ALONE
    if case=='paused' then director.grace_until,goes=goes+6000,goes+6000 end
    for tick=ready+60,goes-60,60 do minute(tick) end
    assert(row().clutch and #units_out()==0 and waves.status().cycle.alone==0,case..': a clutch left its nests before its time')
    minute(goes)
    local out=units_out()
    assert(#out==1 and out[1].slots==7 and waves.status().cycle.alone==1,
      case..': a clutch without a current target did not go alone')
    assert(out[1].target.kind=='trail' and out[1].march,case..': the lone clutch did not follow the pollution trail')
  end
  f.map.get_pollution=air
end
print('PASS a clutch without a current target goes alone on the pollution trail')

-- A clutch of Hard and Nightmare whose base knows a target waits only a minute or twenty
-- seconds, in a young colony longer: at evolution 0 the 36,000 ticks of every difficulty,
-- from evolution 0.2 on the ticks of its own. Easy and Medium wait on.
for _,case in ipairs{{'nightmare',.2,1200},{'nightmare',.7,1200},{'hard',.2,3600},{'nightmare',.1,18600},{'hard',.05,27900},
  {'nightmare',0,36000},{'medium',.7,36000},{'easy',.7,36000}} do
  reset{difficulty=case[1],evolution=case[2],credits=200}
  f.awaited()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local ready=hatch()
  local goes=ready+60*math.ceil(case[3]/60)
  for tick=ready+60,goes-60,60 do
    base.book.cards={card(60,200,0,tick)}
    minute(tick)
  end
  assert(row().clutch and #units_out()==0,case[1]..' at '..case[2]..': the clutch left before its time')
  base.book.cards={card(60,200,0,goes)}
  minute(goes)
  assert(#units_out()==1 and waves.status().cycle.alone==1,case[1]..' at '..case[2]..': the clutch did not leave at its time')
end
print('PASS the difficulty and the evolution set how long a clutch waits for a native group')

-- The short wait asks for a target the base may attack. With an old card, a lone one that may
-- be a decoy or one out of reach the clutch waits its 36,000 ticks; so it does through a pause.
for _,case in ipairs{'old','lured','unreachable','paused'} do
  reset{difficulty='nightmare',evolution=.5,credits=200}
  f.awaited()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local ready=hatch()
  local lured=require('campaign.wave_targets').lured
  local function sees(tick)
    base.book.cards={card(60,200,0,case=='old' and tick-36001 or tick)}
    base.book.unreachable=case=='unreachable' and {[contacts.sector({x=200,y=0})]={seen=tick}} or nil
  end
  if case=='lured' then bases.lures=function() return {{position={x=200,y=0},tick=ready}} end end
  if case=='paused' then storage.fed_director.grace_until=ready+3001 end
  local known=contacts.lured
  if case=='lured' then contacts.lured=function(cards) local all={} for _,c in ipairs(cards) do all[c.id]=true end return all,all end end
  for tick=ready+60,ready+3000,60 do sees(tick) minute(tick) end
  assert(row().clutch and #units_out()==0,case..': the clutch left without a target or in a pause')
  contacts.lured=known
  sees(ready+3060)
  if case~='paused' then
    base.book.cards,base.book.unreachable={card(60,200,0,ready+3060)},nil
  end
  minute(ready+3060)
  assert(#units_out()==1,case..': the clutch did not leave once it had a target')
end
print('PASS the short wait asks for a target the base may attack')

-- A base without a native group opens its own cycle and buys, where bases strike together a
-- look later than the first.
local function opens()
  for tick=60,180,60 do minute(tick) end
end

-- A base that knows a target and never had a native group starts its own cycle on Hard and
-- Nightmare: it buys a clutch, as large as a wave of the difficulty asks, and that goes
-- alone like any other. Without a target, a bank, or in a pause it starts none.
for _,case in ipairs{'nightmare','hard','medium','easy','scouts','blind','pause','bankless'} do
  local level=({nightmare='nightmare',hard='hard',medium='medium',easy='easy'})[case] or 'nightmare'
  -- The setting that lets the colonies scout only.
  map_rules.change('fed-exploring',case=='scouts' and 'scouts' or 'scouts-and-attacks')
  reset{difficulty=level,evolution=.2,credits=100}
  f.awaited()
  if case=='blind' then base.book.cards={} end
  -- Another base had a wave before.
  storage.fed_cycle={bases={},bought=0,alone=0,ended={},outcomes={}}
  if case=='pause' then storage.fed_director.grace_until=1e6 end
  local bank=storage.fed_director
  if case=='bankless' then
    storage.fed_director=nil
    cycle.update(s,60,budget.wave_rules(nil,rules(),60))
    storage.fed_director=bank
  else opens() end
  local started=storage.fed_cycle.bases[base.id]
  if case=='nightmare' or case=='hard' then
    -- Evolution 0.2: 16 x 1.6 = 26 and 28 x 1.6 = 45 slots, and the nursery has room for 14.
    assert(started and started.clutch and eggs()==14,case..': the base did not buy its first clutch')
    assert(not started.clutch.buyer and started.clutch.bought==60,case..': the clutch has a buyer')
    local ready=hatch()
    for tick=ready+60,ready+(case=='hard' and 3600 or 1200),60 do minute(tick) end
    assert(#units_out()==1 and units_out()[1].slots==14,case..': the first clutch did not attack')
    -- A native group that comes while it waits takes it along.
    reset{difficulty=level,evolution=.2,credits=100}
    opens()
    hatch()
    assert(gathered(vanilla(5,0,5),game.tick+10).slots==19 and not row().clutch,case..': the native group left the clutch behind')
  else assert(not started and eggs()==0,case..': the base started a cycle of its own') end
end
map_rules.change('fed-exploring','scouts-and-attacks')
print('PASS a base that knows a target starts its own cycle without a native group')

-- The least clutch: after a wave of the whole target size it is half of it on Medium, three
-- quarters on Hard and the whole on Nightmare once the colony has grown, at evolution 0 half
-- everywhere. The bank must hold the deposit for it: half a credit for each slot of the target
-- size, 1.25 and 1.6. Nightmare's own target size grows from 20 to 28 slots on the way.
for _,case in ipairs{{'medium',0,12,6,6},{'medium',.2,19,10,10},{'hard',0,16,8,20},{'hard',.2,26,20,33},{'nightmare',0,20,10,32},
  {'nightmare',.1,31,24,50}} do
  local level,size,least,deposit=case[1],case[3],case[4],case[5]
  local _,remove=another_nest(20,0)
  reset{difficulty=level,evolution=case[2],credits=deposit-1}
  assert(budget.target_slots(rules(),case[2])==size,level..': the target size '..budget.target_slots(rules(),case[2]))
  local wave=gathered(vanilla(5,0,size),0)
  assert(wave.slots==size and row().owed and eggs()==0,level..': a clutch was bought with too little in the bank')
  storage.fed_director.credits=deposit
  minute(60)
  assert(eggs()==least,level..': the clutch is '..eggs()..' slots')
  remove()
end
print('PASS the difficulty sets the least size of a clutch')

-- A clutch of Nightmare that goes alone is nearly a whole wave at any evolution: the deposit pays
-- the units that the nests of the base game hatch, whatever they cost.
do
  local catalog,entities,spawn=prototypes.mod_data['fed-roles'].data.units,prototypes.entity,home.prototype.result_units
  local function points(list)
    local rows={}
    for i,p in ipairs(list) do rows[i]={evolution_factor=p[1],weight=p[2]} end
    return rows
  end
  -- The biter spawner of 2.1.28.
  home.prototype.result_units={{unit='small-biter',spawn_points=points{{0,.3},{.6,0}}},
    {unit='medium-biter',spawn_points=points{{.2,0},{.6,.3},{.7,.1}}},
    {unit='big-biter',spawn_points=points{{.5,0},{1,.4}}},{unit='behemoth-biter',spawn_points=points{{.9,0},{1,.3}}}}
  catalog['medium-biter']={role='biter',tier=2,slots=1,price=2,evolution=.2}
  catalog['behemoth-biter']={role='biter',tier=4,slots=3,price=5,evolution=.9}
  -- The Nightmare tier beside the behemoths (brood.spawn_mix).
  catalog['fed-biter-5']={role='biter',tier=5,slots=3,price=6,evolution=.95,nightmare=true}
  entities['medium-biter'],entities['behemoth-biter'],entities['fed-biter-5']={speed=.24},{speed=.3},{speed=.3}
  local undo={}
  for i=1,11 do undo[i]=select(2,another_nest(2*i,20)) end
  for _,now in ipairs{.1,.3,.5,.7,.9,1} do
    reset{difficulty='nightmare',evolution=now}
    local target=budget.target_slots(rules(),now)
    storage.fed_cycle={bases={[base.id]={own=true,owed={from=base.anchor,last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    -- The bank grows by a credit a minute until the base buys, from one for each slot.
    local tick,slots=0,0
    while eggs()==0 and tick<24000 do
      tick=tick+60
      storage.fed_director.credits=target+tick/60-1
      base.book.cards={card(60,200,0,tick)}
      minute(tick)
    end
    for _,job in pairs(storage.fed_brood.assault_jobs) do
      for _,name in ipairs(job.units) do slots=slots+wave_registry.slots_of(name) end
    end
    assert(slots>=.85*target and slots<=target,'at evolution '..now..' the clutch has '..slots..' of '..target..' slots')
  end
  for i=#undo,1,-1 do undo[i]() end
  for _,name in ipairs{'medium-biter','behemoth-biter','fed-biter-5'} do catalog[name],entities[name]=nil,nil end
  home.prototype.result_units=spawn
end
print('PASS a clutch of Nightmare that goes alone is a whole wave')

-- A mod has animals of 10 slots. One that is rare in the mix does not shrink the clutch, one that is larger than the gap comes all
-- the same, and where a nest hatches nothing but giants the fighters that wait there are the clutch.
do
  local catalog,entities,spawn=prototypes.mod_data['fed-roles'].data.units,prototypes.entity,home.prototype.result_units
  catalog['fed-heavy']={role='biter',chassis='biter',tier=5,slots=10,price=1,evolution=0}
  catalog['fed-giant']={role='biter',chassis='biter',tier=5,slots=10,evolution=0}
  entities['fed-heavy'],entities['fed-giant']={speed=.3},{speed=.3}
  local function bought(mix,evolution,level,last)
    local list={}
    for name,weight in pairs(mix) do list[#list+1]={unit=name,spawn_points={{evolution_factor=0,weight=weight}}} end
    table.sort(list,function(a,b) return a.unit<b.unit end)
    home.prototype.result_units=list
    reset{difficulty=level or 'nightmare',evolution=evolution,credits=200}
    storage.fed_cycle={bases={[base.id]={own=true,owed={from=base.anchor,last=last or 0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    base.book.cards={card(60,200,0,60)}
    if mix['fed-giant'] then
      local u=f.map.create_entity{name='small-biter',position={x=home.position.x+3,y=home.position.y},force=f.enemy}
      storage.fed_brood={scout_jobs={},assault_jobs={},stock={[u.unit_number]={unit=u,origin=home.unit_number,home=home,inherited=true}},stock_size=1,
        local_count={[home.unit_number]=1},born=0,spots={},spent=0,failed=0,lost=0}
    end
    -- Where bases strike together it waits a look for a second one.
    minute(60)
    minute(120)
    local slots,names=0,{}
    for _,job in pairs(storage.fed_brood and storage.fed_brood.assault_jobs or {}) do
      for _,name in ipairs(job.units) do slots,names[name]=slots+wave_registry.slots_of(name),(names[name] or 0)+1 end
    end
    return slots,names,storage.fed_cycle.bases[base.id]
  end
  local target=budget.target_slots(rules(),.3)
  local slots,names=bought({['fed-heavy']=.1,['small-biter']=.9},.3)
  assert(names['fed-heavy']==1 and names['small-biter']>=8 and slots<=target,'a rare heavy animal: '..slots..' of '..target..' slots')
  -- On Hard at evolution 0 the least gap is 8 of 16 slots.
  slots,names=bought({['fed-heavy']=1},0,'hard',16)
  assert(budget.target_slots(rules(),0)==16 and slots==10,'an animal of 10 slots at the least gap: '..slots)
  local _,none,row=bought({['fed-giant']=1},.3)
  assert(not next(none) and row.clutch and not row.owed,'the fighters at a nest of giants wait for ever')
  catalog['fed-heavy'],catalog['fed-giant'],entities['fed-heavy'],entities['fed-giant'],home.prototype.result_units=nil,nil,nil,nil,spawn
end
print('PASS heavy animals and giants of a mod neither shrink nor hold up a clutch')

-- Joint strikes: on Nightmare the ready clutches of other bases that know a target leave with
-- the one whose wait is over, so that all arrive together: the one with the longest walk at
-- once, the others as much later as their walk is shorter, at most 1,800 ticks. At most as
-- many as the fronts go, those that waited longest, and none that knows no target.
do
  local function strike(o)
    local homes,undo={base},{}
    reset{difficulty=o.level or 'nightmare',evolution=o.evolution or .5,credits=100}
    f.awaited()
    for i,p in ipairs(o.at) do
      local nest=f.entity('unit-spawner','biter-spawner',p[1],p[2],f.enemy)
      nest.prototype=home.prototype
      s.nests[#s.nests+1]={id=nest.unit_number,nest=nest}
      s.index[nest.unit_number]=#s.nests
      undo[i]=nest.unit_number
    end
    s.queues=nil
    for _,e in ipairs(s.nests) do e.older,e.newer=nil,nil end
    bases.migrate(s)
    for i=1,#o.at do homes[i+1]=bases.of(s,s.nests[i+1].nest) end
    local function fronts(n)
      settings.global['fed-wave-fronts'].value=n
      map_rules.accept_change('fed-wave-fronts')
    end
    fronts(o.fronts or 3)
    local rows={}
    storage.fed_cycle={bases=rows,bought=0,alone=0,ended={},outcomes={}}
    for i,b in ipairs(homes) do
      b.book.cards=o.blind==i and {} or {card(60+i,200,0)}
      b.book.defenses={}
      rows[b.id]={clutch={bought=0,ready=o.ready and o.ready[i] or 1140}}
      local n=b==base and home or s.nests[i].nest
      local u=f.map.create_entity{name='small-biter',position={x=n.position.x+3,y=n.position.y},force=f.enemy}
      storage.fed_brood=storage.fed_brood or {scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots={},spent=0,failed=0,lost=0}
      storage.fed_brood.stock[u.unit_number]={unit=u,origin=n.unit_number,home=n,base=b.id,clutch=true}
      storage.fed_brood.stock_size=storage.fed_brood.stock_size+1
      storage.fed_brood.local_count[n.unit_number]=1
      born.wait_at_nest(u)
      -- An egg of this base is left.
      if o.hatching==i then
        rows[b.id].clutch.ready=nil
        storage.fed_brood.assault_jobs[n.unit_number]={nest=n,units={'small-biter'},prices={1},remaining=1,due=o.due or o.hatched or 1e9,expires=1e9,assault=b.id}
      end
    end
    if o.dark then
      f.map.ticks_per_day=25000
      for _,b in ipairs(homes) do
        b.book.industry={sites={},shifts={{id=1,position={x=o.lamp or 200,y=0},day=25000,phases={[3]={seen=0,confirmed=0}}}}}
      end
    end
    local left={}
    local last=o.till or 4800
    -- The bases that work out their targets in one update.
    local targets=require('campaign.wave_targets')
    local weigh,asked=targets.candidates,{}
    -- One animal stands for a whole clutch (joint_strike_spec weighs them).
    local few=budget.few
    budget.few=function() return false end
    targets.candidates=function(s,id,tick,slots)
      asked[id]=true
      return weigh(s,id,tick,slots)
    end
    for tick=1200,last,60 do
      local paced=budget.wave_rules(storage.fed_director,rules(),tick)
      game.tick=tick
      if tick==o.hatched then storage.fed_brood.assault_jobs={} end
      asked={}
      if o.dark then f.map.daytime=(.4375+(tick-o.dark)/25000)%1 end
      if o.pause and tick==o.pause then storage.fed_director.grace_until=tick+600 end
      cycle.update(s,tick,paced)
      assert(not next(asked) or not next(asked,(next(asked))),'two bases work out their ways in one update')
      for i,b in ipairs(homes) do
        if not left[i] and not rows[b.id].clutch then left[i]=tick end
      end
    end
    targets.candidates,budget.few=weigh,few
    local blow=storage.fed_director.blow
    f.map.ticks_per_day,f.map.daytime=nil,nil
    for _,b in ipairs(homes) do b.book.industry=nil end
    fronts(3)
    wave_steps.dissolve_all('disabled')
    for i=#undo,1,-1 do
      bases.remove(s,undo[i])
      s.nests[i+1],s.index[undo[i]]=nil,nil
    end
    s.queues=nil
    for _,e in ipairs(s.nests) do e.older,e.newer=nil,nil end
    local text={}
    for i=1,#homes do text[i]=tostring(left[i] or '-') end
    return table.concat(text,' '),blow
  end
  local function expect(label,o,want,blow)
    local got,struck=strike(o)
    assert(got==want,label..': '..got)
    assert(not struck==not blow,label..': the blow is '..tostring(struck))
  end
  -- Small biters walk 0.1 tiles a tick: 197 tiles in 1,970 ticks, 297 in 2,970, 100 in 997. The ways of two
  -- bases take two updates first.
  expect('the base whose wait is over waits for the longer walk',{at={{-100,0}},ready={0,1140}},'2340 1320',true)
  expect('one that waits less goes at once',{at={{-100,0}},ready={1140,0}},'2340 1320',true)
  expect('at most 1,800 ticks',{at={{-600,0}},ready={0,1140}},'3120 1320',true)
  expect('no target, no part',{at={{-100,0}},ready={0,1140},blind=2,till=3000},'1200 -')
  expect('no target, no call',{at={{-100,0}},ready={0,1140},blind=1,till=3000},'- 2340')
  expect('two fronts, the longest wait first',{at={{-100,0},{-200,0}},ready={0,1140,1080},fronts=2},'3120 2340 1320',true)
  expect('one front',{at={{-100,0}},ready={0,1140},fronts=1},'1200 2340')
  expect('not on Hard',{level='hard',at={{-100,0}},ready={0,3600},till=7260},'3600 7200')
  -- A clutch waits up to 3,600 ticks for one that another base hatches, and goes with it. For one that hatches
  -- later than that it does not wait at all.
  expect('the other hatches in time',{at={{-100,0}},ready={0},hatching=2,hatched=2400},'3600 2580',true)
  expect('the other hatches too late',{at={{-100,0}},ready={0},hatching=2,till=6000},'1200 -')
  expect('the nest of the other is shut in',{at={{-100,0}},ready={0},hatching=2,due=2400,till=6000},'3600 -')
  expect('one front waits for nobody',{at={{-100,0}},ready={0},hatching=2,fronts=1,till=3000},'1200 -')
  expect('Hard waits for nobody',{level='hard',at={{-100,0}},ready={0},hatching=2,till=4200},'3600 -')
  -- A pause takes the time to leave away: after it the base looks for a target again.
  expect('a pause in between',{at={{-600,0}},ready={0,1140},pause=1380,till=6000},'1980 1320',true)
  -- The target stands without power for 3,125 ticks from the tick on (dark), as the base knows: its clutch comes then. It
  -- would leave at 3,600 and walks 1,970 ticks.
  local function comes(label,dark,want,o)
    o=o or {}
    o.level,o.at,o.ready,o.dark,o.till=o.level or 'hard',o.at or {},o.ready or {0},dark,8000
    expect(label,o,want,o.level=='nightmare')
  end
  comes('it waits for the dark',8000,'6060')
  comes('not longer than a minute',9300,'3600')
  comes('it is dark when it comes',4000,'3600')
  comes('it leaves earlier',1000,'1260')
  comes('it is over before it can come',-1500,'3600')
  comes('it would not leave for a long time yet',1000,'-',{evolution=0})
  comes('another place',8000,'3600',{lamp=240})
  comes('no target',8000,'-',{blind=1})
  comes('after a pause it counts anew',9300,'7380',{pause=3540})
  comes('two in one update',8000,'6060 5040',{at={{-100,0}},ready={0,0}})
  comes('a joint strike begins with it',5000,'3060 2040',{level='nightmare',at={{-100,0}},ready={0,0}})
end
print('PASS clutches that are ready together strike together')

-- Two bases that wait for the bank on Nightmare buy together: it saves the deposits of two whole
-- waves, here 32 credits each, and each spends half. After 5,400 ticks one buys alone, and at
-- once where the bank has no room for both deposits. A base alone buys as soon as its own
-- deposit is there, and so does each on Hard, where it is 20, or with a single front.
do
  local price=prototypes.mod_data['fed-roles'].data.units['small-biter']
  local far,remove=another_nest(0,-600)
  local other=bases.of(s,far)
  local function buys(o)
    reset{difficulty=o.level or 'nightmare',credits=o.credits}
    storage.fed_director.maturity=o.maturity or 100
    settings.global['fed-wave-fronts'].value=o.fronts or 3
    map_rules.accept_change('fed-wave-fronts')
    other.book.cards,other.book.defenses=o.alone and {} or {card(61,200,-600)},{}
    price.price=o.price or 1
    storage.fed_cycle={bases={},bought=0,alone=0,ended={},outcomes={}}
    for tick=60,o.till or 240,60 do
      for _,b in ipairs{base,other} do for _,c in ipairs(b.book.cards) do c.seen=tick end end
      minute(tick)
    end
    price.price=1
    -- The eggs of both are laid in one tick.
    local laid={}
    for number,job in pairs(storage.fed_brood.assault_jobs) do laid[job.assault]=job.due-360*job.remaining end
    return brood.assault_eggs(base.id)..' '..brood.assault_eggs(other.id)..' '..storage.fed_director.credits
      ..(laid[base.id] and laid[base.id]==laid[other.id] and ' at once' or '')
  end
  local function expect(label,o,want)
    local got=buys(o)
    assert(got==want,label..': '..got)
  end
  expect('less than two whole waves',{credits=63},'0 0 63')
  expect('two whole waves',{credits=64},'14 16 34 at once')
  expect('each half of the bank',{credits=64,price=3},'10 11 1 at once')
  -- The first look that counts is at tick 120.
  expect('just before the end of the saving',{credits=40,till=5460},'0 0 40')
  expect('one deposit at the end of the saving',{credits=40,till=5520},'14 0 26')
  expect('less than a deposit',{credits=31,till=5520},'0 0 31')
  -- At maturity 10 the bank holds 46 credits, at 4 it holds 25.
  expect('a bank without room for both',{credits=32,maturity=10},'14 0 18')
  expect('a full bank without room for one',{credits=25,maturity=4},'14 0 11')
  expect('a small bank that is not full',{credits=24,maturity=4,till=5520},'0 0 24')
  expect('a base alone',{credits=32,alone=true},'14 0 18')
  -- All nests of a base spend its half together.
  local _,gone=another_nest(0,12)
  expect('two nests of one base',{credits=64,price=3},'10 11 1 at once')
  gone()
  -- A third base that waits as well does not keep the second from its half, and buys alone.
  local third,left=another_nest(0,-1200)
  bases.of(s,third).book.cards={card(62,200,-1200)}
  expect('three bases',{credits=64},'14 16 18 at once')
  left()
  -- A base without room is nobody to save for.
  local places=brood.places
  brood.places=function(nests,...)
    if nests[1]==far then return {0},0 end
    return places(nests,...)
  end
  expect('a base without room',{credits=32},'14 0 18')
  brood.places=places
  expect('a single front',{credits=32,fronts=1},'14 0 18')
  expect('Hard',{credits=20,level='hard'},'14 0 6')
  settings.global['fed-wave-fronts'].value=3
  map_rules.accept_change('fed-wave-fronts')
  remove()
end
print('PASS two bases buy together when the bank holds both deposits')

-- A player who is away at a nest for more than 600 ticks (away_strike): the bases too far off to help and
-- near enough for a messenger strike now if they know a target. A ready clutch leaves, and the bank buys
-- the least clutch. Small biters, 26 slots a wave on Hard at evolution 0.2: the bank asks for 33 credits,
-- and for 20 now. The nests have room for 14.
do
  local away_strike=require('campaign.away_strike')
  -- The minutes go by from the tick after o.from; a raider hits the raided nest once a second from the tick raid[1] to
  -- raid[2]. each(tick) comes first. Returns the first tick at which an attack is out, and at which eggs were laid.
  local function plays(o)
    local left,laid
    for tick=o.from+60,o.till,60 do
      base.book.cards=o.blind and {} or {card(60,200,0,tick)}
      if o.each then o.each(tick) end
      for _,raid in ipairs(o.raids or {}) do
        if tick>=raid[1] and tick<=raid[2] then away_strike.note(s,raid.nest,{type=raid.kind or 'character'},tick) end
      end
      game.tick=tick
      away_strike.update(s,tick,budget.wave_rules(storage.fed_director,rules(),tick))
      minute(tick)
      left,laid=left or #units_out()>0 and tick or nil,laid or eggs()>0 and tick or nil
    end
    return left,laid
  end
  local function begin(o)
    s.raids=nil
    reset{difficulty=o.level or 'hard',evolution=.2,credits=o.credits or 100}
    f.awaited()
    storage.fed_cycle={bases={[base.id]={own=o.level~='medium' and not o.exploring,owed={from=base.anchor,last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    if not o.waits then return 0 end
    opens()
    return hatch()
  end
  local function is(got,want,label) assert(got==want,label..': '..tostring(got)..' instead of '..tostring(want)) end

  -- The ready clutch waits 3,600 ticks on Hard and 1,200 on Nightmare, and leaves 660 after the raid began.
  local function leaves(label,o,want)
    local nest,remove=another_nest(o.x or -120,0)
    local ready=begin{level=o.level,exploring=o.exploring,waits=true}
    if o.pause then storage.fed_director.peak_tick=ready end
    if o.grace then storage.fed_director.grace_until=ready+1600 end
    if o.exploring then map_rules.change('fed-exploring',o.exploring) end
    local left=plays{from=ready,till=ready+(o.till or 3600),blind=o.blind,
      raids=not o.quiet and {{ready+60,ready+60+(o.lasts or 900),nest=nest,kind=o.kind},o.both and {ready+60,ready+960,nest=home}} or nil}
    map_rules.change('fed-exploring','scouts-and-attacks')
    remove()
    is(left and left-ready,want,label)
    is(storage.fed_cycle.struck~=nil,want==720,label..', a blow')
  end
  leaves('nobody is away',{quiet=true},3600)
  leaves('a character',{},720)
  leaves('a tank',{kind='car'},720)
  leaves('a spider',{kind='spider-vehicle'},720)
  leaves('turrets set down at the nest',{kind='ammo-turret'},3600)
  leaves('a raid of 600 ticks',{lasts=600},3600)
  leaves('a base that helps',{x=-90},3600)
  leaves('a base no messenger walks to',{x=-150},3600)
  leaves('a base that is raided itself',{both=true},3600)
  leaves('Nightmare',{level='nightmare',x=-300,till=1200},720)
  leaves('Nightmare, a base that helps',{level='nightmare',x=-150,till=1200},1200)
  leaves('Nightmare, too far',{level='nightmare',x=-330,till=1200},1200)
  leaves('in the rest after an attack',{pause=true},720)
  leaves('before the first attack may leave',{grace=true,till=2400},nil)
  leaves('no target',{blind=true},nil)
  leaves('Medium',{level='medium',till=1200},nil)
  leaves('a colony that only scouts',{exploring='scouts'},nil)

  -- The haste ends 1,800 ticks after the word, or after the clutch has hatched if that is later. Who learns of a
  -- target only then waits as ever.
  for _,case in ipairs{{-3000,1800,1800},{-3000,1860,3600},{600,2400,2400},{600,2460,3600}} do
    local told,knows,want=table.unpack(case)
    local ready=begin{waits=true}
    row().clutch.now=ready+told
    local left=plays{from=ready,till=ready+3600,each=function(tick) if tick<ready+knows then base.book.cards={} end end}
    is(left-ready,want,'told at '..told..', a target at '..knows)
  end

  -- The bank.
  local nest,remove=another_nest(-120,0)
  local function buys(label,o,want)
    begin(o)
    storage.fed_director.peak_tick=o.peak
    local _,laid=plays{from=0,till=o.till or 1200,each=o.each,raids=not o.quiet and {{60,960,nest=nest}} or nil}
    is(laid,want,label)
  end
  buys('a bank below the deposit',{credits=32,quiet=true},nil)
  buys('the least clutch',{credits=20},720)
  buys('in the rest after an attack',{credits=20,peak=600},720)
  buys('less than that',{credits=19},nil)
  is(storage.fed_cycle.struck,nil,'a blow without anybody')
  -- On Nightmare it waits neither for a base that has stood in the line for longer nor for a partner: 45 slots
  -- ask for 72 credits, and for 45 now.
  do
    local far,gone=another_nest(0,-600)
    local raided,left=another_nest(-300,0)
    local other=bases.of(s,far)
    begin{level='nightmare',credits=45}
    storage.fed_cycle.bases[other.id]={owed={from=other.anchor,last=0,tick=0},waits=0}
    local _,laid=plays{from=0,till=1200,raids={{60,960,nest=raided}},each=function(tick) other.book.cards={card(61,200,-600,tick)} end}
    is(laid,720,'a base behind another in the line')
    is(brood.assault_eggs(other.id),0,'the eggs of a base that nobody told')
    left()
    gone()
  end
  -- It leaves as soon as it has hatched, and the next one waits its time again.
  begin{credits=20}
  local hatching
  local left=plays{from=0,till=8000,raids={{60,960,nest=nest}},each=function(tick) if eggs()>0 then hatching=tick end end}
  is(left,hatching,'a clutch bought in haste leaves in the minute in which its last egg hatches')
  is(row().strike,nil,'the haste after the purchase')
  -- One that is told to buy and finds no room in its nests for 1,800 ticks buys by the deposit again.
  local places=brood.places
  local full
  local function room(tick)
    brood.places=tick<=full and function(nests) local none={} for i=1,#nests do none[i]=0 end return none,14 end or places
  end
  for _,case in ipairs{{2460,2520},{2520,nil}} do
    full=case[1]
    buys('no room until '..case[1],{credits=20,till=4000,each=room},case[2])
    brood.places=places
  end

  -- Fighters that stand at their nests and leave no room there are the clutch that strikes.
  begin{credits=0}
  storage.fed_brood={scout_jobs={},assault_jobs={},stock={},stock_size=2,local_count={[home.unit_number]=2},born=0,spots={},spent=0,failed=0,lost=0}
  for _=1,2 do
    local u=f.map.create_entity{name='small-biter',position={x=3,y=0},force=f.enemy}
    storage.fed_brood.stock[u.unit_number]={unit=u,origin=home.unit_number,home=home,base=base.id,inherited=true}
    born.wait_at_nest(u)
  end
  brood.places=function(nests) local none={} for i=1,#nests do none[i]=0 end return none,2 end
  row().strike=600
  minute(660)
  brood.places=places
  is(row().clutch and row().clutch.now,600,'the word for the fighters at the nests')

  -- One blow in 18,000 ticks, wherever the raids are.
  begin{credits=20}
  plays{from=0,till=780,raids={{60,780,nest=nest}}}
  is(storage.fed_cycle.struck,720,'the first blow')
  local counts=require('field.funnel').status().away_strikes
  local function able()
    storage.fed_director.credits=100
    row().owed=not row().clutch and {from=base.anchor,last=0,tick=0} or nil
  end
  plays{from=780,till=18660,raids={{840,18660,nest=nest}},each=able}
  is(storage.fed_cycle.struck,720,'a blow within 18,000 ticks')
  plays{from=18660,till=18720,raids={{18660,18720,nest=nest}},each=able}
  is(storage.fed_cycle.struck,18720,'the next blow')
  is(require('field.funnel').status().away_strikes,counts+1,'the count of blows')
  remove()

  -- Who goes on to a nest within 96 tiles goes on with the raid, whatever base it is of. A break of more
  -- than 600 ticks, or a nest farther away, begins another one. Eight are followed at a time.
  local function raids(...)
    s.raids=nil
    for _,hit in ipairs{...} do away_strike.note(s,hit[1],{type='character'},hit[2]) end
    local list={}
    for i,raid in ipairs(s.raids) do list[i]=raid.from..'-'..raid.last end
    return table.concat(list,' ')
  end
  local at,undo={},{}
  for i=1,3 do at[i],undo[i]=another_nest(0,96*i) end
  is(raids({at[1],100},{at[2],700},{at[3],1300}),'100-1300','from nest to nest')
  is(s.raids[1].base,bases.of(s,at[3]).id,'the base of the raid')
  is(raids({at[1],100},{at[1],701}),'100-100 701-701','a break')
  is(raids({at[1],100},{at[3],200}),'100-100 200-200','another place')
  s.raids={}
  for i=1,8 do s.raids[i]={from=1,last=1,at={x=9000*i,y=0},base=base.id} end
  away_strike.note(s,at[1],{type='character'},2)
  is(#s.raids,8,'the raids followed at a time')
  away_strike.update(s,602,{})
  is(#s.raids,0,'raids that are over')
  for i=#undo,1,-1 do undo[i]() end
end
print('PASS bases strike while a player is away at a nest')

-- On Hard and Nightmare a base buys only while it knows a target it may attack, also after a
-- native wave: clutches of bases that know none would hold the stock. On Medium it buys.
for _,level in ipairs{'nightmare','hard','medium'} do
  for _,case in ipairs{'none','unreachable'} do
    reset{difficulty=level,evolution=.2,credits=100,cards=case=='none' and {} or nil}
    local book,sector=base.book,contacts.sector({x=200,y=0})
    if case=='unreachable' then book.unreachable={[sector]={seen=0}} end
    wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
    for tick=60,600,60 do minute(tick) end
    if level=='medium' then assert(eggs()>0,case..': a base of Medium buys nothing')
    else
      assert(eggs()==0 and row().owed and not row().waits and storage.fed_director.credits==100,level..', '..case..': a base without a target bought')
      book.cards,book.unreachable={card(60,200,0,600)},nil
      minute(660)
      minute(720)
      assert(eggs()==14,level..', '..case..': the base did not buy once it knew a target')
    end
  end
end
-- A base that loses its target leaves the line for the bank.
do
  reset{difficulty='hard',evolution=.2,credits=0}
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  minute(60)
  assert(row().waits,'a base without credits does not wait for the bank')
  base.book.cards={}
  minute(120)
  assert(row().owed and not row().waits,'a base without a target holds up the line')
end
print('PASS a base of Hard and Nightmare buys only while it knows a target')

-- On Easy and Medium a base without a target buys too, for the next native group, but leaves
-- the stock room for a wave of one that knows a target. The bank is always full here, and one
-- base learns of its target when the clutches of the others have hatched and wait.
do
  local function crowd(level,count,now)
    reset{difficulty=level,evolution=now}
    f.awaited()
    local undo={}
    for i=1,5*count-1 do undo[i]=select(2,another_nest(-200*math.floor(i/5),6*(i%5))) end
    local homes,rows={},{}
    for i=1,#s.nests,5 do homes[#homes+1]=bases.of(s,s.nests[i].nest) end
    storage.fed_cycle={bases=rows,bought=0,alone=0,ended={},outcomes={}}
    for _,b in ipairs(homes) do
      b.book.cards,b.book.defenses={},{}
      rows[b.id]={owed={from={x=b.anchor.x,y=b.anchor.y},last=0,tick=0}}
    end
    local aimed,first,size=homes[count],nil,0
    rows[aimed.id]=nil
    for tick=60,9000,60 do
      aimed.book.cards=tick>6000 and {card(60,200,0,tick)} or {}
      storage.fed_director.credits=budget.cap(storage.fed_director,rules())
      minute(tick)
      if tick==6000 then rows[aimed.id]={owed={from={x=aimed.anchor.x,y=aimed.anchor.y},last=0,tick=tick}} end
      if tick>6000 and not first and rows[aimed.id].clutch then
        first=tick
        for _,job in pairs(storage.fed_brood.assault_jobs) do
          for _,name in ipairs(job.assault==aimed.id and job.units or {}) do size=size+wave_registry.slots_of(name) end
        end
      end
    end
    local reserves=0
    for _,b in ipairs(homes) do
      if b~=aimed and rows[b.id].clutch then reserves=reserves+1 end
    end
    wave_steps.dissolve_all('disabled')
    for i=#undo,1,-1 do undo[i]() end
    return first,reserves,size/budget.target_slots(rules(),now)
  end
  for _,case in ipairs{{'medium',7,.3},{'medium',7,.6},{'medium',7,1},{'easy',8,.3}} do
    local first,reserves,part=crowd(table.unpack(case))
    local label=case[1]..' at '..case[3]..': '
    assert(first,label..'clutches of bases without a target keep the one that knows a target from buying')
    assert(part>=.9,label..'the base that knows a target gets '..part..' of a wave')
    assert(reserves>0,label..'no base without a target has a clutch in reserve')
  end
  -- A wave has 19 slots here and the least clutch 10. Of 33 places two are the scouts' and 19
  -- another base's, so 12 are left; of 30 only 9 are.
  local _,remove=another_nest(20,0)
  for places,want in pairs{[33]=12,[30]=0} do
    reset{evolution=.2,credits=100,cards={}}
    settings.global['fed-wave-active'].value=places
    map_rules.accept_change('fed-wave-active')
    storage.fed_cycle={bases={[base.id]={owed={from=base.anchor,last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    for tick=60,180,60 do minute(tick) end
    assert(eggs()==want,places..' places: a base without a target lays '..eggs()..' eggs')
  end
  settings.global['fed-wave-active'].value=180
  map_rules.accept_change('fed-wave-active')
  remove()
end
print('PASS bases without a target leave the stock room for one that knows a target')

-- A base looks for a target again and again without weighing the defence of its cards.
do
  reset{difficulty='nightmare',evolution=.2,credits=100}
  local targets=require('campaign.wave_targets')
  local candidates,asked=targets.candidates,0
  targets.candidates=function(...) asked=asked+1 return candidates(...) end
  base.book.unreachable={[contacts.sector({x=200,y=0})]={seen=0}}
  storage.fed_cycle={bases={[base.id]={clutch={bought=0,ready=0}}},bought=0,alone=0,ended={},outcomes={}}
  local clutch=brood.clutch
  brood.clutch=function() return 1,false end
  for tick=60,6000,60 do cycle.update(s,tick,rules()) end
  storage.fed_cycle.bases={}
  for tick=6060,9000,60 do cycle.update(s,tick,rules()) end
  assert(asked==0,'the defence was weighed '..asked..' times')
  targets.candidates,brood.clutch=candidates,clutch
end
print('PASS the look for a target is cheap')

-- The setting that no longer allows attacks on a clean factory ends the cycle a base began
-- itself: nothing more is bought, its clutch stays, and a wave on its way orders none. When
-- the setting allows it again the cycle begins anew with the units that stand there. A base
-- that had a native group goes on, and waits for the next one as long as on Medium.
do
  local function explore(value) map_rules.change('fed-exploring',value) end
  for _,case in ipairs{'scouts','off'} do
    reset{difficulty='nightmare',evolution=.2,credits=100}
    f.awaited()
    opens()
    assert(row().own and eggs()==14)
    local ready=hatch()
    explore(case)
    local goes=ready+40000
    for tick=ready+60,goes,60 do
      base.book.cards={card(60,200,0,tick)}
      minute(tick)
    end
    assert(#units_out()==0 and eggs()==0 and #hatchlings()==14 and storage.fed_director.credits==86,case..': the colony goes on against a clean factory')
    explore('scouts-and-attacks')
    storage.fed_director.credits=86
    for tick=goes+60,goes+12000,60 do
      base.book.cards={card(60,200,0,tick)}
      minute(tick)
      if #units_out()>0 then break end
    end
    assert(#units_out()==1 and units_out()[1].slots==14,case..': the cycle did not begin anew')
    -- The wave is on its way as the setting changes: its base orders nothing.
    explore(case)
    minute(game.tick+60)
    -- As one of a joint strike it knows as it leaves when it will be there.
    units_out()[1].blow={id=1,ends=1e9}
    arrive(units_out()[1].group,game.tick+60)
    assert(units_out()[1].strikes>game.tick,case..': a wave of a joint strike does not know when it strikes')
    minute(game.tick+60)
    assert(units_out()[1].sent and not row().owed and eggs()==0,case..': a wave on its way ordered a clutch')
    -- A native group starts the first cycle as of old and takes the cycle from the base.
    wave_steps.dissolve(units_out()[1],'disabled')
    wave_steps.dissolve(gathered(vanilla(5,0,5),game.tick+60),'disabled')
    assert(not row().own and not row().closed and (row().clutch or row().owed),case..': a native group starts no cycle')
    explore('scouts-and-attacks')
  end
  -- The lone wave of a cycle that has ended dies before it was sent: no clutch is owed for it.
  reset{difficulty='nightmare',evolution=.2,credits=100}
  f.awaited()
  opens()
  for tick=hatch()+60,game.tick+12000,60 do
    base.book.cards={card(60,200,0,tick)}
    minute(tick)
    if #units_out()>0 then break end
  end
  local lone=units_out()[1]
  assert(lone and not lone.sent and row().own,'no lone wave on its way to its staging point')
  explore('scouts')
  minute(game.tick+60)
  wave_steps.dissolve(lone,'dead')
  assert(row().closed and not row().owed,'a cycle that has ended owes a clutch')
  explore('scouts-and-attacks')
  -- A native wave takes over the cycle that a base began itself.
  reset{difficulty='nightmare',evolution=.2,credits=100}
  opens()
  assert(row().own)
  gathered(vanilla(5,0,5),240)
  assert(not row().own,'the cycle is the base\'s own after a native wave')
end
-- A called clutch that comes back starts its wait anew, or is none any more when the cycle of
-- its base ended meanwhile.
do
  reset{difficulty='nightmare',evolution=.2}
  brood.update(0,rules(),home)
  local clutch={bought=0,ready=60,leaves=900,blow={id=1,ends=900},now=true,dark=900}
  storage.fed_cycle={bases={[base.id]={}},bought=0,alone=0,ended={},outcomes={}}
  cycle.on_returned({base=base.id,clutch=clutch},{},600)
  assert(row().clutch==clutch and not (clutch.leaves or clutch.blow or clutch.now or clutch.dark),'a clutch leaves for a strike that is over')
  storage.fed_cycle.bases[base.id]={own=true,closed=true}
  cycle.on_returned({base=base.id,clutch=clutch},{},600)
  assert(not row().clutch,'a clutch came back to a cycle that has ended')
end
print('PASS the setting of exploring ends the attacks on a clean factory')

-- A base that never had a native group waits for none longer than 24,000 ticks, however
-- young the colony: its card of a single sighting is still current then.
for _,case in ipairs{{0,24000},{.04,24000},{.1,18600}} do
  reset{difficulty='nightmare',evolution=case[1],credits=100,cards={card(60,200,0,60)}}
  f.awaited()
  opens()
  local ready=hatch()
  local goes=ready+case[2]
  for tick=ready+60,goes-60,60 do minute(tick) end
  assert(#units_out()==0,'evolution '..case[1]..': the clutch of a young base left too early')
  minute(goes)
  local out=units_out()
  assert(#out==1 and out[1].target.kind=='sector','evolution '..case[1]..': the clutch of a young base did not attack what it knew')
end
print('PASS a young base attacks a factory it saw once')

-- A clutch that went alone and found no staging point comes home and notes the sector, so
-- that its base does not send it there again every few minutes. A native wave notes nothing.
for _,alone in ipairs{true,false} do
  reset{difficulty='nightmare',evolution=.2,credits=100}
  f.awaited()
  local orders=require('campaign.wave_orders')
  local approach=orders.approach
  orders.approach=function() end
  if alone then
    opens()
    local ready=hatch()
    for tick=ready+60,ready+1200,60 do minute(tick) end
  else gathered(vanilla(5,0,40),0) end
  orders.approach=approach
  local noted=base.book.unreachable and base.book.unreachable[contacts.sector({x=200,y=0})]
  assert(waves.status().released.no_staging and (noted~=nil)==alone,'a wave without a staging point, alone '..tostring(alone))
end
print('PASS a lone clutch does not set out for a place without a staging point again')

-- Only an open hole in reach lets a clutch go without a wave: as soon as it is open, or
-- as soon as the clutch has hatched, and in the rest after an attack too, but not while an
-- admin holds the Director. It goes to the hole and its base buys the next one.
for _,case in ipairs{'waits','hatches','pause','held','far','old','rebuilt'} do
  reset()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local tick=hatch(case=='hatches')
  hole(case=='far' and 150 or 100,tick-(case=='old' and 3600 or 0))
  if case=='rebuilt' then
    base.book.defenses[2]=gun(2,100,0)
    base.book.defenses[2].seen=tick+10
  end
  if case=='pause' then storage.fed_director.peak_tick=tick end
  if case=='held' then storage.fed_director.grace_until=tick+6000 end
  if case~='hatches' then tick=tick+60 end
  minute(tick)
  local wave=units_out()[1]
  local goes=case=='waits' or case=='hatches' or case=='pause'
  assert((wave~=nil)==goes and #units_out()==(goes and 1 or 0) and (row().clutch and row().clutch.ready)==(not goes and tick-60 or nil),
    case..': the clutch and the hole')
  if goes then
    assert(wave.phase=='breach' and wave.slots==7 and not wave.clutch
      and waves.status().cycle.alone==1,case..': the clutch did not go to the hole')
    assert(bought()==(case=='pause' and 1 or 2) and (row().owed~=nil)==(case=='pause'),case..': the next clutch')
  end
  storage.fed_breaches=nil
end
print('PASS an open hole lets a clutch go at once and without a wave')

-- A clutch meets the base's next wave whatever their sectors (5.2.11): the wave was
-- adopted after the purchase and set out before the clutch was ready, so it calls
-- the clutch to its staging point; the wave of the clutch's own cycle does not. They
-- merge there, whichever is the larger, for the wave's target, and the merged
-- wave keeps the wave's hold.
for _,case in ipairs{'larger','smaller','first','peripheral'} do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  base.book.cards={card(67,0,-200)}
  local clutch,wave=called{size=case=='larger' and 9 or 3,walks=case=='first',peripheral=case=='peripheral'}
  base.book.cards[2]=card(60,200,0)
  assert(clutch.slots==7 and clutch.staging.y==wave.staging.y and wave.staging.y<0 and clutch.target.card.id==67 and a.staging.y==0,
    case..': the clutch was not called to the next wave of its base')
  assert(not row().clutch and waves.status().cycle.waiting==1)
  local g,tick=wave.group,game.tick
  arrive(clutch.group,tick+600)
  if case=='first' then
    -- The clutch is there first: it holds while the wave is on its way.
    local c=clutch.group.command
    assert(clutch.phase=='holding' and c.type==defines.command.stop and c.ticks_to_wait<=600,'the clutch does not hold for its wave')
    complete(clutch.group,tick+1200)
    minute(tick+1260)
    assert(clutch.phase=='holding' and clutch.group.command.type==defines.command.stop,'the clutch did not renew its hold')
    arrive(g,tick+1300)
  end
  local host,donor=wave,clutch
  if case~='larger' then host,donor=clutch,wave end
  assert(donor.phase=='merged' and host.phase~='merged' and not host.clutch and host.slots==(case=='larger' and 16 or 10),
    case..': the clutch and the wave did not merge')
  assert(host.target.card.id==67 and host.hold_from==wave.adopted and waves.status().cycle.alone==0,
    case..': the merged wave does not go on as the wave')
end
print('PASS a clutch that was ready late is called to the next wave of its base')

-- A clutch is called only to a wave it reaches before the hold deadline of that one. One
-- that went, is due for its release or lost its group calls none.
do
  for _,o in ipairs{{left=1900,goes=true},{left=1400},{left=1900,release_due='bound'},{left=1900,phase='dispatched'},
      {left=1900,gone=true}} do
    reset()
    gathered(vanilla(5,0,5),0)
    local g=vanilla(5,0,3)
    local wave=gathered(g,10)
    local ready=hatch(true)
    arrive(g,ready-30)
    wave.hold_from=ready+o.left-3600
    minute(ready-30)
    wave.release_due,wave.phase=o.release_due,o.phase or wave.phase
    if o.gone then
      for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
      g.valid=false
    end
    -- 145 tiles to the staging point, at half the speed of a swarm biter.
    minute(ready)
    assert((clutch_waves()[1]~=nil)==(o.goes or false) and (row().clutch==nil)==(o.goes or false),
      'a wave '..o.left..' ticks before it leaves')
  end
end
print('PASS a clutch is called only where it arrives in time')

-- A called clutch whose wave leaves without it does not wait at the staging point
-- (ruling N-10): it walks back, waits at its nests as before, and the next
-- adopted wave takes it. Nothing is bought meanwhile. One whose wave moved, or
-- which another wave can take, walks there.
for _,case in ipairs{'leaves','arrives late','moves','turns','another','gone'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called{walks=case=='turns'}
  local record,ready,cg,tick=clutch.clutch,clutch.clutch.ready,clutch.group,game.tick
  local function back()
    assert(clutch.phase=='home' and cycle.called(base.id)==clutch and cg.command.distraction==defines.distraction.none,
      case..': the clutch does not walk back')
  end
  if case=='moves' then
    local old=wave.staging
    base.book.defenses[2]=gun(2,old.x,old.y+10)
    minute(tick+60)
    assert(wave.phase=='staging' and (wave.staging.x-old.x)^2+(wave.staging.y-old.y-10)^2>=30^2 and clutch.phase=='staging' and clutch.staging.x==wave.staging.x,
      'the clutch did not follow its wave to another staging point')
  elseif case=='turns' then
    base.book.cards={card(67,0,-200)}
    arrive(wave.group,tick+50)
    minute(tick+60)
    assert(wave.phase=='staging' and wave.staging.y<0 and clutch.phase=='staging' and clutch.staging.y==wave.staging.y
      and clutch.target.card.id==67,'the clutch did not follow its wave to another target')
  elseif case=='another' then
    local g=vanilla(5,0,2)
    base.book.cards[2]=card(67,0,-200)
    base.book.deaths[contacts.sector({x=200,y=0})]={count=20,tick=0,by_type={}}
    local other=gathered(g,tick+10)
    assert(other.staging.y<0 and other.slots==2,'the second wave stages at the same point')
    wave_steps.dissolve(wave,'disabled')
    clutch.restaged=1
    minute(tick+60)
    assert(clutch.phase=='staging' and clutch.staging.y==other.staging.y and clutch.target.card.id==67 and not clutch.restaged,
      'the clutch was not called to the other wave')
  else
    if case=='gone' then wave_steps.dissolve(wave,'disabled')
    else
      wave.hold_from,wave.hold_deadline=tick+60-3600,tick+60
      if case=='leaves' then minute(tick+60) else
        complete(wave.group,tick+60)
        arrive(cg,tick+70)
      end
      assert(wave.phase=='dispatched')
    end
    if case=='gone' then minute(tick+60) end
    back()
    assert(storage.fed_cycle.bought==1 and bought()==1 and waves.status().cycle.waiting==1,case..': the base bought beside its clutch')
    local orders=#cg.log
    minute(game.tick+60)
    assert(#cg.log==orders,case..': the clutch got another order on its way back')
    for _,u in ipairs(cg.members) do u.commandable.command=nil end
    while clutch.phase=='home' do arrive(cg,game.tick+100) end
    assert(row().clutch==record and record.ready==ready and not cg.valid and not waves.status().cycle.outcomes.done,
      case..': the clutch does not wait again')
    for _,u in ipairs(hatchlings()) do assert(born.standby(u,u.commandable.command),'a hatchling does not wait at its nest') end
    local next_wave=gathered(vanilla(5,0,3),game.tick+10)
    assert(next_wave.slots==10,case..': the next wave did not take the clutch')
  end
end
print('PASS a called clutch follows its wave, or returns to its nests without one')

-- They also meet when the wave comes to a point beside the clutch for another sector,
-- whichever stands there first: the wave turned, or it is another wave of the base.
-- The two go for the wave's target.
for _,case in ipairs{'turned, clutch first','turned, wave first','another'} do
  for _,size in ipairs{2,9} do
    -- Without a turret each stages at its card.
    reset{defenses={}}
    gathered(vanilla(5,0,5),0)
    local clutch,wave=called{size=size,walks=case=='another'}
    local tick=game.tick
    local point={x=clutch.staging.x,y=clutch.staging.y}
    if case=='another' then arrive(clutch.group,tick+10) end
    base.book.cards={card(61,200,-5)}
    if case=='another' then
      wave_steps.dissolve(wave,'disabled')
      wave=gathered(vanilla(5,0,size),tick+20)
    else
      wave.hold_deadline=tick
      complete(wave.group,tick+10)
    end
    assert(wave.phase=='staging' and wave.target.card.id==61 and wave.target.sector~=clutch.target.sector
      and (wave.staging.x-point.x)^2+(wave.staging.y-point.y)^2<=16^2,case..': the wave does not come for a neighbouring sector')
    -- Both sectors are known again, so neither turns by itself.
    base.book.cards[2]=card(60,200,0)
    if case=='turned, wave first' then arrive(wave.group,tick+20) end
    if case~='another' then arrive(clutch.group,tick+30) end
    if case~='turned, wave first' then arrive(wave.group,tick+40) end
    local host,donor=wave,clutch
    if size<7 then host,donor=clutch,wave end
    assert(donor.phase=='merged' and not host.clutch and host.slots==7+size,case..': the wave and the clutch beside it did not merge')
    assert(host.target.card.id==61 and host.phase==(size<7 and 'holding' or 'dispatched'),
      case..': the merged wave does not go on for the target of the wave')
  end
end
print('PASS a clutch and a wave that stand side by side merge whatever their sectors')

-- A called clutch that died, or whose group the engine deleted, waits for its check,
-- which forms the group of a living one anew: it goes on.
for _,case in ipairs{'died','taken apart'} do
  reset()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local clutch,wave=called()
  wave_steps.dissolve(wave,'disabled')
  local tick,clutch_slots=game.tick,clutch.slots
  if case=='died' then
    for _,u in ipairs{table.unpack(clutch.group.members)} do
      waves.entity_died{entity=u,damage_type={name='bullet'},tick=tick+10}
      u.valid=false
    end
    clutch.group.members={}
  else
    for _,u in ipairs(clutch.group.members) do u.commandable.parent_group=nil end
    clutch.group.valid=false
  end
  minute(tick+60)
  assert(cycle.called(base.id)==clutch and clutch.phase=='staging',case..': the clutch got an order')
  waves.poll(tick+75,{})
  if case=='died' then assert(waves.status().cycle.outcomes.destroyed==1 and not cycle.called(base.id),'the dead clutch was not reported')
  else assert(clutch.group.valid and clutch.slots==clutch_slots and cycle.called(base.id)==clutch,'the living clutch was given up') end
end
print('PASS a called clutch that is gone gets no order')

-- A called clutch that cannot get to the staging point, or is released as stale,
-- returns to its nests and waits on for the next wave. Its wave stands there, so the sector of that wave is not out of reach.
for _,case in ipairs{'fails','stale'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called()
  local record,ready,tick=clutch.clutch,clutch.clutch.ready,game.tick
  if case=='stale' then wave_steps.release(clutch,'stale') else
    local failures=0
    while clutch.phase=='staging' do
      tick,failures=tick+60,failures+1
      assert(failures<100,'the clutch never gives up')
      if clutch.waiting then complete(clutch.group,tick) else
        clutch.group.command,game.tick=nil,tick
        -- The engine names the group that failed: after its first failure the clutch stands in a new one.
        assert(waves.on_command_completed{unit_number=clutch.group.unique_id,result=defines.behavior_result.fail,tick=tick},
          'the failure of the clutch is not its own')
      end
    end
  end
  assert(clutch.phase=='home' and cycle.called(base.id)==clutch,case..': the clutch does not return to its nests')
  wave_steps.dissolve(wave,'disabled')
  while clutch.phase=='home' do arrive(clutch.group,game.tick+100) end
  assert(row().clutch==record and not waves.status().cycle.outcomes.done,case..': the clutch does not wait again')
  assert(not base.book.unreachable,case..': a clutch that could not get to its wave put the sector of that out of reach')
  assert(record.ready==ready and gathered(vanilla(5,0,3),game.tick+10).slots==10,case..': the next wave did not take the clutch')
end
print('PASS a called clutch that cannot get to its wave waits at its nests again')

-- One whose group cannot get home either stays the clutch of its base: its units walk
-- home singly, the next wave takes them once all are there, and nothing is bought
-- meanwhile. A map that takes the waves back still takes it apart.
for _,case in ipairs{'fails','stale','switched off'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called()
  local record,cg,tick=clutch.clutch,clutch.group,game.tick
  local unreachable=wave_registry.state().released.home_unreachable or 0
  wave_steps.dissolve(wave,'disabled')
  minute(tick+60)
  assert(clutch.phase=='home')
  move(cg,{x=100,y=0})
  if case=='switched off' then
    wave_steps.dissolve_all('disabled')
    assert(not row().clutch and waves.status().cycle.outcomes.dissolved==3,'a switched-off map kept a called clutch')
  else
    if case=='stale' then
      clutch.left=0
      waves.poll(tick+60+3615,{})
    else
      for at=tick+120,tick+1200,60 do
        if clutch.phase~='home' then break end
        -- After its first failure the clutch stands in a new group.
        cg=clutch.group
        if clutch.waiting then complete(cg,at) else
          cg.command,game.tick=nil,at
          waves.on_command_completed{unit_number=cg.unique_id,result=defines.behavior_result.fail,tick=at}
        end
      end
    end
    assert(not cg.valid and row().clutch==record and not waves.status().cycle.outcomes.done and waves.status().cycle.outcomes.dissolved==1,
      case..': the clutch that could not get home is none any more')
    assert(wave_registry.state().released.home_unreachable==unreachable+1,case)
    tick=60*math.ceil(game.tick/60)
    minute(tick)
    local early=gathered(vanilla(5,0,3),tick+10)
    assert(early.slots==3,case..': a wave took a clutch that is on its way')
    wave_steps.dissolve(early,'disabled')
    for _,u in ipairs(hatchlings()) do
      local c=u.commandable.command
      assert(c.type==defines.command.go_to_location,case..': a unit of the clutch does not walk home')
      u.position={x=c.destination.x,y=c.destination.y}
    end
    minute(tick+60)
    assert(bought()==1 and gathered(vanilla(5,0,3),tick+70).slots==10,case..': the next wave did not take the clutch')
  end
end
print('PASS a called clutch whose group cannot get home walks home singly and stays the clutch')

-- A clutch of which nobody lives is none any more, though its base's scouts live.
-- One that is in a fight joins the wave at its base after it. The fighters of a
-- clutch whose base left the registry go with a later wave.
do
  reset()
  storage.fed_director.recon_credits=2
  gathered(vanilla(5,0,5),0)
  local ready=hatch()
  local scouts=0
  for _,r in pairs(storage.fed_brood.stock) do scouts=scouts+(born.is_scout(r.unit.name) and 1 or 0) end
  assert(scouts>0)
  for _,u in ipairs(hatchlings()) do u.valid=false end
  minute(ready+60)
  assert(not row().clutch,'a dead clutch waits')
  reset()
  gathered(vanilla(5,0,5),0)
  ready=hatch()
  local fighters=hatchlings()
  for _,u in ipairs(fighters) do u.commandable.distraction_command={type=defines.command.attack} end
  local muster=musters(vanilla(5,0,2),ready+10)
  minute(ready+60)
  assert(row().clutch and muster.slots==2,'a clutch in a fight joined the wave at its base')
  for _,u in ipairs(fighters) do u.commandable.distraction_command=nil end
  minute(ready+120)
  assert(not row().clutch and muster.phase=='gathering' and muster.slots==9,'the clutch did not join the wave after its fight')
  reset()
  gathered(vanilla(5,0,5),0)
  ready=hatch()
  s.bases[base.id]=nil
  minute(ready+10860)
  s.bases[base.id]=base
  assert(not row(),'the cycle of a base that left goes on')
  storage.fed_director.credits=0
  gathered(vanilla(5,0,3),ready+10870)
  local wave=gathered(vanilla(5,0,3),ready+10880)
  assert(wave.slots==10,'the fighters of a clutch that is none any more did not join a wave')
end
print('PASS a clutch without a living fighter is none any more, and one in a fight waits on')

-- The 0.20 pause: while the budget holds to defense (the grace period, or the pause
-- after a heavy attack of its own) no clutch is bought. One that was bought before joins
-- the wave at its base, and a vanilla wave goes at its deadline.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  local ready=hatch()
  storage.fed_director.grace_until=ready+12200
  for tick=ready+60,ready+7200,60 do minute(tick) end
  assert(row().clutch and a.phase=='dispatched','the pause held back a vanilla wave at its deadline')
  local muster=musters(vanilla(5,0,3),ready+7210)
  assert(muster.slots==10 and not row().clutch,'a clutch bought before the pause did not join the wave')
  minute(ready+7260)
  assert(bought()==1 and eggs()==0,'a clutch was bought in the pause')
end
print('PASS in the pause of the budget nothing is bought, and a clutch goes with its wave')

-- The owed clutch (ruling N-9): a base that could not buy in that pause buys once the pause ends, for the last wave that ordered it, and
-- once only.
do
  -- The first wave, adopted in the grace period and still at its staging point.
  reset()
  storage.fed_director.grace_until=1000
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  for tick=120,960,60 do minute(tick) end
  assert(eggs()==0 and bought()==0 and storage.fed_director.credits==20,'a clutch was bought in the grace period')
  minute(1020)
  assert(eggs()==7 and bought()==1 and storage.fed_cycle.bought==1,'the owed clutch was not bought once the pause ended')
  for tick=1080,1200,60 do minute(tick) end
  assert(bought()==1 and storage.fed_cycle.bought==1 and storage.fed_director.credits==13,'the owed clutch was bought again')
  -- Its buyer is the wave that ordered it, so it serves the next one.
  assert(row().clutch.buyer==a.id and row().clutch.bought==0,'the owed clutch lost its purchase')
  -- Two dispatches in one pause owe one clutch, the last one's: 12 - 5 slots, not
  -- 12 - 3. The target is near, so the clutch gets to a wave in time.
  reset{cards={card(60,100,0)},defenses={gun(1,90,0)}}
  storage.fed_director.grace_until=8000
  local bg=vanilla(5,0,3)
  local b=gathered(bg,0)
  arrive(bg,100)
  minute(3600)
  local cg=vanilla(5,0,5)
  local c=gathered(cg,3700)
  arrive(cg,3800)
  minute(7320)
  assert(b.phase=='dispatched' and c.phase=='dispatched' and bought()==0,'the pause held a wave back or a clutch was bought in it')
  -- The next wave gathers in the pause too: it takes nothing, and the clutch may
  -- still serve it.
  local dg=vanilla(5,0,3)
  local d=gathered(dg,7900)
  arrive(dg,7980)
  assert(d.slots==3)
  minute(8040)
  assert(bought()==1 and eggs()==7 and row().clutch.buyer==c.id and row().clutch.bought==7320,
    'the owed clutches were added up, or the wrong one was bought: '..eggs())
  assert(called{wave=d}==clutch_waves()[1] and clutch_waves()[1],'the owed clutch does not serve the wave adopted since')
  -- The base's next dispatch comes first, before a minute has passed: it buys its own
  -- clutch and nothing stays owed.
  reset()
  storage.fed_director.grace_until=3650
  local eg=vanilla(5,0,3)
  gathered(eg,0)
  arrive(eg,100)
  minute(3600)
  local fg=vanilla(5,0,14)
  local e=gathered(fg,3640)
  arrive(fg,3655)
  assert(e.phase=='dispatched' and bought()==1 and eggs()==6,'the next dispatch did not buy its own clutch')
  minute(3660)
  assert(bought()==1 and storage.fed_cycle.bought==1,'the dispatch left a clutch owed beside its own')
  -- A dispatch that meets the base's clutch leaves nothing owed.
  reset()
  local hg=vanilla(5,0,5)
  local h=gathered(hg,0)
  arrive(hg,100)
  local ready=hatch()
  storage.fed_director.grace_until=4000
  for tick=ready+60,3660,60 do minute(tick) end
  assert(h.phase=='dispatched' and row().clutch,'the clutch did not wait')
  local ig=vanilla(5,0,3)
  assert(gathered(ig,3700).slots==10)
  minute(4020)
  assert(bought()==1 and storage.fed_cycle.bought==1,'a dispatch beside a waiting clutch left one owed')
  -- A base that is gone when the pause ends buys nothing.
  reset()
  storage.fed_director.grace_until=1000
  gathered(vanilla(5,0,5),0)
  s.bases[base.id]=nil
  minute(1020)
  s.bases[base.id]=base
  assert(not row() and bought()==0,'a base that left keeps its owed clutch')
end
print('PASS a clutch that the pause held back is owed and bought once when the pause ends')

-- An order the bank could not pay is owed as well (ruling N-11): the base
-- buys once the bank holds a credit for each slot of half its target size, here 6.
do
  local bank
  local function credits(n) storage.fed_director.credits=n end
  -- With an empty bank nothing is bought, whether the order is new or the pause held it.
  for _,pause in ipairs{false,true} do
    reset{credits=0}
    bank=storage.fed_director
    if pause then bank.grace_until=600 end
    gathered(vanilla(5,0,5),0)
    for tick=60,720,60 do minute(tick) end
    assert(bought()==0 and row().owed,'a base bought with an empty bank')
    credits(5)
    minute(780)
    assert(bought()==0 and eggs()==0,'a base bought with too little in the bank')
    credits(6)
    minute(840)
    assert(bought()==1 and eggs()==6 and row().clutch.bought==0 and not row().owed,'the owed clutch was not bought with enough in the bank: '..eggs())
    credits(20)
    for tick=900,1020,60 do minute(tick) end
    assert(bought()==1 and storage.fed_cycle.bought==1,'the owed clutch was bought again')
  end
  -- The pause holds it as any other.
  reset{credits=0}
  gathered(vanilla(5,0,5),0)
  storage.fed_director.grace_until=600
  credits(20)
  minute(60)
  assert(bought()==0 and row().owed,'an owed clutch was bought in the pause')
  minute(600)
  assert(eggs()==7 and not row().waits,'the owed clutch was not bought after the pause')
  -- The next dispatch buys nothing below it either (ruling N-12).
  reset{credits=0}
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  credits(5)
  a.hold_from=120-3600
  minute(120)
  assert(a.phase=='dispatched' and bought()==0 and eggs()==0 and row().owed.tick==120 and row().waits==0,'the next dispatch bought with too little in the bank')
  credits(6)
  minute(180)
  assert(bought()==1 and eggs()==6 and not row().owed and not row().waits,'the order of the next dispatch was not bought')
  -- A bank that can never hold half the target size pays what it holds: 12 credits of
  -- a young colony, for 15 of 30 slots.
  reset{credits=0,difficulty='hard',evolution=.3}
  storage.fed_director.maturity=0
  gathered(vanilla(5,0,40),0)
  credits(11)
  minute(60)
  assert(eggs()==0)
  credits(12)
  minute(120)
  assert(eggs()==12,'a base waits for more than the bank can hold')
  -- Half of 23 slots are 12.
  reset{credits=0,evolution=.3}
  gathered(vanilla(5,0,40),0)
  credits(11)
  minute(60)
  assert(bought()==0)
  credits(12)
  minute(120)
  assert(bought()==1 and eggs()==12)
end
print('PASS an order the bank could not pay is bought once the bank holds enough')

-- Bases that share the bank buy what they owe in the order they began to wait for it,
-- so none waits for ever behind another that orders more often.
do
  reset{credits=0}
  local far,remove=another_nest(0,600)
  local other=bases.of(s,far)
  assert(other.id>base.id)
  local function row_of(b) return storage.fed_cycle.bases[b.id] end
  gathered(vanilla(0,605,5),0)
  minute(60)
  gathered(vanilla(5,0,5),70)
  minute(120)
  assert(row_of(other).owed and row().owed and bought()==0)
  -- It orders again, and keeps its place.
  cycle.on_dispatch(s,{id=1,base=other.id,slots=5},130,rules())
  -- A dispatch does not pass it.
  storage.fed_director.credits=7
  cycle.on_dispatch(s,{id=2,base=base.id,slots=5},140,rules())
  assert(row().owed.tick==140 and bought()==0,'a dispatch bought before the base that has waited longer')
  minute(180)
  assert(row_of(other).clutch and row().owed and bought()==1,'the base that has waited longest was passed over')
  storage.fed_director.credits=7
  minute(240)
  assert(row().clutch and bought()==2,'the second base did not buy next')
  -- Of two that wait since the same tick the one with the lower id buys first.
  reset{credits=0}
  gathered(vanilla(0,605,5),0)
  gathered(vanilla(5,0,5),0)
  storage.fed_director.credits=7
  assert(row().waits==row_of(other).waits)
  cycle.on_dispatch(s,{id=1,base=other.id,slots=5},30,rules())
  assert(bought()==0,'of two bases that wait since the same tick the one with the higher id bought')
  minute(60)
  assert(row().clutch and row_of(other).owed,'two bases that wait since the same tick hold each other up')
  -- One that finds no room any more is out of the line.
  reset{credits=0}
  gathered(vanilla(0,605,5),0)
  gathered(vanilla(5,0,5),10)
  brood.update(10,rules(),home)
  storage.fed_brood.local_count[far.unit_number]=16
  minute(60)
  storage.fed_director.credits=7
  minute(120)
  assert(row().clutch and row_of(other).owed and not row_of(other).waits,'a base that lost its room holds up the line')
  remove()
end
print('PASS the base that has waited longest for the bank buys first')

-- Where a full bank cannot pay one unit, here 6 credits of a young colony for units of 10, the
-- order stays owed without a place in the line.
do
  local prices=prototypes.mod_data['fed-roles'].data.units
  local start,price=settings.global['fed-wave-start'].value,prices['big-biter'].price
  local function opening(n)
    settings.global['fed-wave-start'].value=n
    map_rules.accept_change('fed-wave-start')
  end
  opening(0)
  reset{evolution=.9,credits=6}
  storage.fed_director.maturity=0
  assert(budget.cap(storage.fed_director,rules())==6)
  prices['big-biter'].price=10
  local far,remove=another_nest(0,600)
  local other=bases.of(s,far)
  gathered(vanilla(5,0,5),0)
  for tick=60,600,60 do minute(tick) end
  assert(row().owed and not row().clutch and not row().waits and eggs()==0,'an order that the bank cannot pay was dropped')
  prices['big-biter'].price=price
  gathered(vanilla(0,605,5),610)
  assert(storage.fed_cycle.bases[other.id].clutch,'an order that the bank cannot pay holds up the line')
  -- The colony grew, and the bank pays it.
  storage.fed_director.maturity,storage.fed_director.credits=100,40
  minute(660)
  assert(row().clutch and row().clutch.bought==0 and not row().owed,'the owed clutch was not bought once the bank held its price: '..eggs())
  remove()
  opening(start)
end
print('PASS an order the bank cannot pay stays owed and holds nobody up')

-- An order that finds no room at the nests is owed too (ruling T37-8), until they
-- have room for half the target size, here 6 of 12, or for all they can ever hold.
do
  -- Fighters of the base that hatched at the nest and went with a wave.
  local function out(nest,count)
    storage.fed_director.credits=100
    assert(brood.start_assault(nest,count,0,rules(),base.id,home,100000)==count)
    for _,job in pairs(storage.fed_brood.assault_jobs) do job.due=0 end
    brood.update(0,rules(),home)
    local g=group_of({},200,0)
    for _,u in ipairs(brood.take(base.id,true)) do g.add_member(u) end
    assert(#g.members==count)
    storage.fed_director.credits=20
    return g
  end
  local function die(g,count)
    for _=1,count do
      local u=table.remove(g.members)
      u.valid,u.commandable.parent_group=false,nil
    end
  end
  local function homeward(g)
    for _,u in ipairs(g.members) do u.position={x=5,y=0} end
    g.destroy()
  end
  reset()
  local g=out(home,14)
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and not row().waits and bought()==0 and eggs()==0,'a base without room did not owe its clutch, or bought one')
  -- It does not hold up the line for the bank.
  local far,remove=another_nest(0,600)
  local other=bases.of(s,far)
  gathered(vanilla(0,605,5),70)
  assert(storage.fed_cycle.bases[other.id].clutch and bought()==1,'a base without room held another up')
  remove()
  die(g,5)
  minute(120)
  assert(row().owed and bought()==1 and eggs()==0,'a clutch below half the target size was bought')
  -- The sixth place. The order is the one of then: 12 - 5 slots, 6 of them with room.
  storage.fed_director.credits=20
  die(g,1)
  minute(180)
  assert(not row().owed and bought()==2 and eggs()==6 and row().clutch.bought==0,'the owed clutch was not bought with room for it: '..eggs())
  -- Fighters that stand at the nests count: 3 of them and 5 places.
  reset()
  g=out(home,14)
  gathered(vanilla(5,0,5),0)
  die(g,5)
  local rest=group_of({},200,0)
  for _=1,6 do rest.add_member(g.members[1]) end
  homeward(g)
  minute(60)
  minute(120)
  assert(bought()==1 and eggs()==5 and #brood.free(base.id)==3,'the fighters at the nests do not count with the room: '..eggs())
  -- Nests that can never hold half the target size (30 on Hard) buy all they can
  -- hold, less two scouts.
  reset{difficulty='hard',evolution=.3}
  g=out(home,14)
  gathered(vanilla(5,0,5),0)
  die(g,12)
  minute(60)
  assert(row().owed and bought()==0,'a base bought with fighters out')
  storage.fed_brood.stock[g.members[1].unit_number].unit.name='fed-scout-biter-1'
  storage.fed_brood.stock[g.members[2].unit_number].unit.name='fed-scout-biter-1'
  storage.fed_director.credits=40
  minute(120)
  assert(row().clutch and eggs()==12,'the places that stay taken hold a clutch back: '..eggs())
  -- No nest of the base can hatch now.
  reset()
  home.active=false
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and bought()==0,'a base without a nest that hatches dropped its order')
  home.active=true
  minute(120)
  assert(eggs()==7,'the owed clutch was not bought once a nest could hatch')
  -- With two nests the base waits for half the target size, not for both to be empty.
  reset{difficulty='hard',evolution=.3}
  local near
  near,remove=another_nest(0,12)
  local a,b=out(home,14),out(near,16)
  gathered(vanilla(5,0,5),0)
  die(a,14)
  minute(60)
  assert(row().owed and bought()==0,'a clutch of 14 slots was bought for a target of 30')
  die(b,1)
  storage.fed_director.credits=40
  minute(120)
  assert(row().clutch and eggs()==15,'two nests did not buy half the target size: '..eggs())
  remove()
end
print('PASS an order without brood room is owed and bought once the nests have room')

-- The limits of the map hold an order back in the same way: 8 clutches and 96 animals,
-- a clutch and 2 animals of them for scouts. Fighters of another base that are out
-- come back or die; those at their nests hold their places for longer, so the 10
-- fighters here are all this base can have.
do
  local far,remove=another_nest(0,600)
  reset{difficulty='hard',evolution=.3}
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  local function stocked(nest,count)
    local list={}
    for i=1,count do
      local u=f.map.create_entity{name='small-biter',position={x=nest.position.x+1,y=nest.position.y},force=f.enemy}
      stock.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest,base=bases.of(s,nest).id,inherited=true}
      born.wait_at_nest(u)
      list[i]=u
    end
    stock.stock_size=stock.stock_size+count
    stock.local_count[nest.unit_number]=count
    return list
  end
  local others=stocked(far,132)
  stocked(home,10)
  local g=group_of({},0,600)
  g.add_member(others[1])
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and not row().clutch,'a base did not wait for a fighter of another base that is out')
  g.destroy()
  minute(120)
  assert(row().clutch and bought()==0,'a full map holds the fighters of a base at home for ever')
  assert(#brood.free(base.id,true)==10 and #brood.free(base.id)==0,'the fighters of the clutch still go with any wave')
  remove()
  -- Seven clutches hatch elsewhere, as many as Medium allows beside one of scouts.
  reset()
  brood.update(0,rules(),home)
  local jobs=storage.fed_brood.assault_jobs
  for i=1,7 do jobs[-i]={nest=home,units={'small-biter'},prices={1},remaining=1,due=1e6,expires=1e6,assault=-1} end
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and bought()==0,'a base bought while no nest of the map may hatch another clutch')
  jobs[-1]=nil
  minute(120)
  assert(eggs()==7 and bought()==1,'the owed clutch was not bought with a clutch free')
end
print('PASS an order that the limits of the map hold back is owed')

-- What each nest can start now, and the most they can ever have: 16 places, less 2 at
-- the nursery and the queued scouts, no more than hatch in the time (360 ticks an egg),
-- in 7 clutches and the 94 places of the map.
do
  local nests={home}
  for i=2,9 do
    nests[i]=f.entity('unit-spawner','biter-spawner',0,600+20*i,f.enemy)
    nests[i].prototype=home.prototype
  end
  local function expect(label,count,ticks,room,most)
    local list={}
    for i=1,count do list[i]=nests[i] end
    local got,all=brood.places(list,home,ticks,rules())
    got=table.concat(got,' ')
    assert(got==room and all==most,string.format('%s: %s, %d',label,got,all))
  end
  reset()
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  stock.scout_jobs={}
  expect('empty',2,100000,'14 16',30)
  expect('the time',2,1800,'5 5',10)
  expect('the clutches',9,1800,'5 5 5 5 5 5 5 0 0',35)
  expect('the animals',9,100000,'14 16 16 16 16 16 0 0 0',94)
  stock.assault_jobs[-1]={nest=nests[9],remaining=3}
  expect('a clutch elsewhere',9,1800,'5 5 5 5 5 5 0 0 0',35)
  stock.assault_jobs[-1]=nil
  stock.scout_jobs[home.unit_number]={nest=home,remaining=2}
  expect('scout eggs',1,100000,'12',12)
  -- 80 fighters of other bases at their nests and 3 eggs there.
  for i=1,80 do stock.stock[-i]={unit={valid=true,name='small-biter',commandable={}},origin=-1} end
  stock.stock_size=80
  stock.assault_jobs[-1]={nest=nests[9],remaining=3}
  expect('other bases',1,100000,'9',9)
  expect('other bases, two nests',2,100000,'9 0',9)
  -- Nightmare: 15 clutches beside one of scouts, and the 180 animals the map allows.
  local function rich(level,out,clutches)
    reset{difficulty=level}
    brood.update(0,rules(),home)
    stock=storage.fed_brood
    stock.scout_jobs={}
    for i=1,out do stock.stock[-i]={unit={valid=true,name='small-biter',commandable={parent_group={}}},origin=-1} end
    stock.stock_size=out
    for i=1,clutches do stock.assault_jobs[-i]={nest=nests[9],remaining=1} end
  end
  rich('nightmare',0,0)
  expect('a rich map',9,100000,'14 16 16 16 16 16 16 16 16',142)
  rich('nightmare',100,0)
  expect('a rich map with waves out',9,100000,'14 16 16 16 16 0 0 0 0',142)
  -- Eight clutches and 100 animals leave room for another clutch, also one of scouts.
  for level,starts in pairs{nightmare=true,medium=false} do
    rich(level,100,8)
    storage.fed_director.recon_credits=10
    assert((brood.assault_room(nests[2],home,rules())>0)==starts and brood.ensure_scouts(60,rules(),home)==starts,level..': the limits of the brood')
  end
  storage.fed_brood=nil
end
print('PASS the brood tells the room of the nests now and the most they can have')

-- Fighters that stand at their nests and leave no room are the base's clutch, which
-- nobody asks or pays for. So the waves of a base with one nest and a small native group
-- every 12,000 ticks go with a clutch, whether they die or come home. On Hard fighters that came home go
-- alone when no group waits at the base.
for _,dies in ipairs{true,false} do
  for _,o in ipairs{{difficulty='hard',evolution=.3},{}} do
    reset(o)
    f.awaited()
    storage.fed_director.credits=180
    local went,with={},0
    musters(vanilla(5,0,5),0)
    for tick=60,90000,60 do
      storage.fed_director.credits,base.book.cards[1].seen=180,tick
      minute(tick)
      if tick%12000==0 then musters(vanilla(5,0,3),tick) end
      for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do
        local w=wave_registry.state().records[id]
        local g=w.group
        if w.sent and not went[id] then
          went[id]=true
          with=with+(w.dispatch_slots>3 and 1 or 0)
        end
        if tick%600==0 and g.valid and g.command then
          if w.phase=='dispatched' and dies then
            for _,u in ipairs{table.unpack(g.members)} do
              waves.entity_died{entity=u,tick=tick}
              u.valid=false
            end
            g.members={}
          else arrive(g,tick) end
        end
      end
      waves.poll(tick,budget.wave_rules(storage.fed_director,rules(),tick))
    end
    local status=cycle.status()
assert(with>=4 and (status.alone==0 or o.difficulty=='hard' and not dies),string.format('%s: %d waves of a base with one nest went with a clutch',dies and 'dies' or 'comes home',with))
    if o.evolution and not dies then assert(status.bought==1 and bought()==1,'the base paid for fighters that stood at its nest') end
  end
end
print('PASS the waves of a base with one nest go with its fighters')

-- A clutch that ends before it was sent leaves an order owed, so the waves of its base
-- go on with one: killed at its nest, on its way to its staging point or on
-- its way home one by one, back home because it found no way there, or unlinked as
-- the map's rules took the waves back. The second target can be reached all the time.
for _,case in ipairs{'sent','killed at its nest','killed on its way','killed on its way home','no way','switched off'} do
  reset{cards={card(60,200,0),card(70,-200,0)},defenses={}}
  f.awaited()
  musters(vanilla(5,0,5),0)
  local sent,over={},case=='sent'
  local function kill(list,tick)
    for _,u in ipairs{table.unpack(list)} do
      waves.entity_died{entity=u,tick=tick,damage_type={name='bullet'}}
      u.valid=false
    end
  end
  for tick=60,90000,60 do
    storage.fed_director.credits=180
    for _,c in ipairs(base.book.cards) do c.seen=tick end
    minute(tick)
    if tick%12000==0 then musters(vanilla(5,0,3),tick) end
    if case=='killed at its nest' and not over and row().clutch and row().clutch.ready
        and not next(wave_registry.state().records) then
      kill(hatchlings(),tick)
      over=true
    end
    for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do
      local w=wave_registry.state().records[id]
      local g=w.group
      local carries=w.slots>5
      if w.sent and carries and not sent[id] then
        sent[id]=true
        sent[#sent+1]=tick
      end
      if tick%600==0 and g.valid and g.command then
        if carries and not w.sent and not over then
          if case=='killed on its way' then
            kill(g.members,tick)
            g.members,over={},true
          elseif case=='switched off' then
            wave_steps.dissolve_all('disabled')
            over=true
          elseif case=='killed on its way home' and w.phase=='home' then
            local units=g.members
            wave_steps.dissolve(w,'home_unreachable')
            kill(units,tick)
            over=true
          else
            g.command,game.tick=nil,tick
            waves.on_command_completed{unit_number=id,result=defines.behavior_result.fail,tick=tick}
            over=case=='no way' and w.phase=='home'
          end
        elseif w.phase=='dispatched' then
          kill(g.members,tick)
          g.members={}
        else arrive(g,tick) end
      end
    end
    waves.poll(tick,budget.wave_rules(storage.fed_director,rules(),tick))
    local now=row()
    assert((now.clutch and 1 or 0)+(now.owed and 1 or 0)<=1,case..': a base has two clutches or orders')
  end
  assert(over,case..': the clutch did not end so')
  assert(#sent>=4,string.format('%s: %d waves went with a clutch',case,#sent))
end
-- The order of a clutch that died at its nests is the one it had, for a wave of no
-- slots. A wave that came home with one counts as the base's last wave: 9 of 12 slots. A
-- base that has or ordered another clutch owes none, nor does one that left the
-- registry or has no bank.
do
  reset()
  local first=gathered(vanilla(5,0,5),0)
  local ready=hatch()
  for _,u in ipairs(hatchlings()) do u.valid=false end
  minute(ready+60)
  local owed=row().owed
  assert(not row().clutch and owed.buyer==first.id and owed.tick==0 and owed.last==0,'the order of a dead clutch is another one')
  storage.fed_director.credits=20
  minute(ready+120)
  -- Ten hatch in one hold window.
  assert(eggs()==10 and bought()==2,'the order of a dead clutch was not bought: '..eggs())
  -- The last unsent wave goes down while that clutch hatches.
  wave_steps.dissolve(first,'small')
  assert(row().clutch and not row().owed,'a base that has a clutch owes another')
  reset()
  wave_steps.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local taker=gathered(vanilla(5,0,2),hatch()+10)
  wave_steps.release(taker,'stale')
  storage.fed_director.credits=0
  while taker.phase=='home' do arrive(taker.group,game.tick+100) end
  owed=row().owed
  assert(taker.phase=='done' and owed.last==9 and owed.tick==game.tick and not owed.buyer,'a clutch back home left no order')
  -- Another one that ends meanwhile changes nothing.
  gathered(vanilla(5,0,3),game.tick+10)
  for _,w in pairs(wave_registry.state().records) do wave_steps.dissolve(w,'small') end
  assert(row().owed==owed,'an owed order was replaced by a lost wave')
  reset()
  local wave=gathered(vanilla(5,0,5),0)
  row().clutch=nil
  s.bases[base.id]=nil
  wave_steps.dissolve(wave,'small')
  s.bases[base.id]=base
  assert(not row().owed)
  wave=gathered(vanilla(5,0,5),10)
  storage.fed_director=nil
  wave_steps.dissolve(wave,'small')
  assert(not row().owed,'a map without a bank owes a clutch')
  -- A wave that was sent ordered its clutch then.
  reset()
  wave=gathered(vanilla(5,0,5),0)
  row().clutch,wave.sent=nil,true
  wave_steps.dissolve(wave,'small')
  assert(not row().owed,'a wave that was sent left an order')
end
print('PASS a clutch that ends before it was sent leaves an order owed')

-- A wave that was not sent yet and one that was, on its trail, make one that was not: it
-- orders the next clutch as it goes, also to a breach, or owes it when it ends before. Two
-- that were sent have ordered theirs.
for _,ends in ipairs{'lost','lost in the larger one','called away','both sent'} do
  reset()
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  arrive(g,100)
  wave.sent,wave.dispatch_slots=true,5
  local other=vanilla(5,0,ends=='lost in the larger one' and 6 or 3)
  local second=gathered(other,310)
  second.sent=ends=='both sent' or nil
  -- The clutch went along with another wave.
  row().clutch=nil
  arrive(other,400)
  if wave.phase=='merged' then g,wave=other,second end
  assert(wave.phase=='holding' and wave.slots==(g==other and 11 or 8))
  if ends=='called away' then
    storage.fed_director.credits=0
    waves.entity_died{entity=f.entity('ammo-turret','gun-turret',10,0,f.player),cause=g.members[1],tick=410}
    waves.field(420,rules())
    assert(wave.phase=='breach')
  else
    for _,u in ipairs{table.unpack(g.members)} do
      waves.entity_died{entity=u,tick=420}
      u.valid=false
    end
    g.members={}
    waves.poll(435,{})
  end
  storage.fed_breaches=nil
  assert((row().owed~=nil)==(ends~='both sent'),ends..': a merged wave ordered no clutch, or one too many')
end
print('PASS a sent wave that merged with one not sent yet orders its clutch')

-- An order that is due while the clutch is called is owed until the clutch is gone,
-- and is its clutch again when it comes back.
for _,case in ipairs{'back','died'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called()
  local tick=game.tick
  wave.hold_from,wave.hold_deadline=tick+60-3600,tick+60
  minute(tick+60)
  minute(tick+120)
  assert(wave.phase=='dispatched' and clutch.phase=='home' and row().owed.buyer==wave.id and bought()==1 and eggs()==0,
    case..': the order of the dispatch is not owed')
  if case=='back' then
    while clutch.phase=='home' do arrive(clutch.group,game.tick+100) end
    assert(row().clutch and not row().owed,'the base owes a clutch beside its own')
  else
    for _,u in ipairs{table.unpack(clutch.group.members)} do
      waves.entity_died{entity=u,damage_type={name='bullet'},tick=tick+130}
      u.valid=false
    end
    clutch.group.members={}
    waves.poll(tick+135,{})
    minute(tick+180)
    assert(bought()==2 and eggs()==9 and row().clutch.buyer==wave.id,'the owed clutch was not bought once the called one was gone: '..eggs())
  end
end
print('PASS an order is owed while the clutch is called')

-- Fix round 1 (M1): a ready clutch whose base knows no target joins the next
-- adopted wave of its base whatever its order, here a pollution-trail
-- march, and that wave's dispatch buys the next clutch.
do
  reset()
  local a=gathered(vanilla(5,0,5),0)
  wave_steps.dissolve(a,'disabled')
  base.book.cards,base.book.defenses={},{}
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  assert(not clutch_waves()[1] and eggs()==0)
  local tg=vanilla(5,0,3)
  local trail=gathered(tg,due+120)
  assert(trail.march and trail.phase=='dispatched','the wave did not march the trail')
  assert(trail.slots==10 and #tg.members==10,'the trail wave did not take the waiting clutch')
  for _,u in ipairs(tg.members) do assert(u.commandable.parent_group==tg) end
  assert(bought()==2 and eggs()==6,'the trail wave\'s dispatch did not buy the next clutch')
end
print('PASS a clutch without a target joins the next adopted wave, trail marches included')

-- Only the first leg of a trail march is the wave's dispatch: later legs
-- order nothing (the bank is empty here, so every order would stay owed).
do
  reset{credits=0,cards={},defenses={}}
  local sent=require('field.funnel').status().waves_dispatched
  local g=vanilla(5,0,3)
  local w=gathered(g,0)
  local ordered=row().owed
  assert(w.march and ordered.last==3,'the trail march did not start the next cycle at its first leg')
  arrive(g,500)
  assert(w.march and w.phase=='dispatched' and row().owed==ordered,'a later trail leg ordered again')
  -- The march finds a witnessed target, stages and goes at its deadline: the
  -- wave still counts as dispatched once.
  base.book.cards={card(60,200,0)}
  arrive(g,560)
  assert(w.phase=='staging' and not w.march,'the trail wave did not stage at the witnessed target')
  arrive(g,620)
  for tick=660,4200,60 do minute(tick) end
  assert(w.phase=='dispatched' and require('field.funnel').status().waves_dispatched==sent+1,
    'a trail wave was not counted dispatched once')
end
print('PASS only the first leg of a trail march starts the next cycle')

-- Fix round 1 (M2): a wave adopted in the tick its base buys a clutch is a
-- wave of the next cycle; only the buyer itself is not.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  base.book.cards={card(60,200,0),card(67,0,-200)}
  local same=gathered(vanilla(5,0,2),0)
  assert(same.target.card.id==67)
  base.book.cards={card(60,200,0)}
  same.hold_deadline=1e6
  local clutch=assert(called{wave=same},'the wave adopted in the purchase tick did not call the clutch')
  assert(clutch.staging.x==same.staging.x and clutch.staging.y==same.staging.y and a.slots==5,
    'the clutch did not meet the wave adopted in its purchase tick')
end
print('PASS a wave adopted in the purchase tick meets the clutch; the buyer does not')

-- Fix round 1 (M6): a clutch takes only its own hatchlings, never an older
-- stocked unit of the same name at the same nest.
do
  reset()
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  local old=f.entity('unit','small-biter',1,1,f.enemy)
  old.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  old.commandable={set_command=function(c) old.commandable.command=c end}
  born.wait_at_nest(old)
  stock.stock[old.unit_number]={unit=old,origin=home.unit_number,home=home,base=base.id}
  stock.stock_size=stock.stock_size+1
  stock.local_count[home.unit_number]=(stock.local_count[home.unit_number] or 0)+1
  gathered(vanilla(5,0,5),0)
  local wave=gathered(vanilla(5,0,3),hatch()+10)
  assert(wave.slots==10 and not old.commandable.parent_group,'the clutch took an older stocked unit')
end
print('PASS a clutch takes only its own hatchlings')

-- A hatchling whose nest falls before its clutch went walks to another nest of
-- its base and stays in its clutch: no wave takes a part of the clutch before it
-- is there, not the one at a nest that stands nor one whose defense ended, and the
-- next wave takes all of it. A clutch in a fight goes with the wave after it.
do
  reset()
  local second,remove=another_nest(20,0)
  local number=second.unit_number
  local anchor=base.anchor
  base.anchor={x=20,y=0}
  gathered(vanilla(5,0,5),0)
  base.anchor=anchor
  local due=assert(storage.fed_brood.assault_jobs[second.unit_number],'the second nest does not hatch the clutch').due
  base.book.cards={}
  for tick=60,due+60,60 do minute(tick) end
  assert(eggs()==0)
  local clutch={}
  for _,id in ipairs(require('field.ordered').keys(storage.fed_brood.stock)) do
    local record=storage.fed_brood.stock[id]
    if not born.is_scout(record.unit.name) then clutch[#clutch+1]=record end
  end
  assert(#clutch==7)
  -- One defended the other nest, where its party ended.
  local guard=clutch[1]
  guard.home,guard.origin=home,home.unit_number
  storage.fed_brood.local_count[number],storage.fed_brood.local_count[home.unit_number]=6,1
  guard.unit.position,guard.unit.commandable.command={x=60,y=0},{type=defines.command.wander}
  minute(due+120)
  local function arrives(record) record.unit.position=assert(record.homing,'a hatchling does not walk to a nest').tile end
  arrives(guard)
  minute(due+180)
  assert(not guard.homing)
  second.valid=false
  local function none(tick,why)
    local wave=gathered(vanilla(5,0,3),tick)
    assert(wave.slots==3,'a wave took '..wave.slots-3 ..' hatchlings '..why)
  end
  none(due+190,'of a clutch whose nest just fell')
  for i=2,7 do clutch[i].unit.position={x=60,y=0} end
  minute(due+240)
  none(due+250,'of a clutch on its way to another nest')
  for i=2,7 do arrives(clutch[i]) end
  minute(due+300)
  for _,record in ipairs(clutch) do record.unit.commandable.distraction_command={type=defines.command.attack} end
  none(due+310,'in a fight')
  for _,record in ipairs(clutch) do record.unit.commandable.distraction_command=nil end
  local g=vanilla(5,0,3)
  local wave=gathered(g,due+320)
  assert(wave.slots==10,'the wave took '..wave.slots-3 ..' hatchlings of a nest that fell')
  for _,record in ipairs(clutch) do assert(record.unit.commandable.parent_group==g) end
  remove()
end
print('PASS a hatchling whose nest falls stays in its clutch')

-- One whose nest falls while it walks there, with another nest of the base next to
-- it, is at its nest at once.
do
  reset()
  local second,remove=another_nest(20,0)
  gathered(vanilla(5,0,5),0)
  local tick=hatch()
  local count=storage.fed_brood.local_count
  local clutch=hatchlings()
  for _,u in ipairs(clutch) do
    local record=storage.fed_brood.stock[u.unit_number]
    record.home,record.origin=second,second.unit_number
    u.position,u.commandable.command={x=-5,y=-6},{type=defines.command.wander}
  end
  count[home.unit_number],count[second.unit_number]=nil,#clutch
  minute(tick+60)
  for _,u in ipairs(clutch) do assert(storage.fed_brood.stock[u.unit_number].homing,'a hatchling does not walk to its nest') end
  second.valid=false
  minute(tick+120)
  for _,u in ipairs(clutch) do assert(born.standby(u,u.commandable.command),'a hatchling does not wait at the nest beside it') end
  local wave=gathered(vanilla(5,0,3),tick+130)
  assert(wave.slots==10,'the wave took '..wave.slots-3 ..' hatchlings that stand at a nest')
  remove()
end
print('PASS a hatchling beside a nest of its base has no way home left')

-- A clutch whose nest falls before one of it hatched is none any more, and the base
-- buys another for the wave that ordered it. One that hatched in part is ready with
-- its last egg.
for _,part in ipairs{false,true} do
  reset()
  local second,remove=another_nest(20,0)
  local anchor=base.anchor
  base.anchor={x=20,y=0}
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  base.anchor=anchor
  arrive(g,100)
  local jobs=storage.fed_brood.assault_jobs
  local last=jobs[second.unit_number].due
  if part then
    brood.start_assault(home,2,0,rules(),base.id,nil,1e6)
    jobs[home.unit_number].due=600
  end
  second.valid=false
  minute(120)
  if part then
    minute(600)
    assert(last>600 and row().clutch.ready==600 and #hatchlings()==2,'the clutch waits for eggs that fell with their nest')
  else
    minute(180)
    assert(storage.fed_cycle.bought==2 and eggs()>0 and row().clutch.buyer==wave.id and row().clutch.bought==0,
      'a clutch that never hatched kept the base from buying')
  end
  remove()
end
print('PASS a clutch that never hatched is bought again')

-- T10 re-review (M6 rest): the survivor of an earlier clutch, of the same name,
-- walks home after the purchase. Home before the clutch forms it goes with all its
-- hatchlings, once. The clutch does not wait for it: still on its way, or home
-- later, it goes with the next adopted wave.
for _,late in ipairs{false,true} do
  reset()
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  local survivor=f.entity('unit','small-biter',300,300,f.enemy)
  survivor.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  survivor.commandable={set_command=function(c) survivor.commandable.command=c end}
  stock.stock[survivor.unit_number]={unit=survivor,origin=home.unit_number,home=home,base=base.id}
  stock.stock_size=stock.stock_size+1
  stock.local_count[home.unit_number]=(stock.local_count[home.unit_number] or 0)+1
  gathered(vanilla(5,0,5),0)
  minute(60)
  local homing=assert(stock.stock[survivor.unit_number].homing,'the survivor does not walk home')
  if not late then survivor.position=homing.tile end
  local last=due()
  local ready=hatch()
  assert(ready==60*math.ceil(last/60),'the clutch waits for a survivor')
  local g=vanilla(5,0,5)
  local wave=gathered(g,ready+10)
  local taken=0
  for _,u in ipairs(g.members) do taken=taken+(u==survivor and 1 or 0) end
  assert(taken==(late and 0 or 1) and wave.slots==(late and 12 or 13),
    'the wave has '..wave.slots..' slots and the survivor '..taken..' times')
  if late then
    survivor.position=homing.tile
    minute(ready+60)
    local h=vanilla(5,0,5)
    local next_wave=gathered(h,ready+70)
    assert(survivor.commandable.parent_group==h and next_wave.slots==6,'the next wave did not take the survivor')
  end
end
print('PASS a survivor that comes home goes with a clutch or wave and keeps none waiting')

-- The larger wave that calls a clutch keeps its own hold deadline. The hits of the
-- clutch's units start the budget's rest there as well, those of the wave's own
-- and of the buyer do not (control_spec).
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  local buyer=ag.members[1]
  base.book.cards={card(67,0,-200)}
  local clutch,b=called{size=11}
  local bought,native=clutch.group.members[1],b.group.members[1]
  assert(a.slots==5)
  local wall=f.entity('wall','stone-wall',150,0,f.player)
  assert(cycle.strikes(bought,wall) and not cycle.strikes(buyer,wall),'the clutch strikes not, or its buyer does')
  arrive(clutch.group,game.tick+60)
  assert(wave_registry.state().records[b.id] and clutch.phase=='merged','the wave did not take the clutch in')
  assert(b.hold_from==b.adopted and b.slots==18,'the larger wave took the deadline of the small clutch')
  assert(cycle.strikes(bought,wall) and not cycle.strikes(native,wall),'a hit counts by the wave and not by the unit')
end
print('PASS a larger wave takes a clutch in with its own deadline, and the units of the clutch alone strike')

-- T10 re-review (split-half edge): the half a buyer above 150 slots splits
-- off in its purchase tick is the buyer; the clutch never meets it.
do
  reset{difficulty='nightmare',evolution=1,credits=200}
  local wg=vanilla(5,0,76,'big-biter')
  local w=gathered(wg,0)
  arrive(wg,100)
  local half
  for _,id in ipairs(require('field.ordered').keys(wave_registry.state().records)) do
    local other=wave_registry.state().records[id]
    if other~=w and not other.clutch then half=other end
  end
  assert(w.phase=='dispatched' and half and half.adopted==100,'the wave did not split in its dispatch')
  assert(w.sent and half.sent,'a split half was not counted dispatched')
  -- The half holds at the staging point again.
  half.phase='holding'
  half.hold_deadline=1e6
  local ready=hatch()
  for tick=ready+60,ready+600,60 do minute(tick) end
  assert(row().clutch and not clutch_waves()[1],'the split half of its buyer called the clutch')
end
print('PASS the split half of the buyer does not meet the clutch')

-- The funnel counts waves and clutches (the lead counts became wave counts,
-- spec 5.2.12): adopted, dispatched, merged and released waves, bought
-- clutches and the clutch waves they formed.
do
  reset()
  storage.fed_funnel=nil
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  base.book.cards={card(67,0,-200)}
  local clutch=called()
  base.book.cards[2]=card(60,200,0)
  arrive(clutch.group,game.tick+60)
  minute(3600)
  assert(a.phase=='dispatched')
  wave_steps.dissolve(clutch,'disabled')
  local counts=require('field.funnel').status()
  assert(counts.waves_adopted==2 and counts.waves_dispatched==1 and counts.waves_merged==1 and counts.waves_released==1
    and counts.clutches_bought==2 and counts.clutch_waves==1,
    string.format('wave counts: adopted %d dispatched %d merged %d released %d bought %d clutch waves %d',
      counts.waves_adopted,counts.waves_dispatched,counts.waves_merged,counts.waves_released,counts.clutches_bought,counts.clutch_waves))
end
print('PASS the funnel counts adopted, dispatched, merged and released waves and Director clutches')

-- Fix round 1 (M9): a wave that goes from its staging point checks its card
-- once.
do
  reset{credits=0}
  local g=vanilla(5,0,5)
  gathered(g,0)
  local calls,retarget=0,cycle.retarget
  cycle.retarget=function(...) calls=calls+1 return retarget(...) end
  arrive(g,3700)
  cycle.retarget=retarget
  assert(calls==1,'the wave checked its card '..calls..' times on its way out')
end
print('PASS a wave going from its staging point checks its card once')

-- A clutch is ready only with no egg left, and waits at its nests whether its base knows
-- a witnessed target or not.
do
  reset()
  gathered(vanilla(5,0,5),0)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function() end
  for tick=60,due+120,60 do minute(tick) end
  local status=waves.status().cycle
  assert(eggs()==7 and not row().clutch.ready and status.hatching==1 and status.waiting==0,'a clutch was ready before it hatched')
  f.map.find_non_colliding_position=find
  base.book.cards={}
  for tick=due+180,due+11040,60 do minute(tick) end
  status=waves.status().cycle
  assert(eggs()==0 and row().clutch.ready==due+180 and status.hatching==0 and status.waiting==1 and #units_out()==1,
    'a clutch left without a witnessed target')
  for _,r in pairs(storage.fed_brood.stock) do
    assert(not r.unit.commandable.parent_group,'a waiting clutch unit left its nest')
  end
  base.book.cards={card(60,200,0)}
  minute(due+11100)
  assert(row().clutch and #units_out()==1,'a clutch went alone once a target was known')
end
print('PASS a clutch is ready once hatched and waits at its nests')

-- R90, moved from the assault: a wave whose card left the base book turns to
-- the freshest card of its sector, else to the base's weakest target, and
-- keeps its units; with no card left it marches the pollution trail.
do
  -- No bank: no clutch takes part.
  reset{cards={card(61,200,0)},credits=0}
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  arrive(g,100)
  local sector=wave.target.sector
  base.book.cards={card(62,205,4,50),card(63,200,10,80),card(64,0,-200,90)}
  assert(contacts.sector(base.book.cards[2].position)==sector)
  assert(cycle.retarget(s,wave,200)=='turned' and wave.target.card.id==63,'the wave did not turn to the freshest card of its sector')
  assert(cycle.retarget(s,wave,210)=='kept','a standing card was replaced')
  -- A card near a lure is not the freshest one of the sector, and the wave
  -- goes to it only when nothing else is left.
  local decoy=card(65,200,12,90)
  decoy.guns=0
  base.book.cards,base.book.lures={decoy,card(64,0,-200,90)},{{position={x=190,y=12},seen=80}}
  assert(cycle.retarget(s,wave,212)=='turned' and wave.target.card.id==64,'the wave turned to a lured card')
  base.book.cards={decoy}
  assert(cycle.retarget(s,wave,214)=='turned' and wave.target.card.id==65,'the last card left was no target')
  assert(cycle.retarget(s,wave,216)=='kept','a wave on its way to its last target turned')
  wave.target,base.book.lures={kind='sector',card=card(61,200,0),sector=sector,goal={x=200,y=0}},nil
  base.book.cards={card(64,0,-200,90)}
  -- The turn goes to the base's first candidate for the wave's own slots
  -- (an outpost keeps first place only against a wave of enough slots).
  local targets=require('campaign.wave_targets')
  local candidates,asked=targets.candidates,nil
  targets.candidates=function(...) asked=select(4,...) return candidates(...) end
  assert(cycle.retarget(s,wave,220)=='turned' and wave.target.card.id==64,'the wave did not turn to the weakest target')
  targets.candidates=candidates
  assert(asked==wave.slots,'the turn chose its target without the wave\'s slots: '..tostring(asked))
  base.book.cards={}
  assert(cycle.retarget(s,wave,230)==nil,'a wave without a card kept a target')
  -- A card the wave found on its own trail march is its own witness.
  wave.target={kind='trail',card=card(68,150,150),sector='nauvis/4,4',goal={x=150,y=150}}
  assert(cycle.retarget(s,wave,240)=='kept' and wave.target.card.id==68,'a trail target was dropped')
  -- At its deadline the holding wave finds its card gone and walks to the
  -- staging point of the new one, keeping its units.
  base.book.cards={card(64,0,-200,90)}
  wave.target={kind='sector',card=card(61,200,0),sector=sector,goal={x=200,y=0}}
  minute(3600)
  assert(wave.phase=='staging' and wave.target.card.id==64 and wave.slots==5,'the holding wave did not turn at its deadline')
  assert(g.command.type==defines.command.go_to_location and g.command.destination.y<0,'the wave did not walk to its new staging point')
  -- A wave whose card goes while it walks turns when it arrives.
  base.book.cards={card(69,200,0)}
  local h=vanilla(5,0,3)
  local walker=gathered(h,4000)
  assert(walker.target.card.id==69)
  base.book.cards={card(64,0,-200,90)}
  arrive(h,4100)
  assert(walker.phase=='staging' and walker.target.card.id==64 and h.command.destination.y<0,
    'the wave did not turn when it arrived')
end
print('PASS a wave whose card goes turns within its sector, else to the weakest target')

-- Outcomes reach the cycle: a wave destroyed or back home.
do
  reset()
  local g=vanilla(5,0,1)
  local wave=gathered(g,0)
  local u=g.members[1]
  waves.entity_died{entity=u,damage_type={name='bullet'},tick=10}
  u.valid=false
  waves.poll(15,{})
  assert(not wave_registry.state().records[wave.id] and waves.status().cycle.outcomes.destroyed==1,'a destroyed wave was not reported')
  -- A released wave walks home and is back.
  local rg=vanilla(5,0,6)
  local reg=gathered(rg,100)
  arrive(rg,200)
  minute(3720)
  assert(reg.phase=='dispatched')
  wave_steps.release(reg,'stale')
  local tick=3900
  while wave_registry.state().records[reg.id] do
    tick=tick+100
    arrive(rg,tick)
  end
  assert(waves.status().cycle.outcomes.done==1,'a wave back home was not reported')
end
print('PASS a destroyed or returned wave reports its outcome to the cycle')

-- A 0.20 save with in-flight assaults: each ends with reason migrated, the
-- card windows they held open close, no credit stays booked or reserved, and
-- their units stay at their nests untouched.
do
  reset()
  local c=card(65,200,0,100)
  c.assault_until=9000
  base.book.cards={c}
  local waiting=units(2,0,3)
  for _,u in ipairs(waiting) do u.commandable.command={type=defines.command.stop,ticks_to_wait=2147480000} end
  storage.fed_assaults={bases={[base.id]={base=base.id,state='gathering',card=65,started=50,claims={waiting[1].unit_number}},
    [base.id+1]={base=base.id+1,state='launched',op=77,size=9}},next_after={},log={},cancelled={}}
  local credits,booked=storage.fed_director.credits,table_size(storage.fed_director.booked)
  cycle.migrate()
  assert(storage.fed_assaults==nil,'the 0.20 assaults stayed')
  assert(storage.fed_cycle.ended.migrated==2,'the in-flight assaults did not end with reason migrated')
  assert(c.assault_until==nil,'a migrated assault kept its card window open')
  assert(storage.fed_director.credits==credits and table_size(storage.fed_director.booked)==booked,'credits moved in migration')
  for _,u in ipairs(waiting) do
    assert(u.commandable.command.ticks_to_wait==2147480000 and not u.commandable.parent_group,'a gathered unit left its nest')
  end
  -- The migrated base starts its cycle with its next adopted wave.
  gathered(vanilla(5,0,5),200)
  assert(bought()==1 and eggs()==7,'the migrated base did not start its cycle')
  cycle.migrate()
  assert(storage.fed_cycle.ended.migrated==2,'migration counted twice')
end
print('PASS 0.20 in-flight assaults end migrated with no stuck credits')

-- The assault start rule is gone: no consider, no R93 card filter, no
-- last_tick / reaim / R84 arithmetic and no 30-second cooldown.
do
  assert(not pcall(require,'campaign.assault'),'campaign.assault still loads')
  local file=assert(io.open('mod/campaign/wave_cycle.lua','r'))
  local source=file:read('*a')
  file:close()
  for _,word in ipairs{'consider','last_tick','reaim','R84','R93','recur','next_after','min_group_gathering_time'} do
    assert(not source:find(word,1,true),'wave_cycle still holds '..word)
  end
  assert(cycle.consider==nil and cycle.recur_ticks==nil)
  -- Ruling T10-I2: the march estimate is gone too.
  assert(cycle.estimate==nil and not source:find('estimate_for',1,true) and not source:find('muster',1,true),'the march estimate stayed')
end
print('PASS the assault start rule, its card arithmetic and its cooldown are gone')

-- Mass (ruling WS-1): a wave below 0.8 of its target size, 9.6 of 12 slots, waits at its
-- base on the prowl, and the next native group of its base leaves with it. A group of that
-- size leaves at once, and so does one whose base is gone.
do
  reset{credits=0}
  f.awaited()
  local g=vanilla(5,0,9)
  local wave=musters(g,0)
  assert(wave.phase=='gathering' and wave.gathers==0,'a wave below the mass does not wait at its base')
  assert(not storage.fed_link.pending['operation:wave:'..wave.id] and not wave.sent and row().owed.buyer==wave.id,'a waiting wave was counted as sent')
  -- It walks to a place beside a nest, rests there for some seconds and goes to the next one, far from the last.
  local last,first=g.position,wave.steps[1].to
  for i=1,4 do
    local c=g.command
    local p=wave.steps[1].to
    assert(c.type==defines.command.go_to_location and c.distraction==defines.distraction.by_enemy,'the wave does not prowl')
    -- The engine ends a walk 8 tiles and the spread of the group before the goal, so the order goes beyond the place.
    local d=c.destination
    assert((d.x-last.x)^2+(d.y-last.y)^2>=(math.sqrt((p.x-last.x)^2+(p.y-last.y)^2)+6)^2,'the walk ends before it began')
    assert((p.x-last.x)^2+(p.y-last.y)^2>=10^2,'the next place is no walk')
    g.position={x=p.x,y=p.y}
    complete(g,120*i)
    c=g.command
    assert(c.type==defines.command.stop and c.ticks_to_wait<=300 and c.distraction==defines.distraction.by_enemy,'it does not rest')
    complete(g,120*i+60)
    last=g.position
  end
  local c=g.command
  assert(wave.phase=='gathering' and c.type==defines.command.go_to_location,'the wait was not renewed')
  -- Where it does not get to the place it tries the next one.
  local before=c.destination
  g.command,game.tick=nil,590
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.fail,tick=590}
  g=wave.group
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==60,'it does not wait a second')
  complete(g,650)
  assert(g.command.type==defines.command.go_to_location and (g.command.destination.x~=before.x or g.command.destination.y~=before.y),'it tries the same place again')
  g.position={x=5,y=0}
  local orders=#g.log
  minute(660)
  assert(#g.log==orders,'the minute gave a waiting wave an order')
  assert(musters(vanilla(5,0,1),670)==nil and wave.phase=='staging' and wave.slots==10 and #g.members==10,'the next group did not leave with the waiting wave')
  assert(wave.hold_from==670 and wave.hold_deadline==4270,'the hold does not count from the tick the wave set out')
  -- It keeps out of the reach of a turret that its base knows.
  reset{credits=0}
  f.awaited()
  local gun={id=90,name='gun-turret',type='ammo-turret',position=first,reach=12,seen=0}
  base.book.defenses={gun}
  g=vanilla(5,0,3)
  musters(g,0)
  local p=wave_registry.state().records[g.unique_id].steps[1].to
  assert(p and (p.x-first.x)^2+(p.y-first.y)^2>=12^2,'a wave on the prowl walks under a gun')
  reset{credits=0}
  f.awaited()
  assert(musters(vanilla(5,0,10),0).phase=='staging','a group of the mass did not leave at once')
  local group=game.map_settings.unit_group
  group.max_unit_group_size=5
  assert(musters(vanilla(5,0,4),10).phase=='staging','the mass is more than the engine lets a group have')
  group.max_unit_group_size=200
  s.bases[base.id]=nil
  local stray=musters(vanilla(5,0,3),20)
  s.bases[base.id]=base
  assert(not stray or stray.phase~='gathering','a wave without a base waits')
end
print('PASS a wave waits at its base for the next group, which leaves with it')

-- It waits for three hold windows at the most, two on Hard and one on Nightmare, then goes as it is, in the minute and in
-- a completion, on every difficulty and whatever the size it would need by then. One
-- that another joined keeps the longer wait.
for _,case in ipairs{'minute','completion','joined','hard','nightmare'} do
  reset{credits=0,difficulty=(case=='hard' or case=='nightmare') and case or nil}
  f.awaited()
  local g=vanilla(5,0,2)
  local wave=musters(g,100)
  local most=case=='nightmare' and 7200 or 10800
  if case=='joined' then
    local other=vanilla(5,0,4)
    assert(musters(other,5000) and not wave_registry.state().records[wave.id],'the smaller wave did not join the larger one')
    g,wave=other,units_out()[1]
    assert(wave.gathers==100 and wave.slots==6 and #units_out()==1,'the wait began anew')
  end
  evolution=.5
  for tick=600,100+most-1,600 do
    complete(g,tick)
    waves.poll(tick+15,{})
    minute(tick+60>100+most-1 and tick or tick+60)
  end
  assert(wave.phase=='gathering',case..': the wave left before its wait was over')
  if case=='completion' then complete(g,100+most) else minute(60*math.ceil((100+most)/60)) end
  assert(wave.phase=='staging' and wave.slots==(case=='joined' and 6 or 2),case..': the wave waits for ever')
  -- In front of the defence nobody is on the way to it: it goes as it arrives.
  arrive(g,game.tick+600)
  assert(wave.phase=='dispatched',case..': the wave waits again in front of the defence')
  evolution=0
end
-- A turn to another target on the way does not begin the hold in front of it anew.
do
  reset{credits=0}
  local g=vanilla(5,0,5)
  local wave=gathered(g,60)
  base.book.cards={card(67,0,-200)}
  arrive(g,2000)
  assert(wave.phase=='staging' and wave.target.card.id==67 and wave.hold_from==60 and wave.hold_deadline==3660,'a turn began the hold anew')
end
print('PASS no wave waits at its base for longer than its hold windows')

-- With fed-night-attacks nobody leaves by day, but for an open hole. The sun goes round in 25,000 ticks and
-- stands at noon at tick 0: it is dark from tick 8,750 to 16,250.
do
  local away_strike=require('campaign.away_strike')
  local DARK=8760
  local function sun(o)
    require('field.breach').state().queue={}
    f.map.dusk,f.map.evening,f.map.morning,f.map.dawn=.25,.45,.55,.75
    f.map.ticks_per_day,f.map.always_day,f.map.freeze_daytime=25000,o.always_day==true,false
    map_rules.change('fed-night-attacks',not o.off)
  end
  local function pass(tick)
    f.map.daytime=tick/25000%1
    for _,b in pairs(s.bases) do for _,c in ipairs(b.book.cards) do c.seen=tick end end
    minute(tick)
  end
  -- The tick at which the clutch of a base leaves alone, ready at tick 60.
  local function leaves(o)
    reset{difficulty=o.level or 'nightmare',evolution=.5,credits=0}
    f.awaited()
    sun(o)
    storage.fed_cycle={bases={[base.id]={clutch={bought=0,ready=o.ready}}},bought=0,alone=0,ended={},outcomes={}}
    local u=f.map.create_entity{name='small-biter',position={x=3,y=0},force=f.enemy}
    storage.fed_brood={scout_jobs={},assault_jobs={},stock={[u.unit_number]={unit=u,origin=home.unit_number,home=home,base=base.id,clutch=true}},
      stock_size=1,local_count={[home.unit_number]=1},born=0,spots={},spent=0,failed=0,lost=0}
    born.wait_at_nest(u)
    for tick=60,o.till or 40000,60 do
      if tick==o.hole then hole(100,tick) end
      if tick==o.joint then row().clutch.leaves=tick+120 end
      if tick==o.now then row().clutch.now=tick end
      pass(tick)
      if #units_out()>0 then return tick end
    end
  end
  local function is(got,want,label) assert(got==want,label..': '..tostring(got)..' instead of '..tostring(want)) end
  is(leaves{off=true},1260,'without the setting')
  is(leaves{},DARK,'a clutch by day')
  is(leaves{always_day=true},1260,'where the sun always shines')
  -- The 36,000 ticks for a native group are over on the second day.
  is(leaves{level='medium',ready=-10000,off=true},26040,'Medium without the setting')
  is(leaves{level='medium',ready=-10000},33780,'Medium')
  is(leaves{hole=3000},3000,'an open hole')
  is(leaves{joint=3000},3120,'a joint strike that has begun')
  -- What was found out the evening before about a way is forgotten.
  leaves{till=600}
  row().clutch.walk=100
  pass(660)
  is(row().clutch.walk,nil,'the way of the last evening')
  is(leaves{now=600,off=true},600,'a clutch told to strike now')
  is(leaves{now=600},DARK,'a clutch told at night that hatched by day')

  -- A native wave of any size waits at its base, and takes the clutch along that is ready meanwhile.
  for _,size in ipairs{3,200} do
    for _,case in ipairs{'dark','hole'} do
      reset{difficulty='nightmare',evolution=.5,credits=0}
      f.awaited()
      sun{}
      f.map.daytime=0
      local g=vanilla(5,0,size)
      local wave=musters(g,30)
      for tick=60,(case=='hole' and 3000 or DARK)-60,60 do
        if tick%600==0 then complete(g,tick) end
        pass(tick)
        assert(wave.phase=='gathering' and not wave.sent,case..': a wave of '..size..' left at '..tick)
      end
      if case=='hole' then hole(100,3000) end
      pass(case=='hole' and 3000 or DARK)
      assert(wave.phase==(case=='hole' and 'breach' or 'staging'),case..': the wave is '..wave.phase)
    end
  end

  -- When it gets dark one wave leaves in a decision, whatever base it is of: each weighs its targets and its way
  -- as it goes. So it is when an admin takes the setting back by day. The nests of earlier cases are gone.
  for i,e in pairs(s.nests) do
    if e.nest~=home then
      bases.remove(s,e.id)
      s.nests[i],s.index[e.id]=nil,nil
    end
  end
  for _,case in ipairs{'dark','off'} do
    local undo,at={},{home}
    for i=1,3 do at[i+1],undo[i]=another_nest(0,-600*i) end
    reset{difficulty='nightmare',evolution=.5,credits=0}
    sun{}
    f.map.daytime=0
    for i,nest in ipairs(at) do
      bases.of(s,nest).book.cards={card(60+i,200,nest.position.y)}
      musters(vanilla(5,nest.position.y,60),30)
    end
    local function waiting()
      local n=0
      for _,wave in ipairs(units_out()) do if wave.phase=='gathering' then n=n+1 end end
      return n
    end
    local from=case=='dark' and DARK or 3000
    for tick=60,from-60,60 do pass(tick) end
    is(waiting(),4,case..': the waves that wait')
    if case=='off' then map_rules.change('fed-night-attacks',false) end
    for i=1,4 do
      pass(from+60*(i-1))
      is(waiting(),4-i,case..': the waves that wait after '..i..' decisions')
    end
    for i=#undo,1,-1 do undo[i]() end
  end

  -- By day a base gathers more than one wave may have: 150 slots, or the units of a group of the game. What does
  -- not fit waits as another wave, also the clutch, and nobody merges beyond that in front of the defence either.
  for _,case in ipairs{'slots','units'} do
    local group,most=game.map_settings.unit_group,case=='slots' and 150 or 90
    if case=='units' then group.max_unit_group_size=90 end
    reset{difficulty='nightmare',evolution=.5,credits=0}
    f.awaited()
    sun{}
    f.map.daytime=0
    local all=0
    local function sizes()
      local list,sum={},0
      for i,wave in ipairs(units_out()) do list[i],sum=wave.slots,sum+wave.slots end
      table.sort(list)
      assert(list[#list]<=most,case..': a wave of '..list[#list]..' slots')
      is(sum,all,case..': the slots of all waves')
      return table.concat(list,' ')
    end
    for i=1,5 do
      all=all+40
      musters(vanilla(5,0,40),100*i)
      pass(100*i+20)
      sizes()
    end
    is(sizes(),case=='slots' and '80 120' or '40 80 80',case..': the waves of the day')
    if case=='slots' then
      -- A clutch of 40 goes with the wave that has the room.
      for size,want in pairs{[20]='80 140',[40]='120 120',[80]='80 120'} do
        reset{difficulty='nightmare',evolution=.5,credits=0}
        all=0
        for i=1,5 do
          all=all+40
          musters(vanilla(5,0,40),100*i)
        end
        storage.fed_cycle={bases={[base.id]={clutch={bought=0}}},bought=0,alone=0,ended={},outcomes={}}
        storage.fed_brood={scout_jobs={},assault_jobs={},stock={},stock_size=size,local_count={[home.unit_number]=size},born=0,spots={},spent=0,failed=0,lost=0}
        for _=1,size do
          local u=f.map.create_entity{name='small-biter',position={x=3,y=0},force=f.enemy}
          storage.fed_brood.stock[u.unit_number]={unit=u,origin=home.unit_number,home=home,base=base.id,clutch=true}
          born.wait_at_nest(u)
        end
        pass(600)
        if size<80 then all=all+size end
        is(sizes(),want,'a clutch of '..size)
        is(row().clutch~=nil,size==80,'a clutch of '..size..' waits at its nests')
        -- Nor does the next group take along what is too much for it.
        if size==80 then
          all=all+75
          musters(vanilla(5,0,75),660)
          is(sizes(),'75 80 120','a group that meets a clutch')
          assert(row().clutch,'the group took the clutch')
        end
      end
    else
      -- In front of the defence.
      for tick=DARK,DARK+300,60 do pass(tick) end
      for _,wave in ipairs(units_out()) do
        assert(wave.phase=='staging','a wave is '..wave.phase)
        arrive(wave.group,DARK+360)
        sizes()
      end
      is(sizes(),'40 80 80','the waves that go')
      group.max_unit_group_size=200
    end
  end

  -- Who is away by day has the time until the evening.
  do
    local nest,remove=another_nest(-300,0)
    s.raids=nil
    reset{difficulty='nightmare',evolution=.5,credits=100}
    sun{}
    storage.fed_cycle={bases={[base.id]={own=true,owed={from=base.anchor,last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    for tick=60,DARK,60 do
      f.map.daytime=tick/25000
      away_strike.note(s,nest,{type='character'},tick)
      away_strike.update(s,tick,budget.wave_rules(storage.fed_director,rules(),tick))
      assert((storage.fed_cycle.struck~=nil)==(tick==DARK),'a blow at '..tick)
    end
    remove()
    s.raids=nil
  end

  -- The clutch that waits fills the stock by day. Each night it leaves, and the bank buys the next one.
  do
    reset{difficulty='nightmare',evolution=.2,credits=0}
    f.awaited()
    settings.global['fed-wave-active'].value=14
    map_rules.accept_change('fed-wave-active')
    sun{}
    storage.fed_cycle={bases={[base.id]={own=true,owed={from=base.anchor,last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    local nights,full={},{}
    for tick=60,66000,60 do
      storage.fed_director.credits=200
      pass(tick)
      local day,hour=math.floor(tick/25000)+1,tick%25000
      if hour<8750 and brood.vacant(rules())==0 then full[day]=true end
      for _,wave in ipairs(units_out()) do
        assert(hour>=8750 and hour<16250,'a wave left by day, at '..tick)
        nights[day]=true
        -- It fights and dies, and its base orders the next one.
        for _,u in pairs(wave.members) do u.valid=false end
        wave_registry.remove(wave)
        row().owed={from=base.anchor,last=0,tick=tick}
      end
    end
    for day=1,3 do assert(full[day] and nights[day],'day '..day..': the stock was full '..tostring(full[day])..', a wave left '..tostring(nights[day])) end
    settings.global['fed-wave-active'].value=180
    map_rules.accept_change('fed-wave-active')
  end
  map_rules.change('fed-night-attacks',false)
end
print('PASS with the setting waves leave in the dark only, or for an open hole')

-- The clutch of the base joins the wave that waits there when it is ready, also the wave
-- that bought it, and the wave leaves with it.
do
  reset()
  f.awaited()
  local g=vanilla(5,0,5)
  local wave=musters(g,0)
  assert(wave.phase=='gathering' and eggs()==7)
  hatch()
  assert(wave.slots==12 and waves.status().cycle.alone==0,
    'the clutch did not join the wave that waits at its base')
  assert(wave.phase=='staging' and #units_out()==1,'the wave did not leave with its clutch')
  -- A wave that carries a clutch and waits on joins a larger one.
  reset{difficulty='hard',evolution=.3,credits=40}
  f.awaited()
  local carrier=musters(vanilla(5,0,1),0)
  hatch()
  assert(carrier.phase=='gathering' and carrier.slots==15)
  local other=vanilla(5,0,16)
  wave=musters(other,game.tick+10)
  assert(wave and carrier.phase=='merged' and wave.slots==31,'the clutch did not go along')
end
print('PASS a clutch leaves with the wave that waits at its base')

-- An open hole in reach ends the wait at once: the call reaches a waiting wave, and a
-- hole that was called out before lets one leave that gathers after it.
for _,case in ipairs{'called','open before','renewal'} do
  reset{credits=0}
  f.awaited()
  local g=vanilla(5,0,3)
  if case=='open before' then hole(100,0) end
  local wave=musters(g,10)
  if case=='called' then
    hole(100,30)
    storage.fed_breaches.queue[1].called=nil
    waves.field(60,rules())
  elseif case=='renewal' then
    hole(100,30)
    complete(g,40)
  end
  assert(wave.phase=='breach' and wave.slots==3,case..': an open hole did not end the wait')
  storage.fed_breaches=nil
end
print('PASS an open hole ends the wait of a wave at its base')

-- A wave whose wait at its base is over waits up to a minute more for its target to go dark, as the base knows it will,
-- but not where a hole opens meanwhile. The walk takes 2,600 ticks.
for _,case in ipairs{{'dark later',14000,11460},{'too long',17200,10800},{'dark when it comes',12000,10800},
  {'nothing known',nil,10800},{'a hole opens',14000,11100,11100},{'nights only',14000,10800,nights=true}} do
  reset{credits=0}
  f.awaited()
  base.book.cards={card(60,200,0)}
  local dark,hole_at=case[2],case[4]
  if dark then
    f.map.ticks_per_day=25000
    base.book.industry={sites={},shifts={{id=1,position={x=200,y=0},day=25000,phases={[3]={seen=0,confirmed=0}}}}}
  end
  local g=vanilla(5,0,3)
  local wave=musters(g,0)
  local tick=0
  while wave.phase=='gathering' and tick<20000 do
    tick=tick+60
    f.map.daytime=dark and (.4375+(tick-dark)/25000)%1 or nil
    if tick==hole_at then hole(100,tick) end
    game.tick=tick
    local paced=budget.wave_rules(storage.fed_director,rules(),tick)
    paced.night_attacks=case.nights or false
    waves.decide(tick,paced)
    waves.field(tick,paced)
  end
  f.map.ticks_per_day,f.map.daytime,base.book.industry,storage.fed_breaches=nil,nil,nil,nil
  assert(tick==case[3],case[1]..': the wave left its base at '..tick)
end
print('PASS a wave at its base waits for its target to go dark')

-- What can happen to a wave while it waits: its base goes, all its members die, the
-- engine deletes its group once or twice or gives it an order of its own, its release
-- falls due, a second wave waits beside it, and the map's rules change.
do
  local g,wave
  local function waits(size,tick)
    g=vanilla(5,0,size or 3)
    wave=musters(g,tick or 0)
    assert(wave.phase=='gathering')
  end
  local function fresh()
    reset{credits=0}
    f.awaited()
  end
  local function deleted(tick)
    for _,u in ipairs(wave.group.members) do u.commandable.parent_group=nil end
    wave.group.valid=false
    waves.poll(tick,{})
  end
  fresh()
  waits()
  s.bases[base.id]=nil
  minute(60)
  s.bases[base.id]=base
  assert(wave.phase~='gathering' and (wave.phase=='released' or wave.group.command),'a wave whose base is gone waits on')
  fresh()
  waits()
  for _,u in ipairs{table.unpack(g.members)} do
    waves.entity_died{entity=u,damage_type={name='bullet'},tick=10}
    u.valid=false
  end
  g.members={}
  waves.poll(15,{})
  assert(#units_out()==0 and waves.status().cycle.outcomes.destroyed==1,'a dead wave waits')
  fresh()
  waits()
  deleted(15)
  assert(wave.phase=='gathering' and wave.group~=g and wave.group.valid and wave.group.command.type==defines.command.go_to_location
    and wave.slots==3,'a wave whose group the engine deleted does not wait on')
  assert(musters(vanilla(5,0,8),30) and #units_out()==1 and units_out()[1].slots==11,'the next group did not take it along')
  -- A group that gathers before the check meets no group: the two join after it.
  fresh()
  waits()
  for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
  g.valid=false
  local late=musters(vanilla(5,0,2),10)
  assert(late and late.phase=='gathering' and late.slots==2,'a group joined one that is gone')
  minute(60)
  assert(wave.phase=='gathering' and late.slots==2,'the minute decided for a wave whose group is gone')
  waves.poll(75,{})
  minute(120)
  assert(#units_out()==1 and units_out()[1].slots==5 and units_out()[1].phase=='gathering','the two did not join after the check')
  -- A group of another base waits at its own.
  fresh()
  waits()
  local far,remove=another_nest(0,600)
  local there=musters(vanilla(0,605,3),10)
  assert(there and there.base==bases.of(s,far).id and there.base~=wave.base and there.phase=='gathering' and there.slots==3 and wave.slots==3,
    'two bases wait together')
  minute(60)
  assert(there.slots==3 and wave.slots==3)
  wave_steps.dissolve(there,'disabled')
  remove()
  fresh()
  waits()
  deleted(15)
  deleted(30)
  assert(wave.phase=='home' and wave.group.command,'a wave whose group was deleted twice waits on')
  -- The engine took the group back and gave it another order: the wave gets its own again.
  fresh()
  waits()
  g.command={type=defines.command.attack_area}
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=20}
  assert(wave.phase=='gathering' and g.command.type==defines.command.go_to_location,'the engine keeps the group of a waiting wave')
  -- A due release ends the wait at the next completion, and no group or clutch joins it.
  fresh()
  waits()
  wave.release_due='bound'
  local other=musters(vanilla(5,0,2),20)
  assert(other and other.phase=='gathering' and other.slots==2,'a group joined a wave that goes home')
  hole(100,30)
  minute(60)
  assert(wave.phase=='gathering','a wave that goes home left for a hole')
  complete(g,600)
  assert(wave.phase=='home')
  storage.fed_breaches=nil
  -- Two that wait at one base, as after a release that was taken back, join in the minute.
  fresh()
  waits()
  wave.release_due='bound'
  local second=vanilla(5,0,4)
  local larger=musters(second,20)
  wave.release_due=nil
  minute(60)
  assert(#units_out()==1 and units_out()[1]==larger and larger.slots==7 and larger.gathers==0 and larger.phase=='gathering'
    and second.command.type==defines.command.go_to_location,'two waves wait at one base')
  -- The budget's pause changes nothing, peaceful mode and a switched-off map unlink the
  -- wave where it stands.
  fresh()
  waits()
  storage.fed_director.grace_until=20000
  minute(60)
  assert(wave.phase=='gathering','the pause ended the wait')
  for tick=600,10800,600 do complete(g,tick) end
  minute(10800)
  assert(wave.phase=='staging','the pause prolonged the wait')
  for _,case in ipairs{'peaceful','disabled'} do
    fresh()
    waits()
    if case=='peaceful' then f.map.peaceful_mode=true else storage.enemy_director.enabled=false end
    map_rules.init()
    local on=waves.switch(map_rules.get())
    f.map.peaceful_mode,storage.enemy_director.enabled=false,true
    map_rules.init()
    assert(not on and #units_out()==0 and not g.valid,case..': a waiting wave stays commanded')
  end
end
print('PASS a waiting wave that loses its base, members or group goes on or ends')

-- In front of the defence a wave waits only for another that is on its way to it.
do
  reset{credits=0}
  f.awaited()
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  local walker=vanilla(5,0,3)
  gathered(walker,10)
  arrive(g,100)
  assert(wave.phase=='holding','the wave did not wait for the one on its way')
  arrive(walker,400)
  assert(wave.phase=='dispatched' and wave.slots==8,'the two did not go on together at once')
  reset{credits=0}
  f.awaited()
  g=vanilla(5,0,5)
  wave=gathered(g,0)
  arrive(g,100)
  assert(wave.phase=='dispatched','a wave for which nobody comes waits in front of the defence')
end
print('PASS in front of the defence a wave waits only for one on its way')

-- The bases without a cycle take turns to look for a target, four in an update, and so do
-- those whose clutch has waited long enough, which wait for none of the former.
do
  reset{difficulty='nightmare',evolution=.5}
  local known,looked=package.loaded['campaign.wave_targets'].known,{}
  package.loaded['campaign.wave_targets'].known=function(_,id) looked[#looked+1]=id end
  local all,ready=s.bases,brood.clutch
  s.bases={}
  for id=1,7 do s.bases[id]={id=id,anchor={x=0,y=0},members={},book={cards={}}} end
  brood.clutch=function() return 1,false end
  local free=brood.free
  brood.free=function() return {{position={x=0,y=0}}} end
  local rows={[2]={clutch={bought=0,ready=0}},[3]={clutch={bought=0,ready=3000}}}
  storage.fed_cycle={bases=rows,bought=0,alone=0,ended={},outcomes={}}
  game.tick=3600
  local function update() looked={} cycle.update(s,3600,rules()) return table.concat(looked,' ') end
  -- Base 3 is still within its wait.
  for _,want in ipairs{'1 4 5 6 2','7 1 4 5 2','6 7 1 4 2'} do
    local got=update()
    assert(got==want,'the bases that looked: '..got)
  end
  for id=1,7 do rows[id]={clutch={bought=0,ready=0}} end
  for _,want in ipairs{'1 2 3 4','1 5 6 7'} do
    local got=update()
    assert(got==want,'the clutches that looked: '..got)
  end
  s.bases,brood.clutch,brood.free,package.loaded['campaign.wave_targets'].known=all,ready,free,known
end
print('PASS bases that look for a target take turns')

-- The cycle never requires the wave layer: waves hands in its services.
do
  local builtin={}
  for name in pairs(package.loaded) do builtin[name]=true end
  for name in pairs(package.loaded) do
    if name:match('^campaign%.') or name:match('^field%.') then package.loaded[name]=nil end
  end
  local real,loading,crossing=require,{},nil
  require=function(name)
    for _,outer in ipairs(loading) do
      if outer=='campaign.wave_cycle' and name=='campaign.waves' then crossing=table.concat(loading,' > ') end
    end
    if package.loaded[name]~=nil then return package.loaded[name] end
    loading[#loading+1]=name
    local module=real(name)
    loading[#loading]=nil
    return module
  end
  require('campaign.wave_cycle')
  require=real
  assert(not crossing,'wave_cycle requires campaign.waves: '..tostring(crossing))
end
print('PASS the cycle requires the wave layer one way')

-- Bases that owe a clutch look for it in turns, four in an update, and none is passed
-- over. One whose clutch is called owes on and takes no turn, and a save goes on with
-- the next ones.
do
  reset{}
  local looked={}
  local get,members,places=bases.get,bases.members,brood.places
  bases.get=function(_,id) return id<=6 and {id=id,anchor={x=0,y=0}} or nil end
  bases.members=function(_,known) looked[#looked+1]=known.id return {} end
  brood.places=function() return {},0 end
  local rows={}
  for id=1,7 do rows[id]={owed={buyer=1,from={x=0,y=0},last=0,tick=0}} end
  storage.fed_cycle={bases=rows,bought=0,alone=0,ended={},outcomes={}}
  local function update() looked={} cycle.update(s,60,rules()) return table.concat(looked,' ') end
  assert(update()=='1 2 3 4','not four bases in an update')
  assert(not rows[7],'a base that left the registry goes on')
  assert(update()=='1 2 5 6','a base in the line is passed over')
  assert(update()=='3 4 5 6','the turns stop')
  rows[3].wave=90
  wave_registry.state().records[90]={clutch={}}
  for _=1,3 do assert(not (' '..update()..' '):find(' 3 '),'a base looks for a clutch while its own is called') end
  wave_registry.state().records[90]=nil
  bases.get,bases.members,brood.places=get,members,places
end
print('PASS bases that owe a clutch take turns')

-- A few animals before a line they cannot beat wait at their base for company, and go all the same after a time: a base
-- sends about as many as if each few went alone.
do
  local function hits(amount)
    return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type='physical'}}}}}}}
  end
  prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 400 end,
    attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}
  local function armed(u)
    u.health,u.prototype.speed=75,.24
    u.prototype.attack_parameters={cooldown=35,damage_modifier=1,range=1,ammo_type={action=hits(15)}}
    u.prototype.resistances={physical={decrease=4,percent=.1}}
    return u
  end
  local create=f.map.create_entity
  f.map.create_entity=function(q) return armed(create(q)) end
  -- What leaves the base in the ticks: the slots of each wave and all animals. Every order is carried out at once, and a
  -- wave that was sent dies in the same minute. every: the base game sends a group of o.size so often.
  local function play(o)
    local wall={}
    for y=-300,300,10 do
      wall[#wall+1]=gun(1000+#wall,150,y)
      wall[#wall+1]=gun(1000+#wall,154,y)
    end
    reset{difficulty=o.level,evolution=o.evolution,credits=o.credits,defenses=wall}
    f.awaited()
    storage.fed_cycle={bases={[base.id]={own=true,owed={from=base.anchor,last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    local sent,animals,longest={},0,0
    for tick=60,o.ticks,60 do
      storage.fed_director.credits=o.credits
      base.book.cards,base.book.unreachable,base.book.fire={card(60,200,0,tick)},nil,{gun={rate=420,tick=tick}}
      if o.every and tick%o.every==60 then
        local g=vanilla(5,0,o.size)
        for _,u in ipairs(g.members) do armed(u) end
        musters(g,tick)
      end
      minute(tick)
      for _,w in ipairs(units_out()) do
        if w.phase=='gathering' then longest=math.max(longest,tick-w.gathers) end
        local c=w.group.valid and w.group.command
        if w.sent then
          sent[#sent+1],animals=w.slots,animals+#w.group.members
          for _,u in ipairs(w.group.members) do u.valid=false end
          w.group.members={}
          wave_registry.remove(w)
        elseif c and c.type~=defines.command.stop then
          if c.type==defines.command.compound then c=c.commands[#c.commands] end
          if c.destination then move(w.group,c.destination) end
          w.group.command=nil
          waves.on_command_completed{unit_number=w.group.unique_id,result=defines.behavior_result.success,tick=tick}
        end
      end
    end
    return table.concat(sent,' '),animals,longest
  end
  -- One nest holds 14 fighters, a quarter is 16.5: two clutches leave together. Alone seven of 14 would.
  local sent,animals,longest=play{level='nightmare',evolution=.45,credits=400,ticks=36000}
  assert(animals>=84 and animals<=112 and not (' '..sent):find(' 14'),'a base with a full nest sent '..animals..': '..sent)
  assert(longest<=10800,'a clutch waited '..longest)
  -- The places in the stock are those of the living again.
  local living,placed=0,0
  brood.update(36060,rules(),home)
  for _,r in pairs(storage.fed_brood.stock) do living=living+(r.placeless and 0 or 1) end
  for _,n in pairs(storage.fed_brood.local_count) do placed=placed+n end
  assert(storage.fed_brood.stock_size==living and placed==living,'the stock counts '..storage.fed_brood.stock_size..' and '..placed..' of '..living)
  -- Rare groups of three on Easy, a quarter is 3.8.
  sent,animals,longest=play{level='easy',evolution=.3,credits=0,ticks=36000,every=6000,size=3}
  assert(sent=='6 6 6' and longest<=18000,'groups of three: '..sent..', the longest wait '..longest)
  -- Nobody comes: it goes after five minutes in all, three on Nightmare.
  for level,wait in pairs{easy=18000,hard=18000,nightmare=10800} do
    sent,animals,longest=play{level=level,evolution=.3,credits=0,ticks=wait+9000,every=1e9,size=3}
    assert(sent=='3' and longest==wait-60,level..': '..sent..' after '..longest)
  end
  -- One whose base falls meanwhile has no place to wait at: it goes.
  reset{difficulty='nightmare',evolution=.3,credits=0}
  local wave=musters(vanilla(5,0,3),0)
  assert(wave.phase=='gathering')
  -- It has seen a turret itself.
  require('campaign.wave_notes').of(wave).defenses={gun(5000,150,0)}
  s.bases[base.id]=nil
  minute(60)
  s.bases[base.id]=base
  assert(wave.sent and wave.group.valid,'a few animals without a base are '..wave.phase)
  f.map.create_entity=create
end
print('PASS a few animals wait for company, and not for ever')
