-- What an animal of another mod is to the Director, told by its prototype and never by its name. The Director's own
-- table (fed-roles) comes first: who asks for an animal goes through campaign.brood_units, which asks here for what
-- that table does not hold.
--
-- * Who: a unit that joins attacks for pollution and that buildings stand in the way of. A flyer shares no layer with
--   them: ways, holes and walls mean nothing to it, so it has no row. An animal that swims as well has one.
-- * Role: ranged when it spits a stream or reaches 6 tiles and more, else melee.
-- * Price: by its strength, health times damage a second, on a logarithmic scale. The biters of the game and those of
--   the Nightmare tier are the points of the scale for melee, the spitters for ranged, so each of them costs what it
--   always did. Between two points and beyond the last one it is a straight line, and it never falls below 1. The
--   price is not the pollution cost: mods ask 1 to 12 there for animals of 50 to 8,000 health.
-- * Damage: what an attack deals as it lands (turret_priors.strikes). The game does not tell a script what a stream
--   deals, so the data stage reads it. An animal it finds nothing for has its price from its health alone, and its
--   damage is unknown.
-- * Size: how many points of the scale it reaches by health, 1 to 5. What it resists of small hits goes by it (resistance).
-- * Giants: one that by itself is tougher than a biter of the Nightmare tier at 90 percent hatches from its nest, but no clutch
--   buys it.
-- * Exploding: its attack or its death is a blast that harms its own side as well (turret_priors.exploding). Attack chains keep the
--   others apart from it (campaign.wave_chain).
-- * Slots: its size in a group as the engine counts it, or by its health where that is more: as many as a biter of the
--   Nightmare tier takes for each time its health, rounded up, and at most HEALTH_SLOTS. Mods leave giants at 1, and a wave
--   of the usual size would be many times as strong.
local species={}

local REACHES,HEALTH_SLOTS=6,10

local function on_scale(points,field,value)
  if value<=points[1][field] then return points[1].price end
  local at=2
  while at<#points and value>points[at][field] do at=at+1 end
  local low,high=points[at-1],points[at]
  return low.price+(high.price-low.price)*math.log(value/low[field])/math.log(high[field]/low[field])
end

-- What an animal costs by the points of its role (role_prototypes.scale), its health and its damage a second, nil where that
-- is unknown.
function species.price(points,health,per_second)
  local field,value="health",health
  if per_second then field,value="strength",health*per_second end
  return math.floor(on_scale(points,field,value)+.5)
end

-- The slots of an animal: its own size, and its health. scale: role_prototypes.scale.
function species.slots(scale,own,health)
  return math.max(own,math.min(HEALTH_SLOTS,math.ceil(health*scale.slots/scale.melee[#scale.melee].health)))
end

-- Whether no clutch buys an animal of the health.
function species.giant(scale,health) return health>10*scale.melee[#scale.melee].health end

-- The damage a second of the hits, nil without any.
function species.per_second(hits,cooldown)
  local total=0
  for _,hit in ipairs(hits or {}) do total=total+hit.amount end
  return total>0 and cooldown>0 and total*60/cooldown or nil
end

local function size(points,health)
  local tier=1
  for i,point in ipairs(points) do
    if health>=point.health then tier=i end
  end
  return tier
end

-- Data stage: the fed-species mod-data: the scale, and what a script cannot read of every unit, units[name]={hits={{amount, type}},
-- slots=, explodes=true|nil}. strikes, exploding: of turret_priors. A unit without size_in_group fills the engine's default of 1 slot.
function species.build(raw,strikes,scale,exploding)
  local list={}
  for name,unit in pairs(raw.unit) do
    list[name]={hits=strikes[name],slots=unit.ai_settings and unit.ai_settings.size_in_group or 1,explodes=exploding[name]}
  end
  return {units=list,scale=scale}
end

-- Only 2.1 shows a script the settings of a unit's prototype. There they are read as they are, also when another mod
-- changed them after our data stage.
local shows_settings=not (script and script.active_mods and script.active_mods.base:match("^2%.0%."))

-- The fed-species mod-data and what was read of each animal: the prototypes never change while a map runs.
local source,rows,data
local function table_of()
  if source~=prototypes then
    local entry=prototypes.mod_data and prototypes.mod_data["fed-species"]
    source,rows,data=prototypes,{},entry and entry.data
  end
  return data
end

-- The most percent that an animal of the name may resist by its mark. The biter of the Nightmare tier takes any step;
-- one with more health becomes no tougher than that biter is at 90 percent, and a giant takes no mark.
function species.most_resisted(name)
  local points=table_of() and data.scale.melee
  if not points then return 100 end
  local health,nightmare=prototypes.entity[name].get_max_health(),points[#points].health
  return health<=nightmare and 100 or math.max(0,math.floor(100-10*health/nightmare))
end

-- Whether the animal of the name explodes, one of the game that a mod changed as well.
function species.explodes(name)
  local row=table_of() and data.units[name]
  return row~=nil and row.explodes==true
end

local function read(name)
  local proto=prototypes.entity[name]
  local cost=proto and proto.type=="unit" and proto.absorptions_to_join_attack
  local layers=cost and (cost.pollution or 0)>0 and proto.collision_mask.layers
  if not (layers and (layers.is_object or layers.object or layers.player)) then return false end
  local attack,health,row=proto.attack_parameters,proto.get_max_health(),data.units[name] or {}
  local role=(attack.type=="stream" or attack.range>=REACHES) and "ranged" or "melee"
  local points,hits=data.scale[role],row.hits or {}
  local per_second=species.per_second(hits,attack.cooldown)
  local own=shows_settings and proto.ai_settings.size_in_group or row.slots or 1
  return {role=role,size=size(points,health),slots=species.slots(data.scale,own,health),
    price=not species.giant(data.scale,health) and species.price(points,health,per_second) or nil,
    attack={hits=hits,cooldown=attack.cooldown},known=per_second~=nil}
end

-- {role, size, slots, price=nil for a giant, attack={hits, cooldown}, known=whether its damage is}, or nil for an animal
-- the Director does not lead. Callers never change it.
function species.of(name)
  if not table_of() then return end
  if rows[name]==nil then rows[name]=read(name) end
  return rows[name] or nil
end

return species
