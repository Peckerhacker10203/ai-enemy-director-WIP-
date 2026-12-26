-- The watch over a wave that fights: whether its hits on a turret or on anything else bring it
-- on, and what it does when they do not, or when its order has gone stale.
--
-- * Focus fire (5.2.14 points 5 and 6): while an attack step on a seen
--   turret runs, the wave's focus is that turret. Every 15-tick slot the
--   poll checks each focused wave: a turret that no longer stands gives the
--   next step (the completion usually gives it first), and a turret whose
--   health has not fallen over 300 ticks in which members hit it (wave_watch.hit)
--   ends that attack: the wave files the repair rate it saw in its notes and
--   takes its next step.
-- * No headway (ruling T37-15): a strike or an attack in which the members fought for
--   1,200 ticks and brought nothing to a new lowest health is given up like a stale
--   order (a way in for another way first, wave_dig): nothing can hurt its target, or repair
--   of it or of what stands before it wins. The target is out for this wave, and its notes tell the base that the sector
--   is out of reach. The wave takes its next target, and once none is left it attacks
--   what it sees again.
-- * Slow walks: a wave whose walk home or to its staging point has run out of time, but
--   brought it at least 16 tiles nearer, gets the leg again. A detour round a lake or a wood
--   takes far longer than the straight way, and a wave that is on its way gives up neither
--   its target nor its home. Each look asks for 16 tiles more, so no walk goes on for ever.
local bases=require('field.bases')
local breach=require('field.breach')
local contacts=require('field.contact_map')
local defences=require('compat.defences')
local seen_turret=require('field.seen_turret')
local units=require('campaign.brood_units')
local orders=require('campaign.wave_orders')
local notes=require('campaign.wave_notes')
local order=require('campaign.target_order')
local roster=require('campaign.wave_roster')
local chain=require('campaign.wave_chain')
local wave_log=require('campaign.wave_log')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_meeting=require('campaign.wave_meeting')
local wave_completion=require('campaign.wave_completion')
local wave_groups=require('campaign.wave_groups')
local wave_dig=require('campaign.wave_dig')
local wave_watch={stale_limit=2}

local STALE,STALE_LIMIT,LULL_TICKS=wave_steps.stale_ticks,wave_watch.stale_limit,wave_steps.lull_ticks
local MERGE_NEAR=wave_meeting.merge_near
local WALLS=breach.walls
-- Repair abort (5.2.14): a focused turret's health has not fallen over
-- 300 ticks of attack, a lull not counted.
local REPAIR_TICKS=300
-- No headway (wave.siege): over 1,200 ticks of a fight nothing fell to a new lowest
-- health. At most 64 damaged things are kept. A fight at nothing but walls and gates goes
-- stale like a walk: after 3,600 ticks, each wall that falls put off by 300. A group that
-- digs its way in fells them faster; one too weak for it scratches at the line for good. Both
-- clocks run on over the steps of a way in and over the turns of a wave that finds none (wave_dig), which are one
-- fight.
local SIEGE_TICKS,SIEGE_LOWS,WALL_TICKS=1200,64,300
-- A walk has brought its wave on when it gained 16 tiles.
local WALK_GAIN=16

-- The wave is on the last leg to its staging point, and farther from it than waves merge and
-- than the engine lets a group of its size end its walk.
local function short_of_staging(wave)
  if wave.phase~='staging' or wave.steps[wave.step+1] then return false end
  local p,q=wave.group.position,wave.staging
  return (p.x-q.x)^2+(p.y-q.y)^2>math.max(MERGE_NEAR,orders.walk_radius+roster.spread(wave))^2
end

-- The walk home or to a staging point has brought the wave nearer since its order was given,
-- and it is not there yet. A wave of an older save does not know what was left then.
function wave_watch.gets_on(wave)
  local walks=wave.phase=='home' or wave.phase=='staging' and (wave.steps[wave.step+1] or short_of_staging(wave))
  if not walks or wave.release_due then return false end
  return not wave.left or orders.left(wave,wave.step)<=wave.left-WALK_GAIN
