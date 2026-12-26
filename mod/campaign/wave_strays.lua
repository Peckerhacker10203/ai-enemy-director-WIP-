-- Animals that another mod sends out of a wave. A script that gives a member an order takes it out of its group; a mod does so with
-- animals that hurt one another, to let them wander without an end. The Director commands the wave, so such an animal comes back.
--
-- * Who: a member that left with the order to wander for a set time. The engine's own wander, which every animal without
--   a group has, names no time (both engines), and an animal that got any other order has something to do.
-- * When: at the next look at the waves, a few of them at each, and the same animal once in 600 ticks: where it is sent off
--   again and again it wanders in between, as its mod wants it.
--
-- storage.fed_waves.strays={{unit=, wave=the id of its wave, group=, due=tick}}, the oldest first.
-- wave.recalled={[unit number]=tick}.
local roster=require('campaign.wave_roster')
local wave_strays={}

local AGAIN,LOOKS,MOST=600,8,128

-- The unit left the group of the wave.
function wave_strays.left(wave,group,unit,tick)
  local order=unit.commandable.command
  if not (order and order.type==defines.command.wander and order.ticks_to_wait) then return end
  local s=storage.fed_waves
  s.strays=s.strays or {}
  local before=wave.recalled and wave.recalled[unit.unit_number]
  if #s.strays<MOST then
    table.insert(s.strays,{unit=unit,wave=wave.id,group=group,due=before and before+AGAIN or tick})
  end
end

local function recall(row,tick)
  local unit,wave=row.unit,roster.wave(row.wave)
  if not (unit.valid and wave) or unit.commandable.parent_group then return end
  local group=row.group.valid and roster.wave(row.group.unique_id)==wave and row.group or wave.group
  if not group.valid then return end
  wave.recalled=wave.recalled or {}
  wave.recalled[unit.unit_number]=tick
  group.add_member(unit)
end

-- The animals that wait for their recall, by unit number. They are still their waves': nobody else sends them anywhere.
function wave_strays.waiting()
  local s,numbers=storage.fed_waves,{}
  for _,row in ipairs(s and s.strays or {}) do
    if row.unit.valid then numbers[row.unit.unit_number]=true end
  end
  return numbers
end

-- Those whose time has come go back to their waves. One whose wave is gone is the engine's.
function wave_strays.recall(tick)
  local s=storage.fed_waves
  if not s.strays then return end
  local rest,looks={},0
  for _,row in ipairs(s.strays) do
    if looks<LOOKS and row.due<=tick then
      looks=looks+1
      recall(row,tick)
    else rest[#rest+1]=row end
  end
  s.strays=rest[1] and rest or nil
end

return wave_strays
