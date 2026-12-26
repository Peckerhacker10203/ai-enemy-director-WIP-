local rules=require('compat.rules')
-- A small game: two turrets, the nests with their units and a unit of the Director, the walls.
-- change edits it before it is read.
local function world(change)
  local function health(p,value)
    p.get_max_health=function() return value end
    return p
  end
  local function unit(name,damage)
    return health({name=name,type='unit',speed=.2,vision_distance=30,resistances={physical={decrease=4,percent=.1}},
      collision_mask={layers={player=true}},collision_box={left_top={x=-.2,y=-.2},right_bottom={x=.2,y=.2}},
      attack_parameters={type='projectile',range=1,cooldown=35,
        ammo_type={action={{action_delivery={{target_effects={{type='damage',damage={type='physical',amount=damage}}}}}}}}}},75)
  end
  local list={
    ['gun-turret']=health({name='gun-turret',type='ammo-turret',attack_parameters={type='projectile',range=18,cooldown=6,
      damage_modifier=1,ammo_categories={'bullet'}}},400),
    ['laser-turret']=health({name='laser-turret',type='electric-turret',attack_parameters={type='beam',range=24,cooldown=40,damage_modifier=2}},1000),
    ['biter-spawner']={name='biter-spawner',type='unit-spawner',result_units={{unit='small-biter'},{unit='medium-biter'}}},
    ['gleba-spawner']={name='gleba-spawner',type='unit-spawner',result_units={{unit='wriggler'}}},
    ['small-biter']=unit('small-biter',7),['medium-biter']=unit('medium-biter',15),wriggler=unit('wriggler',9),
    ['fed-scout-biter-1']=unit('fed-scout-biter-1',8),['pet-robot']=unit('pet-robot',1),
    ['stone-wall']=health({name='stone-wall',type='wall',resistances={impact={decrease=45,percent=.6}}},350),
    gate=health({name='gate',type='gate'},350),radar={name='radar',type='radar'}}
  if change then change(list,health) end
  prototypes={entity=list,get_entity_filtered=function(filters)
    local kinds,found={},{}
    for _,filter in ipairs(filters) do
      assert(filter.filter=='type')
      kinds[filter.type]=true
    end
    for name,p in pairs(list) do if kinds[p.type] then found[name]=p end end
    return found
  end}
  package.loaded['compat.weapons'],package.loaded['compat.rules']=nil,nil
  rules=require('compat.rules')
  return rules
end
local function read(change,startup) return world(change).describe(startup or {}) end

-- The knowledge outlives everything but another turret, unit of the nests, wall or setting of
-- this mod: another version of Factorio or of another mod is not even read.
local same=read()
-- The saves of 0.30 to 0.33 hold this value for these turrets.
assert(same.turrets=='89f34e57','the turrets of a save of 0.33 read otherwise: '..same.turrets)
local function learned(prior)
  storage={fed_generation=9,fed_compatibility=prior,fed_brood_observations={west=2}}
  return storage.fed_brood_observations
end
local function keeps(prior,change,startup)
  local held=learned(prior)
  local gone=rules.install(read(change,startup),true)
  assert(gone==(storage.fed_brood_observations==nil) and storage.fed_generation==(gone and 10 or 9)
    and storage.fed_brood_observations==(not gone and held or nil),'the answer and the deed differ')
  return not gone
end
script={active_mods={base='2.1.28',calculator='2.0.0'}}
assert(keeps(same),'the same game discarded the knowledge')
for label,change in pairs{
  ['a unit no nest hatches']=function(list) list['pet-robot'].speed=9 end,
  ['a unit of another planet']=function(list) list.wriggler.speed=9 end,
  ['a new building']=function(list) list.calculator={name='calculator',type='assembling-machine'} end,
  ['no radar']=function(list) list.radar=nil end} do
  assert(keeps(same,change),label..' discarded the knowledge')
