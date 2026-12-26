-- Turret damage priors (spec 5.2.14 point 4, ruling T19-priors), built at
-- data-final-fixes into the fed-turret-priors mod-data. The runtime does not
-- expose reliably what a shot deals by beam, stream or chain: the
-- laser turret's beam, the flamethrower turret's fire stream, the Tesla
-- turret's lightning, the light trail a mod gives a bullet. This table reads
-- it from data.raw once, after every other mod's data stage, so every machine
-- builds the same table from the same prototypes.
--
-- * Which turrets: every turret, electric-turret and fluid-turret whose
--   attack parameters carry their own ammunition (ammo_type) has a row in
--   turrets. An ammo turret has one in magazines for every magazine of its
--   categories whose damage the walk reads to the end.
-- * One shot: the damage effects its ammunition's action reaches, through
--   nested results and the carriers its deliveries name (projectile and
--   artillery projectile action and final action, a stream's initial action
--   and action, a beam's action, a delayed trigger's action), at most 6
--   levels deep, each carrier once. Each damage effect counts once per shot
--   against the target it hits: an area that also hits other members is not
--   multiplied, and a chain only jumps on to others. A beam whose action the
--   engine triggers automatically hits once per damage interval of its
--   duration, a stream once per particle it spawns before the next shot;
--   otherwise once per shot. A direct action hits as often as it repeats, by
--   its probability: a shotgun shell counts all its pellets. So does an action that sends its shots at
--   random places within 3 tiles of the target, as the shells of 2.1 do. The shots of a wider area
--   or a cluster spread, and count once.
-- * What is no damage: a negative one heals, and one for the turret's own
--   side, or for a target that no unit of the nests is, hurts none of them.
-- * Burning: a sticker the shot leaves on its target deals its damage at its
--   interval, and a fire on the ground under it every tick, until the next
--   shot or their own end. While the turret keeps firing, the fire burns at
--   its full multiplier when its fuel grows faster than it decays.
--   Measured in both engines (qa/scenarios/engine-calls): a flamethrower
--   turret deals 265 damage a second to one target that stands, 90 by the
--   stream, 100 by the sticker and the rest by the fire. A cloud the shot
--   leaves acts at its interval in the same way.
-- * Uncertain: a walk that misses a part (a delivery type it does not
--   follow, a carrier data.raw does not hold, results nested deeper than 6
--   levels) marks the row, and the runtime takes its prior as unknown.
-- * Modifiers: the attack's damage_modifier, and a fluid turret's first
--   fluid's damage_modifier. Quality is ignored: the prior is the normal
--   quality's.
--
-- * Kinds: a turret that deals no damage the walk finds is none that shoots.
--   It is 'none' (it does nothing to a unit, or does not aim at units),
--   'support' (it heals), 'hinder' (it slows them down) or 'unread' (a script,
--   a robot or a mine it sets down may hurt them, or the walk missed a part).
-- * Stray damage: what a shot does elsewhere than at the place the turret aimed at. A rocket follows
--   its target, a sticker and a beam stay on it, a blast reaches beyond it, and fires and clouds wait for
--   whoever comes. Hits of these types of damage say nothing about how far the turret fires.
-- * Better ammunition: a magazine that is only made out of another one of the same turret
--   improves on it, as an explosive rocket on a rocket. The plain one is what a turret is judged by.
--
-- Shape: {turrets={[name]={hits={{amount, type}}, cooldown, category,
-- uncertain=true|nil}}, magazines={[name]={{item, hits, cooldown, category, improved=true|nil}}}, by item,
-- kinds={[name]=kind}, made={[item]={recipe}} for the items of the magazines,
-- lengths={[name]={factor}}, how many times as far as the ammo turret the ammunition that lengthens
-- its reach carries, the least first}, stray={[name]={[damage type]=true}} for the same turrets,
-- fences={name}, the small buildings that hurt who hits them, by name};
-- category is the attack's ammo category (nil without
-- one), which the runtime uses for the hostile force's ammo damage modifier.
--
-- The data stage asks the same walk what else players may fire at the units (loads), for the
-- types that animals adapt to (damage_types) and for what a defence can be built of (brood_catalog).
local families=require('compat.enemy_families')
local priors={depth=6}

