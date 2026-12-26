-- What an adapted animal resists (campaign/resistance): the damage types that the data stage finds (campaign/damage_types),
-- how much of a hit a marked animal gets back, what the other handlers see of it, and when a mark goes.
local fixture=dofile("qa/lua/data_fixture.lua")
local resistance=require("campaign.resistance")
local hint=require("interface.resistance_hint")
local function same(actual,expected,what)
  assert(actual==expected,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function near(actual,expected,what) assert(math.abs(actual-expected)<1e-5,what..": got "..tostring(actual)..", want "..expected) end
local function words(list) return table.concat(list," ") end

local BUILT={"placeable-player","player-creation"}
local function hit(kind,amount)
  return {type="direct",action_delivery={type="instant",target_effects={type="damage",damage={type=kind,amount=amount}}}}
end
-- The game's turrets as far as the resistances ask: bullets of 5 and 8, a laser of 20, a flamethrower's flames
-- of 1.5 and a rocket of 200. A worm spits acid, and one magazine is made for worms.
local function arm(raw)
  raw.ammo={
    ["firearm-magazine"]={name="firearm-magazine",ammo_category="bullet",ammo_type={action=hit("physical",5)}},
    ["piercing-rounds-magazine"]={name="piercing-rounds-magazine",ammo_category="bullet",ammo_type={action=hit("physical",8)}},
    rocket={name="rocket",ammo_category="rocket",ammo_type={action=hit("explosion",200)}},
    ["worm-round"]={name="worm-round",ammo_category="worm",ammo_type={target_filter={"small-worm-turret"},action=hit("poison",5)}}}
  raw["ammo-turret"]={["gun-turret"]={name="gun-turret",flags=BUILT,attack_parameters={cooldown=6,range=18,ammo_category="bullet"}},
    ["rocket-turret"]={name="rocket-turret",flags=BUILT,attack_parameters={cooldown=60,range=36,ammo_category="rocket"}}}
  raw["electric-turret"]={["laser-turret"]={name="laser-turret",flags=BUILT,attack_parameters={cooldown=40,range=24,damage_modifier=2,
    ammo_type={action=hit("laser",10)}}}}
  raw["fluid-turret"]={["flamethrower-turret"]={name="flamethrower-turret",flags=BUILT,attack_parameters={cooldown=4,range=30,
    fluids={{type="crude-oil"}},ammo_type={action=hit("fire",1.5)}}}}
  raw.turret={["small-worm-turret"]={name="small-worm-turret",flags={"placeable-enemy"},attack_parameters={cooldown=90,range=20,
    ammo_type={action=hit("acid",30)}}}}
end
local PARENTS={"small-biter","medium-biter","big-biter","behemoth-biter","fed-biter-5",
  "small-spitter","medium-spitter","big-spitter","behemoth-spitter","fed-spitter-5"}
-- The game after the data stage: the animals with the resistances of their prototypes.
local function play(raw)
  dofile("mod/data.lua")
  dofile("mod/data-final-fixes.lua")
  prototypes={entity={},mod_data=raw["mod-data"],damage={}}
  for name,unit in pairs(raw.unit) do
    local own={}
    for _,entry in ipairs(unit.resistances or {}) do own[entry.type]={decrease=entry.decrease or 0,percent=(entry.percent or 0)/100} end
    prototypes.entity[name]={resistances=own,healing_per_tick=unit.healing_per_tick,get_max_health=function() return unit.max_health end}
  end
  for name,kind in pairs(raw["damage-type"]) do prototypes.damage[name]={localised_name=kind.localised_name or {"damage-type-name."..name}} end
  storage={}
  game={tick=100}
end
local function leave() data,settings,mods,table.deepcopy,prototypes,storage,game=nil,nil,nil,nil,nil,nil,nil end

local number=0
local function animal(name,health)
  number=number+1
  return {valid=true,type="unit",name=name,unit_number=number,health=health,max_health=health,prototype=prototypes.entity[name]}
end
local function marked(name,set,step,health)
  local unit=animal(name,health or 1000)
  resistance.mark(unit,set,step)
  return unit
end
-- What the engine leaves of a hit by the animal's own resistances (measured on 2.0.77 and 2.1.28), and the event it tells.
local function strike(unit,amount,kind,tick)
  local own=unit.prototype.resistances[kind] or {decrease=0,percent=0}
  local rest=amount-own.decrease
  if rest<1 then rest=amount<1 and amount/(own.decrease+1) or 1/(2-rest) end
  local final=rest*(1-own.percent)
  unit.health=math.max(0,unit.health-final)
  local event={entity=unit,damage_type={name=kind},original_damage_amount=amount,final_damage_amount=final,final_health=unit.health,tick=tick or 100}
  resistance.hit(event)
  return event
end

for _,engine in ipairs{"2.0","2.1"} do
  local raw=fixture(engine).raw
  arm(raw)
  play(raw)
  local kinds=0
  for name in pairs(raw.unit) do
    if not name:find("^fed%-") then kinds=kinds+1 end
  end
  same(kinds,8,engine.." an animal of the game was added")
  same(raw.unit["fed-adapted-big-biter-laser-50"],nil,engine.." a kind for a resistance")
  local types=raw["mod-data"]["fed-damage-types"].data
  same(words(types.kinds),"physical explosion fire laser",engine.." the types")
  same(types.hits.physical.." "..types.hits.laser.." "..tostring(types.hits.fire or types.hits.explosion),"5 20 nil",engine.." the usual hits")
  -- The flat part answers many small hits by the size of the animal: the usual bullet is 5, the laser 20. It leaves
  -- fire and heavy blasts alone, and from the highest step of Nightmare on there is none beside that of the animal.
  local function has(name,set,step,kind) return resistance.against(marked(name,set,step))[kind] end
  for _,row in ipairs{{"small-biter","laser",50,"laser",0},{"medium-biter","laser",80,"laser",1.8},{"behemoth-biter","laser",80,"laser",3.6},
      {"fed-spitter-5","laser",80,"laser",4.4},{"fed-spitter-5","laser",90,"laser",0},{"fed-spitter-5","laser",50,"laser",2.8},
      {"behemoth-biter","physical",80,"physical",12.9},{"behemoth-biter","physical",90,"physical",12},
      {"behemoth-biter","laser+physical",70,"laser",3.1},{"behemoth-biter","laser+physical",70,"physical",12.8},
      {"behemoth-biter","laser+physical",75,"laser",3.3},{"behemoth-biter","laser+physical",80,"laser",0},
      {"behemoth-biter","all",50,"laser",2.2},{"behemoth-biter","all",70,"laser",3.1},{"behemoth-biter","all",75,"laser",0},
      {"behemoth-biter","explosion",90,"explosion",12},{"behemoth-biter","fire",90,"fire",0}} do
    local entry=has(row[1],row[2],row[3],row[4])
    near(entry.decrease,row[5],engine.." the flat part of "..table.concat(row," "))
    near(entry.percent,row[3]/100,engine.." the percent of "..table.concat(row," "))
  end
  -- What is not in the set stays, and what the animal has by itself is never less.
  near(has("big-biter","laser",80,"physical").decrease,8,engine.." the hide of a big one")
  near(has("behemoth-spitter","explosion+laser",25,"explosion").percent,.3,engine.." the spitter's own")
  same(has("big-biter","laser",80,"fire"),nil,engine.." a type of no set")
  assert(not resistance.helps("behemoth-spitter","explosion",25) and resistance.helps("behemoth-spitter","explosion",50)
    and resistance.helps("behemoth-spitter","explosion+laser",25) and not resistance.helps("fed-scout-biter-1","laser",50)
    and not resistance.helps("wriggler","laser",50),engine.." whom a mark helps")
  same(resistance.step("small-spitter",90).." "..resistance.step("small-spitter",25).." "..resistance.step("medium-spitter",90),"50 25 90",engine.." the steps")
  leave()
end
print("PASS what a set and a step resist, as in 0.41, on 2.0 and 2.1")

do
  local raw=fixture("2.1").raw
  arm(raw)
  play(raw)
  -- Magazines, a laser, a flame and a rocket at a big biter, whose hide takes 8 and a tenth: what a prototype with
  -- these resistances loses to them in the engine.
  for _,row in ipairs{{"physical",80,"physical",5,1/(8.7-5+2)*.2},{"physical",80,"physical",24,(24-8.7)*.2},{"physical",90,"physical",24,1.6},
      {"laser",80,"laser",20,(20-2.7)*.2},{"laser",80,"laser",.5,.5/3.7*.2},{"fire",50,"fire",1.5,.75},{"explosion",75,"explosion",200,50},
      {"all",75,"fire",.05,.0125},{"all",75,"physical",24,4},{"laser",90,"physical",24,14.4}} do
    local unit=marked("big-biter",row[1],row[2])
    local event=strike(unit,row[4],row[3])
    near(event.final_damage_amount,row[5],"a hit of "..row[4].." "..row[3].." on "..row[1].." "..row[2])
    near(unit.health,1000-row[5],"what is left")
    near(event.final_health,unit.health,"what the event says is left")
  end
  -- A mod may make an animal weak against a type, so that a hit takes more than it is: as measured on both engines.
  for _,row in ipairs{{-2,.05,2.05},{-1,.4,1.4},{-.5,.9,1.4},{-.5,.4,.8},{-.5,3,3.5}} do
    prototypes.entity["big-biter"].resistances.fire={decrease=row[1],percent=0}
    prototypes={entity=prototypes.entity,mod_data=prototypes.mod_data,damage=prototypes.damage}
    local unit=marked("big-biter","fire",50)
    near(strike(unit,row[2],"fire").final_damage_amount,row[3]/2,"a hit of "..row[2].." on a weakness of "..row[1])
    near(unit.health,1000-row[3]/2,"what is left")
  end
  prototypes.entity["big-biter"].resistances.fire=nil
  prototypes={entity=prototypes.entity,mod_data=prototypes.mod_data,damage=prototypes.damage}
  -- An animal without a mark keeps the engine's word.
  local plain=animal("big-biter",375)
  local event=strike(plain,24,"physical")
  near(event.final_damage_amount,14.4,"the plain one") near(plain.health,360.6,"its health")
  same(next(storage.fed_adaptation.marks) and resistance.of(plain),nil,"its mark")

  -- A hit that would kill leaves what the animal had, less what it does not resist. It heals between two hits.
  local unit=marked("big-biter","laser",90,375)
  event=strike(unit,1000,"laser")
  near(unit.health,275,"after the first one") near(event.final_health,275,"the event") near(event.final_damage_amount,100,"its damage")
  strike(unit,100,"fire",100)
  near(unit.health,175,"a type it does not resist")
  strike(unit,1000,"laser",600)
  near(unit.health,85,"500 ticks of healing")
  event=strike(unit,1000,"laser",601)
  same(unit.health.." "..event.final_health,"0 0","the last one") near(event.final_damage_amount,100,"the damage of the last one")
  -- It never has more than its kind can have.
  unit=marked("big-biter","laser",90,375)
  strike(unit,1000,"laser",1000000)
  near(unit.health,275,"after a long rest")
  -- Another mod healed it since.
  unit=marked("big-biter","laser",90,375)
  unit.health=60
  local told={entity=unit,damage_type={name="laser"},original_damage_amount=40,final_damage_amount=40,final_health=0,tick=100}
  resistance.hit(told)
  near(unit.health,96,"what another mod gave it is lost")
  print("PASS a marked animal gets back what it resists, also of a hit that would kill")

  -- The marks of the dead go at once, those of the vanished in their turn, a few in each tick.
  storage={}
  local herd={}
  for i=1,40 do herd[i]=marked("big-biter","laser",50) end
  resistance.mark(herd[1],"physical",80)
  same(#storage.fed_adaptation.numbers,40,"an animal is listed twice")
  same(resistance.of(herd[1]).against,"physical","the second mark")
  resistance.forget(herd[2].unit_number)
  same(resistance.of(herd[2]),nil,"the dead one")
  for i=3,40,2 do herd[i].valid=false end
  local function left() local n=0 for _ in pairs(storage.fed_adaptation.marks) do n=n+1 end return n end
  resistance.sweep()
  assert(left()>=35,"a tick looked at more than a few: "..left())
  for _=1,20 do resistance.sweep() end
  same(left().." "..#storage.fed_adaptation.numbers,"20 20","who is left")
  for _,unit in ipairs(herd) do unit.valid=false end
  for _=1,20 do resistance.sweep() end
  same(left().." "..#storage.fed_adaptation.numbers,"0 0","nobody is left")
  print("PASS marks go with their animals")

  -- What a player reads at the animal under his mouse, he alone and as long as he looks at it.
  local lines={}
  rendering={draw_text=function(q)
    local line=q
    line.valid=true
    line.destroy=function() line.valid=false end
    lines[#lines+1]=line
    return line
  end}
  local players={{},{}}
  game.get_player=function(index) return players[index] end
  local function look(index,unit) players[index].selected=unit hint.selected{player_index=index} end
  local function text(node)
    if type(node)~="table" then return tostring(node) end
    if node[1]=="?" then return node[2][1]:match("%.(.*)") end
    local list={}
    for i=2,#node do list[#list+1]=text(node[i]) end
    if node[1]=="" then return table.concat(list) end
    return ({["fed-adapted.resists"]="resists %s",["fed-adapted.all"]="all damage %s%%",["fed-adapted.part"]="%s %s%%"})[node[1]]:format(table.unpack(list))
  end
  local target=marked("big-biter","laser+physical",80)
  look(1,target)
  look(2,marked("big-biter","all",75))
  same(text(lines[1].text)..", "..text(lines[2].text),"resists physical 80%, laser 80%, resists all damage 75%","the lines")
  same(lines[1].players[1]..#lines[1].players..lines[2].players[1],"112","who sees them")
  assert(lines[1].target.entity==target,"the line stands elsewhere")
  look(1,animal("big-biter",375))
  assert(not lines[1].valid and lines[2].valid and #lines==2,"the line stays, or a plain animal has one")
  look(2,nil)
  assert(not lines[2].valid and not next(storage.fed_resistance_hints),"the line of who looks away stays")
  look(1,{type="wall",unit_number=target.unit_number})
  same(#lines,2,"a wall has a line")
  look(1,target)
  lines[3].valid=false
  hint.forget(1)
  same(next(storage.fed_resistance_hints),nil,"the line of a dead animal")
  rendering=nil
  print("PASS a player reads what the animal under his mouse resists")
  leave()
end

-- The migration names every kind that 0.41 can have made for the types of the game: each alone, each pair, and all, at each
-- step, for every animal. A mod's turret may deal any of them. It makes each the animal it came from.
do
  local file=assert(io.open("mod/migrations/0.42.0.json"))
  local heirs,rows={},0
  for old,new in file:read("*a"):gmatch('%["([^"]+)", "([^"]+)"%]') do
    assert(not heirs[old],old.." twice")
    heirs[old],rows=new,rows+1
  end
  file:close()
  local GAME={"acid","electric","explosion","fire","impact","laser","physical","poison"}
  local sets={"all"}
  for i,one in ipairs(GAME) do
    sets[#sets+1]=one
    for j=i+1,#GAME do sets[#sets+1]=one.."-and-"..GAME[j] end
  end
  local wanted=0
  for _,name in ipairs(PARENTS) do
    for _,set in ipairs(sets) do
      for _,step in ipairs(name:find("^small") and {25,50} or {25,50,70,75,80,90}) do
        wanted=wanted+1
        same(heirs["fed-adapted-"..name.."-"..set.."-"..step],name,"the heir of "..name.." "..set.." "..step)
      end
    end
  end
  same(rows,wanted,"the rows of the migration")
end
print("PASS every adapted animal of 0.41 has an heir")

-- The types of another mod come in by themselves, those of the most turrets first. The set of all holds every type. A
-- type nobody defines and a minor part of a shot are none. The mod gone, its type is resisted no more.
do
  local raw=fixture("2.1").raw
  arm(raw)
  raw["damage-type"].plasma={type="damage-type",name="plasma",localised_name={"plasma-name"}}
  for i=1,9 do
    raw["damage-type"]["odd-"..i]={type="damage-type",name="odd-"..i}
    raw.ammo["odd-"..i]={name="odd-"..i,ammo_category="odd",ammo_type={action=hit("odd-"..i,5)}}
  end
  raw["electric-turret"].plasma={name="plasma",flags=BUILT,attack_parameters={cooldown=30,range=20,ammo_type={action={
    type="direct",action_delivery={type="instant",target_effects={{type="damage",damage={type="plasma",amount=50}},
      {type="damage",damage={type="impact",amount=5}},{type="damage",damage={type="gone",amount=50}}}}}}}}
  for i=1,2 do
    raw["electric-turret"]["odd-"..i]={name="odd-"..i,flags=BUILT,attack_parameters={cooldown=30,range=20,ammo_type={action=hit("odd-"..i,50)}}}
  end
  play(raw)
  same(words(raw["mod-data"]["fed-damage-types"].data.kinds),"physical explosion odd-1 odd-2 fire laser plasma odd-3 odd-4 odd-5 odd-6 odd-7 odd-8 odd-9","the types")
  local all=resistance.against(marked("big-biter","all",75))
  same(all["odd-9"].percent,.75,"a type of ammunition alone") same(all.impact,nil,"a type nobody deals")
  assert(resistance.holds("all","plasma") and not resistance.holds("all","impact") and resistance.holds("laser+physical","laser")
    and not resistance.holds("laser+physical","fire") and not resistance.holds("odd-1+plasma","odd"),"the types of a set")
  same(resistance.set_of{"plasma","laser"}.." "..resistance.set_of{"fire"},"laser+plasma fire","the names of sets")
  local both,one,gone=marked("big-biter","fire+plasma",50),marked("big-biter","plasma",50),marked("big-biter","fire",50)
  gone.valid=false
  local kept=marked("small-biter","fire",50)
  kept.name="big-biter"
  prototypes={entity=prototypes.entity,damage=prototypes.damage,mod_data={["fed-roles"]=raw["mod-data"]["fed-roles"],
    ["fed-damage-types"]={data={kinds={"physical","fire"},hits={physical=5}}}}}
  resistance.migrate()
  assert(resistance.of(both) and not resistance.of(one) and not resistance.of(gone),"the marks without the mod")
  same(#resistance.list(resistance.of(both)).." "..resistance.of(kept).name,"1 big-biter","what is left of a pair, and a new name")
  same(resistance.against(both).plasma,nil,"a type the game does not know")
  leave()
end
print("PASS the damage types of other mods")
return true
