-- What the hostile forces can defend with (campaign/brood_technology): the supply graph knows what each needs
-- to stand a turret for each type of damage, and the Director resists one type by more than half only
-- while every hostile force has another. Beside it: scouts hatch at the tier of the evolution, and broods of
-- old saves migrate.
local function equal(v,w,label) assert(v==w,(label or "")..": expected "..tostring(w).." got "..tostring(v)) end

-- The data stage on the vanilla fixture, with a gun turret firing magazines,
-- a laser turret and a flamethrower turret burning crude oil, each from its
-- own recipe.
local raw=dofile("qa/lua/data_fixture.lua")("2.1").raw
local function hit(kind)
  return {type="direct",action_delivery={type="instant",target_effects={type="damage",damage={type=kind,amount=5}}}}
end
raw.character={character={crafting_categories={"crafting"}}}
raw.item=raw.item or {}
for _,name in ipairs{"gun-turret","laser-turret","flamethrower-turret"} do
  raw.item[name]={type="item",name=name,stack_size=50,place_result=name}
end
raw.ammo={["firearm-magazine"]={type="ammo",name="firearm-magazine",stack_size=200,ammo_category="bullet",
  ammo_type={action=hit("physical")}}}
raw.recipe={}
for _,name in ipairs{"gun-turret","laser-turret","flamethrower-turret","firearm-magazine"} do
  raw.recipe[name]={type="recipe",name=name,ingredients={},results={{type="item",name=name,amount=1}}}
end
raw.recipe["crude-oil"]={type="recipe",name="crude-oil",ingredients={},results={{type="fluid",name="crude-oil",amount=10}}}
local BUILT={"player-creation"}
raw["ammo-turret"]={["gun-turret"]={name="gun-turret",type="ammo-turret",flags=BUILT,attack_parameters={cooldown=6,range=18,ammo_category="bullet"}}}
raw["electric-turret"]={["laser-turret"]={name="laser-turret",type="electric-turret",flags=BUILT,energy_source={type="void"},
  attack_parameters={cooldown=40,range=24,ammo_type={action=hit("laser")}}}}
raw["fluid-turret"]={["flamethrower-turret"]={name="flamethrower-turret",type="fluid-turret",flags=BUILT,
  attack_parameters={cooldown=4,range=30,min_range=6,fluids={{type="crude-oil"}},ammo_type={action=hit("fire")}}}}
-- Recipes name their categories as a list on 2.1: the laser turret is made in a
-- machine or by hand, the flamethrower turret in a machine only, which needs its own
-- recipe.
raw["assembling-machine"]={["press"]={name="press",energy_source={type="void"},crafting_categories={"pressing"}}}
raw.item.press={type="item",name="press",stack_size=50,place_result="press"}
raw.recipe.press={type="recipe",name="press",ingredients={},results={{type="item",name="press",amount=1}}}
raw.recipe["laser-turret"].categories={"pressing","crafting"}
raw.recipe["flamethrower-turret"].categories={"pressing"}
-- A worm and a tower of the aliens, which are no defences of a player, and a launcher whose rounds may only target worms.
raw["electric-turret"]["alien-tower"]={name="alien-tower",type="electric-turret",flags={"placeable-enemy"},energy_source={type="void"},
  attack_parameters={cooldown=40,range=24,ammo_type={action=hit("electric")}}}
raw.turret={["small-worm-turret"]={name="small-worm-turret",type="turret",attack_parameters={cooldown=90,range=20,ammo_type={action=hit("acid")}}}}
raw.item["worm-launcher"]={type="item",name="worm-launcher",stack_size=50,place_result="worm-launcher"}
raw.ammo["worm-round"]={type="ammo",name="worm-round",stack_size=200,ammo_category="worm",
  ammo_type={action=hit("explosion"),target_filter={"small-worm-turret"}}}
for _,name in ipairs{"worm-launcher","worm-round"} do
  raw.recipe[name]={type="recipe",name=name,ingredients={},results={{type="item",name=name,amount=1}}}