end
for _,name in ipairs{'small-biter','fed-scout-biter-1'} do
  for label,change in pairs{
    health=function(p,health) health(p,76) end,
    speed=function(p) p.speed=.21 end,
    sight=function(p) p.vision_distance=31 end,
    resistances=function(p) p.resistances.physical.percent=.2 end,
    layers=function(p) p.collision_mask.layers.water_tile=true end,
    size=function(p) p.collision_box.right_bottom.x=.3 end,
    range=function(p) p.attack_parameters.range=2 end,
    ['least range']=function(p) p.attack_parameters.min_range=1 end,
    cooldown=function(p) p.attack_parameters.cooldown=34 end,
    modifier=function(p) p.attack_parameters.damage_modifier=2 end,
    bite=function(p) p.attack_parameters.ammo_type.action[1].action_delivery[1].target_effects[1].damage.amount=20 end} do
    assert(not keeps(same,function(list,health) change(list[name],health) end),name..': another '..label..' kept the knowledge')
  end
end
for label,change in pairs{
  turret=function(list,health) health(list['gun-turret'],401) end,
  ['turret range']=function(list) list['gun-turret'].attack_parameters.range=19 end,
  ['wall health']=function(list,health) health(list['stone-wall'],351) end,
  ['wall resistance']=function(list) list['stone-wall'].resistances.impact.decrease=46 end,
  ['gate']=function(list,health) health(list.gate,351) end,
  ['unit in a nest']=function(list) table.insert(list['biter-spawner'].result_units,{unit='pet-robot'}) end} do
  assert(not keeps(same,change),'another '..label..' kept the knowledge')
end
-- Both neutral presets of the hatching keep the prototype values, so do no presets at all.
for _,neutral in ipairs{'map-default','medium'} do
  assert(keeps(same,nil,{['fed-native-hatching']={value=neutral}}),'the default native hatching discarded the knowledge')
end
assert(not keeps(same,nil,{['fed-native-hatching']={value='hard'}}),'modified birth intervals kept the knowledge')
assert(keeps(read(),nil,{['calculator-rows']={value=7}}),'a setting of another mod discarded the knowledge')
-- 0.40 held its special units and their setting under units and settings: they went, the knowledge stays.
local prior=read()
prior.fighters,prior.hatching,prior.units,prior.settings=nil,nil,'11111111','22222222'
assert(keeps(prior),'the update from 0.40 discarded the knowledge')
prior=read()
prior.revision='0.29'
assert(not keeps(prior),'other rules of the Director kept the knowledge')
assert(read().signature==same.signature and read(nil,{['fed-native-hatching']={value='hard'}}).signature~=same.signature,'the signature is not that of the game')

-- A save of 0.30 to 0.33 knows its turrets and nothing else: what it cannot tell does not count
-- against its knowledge. A save of 0.20 or older knows none, and its knowledge is of other units.
assert(keeps({signature='p1-00000033',turrets=same.turrets}),'the update from 0.33 discarded the knowledge')
assert(storage.fed_compatibility.fighters and storage.fed_compatibility.walls,'the save did not take the new profile up')
assert(not keeps({signature='p1-00000033',turrets=same.turrets},function(list) list['gun-turret'].attack_parameters.range=19 end),
  'the update from 0.33 with other turrets kept the knowledge')
assert(not keeps({signature='p1-00000020',integrations={}}),'a save of 0.20 kept its knowledge')
assert(not keeps(nil),'a save without a profile kept its knowledge')
storage={}
assert(not rules.install(read(),false),'a new map forgot something')

