-- The records of the commanded waves. A wave is tracked only by its group's unique_id in
-- storage.fed_waves, with its own members by unit number; is_script_driven
-- stays false on a commanded vanilla group and never names a wave. Which groups and units are
-- a wave's is wave_roster's question; this module opens and closes a record and counts the
-- slots of its members.
local ordered=require('field.ordered')
local roster=require('campaign.wave_roster')
local units=require('campaign.brood_units')
local wave_registry={limit=256}

local LIMIT=wave_registry.limit
-- Waves the Director has sent at a target; the oldest goes first above the bound.
wave_registry.sent_phases={dispatched=true,breach=true}
local SENT=wave_registry.sent_phases

function wave_registry.state()
  local s=storage.fed_waves
  if not s then
    s={records={},groups={},cursor=0,registrations={},marked={},released={}}
    storage.fed_waves=s
  end
  return s
end

wave_registry.slots_of=units.slots
function wave_registry.slots(entity) return wave_registry.slots_of(entity.name) end

-- The record goes; its registration stays until on_object_destroyed clears it.
function wave_registry.remove(wave)
  local s=wave_registry.state()
  s.records[wave.id]=nil
  s.marked[wave.id]=nil
  for id,key in pairs(s.groups) do
    if key==wave.id then s.groups[id]=nil end
  end
end

-- Bound: above 256 records the oldest wave is released once its current
-- order completes: the oldest sent at a target, else the oldest in any phase
-- (ties by unique_id). A wave already walking home or due for release is not
-- chosen again.
local function bound(s)
  local sent,any
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if not wave.release_due and wave.phase~='home' then
      if SENT[wave.phase] and (not sent or wave.adopted<sent.adopted) then sent=wave end
      if not any or wave.adopted<any.adopted then any=wave end
    end
  end
  local oldest=sent or any
  if oldest then oldest.release_due='bound' end
end

function wave_registry.register(group,base,tick)
  local s=wave_registry.state()
  if table_size(s.records)>=LIMIT then bound(s) end
  local members,slots={},0
  for _,unit in ipairs(group.members) do
    members[unit.unit_number]=unit
    slots=slots+wave_registry.slots(unit)
  end
  local wave={id=group.unique_id,group=group,registration=script.register_on_object_destroyed(group),base=base,
    adopted=tick,origin={x=group.position.x,y=group.position.y},slots=slots,members=members,phase='adopted',steps={},
    step=1,completed=tick,stale=0}
  s.records[wave.id]=wave
  s.registrations[wave.registration]=wave.id
  return wave
end

-- The tracked members still in the wave's groups, and their slots.
function wave_registry.recount(wave)
  local present,slots={},0
  for _,unit in ipairs(roster.units(wave)) do
    present[unit.unit_number]=unit
    slots=slots+wave_registry.slots(unit)
  end
  wave.members,wave.slots=present,slots
end

-- Units join the wave's group and are tracked by it.
function wave_registry.take(wave,list)
  for _,unit in ipairs(list) do
    wave.group.add_member(unit)
    wave.members[unit.unit_number]=unit
  end
  wave_registry.recount(wave)
end

return wave_registry
