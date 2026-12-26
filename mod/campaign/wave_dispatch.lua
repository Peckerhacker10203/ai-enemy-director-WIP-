-- How a wave leaves its base and its staging point: the target it starts for, the walk to the
-- staging point, the hold there and its decision, the change to another point, and the
-- dispatch, also onto a pollution trail or into a breach. In front of the defence a wave waits
-- only while another of its base is on its way to it, or for those of a joint strike.
local bases=require('field.bases')
local turret_cover=require('field.turret_cover')
local strike_plan=require('campaign.strike_plan')
local breach=require('field.breach')
local crossing=require('field.line_crossing')
local ordered=require('field.ordered')
local map_rules=require('campaign.map_rules')
local budget=require('campaign.wave_budget')
local orders=require('campaign.wave_orders')
local targets=require('campaign.wave_targets')
local wave_trail=require('campaign.wave_trail')
local decisions=require('campaign.wave_decisions')
local cycle=require('campaign.wave_cycle')
local order=require('campaign.target_order')
local wave_log=require('campaign.wave_log')
local wave_cards=require('campaign.wave_cards')
local staging=require('campaign.wave_staging')
local roster=require('campaign.wave_roster')
local adaptation=require('campaign.adaptation')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_meeting=require('campaign.wave_meeting')
local brood=require('campaign.brood')
local nest_posts=require('campaign.nest_posts')
local work=require('campaign.work_phases')
local wave_dispatch={}

-- Hold window by difficulty (5.2.4).
wave_dispatch.hold_ticks={easy=1800,medium=3600,hard=5400,nightmare=7200}
-- A wave tries at most three targets for a staging point (5.2.5), and stages
-- again at most twice for one target.
local STAGING_TARGETS=3
wave_dispatch.restages=2
-- A wave below a quarter of its target size (budget.few) leaves its base for a target it can take (takes). Without one
-- it waits for company, so long after its wait at home began at most, and then goes all the same.
local COMPANY={easy=18000,medium=18000,hard=18000,nightmare=10800}
-- A wave that waits for the others of a joint strike walks STROLL tiles back toward its base and to its staging
-- point again, and rests for REST ticks at each end.
local STROLL,REST=20,240
local HOLD_TICKS,RESTAGES=wave_dispatch.hold_ticks,wave_dispatch.restages
local STAYING,COMING,MERGE_NEAR=wave_meeting.staying,wave_meeting.coming,wave_meeting.merge_near
local HOLDING={holding=true}

local pull_out
-- The service of the groups: pull_out(wave, command) gives an order to a wave that may be in a fight.
function wave_dispatch.bind(given) pull_out=given.pull_out end

-- The end of a hold that counts from the tick: one window.
function wave_dispatch.hold_deadline(rules,from) return from+HOLD_TICKS[rules.difficulty] end

-- The map's rules with the budget's pause (defense_only) at the tick.
function wave_dispatch.rules_now(tick) return budget.wave_rules(storage.fed_director,budget.rules(map_rules.get()),tick) end

-- The wave's hold deadline under the current rules.
function wave_dispatch.refresh(wave,rules)
  if wave.hold_from then wave.hold_deadline=wave_dispatch.hold_deadline(rules,wave.hold_from) end
end

-- The way its base sends the wave (wave.way): the hole it knows that the walk along the
-- points leads through, or none.
local function send_through(wave,points,tick)
  local p=breach.led(storage.fed_combat,wave,points,tick)
  wave.way=p and {position=p}
end

-- What a part that left the wave takes along: it is on the same way, at the same breach and inside by the same hole. It
-- is that wave for the clutch it buys now.
function wave_dispatch.share(wave,part)
  part.dispatch_slots,part.half_of,part.razed=part.slots,wave.half_of or wave.id,wave.razed
  if wave.breach then
    part.phase,part.redirected,part.breach=wave.phase,wave.redirected,breach.copy(wave.breach)
    part.breach_sector=wave.breach_sector
  end
  if wave.way then part.way={position=wave.way.position,slots=part.slots} end
  part.track=wave.track and crossing.copy(wave.track)
  local hole=wave.inside
  part.inside=hole and {position=hole.position,tick=hole.tick,slots=part.slots,beside=hole.beside,razed=hole.razed,
    known=hole.known,told=hole.told}
