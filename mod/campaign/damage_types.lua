-- Data stage only. The damage types that animals adapt to (campaign.resistance): those that turrets and
-- ammunition deal (turret_priors.loads), so a mod's own damage type counts like the game's. A type that makes
-- up less than PART of a shot is not what the shot is about.
local damage_types={}

local PART=0.15
-- Many small hits: at least one a second, of this size.
local OFTEN,SMALLEST,LARGEST=1,2,30

-- The damage types to resist, the one most turrets deal first, then the one most ammunition
-- deals (ties by name): {kind=, hits={the single hits of its many small ones}}.
local function types_of(raw,loads)
  local rows,list={},{}
  for _,load in ipairs(loads) do
    local total=0
    for _,sum in pairs(load.types) do total=total+sum.amount end
    for kind,sum in pairs(load.types) do
      if sum.amount>=PART*total and raw["damage-type"][kind] then
        local row=rows[kind]
        if not row then
          row={kind=kind,turrets={},guns=0,rounds=0,hits={}}
          rows[kind]=row
          list[#list+1]=row
        end
        row.rounds=row.rounds+1
        if load.turret then
          if not row.turrets[load.turret.name] then row.turrets[load.turret.name],row.guns=true,row.guns+1 end
          if sum.often>=OFTEN and sum.hit>=SMALLEST and sum.hit<=LARGEST then row.hits[#row.hits+1]=sum.hit end
        end
      end
    end
  end
  table.sort(list,function(a,b)
    if a.guns~=b.guns then return a.guns>b.guns end
    if a.rounds~=b.rounds then return a.rounds>b.rounds end
    return a.kind<b.kind
  end)
  return list
end

-- The usual one of the small hits: the middle one, the smaller of two. Nil without any.
local function usual(hits)
  table.sort(hits)
  return hits[math.ceil(#hits/2)]
end

-- The fed-damage-types mod-data: kinds, the types in that order, and hits, the usual one of the many small hits
-- by type. A type that comes in none, as that of a rocket or a flame, has no entry there.
function damage_types.build(raw,loads)
  local data={kinds={},hits={}}
  for i,row in ipairs(types_of(raw,loads)) do data.kinds[i],data.hits[row.kind]=row.kind,usual(row.hits) end
  return data
end

return damage_types
