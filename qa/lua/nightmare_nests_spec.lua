-- The Nightmare tier in the normal nests (design 5.3.4): only with Nightmare hatching, from evolution
-- 0.95 on, out of the weight of the behemoths, so every spawner keeps its vanilla total at every evolution.
local nightmare_nests=require("campaign.nightmare_nests")
local fixture=dofile("qa/lua/data_fixture.lua")

local function same(actual,expected,what)
  assert(actual==expected,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function near(actual,expected,what)
  assert(type(actual)=="number" and math.abs(actual-expected)<1e-9,what..": got "..tostring(actual)..", want "..tostring(expected))
end
-- A spawn definition and its points may use named or numbered keys.
local function unit_of(entry) return entry.unit or entry[1] end
local function points(entry)
  local list={}
  for index,point in ipairs(entry.spawn_points or entry[2]) do
    list[index]={point.evolution_factor or point[1],point.spawn_weight or point[2]}
  end
  return list
end
-- The engine's weight: linear between points, the first and last weight
-- outside them (UnitSpawnDefinition::spawn_points).
local function weight(list,evolution)
  local before,after
  for _,point in ipairs(list) do
    if point[1]<=evolution then before=point elseif not after then after=point end
  end
  if not before then return after[2] end
  if not after then return before[2] end
  return before[2]+(after[2]-before[2])*(evolution-before[1])/(after[1]-before[1])
end
local function find(spawner,name)
  for _,entry in ipairs(spawner.result_units) do
    if unit_of(entry)==name then return points(entry) end
  end
end
local function at(spawner,name,evolution)
  local list=find(spawner,name)
  return list and weight(list,evolution) or 0
end
local function total(spawner,evolution)
  local sum=0
  for _,entry in ipairs(spawner.result_units) do sum=sum+weight(points(entry),evolution) end
  return sum
end
-- The evolutions the brief names, then every hundredth.
local EVOLUTIONS={0,0.2,0.5,0.6,0.7,0.9,0.95,1.0}
for step=0,100 do EVOLUTIONS[#EVOLUTIONS+1]=step/100 end

local VANILLA=fixture("2.1").raw["unit-spawner"]
local CATALOG=dofile("qa/lua/roles_fixture.lua").units()
local function apply(spawners,hatching,catalog)
  local nests={}
  for name,spawner in pairs(spawners) do nests[name]={spawner=spawner} end
  nightmare_nests.apply(nests,hatching,catalog or CATALOG)
end
local TOP={["biter-spawner"]={"behemoth-biter","fed-biter-5"},["spitter-spawner"]={"behemoth-spitter","fed-spitter-5"}}

for _,hatching in ipairs{"map-default","easy","medium","hard"} do
  local raw=table.deepcopy(VANILLA)
  apply(raw,hatching)
  for name,spawner in pairs(VANILLA) do
    same(#raw[name].result_units,#spawner.result_units,hatching.." entries of "..name)
    same(find(raw[name],TOP[name][2]),nil,hatching.." hatches the Nightmare tier")
  end
end

-- Curves another mod may give the behemoths beside the game's own. Every weight stays non-negative, both
-- tiers add up to the curve, the Nightmare tier starts at 0.95 and holds half at 1.0, and the total stays the
-- spawner's own, also past 1.0.
local CURVES={{{0.9,0},{1,0.3}},{{0.9,0},{0.99,0},{1,0.3}},{{0.9,0},{0.93,0.3}},{{0.97,0},{1,0.3}},
  {{0.9,0},{0.96,0.3},{0.98,0.02},{1,0.3}},{{0.9,0},{0.95,0.3},{1,0}},{{0.9,0},{1,0.3},{1.2,0.6}}}
for index,curve in ipairs(CURVES) do
  -- Named keys are read as well.
  for _,named in ipairs{false,true} do
    local raw=table.deepcopy(VANILLA)
    for name,units in pairs(raw) do
      local list={}
      for i,point in ipairs(curve) do list[i]=named and {evolution_factor=point[1],spawn_weight=point[2]} or {point[1],point[2]} end
      units.result_units[#units.result_units]=named and {unit=TOP[name][1],spawn_points=list} or {TOP[name][1],list}
    end
    local before=table.deepcopy(raw)
    apply(raw,"nightmare")
    for name,spawner in pairs(raw) do
      local four,five=TOP[name][1],TOP[name][2]
      same(#spawner.result_units,#before[name].result_units+1,"entries of "..name)
      for step=0,130 do
        local evolution,what=step/100,"curve "..index.." "..name.." at "..step/100
        near(total(spawner,evolution),total(before[name],evolution),what..": total")
        near(at(spawner,four,evolution)+at(spawner,five,evolution),weight(curve,evolution),what..": both tiers")
        assert(at(spawner,four,evolution)>=0 and at(spawner,five,evolution)>=0,what..": a negative weight")
        if evolution<=0.95 then near(at(spawner,five,evolution),0,what..": before 0.95") end
      end
      near(at(spawner,five,1),weight(curve,1)/2,"curve "..index..": half at 1.0")
    end
  end
end
local lone={["biter-spawner"]=table.deepcopy(VANILLA["biter-spawner"])}
apply(lone,"nightmare")
same(lone["spitter-spawner"],nil,"no spitter spawner appears")
-- A mod that makes the behemoths worth more than the Nightmare tier keeps them all; as much is no reason to.
for price,entries in pairs{[6]=5,[7]=4} do
  local raw,catalog=table.deepcopy(VANILLA),dofile("qa/lua/roles_fixture.lua").units()
  catalog["behemoth-biter"].price=price
  apply(raw,"nightmare",catalog)
  same(#raw["biter-spawner"].result_units,entries,"entries with behemoths for "..price)
end
-- One that is too tough for any wave has no price: the behemoths keep their place.
do
  local raw,catalog=table.deepcopy(VANILLA),dofile("qa/lua/roles_fixture.lua").units()
  catalog["fed-biter-5"].price=nil
  apply(raw,"nightmare",catalog)
  same(#raw["biter-spawner"].result_units,4,"entries with a giant for the Nightmare tier")
end
print("PASS the Nightmare tier in normal nests")

-- The data stage: every unit a spawner names is built, on both engines.
for _,engine in ipairs{"2.0","2.1"} do
  for _,hatching in ipairs{"map-default","nightmare"} do
    local raw=fixture(engine).raw
    settings.startup["fed-native-hatching"].value=hatching
    dofile("mod/data.lua")
    dofile("mod/data-final-fixes.lua")
    local units=0
    for name in pairs(TOP) do
      for _,entry in ipairs(raw["unit-spawner"][name].result_units) do
        assert(raw.unit[unit_of(entry)],engine.." "..hatching.." "..name.." names a missing "..unit_of(entry))
        units=units+1
      end
    end
    same(units,hatching=="nightmare" and 11 or 9,engine.." "..hatching.." spawner entries")
    data,settings,mods,table.deepcopy=nil,nil,nil,nil
  end
end
print("PASS nests name built units")
return true
