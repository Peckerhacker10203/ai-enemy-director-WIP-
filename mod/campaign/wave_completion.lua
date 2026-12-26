-- What follows when an order of a wave ends: the next step, stage or decision once it is done,
-- another try when it failed, and what the wave does once it gives the order up.
--
-- * Razing (5.2.6, ruling T37-9): a strike the engine reports as completed is
--   done once its targets are gone. The wave attacks each one still standing in its
--   sight itself, one after another, and the poll watches these attacks as it does a
--   focus fire, without the repair abort.
local retry=require('field.command_retry')
local limits=require('field.command_limits')
local bases=require('field.bases')
local orders=require('campaign.wave_orders')
local notes=require('campaign.wave_notes')
local wave_trail=require('campaign.wave_trail')
local cycle=require('campaign.wave_cycle')
local brood=require('campaign.brood')
local roster=require('campaign.wave_roster')
local chain=require('campaign.wave_chain')
local wave_log=require('campaign.wave_log')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_meeting=require('campaign.wave_meeting')
local wave_dispatch=require('campaign.wave_dispatch')
local wave_home=require('campaign.wave_home')
local wave_completion={}

local SPACING,RESTAGES=limits.spacing,wave_dispatch.restages
-- A released wave that failed its walk home twice is dissolved where it stands.
local HOME_REISSUES=1

-- Arrived home: the wave delivers its notes, the group is unlinked and its
-- units stand idle, those of the stock wait at their nests again (brood), and so does a clutch that came back.
local function finish(wave,tick)
  notes.deliver(storage.fed_combat,wave,tick)
  if not wave.clutch then cycle.on_outcome(wave,'done',tick) end
  wave.phase='done'
  wave_registry.remove(wave)
  local units=roster.units(wave)
  wave.group.destroy()
  if wave.clutch then cycle.on_returned(wave,units,tick) else brood.disband(units,tick) end
end

-- The wave tears down a wall on its way in (wave_dig): its order goes on after that.
local function digs(wave)
  local step=wave.steps[wave.step]
  return step~=nil and step.dig==true
end

-- The wave's current order completed: a release falls due, the march takes its next
-- step, the wait at its base or a hold is renewed until the wave goes, the next leg of
-- a walk follows, the walk home ends, or the wave arrives where it walked to.
function wave_completion.proceed(wave,tick)
  if wave.release_due then return wave_steps.release(wave,wave.release_due) end
  if wave.march and not digs(wave) then return wave_dispatch.march(wave,wave_trail.step(storage.fed_combat,wave,tick),tick) end
  if wave.phase=='gathering' then return wave_home.gather(wave,tick,wave_dispatch.rules_now(tick),true) end
  if wave.phase=='defending' and not wave.steps[wave.step+1] then return wave_home.defend_on(wave,tick) end
  if wave.phase=='holding' and wave.clutch then return wave_meeting.follow(wave,tick,true) end
  if wave.phase=='holding' and wave.hold_deadline then
    local rules=wave_dispatch.rules_now(tick)
    if wave_dispatch.waits(wave,tick,rules) then return wave_dispatch.stay(wave,tick,rules,true) end
    return wave_dispatch.go(wave,tick,rules)
  end
  if wave.phase=='home' and not wave.steps[wave.step+1] then return finish(wave,tick) end
  if wave.steps[wave.step+1] then return wave_steps.next_step(wave,tick) end
  if wave.arrival then return wave_dispatch.arrive(wave,tick) end
  wave_steps.next_step(wave,tick)
end

-- The wave's strike completed: the attacks on what it left standing come next.
function wave_completion.strike_on(wave)
  local step=wave.steps[wave.step]
  if not step then return end
  for i,attack in ipairs(orders.left_standing(storage.fed_combat,wave,step)) do table.insert(wave.steps,wave.step+i,attack) end
end

