-- Read after every other mod's data stage: the units, turrets and ammunition are final.
local turret_priors=require("campaign.turret_priors")
local species=require("compat.species")
local hatching=settings.startup["fed-native-hatching"].value
local strikes=turret_priors.strikes(data.raw)
local role_prototypes=require("campaign.role_prototypes")
local scale=role_prototypes.scale()
local roles=role_prototypes.catalog(data.raw,strikes,scale)
local nests=require("compat.enemy_families").nests(data.raw)
require("campaign.native_economy").hatching(nests, hatching)
require("campaign.nightmare_nests").apply(nests, hatching, roles.units)
local loads=turret_priors.loads(data.raw)
data:extend{
  {type="mod-data",name="fed-nauvis-counter-supply",data=require("campaign.brood_catalog").build(data.raw,loads)},
  {type="mod-data",name="fed-roles",data=roles},
  -- The animals of other mods, as far as a script cannot read them.
  {type="mod-data",name="fed-species",data=species.build(data.raw,strikes,scale,turret_priors.exploding(data.raw,strikes))},
  {type="mod-data",name="fed-damage-types",data=require("campaign.damage_types").build(data.raw,loads)},
  -- What turrets fire, their magazines, the kinds that fire at no unit and the fences, for the target
  -- order's estimates (5.2.14).
  {type="mod-data",name="fed-turret-priors",data=turret_priors.build(data.raw)}
}