local TYPES={'turret','electric-turret','fluid-turret'}
-- What a shot may set down that hurts by itself, and how much nobody can read here.
local HELPERS={'combat-robot','land-mine','unit','turret','ammo-turret','electric-turret','fluid-turret'}
-- How far shots at random places may spread and still count as pellets for one target.
local NARROW=3
local SETS_DOWN={['create-entity']=true,['create-smoke']=true}
-- What a shot leaves on its target or on the ground.
local STAYS={['create-sticker']=true,['create-fire']=true,['create-entity']=true,['create-smoke']=true}
-- The forces an action may name whose side the turret is on.
local OWN={same=true,friend=true,ally=true}
local CARRIERS={projectile={'projectile',{'action','final_action'}},artillery={'artillery-projectile',{'action','final_action'}},
  stream={'stream',{'initial_action','action'}},beam={'beam',{'action'}},
  delayed={'delayed-active-trigger',{'action'}}}
local NAMES={projectile='projectile',artillery='projectile',stream='stream',beam='beam',delayed='delayed_trigger'}

-- A data-stage field that holds one item or an array of them, as an array.
local function list(x)
  if x==nil then return {} end
  if x[1]==nil then return {x} end
  return x
end

-- The target types of what the turrets shoot at: the units that the nests of Nauvis hatch.
local function prey(raw)
  local constants=raw['utility-constants'] and raw['utility-constants'].default
  local usual=constants and constants.default_trigger_target_mask_by_type
  usual=usual and usual.unit or {'common','ground-unit'}
  local mask={}
  for _,nest in pairs(families.nests(raw)) do
    for _,name in ipairs(nest.units) do
      local unit=(raw.unit or {})[name]
      for _,flag in ipairs(unit and unit.trigger_target_mask or usual) do mask[flag]=true end
    end
  end
  return mask
end

-- Whether a list of target types names one of the set.
function priors.aims(list,targets)
  for _,flag in ipairs(list or {}) do
    if targets[flag] then return true end
  end
  return false
end

-- How an ammunition item is fired by a turret: its mode for turrets, else its usual one.
function priors.turret_mode(ammo)
  local usual
  for _,mode in ipairs(list(ammo.ammo_type)) do
    if mode.source_type=='turret' then return mode end
    if not mode.source_type or mode.source_type=='default' then usual=mode end
  end
  return usual
end

-- The shots a beam delivery deals: one per damage interval of its duration
-- when its action triggers automatically, else one.
local function beam_shots(beam,delivery)
  if not (beam.action_triggered_automatically and beam.damage_interval and delivery.duration) then return 1 end
  return math.max(1,math.floor(delivery.duration/beam.damage_interval))
end

-- The particles a stream spawns per shot: one per interval until the next
-- shot, or until its timeout when that comes first.
local function particles(stream,cooldown)
  local interval=stream.particle_spawn_interval or 0
  if interval<=0 then return 1 end
  return math.max(1,math.min(cooldown,stream.particle_spawn_timeout or cooldown)/interval)
end

-- What the walk finds of a shot: its hits, how many times each of them hits (times), and whether it heals, slows, hurts in a way nobody
-- can read (unread), or was not read to the end (uncertain); the types of its stray damage; how much it deals to its own side (own) and to
-- everybody around where it lands (around).
local function new_shot(cooldown,targets) return {hits={},times={},visited={},cooldown=cooldown,prey=targets,stray={},own=0,around=0} end

-- The hits the walk found since there were so many do not tell where the turret aimed.
local function strays(shot,since)
  for i=since+1,#shot.hits do shot.stray[shot.hits[i].type]=true end
end

