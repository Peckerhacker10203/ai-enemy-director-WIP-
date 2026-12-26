-- Nests and animals of other mods (compat.enemy_families, compat.species): what counts as a nest, what an animal is worth, and
-- that the game's own keep their values. The numbers are those of real mods; the names are not.
local fixture=dofile("qa/lua/data_fixture.lua")
local function same(actual,expected,what)
  assert(actual==expected,what..": got "..tostring(actual)..", want "..tostring(expected))
end

local function bite(amount,kind)
  return {type="direct",action_delivery={type="instant",target_effects={type="damage",damage={type=kind or "physical",amount=amount}}}}
end
-- A unit of a mod: health, damage of a hit, cooldown, and what else is given.
local function animal(name,health,action,cooldown,more)
  local unit={type="unit",name=name,max_health=health,movement_speed=.2,vision_distance=30,healing_per_tick=.1,
    collision_box={{-.4,-.4},{.4,.4}},collision_mask={layers={player=true,train=true,is_object=true}},
    absorptions_to_join_attack={pollution=10},ai_settings={},
    attack_parameters={type="projectile",range=1.5,cooldown=cooldown,ammo_type={action=action}}}
  for key,value in pairs(more or {}) do unit[key]=value end
  return unit
end
local function spitting(stream,range,cooldown,modifier)
  return {type="stream",range=range,cooldown=cooldown,damage_modifier=modifier,
    ammo_type={action={type="direct",action_delivery={type="stream",stream=stream}}}}
end
local function nest(units,own,more)
  local list={}
  for i,name in ipairs(units) do list[i]={name,{{0,.3},{1,.3}}} end
  local spawner={type="unit-spawner",max_count_of_owned_units=own,result_units=list,spawning_cooldown={360,150}}
  for key,value in pairs(more or {}) do spawner[key]=value end
  return spawner
end

local ANIMALS={
  animal("snapper",200,bite(40),80),
  animal("leviathan",18000,bite(450),60,{ai_settings={size_in_group=4}}),
  animal("titan",50000,bite(240),45),
  animal("edge",45000,bite(240),45),
  animal("herd",6000,bite(150),35),
  animal("colossus",90000,bite(240),45,{ai_settings={size_in_group=14}}),
  animal("smoker",100,{type="direct",action_delivery={type="instant",source_effects={type="create-smoke",entity_name="haze"}}},60),
  animal("frost-spitter",200,nil,1,{attack_parameters=spitting("frost-stream",15,200,36)}),
  animal("thrower",375,bite(30),35,{attack_parameters={type="projectile",range=6,cooldown=35,ammo_type={action=bite(30)}}}),
  animal("sprayer",200,nil,1,{attack_parameters=spitting("frost-stream",4,200,36)}),
  animal("mite",3,bite(2),60),
  animal("late",200,bite(40),80,{late_slots=5}),
  animal("burster",100,{type="direct",action_delivery={type="instant",target_effects={type="create-entity",entity_name="burst"}}},60),
  -- What explodes: by its attack, which harms its own side around it, or by its death.
  animal("blaster",1000,{type="direct",action_delivery={type="projectile",projectile="pellet"}},10),
  animal("prodder",1000,{type="area",radius=2,force="same",action_delivery=bite(999).action_delivery},10),
  animal("popper",75,bite(16),35,{dying_explosion="blast"}),
  animal("popper-listed",75,bite(16),35,{dying_explosion={{name="blood"},{name="blast"}}}),
  animal("avenger",75,bite(16),35,{dying_trigger_effect={type="nested-result",action={type="area",radius=3,force="enemy",action_delivery=bite(17).action_delivery}}}),
  animal("sputterer",75,bite(16),35,{dying_trigger_effect={type="nested-result",action={type="area",radius=3,action_delivery=bite(16).action_delivery}}}),
  animal("bleeder",75,bite(16),35,{dying_explosion="blood",dying_trigger_effect={type="damage",damage={type="physical",amount=99}}}),
  animal("swimmer",50,bite(15),35,{collision_mask={layers={is_object=true,train=true}}}),
  animal("flyer",50,bite(15),35,{collision_mask={layers={}}}),
  animal("spore-eater",100,bite(15),26,{absorptions_to_join_attack={pollution=0,spores=2}}),
  animal("pet",100,bite(15),26,{absorptions_to_join_attack=false})}
