-- A mod nobody made, with enemies of its own: two nests, six animals, a spawner that owns nobody and a turret of the enemy.
local function copy(kind,from,name,fields)
  local p=table.deepcopy(data.raw[kind][from])
  p.name=name
  for key,value in pairs(fields or {}) do p[key]=value end
  data:extend{p}
  return p
end
local function bite(amount)
  return {type='direct',action_delivery={type='instant',target_effects={{type='damage',damage={amount=amount,type='physical'}}}}}
end
local function slots(count) return {destroy_when_commands_fail=true,allow_try_return_to_spawner=true,size_in_group=count} end

copy('unit','big-biter','qa-snapper',{max_health=600,ai_settings=slots(2)}).attack_parameters.ammo_type.action=bite(60)
copy('unit','big-spitter','qa-lobber',{max_health=250})
-- What it does to a building nobody can read: it only bursts as it dies.
copy('unit','medium-biter','qa-burster',{max_health=100,dying_trigger_effect={type='nested-result',action={type='area',radius=3,
  action_delivery={type='instant',target_effects={{type='damage',damage={amount=40,type='explosion'}}}}}}}).attack_parameters.ammo_type.action=bite(8)
-- It blows itself up beside what it attacks, and harms everybody around, its own side too.
local function blast(radius,amount,force)
  return {type='area',radius=radius,force=force,action_delivery=bite(amount).action_delivery}
end
data:extend{{type='projectile',name='qa-charge',flags={'not-on-map'},acceleration=0,direction_only=true,
  final_action={blast(2,1000,'same'),blast(8,100),blast(4,300)}}}
copy('unit','medium-biter','qa-blaster',{max_health=1000}).attack_parameters.ammo_type={category='melee',target_type='direction',
  action={type='direct',action_delivery={type='projectile',projectile='qa-charge',starting_speed=1,max_range=0}}}
copy('unit','behemoth-biter','qa-giant',{max_health=60000,ai_settings=slots(4)})
copy('unit','small-biter','qa-mute',{max_health=30}).attack_parameters.ammo_type.action={type='direct',action_delivery={type='instant',
  target_effects={{type='create-explosion',entity_name='explosion-hit'}}}}

local function hatches(names)
  local list={}
  for i,name in ipairs(names) do list[i]={name,{{0,.3},{1,.3}}} end
  return list
end
copy('unit-spawner','biter-spawner','qa-hive',{result_units=hatches{'qa-snapper','qa-giant','qa-mute'}})
-- A nest twice as wide as those of the game.
copy('unit-spawner','spitter-spawner','qa-spire',{result_units=hatches{'qa-lobber','qa-burster'},collision_box={{-4.5,-4},{4.5,4}},
  map_generator_bounding_box={{-5.5,-5},{5.5,5}},
  selection_box={{-4.5,-4},{4.5,4}}})
copy('unit-spawner','biter-spawner','qa-helper',{result_units=hatches{'qa-snapper'},max_count_of_owned_units=0,max_friends_around_to_spawn=0})
copy('ammo-turret','gun-turret','qa-infected-turret')
