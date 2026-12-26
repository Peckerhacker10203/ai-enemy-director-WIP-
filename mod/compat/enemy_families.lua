-- Which nests the Director leads, by what they are: a unit spawner that owns animals and hatches at least one that
-- joins attacks for pollution. So those of other mods count beside the game's own, those of Gleba, which live on
-- spores, and helpers of a mod that own nobody do not. The two of the game are nests whatever a mod makes of them.
-- The surface and the force a nest stands on are for the caller to ask (field.contact_map).
local units=require("campaign.brood_units")
local families={}

local OWN={["biter-spawner"]=true,["spitter-spawner"]=true}

-- names: the animals the spawner hatches. unit(name): the prototype of one, or nil.
local function breeds(spawner,names,unit)
  if (spawner.max_count_of_owned_units or 0)<1 then return false end
  for _,name in ipairs(names) do
    local animal=unit(name)
    local cost=animal and animal.type=="unit" and animal.absorptions_to_join_attack
    if cost and (cost.pollution or 0)>0 then return true end
  end
  return false
end

-- The prototypes never change while a map runs, so each spawner is judged once.
local source,known
local function judged(name)
  local proto=prototypes and prototypes.entity[name]
  if not (proto and proto.type=="unit-spawner") then return false end
  local names={}
  for i,row in ipairs(proto.result_units or {}) do names[i]=row.unit end
  return breeds(proto,names,function(unit) return prototypes.entity[unit] end)
end
function families.is_nest(name)
  if OWN[name] then return true end
  if source~=prototypes then source,known=prototypes,{} end
  if known[name]==nil then known[name]=judged(name) end
  return known[name]
end

-- Data stage: the spawner prototypes that are nests, by name, with the animals of each (nests[name]={spawner=, units={name}}).
function families.nests(raw)
  local nests={}
  for name,spawner in pairs(raw["unit-spawner"] or {}) do
    local names={}
    for i,row in ipairs(spawner.result_units or {}) do names[i]=row.unit or row[1] end
    if OWN[name] or breeds(spawner,names,function(unit) return (raw.unit or {})[unit] end) then
      nests[name]={spawner=spawner,units=names}
    end
  end
  return nests
end

-- What other mods add, for the support report: their nests by name, and for each animal of those what it is to the Director.
function families.foreign()
  local list={nests={},animals={}}
  for name,proto in pairs(prototypes.get_entity_filtered{{filter="type",type="unit-spawner"}}) do
    if not OWN[name] and families.is_nest(name) then
      list.nests[#list.nests+1]=name
      for _,entry in ipairs(proto.result_units) do
        local row=units.foreign(entry.unit)
        if row then
          list.animals[entry.unit]=row.role..", size "..row.size..", slots "..row.slots..", "
            ..(row.price and "price "..row.price or "a giant")..(row.known and "" or ", damage unknown")
        end
      end
    end
  end
  table.sort(list.nests)
  return list.nests[1] and list or nil
end

-- For the manual turret action: what descends from a unit. The Nightmare tier descends from the behemoths.
function families.targets()
  local present={}
  for behemoth,name in pairs(units.nightmare) do present[behemoth]={name} end
  return present
end

return families
