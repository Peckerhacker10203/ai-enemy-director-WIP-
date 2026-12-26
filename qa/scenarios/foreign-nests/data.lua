-- A mod nobody made, with enemies of its own: two nests, five animals, a spawner that owns nobody and a turret of the enemy.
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
