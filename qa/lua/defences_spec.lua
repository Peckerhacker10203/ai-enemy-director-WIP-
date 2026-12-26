-- What a turret of any mod is to a unit (0.40, compat/defences, campaign/turret_priors,
-- campaign/turret_fire): the shots are read in the data stage, and what they do says what
-- the turret is. The game's own turrets stay what they were. The numbers of the mods are copied
-- from their code, each with the version it was read in; none of them was played.
package.path='mod/?.lua;'..package.path
local raw=dofile('qa/lua/turret_raw.lua')()
-- What the turrets shoot at: the units of the nests, whose target types both engines give by type.
raw['unit-spawner']={['biter-spawner']={result_units={{'small-biter',{{0,1}}}}}}
raw.unit={['small-biter']={type='unit',name='small-biter'}}
raw['utility-constants']={default={default_trigger_target_mask_by_type={unit={'common','ground-unit'}}}}

local function damage(amount,kind) return {type='damage',damage={amount=amount,type=kind}} end
local function instant(...) return {type='instant',target_effects={...}} end
local function shot(delivery,count) return {type='direct',repeat_count=count,action_delivery=delivery} end
-- A turret of a mod: its type and its attack.
local function turret(kind,name,attack,fields)
  local p={type=kind,name=name,attack_parameters=attack}
  for k,v in pairs(fields or {}) do p[k]=v end
  raw[kind][name]=p
end
local function magazine(name,category,action,made_of,reach)
  raw.ammo[name]={type='ammo',ammo_category=category,ammo_type={range_modifier=reach,action=action}}
  raw.recipe[name]={ingredients={{type='item',name=made_of or 'iron-plate',amount=1}},results={{type='item',name=name,amount=1}}}
end

-- Rampant Arsenal fork 1.0.4: a shotgun turret with 12 pellets a shell.
turret('ammo-turret','ra-shotgun',{cooldown=45,range=17,turn_range=.4,damage_modifier=1.5,ammo_category='shotgun-shell'})
-- The shell of 2.1.28 sends its pellets at random places around the target; a bomb does so far around.
local function around(radius,count)
  return shot(instant{type='nested-result',action={type='area',target_entities=false,radius=radius,repeat_count=count,
    action_delivery={type='projectile',projectile='shotgun-pellet'}}})
end
magazine('shell-21','shell-21',around(2.5,12))
magazine('bomb-21','bomb-21',around(26,1000))
turret('ammo-turret','shotgun-21',{cooldown=60,range=17,ammo_category='shell-21'})
turret('ammo-turret','bomber-21',{cooldown=60,range=17,ammo_category='bomb-21'})
-- The same mod: a turret that sets down a cloud which heals, 40 health a second within 20 tiles.
raw['smoke-with-trigger']={
  ['ra-repair-cloud']={action={type='area',radius=20,action_delivery=instant(damage(-40,'healing'))},action_cooldown=60,duration=1200},
  -- The poison cloud of the base game.
  ['poison-cloud']={action={type='area',radius=11,action_delivery=instant(damage(8,'poison'))},action_cooldown=30,duration=1200}}
magazine('ra-repair-capsule','ra-capsule',shot{type='instant',source_effects={{type='create-entity',entity_name='ra-repair-cloud'}}})
turret('ammo-turret','ra-medic',{cooldown=1340,range=22,ammo_category='ra-capsule'})
magazine('poison-shell','poison-shell',shot(instant{type='create-entity',entity_name='poison-cloud'}))
turret('ammo-turret','poison-turret',{cooldown=60,range=30,ammo_category='poison-shell'})
-- Factorio+ 2.9.6: a beam draws the trail of a bullet, the damage beside it is instant.
raw.beam['fp-trail']={type='beam',name='fp-trail'}
magazine('fp-trail-magazine','fp-bullet',{type='direct',action_delivery={{type='beam',beam='fp-trail',duration=10},instant(damage(8,'physical'))}})
turret('ammo-turret','fp-minigun',{cooldown=4,range=42,min_range=4,ammo_category='fp-bullet'})
-- Bob's Warfare 2.1.0: the magazines of a category whose first by name is not the weakest.
magazine('bob-acid-bullet-magazine','bullet',{type='direct',action_delivery=instant(damage(8,'physical'),
  {type='nested-result',action={type='area',radius=2,action_delivery=instant(damage(6,'acid'))}})},'firearm-magazine')
