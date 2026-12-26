local groups = {}
local brood=require("campaign.brood_units")
local ordered=require("field.ordered")

-- The live party (operation, mission, helpers of a nest or colony job) the unit is pledged to,
-- or nil. A unit is pledged to at most one party.
function groups.pledged(id)
  local s=storage and storage.fed_combat
  if s then
    for _,op in pairs(s.operations or {}) do if op.recruits and op.recruits[id] then return op end end
    for _,trip in pairs(s.missions or {}) do if trip.recruits and trip.recruits[id] then return trip end end
    for _,party in pairs(s.helpers or {}) do if party.recruits[id] then return party end end
  end
  local colonies=storage and storage.fed_colonies
  for _,m in pairs(colonies and colonies.missions or {}) do if m.members and m.members[id] then return m end end
end

-- The unit leaves the party it was pledged to.
function groups.unpledge(party,id)
  if party.recruits then party.recruits[id]=nil end
  if party.members then party.members[id]=nil end
end

-- Scouts serve reconnaissance only: defense and colony jobs never take
-- them.
function groups.eligible(unit, nest, defending_against)
  if not (unit.valid and brood.role(unit.name) and unit.active) or brood.is_scout(unit.name) then return false end
  local ai = unit.commandable
  if not ai or ai.parent_group or unit.force_index ~= nest.force_index or not unit.ai_settings.join_attacks then return false end
  -- The engine gives an animal of the stock that came home to a spawner there. While it waits at its nest as it was
  -- told it still is the stock's: else it would hold its place there and never leave again.
  local stocked=brood.origin(unit)
  local waits=stocked~=nil and ai.command~=nil and brood.standby(unit,ai.command)
  local spawner=ai.spawner
  if spawner and spawner ~= nest and not waits then return false end
  if groups.pledged(unit.unit_number) then return false end
  local origin=(waits or not spawner) and stocked
  if origin and origin~=nest.unit_number then return false end
  local distraction = ai.distraction_command
  if distraction and (not defending_against or distraction.target ~= defending_against) then
    return false
  end
  -- Factorio 2.1 wraps a returning guard's idle wander in a one-part
  -- compound command. Ignore patrols, attacks and mixed command sequences.
  local cmd = ai.command
  if not cmd then return true end
  if origin and brood.standby(unit,cmd) then return true end
  if spawner ~= nest or not unit.ai_settings.allow_try_return_to_spawner then return false end
  if cmd.type == defines.command.compound and #cmd.commands == 1 then cmd = cmd.commands[1] end
  -- In 2.1.25 a script-issued wander, even without an explicit duration,
  -- reads back with ticks_to_wait. Native idle patrols omit that field.
  return cmd.type == defines.command.wander and cmd.radius == 10 and not cmd.ticks_to_wait
end

-- The free units of the nest. With own only those it hatched itself: what the bank paid for
-- waits there for an attack. With small no giant of a mod, which no clutch buys either.
function groups.free_units(nest, defending_against, scan_limit, own, small)
  local nearby = nest.surface.find_entities_filtered{
    position=nest.position, radius=20, force=nest.force, type="unit", limit=scan_limit or 48
  }
  local free = {}
  for _, unit in ipairs(nearby) do
    if not (own and brood.origin(unit)) and not (small and not brood.price(unit.name)) and groups.eligible(unit, nest, defending_against) then free[#free+1] = unit end
  end
  return ordered.units(free)
end

function groups.capacity(nest,limit,garrison,defending_against,own,small)
  return math.max(0,math.min(limit,#groups.free_units(nest,defending_against,nil,own,small)-garrison))
end

function groups.form(nest, units, limit, assembly_point)
  if #units==0 or limit<1 then return end
  local group=nest.surface.create_unit_group{position=assembly_point or units[1].position,force=nest.force}
  if not group then return end
  local admitted=0
  for _,u in ipairs(units) do
    if admitted>=limit then break end
    if u.valid and u.commandable and not u.commandable.parent_group then
      group.add_member(u)
      if u.commandable.parent_group==group then admitted=admitted+1 end
    end
  end
  local assigned=group.members
  if #assigned==0 then group.destroy() return end
  local first=assigned[1]
  local function distance(u)
    return (u.position.x-nest.position.x)^2+(u.position.y-nest.position.y)^2
  end
  for _,u in ipairs(assigned) do
    if distance(u)<distance(first) or (distance(u)==distance(first) and u.unit_number<first.unit_number) then first=u end
  end
  return group, first, #assigned
end

function groups.recruit(nest, limit, garrison, defending_against, own, small)
  local free=groups.free_units(nest,defending_against,nil,own,small)
  return groups.form(nest,free,math.min(limit,#free-garrison))
end

function groups.owned(op)
  local g = op.group
  if not (g.valid and g.unique_id == op.id and g.is_script_driven and not g.parent_group) then
    return false
  end
  local cmd = g.command
  -- A different script may have deliberately taken this group over.
  if op.command_point and cmd then
    local p=cmd.destination
    -- A walking party holds go_to_location; a fighting lead holds attack_area.
    return (cmd.type==defines.command.go_to_location or cmd.type==defines.command.attack_area) and p and
      math.abs(p.x-op.command_point.x)<0.01 and math.abs(p.y-op.command_point.y)<0.01
  end
  if not cmd or not op.target then return true end
  if cmd.type ~= defines.command.attack then return false end
  local target = cmd.target
  if target and target.valid then return target.unit_number == op.target_id end
  return not op.target.valid
end

function groups.scout(op)
  if op.scout.valid and op.scout.commandable.parent_group == op.group then return op.scout end
  local unit = op.group.members[1]
  if unit then op.scout = unit end
  return unit
end

return groups
