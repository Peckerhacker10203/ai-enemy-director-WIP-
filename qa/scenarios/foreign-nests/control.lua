-- Nests and animals of another mod (data.lua, other.lua) in the real engine (compat/enemy_families, compat/species).
--
--   life     nests of the game that the other mod exchanges as they are built, so that the Director hears of an entity that is gone.
--            They are one base. Scouts and a clutch hatch there, of their own animals but for the giant, a wave with foreign
--            animals goes for a walled factory and razes its target past a turret of the enemy, a member that the other
--            mod sends off comes back, and the nest answers a car
--   ruins    a third force without players, as mods have for ruins: solar panels and an armed turret between the nests and the
--            factory, and a closed wall around the factory. Scouts pass them. No ruin becomes a target and none counts as land,
--            the turret is known as a danger once it fired, and a wave tears the wall down and razes the player's machine
--   exploding  a wave with animals that blow themselves up goes for a walled factory with eight guns: those walk ahead alone, the
--            others come after them, and the wave gets in
--   vanilla, added  a save with a base of the game's nests that knows something. The other mod joins and exchanges them
--            all: the base stands on the new nests and knows it still, but for a ruin that a save before 0.43 took for a target
--   eggs, removed  a save with a base of foreign nests beside one of the game, a clutch with eggs of both, and animals
--            under way. The other mod leaves: the eggs of its animals are paid back, the others hatch, the game goes on
--
-- Every variant logs what it measured as FOREIGN <variant> <json> and passes only when every expectation held.
local NAME='foreign-nests'
local units=require('campaign.brood_units')
local families=require('compat.enemy_families')
local budget=require('campaign.wave_budget')
local map_rules=require('campaign.map_rules')
local engagements=require('field.engagements')
local waves=require('campaign.waves')
local adoption=require('campaign.wave_adoption')
local roster=require('campaign.wave_roster')
local bases=require('field.bases')
local wave_registry=require('campaign.wave_registry')
local ordered=require('field.ordered')
local checkpoint=require('enemy-director-qa-phase')

local O={x=2000,y=2000}
local variants={}
local function at(x,y) return {x=O.x+x,y=O.y+y} end
local function build(name,p,force)
  return (assert(game.surfaces.nauvis.create_entity{name=name,position=p,force=force or 'player'},'could not place '..name))
end

