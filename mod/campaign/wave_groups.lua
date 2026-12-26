-- The groups of a wave when the engine takes them away: a new one for the members that live,
-- and the order it goes on with.
--
-- * A lost group (ruling T37-14): the engine can delete the group of a living wave as
--   it fails its order, and so can a script. The members no other group took form a new
--   group under the same record in the tick the Director learns of it, and get the
--   wave's order again. The second time within 600 ticks the wave walks home.
-- * A group whose order fails goes on in a new one made where its largest have room (failed).
local breach=require('field.breach')
local orders=require('campaign.wave_orders')
local notes=require('campaign.wave_notes')
local roster=require('campaign.wave_roster')
local chain=require('campaign.wave_chain')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_completion=require('campaign.wave_completion')
local wave_groups={}

local SENT=wave_registry.sent_phases
-- A wave that loses its group twice within 600 ticks goes on no more.
local REFORM_TICKS=600

-- The units form a new group as the wave's, at the place or where the first stands. True when there are any.
local function form(wave,units,place)
  local first=units[1]
  if not first then return false end
  local s=wave_registry.state()
  for id,key in pairs(s.groups) do
    if key==wave.id and not (wave.support and wave.support.id==id) then s.groups[id]=nil end
  end
  wave.group=game.surfaces.nauvis.create_unit_group{position=place or first.position,force=first.force}
  wave.registration=script.register_on_object_destroyed(wave.group)
  s.groups[wave.group.unique_id],s.registrations[wave.registration]=wave.id,wave.id
  wave_registry.take(wave,units)
  return true
end

-- What lives of a wave whose group is gone, and stands in no other, forms its new
-- group. True when there is one.
local function reform(wave)
  return not wave.group.valid and form(wave,roster.free(wave))
end

-- The members of the wave's group take the order that the function gives in a new group, which sets out on it.
local function anew(wave,units,place,command)
  local old=wave.group
  form(wave,units,place)
  if old.valid then old.destroy() end
  command()
  if wave.group.valid then wave.group.start_moving() end
end

-- An order of the wave failed. The first time, unless what it attacked is gone, the wave goes on from it in a group
-- made where there is room for its largest: from beside a cliff every order may fail, the way home too, and it
-- would end under the guns. A group made in the middle of units of one size may stand there as well: the second
-- half of a wave that was split, or a support group that took over.
function wave_groups.failed(wave,command)
  local step=wave.steps[wave.step]
  local units=not wave.retry and not (step and orders.gone(step,wave)) and roster.among(wave,{wave.group}) or {}
  local place=roster.room(units)
  if place then return anew(wave,units,place,command) end
  command()
end

-- A group in a fight takes no new order before that is over (2.1.25 and 2.1.28), and a fight
-- at walls, or for a target behind them, is not over for a long time: its units tear at one wall after
-- another, or wait for their way. In a new group the same units do what it is told. A group that
-- does not fight stays as it is. The order comes from the given
-- function, and the new group sets out on it.
function wave_groups.pull_out(wave,command)
  if not roster.fights(wave.group) then return command() end
  anew(wave,roster.among(wave,{wave.group}),nil,command)
end

-- The front stands in a wood or behind a rock while its group's centre has gone ahead: the engine never brings the
-- two together again (as with a scout, field/missions). It gets its order in a new group made where the member nearest to
-- the centre stands.
function wave_groups.left_behind(wave,unit,command) return anew(wave,roster.among(wave,{wave.group}),unit.position,command) end

-- The new group of a wave gets its order: the one the wave has, or the second time
-- within 600 ticks the way home. A group the engine has deleted twice on its way home
-- is dissolved in place. True while the wave goes on.
local function resume(wave,tick)
  local group,again=wave.group,wave.reformed and tick-wave.reformed<REFORM_TICKS
  wave.reformed=tick
  if again and wave.phase=='home' then wave_steps.dissolve(wave,'home_unreachable')
  elseif again then wave_steps.release(wave,'group_lost')
  elseif wave.waiting then wave_completion.recover(wave,tick)
  else wave_steps.advance(wave,tick) end
  if group.valid then group.start_moving() end
  return not again
end

-- Settles the wave's members: a group that is gone is formed anew, no tracked member
-- left ends the record, under 1 slot the wave dissolves. The support group of a chain
-- whose front is gone takes over the current step (5.6). A front whose support group
-- is gone waits no longer for it. True while the wave goes on with its order.
function wave_groups.settle(wave,tick)
  local formed=reform(wave)
  local over=wave.support and chain.settle(wave_registry.state(),wave)
  if not wave.group.valid then
    if roster.living(wave) then wave_steps.vanish(wave,tick) else wave_steps.dead(wave,tick) end
    return false
  end
  wave_registry.recount(wave)
  if next(wave.members)==nil then
    wave_steps.dead(wave,tick)
    return false
  end
  if wave.slots<1 then
    -- Inside the call radius the wave tells its base what it saw first.
    notes.deliver(storage.fed_combat,wave,tick,true)
    wave_steps.dissolve(wave,'small')
    return false
  end
  local skipped=not wave.support and chain.skip_head(wave)
  if formed or over then orders.refit(wave) end
  if formed then return resume(wave,tick) end
  if over then
    local from
    wave_groups.pull_out(wave,function()
      local order=SENT[wave.phase] and breach.regroup(storage.fed_combat,wave,over.track,tick)
      if order then
        wave.phase='breach'
        wave.steps,wave.step=wave_steps.breach_steps(wave,order),1
      else
        orders.take_over(wave)
        from=over.from
      end
      wave_steps.advance(wave,tick)
    end)
    -- Those who stayed behind exploding animals are melee and ranged: they go on as a chain of their own.
    if SENT[wave.phase] and chain.split(wave_registry.state(),wave,tick,from) then wave_registry.recount(wave) end
  elseif skipped then wave_steps.advance(wave,tick) end
  return true
end

return wave_groups
