local families=require("compat.enemy_families")
local priorities={}
local supported={["ammo-turret"]=true,["electric-turret"]=true,["fluid-turret"]=true}

-- The last used slot of the list. The player can leave slots empty between two entries, and
-- the array of the entries does not show them. The bound, so many empty slots, ends the search should
-- the entries and the slots disagree.
local function last_slot(turret,entries)
  local slot,found=0,0
  while found<entries and slot<entries+255 do
    slot=slot+1
    if turret.get_priority_target(slot) then found=found+1 end
  end
  return slot
end

-- A list that a signal of the circuit network writes is not ours to change.
local function by_circuit(turret)
  local circuit=turret.get_control_behavior()
  return circuit and circuit.set_priority_list
end

function priorities.apply(turret)
  if not (turret and turret.valid and supported[turret.type]) then return "select" end
  if by_circuit(turret) then return "circuit" end
  local existing=turret.priority_targets
  if #existing==0 then return "empty" end
  local present,additions={},{}
  for _,p in ipairs(existing) do present[p.name]=true end
  local descendants=families.targets()
  for _,p in ipairs(existing) do
    for _,name in ipairs(descendants[p.name] or {}) do
      if not present[name] then
        present[name]=true
        additions[#additions+1]=name
      end
    end
  end
  -- Keep every explicit slot. Appended targets inherit the order of the
  -- families in the original list.
  local last=#additions>0 and last_slot(turret,#existing)
  for i,name in ipairs(additions) do turret.set_priority_target(last+i,name) end
  return #additions>0 and "added" or "unchanged",#additions
end

-- Every turret of the map keeps the first of several entries of a name.
function priorities.tidy()
  local kinds={}
  for kind in pairs(supported) do kinds[#kinds+1]=kind end
  for _,surface in pairs(game.surfaces) do
    for _,turret in ipairs(surface.find_entities_filtered{type=kinds}) do
      local entries=turret.priority_targets
      local present,twice={},{}
      for slot=1,#entries>1 and not by_circuit(turret) and last_slot(turret,#entries) or 0 do
        local target=turret.get_priority_target(slot)
        if target and present[target.name] then twice[#twice+1]=slot
        elseif target then present[target.name]=true end
      end
      -- From the end on: the engine shortens a list that loses its last entry.
      for i=#twice,1,-1 do turret.set_priority_target(twice[i],nil) end
    end
  end
end

function priorities.request(event)
  local player=game.get_player(event.player_index)
  if not player then return end
  local turret=player.selected
  local reason,n="select",0
  if turret and turret.valid and turret.force==player.force and player.can_reach_entity(turret) then
    local permissions=player.permission_group or game.permissions.get_group(0)
    if permissions and not permissions.allows_action(defines.input_action.select_entity_filter_slot) then
      reason="denied"
    else
      reason,n=priorities.apply(turret)
    end
  end
  player.print({"fed-target-family."..reason,n or 0})
end

return priorities
