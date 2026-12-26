-- What adapted animals resist (campaign/resistance) and who gets it (campaign/adaptation) in the real engine, beside a
-- mod with a damage type and a turret of its own (data.lua).
--
--   hits      a marked animal loses to every hit what an animal loses whose prototype resists as much, of every size,
--             also to one that would kill it. It dies once, as itself. The manual action on a turret's list of targets
--             knows the Nightmare tier
--   hits-space-age  the same with Space Age
--   fight     a herd of marked animals and one of such prototypes under the same turrets
--   marks     a wave of hurt and whole animals sets out: its members resist while it walks and are who they were
--   left, gone  a save with animals that resist the damage of the other mod, and a wave that waits for its plan. That mod is
--             removed: the save loads and plays on, the mark is gone, and the base forgot that damage
--   shut-in   a scout inside a ring of walls gets a walk: it bites its way out and comes to the place
--   written, loaded  a save of 0.40 with its special units on: in the stock, in a wave that walks, as eggs of a clutch, with
--             the memory of its mixes. After the load each is the vanilla unit of its size, the wave goes on, the clutch
--             hatches, and the base knows what it knew
--   kept, renamed  a save of 0.41, where an adapted animal was a kind of its own: a wave that is out, animals at a nest and
--             turrets that aim at all those kinds. After the load each is the plain animal, the wave resists again, and the
--             turrets aim at each animal once
--
-- Every variant logs its measured values as ADAPTATION <variant> <json> and passes only when every
-- expectation held.
local NAME='adaptation'
local units=require('campaign.brood_units')
local turret_priorities=require('compat.turret_priorities')
-- The packages of 0.40 and 0.41 write a save with this scene.
local _,resistance=pcall(require,'campaign.resistance')
local _,adaptation=pcall(require,'campaign.adaptation')
local _,trials=pcall(require,'campaign.brood_trials')
local checkpoint=require('enemy-director-qa-phase')
local engagements=require('field.engagements')
local bases=require('field.bases')
local nest_registry=require('field.nest_registry')
local wave_registry=require('campaign.wave_registry')
local deaths=require('campaign.death_memory')

local O={x=0,y=0}
local variants={}

