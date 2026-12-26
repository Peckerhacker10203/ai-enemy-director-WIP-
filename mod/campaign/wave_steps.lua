-- The steps of a wave: giving it its current order and the next one, sending it on once they
-- are done, walking it home and ending it.
--
-- * No retreat (ruling WS-1): a wave that was sent fights on, whatever it loses, until
--   it is dead or nothing is left around it that it can attack.
-- * Going on (5.2.14 point 5, rulings T37-10 and T37-11): once the steps of a wave
--   that was sent are done it looks around and takes its next target from where it
--   stands (wave_orders.further), until nothing is left it can take; then it walks
--   home. One wave looks around in a tick; the others wait for their turn in a short
--   stop, the lowest unique_id first. From the moment it stands behind a hole of a
--   defense line it is inside (wave.inside, breach.passed): no breach calls it away.
-- * Attack chain (5.6, wave_chain): a wave that leaves with melee and ranged
--   members has a support group that attacks with its front. wave.members and
--   wave.slots count both groups. The wave's orders go to the front; the
--   support group gets its own from the chain. A wave that goes home or
--   dissolves ends its chain first, and when the front is gone the support
--   group goes on as the wave's group with its current step, under the same
--   record.
-- * Release = dissolve: a released wave walks home to its base's nearest
--   living member nest, round the traps and turrets it knows of, and is destroyed
--   there; with home out of reach, or when the map is switched off, it is destroyed in
--   place. destroy() only unlinks the members, which then stand idle for vanilla to
--   gather again. set_autonomous() is never used.
local retry=require('field.command_retry')
local ordered=require('field.ordered')
local bases=require('field.bases')
local arrival=require('field.arrival')
local deadlines=require('field.deadlines')
local funnel=require('field.funnel')
local breach=require('field.breach')
local orders=require('campaign.wave_orders')
local notes=require('campaign.wave_notes')
local cycle=require('campaign.wave_cycle')
local brood=require('campaign.brood')
local roster=require('campaign.wave_roster')
local chain=require('campaign.wave_chain')
local wave_search=require('campaign.wave_search')
local wave_log=require('campaign.wave_log')
local wave_registry=require('campaign.wave_registry')
local work=require('campaign.work_phases')
local wave_steps={stale_ticks=3600}

local STALE=wave_steps.stale_ticks
local SENT=wave_registry.sent_phases
-- More than 200 ticks without a hit interrupt a fight: the
-- slowest attack, an artillery spitter's, comes every 150.
wave_steps.lull_ticks=200
-- A wave whose turn to look around has come holds up the others for at most 5 ticks: its
-- stop ends late while it fights.
local TURN_TICKS=5
-- Two failures within 4 tiles of each other are failures at one place.
local SAME_PLACE=4

