local hatching=settings.startup["fed-native-hatching"].value
require("campaign.native_economy").hatching(data.raw["unit-spawner"], hatching)
require("campaign.nightmare_nests").apply(data.raw["unit-spawner"], hatching)
-- Read after every other mod's data stage: the units, turrets and ammunition are final.
local turret_priors=require("campaign.turret_priors")
local loads=turret_priors.loads(data.raw)
data:extend{
  {type="mod-data",name="fed-nauvis-counter-supply",data=require("campaign.brood_catalog").build(data.raw,loads)},
  {type="mod-data",name="fed-roles",data=require("campaign.role_prototypes").catalog(data.raw)},
  {type="mod-data",name="fed-damage-types",data=require("campaign.damage_types").build(data.raw,loads)},
  -- What turrets fire, their magazines, the kinds that fire at no unit and the fences, for the target
  -- order's estimates (5.2.14).
  {type="mod-data",name="fed-turret-priors",data=turret_priors.build(data.raw)}
}
