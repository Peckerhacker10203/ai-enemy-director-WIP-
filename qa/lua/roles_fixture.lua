-- The fed-roles mod-data as data-final-fixes writes it on 2.1.28, derived
-- from the role table, for specs that run runtime code on the Director's units.
-- install(prototypes) adds it and those units (walkers) to a prototypes fixture and returns
-- that fixture, with the fed-damage-types beside it. types: the damage types that animals adapt to, physical and
-- laser when not given; a usual bullet hits for 5 and a laser for 20.
local roles=require("campaign.roles")
local fixture={}

-- 2.1.28 size_in_group of the vanilla small, medium, big and behemoth units.
local SLOTS={1,1,2,3,3}

function fixture.units()
  local units={}
  for _,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local name,row=roles.name(role,tier),roles.row(role,tier)
      units[name]={role=role,tier=tier,chassis=roles.chassis(role),slots=SLOTS[tier],
        price=roles.price(role,tier),evolution=roles.UNLOCK[tier],nightmare=tier==5,range=row.range}
    end
  end
  return units
end

-- What these units and the smallest biter walk on, where the fixture does not say it.
function fixture.walkers(entity)
  local mask={layers={player=true}}
  for name in pairs(fixture.units()) do entity[name]=entity[name] or {collision_mask=mask} end
  entity['small-biter']=entity['small-biter'] or {collision_mask=mask}
end

function fixture.install(prototypes,types)
  prototypes.mod_data=prototypes.mod_data or {}
  prototypes.mod_data["fed-roles"]={data={units=fixture.units()}}
  prototypes.mod_data["fed-damage-types"]={data={kinds=types or {"physical","laser"},hits={physical=5,laser=20}}}
  fixture.walkers(prototypes.entity)
  return prototypes
end

return fixture