-- The point or target that names an order for command_retry: a compound
-- order is named by its last step.
local function order_key(step)
  if step.type=='compound' then return order_key(step.commands[#step.commands]) end
  if step.destination then return {x=step.destination.x,y=step.destination.y} end
  return nil,step.target_id
end

-- The ticks without a fight after which the order counts as stale: as long as a party gets
-- for its way (deadlines), and 3,600 at least.
local function patience(wave,step)
  local way,pace={wave.group.position},deadlines.pace(wave.group.members)
  for _,c in ipairs(step.commands or {step}) do way[#way+1]=c.destination or c.position end
  return math.max(STALE,deadlines.at(deadlines.length(way),pace,0))
end

-- The walks a wave gets again while they bring it on (wave_watch.gets_on).
local WALKS={home=true,staging=true}

-- An attack step makes its turret or building the wave's focus, watched from the
-- tick, but not the player it hunts (wave_hunt). The order's own clock starts (wave.ordered): it may come in the middle of another.
-- wave.left is what was left of a walk home or to a staging point as the order was given.
function wave_steps.give(wave,step,tick)
  wave.waiting,wave.turn,wave.patience,wave.ordered=nil,nil,patience(wave,step),tick
  wave.left=WALKS[wave.phase] and orders.left(wave,wave.step) or nil
  wave.command_point,wave.target_id=order_key(step)
  wave.focus=step.type=='attack' and not step.hunt and {id=step.target_id,name=step.name,position=step.position,surface=step.surface,tick=tick,
    distraction=step.distraction,raze=step.raze,dig=step.dig} or nil
  orders.issue(wave,step)
end

-- The wave's lowest-numbered tracked member still in its group.
local function leader(wave)
  local best
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] and (not best or unit.unit_number<best.unit_number) then best=unit end
  end
  return best
end

local function home_tile(wave)
  local s=storage.fed_combat
  local base=bases.get(s,wave.base)
  local unit=base and leader(wave)
  local nest=unit and bases.home(s,base,unit)
  return nest and arrival.home_point(nest,unit)
end

local function count(reason)
  local released=wave_registry.state().released
  released[reason]=(released[reason] or 0)+1
  funnel.count('waves_released',1)
end

-- A wave whose living members all stand in other groups ends like a wave at its end
-- (done): the cycle records its outcome.
function wave_steps.vanish(wave,tick)
  cycle.on_outcome(wave,'done',tick)
  wave_registry.remove(wave)
end

-- A dead wave's record goes. It never came back, so the base learns only its
-- loss record.
function wave_steps.dead(wave,tick)
  notes.file_loss(storage.fed_combat,wave,tick)
  cycle.on_outcome(wave,'destroyed',tick)
  wave.phase='dead'
  wave_registry.remove(wave)
end

-- The outcome a wave dissolved in place reports to the cycle: under one
-- slot it was destroyed, with its home out of reach it is at its end
-- (done), both with a loss record of its dead, and a switch of the map rules
-- ends it without a verdict.
local DISSOLVED={small='destroyed',home_unreachable='done'}

-- The wave stands within 4 tiles of the place it last could not reach a target from.
function wave_steps.caught(wave)
  local p,place=wave.group.position,wave.blocked
  return place~=nil and (p.x-place.x)^2+(p.y-place.y)^2<=SAME_PLACE^2
end

-- A wave that cannot walk home from the place where it could not reach several targets either, as a group whose bodies
-- find no room on a shore, is caught there: the place is at fault and not the targets, and what its base was told of
-- them from there is taken back. One that gets away from there was right about them, as before an island, and with one
-- target alone its way there may end for good.
local function blameless(wave)
  local base=wave.group.valid and wave_steps.caught(wave) and wave.blocked.several and bases.get(storage.fed_combat,wave.base)
  for sector,tick in pairs(base and wave.blocked.notes or {}) do bases.forget_unreachable(base.book,sector,tick) end
end

-- Dissolve in place: the wave's groups are unlinked where they stand. A called
-- clutch whose group cannot get home stays the clutch of its base; its units go
-- there singly.
function wave_steps.dissolve(wave,reason)
  count(reason)
  chain.finish(wave_registry.state(),wave,'dissolved')
  if reason=='home_unreachable' then blameless(wave) end
  if DISSOLVED[reason] then notes.file_loss(storage.fed_combat,wave,game.tick) end
  local units=roster.units(wave)
  local returning=wave.clutch and reason=='home_unreachable'
  if not returning then cycle.on_outcome(wave,DISSOLVED[reason] or 'dissolved',game.tick) end
  wave.phase='released'
  wave_registry.remove(wave)
  if wave.group.valid then wave.group.destroy() end
  if returning then cycle.on_returned(wave,units,game.tick) else brood.disband(units,game.tick) end
end

function wave_steps.release(wave,reason)
  count(reason)
  wave.release_due=nil
  wave_steps.walk_home(wave,game.tick)
end

function wave_steps.dissolve_all(reason)
  local s=wave_registry.state()
  for _,id in ipairs(ordered.keys(s.records)) do wave_steps.dissolve(s.records[id],reason) end
end

-- The wave walks home in legs without fighting, so it leaves the fight it is
-- in and its notes arrive (ruling N-2), or is dissolved in place when no home is
-- in reach. A trail march, a breach or a chain ends either way. It goes round the traps
-- and turrets it knows of (ruling T37-16, wave_orders.homeward), or straight. A called clutch
-- stays one on its way back, whatever sent it, and waits at its nests again.
function wave_steps.walk_home(wave,tick,straight)
  wave.march,wave.breach=nil,nil
  if wave.support then
    chain.finish(wave_registry.state(),wave,'home')
    wave_registry.recount(wave)
  end
  local tile=home_tile(wave)
  if not tile then return wave_steps.dissolve(wave,'home_unreachable') end
  wave.phase='home'
  wave.steps,wave.step=orders.homeward(storage.fed_combat,wave,tile,straight),1
  wave_steps.advance(wave,tick)
end

-- The wave does not get on with its way home: it leaves the way round for the straight
-- one, and is dissolved where it stands when that is the one it is on.
function wave_steps.home_blocked(wave,tick)
  if wave.steps[wave.step].around then return wave_steps.walk_home(wave,tick,true) end
  wave_steps.dissolve(wave,'home_unreachable')
end

-- A breach order (5.2.6): a widen is attack_area at the seen turret (radius 12,
-- by_damage), a push attack_area at its point (16, by_enemy), each at the end of the
-- walk there, which leads over the order's way first where it has one.
function wave_steps.breach_steps(wave,order)
  if order.kind=='push' then
    local strike=orders.strike_at(wave,order.position)
    strike.blind=order.blind
    return orders.strike(wave,strike,order.way)
  end
  return orders.strike(wave,{type='attack_area',destination=order.position,radius=breach.widen_radius,distraction='by_damage',
    gun=order.gun},order.way)
end

-- A wave counts as dispatched once, at the first order that sends it out: a
-- dispatch from its staging point or the first leg of a trail march (a
-- baseless wave attacks only after its trail's first leg).
function wave_steps.dispatched(wave)
  if wave.sent then return end
  wave.sent=true
  funnel.count('waves_dispatched',1)
end

-- The support report's row of a wave as it is sent (wave_log): its target, the candidates and
-- the corridors it weighed last (wave_targets.weigh, target_order.corridors) and the plan it
-- took. Before the wave splits, which clears the corridors.
function wave_steps.log_sent(wave,tick)
  if wave.sent then return end
  local planned,weighed=wave.planned,wave.weighed
  wave_log.sent(wave,wave.target,weighed and weighed.list,planned and planned.corridors,
    {kind=wave.plan,corridor=wave.corridor},tick)
end

-- The ticks the wave waits until it may look around, nil when it is its turn: no wave
-- looked in this tick, with a large factory nothing else had its turn in it (work.claim), and none with a lower unique_id waits for it (wave.turn, the tick
-- its stop ends, less than 5 ticks ago). Each wave it waits for takes a tick.
local function queued(wave,tick)
  local s,before=wave_registry.state(),0
  for id,other in pairs(s.records) do
    if id<wave.id and other.turn and tick-other.turn<TURN_TICKS then before=before+1 end
  end
  if s.looked==tick or before>0 or not work.claim(tick) then return before+1 end
  s.looked=tick
end

-- The wave's steps are done: it goes on to the next target around it, out of a breach
-- as well, or searches on inside (wave_search), or goes in through the open hole it stands at, or walks home. While other waves
-- look it stops and fights back.
local function onward(wave,tick)
  local wait=queued(wave,tick)
  if wait then
    wave.steps,wave.step={{type='stop',ticks=wait,distraction='by_enemy'}},1
    wave_steps.advance(wave,tick)
    wave.turn=tick+wait
    return
  end
  wave_steps.inside(wave,tick)
  local s=storage.fed_combat
  local option=orders.further(s,wave,tick)
  local leg
  -- Where it could not get to several places from here it looks for no more far ones: the ground holds it.
  if not (option or wave_steps.caught(wave) and wave.blocked.several) then
    option=wave_search.option(s,wave,tick)
    leg=not option and wave_search.leg(s,wave,tick)
  end
  if option or leg then wave.phase,wave.breach,wave.breach_sector='dispatched',nil,nil end
  if option then
    wave.searched=nil
    wave.steps,wave.step,wave.dug=orders.take(wave,option),1,nil
    wave_log.event(wave,'further',option.target.goal,nil,tick)
  elseif leg then
    wave.steps,wave.step={leg},1
    wave_log.event(wave,'searches',leg.to,nil,tick)
  else
    local order=breach.enter(s,wave,tick)
    if not order then return wave_steps.walk_home(wave,tick) end
    wave_log.event(wave,'breach',order.position,nil,tick)
    wave.phase='breach'
    wave.steps,wave.step=wave_steps.breach_steps(wave,order),1
  end
  wave_steps.leave(wave,tick)
end

-- A wave that was sent is inside from the first look that finds it behind a hole: as it
-- leaves, when it came through one on the walk to its staging point.
function wave_steps.inside(wave,tick,leaves)
  if not wave.inside and SENT[wave.phase] then
    wave.inside=breach.passed(storage.fed_combat,wave,tick,leaves)
    if wave.inside then
      wave.track=nil
      wave_log.event(wave,'inside',wave.inside.position,nil,tick)
    end
  end
  return wave.inside~=nil
end

-- The wave leaves on its current step, as a chain when it has melee and ranged members, the first time, and later or
-- from where it met a line (here) only where it is safe, with a head start of its support group.
function wave_steps.leave(wave,tick,here)
  local first=not (wave.sent or here)
  wave_steps.dispatched(wave)
  wave_steps.inside(wave,tick,true)
  if chain.depart(wave_registry.state(),wave,tick,first) then wave_registry.recount(wave) end
  wave_steps.advance(wave,tick)
end

-- Gives the wave its current step; an attack on a turret that no longer
-- stands, or at one the wave knows to be dead, is skipped, and for a wave that is inside the walk through its hole. Once its
-- steps are done a wave at a breach takes its next breach order, and after that a wave
-- that was sent goes on to its next target; any other wave walks home.
function wave_steps.advance(wave,tick)
  local step=wave.steps[wave.step]
  while step and (orders.gone(step,wave) or step.through and wave_steps.inside(wave,tick)) do
    wave.step=wave.step+1
    step=wave.steps[wave.step]
  end
  if not step and wave.breach then
    local order=breach.next(storage.fed_combat,wave,tick)
    if order then wave.steps,wave.step=wave_steps.breach_steps(wave,order),1 end
    step=wave.steps[wave.step]
  end
  if not step then
    if SENT[wave.phase] then return onward(wave,tick) end
    return wave_steps.walk_home(wave,tick)
  end
  retry.forget(wave)
  wave_steps.give(wave,step,tick)
end

function wave_steps.next_step(wave,tick)
  wave.step=wave.step+1
  wave_steps.advance(wave,tick)
end

return wave_steps
