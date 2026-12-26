-- Unit recognition is shared with native recruitment, including during a
-- wave-budget census. It has no dependency on the production or funding code.
local species=require("compat.species")
local units={}
-- The worms a colony builds, each from the evolution at which the base game's expansions may.
units.fortifications={
  {name="small-worm-turret",evolution=0},
  {name="medium-worm-turret",evolution=.3},
  {name="big-worm-turret",evolution=.5},
  {name="behemoth-worm-turret",evolution=.9}
}

-- The vanilla Nauvis units keep their game names and roles.
local vanilla={}
for _,size in ipairs{"small","medium","big","behemoth"} do
  vanilla[size.."-biter"]="melee"
  vanilla[size.."-spitter"]="ranged"
end

-- The Nightmare tier descends from the behemoths.
units.nightmare={["behemoth-biter"]="fed-biter-5",["behemoth-spitter"]="fed-spitter-5"}

-- The Director's own units carry the fed- prefix. Pure, so the data stage shares it.
function units.own(name) return name:sub(1,4)=="fed-" end

-- The Director's units come only from the fed-roles mod-data. It is read
-- once per prototype set: LuaModData.data copies the table on every read, and
-- prototypes never change while a map runs. The scouts are listed with it.
local source,catalog,scouts
local function rows()
  if source~=prototypes then
    local entry=prototypes.mod_data and prototypes.mod_data["fed-roles"]
    source,catalog,scouts=prototypes,entry and entry.data.units or {},{}
    for name,row in pairs(catalog) do
      if row.role=="scout" then scouts[row.tier]=name end
    end
  end
  return catalog
end

-- {role, tier, chassis, slots, price, evolution, nightmare, range} of a unit of the Director; nil for
-- any other unit or no name.
function units.row(name)
  return name and units.own(name) and rows()[name] or nil
end

-- What the prototype tells of an animal that the catalog does not hold (compat.species); nil for one it holds and for
-- what the Director does not lead.
function units.foreign(name) return not rows()[name] and species.of(name) or nil end

local function listed(name) return rows()[name] or species.of(name) end

-- The size of an animal, 1 to 5; nil for a scout and for what the Director does not lead.
function units.tier(name)
  local row=listed(name)
  return row and row.role~="scout" and (row.tier or row.size) or nil
end

-- The clutch price of an animal in main-bank credits (a scout's in recon credits); nil for what no clutch buys.
function units.price(name)
  local row=listed(name)
  return row and row.price
end

-- The slots an animal takes in a wave.
function units.slots(name)
  local row=listed(name)
  return row and row.slots or 1
end

-- recon for scouts; otherwise the chassis decides: spitters fight at range, biters in melee. An animal of another mod
-- goes by its attack; nil for what the Director does not lead.
function units.role(name)
  if vanilla[name] then return vanilla[name] end
  local row=units.row(name)
  if not row then
    row=units.foreign(name)
    return row and row.role
  end
  if row.role=="scout" then return "recon" end
  return row.chassis=="spitter" and "ranged" or "melee"
end

function units.is_scout(name)
  local row=units.row(name)
  return row~=nil and row.role=="scout"
end

-- The scout of the highest tier the evolution has unlocked. Tier 5 hatches
-- only on the Nightmare difficulty.
function units.scout_name(evolution,nightmare)
  rows()
  for tier=#scouts,1,-1 do
    local row=catalog[scouts[tier]]
    if evolution>=row.evolution and (nightmare or not row.nightmare) then return scouts[tier] end
  end
end

-- How far an animal of the name sees: asked for every hit, and prototypes never change while a map runs.
local visions={}
-- A scout scans its full vision. Every other observer scans at most 36 tiles.
function units.sight(observer)
  local name=observer.name
  local vision=visions[name] or observer.prototype and observer.prototype.vision_distance or 30
  visions[name]=vision
  return units.is_scout(name) and vision or math.min(36,vision)
end

-- How far a scout, and nobody else, makes out the turrets of a factory and its important buildings: the
-- script reads them, the vision of the animal stays 40. With a longer one it would run at everything it
-- sees while it waits at its nest, and the game warns of animals that see 50 tiles and more. At 40 it sees
-- them as it sees everything. Turrets go farther than buildings, so that those over a building are seen with it.
units.far_sight={guns=100,buildings=80}
local function far(observer,limit)
  local sight=units.sight(observer)
  return units.is_scout(observer.name) and math.max(sight,limit) or sight
end
function units.gun_sight(observer) return far(observer,units.far_sight.guns) end
function units.building_sight(observer) return far(observer,units.far_sight.buildings) end
function units.origin(unit)
  local s=storage and storage.fed_brood
  local record=s and unit.unit_number and s.stock[unit.unit_number]
  return record and record.origin
end
local function standby_duration(unit)
  return 2147480000+unit.unit_number%8191
end
-- The unit waits where it stands, or walks to its post first. That is one order: it waits from the start, and
-- where it cannot get to the post it stays where it came to. The engine reads back what is left of such an order.
function units.wait_at_nest(unit,post)
  local wait={type=defines.command.stop,distraction=defines.distraction.by_enemy,ticks_to_wait=standby_duration(unit)}
  if post then
    wait={type=defines.command.compound,structure_type=defines.compound_command.return_last,commands={
      {type=defines.command.go_to_location,destination=post,radius=1,distraction=defines.distraction.by_enemy},wait}}
  end
  unit.commandable.set_command(wait)
end
function units.standby(unit,command)
  if command and command.type==defines.command.compound then command=command.commands[#command.commands] end
  return command and units.origin(unit) and command.type==defines.command.stop
    and command.ticks_to_wait==standby_duration(unit) and command.distraction==defines.distraction.by_enemy
end
return units
