local brood=require("campaign.brood")
local function reset()
  storage={fed_director={credits=80,income_tick=0,booked={},recon_credits=0,recon_booked={}}}
  settings={global={["fed-experience"]={value=true},["fed-difficulty"]={value="nightmare"}}}
end
reset()
local rules=require("campaign.wave_budget").rules{experience=true,difficulty="nightmare",
  economy={start_credits=80,credit_cap=100}}
rules.model_missions=true
local evolution=0.95
local enemy={index=2,get_evolution_factor=function() return evolution end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local player_force={index=1,recipes={}}
game={tick=0,forces={enemy=enemy,player=player_force},players={{force=player_force}},print=function() end}
prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}
local births,blocked={},false
defines={command={stop=6,compound=8},compound_command={return_last=2},distraction={by_enemy=3}}
local surface={name="nauvis",find_non_colliding_position=function() if not blocked then return {x=2,y=2} end end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=100+#births,name=args.name,position=args.position,force=args.force}
    u.destroy=function() u.valid=false end
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}
-- The spawning area and radius base-game spawners report on 2.1.25
-- (data/base/prototypes/entity/enemies.lua); a nest whose spawn holds
-- three kinds of units.
local nest={valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},unit_number=85,
  prototype={spawning_radius=2,spawning_spacing=1,radius=3.11,spawn_cooldown={min=360,max=150},
    result_units={{unit="big-biter",spawn_points={{evolution_factor=0.5,weight=0.3}}},
      {unit="medium-biter",spawn_points={{evolution_factor=0.5,weight=0.1}}},
      {unit="big-spitter",spawn_points={{evolution_factor=0.5,weight=0.1}}}}}}
local function step(tick)
  game.tick=tick
  brood.update(tick,rules)
end
local function count(list,name)
  local n=0
  for _,u in ipairs(list) do if (u.name or u)==name then n=n+1 end end
  return n
end
step(0)
assert(brood.role("unknown-spitter")==nil and brood.role("big-spitter")=="ranged")
assert(brood.role("fed-biter-5")=="melee" and brood.role("fed-spitter-5")=="ranged")
assert(brood.role("fed-reserve-spitter")==nil,"the 0.20 brood is retired")

-- An assault clutch hatches the nest's own spawn.
local spawn=brood.assault_spawn(nest,1)
assert(count(spawn,"big-biter")==1 and count(spawn,"medium-biter")==1 and count(spawn,"big-spitter")==1)
local paid=storage.fed_director.credits
-- Its base wants to hear what its neighbours lost until the eggs hatch.
local adaptation=require("campaign.adaptation")
local ask,asked=adaptation.ask,0
adaptation.ask=function(base,tick) assert(base==require("field.bases").get(storage.fed_combat,1) and tick==510) asked=asked+1 end
local n,due,list=brood.start_assault(nest,4,510,rules,1,nil,2110)
adaptation.ask=ask
assert(asked==1,"a clutch was bought and its base asked nobody")
assert(n==4 and due==510+math.ceil(4*160.5),"four eggs at the nest's cooldown")
assert(count(list,"big-biter")==2 and count(list,"medium-biter")==1 and count(list,"big-spitter")==1,
  "the clutch is split by spawn weight")
-- Each egg costs its fed-roles price: a big one 3 and a medium one 2 credits.
assert(storage.fed_director.credits==paid-11 and brood.status().spent==11,
  "the bank did not pay the clutch's prices")