end
raw["ammo-turret"]["worm-launcher"]={name="worm-launcher",type="ammo-turret",flags=BUILT,attack_parameters={cooldown=60,range=30,ammo_category="worm"}}
dofile("mod/data.lua")
dofile("mod/data-final-fixes.lua")
local graph=raw["mod-data"]["fed-nauvis-counter-supply"].data
local roles=raw["mod-data"]["fed-roles"].data

local listed={}
for kind in pairs(graph.defences) do listed[#listed+1]=kind end
table.sort(listed)
equal(table.concat(listed,","),"fire,laser,physical","the types of the turrets a player builds")
print("PASS the graph holds each type of damage a turret of a player deals")

-- The fed-roles fixture the other specs run on is, field by field, the
-- catalog this data stage built.
local function same(v,w,label)
  if type(v)~="table" or type(w)~="table" then return equal(v,w,label) end
  for key,x in pairs(v) do same(x,w[key],label.."."..tostring(key)) end
  for key in pairs(w) do assert(v[key]~=nil,label.."."..tostring(key).." is missing from the fixture") end
end
same(dofile("qa/lua/roles_fixture.lua").units{"physical","laser","fire"},roles.units,"fed-roles")
print("PASS the roles fixture matches the built fed-roles")

-- The runtime reads both tables only from the mod-data. LuaModData.data
-- copies the table on every read, so the role units are read once per
-- prototype set.
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local units=require("campaign.brood_units")
local tech=require("campaign.brood_technology")
local groups=require("field.recruitment")
local reads=0
local fed_roles=setmetatable({},{__index=function(_,key)
  if key=="data" then reads=reads+1 return roles end
end})
prototypes={entity={["small-worm-turret"]={attack_parameters={range=20}}},
  mod_data={["fed-roles"]=fed_roles,["fed-nauvis-counter-supply"]={data=graph}}}
dofile("qa/lua/roles_fixture.lua").walkers(prototypes.entity)
local evolution=0.92
local enemy={index=2,name="enemy",get_evolution_factor=function() return evolution end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local function human(index,...)
  local force={index=index,recipes={}}
  for _,name in ipairs{...} do force.recipes[name]={enabled=true} end
  return force
end
local nauvis={name="nauvis",map_gen_settings={},get_property=function() return 1000 end}
local player=human(1,"gun-turret","firearm-magazine")
game={tick=100,forces={enemy=enemy,player=player,neutral={index=3}},players={{force=player}},surfaces={nauvis=nauvis}}
settings={global={["fed-difficulty"]={value="hard"},["fed-experience"]={value=true},["fed-adaptation"]={value=true}}}
storage={}
-- The recognition of a unit, and the lists built with the one read of the catalog.
equal(units.role("fed-adapted-big-spitter-laser-50"),"ranged","an adapted spitter fights at range")
equal(units.role("fed-adapted-fed-biter-5-fire-90"),"melee","an adapted biter fights in melee")
equal(units.role("fed-scout-biter-5"),"recon","scouts serve reconnaissance")
equal(units.role("fed-siege-spitter"),nil,"a retired unit")
equal(units.parent("fed-adapted-big-spitter-laser-50"),"big-spitter","the parent of an adapted unit")
equal(units.parent("big-spitter"),"big-spitter","the parent of a unit that is none")
equal(units.price("fed-adapted-behemoth-biter-laser-50"),5,"an adapted unit costs what its parent does")
equal(units.against("big-biter","laser",70),"fed-adapted-big-biter-laser-70","the unit of a step")
equal(units.against("big-biter",units.set_of{"physical","laser"},90),"fed-adapted-big-biter-laser-and-physical-90","the highest step of a pair")
equal(units.against("big-biter","all",79),"fed-adapted-big-biter-all-75","the most below the percent")
equal(units.against("big-biter",nil,0),"big-biter","no set")
assert(units.is_set("laser+physical") and units.is_set("all") and not units.is_set("physical+laser") and not units.is_set("plasma"),"the sets")
assert(units.holds("laser+physical","laser") and units.holds("physical","physical") and not units.holds("laser+physical","fire")
  and not units.holds("qa-laser","laser") and units.holds("all","laser") and not units.holds("all","plasma"),"the types of a set")
equal(units.against("small-biter","laser",90),"fed-adapted-small-biter-laser-50","the highest step of a small one")
equal(units.against("behemoth-spitter","plasma",90),"behemoth-spitter","a type nobody resists")
equal(units.against("wriggler","laser",90),"wriggler","a unit of another mod")
local list=units.adapted()
assert(rawequal(units.adapted(),list),"every caller shares one list")
for i=2,#list do assert(list[i-1]<list[i],"the list is sorted: "..list[i-1].." before "..list[i]) end
equal(reads,1,"fed-roles reads in one prototype set")
prototypes={entity=prototypes.entity,mod_data=prototypes.mod_data}
assert(not rawequal(units.adapted(),list),"a new prototype set builds a new list")
equal(reads,2,"fed-roles reads after a new prototype set")
print("PASS fed-roles is read once per prototype set")

-- With guns alone nobody has an answer to a swarm that resists bullets. Lasers are one, and a flamethrower,
-- which a machine has to make.
local function answers(kind,...)
  local seated={}
  for i,force in ipairs{...} do seated[i]={force=force} end
  game.players=seated
  tech.invalidate()
  return tech.has_answer(kind)
end
local function with(...) return human(1,"gun-turret","firearm-magazine",...) end
equal(answers("physical",with()),false,"guns alone")
equal(answers("laser",with()),true,"guns against a swarm that resists lasers")
equal(answers("physical",with("laser-turret")),true,"guns and lasers")
equal(answers("physical",with("flamethrower-turret","crude-oil")),false,"a flamethrower that no machine makes")
equal(answers("physical",with("flamethrower-turret","crude-oil","press")),true,"guns and a flamethrower")
equal(answers("laser",human(1,"gun-turret")),false,"a gun without a magazine")
equal(answers("physical",human(1,"worm-launcher","worm-round","gun-turret","firearm-magazine")),false,"rounds for worms only")
-- The least advanced hostile force decides, and a friend of the swarm says nothing.
equal(answers("physical",with("laser-turret"),human(4,"gun-turret","firearm-magazine")),false,"a second team with guns alone")
enemy.get_friend=function(force) return force.index==4 end
equal(answers("physical",with("laser-turret"),human(4,"gun-turret","firearm-magazine")),true,"a friend of the swarm with guns alone")
enemy.get_friend=function() return true end
equal(answers("laser",with()),false,"no hostile force")
enemy.get_friend=function() return false end
-- Without a player the force of the players counts.
game.forces.player=with("laser-turret")
equal(answers("physical"),true,"a server without a player")
game.forces.player=player

-- The result of a force with one type holds for 300 ticks, with the recipes of large mods, each time a long step, for a tick each three
-- rules; a defence that is gone is noticed at once.
do
  local function holds() answers("laser",player) return storage.fed_counter_supply.forces[1].expires-game.tick end
  equal(holds(),300,"ticks the result holds")
  local rules=#graph.rules
  for i=rules+1,3000 do graph.rules[i]=graph.rules[1] end
  equal(holds(),1000,"ticks the result holds with 3,000 rules")
  for i=rules+1,3000 do graph.rules[i]=nil end
  local force=with("laser-turret")
  equal(answers("physical",force),true,"the case")
  force.recipes["laser-turret"].enabled=false
  equal(tech.has_answer("physical"),true,"a second question in one tick asks again")
  game.tick=game.tick+1
  equal(tech.has_answer("physical"),false,"a laser that is gone is an answer")
  force.recipes["laser-turret"].enabled=true
  equal(tech.has_answer("physical"),false,"what was researched does not wait")
  game.tick=game.tick+300
  equal(tech.has_answer("physical"),true,"what was researched is never noticed")
  -- With two types nothing is worked out again, whatever is researched, until one of them is gone.
  local supply=require("campaign.brood_supply")
  local known,times=supply.known,0
  supply.known=function(...) times=times+1 return known(...) end
  game.tick=game.tick+100000
  tech.researched()
  equal(tech.has_answer("physical"),true,"much later")
  equal(times,0,"the times it was worked out")
  force.recipes["laser-turret"].enabled=false
  game.tick=game.tick+1
  equal(tech.has_answer("physical"),false,"the laser is gone again")
  equal(times,1,"the times it was worked out")
  -- One with a single type asks again at once after its research.
  force.recipes["laser-turret"].enabled=true
  tech.researched()
  equal(tech.has_answer("physical"),true,"the research")
  equal(times,2,"the times it was worked out")
  supply.known=known
  game.players={{force=player}}
  tech.invalidate()
end
print("PASS a swarm resists one type to the full only where every hostile force can build another")

-- Two ways of mods to a laser: 2.0 names further categories of a recipe beside the first, and a
-- burner generator gives power for what it burns.
do
  local catalog,supply=require("campaign.brood_catalog"),require("campaign.brood_supply")
  local laser,made=raw["electric-turret"]["laser-turret"],raw.recipe["laser-turret"]
  local source,categories=laser.energy_source,made.categories
  local function thing(kind,name,fields)
    raw[kind]=raw[kind] or {}
    raw[kind][name]=fields
    fields.type,fields.name=kind,name
    raw.item[name]=raw.item[name] or {type="item",name=name,stack_size=50,place_result=name}
    raw.recipe[name]={type="recipe",name=name,ingredients={},results={{type="item",name=name,amount=1}}}
  end
  local function lasers()
    local known=supply.known(catalog.build(raw,require("campaign.turret_priors").loads(raw)),human(7,"laser-turret","pole","turbine","coal"),nauvis)
    return known["defence:laser"]~=nil
  end
  assert(lasers(),"the case")
  made.categories,made.category=nil,"sealed"
  assert(not lasers(),"a laser that no machine makes")
  made.additional_categories={"crafting"}
  assert(lasers(),"a recipe is made in its additional categories too")
  made.categories={"sealed"}
  assert(not lasers(),"2.1 has no categories beside the list")
  made.categories,made.category,made.additional_categories=categories,nil,nil

  laser.energy_source={type="electric"}
  thing("electric-pole","pole",{})
  assert(not lasers(),"a laser without power")
  thing("burner-generator","turbine",{energy_source={type="electric"},burner={type="burner",fuel_categories={"tar","chemical"}}})
  assert(not lasers(),"a burner generator without fuel gives power")
  raw.item.coal={type="item",name="coal",stack_size=50,fuel_value="4MJ",fuel_category="chemical"}
  raw.recipe.coal={type="recipe",name="coal",ingredients={},results={{type="item",name="coal",amount=1}}}
  assert(lasers(),"a burner generator with coal gives no power")
  laser.energy_source=source
end
print("PASS the supply graph reads additional categories and burner generators")

-- Scouts: the tier of the current evolution, tier 5 only on Nightmare; never
-- recruited for raids, leads, defense or colony jobs, at any tier.
equal(units.scout_name(0),"fed-scout-biter-1","scout at evolution 0")
equal(units.scout_name(0.2),"fed-scout-biter-2","scout at evolution 0.2")
equal(units.scout_name(0.49),"fed-scout-biter-2","scout at evolution 0.49")
equal(units.scout_name(0.5),"fed-scout-biter-3","scout at evolution 0.5")
equal(units.scout_name(0.97),"fed-scout-biter-4","no tier-5 scout below Nightmare")
equal(units.scout_name(0.97,true),"fed-scout-biter-5","tier-5 scout on Nightmare")
equal(units.scout_name(0.9,true),"fed-scout-biter-4","tier-5 scout from 0.95")
defines={command={stop=1,wander=2,compound=3},compound_command={return_last=2},distraction={none=0,by_enemy=1}}
local nest={force=enemy,force_index=enemy.index,unit_number=7,valid=true}
storage.fed_brood={stock={},stock_size=0,local_count={},scout_jobs={},assault_jobs={}}
local function stocked(name,number)
  local u={valid=true,name=name,unit_number=number,force=enemy,force_index=enemy.index,active=true,ai_settings={join_attacks=true},commandable={}}
  u.commandable.set_command=function(c) u.commandable.command=c end
  storage.fed_brood.stock[number]={unit=u,origin=nest.unit_number,home=nest}
  units.wait_at_nest(u)
  return u
end
for tier=1,5 do
  local scout=stocked("fed-scout-biter-"..tier,20+tier)
  assert(units.is_scout(scout.name),scout.name.." is a scout")
  assert(not groups.eligible(scout,nest),scout.name.." is never recruited")
  assert(not groups.eligible(scout,nest,{valid=true}),scout.name.." never joins a defense")
end
assert(groups.eligible(stocked("fed-adapted-big-biter-laser-50",30),nest),"a waiting adapted biter can join")
local tame=stocked("small-biter",31)
assert(groups.eligible(tame,nest),"a waiting biter can join")
tame.force,tame.force_index=player,player.index
assert(not groups.eligible(tame,nest),"an animal of a player joins the enemy")
assert(not units.is_scout("fed-scout-biter") and not units.is_scout("small-biter"),"the 0.20 name is gone")
print("PASS scouts take the tier of the evolution and are never recruited")

-- A scout clutch hatches the scout of the evolution when it hatches.
local brood=require("campaign.brood")
local budget=require("campaign.wave_budget")
local births={}
local surface={name="nauvis",find_non_colliding_position=function() return {x=4,y=0} end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=500+#births,name=args.name,position=args.position,force=args.force}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}
local hatchery={valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},unit_number=85,
  prototype={spawning_radius=2,spawning_spacing=1,radius=3.11}}
storage={fed_director={credits=40,income_tick=0,booked={},recon_credits=10,recon_booked={}}}
local rules=budget.rules{difficulty="hard",experience=true,economy={}}
rules.model_missions=true
evolution=0.3
budget.advance(storage.fed_director,rules,0)
local credits=storage.fed_director.recon_credits
assert(brood.top_up_scouts(0,rules,hatchery),"a scout clutch starts")
equal(credits-storage.fed_director.recon_credits,2,"a scout costs one recon credit")
evolution=0.6
brood.update(1200,rules,hatchery)
equal(#births,2,"both scouts hatch")
equal(births[1].name,"fed-scout-biter-3","hatched at the tier of the evolution at hatching")
rules.difficulty,evolution="nightmare",0.96
storage.fed_director.recon_credits=2
assert(brood.top_up_scouts(1200,rules,hatchery),"a second scout clutch starts")
brood.update(1800,rules,hatchery)
equal(births[3].name,"fed-scout-biter-5","a Nightmare scout at evolution 0.96 is tier 5")
rules.difficulty="hard"
print("PASS scout clutches hatch the scout of the evolution")

-- The cases below run on Nightmare, with a funded bank.
storage={fed_director={credits=80,income_tick=0,booked={},recon_credits=0,recon_booked={}}}
rules.difficulty="nightmare"

-- A 0.20 brood with spent branch research migrates without error or refund.
local old_unit={valid=true,name="big-biter",unit_number=77,force=enemy,commandable={}}
old_unit.commandable.set_command=function(c) old_unit.commandable.command=c end
storage={fed_director={credits=5,income_tick=0,booked={},recon_credits=0,recon_booked={}},
  fed_brood={research=3,research_tick=0,research_spent=26,spent=30,failed=1,born=9,spots=9,
    unlocked={runner=true,armored=true,siege=true,["siege-ii"]=true,ranged=true,stagger=true},
    active="siege",project={branch="armored",action="research",due=9000,nest=hatchery},
    jobs={[85]={nest=hatchery,branch="runner",remaining=3,due=900,expires=2700}},
    scout_jobs={},stock={[77]={unit=old_unit,origin=85,home=hatchery,quarantined=true}},stock_size=1,local_count={[85]=1}}}
brood.migrate()
local s=storage.fed_brood
assert(not s.unlocked and not s.research and not s.research_tick and not s.research_spent,
  "the research and the unlocked branches are dropped")
assert(not s.maneuver and not s.project and not s.active and not s.jobs,"manoeuvre, project, active branch and branch clutches go")
equal(s.failed,4,"the queued branch eggs count as failed")
assert(s.assault_jobs and not s.stock[77].quarantined,"assault clutches exist and the recall hold ends")
equal(old_unit.commandable.command.type,defines.command.stop,"the held unit waits at its nest")
brood.update(9000,rules,hatchery)
assert(not storage.fed_brood.research and not storage.fed_brood.project,"no research accrues again")
print("PASS a 0.20 brood migrates without refund")

-- A 0.11.21 brood, as its state() built it: no scout or assault clutches and
-- no hatch spots. Its 0.11 recall held back an armored biter, a big biter
-- now. It migrates the same way and plays on.
local armored={valid=true,name="big-biter",unit_number=88,force=enemy,commandable={}}
armored.commandable.set_command=function(c) armored.commandable.command=c end
storage={fed_director={credits=5,income_tick=0,booked={},recon_credits=0,recon_booked={}},
  fed_brood={research=2,research_tick=0,unlocked={ranged=true,runner=true,armored=true,stagger=true},
    jobs={[85]={nest=hatchery,branch="runner",remaining=3,due=900,expires=2700}},
    stock={[88]={unit=armored,origin=85,home=hatchery,quarantined=true}},stock_size=1,local_count={[85]=1},
    born=7,spent=12,research_spent=18,failed=0,active="armored",warning=600,
    project={branch="siege",action="research",due=12000,nest=hatchery}}}
brood.migrate()
local s11=storage.fed_brood
assert(not s11.unlocked and not s11.research and not s11.research_spent,"the 0.11 research is dropped")
assert(not s11.jobs and not s11.active and not s11.warning and not s11.project,
  "the 0.11 branch clutches, active branch, warning and project go")
equal(s11.failed,3,"the queued 0.11 eggs count as failed")
assert(s11.scout_jobs and s11.assault_jobs and not s11.stock[88].quarantined,"the 0.11 brood gains both clutch kinds")
equal(armored.commandable.command.type,defines.command.stop,"the held 0.11 unit waits at its nest")
brood.update(12000,rules,hatchery)
equal(next(s11.spots),nil,"the 0.11 brood has no hatch spot cursor yet")
assert(armored.valid and s11.stock[88],"the 0.11 unit stays in the stock")
print("PASS a 0.11 brood migrates the same way")

-- The 0.20 siege brood setting is retired: settings.lua declares it no more,
-- the locale names it no more and the map rules no longer read it.
do
  local declared={}
  data={extend=function(_,list) for _,prototype in ipairs(list) do declared[prototype.name]=prototype end end}
  dofile("mod/settings.lua")
  assert(declared["fed-difficulty"] and not declared["fed-siege-trial"],"fed-siege-trial is still declared")
  for line in io.lines("mod/locale/en/enemy-director.cfg") do
    assert(not line:find("fed-siege-trial",1,true),"the locale still names fed-siege-trial")
  end
  settings={global={["fed-siege-trial"]={value=true}},startup={}}
  for name,prototype in pairs(declared) do settings.global[name]={value=prototype.default_value} end
  storage={enemy_director={},fed_host_options={}}
  equal(require("campaign.map_rules").get().siege_trial,nil,"the map rules read fed-siege-trial")
end
print("PASS the siege brood setting is retired")