local NESTS={["snapper-nest"]=nest({"snapper","leviathan","burster"},10),["mixed-nest"]=nest({"pet","snapper"},1),
  ["spore-nest"]=nest({"spore-eater"},2),["helper"]=nest({"snapper"},0),["pet-nest"]=nest({"pet"},7),
  ["empty"]=nest({},7),["lost"]=nest({"gone"},7)}

-- The prototypes as a script sees them after the data stage of the mod.
local function runtime(raw,engine)
  local entity={}
  local function layers_of(p) return p.collision_mask or {layers={player=true,train=true,is_object=true}} end
  for name,u in pairs(raw.unit) do
    local a=u.attack_parameters
    entity[name]=setmetatable({name=name,type="unit",absorptions_to_join_attack=u.absorptions_to_join_attack or nil,
      collision_mask=layers_of(u),attack_parameters={type=a.type,range=a.range,cooldown=a.cooldown,damage_modifier=a.damage_modifier or 1},
      ai_settings=engine=="2.1" and {size_in_group=u.late_slots or u.ai_settings.size_in_group or 1} or nil,resistances=nil,healing_per_tick=.1,
      get_max_health=function() return u.max_health end},{__index=function(_,key)
        assert(engine=="2.1" or key~="ai_settings","2.0 shows no settings of a unit's prototype")
      end})
  end
  for name,s in pairs(raw["unit-spawner"]) do
    local units={}
    for i,row in ipairs(s.result_units) do units[i]={unit=row.unit or row[1],spawn_points={{evolution_factor=0,weight=.3}}} end
    entity[name]={name=name,type="unit-spawner",max_count_of_owned_units=s.max_count_of_owned_units,result_units=units}
  end
  prototypes={entity=entity,mod_data=raw["mod-data"],get_entity_filtered=function(filters)
    assert(#filters==1 and filters[1].type=="unit-spawner")
    local found={}
    for name,p in pairs(entity) do if p.type=="unit-spawner" then found[name]=p end end
    return found
  end}
end

local function load(engine,hatching,change)
  script={active_mods={base=engine=="2.0" and "2.0.77" or "2.1.28"}}
  package.loaded["compat.species"],package.loaded["campaign.brood_units"],package.loaded["compat.enemy_families"]=nil,nil,nil
  package.loaded["campaign.role_prototypes"]=nil
  local raw=fixture(engine).raw
  settings.startup["fed-native-hatching"].value=hatching or "map-default"
  -- The streams of the game's spitters and one of a mod, each with what it leaves behind.
  raw.stream,raw.sticker,raw.fire={},{slow={name="slow",duration_in_ticks=600,damage_per_tick={type="acid",amount=5}}},{}
  for _,size in ipairs{"small","medium","big","behemoth"} do
    raw.stream["acid-stream-spitter-"..size]={particle_spawn_interval=1,particle_spawn_timeout=6,
      initial_action=bite(1,"acid"),action={type="direct",action_delivery={type="instant",target_effects={type="create-sticker",sticker="slow"}}}}
  end
  raw.stream["frost-stream"]={particle_spawn_interval=1,particle_spawn_timeout=6,initial_action={bite(1,"cold"),bite(1,"cold")}}
  raw.ammo={round={name="round",ammo_category="bullet",ammo_type={action=bite(5)}}}
  raw["ammo-turret"]={gun={name="gun",flags={"player-creation"},attack_parameters={cooldown=6,range=18,ammo_category="bullet"}}}
  raw.projectile=raw.projectile or {}
  raw.projectile.pellet={final_action={{type="area",radius=2,force="same",action_delivery=bite(1000).action_delivery},
    {type="area",radius=9,action_delivery=bite(400,"explosion").action_delivery}}}
  raw.explosion={blood={name="blood"},blast={name="blast",created_effect={type="direct",action_delivery={type="instant",target_effects={
    {type="nested-result",action={type="area",radius=3,action_delivery=bite(140,"explosion").action_delivery}},{type="create-entity",entity_name="blood"}}}}}}
  raw["smoke-with-trigger"]={haze={name="haze",duration=60,action_cooldown=10,action=bite(50)}}
  raw["damage-type"].cold={type="damage-type",name="cold"}
  for _,unit in ipairs(ANIMALS) do raw.unit[unit.name]=table.deepcopy(unit) end
  for name,spawner in pairs(NESTS) do
    raw["unit-spawner"][name]=table.deepcopy(spawner)
    raw["unit-spawner"][name].name=name
  end
  if change then change(raw) end
  dofile("mod/data.lua")
  dofile("mod/data-final-fixes.lua")
  runtime(raw,engine)
  return raw,require("campaign.brood_units"),require("compat.enemy_families")
end

local PRICES={["small-biter"]=1,["medium-biter"]=2,["big-biter"]=3,["behemoth-biter"]=5,["fed-biter-5"]=6,
  ["small-spitter"]=1,["medium-spitter"]=2,["big-spitter"]=3,["behemoth-spitter"]=5,["fed-spitter-5"]=6}
for _,engine in ipairs{"2.0","2.1"} do
  local _,units,families=load(engine)
  local function check(name,role,price,size,slots,what)
    same(units.role(name),role,engine.." role of "..name..what)
    same(units.price(name),price,engine.." price of "..name..what)
    same(units.tier(name),size,engine.." size of "..name..what)
    same(units.slots(name),slots,engine.." slots of "..name..what)
  end
  -- The game's own keep what they always cost, and every size the slots of its engine.
  for name,price in pairs(PRICES) do same(units.price(name),price,engine.." price of "..name) end
  for tier,name in ipairs{"small-biter","medium-biter","big-biter","behemoth-biter"} do
    check(name,"melee",tier==4 and 5 or tier,tier,engine=="2.0" and 1 or ({1,1,2,3})[tier],"")
  end
  check("snapper","melee",2,2,1,"")
  -- By its health 18,000 / 4,500 times the slots of the Nightmare biter, which are 1 on 2.0 and 3 on 2.1, and 10 at most.
  check("leviathan","melee",10,5,engine=="2.0" and 4 or 10,", harder than all of the game's")
  check("titan","melee",nil,5,10,", a giant")
  check("edge","melee",11,5,10,", as tough as the toughest")
  check("herd","melee",7,5,engine=="2.0" and 2 or 4,", a little tougher than the Nightmare biter")
  check("colossus","melee",nil,5,14,", which its mod made larger than its health does")
  check("smoker","melee",2,2,1,", whose cloud at its own place is not read")
  check("frost-spitter","ranged",3,3,1,", its stream read")
  check("thrower","ranged",4,3,1,", ranged by its reach")
  check("sprayer","ranged",3,3,1,", ranged by its stream")
  check("mite","melee",1,1,1,", weaker than all of the game's")
  check("late","melee",2,2,engine=="2.1" and 5 or 1,", which another mod changed after us")
  check("burster","melee",2,2,1,", its damage unknown")
  check("swimmer","melee",2,1,1,", which water does not stop")
  for _,name in ipairs{"flyer","spore-eater","pet","gone"} do check(name,nil,nil,nil,1,", none of ours") end
  -- What a stream leaves behind does not count, and nobody makes up a damage.
  local species=require("compat.species")
  local frost=species.of("frost-spitter")
  same(#frost.attack.hits,2,engine.." hits of the stream")
  same(frost.attack.hits[1].type..frost.attack.hits[1].amount,"cold36",engine.." a hit of it")
  same(frost.known,true,engine.." a stream that was read")
  same(#species.of("burster").attack.hits,0,engine.." hits nobody can read")
  same(species.of("smoker").known,false,engine.." the damage of a cloud")
  same(species.of("burster").known,false,engine.." a damage nobody can read")
  for name,explodes in pairs{blaster=true,prodder=false,popper=true,["popper-listed"]=true,avenger=true,sputterer=false,bleeder=false,
      snapper=false,burster=false,["small-biter"]=false,["behemoth-spitter"]=false,nothing=false} do
    same(species.explodes(name),explodes,engine.." "..name.." explodes")
  end
  -- Nests by what they are.
  for name,is in pairs{["biter-spawner"]=true,["spitter-spawner"]=true,["snapper-nest"]=true,["mixed-nest"]=true,["spore-nest"]=false,
      helper=false,["pet-nest"]=false,empty=false,lost=false,snapper=false,nothing=false} do
    same(families.is_nest(name),is,engine.." "..name.." is a nest")
  end
  -- The support report lists what other mods add, and nothing without any.
  local foreign=families.foreign()
  same(table.concat(foreign.nests," "),"mixed-nest snapper-nest",engine.." foreign nests")
  same(foreign.animals.snapper,"melee, size 2, slots 1, price 2",engine.." a foreign animal")
  same(foreign.animals.burster,"melee, size 2, slots 1, price 2, damage unknown",engine.." an animal nobody can read")
  same(foreign.animals.titan,nil,engine.." an animal of no nest")
  same(foreign.animals.pet,nil,engine.." an animal that joins no attack")
end
print("PASS nests by property, and animals by what they are worth")

-- A mod that changes the game's own animals changes their price, and the hatching setting takes every nest that counts.
do
  local raw,units=load("2.1","nightmare",function(raw)
    raw.unit["behemoth-biter"].max_health=20000
    raw.unit["big-biter"].max_health=500
  end)
  same(units.price("behemoth-biter"),8,"a behemoth of 20,000 health")
  same(units.price("big-biter"),3,"a big biter of 500 health")
  local spawners=raw["unit-spawner"]
  same(spawners["snapper-nest"].spawning_cooldown[1],216,"the pace of a foreign nest")
  same(spawners["biter-spawner"].spawning_cooldown[1],216,"the pace of an own nest")
  same(spawners["spore-nest"].spawning_cooldown[1],360,"the pace of a nest of another planet")
  -- The stronger behemoths keep their place, the spitters give half of theirs.
  same(#spawners["biter-spawner"].result_units,4,"units of the biter nest")
  same(#spawners["spitter-spawner"].result_units,6,"units of the spitter nest")
  same(units.slots("behemoth-biter"),10,"slots of a behemoth of 20,000 health")
  same(units.slots("big-biter"),2,"slots of a big biter of 500 health")
  same(units.slots("behemoth-spitter"),3,"slots of a behemoth spitter as the game made it")
  -- A giant under a name of the game is one all the same.
  raw,units=load("2.1","nightmare",function(raw) raw.unit["behemoth-biter"].max_health=46000 end)
  same(units.price("behemoth-biter"),nil,"a behemoth of 46,000 health")
  same(#raw["unit-spawner"]["biter-spawner"].result_units,4,"units of its nest")
end
print("PASS changed animals of the game and the hatching setting")

-- What an adapted animal of a mod resists: any step up to the health of the Nightmare biter, then no tougher than that one is at
-- 90 percent, and nothing for a giant.
do
  package.loaded["campaign.resistance"]=nil
  load("2.1")
  local resistance=require("campaign.resistance")
  storage={}
  for name,step in pairs{snapper=95,leviathan=60,edge=0,titan=0,["behemoth-biter"]=95,["fed-biter-5"]=95,["small-biter"]=50} do
    same(resistance.step(name,95),step,"the highest step of "..name)
    same(resistance.helps(name,"physical",resistance.step(name,95)),step>0,name.." takes a mark")
  end
  same(resistance.helps("flyer","physical",50),false,"a flyer takes a mark")
end
print("PASS no adapted animal of a mod is tougher than the toughest")

-- A clutch holds what the nest hatches, but for giants and what flies, and foreign shooters walk behind.
do
  load("2.1")
  package.loaded["campaign.brood"]=nil
  local brood=require("campaign.brood")
  storage={}
  settings={global={["fed-difficulty"]={value="nightmare"}}}
  local rows={}
  for i,name in ipairs{"snapper","titan","flyer","frost-spitter","spore-eater"} do
    rows[i]={unit=name,spawn_points={{evolution_factor=0,weight=.2}}}
  end
  local names=brood.assault_spawn({force={get_evolution_factor=function() return .5 end},prototype={result_units=rows}},1)
  same(table.concat(names," "),"snapper frost-spitter","what a clutch of the nest may hold")
end
print("PASS a clutch of a foreign nest")

-- The estimate counts what a foreign shooter deals: 72 of cold every 200 ticks.
do
  load("2.1")
  package.loaded["campaign.target_order"],package.loaded["campaign.turret_fire"]=nil,nil
  defines={command={},distraction={},group_state={}}
  local felling=require("campaign.target_order").felling{{name="frost-spitter",prototype=prototypes.entity["frost-spitter"]}}
  local ticks=felling{get_max_health=function() return 720 end,tile_width=1,tile_height=1}
  assert(math.abs(ticks-2000)<1e-6,"a shooter of 72 takes "..tostring(ticks).." ticks for 720 of health")
end
print("PASS what a foreign shooter deals")
return true
