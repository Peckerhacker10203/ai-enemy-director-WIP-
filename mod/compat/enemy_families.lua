local units=require("campaign.brood_units")
local families={}

function families.is_nest(name)
  return name=="biter-spawner" or name=="spitter-spawner"
end

-- For the manual turret action: what descends from a unit. The Nightmare tier descends from the behemoths.
function families.targets()
  local present={}
  for behemoth,name in pairs(units.nightmare) do present[behemoth]={name} end
  return present
end

return families