end

-- The wave's order is stale: it goes on without it, and after the second in a row home,
-- but never out of a fight. A walk that ends short of the staging point has failed: the wave
-- joins nobody from afar.
function wave_watch.stale(wave,tick,fights)
  wave.stale_tick=tick
  if not fights then
    wave.stale=wave.stale+1
    if wave.stale>=STALE_LIMIT then return wave_steps.release(wave,'stale') end
    if short_of_staging(wave) and not wave.release_due then return wave_completion.give_up(wave,tick) end
  end
  orders.give_up(wave,wave.steps[wave.step],fights)
  wave_completion.proceed(wave,tick)
end

-- The wave fights on its order (a visit of every slot): 'held' once it made no headway for
-- 1,200 ticks, or has no way in and only stands under fire, 'walls' once it fought nothing but walls for 3,600. Both times start with the
-- order's first fight, and again after a lull.
function wave_watch.stuck(wave,tick)
  local step=wave.steps[wave.step]
  if not orders.strikes(step) then return end
  -- The way in and what the wave goes in for are one fight, and so are the turns of a barred one.
  step=orders.served(step)
  local siege=wave.siege
  if not siege or siege.step~=step or tick-siege.last>LULL_TICKS then
    siege={step=step,from=tick,beyond=tick,lows={}}
    wave.siege=siege
  end
  siege.last=tick
  return (tick-siege.from>=SIEGE_TICKS or wave_dig.trapped(wave,tick)) and 'held' or tick-siege.beyond>=STALE and 'walls' or nil
end

-- The wave gives up an order without headway: after a fight at walls alone as a stale one,
-- which the second time in a row ends in the way home. So does any that a wave gives up which found no
-- way in (wave_dig.fail): a way in without headway is given up for another one first. A building beside its target says nothing
-- about the target's sector, and neither does the hole it was called to.
function wave_watch.lift(wave,tick,why)
  if wave.steps[wave.step].dig then
    if why=='held' then return wave_dig.fail(wave,tick) end
    wave_dig.fail(wave,tick,true)
  end
  local focus,target=wave.focus,wave.target
  if target and target.sector and not wave.breach and not (focus and focus.raze and not (target.card and target.card.id==focus.id)) then
    bases.note_unreachable(notes.of(wave),target.sector,tick)
  end
  wave_log.event(wave,'gave_up',wave.group.position,nil,tick)
  local fights=why=='held' and not wave_dig.barred(wave)
  if fights then return wave_watch.stale(wave,tick,true) end
  wave_groups.pull_out(wave,function() wave_watch.stale(wave,tick,false) end)
end

-- The repair abort (5.2.14): the wave files the repair rate it saw for the
-- turret's kind (the damage its members did to the turret plus the health
-- the turret gained, per second) and takes its next step.
local function abort(wave,e,focus,tick)
  local key,rate=order.repair(e,focus.dealt+e.health-focus.health,tick-focus.tick)
  notes.note_repair(wave,key,rate,tick)
  wave_steps.next_step(wave,tick)
end

-- What a hit does to the siege: a new lowest health of the thing is headway, and so is
-- its end. What is no wall is headway beyond the walls, and a wall that falls a little.
local function headway(siege,event)
  local id,health=event.entity.unit_number,event.final_health
  local low=siege.lows[id]
  if health<=0 then siege.lows[id]=nil
  elseif low and health>=low or not low and table_size(siege.lows)>=SIEGE_LOWS then return
  else siege.lows[id]=health end
  siege.from=event.tick
  if not WALLS[defences.line_type(event.entity)] then siege.beyond=event.tick
  elseif health<=0 then siege.beyond=math.min(event.tick,siege.beyond+WALL_TICKS) end
end

