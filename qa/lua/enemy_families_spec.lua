local priorities=require("compat.turret_priorities")
local families=require("compat.enemy_families")
local brood=require("campaign.brood_units")
local function same(a,b) assert(a==b,tostring(a).." ~= "..tostring(b)) end
local function proto(name) return {name=name,type="unit"} end
local base=proto("big-biter")
local behemoth=proto("behemoth-biter")
local extra=proto("another-unit")
prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}
for name in pairs(prototypes.mod_data["fed-roles"].data.units) do prototypes.entity[name]=proto(name) end
same(brood.role("big-biter"),"melee")
same(brood.role(extra.name),nil)
-- The Nightmare tier descends from the behemoths, and nobody else from anybody.
local targets=families.targets()
same(targets["behemoth-biter"][1]..#targets["behemoth-biter"],"fed-biter-51")
same(targets["behemoth-spitter"][1],"fed-spitter-5")
same(targets["big-biter"],nil)
same(families.is_nest("spitter-spawner"),true)
same(families.is_nest("another-spawner"),false)
local force={}
local circuit={set_priority_list=false}
local turret={valid=true,type="ammo-turret",force=force,priority_targets={extra,base,behemoth},
  ignore_unprioritised_targets=true,get_control_behavior=function() return circuit end}
-- The engine reads priority_targets as a fresh array, so a caller's earlier
-- read does not grow while it writes.
function turret.set_priority_target(i,name)
  local list={table.unpack(turret.priority_targets)}
  list[i]=prototypes.entity[name]
  turret.priority_targets=list
end
function turret.get_priority_target(i) return turret.priority_targets[i] end
local player={selected=turret,force=force,can_reach_entity=function() return false end,print=function() end}
local allowed=false
game={get_player=function() return player end,permissions={get_group=function() return {allows_action=function() return allowed end} end}}
defines={input_action={select_entity_filter_slot=42}}
priorities.request{player_index=1}
same(#turret.priority_targets,3)
player.can_reach_entity=function() return true end
priorities.request{player_index=1}
same(#turret.priority_targets,3)
allowed=true
player.force={}
priorities.request{player_index=1}
same(#turret.priority_targets,3)
player.force=force
circuit.set_priority_list=true
priorities.request{player_index=1}
same(#turret.priority_targets,3)
circuit.set_priority_list=false
priorities.request{player_index=1}
same(#turret.priority_targets,4)
same(turret.priority_targets[4].name,"fed-biter-5")
same(turret.priority_targets[1],extra)
same(turret.priority_targets[2],base)
same(turret.priority_targets[3],behemoth)
same(turret.ignore_unprioritised_targets,true)
same(priorities.apply(turret),"unchanged")
turret.priority_targets={base}
same(priorities.apply(turret),"unchanged")
turret.priority_targets={}
same(priorities.apply(turret),"empty")
-- A list with an empty slot between two entries keeps both, and what is added follows the last.
do
  local slots={[1]=proto("behemoth-spitter"),[3]=extra}
  local gapped=setmetatable({valid=true,type="ammo-turret",get_control_behavior=function() end,
    get_priority_target=function(i) return slots[i] end,set_priority_target=function(i,name) slots[i]=prototypes.entity[name] end},
    {__index=function(_,key)
      assert(key=="priority_targets",key)
      local list={}
      for i=1,700 do list[#list+1]=slots[i] end
      return list
    end})
  same(priorities.apply(gapped),"added")
  same(slots[1].name,"behemoth-spitter")
  same(slots[2],nil)
  same(slots[3],extra)
  same(slots[4].name,"fed-spitter-5")
  same(slots[5],nil)
  -- A long list: what comes later goes behind it, too.
  for i=1,600 do slots[i]=proto("other-"..i) end
  slots[600]=proto("behemoth-spitter")
  same(priorities.apply(gapped),"added")
  same(slots[300].name,"other-300")
  same(slots[601].name,"fed-spitter-5")
end
-- The lists of a save of 0.41 name an animal once for each kind of it there was. The first one stays, in its slot, and so
-- do the gaps and the lists that a signal writes.
do
  local function listed(names,signal)
    local slots=0
    local list={}
    for i,name in ipairs(names) do list[i]=name~="" and proto(name) or nil slots=i end
    local gun={valid=true,type="ammo-turret",get_control_behavior=function() return {set_priority_list=signal} end}
    -- As the engine does: a slot behind the last entry is out of bounds.
    function gun.get_priority_target(i) assert(i<=slots,"Index out of bounds.") return list[i] end
    function gun.set_priority_target(i,name)
      assert(name==nil and i<=slots)
      list[i]=nil
      while slots>0 and not list[slots] do slots=slots-1 end
    end
    return setmetatable(gun,{__index=function(_,key)
      assert(key=="priority_targets",key)
      local found={}
      for i=1,slots do found[#found+1]=list[i] end
      return found
    end}),function()
      local text={}
      for i=1,slots do text[i]=list[i] and list[i].name or "-" end
      return table.concat(text," ")
    end
  end
  local rows={{{"big-biter","small-biter","big-biter","big-biter"},"big-biter small-biter"},
    {{"big-biter","","big-biter","small-biter","small-biter"},"big-biter - - small-biter"},
    {{"big-biter","","small-biter"},"big-biter - small-biter"},{{},""},{{"big-biter","big-biter"},"big-biter big-biter",true}}
  local guns,shows={},{}
  for i,row in ipairs(rows) do guns[i],shows[i]=listed(row[1],row[3]) end
  -- The ghost of a turret has a list of its own.
  local ghost,ghost_shows=listed{"big-biter","big-biter"}
  game={surfaces={{find_entities_filtered=function(q)
    if q.type=="entity-ghost" then same(#q.ghost_type,3) return {ghost} end
    same(#q.type,3)
    return guns
  end},{find_entities_filtered=function() return {} end}}}
  priorities.tidy()
  for i,row in ipairs(rows) do same(shows[i](),row[2]) end
  same(ghost_shows(),"big-biter")
end
return true