end

-- The wave leaves with what it has on its current steps and counts as
-- dispatched: a wave too large for one group splits (wave_orders), the second
-- group 60 ticks behind on the same steps and the same breach. The base's next cycle
-- starts under the rules. One that leaves from where it met a line (here) stands before it, not at its staging point.
local function launch(wave,tick,rules,here)
  wave_steps.log_sent(wave,tick)
  wave_meeting.sets_out(wave,tick)
  local w=wave.corridor and wave.corridor.weak_point
  if w and not wave.breach then wave.way={position={x=w.position.x,y=w.position.y}}
  elseif wave.corridor and not wave.breach then
    local points={wave.group.position}
    for i=2,#wave.corridor.path do points[i]=wave.corridor.path[i] end
    send_through(wave,points,tick)
  end
  local second=orders.split(wave,tick,wave_registry.register,wave_registry.slots)
  if second then
    wave_registry.recount(wave)
    wave_dispatch.share(wave,second)
    wave_steps.leave(second,tick,here)
  end
  wave.dispatch_slots=wave.slots
  if wave.way then wave.way.slots=wave.slots end
  cycle.on_dispatch(storage.fed_combat,wave,tick,rules)
  wave_steps.leave(wave,tick,here)
end

-- The wave goes at its target's goal with what it has: an attack_area there.
-- Only a wave without a base, or whose base is gone, attacks so: it has no line to
-- stage on. So does one whose march led it inside: it does not turn back.
local function attack(wave,target,tick)
  wave.target,wave.phase,wave.dispatch_slots=target,'dispatched',wave.slots
  wave.steps,wave.step={orders.strike_at(wave,target.goal)},1
  wave_steps.log_sent(wave,tick)
  wave_steps.leave(wave,tick)
end

-- No corridor leads from the wave's base to its target.
local function no_corridor(wave,tick)
  if bases.get(storage.fed_combat,wave.base) then return wave_steps.release(wave,'no_staging') end
  attack(wave,wave.target,tick)
end

-- The wave's own staging point: for the given target, else for the base's
-- next candidates in the default order, at most three targets in all. The
-- wave keeps the target it found one for; nil when none has one. A clutch that went alone
-- notes those without one as out of reach: its base would send the next one there as well. It does not
-- wait among buildings it knows of (wave_staging.apart). The waves of a strike wait beside each other.
local function own_staging(wave,target,tick)
  local tried,taken=0,{}
  local s=storage.fed_combat
  local base=bases.get(s,wave.base)
  local function try(t)
    if t.card then taken[t.card.id]=true end
    tried,wave.target=tried+1,t
    local corridor=orders.approach(s,wave,tick)
    if corridor then return staging.apart(base,corridor,wave_cards.known(s,wave),roster.largest(wave),order.seen(s,wave)) end
    if wave.alone and base then bases.note_unreachable(base.book,t.sector,tick) end
  end
  local plan=strike_plan.of(wave)
  if plan and (target~=plan.target or wave.restaged) then plan=nil end
  if plan and plan.staging then return strike_plan.place(plan,target.goal,roster.largest(wave),order.seen(s,wave)) end
  local point=try(target)
  if point then
    if plan then plan.staging,plan.places=point,1 end
    return point
  end
  for _,c in ipairs(targets.weighed(s,wave,tick)) do
    if tried>=STAGING_TARGETS then return end
    if not taken[c.card.id] then
      point=try(c)
      if point then return point end
    end
  end
end

-- The wave leaves its own order for a breach order.
local function take_breach(wave,order)
  decisions.leave(wave)
  wave.march,wave.arrival,wave.phase=nil,nil,'breach'
  wave.steps,wave.step=wave_steps.breach_steps(wave,order),1
end