-- The order that failed for good was the wave's walk to its staging point or its
-- strike at its target: its sector is out of reach. A called clutch walks to a wave,
-- not to a target.
local function cut_off(wave)
  local step,goal=wave.steps[wave.step],wave.target and wave.target.goal
  if wave.clutch or not (step and goal) then return false end
  if wave.phase=='staging' then return wave.steps[wave.step+1]==nil end
  local strike=step.commands and step.commands[#step.commands] or step
  return strike.type=='attack_area' and strike.destination.x==goal.x and strike.destination.y==goal.y
end

-- The wave could not get to its target: its notes tell the sector. Whether the target is at fault or the place it
-- stands at only its walk home tells (wave_steps.dissolve), so it remembers what it noted from here.
-- wave.blocked={x, y=the place, goal, notes={[sector]=the tick of the note}, several=true once it could not get to
-- another goal from there either}.
local function cannot_reach(wave,tick)
  local p,sector,goal=wave.group.position,wave.target.sector,wave.target.goal
  if not wave_steps.caught(wave) then wave.blocked={x=p.x,y=p.y,goal={x=goal.x,y=goal.y},notes={}} end
  local place=wave.blocked
  place.several=place.several or goal.x~=place.goal.x or goal.y~=place.goal.y
  place.notes[sector]=tick
  bases.note_unreachable(notes.of(wave),sector,tick)
end

-- An order of the wave succeeded: it is not caught where it failed before. A stop proves nothing.
function wave_completion.succeeded(wave)
  local step=wave.steps[wave.step]
  if step and step.type~='stop' then wave.blocked=nil end
end

-- The trail march ends here, as at its deadline.
function wave_completion.end_march(wave,tick)
  wave.march.deadline=tick
  return wave_dispatch.march(wave,wave_trail.step(storage.fed_combat,wave,tick),tick)
end

-- The wave's order failed for good. A trail march ends with it (ruling N-1), as
-- at its deadline. A wave that does not reach the staging point it was moved to
-- takes its decision where it stands, and moves no more for its target (ruling
-- N-3). Any other wave takes its next step, and one that could not get to its
-- target notes the sector (ruling T37-2, cannot_reach).
function wave_completion.give_up(wave,tick)
  if wave.march and not digs(wave) then return wave_completion.end_march(wave,tick) end
  if wave.phase=='staging' and wave.restaged and not wave.steps[wave.step+1] then
    local p=wave.group.position
    wave.staging,wave.restaged,wave.arrival={x=p.x,y=p.y},RESTAGES,nil
    return wave_dispatch.decide_here(wave,tick,wave_dispatch.rules_now(tick))
  end
  if wave.phase=='defending' then
    if wave.defense.base then return wave_home.turn_back(wave,tick) end
    return wave_home.gather(wave,tick,wave_dispatch.rules_now(tick),true)
  end
  wave_log.event(wave,'gave_up',wave.group.position,nil,tick)
  orders.give_up(wave,wave.steps[wave.step])
  if cut_off(wave) then cannot_reach(wave,tick) end
  wave_steps.next_step(wave,tick)
end

-- A failed order waits as a stop until command_retry allows its re-issue; after
-- the second re-issue failed the wave gives it up. In sight of the guns nobody waits for the first one: it comes at once.
function wave_completion.recover(wave,tick)
  local outcome=retry.update(wave,tick,function()
    local step=wave.steps[wave.step]
    if not step or orders.gone(step,wave) then return false end
    wave_steps.give(wave,step,tick)
    return true
  end,chain.before_guns(wave))
  if outcome=='exhausted' then return wave_completion.give_up(wave,tick) end
  if outcome=='reissued' then return end
  wave.waiting=true
  orders.issue(wave,{type='stop',ticks=SPACING-(tick-wave.retry.failed_at)})
end

-- A failed order is retried; a failed attack on a turret that no longer
-- stands has done its work, and the wave takes its next step. One on the prowl goes elsewhere.
function wave_completion.failed(wave,tick)
  if wave.release_due then return wave_steps.release(wave,wave.release_due) end
  local step=wave.steps[wave.step]
  if step and orders.gone(step,wave) then return wave_steps.next_step(wave,tick) end
  if wave.phase=='gathering' then return wave_home.balks(wave,tick) end
  if wave.phase=='holding' and step and step.type=='go_to' then return wave_dispatch.balks(wave,tick) end
  retry.failed(wave,'wave',tick)
  if wave.phase=='home' and not digs(wave) and wave.retry.reissues>=HOME_REISSUES then return wave_steps.home_blocked(wave,tick) end
  wave_completion.recover(wave,tick)
end

return wave_completion
