-- The Director reads only vanilla weapons. A loaded combat mod still changes
-- the memory profile, but it no longer names a weapon class, opens a gate or
-- adds a report line.
local weapons=require('compat.weapons')
local rules=require('compat.rules')
local contacts=require('field.contact_map')
local own={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={}
game={forces={enemy=own,player=player,neutral={}},surfaces={nauvis={find_entities_filtered=function() return {} end}}}
local combat_mods={base='2.1.28',['space-age']='2.1.28',bobwarfare='2.1.0',RampantArsenalFork='1.1.1',
  ['combat-mechanics-overhaul']='0.7.2',bobvehicleequipment='2.1.1'}
script.active_mods=combat_mods

assert(weapons.mobile_enabled==nil and weapons.active==nil,'the combat-mod gates are still exported')
assert(weapons.summary().integrations==nil,'the weapon summary still reports combat-mod integrations')

-- Rampant Arsenal names its turrets after the arsenal table with a
-- "-rampant-arsenal" suffix; Bob's turrets carry a tier.
local function device(name,kind,range)
  return weapons.profile({name=name,type=kind,attack_parameters={range=range,min_range=2,turn_range=1/3}})
end
local rocket=device('rocket-ammo-turret-rampant-arsenal','ammo-turret',28)
assert(rocket.class=='ammo-emplacement' and not rocket.known and rocket.effect=='unknown',
  'an arsenal turret got a named class instead of the generic class of its entity type')
assert(rocket.offensive and rocket.range==28 and rocket.min_range==2 and rocket.turn_range==1/3,
  'the generic reading of attack parameters was lost')
assert(device('bob-plasma-turret-1','electric-turret',50).class=='electric-emplacement','a Bob turret kept its named class')
assert(device('bob-sniper-turret-2','ammo-turret',35).class=='ammo-emplacement','a Bob turret kept its named class')
assert(weapons.profile({name='bob-reinforced-wall',type='wall'}).known==false,'a Bob wall is still a known device')
local gun=device('gun-turret','ammo-turret',18)
assert(gun.class=='gun' and gun.known and gun.standard and gun.effect=='magazine','the vanilla gun class is gone')
assert(device('railgun-turret','ammo-turret',40).class=='railgun' and device('tesla-turret','electric-turret',30).class=='tesla',
  'the Space Age classes are gone')
script.active_mods={base='2.1.28'}
assert(device('railgun-turret','ammo-turret',40).class=='ammo-emplacement','a railgun class without Space Age')
script.active_mods=combat_mods
assert(not weapons.arc(gun,{x=0,y=0},0,{x=0,y=-20}),'a normal gun reaches beyond its range')
assert(weapons.arc(gun,{x=0,y=0},0,{x=0,y=-20},1.3),'the quality range multiplier was lost')
print('PASS only vanilla weapon classes, with the generic reading')

-- The profile names no mod at all.
assert(rules.REVISION=='0.30','the rules revision was not raised for Phase 2')
local plain=rules.describe({})
assert(plain.integrations==nil and plain.partners==nil,'the profile still lists combat-mod partners')
script.active_mods={base='2.1.28'}
assert(rules.describe({}).signature==plain.signature,'a mod that changes nothing changed the memory profile')
script.active_mods=combat_mods

-- A save from 0.20 forgets its weapon knowledge once, and keeps
-- its witnessed cards with their dates.
do
  local old={signature='p1-8e46460f',integrations={},profiles={}}
  local card={id=12,name='radar',kind='radar',seen=23,delivered=40,position={x=55,y=2},front='G1L0F0W0',risk=2,guns=1}
  local book={cards={card},defenses={{id=5,reach=18,seen=20}},weak_points={{id='1,1',seen=20}},
    returning_hits={{id=7,seen=21,profile=old.signature}},routes={{shape='old'}},approved={shape='old'},
    industry={checks={{pole=5,struck=20}},effects={{seen=20}},sites={}},
    lost_routes={{heading=30,seen=20}},danger={seen=20,turret_seen=true,source_class='gun'}}
  local op={trial={},battle={field_effects={line={direct=true}},source_class='gun'}}
  prototypes={entity={radar={}}}
  storage={fed_generation=4,fed_compatibility=old,fed_brood_observations={},
    fed_turret_fire={active={},claims={}},fed_combat={operations={[42]=op},missions={},nests={},
    bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=book}}}}
  local current=rules.describe({})
  assert(rules.install(current,true),'a save of 0.20 kept its old rules')
  assert(storage.fed_generation==5 and not storage.fed_brood_observations
    and not storage.fed_turret_fire,'turret memory survived')
  assert(not op.battle.source_class,'a running defense kept its weapon evidence')
  assert(not book.weak_points and #book.defenses==0 and not book.returning_hits and not book.routes and not book.approved and not book.industry
    and not book.danger.turret_seen and #book.lost_routes==1,'weapon knowledge survived')
  assert(#book.cards==1 and book.cards[1]==card and card.seen==23 and card.delivered==40 and card.position.x==55
    and not card.front and not card.risk and not card.guns,'a card or its date was lost')
  assert(not rules.install(rules.describe({}),true) and storage.fed_generation==5,'the 0.30 reset ran twice')
end
storage={}
print('PASS a pre-0.30 save forgets weapon knowledge once and keeps dated cards')

-- With combat mods loaded, every former gate takes its vanilla branch.
assert(contacts.blocking_wall==nil and require('field.battle').wall_hit==nil,'the wall-blocking evidence survived')
local battle=require('field.battle')
local function report(source_class)
  return battle.report({group={valid=true,members={}},cost=0,phase='defend',battle={last_hurt=100,source_class=source_class,
    source_name='turret',damage_kind='physical'}},{},150)
end
assert(not report('gun'):find('Impact:',1,true),'a combat mod added the impact line to a gun report')
assert(report('railgun'):find('Impact: physical; witness saw turret (railgun).',1,true),'the railgun impact line is gone')
print('PASS combat mods no longer change a gate or report')
