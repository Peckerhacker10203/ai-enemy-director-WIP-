-- Data stage only. With Nightmare hatching (fed-native-hatching) the nests that hatch the behemoths hatch the
-- Nightmare tier as well: from evolution 0.95 on it takes over a part of what the behemoths
-- of a spawner have, unless a mod made them worth more than it is. The engine scales a spawner's weights to a total of 1, so keeping each
-- spawner's vanilla total at every evolution leaves every other entry its vanilla chance.
-- The Director's own clutches do the same on the Nightmare difficulty (brood.spawn_mix).
local units=require("campaign.brood_units")
local nightmare_nests={}

-- Between these evolutions tier 5 takes over from tier 4: at PEAK it holds
-- half of the tier-4 weight, and tier 4 keeps the rest.
local START,PEAK=0.95,1.0

-- A spawn definition and its points may use named or numbered keys.
local function unit_of(entry) return entry.unit or entry[1] end
local function points(entry)
  local list={}
  for index,point in ipairs(entry.spawn_points or entry[2]) do
    list[index]={point.evolution_factor or point[1],point.spawn_weight or point[2]}
  end
  return list
end

-- The engine's weight at an evolution: linear between points, the first and
-- last weight outside them.
local function weight(list,evolution)
  local before,after
  for _,point in ipairs(list) do
    if point[1]<=evolution then before=point elseif not after then after=point end
  end
  if not before then return after[2] end
  if not after then return before[2] end
  return before[2]+(after[2]-before[2])*(evolution-before[1])/(after[1]-before[1])
end

-- What tier 5 has of a tier-4 weight at the evolution: it grows linearly from nothing at START to
-- half of the weight that tier 4 has at PEAK, but never takes more than tier 4 holds.
function nightmare_nests.moved(here,peak,evolution)
  return math.min(here,peak/2*(math.max(0,math.min(evolution,PEAK)-START))/(PEAK-START))
end

-- Splits a tier-4 curve into tier 4 and tier 5 at every point of the curve
-- and at START and PEAK: both stay non-negative and their sum is the tier-4 curve.
local function split(list)
  local peak=weight(list,PEAK)
  local marks={START,PEAK}
  for _,point in ipairs(list) do marks[#marks+1]=point[1] end
  table.sort(marks)
  local four,five,last={},{},nil
  for _,evolution in ipairs(marks) do
    if evolution~=last then
      last=evolution
      local here=weight(list,evolution)
      local moved=nightmare_nests.moved(here,peak,evolution)
      four[#four+1]={evolution,here-moved}
      if evolution>=START then five[#five+1]={evolution,moved} end
    end
  end
  return four,five
end

-- nests: those the Director leads (compat.enemy_families); hatching: the value of fed-native-hatching; catalog: the
-- units of the fed-roles mod-data.
function nightmare_nests.apply(nests,hatching,catalog)
  if hatching~="nightmare" then return end
  for _,nest in pairs(nests) do
    local result={}
    for _,entry in ipairs(nest.spawner.result_units) do
      local top=units.nightmare[unit_of(entry)]
      -- One too tough for any wave has no price.
      if top and (catalog[top].price or 0)>=(catalog[unit_of(entry)].price or math.huge) then
        local four,five=split(points(entry))
        result[#result+1]={unit_of(entry),four}
        result[#result+1]={top,five}
      else
        result[#result+1]=entry
      end
    end
    nest.spawner.result_units=result
  end
end
return nightmare_nests