-- What a member of the group hit shows that the group tears at a line: a wall or another building, no
-- turret, on an order that is no attack on it. In an attack on an area a building in that area is
-- what it came for; one that razes something must not have hit that for 200 ticks.
local function in_the_way(wave,side,e,tick)
  local wall=WALLS[defences.line_type(e)]
  if not wall and contacts.role_of(e)=='defense' then return false end
  if side.issued==defines.command.attack then
    local focus=wave.focus
    return focus~=nil and focus.raze==true and focus.id~=e.unit_number and tick-math.max(focus.hit or 0,focus.tick)>LULL_TICKS
  end
  if wall then return true end
  local step=wave.steps[wave.step]
  local goal=step and orders.by_area(step) and orders.goal(step)
  return goal~=nil and goal~=false and (e.position.x-goal.x)^2+(e.position.y-goal.y)^2>orders.attack_radius^2
end

-- A member of a wave hit an entity: what it does to the wave's focused turret
-- is the watch's clock. A group that attacks a turret behind a wall reads the
-- same while it still tears the wall down. A building of players it destroyed, unless it stood in the way in, is kept as
-- the last it razed (order.within), and inside as a fact of its way in.
function wave_watch.hit(event)
  local wave=roster.of(event.cause)
  local e=event.entity
  local felled=wave and event.final_health<=0 and contacts.is_objective(e) and contacts.role_of(e)~='defense' and contacts.of_players(e.force)
  if felled and wave_steps.inside(wave,event.tick) then wave.inside.razed=true end
  if wave and wave.siege and event.entity.unit_number then headway(wave.siege,event) end
  if wave and wave.phase=='defending' then wave.defense.struck=event.tick end
  if wave then
    -- What a wave does before a wall (wave_dig).
    local support=wave.support
    local side=support and event.cause.commandable.parent_group==support.group and support or wave
    -- Spitters of the front that shoot over a wall do not bring its biters on.
    side[units.role(event.cause.name)=='ranged' and 'shot' or 'struck']=event.tick
    if in_the_way(wave,side,event.entity,event.tick) then
      side.torn=event.tick
      if WALLS[defences.line_type(event.entity)] then side.torn_wall=event.tick end
    end
    -- Behind the line it may break in again elsewhere.
    local focus=wave.focus
    if event.final_health<=0 and not WALLS[defences.line_type(e)] and not (focus and focus.dig) then
      wave.breakin=nil
      if felled then wave.razed={id=e.unit_number,position={x=e.position.x,y=e.position.y},seen=event.tick} end
    end
  end
  local focus=wave and wave.focus
  if focus and focus.id==event.entity.unit_number then
    focus.hit,focus.dealt=event.tick,(focus.dealt or 0)+event.final_damage_amount
  end
end

-- The focus watch, every 15-tick slot: the focused turret gone gives the
-- next step; while the group attacks its target, a chain's support group
-- joins the attack; and a turret that members hit and whose health has not
-- fallen over 300 ticks aborts the suppression, not the razing of a building. The
-- 300 ticks start with the first hit, and again after a lull of 200. Returns the
-- follow steps given.
function wave_watch.watch(wave,tick)
  local focus=wave.focus
  local e=seen_turret.find(focus.id,focus)
  if not e then
    wave_steps.next_step(wave,tick)
    return 0
  end
  local followed=0
  if wave.support and wave.group.state==defines.group_state.attacking_target then
    chain.follow(wave_registry.state(),wave,tick)
    followed=1
  end
  if focus.raze or focus.dig then return followed end
  if not focus.hit or tick-focus.hit>LULL_TICKS then focus.health=nil
  elseif not focus.health or e.health<focus.health then
    focus.health,focus.tick,focus.dealt=e.health,tick,0
  elseif tick-focus.tick>=REPAIR_TICKS then abort(wave,e,focus,tick) end
  return followed
end

return wave_watch