-- The wave takes a breach order (5.2.6) in place of its own: a wave not
-- sent yet (on its way to or holding at its staging point, or just adopted)
-- leaves with it as its dispatch. The clutch called to its staging point goes to
-- the breach with it as its part.
function wave_dispatch.to_breach(wave,order,tick,rules)
  local entry=breach.entry(wave.breach.entry)
  local clutch=STAYING[wave.phase] and wave_meeting.clutch_for(wave)
  if clutch then clutch.clutch=nil end
  take_breach(wave,order)
  if wave.sent then wave_steps.leave(wave,tick) else launch(wave,tick,rules) end
  wave_log.event(wave,'called',order.position,nil,tick)
  if not clutch then return end
  take_breach(clutch,breach.join(clutch,entry,tick))
  clutch.dispatch_slots=clutch.slots
  wave_steps.leave(clutch,tick)
end

-- The walk to its staging point leads the wave through a hole, or none.
local function send_staging(wave,tick)
  send_through(wave,{wave.group.position,wave.staging},tick)
  if wave.way then wave.way.slots=wave.slots end
end

-- The wave walks to the staging point of its target (5.2.5): the one a wave
-- of its base already uses for that sector, else its own; a target without one
-- gives way to the next candidate. With no standable staging point for any of
-- three targets the wave is released. Its hold counts from the first time it sets out
-- for one. A wave that stands in the reach of a turret does not walk out of it to come back: it
-- goes from there.
local function stage(wave,target,tick,rules)
  wave.target,wave.aim,wave.march,wave.restaged=target,nil,nil,nil
  if turret_cover.in_reach(order.seen(storage.fed_combat,wave),wave.group.position) then
    return wave_dispatch.strike(wave,tick,rules)
  end
  local other=wave_meeting.fellow(wave,STAYING)
  if other then wave.target,wave.staging=wave_meeting.stages_for(other),other.staging
  else wave.staging=own_staging(wave,target,tick) end
  if not wave.staging then return wave_steps.release(wave,'no_staging') end
  send_staging(wave,tick)
  wave.hold_from=wave.hold_from or tick
  wave_dispatch.refresh(wave,rules)
  wave.phase,wave.arrival='staging','staging'
  wave.steps,wave.step=orders.walk(wave,wave.staging,'by_damage'),1
  wave_steps.advance(wave,tick)
end

-- One step of the pollution-trail march becomes the wave's next order: the
-- next leg, the target it found, or the way home.
function wave_dispatch.march(wave,result,tick)
  if result.position then
    -- The first leg of a trail march is the wave's dispatch for its cycle.
    local first=wave.phase~='dispatched'
    wave.phase='dispatched'
    wave.steps,wave.step={orders.leg(wave,result.position,'by_damage')},1
    if first then
      wave_steps.log_sent(wave,tick)
      wave_steps.dispatched(wave)
      cycle.on_dispatch(storage.fed_combat,wave,tick,wave_dispatch.rules_now(tick))
    end
    return wave_steps.advance(wave,tick)
  end
  if not result.target then return wave_steps.walk_home(wave,tick) end
  wave.march=nil
  if not wave_steps.inside(wave,tick) and bases.get(storage.fed_combat,wave.base) then
    return stage(wave,result.target,tick,wave_dispatch.rules_now(tick))
  end
  attack(wave,result.target,tick)
end

-- R90 (cycle.retarget): a wave whose card left its base's book turns to
-- another card and walks to that target's staging point; with no witnessed
-- target left it marches the pollution trail. True when the wave keeps its
-- target.
local function on_target(wave,tick)
  local turn=cycle.retarget(storage.fed_combat,wave,tick)
  if turn=='kept' then return true end
  if turn=='turned' then stage(wave,wave.target,tick,wave_dispatch.rules_now(tick))
  else
    wave.target={kind='trail'}
    wave_dispatch.march(wave,wave_trail.begin(storage.fed_combat,wave,tick),tick)
  end
  return false
end

