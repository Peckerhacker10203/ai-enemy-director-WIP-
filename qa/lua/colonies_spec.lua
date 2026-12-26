-- Run with the project's Lua 5.2 VM and mod/?.lua in package.path.
package.path="mod/?.lua;"..package.path
local requests,reports={},{}
-- Colony trips and their planner ask no model: the session records their orders and
-- their outcome.
package.loaded["inference.map_session"]={
  request=function(...) requests[#requests+1]={...}; return true end,
  take=function() end,
  assign=function() end,
  finished=function(...) reports[#reports+1]={...} end
}
local evolution=0.1
local colonies = require("campaign.colonies")
-- The groups of the running missions, the oldest first.
local function parties()
  local result={}
  for _,m in pairs(storage.fed_colonies and storage.fed_colonies.missions or {}) do
    if m.group.valid then result[#result+1]=m.group end
  end
  table.sort(result,function(a,b) return a.unique_id<b.unique_id end)
  return result
end
local force = {get_evolution_factor=function() return evolution end}
local player = {}
force.get_friend=function(other) return other==force end
force.get_cease_fire=function() return false end
defines={command={go_to_location=1, wander=2, compound=3,stop=4},distraction={none=0}}
local rules={difficulty="hard",recruit_limit=4}
local function world()
  storage={}
  game={forces={enemy=force,neutral={}},map_settings={enemy_expansion={enabled=true,max_expansion_distance=7,min_expansion_cooldown=14400}}}
  prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}
  local w={name="nauvis",index=1,no_enemies_mode=false,peaceful_mode=false,things={}, pollution=0,serial=20}
  function w.get_tile() return {name='grass-1',collides_with=function() return false end} end
  -- The free tile next to a spawner lies three tiles east of its centre. For a nest it is the nearest free one.
  function w.find_non_colliding_position(name,p,radius)
    if name~="biter-spawner" then return {x=p.x+3,y=p.y} end
    local best,least
    for dx=-radius,radius do for dy=-radius,radius do
      local q,d={x=p.x+dx,y=p.y+dy},dx^2+dy^2
      if d<=radius^2 and (not best or d<least) and w.can_place_entity{position=q} then best,least=q,d end
    end end
    return best
  end
  function w.entity(name,type,x,y,owner)
    w.serial=w.serial+1
    local e={valid=true,active=true,force=owner or force,unit_number=w.serial,position={x=x,y=y},name=name,type=type,surface=w}
    if type=="unit-spawner" then e.prototype={autoplace_specification={}} end
    e.destroy=function() e.valid=false return true end
    w.things[#w.things+1]=e
    return e
  end
  function w.find_entities_filtered(query)
    local found={}
    for _,e in ipairs(w.things) do
      local typ=query.type==nil or query.type==e.type
      if type(query.type)=="table" then for _,t in ipairs(query.type) do if t==e.type then typ=true end end end
      local p=query.position
      local owned=query.force==nil or query.force==e.force
      for _,f in ipairs(query.force or {}) do owned=owned or f==e.force end
      if e.valid and typ and owned and (not query.name or query.name==e.name)
          and (not p or (e.position.x-p.x)^2+(e.position.y-p.y)^2 <= query.radius^2) then found[#found+1]=e end
    end
    return found
  end
  w.get_pollution=function() return w.pollution end
  w.is_chunk_generated=function() return true end
  w.can_place_entity=function(q)
    return not w.block and #w.find_entities_filtered{type={"unit-spawner","turret","mining-drill"},position=q.position,radius=4}==0
      and #w.find_entities_filtered{type="transport-belt",position=q.position,radius=2.7}==0
  end
  w.create_entity=function(q)
    if not w.can_place_entity(q) then return end
    return w.entity(q.name,q.name:find("worm") and "turret" or "unit-spawner",q.position.x,q.position.y,q.force)
  end
  function w.create_unit_group(q)
    w.serial=w.serial+1
    local g={valid=true,unique_id=w.serial,members={},position=q.position,surface=w,force=q.force,is_script_driven=true}
    g.add_member=function(u) g.members[#g.members+1]=u u.commandable.parent_group=g end
    g.set_command=function(cmd) g.command=cmd end
    g.start_moving=function() end
    g.destroy=function() g.valid=false for _,u in ipairs(g.members) do u.commandable.parent_group=nil end end
    return g
  end
  function w.nest(x,y) return w.entity("biter-spawner","unit-spawner",x,y) end
  function w.units(n,k)
    local list={}
    for i=1,k do
      local u=w.entity("small-biter","unit",n.position.x,n.position.y+i/10)
      u.commandable={spawner=n};u.ai_settings={join_attacks=true};u.prototype={vision_distance=30}
      u.get_health_ratio=function() return 1 end
      list[i]=u
    end
    return list
  end
  function w.native(mother,x,y,tick)
    local u=w.units(mother,1)[1]; u.position={x=x,y=y}
    colonies.on_build_arrived{unit=u,tick=tick}
    local child=w.nest(x,y); colonies.on_built{entity=child,tick=tick+5}
    return child
  end
  return w
end
local function job(nest,tick,name)
  for _,s in ipairs(colonies.propose({},nest,tick,rules)) do if s.job==name then return s end end
end
local function move(group,p)
  for _,u in ipairs(group.members) do if u.valid then u.position={x=p.x,y=p.y} end end
end

do
  local w=world()
  local n=w.nest(0,0); w.units(n,9)
  local child=w.native(n,45,0,100)
  colonies.on_built{entity=child,tick=110}
  assert(not colonies.raid_allowed(child,150),"new daughter must receive physical supply")
  local spec=assert(job(n,300,"supply"))
  local id,cost=colonies.launch(spec,rules,300)
  assert(id and cost>=1 and cost<=rules.recruit_limit)
  local group=assert(parties()[1])
  group.position=child.position
  colonies.update(315,rules)
  assert(not colonies.raid_allowed(child,315),"expected group position must not deliver")
  move(group,child.position)
  colonies.update(330,rules)
  assert(colonies.raid_allowed(child,330),"actual arrival unlocks raids")
  colonies.update(345,rules)
  assert(not job(n,345,"supply"),"duplicate arrival generated another supply")
  game.tick=7531
  assert(colonies.status().supplied==0,"expired stock must disappear from the support report")
  assert(not colonies.raid_allowed(child,7531),"an outpost cannot raid indefinitely on one delivery")
  assert(colonies.raid_allowed(n,7531),"the failed connection does not disable a parent nest")
end
do
  local w=world();local n=w.nest(0,0);w.units(n,12)
  local child=w.native(n,55,0,10)
  for _,tick in ipairs{300,900} do
    local s=assert(job(n,tick,"supply"))
    assert(colonies.launch(s,rules,tick))
    local g=parties()[1]
    for _,u in ipairs(g.members) do u.destroy() end
    colonies.update(tick+15,rules)
  end
  assert(not colonies.raid_allowed(child,1000),"failed convoys grant no supply")
  w.units(child,6)
  assert(job(child,1200,"evacuate"),"a repeatedly cut-off outpost must allow withdrawal")
  game.map_settings.enemy_expansion.enabled=false
  assert(not job(n,1500,"supply"),"expansion disabled")
  w.peaceful_mode=true
  assert(#colonies.propose({},n,1500,rules)==0)
end
do
  local w=world(); local a=w.nest(0,0);local b=w.nest(0,32)
  local u=w.units(a,1)[1];local v=w.units(b,1)[1]
  local p={x=50,y=16};u.position=p;v.position=p
  colonies.on_build_arrived{unit=u,tick=30}
  colonies.on_build_arrived{unit=v,tick=32}
  local child=w.nest(51,16);colonies.on_built{entity=child,tick=35}
  assert(colonies.raid_allowed(child,35),"ambiguous migration must remain vanilla")
  local unknown=w.units(a,1)[1];unknown.commandable.spawner=nil
  unknown.position={x=95,y=16};u.position=unknown.position
  colonies.on_build_arrived{unit=unknown,tick=40}
  colonies.on_build_arrived{unit=u,tick=45}
  local disputed=w.nest(96,16);colonies.on_built{entity=disputed,tick=60}
  assert(colonies.raid_allowed(disputed,60),"unattributed settlers also make matching ambiguous")
end
do
  -- A nest in smoke keeps its units: they defend it where they stand, and no party that
  -- ignores its attackers holds a front (ECON-1). Without an outpost it has no job at all.
  local w=world(); local a=w.nest(0,0);w.units(a,9)
  w.pollution=50
  for tick=0,12000,600 do
    colonies.sample(a,tick)
    assert(#colonies.propose({},a,tick,rules)==0,"a nest in smoke sent its units away at tick "..tick)
  end
end
-- A guard or a nest role that a save of 0.33 still runs ends at once: its units are free, and
-- so are its nest and its front.
for _,name in ipairs{"guard","brood","lookout","rally"} do
  local w=world();local a=w.nest(0,0);w.units(a,9);w.native(a,45,0,100)
  local id=assert(colonies.launch(assert(job(a,300,"supply")),rules,300))
  local m=storage.fed_colonies.missions[id]
  local party=m.group.members
  m.spec={job=name,kind="colony",nest=a,destination={x=0,y=9},limit=3,min_count=1}
  assert(not colonies.update(315,rules)[id] and not m.group.valid,name.." of an old save goes on")
  for _,u in ipairs(party) do assert(not u.commandable.parent_group,name.." of an old save kept a unit") end
  storage.fed_colonies.sites[storage.fed_colonies.sites[a.unit_number].children[1]].incoming=nil
  assert(job(a,500,"supply"),"the nest of an old "..name.." has no job any more")
end
do
  -- What the bank bought for an attack goes with no colony job (ECON-6), though it has the
  -- lowest unit numbers. The nest keeps one of its own units.
  local w=world();local n=w.nest(0,0)
  local clutch=w.units(n,8);local own=w.units(n,3)
  storage.fed_brood={stock={}}
  for _,u in ipairs(clutch) do
    u.commandable.spawner=nil
    storage.fed_brood.stock[u.unit_number]={unit=u,origin=n.unit_number,home=n,clutch=true}
  end
  w.native(n,45,0,100)
  assert(colonies.launch(assert(job(n,300,"supply")),rules,300))
  local party=parties()[1].members
  assert(#party==2 and party[1]==own[1] and party[2]==own[2],"a convoy took units of the clutch")
  colonies.suspend()
  own[1].destroy();own[2].destroy()
  assert(not colonies.valid(job(n,600,"supply"),600,rules) and not colonies.launch(job(n,600,"supply"),rules,600),
    "a nest with one unit of its own sent a convoy")
end
do
  local w=world();local n=w.nest(0,0);w.units(n,12)
  local attacker=w.entity("car","car",-8,0,player)
  for _,t in ipairs{5,80,160} do colonies.on_damage{entity=n,cause=attacker,tick=t,final_damage_amount=10} end
  local s=assert(job(n,240,"fortify"));assert(s.destination.x<0)
  assert(colonies.launch(s,rules,240));local g=parties()[1]
  move(g,s.destination);colonies.update(255,rules)
  assert(#w.find_entities_filtered{type="turret"}==0,"construction takes time")
  w.block=true;colonies.update(2000,rules)
  assert(#w.find_entities_filtered{type="turret"}==0,"cannot build over a new obstruction")
end
do
  local w=world();local a=w.nest(0,0);local unit=w.units(a,12)[1]
  local p={x=55,y=24};unit.position=p
  local mine=w.entity("electric-mining-drill","mining-drill",55,24,player)
  local evidence=assert(colonies.observe(a,unit,100))
  assert(not job(a,120,"settle"))
  unit.position=a.position;colonies.deliver(a,evidence,130)
  mine.destroy();unit.position=p
  local clearing=assert(colonies.observe(a,unit,360))
  assert(not job(a,375,"settle"),"unreturned reconnaissance")
  unit.position=a.position;colonies.deliver(a,clearing,390)
  local settling=assert(job(a,405,"settle"))
  assert(colonies.launch(settling,rules,405)); local g=parties()[1]
  move(g,settling.destination);colonies.update(420,rules)
  colonies.update(435,rules)
  assert(#w.find_entities_filtered{type="unit-spawner"}==1)
  colonies.update(1500,rules)
  assert(#w.find_entities_filtered{type="unit-spawner"}==2,"colonists build once after occupation")
  local paid=0;for _,u in ipairs(g.members) do if not u.valid then paid=paid+1 end end
  assert(paid>=2,"settlement costs actual attending members")
end
do
  local w=world();local a=w.nest(0,0);w.units(a,9)
  local child=w.native(a,60,0,30)
  local s=assert(job(a,100,"supply"));assert(colonies.launch(s,rules,100))
  local g=parties()[1];move(g,{x=25,y=0})
  w.entity("straight-rail","straight-rail",30,0,player)
  local train=w.entity("locomotive","locomotive",31,0,player);train.speed=0.4
  colonies.update(120,rules)
  assert(g.command.type==defines.command.stop,"local train passage pauses the crossing")
  train.position={x=100,y=0}
  colonies.update(150,rules)
  assert(g.command.type==defines.command.stop,"wait for a quiet window")
  colonies.update(225,rules)
  assert(g.command.type==defines.command.go_to_location,"clear interval releases the crossing")
  move(g,child.position);colonies.update(240,rules)
  assert(colonies.raid_allowed(child,240))
end
-- A ramp stands on the ground, an elevated rail and its support do not hold up anybody.
for kind,stops in pairs{['elevated-straight-rail']=false,['rail-support']=false,['rail-ramp']=true} do
  local w=world();local a=w.nest(0,0);w.units(a,9)
  w.native(a,60,0,30)
  assert(colonies.launch(assert(job(a,100,"supply")),rules,100))
  local g=parties()[1];move(g,{x=25,y=0})
  w.entity(kind,kind,30,0,player)
  w.entity("locomotive","locomotive",31,0,player).speed=0.4
  colonies.update(120,rules)
  assert((g.command.type==defines.command.stop)==stops,kind..' and a train that passes')
end
do
  local w=world();local a=w.nest(0,0);w.units(a,12)
  local child=w.native(a,50,0,30)
  assert(colonies.raid_allowed(child,100,{difficulty="medium"}),"no supply gate below colony difficulty")
  local offer={difficulty="hard",defense_only=true,model_missions=true,recruit_limit=4}
  local specs=colonies.propose({},a,100,offer)
  assert(specs[1] and specs[1].job=="supply","rest allows a paid supply trip")
  assert(colonies.valid(specs[1],100,offer))
  for _,s in ipairs(specs) do assert(s.job~="settle" and s.job~="fortify") end
end
do
  -- Two destinations equally distant in opposite directions. A warning about
  -- the western approach is carried by the surviving convoy to its daughter.
  local w=world();local a=w.nest(-20,-10);w.units(a,12)
  local child=w.native(a,0,0,10);local u=w.units(child,8)[1]
  local west=w.entity("electric-mining-drill","mining-drill",-30,-45,player)
  local east=w.entity("electric-mining-drill","mining-drill",45,25,player)
  for _,d in ipairs{east,west} do u.position=d.position;colonies.deliver(child,colonies.observe(child,u,40),55) end
  for _,d in ipairs{east,west} do u.position=d.position;d.destroy();colonies.deliver(child,colonies.observe(child,u,70),90) end
  u.position=child.position
  local danger=w.entity("car","car",-20,-22,player)
  for _,t in ipairs{120,190,260} do colonies.on_damage{entity=a,cause=danger,tick=t,final_damage_amount=4} end
  local s=assert(job(a,300,"supply"));colonies.launch(s,rules,300)
  local g=parties()[1];move(g,child.position);colonies.update(315,rules)
  assert(job(child,330,"settle").destination.x==45,"daughter should prefer its previously known safe approach")
  assert(job(child,4100,"settle").destination.x==-30,"stale inherited warnings stop influencing a choice")
  local distant=w.entity("electric-mining-drill","mining-drill",-60,-2,player)
  u.position=distant.position;colonies.deliver(child,colonies.observe(child,u,420),435)
  distant.destroy();colonies.deliver(child,colonies.observe(child,u,450),465)
  assert(job(child,480,"settle").destination.x==-60,"located warning must not forbid the entire half of the map")
end
do
  local w=world();local a=w.nest(-60,0);local b=w.nest(60,0)
  local ua=w.units(a,10)[1];local ub=w.units(b,10)[1]
  local d=w.entity("electric-mining-drill","mining-drill",0,50,player)
  local second=w.entity("electric-mining-drill","mining-drill",60,52,player)
  local function evidence(n,u,drill,t)
    u.position=drill.position
    local report=colonies.observe(n,u,t)
    u.position=n.position;colonies.deliver(n,report,t+5)
  end
  evidence(b,ub,second,10);second.destroy();evidence(b,ub,second,20)
  evidence(a,ua,d,30);evidence(b,ub,d,30)
  d.destroy();evidence(a,ua,d,60);evidence(b,ub,d,60)
  assert(colonies.launch(assert(job(a,100,"settle")),rules,100))
  assert(colonies.launch(assert(job(b,100,"settle")),rules,100))
  local gs=parties()
  assert(#gs==2);for _,g in ipairs(gs) do move(g,d.position) end
  colonies.update(130,rules)
  assert(gs[1].command.type==defines.command.stop)
  assert(gs[2].command.destination.x==second.position.x,"rival chooses an already known free alternative")
  move(gs[2],second.position);colonies.update(160,rules);colonies.update(800,rules)
  assert(#w.find_entities_filtered{type="unit-spawner"}==4,"distinct paid occupied sites may complete concurrently")
end
-- A convoy decides on its way by its own count, with a host or without: it
-- turns home when no fit carrier is left and goes on otherwise (spec 5.9.3).
for _,link in ipairs{false,{roles={tactic="ready"}}} do
  local w=world();local n=w.nest(0,0);w.units(n,12);local child=w.native(n,62,0,10)
  storage.fed_link=link or {}
  assert(colonies.launch(assert(job(n,100,"supply")),rules,100))
  local g=parties()[1];move(g,{x=20,y=0})
  local wounds={}
  for i,u in ipairs(g.members) do u.get_health_ratio=function() return wounds[i] or 1 end end
  local way=g.command.destination
  wounds[1]=.2
  colonies.update(115,rules)
  assert(#g.members==2 and g.command.destination==way,"a convoy with a fit carrier turned back")
  g.members[1].destroy();wounds[2]=.5
  colonies.update(130,rules)
  assert(g.command.destination==way,"a carrier at half health does not count as fit")
  wounds[2]=.49
  colonies.update(145,rules)
  assert(g.command.destination.x==n.position.x+3,'a spent convoy does not walk to the free tile next to its spawner')
  local home=g.command
  colonies.update(160,rules)
  assert(g.command==home,'a convoy on its way home was sent home again')
  move(g,n.position);colonies.update(175,rules)
  assert(not colonies.raid_allowed(child,175))
  assert(#requests==0,'a convoy asked a model')
  assert(#reports>0 and reports[#reports][4]=="failure","a convoy that came home without delivering did not end as a failure")
end
-- Carriers that reached their daughter deliver, however badly they are wounded, and a
-- party that withdraws to its parent does not turn back.
do
  local w=world();local n=w.nest(0,0);w.units(n,12);local child=w.native(n,55,0,10)
  local function launch(nest,name,tick)
    assert(colonies.launch(assert(job(nest,tick,name)),rules,tick))
    local g=parties()[1]
    for _,u in ipairs(g.members) do u.get_health_ratio=function() return .2 end end
    return g
  end
  local g=launch(n,"supply",100)
  move(g,child.position);colonies.update(115,rules)
  assert(colonies.raid_allowed(child,115),"wounded carriers at their daughter did not deliver")
  w=world();n=w.nest(0,0);w.units(n,12);child=w.native(n,55,0,10)
  for _,tick in ipairs{300,900} do
    for _,u in ipairs(launch(n,"supply",tick).members) do u.destroy() end
    colonies.update(tick+15,rules)
  end
  w.units(child,6)
  g=launch(child,"evacuate",1200)
  local way=g.command
  move(g,{x=30,y=0});colonies.update(1215,rules)
  assert(g.command==way,"a wounded party that withdraws turned back")
end
-- The worm is the one of the evolution at which it is built, whatever the player can build
-- against it (ECON-7).
for _,case in ipairs{{0.1,"small"},{0.29,"small"},{0.3,"medium"},{0.4,"medium"},{0.6,"big"},{0.95,"behemoth"}} do
  evolution=0.1
  local w=world();local a=w.nest(0,0);w.units(a,12);local u=w.entity("car","car",12,0,player)
  for _,t in ipairs{5,90,165} do colonies.on_damage{entity=a,cause=u,tick=t,final_damage_amount=3} end
  local s=assert(job(a,300,"fortify"));assert(s.destination.x>0)
  colonies.launch(s,rules,300);local g=parties()[1];move(g,s.destination)
  colonies.update(315,rules);evolution=case[1];colonies.update(915,rules)
  local built=w.find_entities_filtered{type="turret"}
  assert(#built==1 and built[1].name==case[2].."-worm-turret","the worm at evolution "..case[1])
  assert(not g.members[1].valid and not g.members[2].valid,"builders paid the cost")
end
do
  local w=world()
  local engagements=require("field.engagements")
  local planner=require("campaign.operation_planner")
  local sites=require("campaign.colony_sites")
  local mother=w.nest(0,0);w.units(mother,14)
  local function notice(n) colonies.sample(n,0);engagements.on_spawned{entity=n} end
  notice(mother)
  local reads=0
  for i=1,540 do
    local n=w.nest(1000+i,0)
    notice(n)
    n.valid=nil;setmetatable(n,{__index=function(_,k) if k=="valid" then reads=reads+1;return true end end})
  end
  local child=w.native(mother,50,0,10);notice(child)
  assert(not colonies.raid_allowed(child,20,rules),"healthy observer 513 silently bypassed daughter supply")
  reads=0
  notice(w.nest(2000,0))
  assert(reads<10,"registering one observation scanned the entire nest population")
  for i=1,530 do notice(w.nest(3000+i,0)) end
  local s=engagements.state()
  assert(not s.index[mother.unit_number] and not s.index[child.unit_number],"fixture did not evict both combat observers")
  assert(not colonies.raid_allowed(child,120,rules))
  local supply=assert(job(mother,120,"supply"))
  storage.fed_link={roles={operation="ready"},session="test",pending={}}
  storage.fed_director=require("campaign.wave_budget").new(0)
  local offer={difficulty="hard",model_missions=true,recruit_limit=4,reserve=true,building_open=true}
  local launch,started=colonies.launch,nil
  colonies.launch=function(v) started=v.id return 90,1 end
  planner.launch(offer,210)
  colonies.launch=launch
  assert(started==supply.id,"parent outside the 512 combat observers never reaches the planner")
  storage.fed_link,storage.fed_director=nil,nil
  assert(colonies.launch(supply,rules,240));local convoy=parties()[1]
  for i=1,530 do notice(w.nest(4000+i,0)) end
  assert(not colonies.raid_allowed(child,250,rules))
  move(convoy,child.position);colonies.update(255,rules)
  assert(colonies.raid_allowed(child,260,rules) and colonies.status().delivered==1)
  assert(#sites.state().order<=512,"pure observation memory grew without bound")
  local miner=w.entity("electric-mining-drill","mining-drill",0,62,player)
  local scout=w.units(mother,1)[1]
  scout.position=miner.position
  local record=colonies.observe(mother,scout,300);scout.position=mother.position;colonies.deliver(mother,record,320)
  miner.destroy();scout.position=miner.position
  record=colonies.observe(mother,scout,390);scout.position=mother.position;colonies.deliver(mother,record,410)
  local work=assert(job(mother,435,"settle"));assert(colonies.launch(work,rules,435))
  local builders=parties()[1];move(builders,work.destination)
  colonies.update(450,rules);colonies.update(1050,rules)
  local founded=w.find_entities_filtered{position=work.destination,radius=8,type="unit-spawner"}
  assert(#founded==1 and not colonies.raid_allowed(founded[1],1050,rules),"paid construction rolled back in a full observer cache")
  -- The original children's limit was a second fail-open path on the same map.
  for i=1,15 do
    local daughter=w.native(mother,400+i*32,100,600+i*200)
    assert(not colonies.raid_allowed(daughter,600+i*200+8,rules),"real family member dropped")
  end
end
do
  local w=world();local mother=w.nest(0,0);w.units(mother,10)
  local child=w.native(mother,50,0,50)
  local watch=w.nest(0,200);w.units(watch,10);w.native(watch,50,200,60)
  assert(colonies.launch(assert(job(watch,1300,"supply")),rules,1300))
  local id=parties()[1].unique_id
  local sites=require("campaign.colony_sites")
  local st=sites.state()
  -- Layout written by the previous package with a paid group in flight.
  st.order={mother.unit_number,child.unit_number,watch.unit_number};st.protected=nil
  for _,e in pairs(st.sites) do e.protected_slot=nil;e.observer_slot=nil;e.child_slot=nil end
  for i=1,560 do colonies.sample(w.nest(500+i,200),1320) end
  assert(not colonies.raid_allowed(child,1320,rules) and parties()[1].unique_id==id)
  assert(st.sites[watch.unit_number] and st.sites[watch.unit_number].mission==id)
  child.destroy()
  for _=1,6 do colonies.next_origin(1335) end
  assert(not st.sites[child.unit_number] and #st.sites[mother.unit_number].children==0)
end
do
  local w=world();local mother=w.nest(0,0);local child=w.native(mother,52,0,0)
  local unreachable=w.nest(70,0)
  local empty=w.nest(74,0)
  local helper=w.nest(78,0);w.units(child,5);w.units(helper,5)
  local sites=require('campaign.colony_sites')
  local record=sites.get(child)
  record.failed=2;record.supplied=false
  local ask=assert(job(child,600,'seek-supply'),'isolated nest does not request a visible neighbor')
  assert(ask.other==unreachable.unit_number)
  assert(not job(helper,600,'supply'),'undelivered request created a supply route')
  assert(colonies.launch(ask,rules,600))
  local messenger=parties()[1]
  messenger.members[1].destroy();colonies.update(615,rules)
  ask=assert(job(child,750,'seek-supply'))
  assert(ask.other==empty.unit_number,'after a lost messenger try a different observed supplier')
  assert(colonies.launch(ask,rules,750))
  move(parties()[1],empty.position);colonies.update(765,rules)
  assert(not record.supplier and not job(empty,780,'supply'),'an empty donor promised a convoy')
  ask=assert(job(child,900,'seek-supply'));assert(ask.other==helper.unit_number)
  assert(colonies.launch(ask,rules,900))
  move(parties()[1],helper.position);colonies.update(915,rules)
  assert(record.parent==mother.unit_number and not colonies.raid_allowed(child,915,rules))
  local delivery=assert(job(helper,930,'supply'),'messenger failed to deliver the request')
  assert(not job(mother,930,'supply'),'two suppliers can dispatch the same convoy')
  assert(colonies.launch(delivery,rules,930))
  move(parties()[1],child.position);colonies.update(945,rules)
  assert(colonies.raid_allowed(child,945,rules) and record.parent==mother.unit_number)
  assert(colonies.status().delivered==1)
end
do
  -- A front-gated offer funds no colony job: propose, validate and launch all refuse it.
  local w=world();local n=w.nest(0,0);w.units(n,9);w.native(n,45,0,100)
  local gated={}
  for k,v in pairs(rules) do gated[k]=v end
  gated.front_gate='wave_cooldown'
  assert(#colonies.propose({},n,300,gated)==0,'a gated offer proposed a colony job')
  local spec=assert(job(n,300,'supply'))
  assert(not colonies.valid(spec,300,gated),'a gated offer validated a colony job')
  assert(not colonies.launch(spec,gated,300) and #parties()==0,'a gated offer recruited a colony party')
  assert(colonies.launch(spec,rules,300),'the open offer still launches the job')
end
-- A convoy goes round the turrets the base of its nest knows, there and home, and does not
-- leave where no way leads round. Measured on 2.1.28 (scene wood, 16 parties of founders past a
-- factory their base knew): 2 walked straight into its turrets, and all of them died.
do
  local bases,exposure=require("field.bases"),require("field.walk_exposure")
  local function known(guns)
    local w=world()
    game.surfaces={nauvis=w}
    local n=w.nest(0,0);w.units(n,9)
    local child=w.native(n,200,0,100)
    storage.fed_combat={nests={{id=n.unit_number,nest=n}},index={[n.unit_number]=1}}
    bases.migrate(storage.fed_combat)
    local book=bases.book(storage.fed_combat,n)
    for i,p in ipairs(guns) do
      book.defenses[i]={id=900+i,name="gun-turret",type="ammo-turret",position={x=p[1],y=p[2]},reach=18,seen=100}
    end
    return n,child,book
  end
  local function follow(g,from,to,gun,tick)
    local legs=0
    while true do
      local p=g.command.destination
      assert(exposure.dist2(gun,from,p)>=18^2,"a convoy walks into a reach its base knows")
      legs,from=legs+1,p
      if (p.x-to.x)^2+(p.y-to.y)^2<=16 then return legs,tick end
      assert(legs<20,"the convoy does not arrive")
      move(g,p)
      -- The engine parks the centre some tiles short of its point.
      g.position={x=p.x,y=p.y+8}
      tick=tick+15
      colonies.update(tick,rules)
    end
  end
  local n,child=known{{100,0}}
  assert(colonies.launch(assert(job(n,300,"supply")),rules,300))
  local g=parties()[1]
  local legs,tick=follow(g,n.position,child.position,{x=100,y=0},300)
  assert(legs>1 and child.valid)
  -- Its carriers are spent there: it goes home the same careful way.
  move(g,{x=180,y=0})
  g.position={x=180,y=0}
  for _,u in ipairs(g.members) do u.get_health_ratio=function() return .2 end end
  colonies.update(tick+15,rules)
  assert(follow(g,{x=180,y=0},{x=3,y=0},{x=100,y=0},tick+15)>1,"the way home leads through the reach")
  -- The engine leads it round a wood toward the reach: it turns home while it lives, and the
  -- nest sends nobody there for 1,800 ticks.
  n=known{{100,0}}
  assert(colonies.launch(assert(job(n,300,"supply")),rules,300))
  g=parties()[1]
  move(g,{x=70,y=-10})
  g.position={x=74,y=-10}
  colonies.update(315,rules)
  assert(g.command.destination.x>10,"a convoy 9 tiles off the reach turned home")
  g.position={x=79,y=-8}
  colonies.update(330,rules)
  assert(g.command.destination.x<10,"a convoy follows its centre into the reach")
  assert(storage.fed_colonies.sites[n.unit_number].closed["200:0"]==330+1800,"the nest sends the next one the same way at once")
  -- One a scout found gone is in nobody's way.
  local book
  n,child,book=known{{100,0}}
  book.defenses[1].unconfirmed=200
  assert(colonies.launch(assert(job(n,300,"supply")),rules,300))
  assert(parties()[1].command.destination.x==200,"a convoy goes round a turret that is gone")
  -- A line without a way round: nobody leaves, and the nest asks again after 1,800 ticks. A
  -- clearing on its own side is settled meanwhile.
  local line={}
  for y=-400,400,20 do line[#line+1]={100,y} end
  n=known(line)
  local spec=assert(job(n,300,"supply"))
  assert(not colonies.launch(spec,rules,300) and #parties()==0,"a convoy left for a closed line")
  assert(not job(n,2099,"supply") and job(n,2100,"supply"),"the nest asks at once or never again")
  storage.fed_colonies.sites[n.unit_number].clearings={{p={x=180,y=30},seen=2100},{p={x=-60,y=0},seen=2100}}
  local site=assert(job(n,2110,"settle"))
  assert(site.destination.x==180 and not colonies.launch(site,rules,2110))
  assert(assert(job(n,2110,"settle")).destination.x==-60,"a closed clearing keeps the nest from settling another")
  -- Its place was taken by another party, and the way to the next one is closed: it goes home.
  storage.fed_colonies.sites[n.unit_number].closed=nil
  storage.fed_colonies.sites[n.unit_number].clearings={{p={x=-60,y=0},seen=2100},{p={x=180,y=30},seen=2100}}
  assert(colonies.launch(assert(job(n,2110,"settle")),rules,2110))
  local g=parties()[1]
  storage.fed_colonies.claims[999]={x=-60,y=0}
  move(g,{x=-60,y=0})
  g.position={x=-60,y=0}
  colonies.update(2115,rules)
  assert(g.command.destination.x==3,"founders were sent on through a closed line")

  -- A daughter behind such a line does not keep the convoys from the one founded after it, and the convoy that did not
  -- leave has failed for it.
  local far
  n,far,book=known(line)
  local w,sites=game.surfaces.nauvis,storage.fed_colonies.sites
  local near=w.native(n,-60,0,110)
  sites[far.unit_number].supplied=true
  local function refused(nest,tick,name)
    local party=assert(job(nest,tick,name))
    assert(not colonies.launch(party,rules,tick) and #parties()==0,"a party left for a closed line")
    return party.other
  end
  local function brings(child,tick)
    local spec=assert(job(n,tick,"supply"))
    assert(spec.other==child.unit_number and colonies.launch(spec,rules,tick),"the convoy goes to another daughter")
    local g=parties()[1]
    move(g,child.position)
    g.position=child.position
    for i=1,20 do if #parties()>0 then colonies.update(tick+15*i,rules) end end
    assert(#parties()==0 and sites[child.unit_number].supplied,"the convoy brought nothing")
  end
  assert(refused(n,300,"supply")==far.unit_number and sites[far.unit_number].failed==1)
  brings(near,300)
  assert(sites[far.unit_number].supplied)
  sites[near.unit_number].next_supply=900
  brings(near,900)
  assert(not job(far,600,"seek-supply") and not job(far,600,"evacuate"),"one convoy that did not leave cuts it off")
  assert(refused(n,2100,"supply")==far.unit_number)
  assert(sites[far.unit_number].failed==2 and not sites[far.unit_number].supplied and colonies.status().failed==2)
  assert(job(far,2100,"evacuate"),"a daughter behind a closed line does not give up")
  -- It asks a neighbour, and where no way leads to that the next one.
  local shut,open=w.nest(226,0),w.nest(200,33)
  book.defenses[#book.defenses+1]={id=990,name="gun-turret",type="ammo-turret",position={x=230,y=0},reach=18,seen=100}
  storage.fed_combat.nests[2]={id=far.unit_number,nest=far}
  storage.fed_combat.index[far.unit_number]=2
  bases.migrate(storage.fed_combat)
  bases.book(storage.fed_combat,far).defenses=book.defenses
  w.units(far,3)
  assert(not job(far,2399,"seek-supply") and refused(far,2400,"seek-supply")==shut.unit_number)
  assert(assert(job(far,2400,"seek-supply")).other==open.unit_number,"it asks the neighbour it cannot reach again and again")
  -- A supplier that has no way to it is none.
  sites[far.unit_number].supplier,sites[far.unit_number].supplier_until=n.unit_number,99999
  assert(refused(n,3900,"supply")==far.unit_number and not sites[far.unit_number].supplier,"it waits for a supplier that cannot come")
  -- The line falls: it is served again.
  bases.book(storage.fed_combat,n).defenses={}
  brings(near,4530)
  assert(not job(n,5699,"supply"))
  brings(far,5700)
  assert(sites[far.unit_number].failed==0 and not job(far,5999,"seek-supply"))
end
print("PASS convoys go round the turrets their base knows")

-- A nest with units and a place it may settle, and the book of its base.
local bases=require("field.bases")
local function settlers(x,tick)
  local w=world()
  game.surfaces={nauvis=w}
  local n=w.nest(0,0);w.units(n,9)
  storage.fed_combat={nests={{id=n.unit_number,nest=n}},index={[n.unit_number]=1}}
  bases.migrate(storage.fed_combat)
  colonies.sample(n,tick)
  local e=storage.fed_colonies.sites[n.unit_number]
  e.clearings={{p={x=x,y=0},seen=tick}}
  return w,n,e,bases.book(storage.fed_combat,n)
end
-- They stand at their place and have worked for long enough.
local function build(n,tick)
  assert(colonies.launch(assert(job(n,tick,"settle")),rules,tick))
  local g=parties()[1]
  move(g,g.command.destination)
  g.position=g.command.destination
  colonies.update(tick+15,rules)
  return function()
    colonies.update(tick+615,rules)
    colonies.suspend()
  end
end
local function nests(w,x,radius) return #w.find_entities_filtered{type="unit-spawner",position={x=x,y=0},radius=radius or 16} end

-- A nest that its mod sets by a script alone founds one of the game's own, one that grows on the map its like. Giants of a mod do
-- not go: a nest with nobody else sends nobody.
do
  local families=require("compat.enemy_families")
  local is_nest=families.is_nest
  families.is_nest=function(name) return name=="hive" or name=="wreck" or is_nest(name) end
  for _,row in ipairs{{"hive",{autoplace_specification={}},"hive"},{"wreck",{},"biter-spawner"}} do
    local w,n=settlers(100,100)
    n.name,n.prototype=row[1],row[2]
    build(n,200)()
    local found=w.find_entities_filtered{type="unit-spawner",position={x=100,y=0},radius=16}
    assert(#found==1 and found[1].name==row[3],row[1].." founded "..(found[1] and found[1].name or "nothing"))
  end
  families.is_nest=is_nest
  local w,n=settlers(100,100)
  prototypes.mod_data["fed-roles"].data.units["fed-giant"]={role="biter",chassis="biter",tier=5,slots=10}
  local spec=assert(job(n,200,"settle"))
  for _,u in ipairs(w.find_entities_filtered{type="unit"}) do u.name="fed-giant" end
  assert(require("field.recruitment").capacity(n,4,1)==4 and not colonies.valid(spec,200,rules),"giants die for a nest")
end

-- Settlers keep out of the range of artillery their base knows (0.40), whatever a walking unit meets of it.
do
  prototypes.entity={}
  local function gun(name,kind,range) return {name=name,type=kind,attack_parameters={range=range,min_range=0,turn_range=1}} end
  local cannon={cannon={attack_parameters={range=224,min_range=32}}}
  local kinds={["artillery-turret"]={name="artillery-turret",type="artillery-turret",guns=cannon},["artillery-wagon"]={name="artillery-wagon",
    type="artillery-wagon",guns=cannon},["long-gun"]=gun("long-gun","ammo-turret",50),["far-laser"]=gun("far-laser","electric-turret",150),
    ["gun-turret"]=gun("gun-turret","ammo-turret",18)}
  local function seen(name,kind,x,reach) return {id=900,name=name,type=kind,position={x=x,y=0},reach=reach,seen=100} end
  local function shells(name,kind,x) return {id=900,name=name,kind=kind,position={x=x,y=0},shelled=true,seen=100,hops=0} end
  local function settles(change)
    local w,n,e,book=settlers(100,100)
    prototypes.entity=setmetatable(kinds,{__index={["small-biter"]={collision_mask={layers={player=true}}}}})
    change(book,w,n)
    return job(n,200,"settle")~=nil,w,n,book
  end
  local function by_sight(name,kind,x,reach) return settles(function(book) book.defenses={seen(name,kind,x,reach)} end) end
  assert(settles(function() end),"the scene settles nothing")
  assert(not by_sight("artillery-turret","artillery-turret",320,0) and by_sight("artillery-turret","artillery-turret",325,0),
    "the range of artillery a unit saw")
  assert(not by_sight("far-laser","electric-turret",240,150),"the range of a gun that covers all the country")
  assert(by_sight("gun-turret","ammo-turret",130,18),"a gun turret keeps settlers as far off as artillery")
  assert(settles(function(book)
    book.defenses={seen("artillery-turret","artillery-turret",150,0)}
    book.defenses[1].destroyed=150
  end),"artillery that is gone keeps the settlers away")
  for _,kind in ipairs{"artillery-turret","artillery-wagon"} do
    assert(not settles(function(book) book.cards={shells(kind,kind,-120)} end),kind.." that shells the base")
    assert(settles(function(book) book.cards={shells(kind,kind,-130)} end),kind.." out of range")
    -- Research lengthens the range: such a gun reaches as far as the nest it shelled, at least.
    assert(not settles(function(book)
      book.cards={shells(kind,kind,-180)}
      book.cards[1].shot_range=280
    end),kind.." that was seen to reach farther")
  end
  local function sighted(age,kind,reach)
    return settles(function(book)
      book.defenses={seen(kind,kind=="far-laser" and "electric-turret" or kind,150,reach)}
      book.defenses[1].seen=200-age
    end)
  end
  assert(not sighted(215999,"artillery-turret",0) and sighted(216000,"artillery-turret",0),"artillery once seen closes its range for good")
  assert(not sighted(215999,"far-laser",150) and sighted(216000,"far-laser",150),"a gun over all the country once seen")
  assert(not settles(function(book) book.cards={shells("long-gun","ammo-turret",55)} end),"a turret that shells the base")
  assert(settles(function(book)
    book.cards={shells("artillery-turret","artillery-turret",150)}
    book.cards[1].shelled=nil
  end),"any card counts as artillery")
  -- It is heard of only when they are there: they build nothing.
  local _,w,n,book=settles(function() end)
  local done=build(n,200)
  book.defenses={seen("artillery-turret","artillery-turret",150,0)}
  done()
  assert(nests(w,100)==0,"a nest was founded under artillery")

  -- A place where a nest fell to artillery rests for an hour, for every nest.
  local function died(cause,x,tick)
    return function(_,w)
      local fallen=w.nest(x,0)
      local by=cause and w.entity(cause,cause,x+200,0,player)
      if by then by.prototype=kinds[cause] end
      colonies.on_nest_died{entity=fallen,cause=by,tick=tick}
      fallen.destroy()
    end
  end
  assert(not settles(died("artillery-turret",130,150)) and not settles(died("artillery-wagon",100,150)),"the place of a nest that fell is settled at once")
  assert(settles(died("artillery-turret",133,150)),"a nest that fell elsewhere")
  assert(settles(died("gun-turret",100,150)) and settles(died(nil,100,150)),"a nest that fell to something else")
  local _,_,m=settles(died("artillery-turret",100,150))
  local e=storage.fed_colonies.sites[m.unit_number]
  e.clearings[1].seen=216100
  assert(not job(m,216149,"settle") and job(m,216150,"settle"),"the rest of an hour")
  for i=1,40 do died("artillery-turret",1000+100*i,300+i)(nil,game.surfaces.nauvis) end
  local fallen=storage.fed_colonies.fallen
  assert(#fallen==32 and fallen[1].tick==340 and fallen[32].tick==309,"the 32 newest are kept")
  prototypes={entity={["small-biter"]={collision_mask={layers={player=true}}}}}
end
print("PASS settlers keep out of the range of artillery")

-- A nest at a won outpost (0.40): the wave that razed it tells its base, whose founders go there within bounds.
do
  local won=require("campaign.won_places")
  local options
  require("campaign.map_rules").get=function() return options end
  local wave,member,hears
  -- A wave of the base razes what stands at x, and is in call of its base.
  local function raze(w,n,x,tick,kind,y)
    won.razed{cause=member,tick=tick,entity={type=kind or "mining-drill",position={x=x,y=y or 0}}}
  end
  local function report(n,tick) won.report(storage.fed_combat,wave,function() return hears and n end,tick) end
  local function scene()
    options={outpost_nests=true,difficulty="hard"}
    local w,n,e,book=settlers(100,0)
    game.tick,game.forces.player=1000,player
    e.clearings={}
    local group={valid=true,unique_id=7}
    member={valid=true,type="unit",unit_number=9000,commandable={parent_group=group}}
    wave={base=storage.fed_combat.nests[1].base,notes={cards={}},members={[9000]=member},group=group}
    storage.fed_waves={records={[7]=wave},groups={}}
    hears=true
    return w,n,e,book
  end
  local function conquer(x,tick)
    local w,n,e,book=scene()
    raze(w,n,x or 100,tick or 1000)
    report(n,tick or 1000)
    return w,n,e,book
  end
  local function goes(n,tick) local v=job(n,tick,"settle") return v and v.destination.x end

  -- What a won place is, and who hears of it.
  local w,n,e,book=conquer()
  assert(goes(n,1100)==100 and #e.clearings==1 and not wave.ruins,"nobody goes to a won outpost")
  report(n,1100)
  assert(#e.clearings==1,"the wave tells of it twice")
  local st=storage.fed_colonies
  assert(st.won[1].p~=nil and st.won[1].seen==1000 and st.won[1].p.x==100,"the won place")
  for _,kind in ipairs{"electric-pole","transport-belt","radar","stone-wall"} do
    w,n=scene()
    raze(w,n,100,1000,kind);report(n,1000)
    assert(not goes(n,1100),"a razed "..kind.." is an outpost")
  end
  w,n=scene()
  won.razed{cause={valid=true,type="unit",unit_number=1,commandable={}},tick=1000,entity={type="lab",position={x=100,y=0}}}
  hears=false
  raze(w,n,100,1000);report(n,1000)
  assert(not goes(n,1100) and wave.ruins[1].p.x==100,"a wave out of call told its base, or forgot the place")
  hears=true
  report(n,1100)
  assert(goes(n,1110)==100,"the wave does not tell it once it is back")
  -- Another machine within 64 tiles that nobody saw gone: a part of a factory.
  local function lab(id,x,seen,kind) return {id=id,kind=kind or "lab",name="lab",position={x=x,y=0},seen=seen or 900,hops=0} end
  local function beside(change)
    w,n,e,book=scene()
    raze(w,n,100,1000)
    change(book.cards,wave.notes)
    report(n,1000)
    return goes(n,1100)==nil and wave.ruins~=nil
  end
  assert(beside(function(cards) cards[1]=lab(1,164) end) and not beside(function(cards) cards[1]=lab(1,165) end),"a machine of the book")
  assert(beside(function(_,notes) notes.cards[1]=lab(1,40) end),"a machine the wave itself saw")
  assert(not beside(function(cards) cards[1]=lab(1,120,900,"electric-pole") end),"a pole makes it a factory")
  assert(not beside(function(cards,notes) cards[1],notes.missing=lab(1,120),{[1]=950} end),"a machine the wave saw gone still stands")
  assert(beside(function(cards,notes) cards[1],notes.missing=lab(1,120,960),{[1]=950} end),"a machine seen since is gone")
  w,n,e,book=scene()
  book.cards[1]=lab(1,120,900)
  raze(w,n,100,36901);report(n,36901)
  assert(goes(n,37000)==100,"what was seen 36,001 ticks ago counts")
  book.cards[1]=nil
  -- One place for all that lies within 32 tiles of the first building, 8 places at most.
  w,n=scene()
  for i=0,20 do raze(w,n,100+8*i,1000+i) end
  assert(#wave.ruins==5 and wave.ruins[1].tick==1004 and wave.ruins[2].p.x==140,"the places of a wave")
  for i=1,9 do raze(w,n,1000*i,1100) end
  assert(#wave.ruins==8,"a wave notes places without end")

  -- It goes to the member nearest to the place.
  w,n=scene()
  local near=w.nest(20,0)
  storage.fed_combat.nests[2]={id=near.unit_number,nest=near};storage.fed_combat.index[near.unit_number]=2
  bases.migrate(storage.fed_combat)
  w.units(near,9)
  raze(w,n,100,1000);report(n,1000)
  assert(goes(near,1100)==100 and not goes(n,1100),"the place went to a member farther away")
  -- But only to one from which the map lets founders go: not nearer than its least distance, not beyond the greatest.
  local function members(near,far,change)
    w,n=scene()
    game.map_settings.enemy_expansion.min_expansion_distance=3
    n.active=false
    local list={}
    for i,x in ipairs{near,far} do
      list[i]=w.nest(100-x,0)
      w.units(list[i],9)
      storage.fed_combat.nests[i+1]={id=list[i].unit_number,nest=list[i]}
      storage.fed_combat.index[list[i].unit_number]=i+1
    end
    bases.migrate(storage.fed_combat)
    for i=2,3 do assert(storage.fed_combat.nests[i].base==wave.base,"the scene has two bases") end
    if change then change() else raze(w,n,100,1000) end
    report(n,1000)
    return goes(list[1],1100)==100,goes(list[2],1100)==100
  end
  local first,second=members(80,110)
  assert(not first and second,"the place went to a member too near to it")
  first,second=members(95,96)
  assert(not first and second,"the least distance of the map")
  -- What falls beside a place that is won already: it is asked from that place, where the founders go.
  first,second=members(80,110,function()
    storage.fed_colonies.won={{p={x=100,y=0},seen=900}}
    raze(w,n,120,1000)
  end)
  assert(not first and second and #storage.fed_colonies.won==1,"the distance is asked from what fell last")
  first,second=members(96,110)
  assert(first and not second,"the place went to a member farther away than need be")
  first,second=members(80,90)
  assert(not first and not second and wave.ruins and not storage.fed_colonies.won,"a place out of the map's distances was won")
  w,n=scene()
  n.active=false
  raze(w,n,100,1000)
  report(n,1000)
  assert(wave.ruins and not storage.fed_colonies.won,"a base without a living nest took a place")

  -- The bounds: the setting, the difficulty and the expansion of the map, also of the founders on their way.
  for name,change in pairs{setting=function() options.outpost_nests=false end,difficulty=function() options.difficulty="medium" end,
      expansion=function() game.map_settings.enemy_expansion.enabled=false end} do
    w,n=scene()
    raze(w,n,100,1000)
    change();report(n,1000)
    assert(wave.ruins and not storage.fed_colonies.won,"a place was won against the "..name)
    w,n=conquer()
    change()
    assert(not goes(n,1100),"founders are offered against the "..name)
    w,n=conquer()
    local done=build(n,1100)
    change();done()
    assert(nests(w,100)==0,"a nest was founded against the "..name)
  end
  options={outpost_nests=true,difficulty="nightmare"}
  w,n=scene()
  options.difficulty="nightmare"
  raze(w,n,100,1000);report(n,1000)
  assert(goes(n,1100)==100,"nobody founds a nest on Nightmare")
  -- The distance of the map's expansion: 7 chunks at most.
  w,n=conquer(224)
  assert(goes(n,1100)==224,"the place at the end of the distance")
  w,n=conquer(225)
  assert(not goes(n,1100),"founders go beyond the map's own distance")
  assert(wave.ruins,"the wave forgot a place that nobody may go to")
  game.map_settings.enemy_expansion.max_expansion_distance=8
  report(n,1100)
  assert(goes(n,1100)==225,"the distance is not that of the map")

  -- Every reach the base knows, as it was felt and all around the turret.
  local function guarded(x,reach,change)
    return function(book)
      book.defenses={{id=900,name="gun-turret",type="ammo-turret",position={x=x,y=0},reach=reach,seen=900,arc={{x=1,y=0},{x=1,y=0}}}}
      if change then change(book) end
    end
  end
  local function offered(change)
    w,n,e,book=conquer()
    change(book)
    return goes(n,1100)==100
  end
  assert(not offered(guarded(125,18)) and offered(guarded(127,18)),"the reach of a turret and 8 tiles more")
  assert(not offered(guarded(129,18,function(book) book.reaches={["gun-turret"]={factor=1.25,tick=1000}} end)),"the reach felt")
  assert(offered(guarded(110,18,function(book) book.defenses[1].destroyed=950 end)),"a turret that is gone")
  local function aged(name,range)
    return offered(guarded(110,range,function(book)
      prototypes.entity[name]={name=name,type="electric-turret",attack_parameters={range=range,min_range=0,turn_range=1}}
      book.defenses[1].name,book.defenses[1].seen=name,1100-216000
    end))
  end
  assert(aged("far-laser",150) and not aged("near-laser",24),"a gun over all the country closes a won place for good, or any turret is forgotten")
  w,n,e,book=conquer()
  local done=build(n,1100)
  guarded(117,18)(book);done()
  assert(nests(w,100)==0,"a nest was founded in a reach heard of meanwhile")

  -- Founders find a machine of a player within 64 tiles, a turret of his within 32 or a nest within 32: they go home and
  -- nobody comes again. What else is left of an outpost does not stop them.
  local function finds(x,kind,owner,change)
    w,n,e,book=conquer()
    local done=build(n,1100)
    w.entity(kind,kind,x,0,owner or player)
    if change then change(w,book) end
    local before=nests(w,100,24)
    done()
    local built=nests(w,100,24)-before
    w.units(n,9)
    storage.fed_colonies.settle_ready=nil
    return built==0,goes(n,3000)
  end
  for _,kind in ipairs{"transport-belt","inserter","pipe","electric-pole","straight-rail","container","wall","radar","entity-ghost","character"} do
    assert(not finds(105,kind),"a "..kind.." that is left sends the founders home")
  end
  for _,case in ipairs{{"assembling-machine",163,165},{"mining-drill",163,165},{"roboport",163,165},{"ammo-turret",131,133},
      {"artillery-turret",131,133},{"unit-spawner",131,133,force}} do
    local empty,again=finds(case[2],case[1],case[4])
    assert(empty and not again,"a nest beside a "..case[1]..", or its founders come again")
    assert(not finds(case[3],case[1],case[4]),"a "..case[1].." far enough away")
  end
  assert(not finds(110,"turret",force),"a worm sends the founders home")
  assert(not finds(120,"lab",{}),"a machine of nobody they fight")
  -- The ruins of a mod, on a force without players, are no factory. Their guns are guns.
  local ruins={players={}}
  local function abandoned() game.forces.ruins=ruins end
  assert(not finds(120,"lab",ruins,abandoned),"the machine of a ruin sends the founders home")
  assert(finds(120,"ammo-turret",ruins,abandoned),"a nest beside the turret of a ruin")

  -- The nest goes to the first free spot within 16 tiles of the place, and what is asked of the place holds for that spot.
  local function belts(from,to,change)
    return function(w,book)
      for x=to,from,-3 do for y=-20,20,3 do w.entity("transport-belt","transport-belt",x,y,player) end end
      if change then change(w,book) end
    end
  end
  local function founded_at(change)
    local empty,again=finds(1000,"transport-belt",nil,change)
    local spot
    for _,nest in ipairs(w.find_entities_filtered{type="unit-spawner",position={x=100,y=0},radius=24}) do spot=nest.position.x end
    return not empty and spot,again
  end
  assert(founded_at(belts(80,106))==109,"no nest beside the belts that are left")
  assert(storage.fed_colonies.won[1].nest.position.x==109 and storage.fed_colonies.won[1].p.x==100,"the nest at the spot does not count")
  assert(founded_at(belts(80,113))==116,"the farthest spot")
  local spot,again=founded_at(belts(80,114))
  assert(not spot and not again,"a nest farther off than 16 tiles, or founders come again for nothing")
  assert(not founded_at(belts(80,106,function(w) w.entity("lab","lab",37,0,player) end)),"a machine near the place alone")
  for name,change in pairs{
      ["a machine"]=function(w) w.entity("lab","lab",172,0,player) end,
      ["a turret"]=function(w) w.entity("ammo-turret","ammo-turret",140,0,player) end,
      ["a nest"]=function(w) w.nest(140,0) end,
      ["a reach"]=function(_,book) guarded(134,18)(book) end,
      ["the place of a nest that fell to artillery"]=function() storage.fed_colonies.fallen={{p={x=140,y=0},tick=1100}} end,
      ["the end of the map's distance"]=function() game.map_settings.enemy_expansion.max_expansion_distance=3.3 end} do
    assert(founded_at(change)==100,name.." is too near to the place already")
    assert(not founded_at(belts(80,106,change)),name.." is too near to the spot")
  end

  -- 20 minutes between two, and at most 3 that stand.
  w,n,e=conquer(100,1000)
  build(n,1100)()
  assert(nests(w,100)==1 and #e.clearings==0,"no nest was founded")
  st=storage.fed_colonies
  assert(st.won[1].founded==1715 and st.won[1].nest.valid and st.won_ready==73715,"the founding")
  w.units(n,9)
  raze(w,n,-100,3000);report(n,3000)
  assert(not goes(n,20000) and not goes(n,73714) and goes(n,73715)==-100,"20 minutes between two nests")
  for i,x in ipairs{200,-200} do
    st.won[#st.won+1]={p={x=x,y=0},seen=0,founded=0,nest=w.nest(x,0)}
  end
  assert(not goes(n,73715),"a fourth nest")
  st.won[4].nest.destroy()
  assert(goes(n,73715)==-100,"a nest that is dead counts")
  -- It is remembered for 20 minutes, a clearing a scout saw for 6.
  assert(goes(n,75000)==-100 and not goes(n,75001),"how long a won place is remembered")
  -- Two parties at once: the second builds nothing.
  w,n,e=conquer(100,1000)
  raze(w,n,-100,1000);report(n,1000)
  done=build(n,1100)
  storage.fed_colonies.won_ready=5000
  done()
  assert(nests(w,100)==0,"two nests at once")

  -- Founders on their way to a won place know it for one: they build nothing once it is none any more.
  w,n,e=conquer(100,1000)
  done=build(n,72900)
  raze(w,n,-150,73100);report(n,73100)
  storage.fed_colonies.won={storage.fed_colonies.won[2]}
  done()
  assert(nests(w,100)==0,"founders build at a place that is won no more")
  -- Those that are sent on to another place know that of the new one.
  for _,second in ipairs{true,false} do
    w,n,e=conquer(100,1000)
    if second then raze(w,n,-100,1000);report(n,1000) else e.clearings[2]={p={x=-100,y=0},seen=1000} end
    assert(colonies.launch(assert(job(n,1100,"settle")),rules,1100))
    local g=parties()[1]
    local first=g.command.destination
    storage.fed_colonies.claims[999]=first
    move(g,first)
    g.position=first
    colonies.update(1115,rules)
    local other=g.command.destination
    assert(other.x==-first.x,"the founders are not sent on")
    move(g,other)
    g.position=other
    colonies.update(1130,rules)
    storage.fed_colonies.won={}
    colonies.update(1730,rules)
    colonies.suspend()
    assert(nests(w,other.x)==((second or other.x==100) and 0 or 1),"founders sent on carry the mark of the first place")
  end

  -- One nest a place. Once it is dead the place is free only after a wave razed something there again.
  w,n,e=conquer(100,1000)
  build(n,1100)()
  w.units(n,9)
  st=storage.fed_colonies
  st.settle_ready,st.won_ready=nil,nil
  raze(w,n,110,2000);report(n,2000)
  assert(#st.won==1 and #e.clearings==0,"a place with its nest was won again")
  st.won[1].nest.destroy()
  e.clearings={{p={x=110,y=0},seen=2500}}
  assert(not goes(n,2600),"a clearing a scout saw brings the nest back")
  raze(w,n,110,1700);report(n,2700)
  assert(not goes(n,2800) and st.won[1].founded,"what was razed before the nest was founded wins the place again")
  raze(w,n,110,2900);report(n,2900)
  assert(#st.won==1 and goes(n,3000)==100,"a place that was won again stays closed")
  -- A place stays where it was first won, whatever falls beside it: no clearing is left without its bounds.
  w,n,e=conquer(100,1000)
  st=storage.fed_colonies
  st.won_ready=60000
  for i,x in ipairs{131,162} do
    raze(w,n,x,1000+100*i);report(n,1000+100*i)
  end
  assert(#st.won==2 and st.won[1].p.x==100 and st.won[1].seen==1100 and st.won[2].p.x==162,"a won place moved on")
  assert(#e.clearings==2 and not goes(n,1300),"founders go round the pause")
  -- Between two places the nearer one is won again.
  raze(w,n,132,1400);report(n,1400)
  assert(st.won[1].seen==1100 and st.won[2].seen==1400,"the place farther away was won again")
  st.won_ready,st.won=nil,{}
  assert(not goes(n,1500),"a won clearing without its place is free")
  w,n,e=conquer(100,1000)
  st=storage.fed_colonies
  -- What a scout saw gone at a won place is bound like it, and elsewhere as before.
  st.won_ready=9000
  e.clearings={{p={x=105,y=0},seen=2950}}
  assert(not goes(n,3000),"a clearing goes round the bounds")
  e.clearings={{p={x=150,y=0},seen=2950}}
  assert(goes(n,3000)==150,"the bounds hold for a clearing elsewhere")
  options.outpost_nests=false
  assert(goes(n,3000)==150,"the setting closes a clearing elsewhere")
  assert(not goes(n,2950+21601),"such a clearing is remembered longer than before")

  -- A place that is over binds nothing, though no other one is won: a mine that a scout saw gone there is settled as before.
  local function mine(change,tick)
    w,n,e=conquer(100,1000)
    st=storage.fed_colonies
    change()
    options.outpost_nests=false
    st.settle_ready=nil
    e.clearings={{p={x=110,y=0},seen=tick}}
    return goes(n,tick)==110
  end
  local function founded(ending)
    return function()
      build(n,1100)()
      w.units(n,9)
      ending(st.won[1].nest)
    end
  end
  assert(not mine(function() end,73000) and mine(function() end,73001),"a won place where nobody founded anything lasts for 20 minutes")
  assert(not mine(founded(function() end),500000),"a place ends while its nest stands")
  local function dies(nest)
    colonies.on_nest_died{entity=nest,tick=400000}
    nest.destroy()
  end
  assert(not mine(founded(dies),615999) and mine(founded(dies),616000),"a place whose nest died rests for an hour")
  -- One that vanished without dying counts from its founding.
  local function vanishes(nest) nest.destroy() end
  assert(not mine(founded(vanishes),217714) and mine(founded(vanishes),217715),"a place whose nest vanished never ends")

  -- Many wins, moves and hours: never more than 3 such nests stand, never two are founded within 20 minutes, never two
  -- stand at a place. The daughters found nests, too, and nests die now and then.
  w,n=scene()
  local seed=7
  local function random(most)
    seed=(seed*1103515245+12345)%2147483648
    return math.floor(seed/65536)%most
  end
  local tick,last,count,most,refused,known=1000,nil,0,0,0,{}
  for step=1,500 do
    tick=tick+600*(1+random(12))
    game.tick=tick
    local things=w.things
    w.things={}
    for _,thing in ipairs(things) do if thing.valid then w.things[#w.things+1]=thing end end
    local living={}
    for _,nest in ipairs(w.find_entities_filtered{type="unit-spawner"}) do living[#living+1]=nest end
    -- A wave of any base razes an outpost, or three beside each other, near a nest that is there.
    local from=living[1+random(#living)]
    wave.base=bases.of(storage.fed_combat,from).id
    local x,y=from.position.x+random(361)-180,from.position.y+random(361)-180
    -- Every other one falls close to a nest that stands, often the one that was there from the start.
    if random(2)==0 then
      local near=(random(2)==0 and n or living[1+random(#living)]).position
      x,y=near.x+18+random(15),near.y
    end
    for i=0,random(3) do raze(w,n,x+31*i,tick,"lab",y) end
    report(from,tick)
    -- What is left of it, and now and then a factory or a turret that nobody knows.
    w.entity("transport-belt","transport-belt",x+random(9)-4,y,player)
    local beside=random(4)==0 and w.entity("lab","lab",x+40,y,player)
    options.outpost_nests=random(10)>0
    local first=random(#living)
    for i=1,#living do
      local nest=living[(first+i)%#living+1]
      if #w.find_entities_filtered{type="unit",position=nest.position,radius=20}<6 then w.units(nest,6) end
      local e=storage.fed_colonies.sites[nest.unit_number]
      -- A daughter that got her supply may send founders, too.
      if e then e.ready,e.supplied,e.supply_until=nil,true,tick+7200 end
      storage.fed_colonies.settle_ready=nil
      local work=job(nest,tick,"settle")
      if work and colonies.launch(work,rules,tick) then
        local g=parties()[#parties()]
        move(g,work.destination)
        g.position=work.destination
      end
    end
    for _,later in ipairs{15,615,1230} do colonies.update(tick+later,rules) end
    colonies.suspend()
    if beside then beside.destroy() end
    local standing={}
    for _,row in ipairs(storage.fed_colonies.won or {}) do
      if row.nest and row.nest.valid then
        standing[#standing+1]=row.nest
        if not known[row.nest] then
          known[row.nest]=true
          count=count+1
          assert(options.outpost_nests,"a nest against the setting")
          assert(not last or row.founded-last>=72000,"two nests within 20 minutes")
          last=row.founded
        end
      end
    end
    local all=w.find_entities_filtered{type="unit-spawner"}
    assert(#standing<=3 and #all==1+#standing,"more nests than 3, or one that nobody counts, in step "..step)
    for i,a in ipairs(all) do
      for j=i+1,#all do assert((a.position.x-all[j].position.x)^2+(a.position.y-all[j].position.y)^2>32^2,"two nests at a place") end
    end
    most=math.max(most,#standing)
    -- After a long while with three the player strikes back.
    if #standing==3 then refused=refused+1 end
    if #standing==3 and refused%25==0 then
      local dead=standing[1+random(3)]
      colonies.on_nest_died{entity=dead,tick=tick+1300}
      bases.remove(storage.fed_combat,dead.unit_number)
      dead.destroy()
    end
  end
  assert(most==3 and refused>100 and count>8,"the play founded "..count.." nests, "..most.." at a time")
  print("PASS "..count.." nests in "..math.floor(tick/3600).." minutes of many wins, 3 at a time at most")

  -- 16 places at most, and those that are over go.
  w,n=scene()
  game.map_settings.enemy_expansion.max_expansion_distance=200
  for i=1,20 do
    raze(w,n,100*i,1000+i)
    report(n,1000+i)
  end
  st=storage.fed_colonies
  assert(#st.won==16 and st.won[16].p.x==1600,"the places have no limit")
  st.won[2].nest,st.won[2].founded=w.nest(200,0),1100
  raze(w,n,5000,73017);report(n,73017)
  assert(#st.won==2 and st.won[1].p.x==200 and st.won[2].p.x==5000,"the places that are over stay, or one with its nest went")
end
print("PASS a nest at a won outpost, within its bounds")

-- A daughter with a base of her own takes the open targets of her mother's base along (0.40), 6 at most.
do
  local function card(id,x,guns) return {id=id,name="lab",kind="lab",position={x=x,y=60},seen=900,delivered=900,risk=guns or 0,guns=guns or 0,
    purpose_rank=3,hops=0,trail={0}} end
  local options
  require("campaign.map_rules").get=function() return options end
  local function scene(difficulty)
    options={difficulty=difficulty or "hard"}
    local w,n,e,book=settlers(100,0)
    game.tick,game.forces.player=1000,player
    e.clearings={}
    for i=1,8 do book.cards[i]=card(i,-100-10*i) end
    book.cards[9]=card(9,-100,2)
    book.defenses={{id=700,name="gun-turret",type="ammo-turret",position={x=-140,y=100},reach=18,seen=900}}
    return w,n,book
  end
  local function told(n)
    local list={}
    for _,c in ipairs(bases.book(storage.fed_combat,n).cards) do if c.hops>0 then list[#list+1]=c.id end end
    table.sort(list)
    return table.concat(list,","),bases.book(storage.fed_combat,n)
  end
  local w,n,book=scene()
  -- Another base nearby is not asked.
  local stranger=w.nest(60,150)
  storage.fed_combat.nests[2]={id=stranger.unit_number,nest=stranger};storage.fed_combat.index[stranger.unit_number]=2
  bases.migrate(storage.fed_combat)
  bases.book(storage.fed_combat,stranger).cards={card(30,60)}
  local child=w.native(n,60,0,1000)
  local ids,theirs=told(child)
  assert(theirs~=book and ids=="1,2,3,4,5,6","the daughter knows "..ids)
  assert(theirs.cards[1].seen==900 and theirs.defenses[1].id==700 and #book.cards==9,"a target lost its date or the turrets around it")
  -- On Easy and Medium the bases tell each other nothing.
  for difficulty,known in pairs{easy="",medium="",nightmare="1,2,3,4,5,6"} do
    w,n=scene(difficulty)
    child=w.native(n,60,0,1000)
    require("field.nest_registry").remember(storage.fed_combat,child,1000)
    ids=told(child)
    assert(ids==known,"on "..difficulty.." the daughter knows "..ids)
  end
  -- One beside her mother shares the book.
  w,n,book=scene()
  child=w.native(n,20,0,1000)
  ids,theirs=told(child)
  assert(theirs==book and ids=="","a daughter in her mother's base was told of her own targets")
  -- She joins a base that was told of four targets already.
  w,n=scene()
  local other=w.nest(60,20)
  storage.fed_combat.nests[2]={id=other.unit_number,nest=other};storage.fed_combat.index[other.unit_number]=2
  bases.migrate(storage.fed_combat)
  theirs=bases.book(storage.fed_combat,other)
  for i=1,4 do theirs.cards[i]=card(20+i,200);theirs.cards[i].hops=1 end
  child=w.native(n,60,0,1000)
  assert(told(child)=="1,2,21,22,23,24","a base was told of more than six targets")
  -- One that the Director founded.
  w,n=scene()
  storage.fed_colonies.sites[n.unit_number].clearings={{p={x=100,y=0},seen=1000}}
  build(n,1100)()
  child=w.find_entities_filtered{type="unit-spawner",position={x=100,y=0},radius=16}[1]
  assert(told(child)=="1,2,3,4,5,6","the founders brought nothing along")
end
print("PASS a daughter takes the open targets of her mother along")
print("PASS colony settlement, live supplies, alternate supplier, map rules, warnings, rail crossings, competition, jobs of old saves, units of a clutch, a spent convoy that turns home and large maps")
return true