turret('ammo-turret','bob-gun-turret-2',{cooldown=6,range=19,damage_modifier=1.25,ammo_category='bullet'})
-- Angel's Exploration 1.1.0: a turret that aims only at what carries loot.
turret('electric-turret','angels-gathering-turret',{cooldown=60,range=60,ammo_type={action=shot(instant(damage(2,'angels-gathering')))}},
  {attack_target_mask={'angels_gathering_turret_start_collecting_trigger'}})
-- Turrets that shoot only at what flies, and one that leaves out what walks.
turret('electric-turret','flak',{cooldown=60,range=60,ammo_type={action=shot(instant(damage(50,'physical')))}},{attack_target_mask={'air-unit'}})
turret('electric-turret','no-ground',{cooldown=60,range=60,ammo_type={action=shot(instant(damage(50,'physical')))}},{ignore_target_mask={'ground-unit'}})
turret('electric-turret','ground',{cooldown=60,range=60,ammo_type={action=shot(instant(damage(50,'physical')))}},{attack_target_mask={'common'}})
-- Krastorio 2 2.1.5: a turret whose shot is a script.
turret('turret','kr-tesla-coil-turret',{cooldown=60,range=20,ammo_type={action=shot(instant{type='script',effect_id='kr-tesla'})}})
-- One that only slows down, one that sends out a robot, one that heals its own side and hurts nobody.
raw.sticker.glue={type='sticker',name='glue',duration_in_ticks=60,target_movement_modifier=.5}
raw['combat-robot']={defender={type='combat-robot',name='defender'}}
turret('electric-turret','glue-turret',{cooldown=60,range=25,ammo_type={action=shot(instant{type='create-sticker',sticker='glue'})}})
turret('electric-turret','robot-turret',{cooldown=60,range=25,ammo_type={action=shot(instant{type='create-entity',entity_name='defender'})}})
turret('electric-turret','own-side',{cooldown=60,range=25,ammo_type={action={type='area',radius=5,force='same',action_delivery=instant(damage(5,'physical'),damage(-5,'physical'))}}})
magazine('lost-shell','lost-shell',shot(instant(damage(1,'physical'),{type='nested-result',action=shot{type='projectile',projectile='gone'}})))
turret('ammo-turret','lost-turret',{cooldown=60,range=25,ammo_category='lost-shell'})
turret('ammo-turret','empty-turret',{cooldown=60,range=25,ammo_category='nothing'})

local priors=require('campaign.turret_priors').build(raw)
prototypes={entity={},quality={},mod_data={['fed-turret-priors']={data=priors},
  ['fed-roles']={data={units={['fed-scout-biter-1']={role='scout',tier=1}}}}}}
script.active_mods['space-age']='2.1.28'
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
for _,kind in ipairs{'ammo-turret','electric-turret','fluid-turret','turret'} do
  for name,p in pairs(raw[kind]) do
    local a=p.attack_parameters
    prototypes.entity[name]={name=name,type=kind,attack_parameters={range=a.range or 0,min_range=a.min_range or 0,turn_range=a.turn_range or 1,
      cooldown=a.cooldown,damage_modifier=a.damage_modifier or 1}}
  end
end
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local bonus={}
local function force(open)
  local recipes={}
  for name in pairs(raw.recipe) do recipes[name]={enabled=open[name] or false} end
  return {recipes=recipes,get_ammo_damage_modifier=function(category) return bonus[category] or 0 end,
    get_turret_attack_modifier=function() return 0 end,get_gun_speed_modifier=function() return 0 end}
end
local player=force{['firearm-magazine']=true}
game={tick=0,forces={enemy=enemy,neutral={},player=player}}

local defences=require('compat.defences')
local weapons=require('compat.weapons')
local fire=require('campaign.turret_fire')
local function of(name) return prototypes.entity[name] end
local function profile(name) return weapons.profile(of(name),name,of(name).type) end
local function rate(name) return fire.rate({},name,0) end