-- A holding wave goes with its next step: a wave the operation model turned or
-- whose card left its base's book turns first (cycle.retarget; checked is true when
-- the caller just did that), a wave that waited to merge takes the default plan of a
-- wave that goes, then it leaves (here as for launch).
function wave_dispatch.go(wave,tick,rules,checked,here)
  if not checked and not on_target(wave,tick) then return end
  if wave.merging then
    local steps=orders.plan_default(storage.fed_combat,wave,tick,true)
    if not steps then return no_corridor(wave,tick) end
    orders.hold(wave,steps)
  end
  wave.phase='dispatched'
  wave.step=wave.step+1
  launch(wave,tick,rules,here)
end

-- The wave has a fair chance on the best way to the target, by what its base knows.
local function fair(wave,target,tick)
  wave.target=target
  local corridor=target.last~='unreachable' and order.corridors(storage.fed_combat,wave,tick)[1]
  return corridor and corridor.estimate.band~='low'
end

-- A few animals do not go at a line that kills them. The first of the base's candidates, at most three, on
-- whose way they have a fair chance by what the base knows, as on one without guns. Where it knows no target it is
-- the pollution trail, while they know no turret: the trail keeps clear of those, but ends with an attack on the
-- weakest (wave_trail). One that only bases out of its reach know does not count. Nil without one.
local function takes(wave,tick)
  local s=storage.fed_combat
  local list=targets.weighed(s,wave,tick)
  if not list[1] then return not order.seen(s,wave)[1] and {kind='trail'} or nil end
  if wave.weighed.tried then return list[wave.weighed.fair] end
  for i=1,math.min(STAGING_TARGETS,#list) do
    if fair(wave,list[i],tick) then return list[i] end
  end
end

-- The wave is that small, and nothing keeps it from waiting for company.
local function picks(wave,tick,rules)
  return not (wave.company or wave.blow) and tick<(wave.gathers or tick)+COMPANY[rules.difficulty]
    and bases.get(storage.fed_combat,wave.base)~=nil
    and budget.few(wave.slots,rules,game.forces.enemy.get_evolution_factor(game.surfaces.nauvis))
end

-- With a large factory the ways to those three targets are worked out one in a turn, before the wave starts: weighed.tried
-- counts them, weighed.fair is the one that they take. Whether none is left to do.
function wave_dispatch.tried(wave,tick,rules)
  local weighed=wave.weighed
  local n=(weighed.tried or 0)+1
  if weighed.fair or n>math.min(STAGING_TARGETS,#weighed.list) or not picks(wave,tick,rules) then return true end
  -- The list counts from the last turn at it: else it may grow old before the wave has started.
  weighed.tried,weighed.tick=n,tick
  -- It still has no target.
  local before=wave.target
  if fair(wave,weighed.list[n],tick) then weighed.fair=n end
  wave.target=before
  return false
end

-- The wave waits on at its base, on the prowl, for the next group or clutch that joins it (wave_home.gathers). Its
-- animals give their places at the nests free and the base orders its next clutch, as when a wave leaves: else the
-- animals of a base with one nest would wait for nobody.
local function await_company(wave,tick,rules)
  wave.gathers=wave.gathers or tick
  wave.company=wave.gathers+COMPANY[rules.difficulty]
  wave.target,wave.phase=nil,'gathering'
  brood.make_room(roster.units(wave))
  cycle.on_dispatch(storage.fed_combat,wave,tick,rules)
  wave.steps,wave.step={{type='stop',ticks=60,distraction='by_enemy'}},1
  wave_steps.advance(wave,tick)
end

-- The default order (5.2.3) as the wave leaves its base: a breach in reach, which
-- the wave joins at once, a new weaker outpost, the base's weakest
-- witnessed sector, or the pollution trail. A few animals that can take none of them wait for company, once. A wave of a
-- joint strike does not: its members were weighed together (wave_cycle).
function wave_dispatch.start(wave,tick,rules)
  local target=targets.choose(storage.fed_combat,wave,tick,rules)
  adaptation.leaves(wave,target.sector,tick)
  if target.kind=='breach' then
    wave.target=target
    return wave_dispatch.to_breach(wave,breach.join(wave,breach.entry(target.entry),tick),tick,rules)
  end
  if picks(wave,tick,rules) then
    target=takes(wave,tick)
    if not target then return await_company(wave,tick,rules) end
  end
  if target.kind~='trail' then return stage(wave,target,tick,rules) end
  wave.target=target
  wave_dispatch.march(wave,wave_trail.begin(storage.fed_combat,wave,tick),tick)
end

-- The wave leaves its staging point for another, chosen by the same rule, and
-- goes there without fighting. It stages for the target it came for, also when
-- its plan strikes a peripheral one. What else of its base is on its way to the
-- old point for that sector comes to the new one. The hold runs on. False when
-- there is no other staging point. wave.restaged counts the times for this target;
-- it is set once the wave's staging point is one it was moved to.
function wave_dispatch.restage(wave,tick)
  local old,struck=wave.staging,wave.target
  local target=wave_meeting.stages_for(wave)
  local point=own_staging(wave,target,tick)
  if not point then
    wave.target=struck
    return false
  end
  local kept=wave.target==target
  local s=wave_registry.state()
  for _,id in ipairs(ordered.keys(s.records)) do
    local other=s.records[id]
    if other~=wave and other.group.valid and other.base==wave.base and COMING[other.phase]
        and other.staging.x==old.x and other.staging.y==old.y and wave_meeting.stages_for(other).sector==target.sector then
      if not kept then decisions.leave(other) end
      other.target,other.aim,other.staging,other.restaged=wave.target,nil,point,other.restaged or 0
      send_staging(other,tick)
      other.steps,other.step=orders.walk(other,point,'by_damage'),1
      pull_out(other,function() wave_steps.advance(other,tick) end)
    end
  end
  if not kept then decisions.leave(wave) end
  wave.aim,wave.restaged=nil,kept and (wave.restaged or 0)+1 or 0
  wave.staging,wave.phase,wave.arrival=point,'staging','staging'
  wave.steps,wave.step=orders.withdraw(wave,point),1
  wave_log.event(wave,'restage',point,wave.restaged,tick)
  wave_steps.advance(wave,tick)
  return true
end

-- A holding wave waits while wave_decisions holds it: a reply that may come, its
-- answer, or the default. With a large factory it waits for its turn to go as well, unless it goes by the plan of a strike.
function wave_dispatch.waits(wave,tick,rules)
  return decisions.hold(storage.fed_combat,wave,tick) or not (strike_plan.of(wave) or work.claim(tick))
end

-- The next step of a wave that waits for the others of a joint strike, in place of the stop it holds with: after
-- each walk a rest. Its way back is straight, on ground without a gap and out of the reach of the turrets it knows:
-- under one it would stage anew. Without such a way it stands, as other waves do, and one without a base.
local function strolls(wave)
  local base=wave.blow and bases.get(storage.fed_combat,wave.base)
  if not base then return end
  local held,step=wave.steps[1],{type='stop',ticks=REST,distraction='by_damage'}
  if held.type=='stop' and held.ticks==REST then
    local at,point,home=wave.group.position,wave.staging,base.anchor
    local length=math.sqrt((home.x-point.x)^2+(home.y-point.y)^2)
    if length>STROLL then
      local back={x=point.x+(home.x-point.x)*STROLL/length,y=point.y+(home.y-point.y)*STROLL/length}
      local name=roster.largest(wave)
      if name and nest_posts.joined(game.surfaces.nauvis,name,point,0,back)
          and not turret_cover.near_walk(order.seen(storage.fed_combat,wave),{point,back},0)[1] then
        local there=(at.x-point.x)^2+(at.y-point.y)^2<=(STROLL/2)^2 and back or point
        step=orders.leg(wave,there,'by_damage')
      end
    end
  end
  wave.steps[1]=step
end

-- A holding wave does not get to the end of its stroll: it rests where it is.
function wave_dispatch.balks(wave,tick)
  strolls(wave)
  wave_steps.advance(wave,tick)
end

-- The wave holds on, unless a turret it has learned of reaches its staging
-- point (ruling N-3) or the place where it stands, which after a march lies on
-- the turret's side of the point: then it stages again, at most twice for its
-- target, and after that it goes. With renew its stop is given again.
function wave_dispatch.stay(wave,tick,rules,renew)
  local seen=order.seen(storage.fed_combat,wave)
  if turret_cover.in_reach(seen,wave.staging) or turret_cover.in_reach(seen,wave.group.position) then
    return pull_out(wave,function()
      if (wave.restaged or 0)<RESTAGES and wave_dispatch.restage(wave,tick) then return end
      decisions.leave(wave)
      wave_dispatch.go(wave,tick,rules)
    end)
  end
  if not renew then return end
  strolls(wave)
  wave_steps.advance(wave,tick)
end

-- At the staging point (5.2.9, 5.2.14 point 7): a wave whose card left the
-- book turns first (R90); it holds on its plan while wave_decisions says so
-- (its wave question, else the default: while another wave is on its way to it,
-- before the deadline), then goes on it; with no corridor left the wave is released, or
-- attacks when its base is gone.
local function at_staging(wave,tick,rules)
  if not on_target(wave,tick) then return end
  wave.aim=wave.target
  local d=decisions.at_staging(storage.fed_combat,wave,tick)
  if not d.staged then return no_corridor(wave,tick) end
  if d.hold then return wave_dispatch.stay(wave,tick,rules,true) end
  wave_dispatch.go(wave,tick,rules,true)
end

-- The wave takes its decision where it stands: a called clutch follows its wave, any
-- other takes the staging decision.
function wave_dispatch.decide_here(wave,tick,rules)
  if wave.clutch then return wave_meeting.follow(wave,tick,true) end
  wave_dispatch.refresh(wave,rules)
  at_staging(wave,tick,rules)
end

-- The wave meets a line on its walk to the staging point, and stands under its fire or before its
-- walls: it leaves for its target from where it stands, a called clutch as a wave of its own.
function wave_dispatch.strike(wave,tick,rules)
  wave.clutch,wave.arrival,wave.way=nil,nil,nil
  wave.aim=wave.target
  orders.hold(wave,orders.plan_here(storage.fed_combat,wave,tick))
  wave_dispatch.go(wave,tick,rules,true,true)
end

-- Arrived at the staging point. A wave of the base holding there for the same
-- sector, or a called clutch and a wave it serves whatever their sectors, merges
-- with it. The wave that stays takes the staging decision, which replaces any hold it
-- had. With a large factory many arrive in one tick, and each works out its plan: one of them has its turn, and the
-- others stop for a tick more. So does that one between the parts of its plan: the corridors to its target, the other
-- targets of its base where those promise little, and the decision.
local function worked_out(wave,tick)
  local plan=strike_plan.of(wave)
  if not work.crowded() or wave.clutch or plan and plan.option or not (wave.target and wave.target.goal) or not bases.get(storage.fed_combat,wave.base)
      or wave_meeting.fellow(wave,HOLDING,MERGE_NEAR) then return true end
  if not order.planned(storage.fed_combat,wave,tick) then
    order.corridors(storage.fed_combat,wave,tick)
    return false
  end
  if order.hopeless(wave) and not (wave.blow and wave.blow.shared) and not targets.kept(wave,tick) then
    targets.weigh(storage.fed_combat,wave,tick)
    return false
  end
  return true
end

function wave_dispatch.arrive(wave,tick)
  if not (work.claim(tick) and worked_out(wave,tick)) then
    wave.steps,wave.step={{type='stop',ticks=1,distraction='by_damage'}},1
    return wave_steps.advance(wave,tick)
  end
  local rules=wave_dispatch.rules_now(tick)
  wave.arrival,wave.way=nil,nil
  local other=wave_meeting.fellow(wave,HOLDING,MERGE_NEAR)
  local stays=wave
  if other then
    stays=wave_meeting.merge(wave,other,tick)
    stays.target=wave_meeting.stages_for(stays)
  end
  wave_dispatch.decide_here(stays,tick,rules)
end

return wave_dispatch