-- A building that went with its mod is no target, though everything else is kept.
do
  -- What saves before 0.43 hold of the ruins of a mod goes as well: known by the force of the card, or by what stands on the
  -- spot of a hit, which names none. A force without a player online is no ruin.
  local ruins,away={players={}},{players={{connected=false}}}
  local mine={players={}}
  local built={{unit_number=3,force=mine},{unit_number=5,force=ruins}}
  game={forces={player=mine,[1]=mine,[5]=ruins,[6]=away},surfaces={nauvis={find_entities_filtered=function(q) return {q.position and built[q.position.x]} end}}}
  local function cards()
    return {{id=1,name='radar',kind='radar',front='f',force_index=6},{id=2,name='silo',kind='rocket-silo',force_index=1},
      {id=3,name='silo',kind='unknown',position={x=1,y=0}},{id=4,name='radar',kind='radar',force_index=5},
      {id=5,name='radar',kind='radar',position={x=2,y=0}}}
  end
  local book,trip,wave={cards=cards(),defenses={{id=5}},traps={{}}},{field_notes={cards=cards()},spec={payload=cards()[2]}},{notes={cards=cards()}}
  local word={field_notes={cards={}},spec={payload=cards()[4]}}
  storage={fed_compatibility=read(),fed_waves={records={[7]=wave}},
    fed_combat={missions={[1]=trip,[2]=word},bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=book}}}}
  assert(not rules.install(read(),true) and #book.defenses==1 and #book.traps==1)
  for _,list in ipairs{book.cards,trip.field_notes.cards,wave.notes.cards} do
    assert(#list==2 and list[1].id==1 and list[1].front=='f' and list[2].id==3,'a removed building or a ruin stayed a target, or another card went')
  end
  assert(not trip.spec.payload and not word.spec.payload,'a messenger carries a removed building or a ruin')
  -- So do the rates of its turrets, and those that saves before 0.40 filed for all turrets of a type.
  local function rates() return {gun={rate=1,tick=1},['laser-turret']={rate=1,tick=1},['removed-gun']={rate=1,tick=1},['ammo-emplacement']={rate=1,tick=1}} end
  book.fire,book.repair,wave.notes.fire,wave.notes.repair=rates(),rates(),rates(),rates()
  assert(not rules.install(read(),true))
  for _,held in ipairs{book.fire,book.repair,wave.notes.fire,wave.notes.repair} do
    assert(held.gun and held['laser-turret'] and not held['removed-gun'] and not held['ammo-emplacement'],'a rate nobody reads is kept')
  end
  local function reaches() return {['gun-turret']={factor=1.5,tick=0},['removed-gun']={factor=1.25,tick=0}} end
  local held={book,wave.notes,trip.field_notes}
  for _,holder in ipairs(held) do holder.reaches,holder.far=reaches(),reaches() end
  assert(not rules.install(read(),true))
  for _,holder in ipairs(held) do
    assert(holder.reaches['gun-turret'].factor==1.5 and not holder.reaches['removed-gun'] and not holder.far['removed-gun'],'the reach of a removed gun is kept')
  end
  -- Other turrets end them all.
  trip.field_notes.defenses,trip.group=trip.field_notes.defenses or {},{valid=false}
  assert(rules.install(read(function(list) list['gun-turret'].attack_parameters.range=19 end),true))
  assert(not wave.notes.far and not trip.field_notes.far)
  for _,holder in ipairs(held) do assert(not holder.reaches,'a reach felt under other rules is kept') end
end
print('PASS only another turret, unit, wall or own setting ends what the bases know, and 0.33 saves keep it')

local op={trial={front='example'}}
storage={fed_generation=5,fed_director={credits=91,booked={[42]=60}},
  fed_combat={operations={[42]=op},nests={},missions={}},
  fed_brood={research=9},fed_compatibility=read()}
local function stronger(list) list['gun-turret'].attack_parameters.range=19 end
assert(not rules.install(read()))
assert(rules.install(read(stronger)))
assert(storage.fed_director.credits==91 and storage.fed_director.booked[42]==60 and storage.fed_brood.research==9)
assert(op.legacy_profile)
assert(storage.fed_generation==6 and not storage.fed_brood_observations)

local colony={id=51,origin=3,sector='nauvis/1,1',cost=2,spec={job='lookout'},group={valid=false}}
local plasma='G0L0F0W0|plasma=3'
local radar={name='radar',kind='radar',id=12,seen=23,position={x=55,y=2},front=plasma}
local gone={name='removed-gun',kind='electric-turret',front=plasma}
local book={cards={radar,gone},routes={{shape='old'}},approved={shape='old'},
  industry={checks={{pole=5,struck=20}},effects={{seen=20}},sites={}},
  weak_points={{id='1,1',position={x=1,y=1},span=30,seen=20}},line_ends={{id='1,9',seen=20}},stops={{seen=20}},defenses={{id=5,reach=18,seen=20}},
  lost_routes={{heading=30,seen=20}},danger={position={x=2,y=2},seen=20,turret_seen=true,source_class='gun'}}
book.opening={seen=23,facility='old-machine'}
book.repair,book.fire={gun={rate=90,tick=20}},{gun={rate=50,tick=20}}
local told={cards={},defenses={},repair={gun={rate=90,tick=20}},fire={gun={damage=500,ticks=600,tick=20}},deaths={['1,1']={physical=2}}}
storage.fed_waves={records={[7]={id=7,notes=told},[8]={id=8}},groups={}}
storage.fed_combat.origin_reports={{id=1,seen=23}}
storage.fed_combat.bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=book}}
local trip={id=52,spec={kind='scout',payload=gone},sector=colony.sector,cost=1,group={valid=false},
  field_notes={stage='home',cards={{id=21,seen=30,name='radar',kind='radar',front=plasma,risk=0,guns=0,approach_guns=0}},
    approach={shape='old'},defenses={{id=5,reach=18,seen=20}},weak_points={{id='1,1',seen=20}},line_ends={{id='1,9',seen=20}},
    trail={turrets={{id=5,reach=18}},walk={kind='leg',flat=0},revisit={id='1,1'},filed={['1,1']={}},perimeter={steps=1}}}}