-- One damage of the shot, so many times.
local function hit(shot,damage,times)
  if damage.amount<0 then shot.heals=true
  elseif damage.amount>0 and times>0 then
    shot.hits[#shot.hits+1]={amount=damage.amount*times,type=damage.type}
    shot.times[#shot.hits]=times
  end
end

-- The damage a prototype of the kind deals over its time per shot, once for
-- each; one data.raw does not hold makes the shot uncertain.
local function burn(raw,kind,name,shot,times)
  local proto=raw[kind] and raw[kind][name]
  if not proto then
    shot.uncertain=true
    return
  end
  local key=kind..'/'..name
  if (proto.target_movement_modifier or proto.target_movement_modifier_from or 1)<1 then shot.slows=true end
  if not proto.damage_per_tick or shot.visited[key] then return end
  shot.visited[key]=true
  hit(shot,proto.damage_per_tick,times(proto))
end

-- The damages of a sticker and of a ground fire per shot of the cooldown.
local function sticker_times(cooldown)
  return function(sticker) return math.min(cooldown,sticker.duration_in_ticks)/(sticker.damage_interval or 1) end
end
local function fire_times(cooldown)
  return function(fire)
    local grows=(fire.damage_multiplier_increase_per_added_fuel or 0)>(fire.damage_multiplier_decrease_per_tick or 0)*cooldown
    return math.min(cooldown,fire.initial_lifetime or 300)*(grows and fire.maximum_damage_multiplier or 1)
  end
end

-- The damage of the hits of the shot since there were so many.
local function dealt(shot,since)
  local sum=0
  for i=since+1,#shot.hits do sum=sum+shot.hits[i].amount end
  return sum
end

local walk
-- What the shot sets down at its end: a cloud acts from there at its interval, until the next
-- shot or its own end; a helper hurts by itself.
local function sets_down(raw,name,shot,depth,times)
  local cloud=raw['smoke-with-trigger'] and raw['smoke-with-trigger'][name]
  for _,kind in ipairs(HELPERS) do shot.unread=shot.unread or raw[kind]~=nil and raw[kind][name]~=nil end
  if not (cloud and cloud.action) or shot.visited['cloud/'..name] then return end
  shot.visited['cloud/'..name]=true
  local lasts=math.min(shot.cooldown,cloud.duration or shot.cooldown)
  walk(raw,cloud.action,shot,depth+1,times*math.max(1,lasts/math.max(1,cloud.action_cooldown or 0)))
end

local function effects(raw,items,shot,depth,times)
  for _,effect in ipairs(list(items)) do
    local before=#shot.hits
    if effect.type=='damage' and effect.damage then hit(shot,effect.damage,times)
    elseif shot.landing and STAYS[effect.type] then shot.unread=true
    elseif effect.type=='create-sticker' then burn(raw,'sticker',effect.sticker,shot,sticker_times(shot.cooldown))
    elseif effect.type=='create-fire' then burn(raw,'fire',effect.entity_name,shot,fire_times(shot.cooldown))
    elseif effect.type=='nested-result' then walk(raw,effect.action,shot,depth+1,times)
    elseif effect.type=='script' then shot.unread=true
    elseif SETS_DOWN[effect.type] and effect.entity_name then sets_down(raw,effect.entity_name,shot,depth,times) end
    if STAYS[effect.type] then strays(shot,before) end
  end
end

-- What the delivery sends out goes after its target: a beam and a delayed trigger always, a projectile that can turn,
-- and one the turret fires at a unit and not in a direction or at a place.
local function follows(shot,delivery,proto,depth)
  if delivery.type=='beam' or delivery.type=='delayed' then return true end
  return delivery.type=='projectile' and ((proto.turn_speed or 0)>0 or depth==0 and shot.at_unit and not proto.direction_only)
end

-- The damage hits the trigger reaches, times the shot count, into the
-- shot's hits; a part it cannot follow makes the shot uncertain. Carriers
-- are visited by type and name.
walk=function(raw,trigger,shot,depth,times)
  if trigger==nil then return end
  if depth>priors.depth then
    shot.uncertain=true
    return
  end
  for _,item in ipairs(list(trigger)) do
    local own,times,before=shot,times,#shot.hits
    -- An action for the turret's own side, or for targets no unit is, does nothing to a unit.
    if OWN[item.force] or item.trigger_target_mask and not priors.aims(item.trigger_target_mask,shot.prey) then
      shot=new_shot(shot.cooldown,shot.prey)
    end
    if item.type=='direct' or item.target_entities==false and (item.radius or 0)<=NARROW then times=times*(item.repeat_count or 1)*(item.probability or 1) end
    for _,delivery in ipairs(list(item.action_delivery)) do
      effects(raw,delivery.target_effects,shot,depth,times)
      for _,effect in ipairs(list(delivery.source_effects)) do
        if SETS_DOWN[effect.type] and effect.entity_name and not shot.landing then sets_down(raw,effect.entity_name,shot,depth,times) end
      end
      local carrier=CARRIERS[delivery.type]
      local name=carrier and delivery[NAMES[delivery.type]]
      local proto=name and raw[carrier[1]] and raw[carrier[1]][name]
      if proto then
        local key=carrier[1]..'/'..name
        if not shot.visited[key] then
          shot.visited[key]=true
          local n,since=times,#shot.hits
          if delivery.type=='beam' then n=times*beam_shots(proto,delivery)
          elseif delivery.type=='stream' and not shot.landing then n=times*particles(proto,shot.cooldown) end
          for _,field in ipairs(carrier[2]) do walk(raw,proto[field],shot,depth+1,n) end
          if follows(shot,delivery,proto,depth) then strays(shot,since) end
        end
      elseif delivery.type~='instant' and delivery.type~='chain' then shot.uncertain=true end
    end
    own.heals=own.heals or shot.heals
    if item.type=='area' then
      if OWN[item.force] then own.own=own.own+dealt(shot,0)
      elseif shot==own then own.around=own.around+dealt(own,before) end
    end
    shot=own
    if item.type=='area' and item.target_entities~=false then strays(shot,before) end
  end
end

-- The shot of the ammunition as the turret fires it, its hits times the factor. landing: only what it deals as it lands,
-- once, and not what it leaves behind.
local function shot_of(raw,ammo_type,cooldown,targets,factor,landing)
  local shot=new_shot(cooldown,targets)
  shot.landing=landing
  shot.at_unit=(ammo_type.target_type or 'entity')=='entity'
  walk(raw,ammo_type.action,shot,0,1)
  for _,row in ipairs(shot.hits) do row.amount=row.amount*factor end
  return shot
end

-- The prior of one turret prototype, or nil when its own ammunition deals
-- no damage the walk finds; and the shot.
local function prior(raw,turret,targets)
  local a=turret.attack_parameters
  if not (a and a.ammo_type and a.cooldown and a.cooldown>0) then return end
  local fluid=turret.type=='fluid-turret' and a.fluids and a.fluids[1]
  local shot=shot_of(raw,a.ammo_type,a.cooldown,targets,(a.damage_modifier or 1)*(fluid and fluid.damage_modifier or 1))
  if #shot.hits==0 then return nil,shot end
  return {hits=shot.hits,cooldown=a.cooldown,category=a.ammo_category or (a.ammo_categories and a.ammo_categories[1]),
    uncertain=shot.uncertain},shot
end

local function names_of(prototypes_of)
  local names={}
  for name in pairs(prototypes_of or {}) do names[#names+1]=name end
  table.sort(names)
  return names
end

-- The ammunition items a turret may fire, by category, each list by name.
local function ammunition(raw)
  local by_category={}
  for _,name in ipairs(names_of(raw.ammo)) do
    local ammo=raw.ammo[name]
    local mode,category=priors.turret_mode(ammo),ammo.ammo_category
    if mode and category then
      by_category[category]=by_category[category] or {}
      table.insert(by_category[category],{name=name,mode=mode})
    end
  end
  return by_category
end

-- The rows of the magazines an ammo turret may be loaded with whose damage was read to the
-- end, and the shot of every one.
local function magazines(raw,turret,by_category,targets)
  local a=turret.attack_parameters
  local rows,shots={},{}
  for _,category in ipairs(a.ammo_categories or {a.ammo_category}) do
    for _,ammo in ipairs(by_category[category] or {}) do
      local shot=shot_of(raw,ammo.mode,a.cooldown,targets,a.damage_modifier or 1)
      shots[#shots+1]=shot
      if #shot.hits>0 and not shot.uncertain then
        rows[#rows+1]={item=ammo.name,hits=shot.hits,cooldown=a.cooldown,category=category}
      end
    end
  end
  return rows,shots
end

-- The factors by which ammunition of the turret lengthens its reach, the least first, or nil.
local function lengths_of(turret,by_category)
  local list,known={},{}
  local a=turret.attack_parameters
  for _,category in ipairs(a.ammo_categories or {a.ammo_category}) do
    for _,ammo in ipairs(by_category[category] or {}) do
      local times=ammo.mode.range_modifier or 1
      if times>1 and not known[times] then list[#list+1],known[times]=times,true end
    end
  end
  table.sort(list)
  return list[1] and list
end

-- The types of damage that strays, of all the shots.
local function stray_of(shots)
  local types={}
  for _,shot in ipairs(shots) do
    for kind in pairs(shot.stray) do types[kind]=true end
  end
  return types
end

-- What a turret is that has no row, by its shots: see the head of the module.
local function kind_of(shots)
  local found='none'
  for _,shot in ipairs(shots) do
    if shot.unread or shot.uncertain then return 'unread' end
    if shot.heals then found='support' elseif shot.slows and found=='none' then found='hinder' end
  end
  return found
end

-- The recipes a player can choose that make each item of the magazines, by name.
local function makers(raw,magazines_of)
  local made,names={},{}
  for _,rows in pairs(magazines_of) do
    for _,row in ipairs(rows) do made[row.item]=made[row.item] or {} end
  end
  for name,recipe in pairs(raw.recipe or {}) do
    if not recipe.hidden then names[#names+1]=name end
  end
  table.sort(names)
  for _,name in ipairs(names) do
    for _,product in ipairs(raw.recipe[name].results or {}) do
      if made[product.name] then table.insert(made[product.name],name) end
    end
  end
  return made
end

-- Marks the magazines of a turret whose every recipe takes another one of them.
local function mark_improved(raw,rows,made)
  local own={}
  for _,row in ipairs(rows) do own[row.item]=true end
  for _,row in ipairs(rows) do
    local improved=made[row.item][1]~=nil
    for _,name in ipairs(made[row.item]) do
      local takes=false
      for _,part in ipairs(raw.recipe[name].ingredients or {}) do takes=takes or part.name~=row.item and own[part.name]==true end
      improved=improved and takes
    end
    row.improved=improved or nil
  end
end

-- A box and its corners may be written as arrays or by the names of their parts.
local function within_a_tile(box)
  local a,b=box[1] or box.left_top,box[2] or box.right_bottom
  return (b[1] or b.x)-(a[1] or a.x)<=1 and (b[2] or b.y)-(a[2] or a.y)<=1
end

-- A thing of one tile that a player builds, that hurts who hits it, and that neither holds, makes nor uses
-- anything: a part of a fence. Walls, gates and turrets are told by their type.
local NO_FENCE={wall=true,gate=true}
for _,kind in ipairs(HELPERS) do NO_FENCE[kind]=true end
local function is_fence(raw,p,targets)
  local built=false
  for _,flag in ipairs(p.flags or {}) do built=built or flag=='player-creation' end
  if not (built and p.attack_reaction and p.collision_box) or p.inventory_size or p.energy_source or p.crafting_categories
      or not within_a_tile(p.collision_box) then return false end
  for _,reaction in ipairs(list(p.attack_reaction)) do
    local shot=new_shot(1,targets)
    walk(raw,reaction.action,shot,0,1)
    if #shot.hits>0 or shot.unread then return true end
  end
  return false
end
local function fences(raw,targets)
  local names={}
  for kind,things in pairs(raw) do
    for name,p in pairs(NO_FENCE[kind] and {} or things) do
      if type(p)=='table' and is_fence(raw,p,targets) then names[#names+1]=name end
    end
  end
  table.sort(names)
  return names
end

-- A turret that does not aim at units shoots at none.
local function aims_at(turret,targets)
  return (not turret.attack_target_mask or priors.aims(turret.attack_target_mask,targets)) and not priors.aims(turret.ignore_target_mask,targets)
end

-- The fed-turret-priors data from the final data.raw.
function priors.build(raw)
  local data,targets,by_category={turrets={},magazines={},kinds={},lengths={},stray={}},prey(raw),ammunition(raw)
  local function aims(turret) return aims_at(turret,targets) end
  for _,kind in ipairs(TYPES) do
    for name,turret in pairs(raw[kind] or {}) do
      local row,shot=prior(raw,turret,targets)
      if row and aims(turret) then data.turrets[name]=row
      else data.kinds[name]=aims(turret) and kind_of{shot} or 'none' end
    end
  end
  for name,turret in pairs(raw['ammo-turret'] or {}) do
    local rows,shots=magazines(raw,turret,by_category,targets)
    data.lengths[name]=lengths_of(turret,by_category)
    data.stray[name]=data.lengths[name] and stray_of(shots)
    if rows[1] and aims(turret) then data.magazines[name]=rows
    else data.kinds[name]=aims(turret) and kind_of(shots) or 'none' end
  end
  data.made=makers(raw,data.magazines)
  data.fences=fences(raw,targets)
  for _,rows in pairs(data.magazines) do mark_improved(raw,rows,data.made) end
  return data
end

local function is_players(p)
  for _,flag in ipairs(p.flags or {}) do
    if flag=='player-creation' then return true end
  end
  return false
end

-- What one shot deals by type of damage: {[type]={amount=, hit=the damage of a single hit on
-- average, often=hits a second}}.
local function by_type(shot)
  local types={}
  for i,row in ipairs(shot.hits) do
    local sum=types[row.type] or {amount=0,times=0}
    types[row.type]=sum
    sum.amount,sum.times=sum.amount+row.amount,sum.times+shot.times[i]
  end
  for _,sum in pairs(types) do sum.hit,sum.often=sum.amount/sum.times,sum.times*60/shot.cooldown end
  return types
end

-- What players can fire at the units of the nests, a list of {turret=, item=, fluids=, types=} in a fixed
-- order: every turret they build with each magazine it takes, and the ammunition of any weapon without a
-- turret. turret is its prototype, fluids those that a fluid turret burns, and types by_type of one
-- shot; of a shot that the walk could not read to the end it is what the walk did read.
function priors.loads(raw)
  local targets,by_category,loads=prey(raw),ammunition(raw),{}
  -- Ammunition may be made for some targets only.
  local function for_units(mode)
    for _,name in ipairs(mode.target_filter or {}) do
      if raw.unit[name] then return true end
    end
    return not mode.target_filter
  end
  local function add(shot,load)
    if #shot.hits==0 then return end
    load.types=by_type(shot)
    loads[#loads+1]=load
  end
  for _,kind in ipairs{'ammo-turret','electric-turret','fluid-turret'} do
    for _,name in ipairs(names_of(raw[kind])) do
      local turret=raw[kind][name]
      local a=turret.attack_parameters
      if a and a.cooldown and a.cooldown>0 and is_players(turret) and aims_at(turret,targets) then
        if kind=='ammo-turret' then
          for _,category in ipairs(a.ammo_categories or {a.ammo_category}) do
            for _,ammo in ipairs(by_category[category] or {}) do
              if for_units(ammo.mode) then add(shot_of(raw,ammo.mode,a.cooldown,targets,a.damage_modifier or 1),{turret=turret,item=ammo.name}) end
            end
          end
        elseif a.ammo_type then
          add(shot_of(raw,a.ammo_type,a.cooldown,targets,a.damage_modifier or 1),{turret=turret,fluids=kind=='fluid-turret' and a.fluids or nil})
        end
      end
    end
  end
  for _,name in ipairs(names_of(raw.ammo)) do
    local mode=priors.turret_mode(raw.ammo[name])
    if mode and for_units(mode) then add(shot_of(raw,mode,60,targets,1),{item=name}) end
  end
  return loads
end

-- An animal hits buildings, so it may aim at every kind of target.
local function building_targets(raw)
  local targets={common=true,['ground-unit']=true}
  for name in pairs(raw['trigger-target-type'] or {}) do targets[name]=true end
  return targets
end

-- What an attack of each animal deals as it lands, by name: {{amount, type}}, with its damage modifier.
-- An animal spits once in a while and does not keep a fire burning as a turret does, so the puddles, clouds and stickers that it
-- leaves are not counted.
function priors.strikes(raw)
  local targets,strikes=building_targets(raw),{}
  for name,unit in pairs(raw.unit or {}) do
    local a=unit.attack_parameters
    if a and a.ammo_type and a.cooldown and a.cooldown>0 then
      local shot=shot_of(raw,a.ammo_type,a.cooldown,targets,a.damage_modifier or 1,true)
      strikes[name]=shot.hits
    end
  end
  return strikes
end

-- The animals that explode, by name: those whose attack kills them with what it does to their own side around them, and those
-- whose death deals more around them than their attack does as it lands.
function priors.exploding(raw,strikes)
  local targets,found=building_targets(raw),{}
  for name,unit in pairs(raw.unit or {}) do
    local a,bite=unit.attack_parameters,0
    for _,row in ipairs(strikes[name] or {}) do bite=bite+row.amount end
    local blow=a and a.ammo_type and shot_of(raw,a.ammo_type,a.cooldown,targets,1,true)
    local death=new_shot(60,targets)
    death.landing=true
    effects(raw,unit.dying_trigger_effect,death,0,1)
    for _,explosion in ipairs(list(unit.dying_explosion)) do
      local proto=(raw.explosion or {})[explosion.name or explosion]
      walk(raw,proto and proto.created_effect,death,0,1)
    end
    if blow and blow.own*(a.damage_modifier or 1)>=(unit.max_health or 10) or death.around>bite then found[name]=true end
  end
  return found
end

return priors