local function expect(q,condition,message)
  if not condition then q.failures[#q.failures+1]=message end
  return condition
end
local function finish(q)
  q.done=true
  q.m.failures=q.failures
  log('FOREIGN '..q.variant..' '..helpers.table_to_json(q.m))
  if #q.failures>0 then error(NAME..' '..q.variant..': '..table.concat(q.failures,'; ')) end
  if checkpoint and variants[q.variant].saves then return game.server_save('qa-'..checkpoint) end
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

-- Open grass from the nests in the west to the factory in the east, without animals and nests.
local function prepare(evolution)
  local s=game.surfaces.nauvis
  for x=-96,320,32 do for y=-96,96,32 do s.request_to_generate_chunks(at(x,y),0) end end
  s.force_generate_chunk_requests()
  local area={at(-96,-96),at(320,96)}
  local tiles={}
  for x=-96,319 do for y=-96,95 do tiles[#tiles+1]={name='grass-1',position=at(x,y)} end end
  s.set_tiles(tiles)
  for _,e in ipairs(s.find_entities_filtered{area=area}) do if e.valid and e.type~='character' then e.destroy() end end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do if e.valid then e.destroy() end end
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.map_settings.unit_group.min_group_gathering_time=1200
  game.map_settings.unit_group.max_group_gathering_time=1800
  game.forces.enemy.set_evolution_factor(evolution,s)
  return s
end

-- Nests of the game, or what the other mod makes of them before anybody else hears of them.
local function nests_at(places)
  for i,p in ipairs(places) do
    game.surfaces.nauvis.create_entity{name=i%2==0 and 'spitter-spawner' or 'biter-spawner',position=at(p[1],p[2]),force='enemy',raise_built=true}
  end
  return game.surfaces.nauvis.find_entities_filtered{type='unit-spawner',area={at(-60,-60),at(60,60)}}
end

-- The base of the nests that knows most of them.
local function base_of(nests)
  local best
  for _,nest in ipairs(nests) do
    local base=bases.of(engagements.state(),nest)
    if base and not (best and #best.members>=#base.members) then best=base end
  end
  return best
end

local function card(target,origin,tick)
  return {id=target.unit_number,kind=target.type,name=target.name,position={x=target.position.x,y=target.position.y},origin=origin,seen=tick,
    delivered=tick,hops=0,trail={origin},productive=true,health=target.health,max_health=target.max_health,
    force_index=target.force.index,purpose='production',purpose_rank=3,risk=0,guns=0}
end

-- The bank is full, and no pause holds it.
local function fund()
  local state=storage.fed_director
  state.credits,state.grace_until=budget.cap(state,budget.rules(map_rules.get())),0
end

-- life ----------------------------------------------------------------------

local life={limit=26000}
variants.life=life

function life.setup(q)
  prepare(.6)
  q.nests=nests_at{{0,-14},{14,-14},{0,0},{14,0},{0,14},{14,14}}
  build('qa-helper',at(-30,0),'enemy')
  q.boilers={}
  for i=0,3 do
    local b=at(44.5,-14+i*7)
    q.boilers[i+1]=build('boiler',b)
    build('infinity-pipe',{x=b.x+2,y=b.y+.5}).set_infinity_pipe_filter{name='water',percentage=1,mode='at-least'}
    build('infinity-pipe',{x=b.x,y=b.y-1.5}).set_infinity_pipe_filter{name='steam',percentage=0,mode='exactly'}
  end
  for x=170,230 do for _,y in ipairs{-30,30} do build('stone-wall',at(x+.5,y+.5)) end end
  for y=-29,29 do for _,x in ipairs{170,230} do build('stone-wall',at(x+.5,y+.5)) end end
  for _,p in ipairs{{176,0},{176,-16},{176,16}} do build('gun-turret',at(p[1],p[2])).insert{name='firearm-magazine',count=100} end
  -- A turret that the other mod took over stands on the way.
  build('qa-infected-turret',at(150,0),'enemy').insert{name='firearm-magazine',count=100}
  q.target=build('assembling-machine-1',at(200,0))
  q.hatched,q.seen={},{}
end

local function learn(q,tick)
  local base=base_of(q.nests)
  local own=base and base.book.cards[1]
  if not (base and q.target.valid) then return end
  if own and own.id==q.target.unit_number then own.seen=tick else table.insert(base.book.cards,1,card(q.target,base.members[1],tick)) end
end

-- What hatched for the Director at the foreign nests, and which of it goes with a wave.
local function count(q)
  for id,record in pairs(storage.fed_brood and storage.fed_brood.stock or {}) do
    if not q.hatched[id] and record.unit.valid and record.home.valid and (record.home.name=='qa-hive' or record.home.name=='qa-spire') then
      q.hatched[id]=record.unit.name
    end
  end
  for _,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    for id,unit in pairs(wave.members) do
      if q.hatched[id] and unit.valid and units.foreign(unit.name) then q.seen[id]=unit.name end
    end
    if wave.support and wave.support.group.valid then
      for _,unit in ipairs(wave.support.group.members) do q.chain=q.chain or unit.name=='qa-lobber' end
    end
  end
end

-- Two members of a wave on its way: one hurts the other, and the other mod sends it off.
local function quarrel(q,tick)
  for _,id in ipairs(ordered.keys(wave_registry.state().records)) do
    local wave=wave_registry.state().records[id]
    if wave.group.valid and wave.phase=='staging' and #wave.group.members>4 then
      local a,b=wave.group.members[1],wave.group.members[2]
      a.damage(.1,'enemy','physical',b)
      q.stray={unit=b,wave=id,tick=tick,left=b.commandable.command.type==defines.command.wander}
      return
    end
  end
end

function life.update(q,tick)
  count(q)
  local t=tick-q.start
  if t%60==0 then
    fund()
    learn(q,tick)
    -- First the nest answers a car, with the animals that no attack has taken yet.
    if t>1800 then game.surfaces.nauvis.pollute(at(44,0),1500) end
    for _,b in ipairs(q.boilers) do
      if b.valid and t>1800 then
        b.destructible=false
        b.get_fuel_inventory().insert{name='wood',count=50}
      end
    end
  end
  if t==60 then
    local names={}
    for _,nest in ipairs(q.nests) do names[nest.name]=(names[nest.name] or 0)+1 end
    local base=base_of(q.nests)
    q.m.nests,q.m.members=names,base and #base.members or 0
    expect(q,names['qa-hive']==3 and names['qa-spire']==3,'the other mod did not exchange the nests')
    expect(q,q.m.members==6,'the nests are no base of six')
    expect(q,not families.is_nest('qa-helper') and families.is_nest('qa-spire'),'what counts as a nest')
  elseif t==900 then
    for i=1,6 do build('qa-snapper',at(-6,-17+i),'enemy') end
    q.car=build('car',at(-26,-14))
    q.nests[1].damage(5,'player','physical',q.car)
  end
  if q.car and next(engagements.state().operations) then q.m.defended=true end
  if t==1800 and q.car.valid then q.car.destroy() end
  if t>1800 and not q.stray then quarrel(q,tick) end
  if q.stray and not q.m.back and tick-q.stray.tick>=30 then
    local group=q.stray.unit.valid and q.stray.unit.commandable.parent_group
    q.m.sent_off,q.m.back=q.stray.left,group and group.valid and group.unique_id==q.stray.wave or false
    expect(q,q.m.sent_off and q.m.back,'the member that was sent off did not come back')
  end
  if not q.target.valid and next(q.seen) or t>=life.limit then life.close(q,t) end
end

function life.close(q,t)
  local bought,out={},{}
  for _,name in pairs(q.hatched) do bought[name]=(bought[name] or 0)+1 end
  for _,name in pairs(q.seen) do out[name]=(out[name] or 0)+1 end
  q.m.tick,q.m.bought,q.m.out,q.m.chain,q.m.razed=t,bought,out,q.chain or false,not q.target.valid
  local scouts,own=0,0
  for name,n in pairs(bought) do
    if units.is_scout(name) then scouts=scouts+n elseif units.foreign(name) then own=own+n end
  end
  expect(q,q.m.defended,'no nest answered the car')
  expect(q,scouts>0,'no scout hatched at a foreign nest')
  expect(q,own>0 and not bought['qa-giant'],'the clutch of the foreign nests')
  expect(q,next(out)~=nil,'no bought animal went with a wave')
  expect(q,q.chain,'no foreign shooter walks behind')
  expect(q,q.m.razed,'the target stands')
  finish(q)
end

-- ruins ----------------------------------------------------------------------

local ruins={limit=24000,scouting=5400}
variants.ruins=ruins

local function ruin(name,p)
  local force=game.forces['qa-ruins'] or game.create_force('qa-ruins')
  return build(name,p,force)
end

function ruins.setup(q)
  prepare(.6)
  q.nests=nests_at{{0,-14},{14,-14},{0,0},{14,0},{0,14},{14,14}}
  q.ruins={}
  local function keep(e) q.ruins[e.unit_number]=e return e end
  q.panels={}
  for i,p in ipairs{{90,-30},{90,30},{110,0}} do q.panels[i]=keep(ruin('solar-panel',at(p[1],p[2]))) end
  q.gun=keep(ruin('gun-turret',at(116,0)))
  q.gun.insert{name='firearm-magazine',count=100}
  for x=188,212 do for _,y in ipairs{-12,12} do keep(ruin('stone-wall',at(x+.5,y+.5))) end end
  for y=-11,11 do for _,x in ipairs{188,212} do keep(ruin('stone-wall',at(x+.5,y+.5))) end end
  q.target=build('assembling-machine-1',at(200,0))
  q.seen,q.taken={},{}
end

-- The ruins that a base, a trip or a wave took for a target.
local function targets_among(q)
  local s,lists=engagements.state(),{}
  for _,base in pairs(s.bases or {}) do lists[#lists+1]=base.book.cards end
  for _,trip in pairs(s.missions or {}) do lists[#lists+1]=trip.field_notes and trip.field_notes.cards end
  for _,wave in pairs(wave_registry.state().records) do lists[#lists+1]=wave.notes and wave.notes.cards end
  for _,cards in pairs(lists) do
    for _,row in ipairs(cards) do
      if q.ruins[row.id] then q.taken[row.id]=row.name end
    end
  end
end

function ruins.update(q,tick)
  local t=tick-q.start
  targets_among(q)
  for _,trip in pairs(engagements.state().missions or {}) do
    local scout=trip.scout
    for i,panel in ipairs(q.panels) do
      if scout and scout.valid and panel.valid and (scout.position.x-panel.position.x)^2+(scout.position.y-panel.position.y)^2<30^2 then q.seen[i]=true end
    end
  end
  if t%60==0 then
    fund()
    if t>=ruins.scouting then learn(q,tick) end
  end
  if t==ruins.scouting then
    local function counted(e) return storage.fed_factory.built[math.floor(e.position.x/32)..','..math.floor(e.position.y/32)]~=nil end
    q.m.land,q.m.ruined=counted(q.target),counted(q.panels[1]) or counted(q.panels[2]) or counted(q.gun)
  end
  if q.target.valid and t<ruins.limit then return end
  local down,known=0,false
  for _,e in pairs(q.ruins) do down=down+(e.valid and 0 or 1) end
  for _,base in pairs(engagements.state().bases) do
    for _,d in ipairs(base.book.defenses) do
      known=known or (d.position.x-O.x-116)^2+(d.position.y-O.y)^2<4
    end
  end
  q.m.tick,q.m.razed,q.m.down,q.m.gun=t,not q.target.valid,down,known
  q.m.seen,q.m.taken=table_size(q.seen),table_size(q.taken)
  expect(q,q.m.seen>0,'no scout came past a ruin')
  expect(q,q.m.taken==0,'ruins are targets')
  expect(q,q.m.land and not q.m.ruined,'ruins count as the land of the player, or his own does not')
  expect(q,q.m.gun,'no base knows the turret of the ruins')
  expect(q,q.m.razed and down>0,'the wave did not come through the wall of the ruins')
  finish(q)
end

-- exploding -------------------------------------------------------------------

local exploding={limit=15000}
variants.exploding=exploding

function exploding.setup(q)
  prepare(.6)
  q.nests=nests_at{{0,-14},{14,-14},{0,0},{14,0}}
  for d=-22,22 do
    for _,side in ipairs{-22,22} do
      build('stone-wall',at(200.5+d,side+.5))
      if math.abs(d)<22 then build('stone-wall',at(200.5+side,d+.5)) end
    end
  end
  q.guns={}
  for i=1,8 do
    q.guns[i]=build('gun-turret',at(184,(i-4.5)*5))
    q.guns[i].insert{name='piercing-rounds-magazine',count=200}
  end
  game.forces.player.set_ammo_damage_modifier('bullet',1)
  q.target=build('assembling-machine-1',at(204,0))
  -- What stands in the wave: the other mod's own, and animals of the game.
  local group=game.surfaces.nauvis.create_unit_group{position=at(40,0),force='enemy'}
  q.units={}
  for _,row in ipairs{{'qa-blaster',6},{'big-biter',18},{'big-spitter',10}} do
    for i=1,row[2] do
      local p=game.surfaces.nauvis.find_non_colliding_position(row[1],at(30+i%5*2,math.floor(i/5)*3),12,.5)
      q.units[#q.units+1]=build(row[1],p,'enemy')
      group.add_member(q.units[#q.units])
    end
  end
  q.group=group
end

-- How many units of the wave are alive, of the name or of any.
local function alive(q,name)
  local n=0
  for _,unit in ipairs(q.units) do if unit.valid and (not name or unit.name==name) then n=n+1 end end
  return n
end

function exploding.update(q,tick)
  local t=tick-q.start
  if t==300 then
    storage.fed_director.unarmed=nil
    learn(q,tick)
    -- A scout has told of the guns.
    for _,gun in ipairs(q.guns) do
      table.insert(base_of(q.nests).book.defenses,{id=gun.unit_number,name=gun.name,type=gun.type,position={x=gun.position.x,y=gun.position.y},reach=18,seen=tick})
    end
    -- The Director takes the group over as it takes one that the engine gathered.
    local eligible=adoption.eligible
    adoption.eligible=function() return true end
    waves.on_gathered{group=q.group,tick=tick}
    adoption.eligible=eligible
  end
  if t<=300 then return end
  local wave
  for _,unit in ipairs(q.units) do wave=wave or unit.valid and roster.of(unit) end
  local support=wave and wave.support and wave.support.group.valid and wave.support.group
  if support and wave.group.valid and not q.m.front then
    local front,behind={},{}
    for _,unit in ipairs(wave.group.members) do front[unit.name]=(front[unit.name] or 0)+1 end
    for _,unit in ipairs(support.members) do behind[unit.name]=(behind[unit.name] or 0)+1 end
    q.m.front,q.m.behind=front,behind
  end
  if alive(q,'qa-blaster')==0 and not q.m.gone then q.m.gone,q.m.after=t,alive(q) end
  if q.m.gone and support and wave.group.valid and not q.m.again then
    local first,behind=wave.group.members[1],support.members[1]
    q.m.again=first and behind and first.name~='big-spitter' and behind.name=='big-spitter'
  end
  local guns=0
  for _,gun in ipairs(q.guns) do guns=guns+(gun.valid and 1 or 0) end
  q.m.fell=q.m.fell or guns==0 and t or nil
  if q.target.valid and alive(q)>0 and t<exploding.limit then return end
  q.m.tick,q.m.razed,q.m.guns,q.m.alive=t,not q.target.valid,8-guns,alive(q)
  q.m.walls=176-#game.surfaces.nauvis.find_entities_filtered{name='stone-wall',area={at(170,-40),at(230,40)}}
  expect(q,q.m.front and q.m.front['qa-blaster']==6 and not q.m.front['big-biter'] and not q.m.front['big-spitter']
    and q.m.behind['big-biter']==18 and q.m.behind['big-spitter']==10,'the exploding animals do not go ahead alone')
  expect(q,q.m.gone and q.m.after>=24,'the blasts or the guns took the others as well')
  expect(q,q.m.again,'the others are no chain once the exploding ones are gone')
  expect(q,q.m.razed,'the target stands')
  finish(q)
end

-- vanilla, added --------------------------------------------------------------

variants.vanilla={saves=true}
function variants.vanilla.setup(q)
  prepare(.5)
  q.nests=nests_at{{0,0},{14,0},{0,14}}
  q.target,q.ruin=build('assembling-machine-1',at(200,0)),ruin('solar-panel',at(150,0))
end
function variants.vanilla.update(q,tick)
  if tick-q.start<300 then return end
  local base=base_of(q.nests)
  if not expect(q,base and #base.members==3 and q.nests[1].name=='biter-spawner','the base of the game\'s nests') then return finish(q) end
  base.book.cards={card(q.target,base.members[1],tick),card(q.ruin,base.members[1],tick)}
  q.base,q.members=base.id,{table.unpack(base.members)}
  finish(q)
end

variants.added={follows='vanilla'}
function variants.added.update(q,tick)
  if tick-q.start<300 then return end
  local base=bases.get(engagements.state(),q.base)
  if not expect(q,base,'the base is gone') then return finish(q) end
  local names,old={},0
  for _,nest in ipairs(bases.nests(engagements.state(),base)) do names[#names+1]=nest.name end
  for _,id in ipairs(base.members) do
    for _,before in ipairs(q.members) do old=old+(id==before and 1 or 0) end
  end
  table.sort(names)
  q.m.nests,q.m.members,q.m.old=names,#base.members,old
  expect(q,table.concat(names,' ')=='qa-hive qa-hive qa-spire' and #base.members==3 and old==0,'the base stands on other nests')
  expect(q,base.book.cards[1] and base.book.cards[1].id==q.target.unit_number,'the base forgot what it knew')
  for _,known in ipairs(base.book.cards) do expect(q,known.id~=q.ruin.unit_number,'the base holds a ruin for a target') end
  finish(q)
end

-- eggs, removed ---------------------------------------------------------------

variants.eggs={saves=true}
function variants.eggs.setup(q)
  prepare(.5)
  q.nests=nests_at{{0,0},{14,0}}
  -- One of the game's own, which the other mod does not hear of.
  q.own=build('biter-spawner',at(0,16),'enemy')
  engagements.on_spawned{entity=q.own}
end
function variants.eggs.update(q,tick)
  if tick-q.start<300 then return end
  local base=base_of(q.nests)
  if not expect(q,base and #base.members==3 and storage.fed_brood,'the base of three nests') then return finish(q) end
  q.base=base.id
  local group=game.surfaces.nauvis.create_unit_group{position=at(30,30),force='enemy'}
  for i=1,6 do group.add_member(build(i%2==0 and 'qa-snapper' or 'medium-biter',at(28+i,30),'enemy')) end
  q.wave=wave_registry.register(group,base.id,tick).id
  storage.fed_brood.scout_jobs={}
  storage.fed_brood.assault_jobs={[q.own.unit_number]={nest=q.own,units={'medium-biter','qa-snapper','medium-biter','qa-snapper'},prices={2,4,2,4},remaining=4,
    due=tick+900,expires=tick+3000,assault=base.id}}
  storage.fed_director.credits=0
  finish(q)
end

variants.removed={follows='eggs'}
function variants.removed.update(q,tick)
  if not q.m.credits then
    local job=storage.fed_brood.assault_jobs[q.own.unit_number]
    q.m.credits,q.m.eggs=storage.fed_director.credits,job and table.concat(job.units,' ')
    q.born=storage.fed_brood.born
    expect(q,q.m.credits>=8 and q.m.eggs=='medium-biter medium-biter','the eggs of the animals that are gone')
    local base=bases.get(engagements.state(),q.base)
    expect(q,base and #base.members==1 and base.members[1]==q.own.unit_number,'the base stands on the nest that is left')
  end
  if tick-q.start<1800 then return end
  q.m.born=storage.fed_brood.born-q.born
  expect(q,q.m.born>=2,'the other eggs did not hatch')
  finish(q)
end

-- The scene reads its clock every 15 ticks; the mod has its own handler for those.
script.on_nth_tick(1,function(event)
  local tick,name=event.tick,script.test_arg or checkpoint
  if not name or tick<60 or tick%15>0 then return end
  local variant=assert(variants[name],NAME..': unknown variant '..tostring(name))
  local q=storage.qa_foreign
  if variant.follows and q and q.variant==variant.follows then
    q.variant,q.start,q.done,q.failures,q.m=name,tick,false,{},{}
  elseif not q then
    if game.is_multiplayer() then game.speed=32 end
    q={variant=name,start=tick,failures={},m={}}
    storage.qa_foreign=q
    return variant.setup(q)
  end
  if not q.done then variant.update(q,tick) end
end)