storage.fed_colonies={sites={},claims={},protected={},missions={[51]=colony}}
storage.fed_combat.missions[52]=trip
op.battle={last_effect={kind='line'},field_effects={line={direct=true}},source_class='gun',turret_seen=true}
assert(rules.install(read()))
assert(#book.cards==1 and radar.id==12 and radar.seen==23 and radar.position.x==55 and not radar.front,
  'dated radar stays but its removed plasma cover must be scouted again')
assert(not book.routes and not book.approved and not book.industry and not trip.field_notes.approach)
assert(not book.weak_points and not book.line_ends and not book.stops and #book.defenses==0 and #book.lost_routes==1,
  'a weapons change kept reach-based weak points or defense sightings, or dropped lost routes')
assert(not book.repair and not book.fire and not next(told.repair) and not told.fire and told.deaths['1,1'].physical==2,
  'a weapons change kept the rates of the old turrets, or a wave forgot its dead')
assert(book.danger and not book.danger.turret_seen and not book.danger.source_class,'a weapons change kept a shooter identity')
assert(not book.opening and not storage.fed_combat.origin_reports)
local carried=trip.field_notes.cards
assert(#carried==1 and carried[1].id==21 and not carried[1].front and not carried[1].risk and not carried[1].guns
  and not trip.spec.payload,
  'a returning scout or a relay cannot republish the old weapon layout')
local way=trip.field_notes.trail
assert(#trip.field_notes.defenses==0 and not trip.field_notes.weak_points and not trip.field_notes.line_ends and #way.turrets==0 and way.reopened
  and not way.revisit and not way.filed and not way.perimeter and way.walk.kind=='leg',
  'a trail under way kept what it judged by the old reaches, or lost the leg it walks')
assert(trip.legacy_profile,'a trip under way forgot that it began under older rules')
assert(not op.battle.source_class and not op.battle.turret_seen)
package.loaded['inference.map_session']={cancel=function() end,finished=function() end}
require('field.missions').suspend(storage.fed_combat,50)
require('campaign.colonies').update(50,{})

local surface={name='nauvis'}
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={};game={forces={enemy=enemy,neutral={}}};script.active_mods['space-age']='2.0.77'
op.model=true;op.nest={name='biter-spawner',valid=true,force=enemy,surface=surface,position={x=0,y=0}}
local unit={valid=true,health=10,force=enemy,surface=surface,position={x=1,y=0},prototype={vision_distance=30}}
local gun={name='railgun-turret',type='ammo-turret',valid=true,destructible=true,health=25,
  force=player,surface=surface,position={x=3,y=0}}
local battle=require('field.battle')
battle.damage(op,{entity=unit,cause=gun,tick=51})
assert(op.battle.source_class=='railgun' and not storage.fed_brood_observations,
  'a defense saved with a trial does not fight on, or fills the retired trial memory')