-- The turrets of the base game and of Space Age against what 0.35 made of them: class, reach, weight in gun
-- turrets and damage a second without research. Only the rocket turret changed: 0.35 took the
-- atomic bomb, the first magazine by its name (450 a second, weight 4).
do
  for name,old in pairs{['gun-turret']={'gun',18,1,50},['laser-turret']={'laser',24,.625,30},['flamethrower-turret']={'flame',30,4,268},
      ['tesla-turret']={'tesla',30,1.25,60},['railgun-turret']={'railgun',40,4,10000*60/170},['rocket-turret']={'ammo-emplacement',36,2,100}} do
    local p=profile(name)
    assert(p.class==old[1] and defences.reach(p,name)==old[2] and defences.reach(p,name,1.5)==old[2]*1.5 and not defences.kind(name),name..' is another turret')
    assert(fire.weight({},name,0)==old[3] and math.abs(rate(name)-old[4])<1e-6,name..' fires '..rate(name)..', weight '..fire.weight({},name,0))
    assert(fire.of({},name,of(name),0).known,name..' is not known')
  end
end
print('PASS the turrets of the game keep their class, reach and fire, and a rocket turret fires rockets')

-- The magazine: the weakest a hostile force can make, a plain one before a better one, and none
-- that only a recycler gives.
do
  player.recipes['explosive-rocket'].enabled=true
  assert(rate('rocket-turret')==75,'without a rocket the turret does not take what the player can make: '..rate('rocket-turret'))
  player.recipes.rocket.enabled,player.recipes['atomic-bomb'].enabled=true,true
  assert(rate('rocket-turret')==100,'an improved rocket is taken for the plain one')
  assert(#priors.made['firearm-magazine']==1,'a recycler makes magazines')
  -- A force with better ammunition alone.
  game.forces.player=force{['uranium-rounds-magazine']=true}
  assert(rate('bob-gun-turret-2')==24*1.25*10,'the turret is loaded with what nobody can make: '..rate('bob-gun-turret-2'))
  assert(rate('gun-turret')==50,'the gun turret of the game lost its first magazine')
  game.forces.player=player
  assert(rate('bob-gun-turret-2')==62.5,'the magazine is still the first by the alphabet: '..rate('bob-gun-turret-2'))
  -- A mod that loads after this one took the recipe away: it makes nothing.
  local kept=player.recipes.rocket
  player.recipes.rocket=nil
  assert(rate('rocket-turret')==450,'the turret is not loaded with what can still be made: '..rate('rocket-turret'))
  player.recipes.rocket=kept
end
print('PASS a turret counts as loaded with the weakest magazine a player can make')

-- Pellets, clouds, light trails.
do
  assert(math.abs(rate('ra-shotgun')-12*5*1.5*60/45)<1e-9,'the pellets of a shell count '..rate('ra-shotgun'))
  assert(rate('shotgun-21')==60 and rate('bomber-21')==5,'the pellets of 2.1 count '..rate('shotgun-21')..', the shots of a bomb '..rate('bomber-21'))
  assert(rate('poison-turret')==16,'a poison cloud deals '..rate('poison-turret'))
  assert(rate('fp-minigun')==120 and fire.of({},'fp-minigun',of('fp-minigun'),0).known,'a light trail hides the damage')
  bonus['shotgun-shell']=1
  assert(math.abs(rate('ra-shotgun')-240)<1e-9,'research does not count')
  bonus={}
end
print('PASS pellets count each, a cloud deals its damage and a light trail hides none')

-- What the turrets of the mods are.
do
  local function is(kind,reach,...)
    for _,name in ipairs{...} do
      assert(defences.kind(name)==kind,name..' is '..tostring(defences.kind(name)))
      assert(defences.reach(profile(name),name)==reach,name..' reaches '..defences.reach(profile(name),name))
      local seen=fire.of({},name,of(name),0)
      if kind=='unread' then assert(not seen.known and seen.per_second==100 and fire.weight({},name,0)==2,name..' does not count as two gun turrets')
      elseif kind then assert(seen.known and seen.per_second==0,name..' fires') end
    end
  end
  is('support',0,'ra-medic','own-side')
  is('none',0,'angels-gathering-turret','flak','no-ground','empty-turret')
  is('hinder',25,'glue-turret')
  is('unread',25,'robot-turret','lost-turret')
  is('unread',20,'kr-tesla-coil-turret')
  is(nil,60,'ground')
  -- What was seen firing is known.
  local seen=fire.of({fire={['kr-tesla-coil-turret']={rate=70,tick=0}}},'kr-tesla-coil-turret',of('kr-tesla-coil-turret'),0)
  assert(seen.known and seen.per_second==70)
end
print('PASS healers, collectors and turrets against aircraft are no guns, and a script counts as two')

-- A rate observed is that of the class for the turrets of the game, as every save holds it, and of the
-- name for all others: what a medic does says nothing about a sniper.
do
  for name,key in pairs{['gun-turret']='gun',['laser-turret']='laser',['flamethrower-turret']='flame',['tesla-turret']='tesla',
      ['railgun-turret']='railgun',['rocket-turret']='rocket-turret',['ra-shotgun']='ra-shotgun',flak='flak'} do
    assert(defences.key(name,of(name))==key,name..' is filed as '..defences.key(name,of(name)))
    assert(defences.rated(key))
  end
  assert(defences.key('stone-wall',{type='wall'})=='wall' and defences.key('chest',{type='container'})=='unknown')
  assert(not defences.rated('ammo-emplacement') and not defences.rated('gone-turret'),'a rate nobody reads is kept')
  local book={fire={['ra-shotgun']={rate=500,tick=0}}}
  assert(fire.rate(book,'ra-shotgun',0)==500 and fire.rate(book,'bob-gun-turret-2',0)==62.5,'two turrets of a type share a rate')
  -- 24 kinds at most, the oldest goes first, of two as old the first by name.
  local rates={}
  for i=1,24 do rates[string.format('t%02d',i)]={rate=1,tick=100+i} end
  rates.t05.tick,rates.t04.tick=50,50
  defences.bound_rates(rates)
  assert(rates.t04 and rates.t05)
  rates.new={rate=1,tick=200}
  defences.bound_rates(rates)
  assert(not rates.t04 and rates.t05 and rates.new)
end
print('PASS a turret of a mod has a rate of its own, and a book holds 24 of them')

-- Guns nobody can keep out of: by the range of the prototype alone, so that no turret of the game is one of
-- them at any quality. What a scout can keep out of follows from how far it sees.
do
  turret('electric-turret','kr-laser-artillery-turret',{cooldown=120,range=224,min_range=32})
  prototypes.entity['kr-laser-artillery-turret']={name='kr-laser-artillery-turret',type='electric-turret',attack_parameters={range=224,min_range=32,turn_range=1}}
  prototypes.entity['kr-rocket-turret']={name='kr-rocket-turret',type='ammo-turret',attack_parameters={range=80,min_range=35,turn_range=1/7}}
  local list={{id=1,name='railgun-turret',reach=100},{id=2,name='kr-laser-artillery-turret',reach=224},{id=3,name='gone-turret',reach=300},
    {id=4,name='kr-rocket-turret',reach=80}}
  local function ids(limit)
    local out={}
    for i,t in ipairs(defences.avoidable(list,limit)) do out[i]=t.id end
    return table.concat(out,',')
  end
  assert(defences.wave_reach==64 and ids(64)=='1,3' and ids(80)=='1,3,4' and ids(224)=='1,2,3,4','the guns to plan by are '..ids(64))
  assert(defences.scout_reach(40)==92 and defences.scout_reach(80)==63 and defences.scout_reach(100)==83)
  -- The base keeps a gap that nothing else covers, and a scout is told of the guns it can keep out of.
  local line_notes,trip_caution=require('field.line_notes'),require('field.trip_caution')
  local book={defenses={{id=2,name='kr-laser-artillery-turret',position={x=0,y=0},reach=224,seen=5}},
    weak_points={{id='100,0',position={x=100,y=0},span=30,seen=1}},traps={{position={x=100,y=0},seen=1,lost=5}},
    line_ends={{id='e',position={x=100,y=0},heading=180,open=74,seen=1}}}
  line_notes.close_gaps(book)
  line_notes.close_ends(book)
  line_notes.open_traps(book,function() return 3 end)
  assert(#book.weak_points==1 and #book.line_ends==1 and #book.traps==0,'a gun that covers the country closes a gap or guards a trap')
  local looked={}
  require('field.intelligence').note_open_traps(looked,{defenses={},traps={{position={x=0,y=0},seen=1,lost=5}}},
    {type='unit',name='small-biter',position={x=0,y=0},prototype={vision_distance=36}},9,book.defenses)
  assert(looked.open_traps,'a gun that covers the country guards a trap that a unit looks at')
  local scout={type='unit',name='fed-scout-biter-1',position={x=0,y=0},prototype={vision_distance=40}}
  local rows={}
  for i,t in ipairs(list) do rows[i]={id=t.id,name=t.name,position={x=300,y=0},reach=t.reach,seen=0} end
  local told=trip_caution.known({defenses=rows},0,scout,8,{standing={true,true,true,true}})
  assert(#told==3 and told[2].id==3 and told[3].id==4,'the scout keeps out of what it cannot')
  local t={turrets={}}
  rows.sight=40
  trip_caution.party_sight({caution=t},rows)
  assert(#t.turrets==3,'the scout took the artillery over from a look')
  t.turrets,t.margin={},8
  trip_caution.sight({caution=t},rows,{x=0,y=0})
  assert(#t.turrets==3,'the scout took the artillery over on its way')
  assert(#trip_caution.of_base{defenses=rows}.turrets==2,'settlers keep out of what they cannot')
end
print('PASS a gun nobody can keep out of closes no gap and no way')

-- A longer reach by ammunition is learned from hits: a cannon of Rampant Arsenal (fork 1.0.4) has shells
-- that carry 1.25 times as far, and a shell of another mod may carry half as far again.
do
  magazine('cannon-shell','cannon-shell',shot(instant(damage(200,'physical'))),nil,1.25)
  magazine('explosive-cannon-shell','cannon-shell',shot(instant(damage(180,'physical'))))
  magazine('big-shell','cannon-shell',shot(instant(damage(200,'physical'))),nil,1.5)
  turret('ammo-turret','ra-cannon',{cooldown=150,range=28,min_range=10,ammo_category='cannon-shell'})
  -- What strays, each by a type of damage of its own: a shell for one target and one in a direction do not, nor do
  -- pellets that scatter.
  local function carrier(name,kind,fields)
    local p={type='projectile',name=name,action=shot(instant(damage(9,kind)))}
    for k,v in pairs(fields or {}) do p[k]=v end
    raw.projectile[name]=p
  end
  carrier('straight','straight',{direction_only=true})
  carrier('homing','homing')
  carrier('turning','turning',{turn_speed=.003})
  carrier('split','split')
  raw.sticker.venom={type='sticker',name='venom',duration_in_ticks=60,damage_per_tick={amount=1,type='venom'}}
  raw.fire.tar={type='fire',name='tar',damage_per_tick={amount=1,type='tar'}}
  raw['smoke-with-trigger'].spores={action=shot(instant(damage(3,'spores'))),action_cooldown=30,duration=1200}
  raw.beam.ray={type='beam',name='ray',action=shot(instant(damage(4,'ray')))}
  raw['delayed-active-trigger']={fuse={type='delayed-active-trigger',name='fuse',action=shot(instant(damage(4,'fuse')))}}
  local function flies(name) return {type='projectile',projectile=name} end
  magazine('stray-shell','cannon-shell',{shot(flies('straight')),shot(flies('homing')),shot({type='beam',beam='ray',duration=30}),
    shot({type='delayed',delayed_trigger='fuse'}),
    shot(instant(damage(1,'physical'),{type='create-sticker',sticker='venom'},{type='create-fire',entity_name='tar'},
      {type='create-smoke',entity_name='spores'},{type='nested-result',action=shot(flies('split'))},
      {type='nested-result',action={type='area',radius=4,action_delivery=instant(damage(5,'blast'))}},
      {type='nested-result',action={type='area',radius=2,target_entities=false,action_delivery=instant(damage(5,'scatter'))}}))})
  magazine('guided-shell','cannon-shell',shot(flies('turning')))
  raw.ammo['guided-shell'].ammo_type.target_type='position'
  raw.projectile.thrown={type='projectile',name='thrown',action=shot(instant(damage(9,'thrown')))}
  magazine('thrown-shell','cannon-shell',shot(flies('thrown')))
  raw.ammo['thrown-shell'].ammo_type.target_type='direction'
  local built=require('campaign.turret_priors').build(raw)
  local lengths=built.lengths
  assert(#lengths['ra-cannon']==2 and lengths['ra-cannon'][1]==1.25 and lengths['ra-cannon'][2]==1.5
    and lengths['rocket-turret'][1]==1.5 and not lengths['gun-turret'],'the factors of the ammunition')
  local function types(name)
    local list={}
    for kind in pairs(built.stray[name]) do list[#list+1]=kind end
    table.sort(list)
    return table.concat(list,' ')
  end
  assert(types('ra-cannon')=='blast fuse homing ray spores tar turning venom','what strays from a cannon is '..types('ra-cannon'))
  assert(types('rocket-turret')=='explosion' and not built.stray['gun-turret'],'a rocket does not follow its target: '..types('rocket-turret'))
  priors.lengths,priors.stray=lengths,built.stray
  prototypes.entity['ra-cannon']={name='ra-cannon',type='ammo-turret',attack_parameters={range=28,min_range=10,turn_range=1}}
  local function gun(name,quality)
    return {name=name,type='ammo-turret',prototype=of(name),position={x=0,y=0},quality=quality and {range_multiplier=quality}}
  end
  local notes,tick={},0
  local function felt(name,factor,at) return {[name]={factor=factor,tick=at or 0}} end
  -- Another shot each time, unless told how long after the last hit.
  local function hit(name,off,known,quality,after,kind)
    tick=tick+(after or 120)
    defences.hit(notes,known,{cause=gun(name,quality),entity={position={x=off,y=0}},tick=tick,damage_type={name=kind or 'physical'}})
    return notes.reaches and notes.reaches[name] and notes.reaches[name].factor,notes.far and notes.far[name] and notes.far[name].factor
  end
  -- A hit near the reach known, one from beyond every ammunition and one of a gun without longer ammunition prove
  -- nothing, nor does damage that strays: an explosive rocket follows a unit that walks off to 50 tiles.
  for _=1,2 do
    assert(not (hit('ra-cannon',31.4)),'a hit near the reach known lengthens it')
    assert(not (hit('ra-cannon',42.1)),'a hit from beyond every ammunition lengthens the reach')
    assert(not (hit('gun-turret',40)),'a gun without longer ammunition learned some')
    assert(not (hit('rocket-turret',50,nil,nil,nil,'explosion')),'a rocket that followed a unit lengthens the reach')
    assert(not (hit('ra-cannon',35,nil,nil,nil,'blast')),'a blast beside its target lengthens the reach')
  end
  assert(not notes.far,'they count as a first hit')
  -- All hits of one shot are one.
  local reach,far=hit('ra-cannon',31.6)
  assert(not reach and far==1.25,'one hit is enough')
  reach,far=hit('ra-cannon',35,nil,nil,0)
  assert(not reach and far==1.25,'one shot that hits twice proves a reach')
  reach,far=hit('ra-cannon',35,nil,nil,119)
  assert(not reach and far==1.25,'a shell that may still have flown proves a reach')
  reach,far=hit('ra-cannon',35,nil,nil,1)
  assert(reach==1.25 and not far,'the second shot does not prove the reach')
  -- What the base knows needs no proof, and quality lengthens the reach by itself.
  notes={}
  hit('ra-cannon',31.4,felt('ra-cannon',1.25))
  hit('ra-cannon',35,nil,1.25)
  assert(not notes.far,'a hit within the reach known counts')
  -- Of two hits the lesser one is proven, and the longer one still wants another.
  for _,offs in ipairs{{40,34},{34,40}} do
    notes={}
    hit('ra-cannon',offs[1])
    reach,far=hit('ra-cannon',offs[2])
    assert(reach==1.25 and far==1.5,'two hits proved '..tostring(reach)..' and left '..tostring(far))
    reach,far=hit('ra-cannon',41)
    assert(reach==1.5 and not far)
  end
  -- Who reads the sightings multiplies, and leaves them as they are. A list holds 24 kinds.
  local filed={{id=1,name='rocket-turret',reach=36,seen=0},{id=2,name='gun-turret',reach=18,seen=0}}
  assert(defences.felt(filed)==filed,'nothing felt copied the list')
  local read=defences.felt(filed,felt('rocket-turret',1.25),felt('rocket-turret',1.5))
  assert(read[1].reach==54 and read[1].id==1 and read[2]==filed[2] and filed[1].reach==36,'the reach read is '..read[1].reach)
  assert(defences.planned{defenses=filed,reaches=felt('rocket-turret',1.5)}[1].reach==54)
  -- What was felt holds for 36,000 ticks, as long as a sighting; the first hit of two as well.
  assert(defences.memory==require('field.bases').memory_ticks)
  game.tick=36000
  assert(defences.felt(filed,felt('rocket-turret',1.5))[1].reach==54)
  game.tick=36001
  assert(defences.felt(filed,felt('rocket-turret',1.5))[1].reach==36 and defences.felt(filed,nil,felt('rocket-turret',1.5))[1].reach==36,'a reach felt holds for good')
  notes,tick={},36001
  notes.far=felt('ra-cannon',1.25)
  reach,far=hit('ra-cannon',35)
  assert(not reach and far==1.25 and notes.far['ra-cannon'].tick==36121,'a hit of long ago is the first of two')
  -- A new proof renews it, and nothing less: a hit the gun alone explains, or one that proves a shorter reach.
  notes,tick={},36001
  local book=felt('ra-cannon',1.25,30000)
  hit('ra-cannon',31.4,book)
  assert(not notes.far)
  hit('ra-cannon',34,book)
  hit('ra-cannon',34,book)
  local again=notes.reaches['ra-cannon']
  assert(again.factor==1.25 and again.tick==36361 and not notes.far,'a new proof does not renew the reach')
  -- A list takes over the later proof, the longer reach, and nothing that no longer holds.
  local function taken(held,new)
    local holder={reaches=held}
    defences.learn(holder,new)
    local row=holder.reaches and holder.reaches['ra-cannon']
    return row and row.factor..'@'..row.tick
  end
  assert(taken(book,notes.reaches)=='1.25@36361' and taken(felt('ra-cannon',1.25,36361),felt('ra-cannon',1.25,30000))=='1.25@36361')
  assert(taken(felt('ra-cannon',1.5,30000),notes.reaches)=='1.5@30000' and taken(felt('ra-cannon',1.25,36361),felt('ra-cannon',1.5,30000))=='1.5@30000')
  assert(taken(felt('ra-cannon',1.5),notes.reaches)=='1.25@36361','what no longer holds keeps out a new proof')
  assert(taken(nil,felt('ra-cannon',1.5))==nil,'what no longer holds is taken over')
  game.tick=0
  -- 24 kinds at most: the oldest goes.
  local many={}
  for i=1,30 do many[string.format('t%02d',i)]={factor=1.25,tick=i} end
  local holder={}
  defences.learn(holder,many)
  assert(table_size(holder.reaches)==24 and holder.reaches.t30 and holder.reaches.t07 and not holder.reaches.t06)
  local row=felt('rocket-turret',1.5)
  local told=defences.reaches_of(filed,{['rocket-turret']=row['rocket-turret'],other=row['rocket-turret']})
  assert(told['rocket-turret']==row['rocket-turret'] and not told.other and not defences.reaches_of(filed,{other=row['rocket-turret']}))
  -- A scout is told, and what it sees or felt on its way it reads in the same way.
  local trip_caution=require('field.trip_caution')
  local scout={type='unit',name='fed-scout-biter-1',position={x=0,y=0},prototype={vision_distance=80}}
  local sighting={id=1,name='rocket-turret',position={x=70,y=0},reach=36,seen=0}
  local book={defenses={sighting},reaches=felt('rocket-turret',1.5)}
  local caution=trip_caution.of_party(book,0,scout,{x=0,y=50},{standing={true}})
  assert(caution.turrets[1].reach==54 and caution.reaches~=book.reaches and caution.reaches['rocket-turret'].factor==1.5,'the party was not told of the longer reach')
  for _,case in ipairs{{caution,{}},{{turrets={},margin=8},{reaches=felt('rocket-turret',1.5)}}} do
    local t,party=case[1],case[2]
    t.turrets,party.caution={},t
    trip_caution.party_sight(party,{sight=80,sighting})
    assert(t.turrets[1].reach==54 and sighting.reach==36,'the party sees the turret with its short reach')
  end
end
print('PASS two shots from beyond its reach teach how far a turret fires, stray damage does not')

-- What a unit sees of them: a healer stands over a building and guards nothing, and the turrets a
-- mod keeps in a force of its own are part of a machine until one of them hits a unit.
do
  local contacts=require('field.contact_map')
  local front_key=dofile('qa/lua/front_key.lua')
  local standing={}
  local surface={name='nauvis',find_entities_filtered=function(q)
    local list={}
    for _,e in ipairs(standing) do
      for _,owner in ipairs(q.force or {e.force}) do if owner==e.force then list[#list+1]=e end end
    end
    return list
  end}
  local function put(name,kind,x,owner)
    local e={unit_number=100+#standing,name=name,type=kind,prototype=of(name) or {name=name,type=kind},position={x=x,y=0},force=owner,force_index=owner.index,
      surface=surface,valid=true,destructible=true,health=100}
    standing[#standing+1]=e
    return e
  end
  local scout={type='unit',name='small-biter',force=enemy,surface=surface,position={x=0,y=0},valid=true,prototype={vision_distance=30}}
  enemy.index,player.index,player.players=1,2,{}
  local inner,settlers={index=3,players={}},{index=4,players={{}}}
  storage={fed_combat={}}
  game.forces.inner,game.forces.settlers=inner,settlers
  local panel=put('solar-panel','solar-panel',10,player)
  put('ra-medic','ammo-turret',12,player)
  assert(select(3,front_key(scout,panel))==0,'a healer guards the building beside it')
  put('kr-laser-artillery-turret','electric-turret',50,player)
  scout.position.x,scout.prototype.vision_distance=15,36
  assert(select(3,front_key(scout,panel))==0,'what covers the whole country guards the building')
  scout.position.x,scout.prototype.vision_distance=0,30
  put('gun-turret','ammo-turret',12,player)
  assert(select(3,front_key(scout,panel))==1,'the gun beside it guards nothing')
  local hidden=put('kr-tesla-coil-turret','turret',14,inner)
  put('gun-turret','ammo-turret',14,settlers)
  local function scanned() return #contacts.turrets(scout,30,64) end
  assert(scanned()==5,'the scan shows '..scanned()..' of the player and of another force with players')
  contacts.fired(storage.fed_combat,hidden)
  assert(scanned()==6 and storage.fed_combat.fought[3] and not storage.fed_combat.fought[2],'a turret that hit a unit is still hidden')
  -- A battle asks this for every shot: a force is judged once in a tick, and anew in the next one.
  storage.fed_combat.fought=nil
  game.tick=game.tick+1
  contacts.fired(storage.fed_combat,hidden)
  assert(storage.fed_combat.fought[3] and contacts.player_defense(hidden),'a force that fired before is not asked again')
  local cease=enemy.get_cease_fire
  enemy.get_cease_fire=function(force) return force==inner end
  game.tick=game.tick+1
  assert(not contacts.player_defense(hidden),'a turret under a cease fire is one of a foe')
  enemy.get_cease_fire=cease
end
print('PASS a healer guards nothing, and the turrets of a machine count once they hit a unit')

-- A wall that heals itself, as the mending wall of Rampant Arsenal (fork 1.0.4), 1000 health and 1 a
-- tick, takes the longer to tear down, and never falls to units that do not hurt it faster.
do
  local order=require('campaign.target_order')
  local function felled(healing,count,attack)
    local units={}
    for i=1,count do
      units[i]={name='small-biter',prototype={attack_parameters={cooldown=35,damage_modifier=1,
        ammo_type={action={{type='direct',action_delivery={instant(damage(7,'physical'))}}}}}}}
    end
    return order.felling(units)({get_max_health=function() return 1000 end,tile_width=1,tile_height=1,healing_per_tick=healing,
      attack_parameters=attack})
  end
  -- Twelve small biters get at a wall and deal 144 a second.
  assert(math.abs(felled(nil,12)-1000/144*60)<1e-6 and math.abs(felled(1,12)-1000/84*60)<1e-6,'the wall falls in '..tostring(felled(1,12)))
  assert(felled(1,6) and not felled(1,5),'a wall that heals 60 a second falls to 60 a second')
  assert(not felled(3,40),'more biters than get at it tear down what heals faster')
  -- On Factorio 2.0 the engine heals a turret, but no wall.
  local base=script.active_mods.base
  script.active_mods.base,package.loaded['campaign.target_order']='2.0.77',nil
  order=require('campaign.target_order')
  assert(felled(3,40)==felled(nil,40) and felled(1,12)==felled(nil,12),'a wall heals on 2.0')
  assert(not felled(3,40,{range=18}),'a turret does not heal on 2.0')
  script.active_mods.base,package.loaded['campaign.target_order']=base,nil
end
print('PASS a wall that heals itself takes longer to tear down, or never falls')
