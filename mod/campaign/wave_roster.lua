-- The groups and units of a commanded wave. A wave's record stays under the
-- unique_id of the group it was registered with. In an attack chain (spec
-- 5.6, wave_chain) the wave has a second group, its support group, which
-- becomes its only one once the first is gone: storage.fed_waves.groups maps
-- such a group's unique_id to the wave's record key. wave.members keeps the
-- units of both groups by unit number: the engine can delete a group and leave its
-- units alive (ruling T37-14), and nothing else finds them then.
local roster={}

-- The wave that commands the group with the unique_id, or nil.
function roster.wave(id)
  local s=storage.fed_waves
  return s and (s.records[id] or s.records[s.groups[id]])
end

-- The wave that tracks the unit, or nil.
function roster.of(unit)
  local ai=unit and unit.valid and unit.type=='unit' and unit.commandable
  local group=ai and ai.parent_group
  local wave=group and group.valid and roster.wave(group.unique_id)
  return wave and wave.members[unit.unit_number] and wave or nil
end

-- The wave's tracked units in the given groups, by unit number: none from a
-- group that is gone.
function roster.among(wave,groups)
  local list={}
  for _,group in ipairs(groups) do
    if group.valid then
      for _,unit in ipairs(group.members) do
        if unit.valid and wave.members[unit.unit_number] then list[#list+1]=unit end
      end
    end
  end
  table.sort(list,function(a,b) return a.unit_number<b.unit_number end)
  return list
end

-- The wave's tracked units in its groups, by unit number.
function roster.units(wave)
  return roster.among(wave,{wave.group,wave.support and wave.support.group or nil})
end

-- The wave's largest tracked member by collision box (ties to the lower unit
-- number), by name: the unit a place the wave goes to must have room for.
function roster.largest(wave)
  local best,area
  for _,unit in ipairs(roster.units(wave)) do
    local box=unit.prototype.collision_box
    local a=(box.right_bottom.x-box.left_top.x)*(box.right_bottom.y-box.left_top.y)
    if not best or a>area then best,area=unit,a end
  end
  return best and best.name
end

-- How far from a spot the ground a group is sent to is looked for: a leg ends up to that
-- far from where it was meant to (wave_orders.leg).
roster.ground_search=4

-- How far the members of the wave's group stand from its centre: 1.4 tiles times the root
-- of their number. The engine ends a group's walk once its centre is the radius and that
-- far from the destination (both engines, 13 to 235 members, within a tile).
function roster.spread(wave) return 1.4*math.sqrt(#wave.group.members) end

-- True when a tracked unit of the wave lives, in whatever group.
function roster.living(wave)
  for _,unit in pairs(wave.members) do
    if unit~=true and unit.valid then return true end
  end
  return false
end

-- The wave's tracked units that stand in no group any more, by unit number.
function roster.free(wave)
  local list={}
  for _,unit in pairs(wave.members) do
    if unit~=true and unit.valid then
      local group=unit.commandable.parent_group
      if not (group and group.valid) then list[#list+1]=unit end
    end
  end
  table.sort(list,function(a,b) return a.unit_number<b.unit_number end)
  return list
end

return roster