-- The traps of a base are places, not rates (ruling T37-12): another setting or wall
-- leaves them, other turrets end them.
do
  local function gun(list) return list['gun-turret'].attack_parameters end
  local other={range=function(list) gun(list).range=19 end,cooldown=function(list) gun(list).cooldown=7 end,
    modifier=function(list) gun(list).damage_modifier=2 end,health=function(list,health) health(list['gun-turret'],401) end,
    less=function(list) list['laser-turret']=nil end}
  local before=read()
  for label,change in pairs(other) do
    assert(read(change).turrets~=before.turrets,'turrets with another '..label..' read the same')
  end
  local function installed(prior,change,startup)
    local held={cards={},defenses={{id=5}},traps={{position={x=1,y=1},seen=1,lost=5}},lost_ways={{position={x=90,y=1},wave=1,seen=1,lost=5}}}
    storage={fed_compatibility=prior,fed_combat={bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=held}}}}
    assert(rules.install(read(change,startup),true) and #held.defenses==0)
    return held
  end
  local held=installed(before,nil,{['fed-native-hatching']={value='hard'}})
  assert(#held.traps==1 and #held.lost_ways==1,'another setting ended the traps')
  held=installed(before,function(list,health) health(list['stone-wall'],351) end)
  assert(#held.traps==1 and #held.lost_ways==1,'another wall ended the traps')
  held=installed(before,other.range)
  assert(not held.traps and not held.lost_ways,'other turrets left the traps')
  assert(not installed({signature='p1-00000020'}).traps,'traps of unknown turrets stay')
end
print('PASS other turrets end the traps of a base, another setting or wall does not')

-- A wave under way when the rules change: what its members saw with the old reaches does not
-- return to the book at its next delivery, and it plans again from what it sees now.
do
  local f=dofile('qa/lua/front_fixture.lua')()
  settings={global={}}
  data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
  dofile('mod/settings.lua')
  prototypes.mod_data={['fed-roles']={data={units={}}}}
  for _,name in ipairs{'campaign.wave_notes','compat.weapons','compat.rules'} do package.loaded[name]=nil end
  rules=require('compat.rules')
  local notes=require('campaign.wave_notes')
  local engagements=require('field.engagements')
  local bases=require('field.bases')
  local s=engagements.state()
  local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  s.nests[1]={id=home.unit_number,nest=home}
  s.index[home.unit_number]=1
  bases.migrate(s)
  local base=bases.of(s,home)
  local function gun(id) return {id=id,name='gun-turret',type='ammo-turret',position={x=100,y=0},reach=18,seen=10} end
  local corridor={path={{x=0,y=0},{x=50,y=0},{x=100,y=0}},set={},staging={x=50,y=0}}
  local kept_card={id=31,seen=10,name='gun-turret',kind='turret',position={x=100,y=0},front='f',risk=1,guns=2}
  local gone_card={id=32,seen=10,name='removed-gun',kind='turret',position={x=90,y=0},front='f'}
  prototypes.entity['gun-turret']={}
  local march={deadline=900,trail={turrets={{id=901,reach=18}},reaches={['gun-turret']={factor=1.5,tick=0}},walk={kind='look'},revisit={id='1,1'},filed={},perimeter={steps=1}}}
  local wave={id=7,base=base.id,phase='dispatched',plan='direct',corridor=corridor,staging={x=50,y=0},planned={tick=5,corridors={corridor}},
    group={position={x=0,y=0}},march=march,
    notes={cards={kept_card,gone_card},defenses={gun(901)},weak_points={{id='1,1',seen=10}},breaches={},deaths={},repair={},
      sightings_changed=true}}
  local walking={id=8,base=base.id,phase='returning',notes={cards={},defenses={gun(902)},breaches={},deaths={},repair={}}}
  storage.fed_waves={records={[7]=wave,[8]=walking}}
  storage.fed_compatibility=rules.describe({})
  assert(rules.install(rules.describe({['fed-native-hatching']={value='hard'}}),true))
  assert(#wave.notes.defenses==0 and not wave.notes.weak_points,'a wave kept the sightings of the old reaches')
  assert(#wave.notes.cards==1 and wave.notes.cards[1]==kept_card and not kept_card.front and not kept_card.risk and not kept_card.guns,
    'a wave kept the old weapon layout of a card, or a card of a removed prototype')
  assert(not wave.planned and wave.replan,'a wave kept the corridors of the old reaches, or was not asked to plan again')
  assert(#walking.notes.defenses==0 and not walking.replan,'a wave without a plan was asked to plan again')
  assert(wave.corridor==corridor and wave.staging and wave.plan=='direct','a wave under way lost its plan')
  assert(#march.trail.turrets==0 and not march.trail.reaches and march.trail.reopened and not march.trail.perimeter and not march.trail.revisit,
    'a march kept the turrets it judged by the old reaches')
  assert(notes.deliver(s,wave,600) and #base.book.defenses==0,'the delivery of the wave filed a sighting of the old reaches')
end
print('PASS a wave under way forgets the sightings of the old reaches and plans again')