local function expect(q,condition,message)
  if not condition then q.failures[#q.failures+1]=message end
  return condition
end

local function finish(q)
  q.done=true
  q.m.failures=q.failures
  log('ADAPTATION '..q.variant..' '..helpers.table_to_json(q.m))
  if #q.failures>0 then error(NAME..' '..q.variant..': '..table.concat(q.failures,'; ')) end
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

-- Open grass around the middle, without animals and their nests.
local function clear()
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks(O,8)
  s.force_generate_chunk_requests()
  local tiles={}
  for x=-220,220 do for y=-60,60 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  s.set_tiles(tiles)
  for _,e in ipairs(s.find_entities_filtered{area={{-220,-60},{220,60}}}) do if e.valid and e.type~='character' then e.destroy() end end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  game.map_settings.enemy_expansion.enabled=false
  return s
end

-- hits ----------------------------------------------------------------------

-- An animal of the table of data.lua, marked, and the one whose prototype resists as much.
local function couple(s,row,x,y)
  local plain=s.create_entity{name=row[1],position={x,y},force='enemy'}
  resistance.mark(plain,row[2],row[3])
  local twin=s.create_entity{name=('qa-twin-'..row[1]..'-'..row[2]..'-'..row[3]):gsub('%+','-'),position={x+6,y},force='enemy'}
  return plain,twin
end

local HITS={physical={.5,5,8,11,24,60},laser={3,20,50},fire={.1,1.5,7},explosion={40,200}}
local function kills()
  return game.forces.player.get_kill_count_statistics(game.surfaces.nauvis).get_input_count('big-biter')
end
variants.hits={}
function variants.hits.setup(q)
  local s=clear()
  local types=prototypes.mod_data['fed-damage-types'].data
  q.m.types,q.m.usual=types.kinds,types.hits
  expect(q,#types.kinds==(script.active_mods['space-age'] and 7 or 6) and types.hits['qa-plasma']==12,'the damage types')
  local rows,worst,hits=prototypes.mod_data['qa-twins'].data.rows,0,0
  for _,row in ipairs(rows) do
    local plain,twin=couple(s,row,0,0)
    for kind,amounts in pairs(HITS) do
      for _,amount in ipairs(amounts) do
        plain.health,twin.health=plain.max_health,twin.max_health
        -- What the mark knows of the health is what it had after the last hit, not what this scene gave it.
        resistance.mark(plain,row[2],row[3])
        plain.damage(amount,'player',kind)
        twin.damage(amount,'player',kind)
        if expect(q,plain.valid==twin.valid,row[1]..' '..row[2]..' '..row[3]..': one of the two died of '..amount..' '..kind) and plain.valid then
          worst,hits=math.max(worst,math.abs(plain.health-twin.health)),hits+1
        else
          if plain.valid then plain.destroy() end
          if twin.valid then twin.destroy() end
          plain,twin=couple(s,row,0,0)
        end
      end
    end
    plain.destroy() twin.destroy()
  end
  q.m.hits,q.m.worst=hits,worst
  expect(q,hits>300 and worst<.01,'a marked animal lost '..worst..' more or less than its twin')
  -- One after another until it dies, by the health the mark keeps.
  q.had=kills()
  local big=s.create_entity{name='big-biter',position={0,0},force='enemy'}
  resistance.mark(big,'laser',90)
  local number=big.unit_number
  local shots=0
  while big.valid and shots<20 do big.damage(1000,'player','laser') shots=shots+1 end
  q.m.shots=shots
  expect(q,shots==4,'375 of health held '..shots..' hits of 1000 at 90 percent')
  expect(q,not storage.fed_adaptation.marks[number],'the mark of a dead animal stays')
  -- The manual action on a turret whose list names every plain size.
  local gun=s.create_entity{name='gun-turret',position={20,0},force='player'}
  local PLAIN={'small-biter','medium-biter','big-biter','behemoth-biter','small-spitter','medium-spitter','big-spitter','behemoth-spitter'}
  for i,name in ipairs(PLAIN) do gun.set_priority_target(i,name) end
  q.m.priorities=turret_priorities.apply(gun)
  expect(q,#gun.priority_targets==#PLAIN+2,'the turret lists '..#gun.priority_targets)
  gun.destroy()
end
-- The statistics follow with the next tick.
function variants.hits.update(q)
  q.m.kills=kills()-q.had
  expect(q,q.m.kills==1,q.m.kills..' kills of one animal')
  finish(q)
end

variants['hits-space-age']=variants.hits

-- fight ---------------------------------------------------------------------

-- Two pens with the same turrets, one with marked animals and one with their twins. They stand and are shot.
variants.fight={}
local HERD=12
function variants.fight.setup(q)
  local s=clear()
  q.pens={}
  for i,x in ipairs{-120,120} do
    local pen={x=x,animals={},health=0}
    for _,row in ipairs(prototypes.mod_data['qa-twins'].data.rows) do
      if row[1]=='behemoth-biter' and row[2]~='all' or row[1]=='fed-biter-5' and row[2]=='all' then
        for n=1,HERD do
          local plain,twin=couple(s,row,x-10+n,#pen.animals/HERD*2-4)
          local mine,other=plain,twin
          if i==2 then mine,other=twin,plain end
          other.destroy()
          mine.teleport{x-10+n,#pen.animals/HERD*2-4}
          mine.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none,ticks_to_wait=36000}
          pen.animals[#pen.animals+1]=mine
          pen.health=pen.health+mine.health
        end
      end
    end
    for _,y in ipairs{-14,14} do
      for dx=-8,8,4 do
        local gun=s.create_entity{name='gun-turret',position={x+dx,y},force='player'}
        gun.insert{name='uranium-rounds-magazine',count=100}
        gun.destructible=false
      end
      local flames=s.create_entity{name='flamethrower-turret',position={x,y*1.4},force='player'}
      flames.insert_fluid{name='light-oil',amount=100}
      flames.destructible=false
    end
    q.pens[i]=pen
  end
end
function variants.fight.update(q,tick)
  local left={}
  for i,pen in ipairs(q.pens) do
    left[i]=0
    for _,animal in ipairs(pen.animals) do if animal.valid then left[i]=left[i]+animal.health/pen.health end end
  end
  q.m['after '..(tick-q.start)]=(tick-q.start)%300==0 and left or nil
  if left[2]>.5 and tick-q.start<6000 then return end
  q.m.left=left
  expect(q,left[2]<=.5,'the turrets hardly hurt anybody')
  -- Shots spread, so the two herds do not lose the same to a hair.
  expect(q,math.abs(left[1]-left[2])<.08,'of the marked herd '..left[1]..' is left, of the other '..left[2])
  finish(q)
end

-- marks ---------------------------------------------------------------------

-- So many waves of the largest size fell to the type of damage.
local function lose(combat,id,kind,waves)
  deaths.record(combat,id,'nauvis/5,0',kind,200*waves,game.tick)
  for _=1,waves do deaths.learn(combat,id,{[kind]=200},0) end
end

variants.marks={}
-- The scene is about the marks: its base has every step at once.
for percent in pairs(adaptation.climb or {}) do adaptation.climb[percent]=0 end
local GOAL={x=180,y=0}
-- A wave of 60 sets out for a target where so many waves fell to each type of damage. Returns the wave and its base.
local function set_out(q,fell)
  local s=clear()
  local nest=s.create_entity{name='biter-spawner',position={-200,0},force='enemy'}
  local combat=engagements.state()
  nest_registry.remember(combat,nest,game.tick)
  local base=assert(bases.of(combat,nest),'the nest has no base')
  local group=s.create_unit_group{position={-180,0},force='enemy'}
  q.names={'small-biter','big-biter','behemoth-spitter','fed-biter-5','medium-spitter'}
  storage.fed_brood=storage.fed_brood or {scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots={},spent=0,failed=0,lost=0}
  for i=0,59 do
    local u=s.create_entity{name=q.names[i%5+1],position={-180+i%10,-3+math.floor(i/10)},force='enemy'}
    if i%2==0 then u.health=u.max_health*0.4 end
    if i<5 then
      storage.fed_brood.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest,base=base.id}
      storage.fed_brood.stock_size=storage.fed_brood.stock_size+1
      -- The brood notes the animals of each nest anew at its next look.
      storage.fed_brood.herds=nil
      storage.fed_brood.local_count[nest.unit_number]=i+1
    end
    group.add_member(u)
  end
  local wave=wave_registry.register(group,base.id,game.tick)
  wave.phase,wave.steps,wave.sent='dispatched',{{type='go_to',destination=GOAL,radius=4,distraction='none'}},true
  wave.command_point=GOAL
  group.set_command{type=defines.command.go_to_location,destination=GOAL,radius=4,distraction=defines.distraction.none}
  wave.issued=defines.command.go_to_location
  for kind,waves in pairs(fell) do lose(combat,base.id,kind,waves) end
  game.forces.enemy.set_evolution_factor(0.99,s)
  for _,recipe in pairs{'gun-turret','firearm-magazine','laser-turret','flamethrower-turret'} do game.forces.player.recipes[recipe].enabled=true end
  game.forces.player.enable_all_recipes()
  q.wave,q.group,q.id,q.slots,q.from=wave.id,group,group.unique_id,wave.slots,group.position
  q.m.plan=adaptation.plan(combat,base,'nauvis/5,0',game.tick)
  return wave,base
end
function variants.marks.setup(q)
  local wave=set_out(q,{physical=4,laser=4})
  local profiler=helpers.create_profiler()
  adaptation.leaves(wave,'nauvis/5,0',game.tick)
  profiler.stop()
  log{'','ADAPTATION-TIME leaves ',profiler}
end
-- The members of the wave that resist, by name, set and step, and how many those are.
local function resisting(q,wave)
  local names,n={},0
  for _,u in ipairs(q.group.members) do
    local mark=resistance.of(u)
    local text=u.name..(mark and ' '..mark.against..' '..mark.step or '')
    names[text]=(names[text] or 0)+1
    if mark then n=n+1 end
    expect(q,wave.members[u.unit_number]==u,u.name..' is not tracked')
  end
  return names,n
end
function variants.marks.update(q,tick)
  local wave=storage.fed_waves.records[q.wave]
  if not expect(q,wave and q.group.valid,'the wave or its group is gone') then return finish(q) end
  if adaptation.status().waiting>0 and tick-q.start<600 then return end
  if not q.ready then
    q.ready,q.m.hurt=tick,0
    for _,u in ipairs(q.group.members) do if u.get_health_ratio()<0.6 then q.m.hurt=q.m.hurt+1 end end
  end
  if tick-q.ready<400 then return end
  local names,marked=resisting(q,wave)
  q.m.names,q.m.marked,q.m.members,q.m.ticks=names,marked,#q.group.members,q.ready-q.start
  q.m.moved=q.group.position.x-q.from.x
  q.m.status=adaptation.status()
  expect(q,#q.group.members==60 and table_size(wave.members)==60 and wave.slots==q.slots,'the wave has '..#q.group.members..' members and '..wave.slots..' slots')
  expect(q,marked==60,marked..' of 60 resist')
  expect(q,q.m.hurt==30,q.m.hurt..' of 30 are hurt')
  expect(q,q.group.unique_id==q.id and q.group.command and q.group.command.type==defines.command.go_to_location,'the group lost its order')
  expect(q,q.m.moved>10,'the group came on '..q.m.moved..' tiles')
  expect(q,names['small-biter laser+physical 50']==12 and names['big-biter laser+physical 80']==12,'the steps are wrong')
  finish(q)
end

-- left, gone ----------------------------------------------------------------

variants.left={}
function variants.left.setup(q)
  local wave,base=set_out(q,{['qa-plasma']=8})
  q.base=base.id
  lose(storage.fed_combat,base.id,'physical',4)
  adaptation.leaves(wave,'nauvis/5,0',game.tick)
end
function variants.left.update(q)
  local wave=storage.fed_waves.records[q.wave]
  if adaptation.status().waiting>0 then return end
  local names=resisting(q,wave)
  expect(q,names['big-biter physical+qa-plasma 80']==12,'nobody resists the damage of the other mod')
  local alone=q.group.members[1]
  resistance.mark(alone,'qa-plasma',90)
  adaptation.leaves(wave,'nauvis/5,0',game.tick)
  storage.qa_left={wave=q.wave,base=q.base,alone=alone.unit_number,other=q.group.members[2].unit_number}
  if checkpoint~='left' then return finish(q) end
  q.done=true
  game.server_save('qa-left')
end

variants.gone={}
function variants.gone.setup(q)
  local left=assert(storage.qa_left,'the save holds nothing')
  expect(q,not prototypes.damage['qa-plasma'],'the other mod is still there')
  local marks=storage.fed_adaptation.marks
  expect(q,not marks[left.alone] and marks[left.other],'the marks against a damage nobody knows')
  local known=deaths.lessons(storage.fed_combat.bases[left.base].book)
  q.m.known=known
  expect(q,not known['qa-plasma'] and known.physical==4,'the lessons of the base')
end
function variants.gone.update(q,tick)
  if tick-q.start<120 then return end
  local wave=storage.fed_waves.records[storage.qa_left.wave]
  local n=0
  for _,u in pairs(wave and wave.members or {}) do if u.valid then n=n+1 end end
  q.m.members=n
  expect(q,n==60,'the wave of the save has '..n..' members')
  expect(q,adaptation.status().waiting==0,adaptation.status().waiting..' still wait')
  finish(q)
end

-- shut in -------------------------------------------------------------------

variants['shut-in']={limit=12000}
variants['shut-in'].setup=function(q)
  local s=clear()
  q.rows={}
  for i,name in ipairs{'fed-scout-biter-1','fed-scout-biter-2','fed-scout-biter-4'} do
    local y=-30+i*15
    local u=s.create_entity{name=name,position={-60,y},force='enemy'}
    for dx=-3,3 do for dy=-3,3 do
      if math.abs(dx)==3 or math.abs(dy)==3 then s.create_entity{name='stone-wall',position={-60+dx,y+dy},force='player'} end
    end end
    local group=s.create_unit_group{position=u.position,force='enemy'}
    group.add_member(u)
    group.set_command{type=defines.command.go_to_location,destination={0,y},radius=2,distraction=defines.distraction.none}
    q.rows[i]={unit=u,group=group,name=name}
  end
  q.walls=s.count_entities_filtered{name='stone-wall'}
end
variants['shut-in'].update=function(q,tick)
  local out=0
  for _,row in ipairs(q.rows) do
    if row.unit.valid and row.unit.position.x>-20 then row.at=row.at or tick-q.start end
    if row.at then out=out+1 end
  end
  if out<#q.rows and tick-q.start<12000 then return end
  local s=game.surfaces.nauvis
  for _,row in ipairs(q.rows) do
    q.m[row.name]={at=row.at,x=row.unit.valid and row.unit.position.x,command=row.group.valid and row.group.command~=nil,state=row.group.valid and row.group.state}
  end
  q.m.walls=q.walls-s.count_entities_filtered{name='stone-wall'}
  expect(q,out==#q.rows,out..' scouts came out')
  finish(q)
end

-- written, loaded -----------------------------------------------------------

local EGGS={'fed-tank-biter-2','fed-artillery-spitter-3','fed-ceramic-biter-4','fed-spitter-5'}
-- What becomes of each special unit.
local HEIRS={['fed-tank-biter-3']='big-biter',['fed-artillery-spitter-4']='behemoth-spitter',['fed-swarm-biter-1']='small-biter',
  ['fed-mirror-biter-5']='fed-biter-5',['fed-runner-biter-2']='medium-biter',['fed-spitter-5']='fed-spitter-5',
  ['fed-tank-biter-2']='medium-biter',['fed-artillery-spitter-3']='big-spitter',['fed-ceramic-biter-4']='behemoth-biter'}

variants.written={}
function variants.written.setup(q)
  local s=clear()
  game.forces.player.enable_all_recipes()
  game.forces.enemy.set_evolution_factor(0.99,s)
  local nest=s.create_entity{name='biter-spawner',position={-200,0},force='enemy'}
  local combat=engagements.state()
  nest_registry.remember(combat,nest,game.tick)
  local base=assert(bases.of(combat,nest),'the nest has no base')
  base.book.defenses[1]={id=1,name='gun-turret',type='ammo-turret',position={x=900,y=900},reach=18,seen=game.tick}
  deaths.record(combat,base.id,'nauvis/5,0','physical',40,game.tick)
  trials.record(base.id,'nauvis/5,0','siege-line','failure',game.tick)
  local kept={}
  local brood=storage.fed_brood
  for i,name in ipairs{'fed-tank-biter-3','fed-artillery-spitter-4','fed-swarm-biter-1','fed-mirror-biter-5'} do
    local u=s.create_entity{name=name,position={-190+i,8},force='enemy'}
    brood.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest,base=base.id}
    brood.stock_size,brood.local_count[nest.unit_number]=brood.stock_size+1,(brood.local_count[nest.unit_number] or 0)+1
    units.wait_at_nest(u)
    kept[i]={unit=u,number=u.unit_number,old=name,stocked=true}
  end
  local group=s.create_unit_group{position={-150,0},force='enemy'}
  for i=1,12 do
    local name=i%4==0 and 'fed-spitter-5' or 'fed-runner-biter-2'
    local u=s.create_entity{name=name,position={-150+i%4,i},force='enemy'}
    group.add_member(u)
    kept[#kept+1]={unit=u,number=u.unit_number,old=name}
  end
  local wave=wave_registry.register(group,base.id,game.tick)
  wave.phase,wave.sent,wave.mix,wave.mix_front='dispatched',true,'siege-line','nauvis/5,0'
  wave.steps={{type='go_to',destination=GOAL,radius=4,distraction='none'}}
  wave.command_point,wave.issued=GOAL,defines.command.go_to_location
  group.set_command{type=defines.command.go_to_location,destination=GOAL,radius=4,distraction=defines.distraction.none}
  storage.fed_cycle=storage.fed_cycle or {bases={},bought=0,alone=0,ended={},outcomes={}}
  storage.fed_cycle.bases[base.id]={clutch={preset='siege-line',front='nauvis/5,0',bought=game.tick},owed=nil}
  brood.assault_jobs[nest.unit_number]={nest=nest,units=EGGS,prices={4,5,8,6},remaining=4,due=game.tick+600,expires=game.tick+9000,assault=base.id}
  storage.qa_kept={units=kept,nest=nest,base=base.id,wave=wave.id,generation=storage.fed_generation}
  if checkpoint~='written' then return finish(q) end
  q.done=true
  game.server_save('qa-written')
end

variants.loaded={}
function variants.loaded.setup(q)
  local kept=assert(storage.qa_kept,'the save holds nothing')
  local combat=storage.fed_combat
  for _,row in ipairs(kept.units) do
    expect(q,row.unit.valid and row.unit.name==HEIRS[row.old] and row.unit.unit_number==row.number,row.old..' is '..(row.unit.valid and row.unit.name or 'gone'))
    local record=storage.fed_brood.stock[row.number]
    expect(q,not row.stocked or record and record.unit==row.unit,row.old..' left the stock')
  end
  local job=storage.fed_brood.assault_jobs[kept.nest.unit_number]
  for i,name in ipairs(EGGS) do expect(q,job and job.units[i]==HEIRS[name],'the egg of '..name..' is '..tostring(job and job.units[i])) end
  expect(q,storage.fed_brood_trials==nil,'the memory of the mixes stayed')
  local book=combat.bases[kept.base].book
  expect(q,#book.defenses==1 and storage.fed_generation==kept.generation,'the base forgot what it knew')
  expect(q,book.deaths['nauvis/5,0'].count>39 and not adaptation.plan(combat,combat.bases[kept.base],'nauvis/5,0',game.tick),'the dead of the save')
  local wave=storage.fed_waves.records[kept.wave]
  expect(q,wave and wave.group.valid and table_size(wave.members)==12,'the wave of the save is gone')
  q.from=wave and wave.group.valid and wave.group.position.x
  -- What it loses from now on teaches the base.
  lose(combat,kept.base,'physical',8)
end
function variants.loaded.update(q,tick)
  if tick-q.start<900 then return end
  local kept,hatched=storage.qa_kept,{}
  local wave=storage.fed_waves.records[kept.wave]
  q.m.moved=wave and wave.group.valid and wave.group.position.x-q.from
  expect(q,q.m.moved and q.m.moved>20,'the wave of the save does not go on')
  for _,record in pairs(storage.fed_brood.stock) do
    if record.unit.valid and resistance.of(record.unit) then hatched[#hatched+1]=record.unit.name end
  end
  for _,other in pairs(storage.fed_waves.records) do
    for _,u in pairs(other.members) do if u.valid and resistance.of(u) then hatched[#hatched+1]=u.name end end
  end
  q.m.hatched,q.m.status=hatched,adaptation.status()
  expect(q,#hatched>=4,#hatched..' of 4 eggs hatched adapted')
  finish(q)
end

-- kept, renamed ---------------------------------------------------------------

-- Every plain size, and one entry of the player's own in the middle.
local AIMS={'small-biter','medium-biter','small-worm-turret','big-biter','behemoth-biter','behemoth-spitter'}
local function aims(gun)
  local list={}
  for i,p in ipairs(gun.priority_targets) do list[i]=p.name end
  return list
end
variants.kept={}
function variants.kept.setup(q)
  local wave=set_out(q,{physical=4,laser=4})
  local s=game.surfaces.nauvis
  local list=s.create_entity{name='gun-turret',position={0,50},force='player'}
  for i,name in ipairs(AIMS) do list.set_priority_target(i,name) end
  turret_priorities.apply(list)
  local empty=s.create_entity{name='gun-turret',position={6,50},force='player'}
  local fallen=s.create_entity{name='entity-ghost',inner_name='gun-turret',position={12,50},force='player'}
  for i=1,#list.priority_targets do fallen.set_priority_target(i,list.get_priority_target(i)) end
  q.guns,q.listed={list,empty,fallen},#fallen.priority_targets
  -- One of each kind that resists the acid of the other mod, but for those that resist its own damage as well: no list
  -- can name them.
  q.acid={}
  for name,p in pairs(prototypes.get_entity_filtered{{filter='type',type='unit'}}) do
    if name:find('^fed%-adapted%-big%-biter%-') and name:find('acid',1,true) and not name:find('plasma',1,true) then
      q.acid[#q.acid+1]=s.create_entity{name=name,position={-150+3*#q.acid,40},force='enemy'}
    end
  end
  adaptation.leaves(wave,'nauvis/5,0',game.tick)
end
function variants.kept.update(q)
  if adaptation.status().waiting>0 then return end
  local adapted,numbers={},{}
  for _,u in ipairs(q.group.members) do
    if u.name:find('^fed%-adapted%-') then adapted[#adapted+1]=u.name end
    numbers[#numbers+1]=u.unit_number
  end
  expect(q,#q.acid>=12,#q.acid..' kinds resist acid')
  expect(q,#adapted==60 and q.listed>200,#adapted..' animals and '..q.listed..' entries of the kinds of 0.41')
  storage.qa_renamed={wave=q.wave,group=q.group,numbers=numbers,guns=q.guns,slots=q.slots,names=q.names,acid=q.acid}
  if checkpoint~='kept' then return finish(q) end
  q.done=true
  game.server_save('qa-kept')
end

variants.renamed={}
function variants.renamed.setup(q)
  local kept=assert(storage.qa_renamed,'the save holds nothing')
  q.group,q.from=kept.group,kept.group.valid and kept.group.position
  local wave=storage.fed_waves.records[kept.wave]
  if not expect(q,wave and kept.group.valid,'the wave of the save is gone') then return finish(q) end
  local known={}
  for _,name in ipairs(kept.names) do known[name]=true end
  local plain=0
  for _,number in ipairs(kept.numbers) do
    local u=wave.members[number]
    if u and u.valid and known[u.name] then plain=plain+1 end
  end
  expect(q,plain==60 and #kept.group.members==60 and wave.slots==kept.slots,plain..' of 60 are the plain animals they came from')
  q.m.aims=aims(kept.guns[1])
  expect(q,table.concat(q.m.aims,' ')==table.concat(AIMS,' ')..' fed-biter-5 fed-spitter-5','the turret aims at '..table.concat(q.m.aims,' '))
  expect(q,table.concat(aims(kept.guns[3]),' ')==table.concat(q.m.aims,' '),'the ghost of a turret aims at '..#kept.guns[3].priority_targets)
  local alive=0
  for _,u in ipairs(kept.acid) do if u.valid and u.name=='big-biter' then alive=alive+1 end end
  q.m.acid=alive
  expect(q,alive==#kept.acid,alive..' of '..#kept.acid..' that resisted acid are left')
  expect(q,#kept.guns[2].priority_targets==0,'the turret without a list has one')
  expect(q,not storage.fed_adaptation.queue,'the queue of 0.41 stays')
end
function variants.renamed.update(q,tick)
  if tick-q.start<400 then return end
  local wave=storage.fed_waves.records[storage.qa_renamed.wave]
  if not expect(q,wave and q.group.valid,'the wave of the save ended') then return finish(q) end
  local names,marked=resisting(q,wave)
  q.m.names,q.m.moved=names,q.group.position.x-q.from.x
  expect(q,marked==60 and names['small-biter laser+physical 50']==12 and names['big-biter laser+physical 80']==12,marked..' of 60 resist')
  expect(q,q.m.moved>10,'the group came on '..q.m.moved..' tiles')
  finish(q)
end

script.on_nth_tick(1,function(event)
  local name=script.test_arg or checkpoint
  if not name or event.tick<60 then return end
  local row=assert(variants[name],NAME..': unknown variant '..tostring(name))
  local q=storage.qa_adaptation
  if q and q.variant~=name then q=nil end
  if not q then
    q={variant=name,start=event.tick,m={},failures={}}
    storage.qa_adaptation=q
    return row.setup(q)
  end
  if not q.done then row.update(q,event.tick) end
end)