assert(brood.start_assault(nest,4,511,rules,2,nil,2110)==0,"one assault clutch per nest")
-- With dear every egg is the dearest unit of the nest itself, of two that cost the same the first by name.
storage.fed_brood.assault_jobs,storage.fed_director.credits={},7
local _,_,dear,cost=brood.start_assault(nest,4,511,rules,2,nil,2110,nil,true)
assert(count(dear,"big-biter")==2 and #dear==2 and cost==6,"the dear clutch: "..table.concat(dear,","))
storage.fed_brood.assault_jobs={[85]={nest=nest,units=list,prices={3,3,2,3},remaining=4,due=due,expires=due+1800,assault=1}}
step(570)
assert(#births==0)
-- Each hatches as the plain animal and resists what its base knows of the defence.
local plan=adaptation.plan
adaptation.plan=function() return {against="laser",step=90,kinds={{kind="laser",share=1,step=90}}} end
step(2000)
adaptation.plan=plan
assert(#births==4,"four eggs hatch")
for i,unit in ipairs(births) do
  local mark=require("campaign.resistance").of(unit)
  assert(unit.name==list[5-i] and mark and mark.against=="laser" and mark.step==90,"what a hatched "..unit.name.." resists")
end
assert(brood.origin(births[1])==85,"the unit hatched from the clutch")
local roster=require("campaign.brood_units")
assert(roster.standby(births[1],births[1].commandable.command))
assert(not roster.standby(births[1],births[2].commandable.command))

-- A blocked hatchery keeps its clutch until it hatches or expires.
local old=#births
assert(brood.start_assault(nest,2,15060,rules,3,nil,16000)==2)
blocked=true
step(15500)
assert(#births==old, "blocked hatcheries cannot produce")
blocked=false
step(15560)
assert(#births==old+2)
assert(brood.start_assault(nest,2,15560,rules,4,nil,16500)==2)
nest.valid=false
step(16000)
assert(#births==old+2 and brood.status().queued==0,"a dead nest's clutch is dropped")
nest.valid=true

-- On Nightmare the Nightmare tier takes over half of the behemoths by evolution 1, a tenth of that from 0.95 on
-- for each hundredth of evolution, and none on Hard. A nest that hatches it by itself keeps its own share.
do
  local spawn_of=nest.prototype.result_units
  local function shares()
    local names={}
    for _,name in ipairs(brood.assault_spawn(nest,99)) do names[#names+1]=name end
    return table.concat(names,",")
  end
  nest.prototype.result_units={{unit="behemoth-biter",spawn_points={{evolution_factor=0.9,weight=0},{evolution_factor=1,weight=0.3}}}}
  for _,case in ipairs{{0.94,"nightmare","behemoth-biter"},{0.97,"nightmare","behemoth-biter,fed-biter-5"},{1,"hard","behemoth-biter"}} do
    evolution,settings.global["fed-difficulty"].value=case[1],case[2]
    assert(shares()==case[3],case[1].." on "..case[2]..": "..shares())
  end
  evolution,settings.global["fed-difficulty"].value,storage.fed_director.credits=1,"nightmare",80
  local _,_,eggs=brood.start_assault(nest,8,16000,rules,5,nil,99999)
  assert(count(eggs,"fed-biter-5")==4 and count(eggs,"behemoth-biter")==4,"half of the behemoths at evolution 1: "..table.concat(eggs,","))
  storage.fed_brood.assault_jobs={}
  -- A mod made the behemoths worth more than the Nightmare tier: they keep their place.
  local behemoth=prototypes.mod_data["fed-roles"].data.units["behemoth-biter"]
  behemoth.price,storage.fed_director.credits=7,80
  _,_,eggs=brood.start_assault(nest,8,16000,rules,5,nil,99999)
  assert(count(eggs,"behemoth-biter")==8,"weaker animals took the place of behemoths: "..table.concat(eggs,","))
  -- One that a mod made too tough for any wave has no price: first the Nightmare tier, and the behemoths keep their place.
  local nightmare=prototypes.mod_data["fed-roles"].data.units["fed-biter-5"]
  local priced=nightmare.price
  nightmare.price,storage.fed_brood.assault_jobs=nil,{}
  behemoth.price,storage.fed_director.credits=5,80
  _,_,eggs=brood.start_assault(nest,8,16000,rules,5,nil,99999)
  assert(count(eggs,"behemoth-biter")>0 and count(eggs,"fed-biter-5")==0,"a giant took the place of behemoths: "..table.concat(eggs,","))
  nightmare.price=priced
  -- Then the behemoth as well, which no clutch holds, and nobody takes its place.
  behemoth.price,storage.fed_brood.assault_jobs=nil,{}
  assert(shares()=="","a giant of the game's own name in a clutch: "..shares())
  behemoth.price=5
  nest.prototype.result_units[2]={unit="fed-biter-5",spawn_points={{evolution_factor=0.9,weight=0.1}}}
  storage.fed_director.credits=80
  _,_,eggs=brood.start_assault(nest,8,16000,rules,5,nil,99999)
  assert(count(eggs,"fed-biter-5")==2 and count(eggs,"behemoth-biter")==6,"the nest's own share: "..table.concat(eggs,","))
  settings.global["fed-difficulty"].value="hard"
  assert(shares()=="behemoth-biter","a clutch of Hard holds the Nightmare tier")
  settings.global["fed-difficulty"].value,nest.prototype.result_units,evolution,storage.fed_brood.assault_jobs="nightmare",spawn_of,0.95,{}
end

-- What the eggs of a save from before 0.41 hatch, whose special units no longer exist: the unit of their size.
do
  reset()
  storage.fed_brood={scout_jobs={},stock={},stock_size=0,local_count={},spots={},failed=0,spent=0,born=0,lost=0,retired=3,
    assault_jobs={[85]={nest=nest,remaining=6,prices={2,2,2,2,2,2},due=0,expires=9,
      units={"fed-tank-biter-1","fed-artillery-spitter-3","fed-swarm-biter-4","fed-ceramic-biter-5","fed-spitter-5","big-biter"}}}}
  storage.fed_brood_trials={fronts={},order={}}
  brood.migrate()
  assert(table.concat(storage.fed_brood.assault_jobs[85].units,",")=="small-biter,big-spitter,behemoth-biter,fed-biter-5,fed-spitter-5,big-biter",
    table.concat(storage.fed_brood.assault_jobs[85].units,","))
  assert(not storage.fed_brood_trials and not storage.fed_brood.retired,"what only the special units needed is kept")
end

-- The eggs of animals that went with their mod leave the clutch, and what they cost comes back; a clutch without any other goes.
do
  reset()
  storage.fed_brood={scout_jobs={},stock={},stock_size=0,local_count={},spots={},failed=0,spent=20,born=0,lost=0,
    assault_jobs={[85]={nest=nest,remaining=3,prices={3,7,2,1},units={"big-biter","gone-biter","medium-biter","gone-biter"},due=0,expires=9},
      [86]={nest=nest,remaining=1,prices={7},units={"gone-biter"},due=0,expires=9}}}
  storage.fed_director.brood_spent=20
  brood.migrate()
  local job=storage.fed_brood.assault_jobs[85]
  assert(table.concat(job.units," ")=="big-biter medium-biter" and table.concat(job.prices," ")=="3 2" and job.remaining==2,"the eggs that are left")
  assert(not storage.fed_brood.assault_jobs[86],"an empty clutch stays")
  assert(storage.fed_director.credits==94 and storage.fed_director.brood_spent==6 and storage.fed_brood.spent==6,"the price did not come back")
end

-- An animal that waits for its recall to a wave is no fighter whose group ended: it is not sent home, also when its nest falls.
do
  reset()
  storage.fed_combat={missions={},operations={},nests={},bases={},index={}}
  step(20000)
  local stock,orders=storage.fed_brood,0
  local fallen={valid=false}
  for id,home in pairs{[501]=nest,[502]=fallen,[503]=nest} do
    local u={valid=true,unit_number=id,name="big-biter",position={x=300,y=0},force=enemy,surface=surface}
    u.commandable={command={type=9},set_command=function() orders=orders+1 end}
    stock.stock[id]={unit=u,origin=85,home=home}
    stock.stock_size=stock.stock_size+1
  end
  stock.local_count[85],stock.herds=3,nil
  storage.fed_waves={records={},groups={},strays={{unit=stock.stock[501].unit},{unit=stock.stock[502].unit},{unit={valid=false}}}}
  defines.command.go_to_location,defines.distraction.none=2,0
  step(20060)
  assert(orders==1 and stock.stock[503].homing and not stock.stock[501].homing and not stock.stock[501].inherited and stock.stock[502],
    "an animal of a wave was sent home")
end

-- A clutch takes no more slots than it is given, but always one animal.
do
  reset()
  storage.fed_brood=nil
  step(0)
  local units_of=prototypes.mod_data["fed-roles"].data.units
  units_of["big-biter"].slots=10
  local spawn_of=nest.prototype.result_units
  nest.prototype.result_units={{unit="big-biter",spawn_points={{evolution_factor=0,weight=.2}}},{unit="medium-biter",spawn_points={{evolution_factor=0,weight=.8}}}}
  local n,_,list=brood.start_assault(nest,8,0,rules,1,nil,99999,nil,nil,15)
  assert(n==6 and count(list,"big-biter")==1,"15 slots hold "..table.concat(list,","))
  storage.fed_brood.assault_jobs={}
  nest.prototype.result_units={{unit="big-biter",spawn_points={{evolution_factor=0,weight=1}}}}
  assert(brood.start_assault(nest,8,0,rules,1,nil,99999,nil,nil,4)==1,"an animal larger than the gap never comes")
  units_of["big-biter"].slots,nest.prototype.result_units=2,spawn_of
end

-- The order of pairs is no contract: animals get their orders by unit number, scouts
-- whose walk home failed as well as fighters whose group ended.
do
  local ascending=pairs
  dofile("qa/lua/descending_pairs.lua")
  reset()
  step(20000)
  local stock,ordered=storage.fed_brood,{}
  for id=306,301,-1 do
    local scout=id>303
    local u={valid=true,unit_number=id,name=scout and "fed-scout-biter-1" or "big-biter",position={x=scout and 60 or 5,y=0},
      force=enemy,surface=surface}
    u.commandable={set_command=function(c) u.commandable.command=c ordered[#ordered+1]=id end}
    stock.stock[id]={unit=u,origin=nest.unit_number,home=nest,
      homing=scout and {tile={x=0,y=0},since=20000,reissues=0,failed_at=20000} or nil}
    stock.stock_size=stock.stock_size+1
    stock.local_count[nest.unit_number]=(stock.local_count[nest.unit_number] or 0)+1
  end
  defines.command.go_to_location,defines.distraction.none=2,0
  step(20060)
  pairs=ascending
  assert(table.concat(ordered," ")=="301 302 303 304 305 306","the brood gave its orders to "..table.concat(ordered," "))
end

-- A scout of the Director that cannot get home and belongs to no party leaves the stock and the
-- map: nothing would take it again. A scout in a party, a unit of another force and a fighter
-- leave the stock only, as plain units.
do
  reset()
  storage.fed_combat={missions={},operations={},nests={},bases={}}
  step(30000)
  local held,raised,units=storage.fed_brood,{},{}
  -- A stocked unit 60 tiles from its nest.
  local function stocked(id,name,homing,extra)
    local u={valid=true,unit_number=id,name=name,position={x=60,y=0},force=enemy,surface=surface}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    -- As a LuaEntity, a destroyed unit fails every read but its validity.
    u.destroy=function(args)
      raised[id]=args and args.raise_destroy
      for key in pairs(u) do u[key]=nil end
      setmetatable(u,{__index=function(_,key)
        if key=='valid' then return false end
        error('read '..tostring(key)..' of a destroyed unit',2)
      end})
    end
    for k,v in pairs(extra or {}) do u[k]=v end
    held.stock[id]={unit=u,origin=nest.unit_number,home=nest,homing=homing}
    held.stock_size=held.stock_size+1
    held.local_count[nest.unit_number]=(held.local_count[nest.unit_number] or 0)+1
    units[id]=u
    return u
  end
  -- Its walk home began at the given tick and failed last at failed_at, with that many reissues used.
  local function walk(since,failed_at,reissues) return {tile={x=0,y=0},since=since,failed_at=failed_at,reissues=reissues} end
  local scout="fed-scout-biter-1"
  local failed=stocked(401,scout,walk(29000,29900,2))
  local late=stocked(402,scout,walk(20000))
  local walking=stocked(403,scout,walk(29900,nil,0))
  local grouped=stocked(404,scout,walk(29000,29900,2))
  grouped.commandable.parent_group={valid=true}
  stocked(405,scout,walk(29000,29900,2))
  storage.fed_combat.missions[1]={recruits={[405]=true}}
  stocked(406,scout,walk(29000,29900,2),{force=player_force})
  stocked(407,"big-biter",walk(29000,29900,2))
  local orphan=stocked(408,scout,nil)
  held.stock[408].home={valid=false}
  step(30060)
  assert(not failed.valid and raised[401] and not held.stock[401],'a scout whose walk home failed twice stands on the map')
  assert(not late.valid and not held.stock[402],'a scout that was too long on its way home stands on the map')
  assert(walking.valid and held.stock[403],'a scout still walking home left the stock')
  for _,id in ipairs{404,405,406,407} do
    assert(units[id].valid and not held.stock[id] and units[id].commandable.command.type==defines.command.stop,
      'a unit of a party, another force or another kind was removed, or stays in the stock: '..id)
  end
  assert(not orphan.valid and not held.stock[408],'a scout whose base has no nest left stands on the map')
  assert(held.stock_size==1 and held.local_count[nest.unit_number]==1,'the stock does not count the scouts that are left')
end
print('PASS a scout that cannot get home and belongs to no party leaves the map')
