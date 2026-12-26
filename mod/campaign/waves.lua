-- Commanded waves (spec 5.2.2): vanilla attack groups the Director commands
-- after they gather. This module takes the engine's events, visits the waves in the poll and
-- gives the decisions that are due; what they lead to is the work of the modules below, each
-- of which uses only those named before it:
--
-- * wave_registry: the records; wave_steps: orders, the way home and the end of a wave.
-- * wave_meeting: waves of a base that join; wave_dispatch: staging and leaving.
-- * wave_home: the wait for mass and the defence of a nest.
-- * wave_completion: what follows an order that ended; wave_groups: a group the engine took.
-- * wave_march: what a wave on its way does about what it meets there.
-- * wave_dig: the way in through a closed line.
-- * wave_hunt: a player beside a wave, and a turret set down there.
-- * wave_watch: a fight that brings nothing.
-- * wave_strays: members that another mod sent off.
--
-- What holds for all of them:
--
-- * Next order in the completion event: the engine disbands a commanded group
--   left without a command at its next update (16-299 ticks, measured), so
--   every completion of a wave's order gives the next order in the same event:
--   the next step, a renewed hold, a re-issue (waiting as a stop of at most 60
--   ticks), the way home, or destroy(). The poll is only a safety net.
-- * A group of the engine takes in more units while it stands near the nests. It
--   gathers again then, and at the end the engine sends it at what pollutes: the wave gets
--   its own order back in that event (on_gathered).
-- * Death: the last tracked member dying or leaving marks the wave, and the
--   next 15-tick check finds it dead outside the poll budget.
--   on_object_destroyed arrives 43-56 ticks later and only cleans up.
-- * Re-plan (5.2.14 point 6): a turret a member newly sees re-plans a wave on an
--   attack plan of any kind, at most once per 120 ticks: once it covers the
--   wave's corridor, focus steps on that corridor replace the rest of the
--   plan, a direct strike's compound order included.
local ordered=require('field.ordered')
local funnel=require('field.funnel')
local breach=require('field.breach')
local map_rules=require('campaign.map_rules')
local budget=require('campaign.wave_budget')
local bases=require('field.bases')
local adaptation=require('campaign.adaptation')
local adoption=require('campaign.wave_adoption')
local orders=require('campaign.wave_orders')
local notes=require('campaign.wave_notes')
local cycle=require('campaign.wave_cycle')
local decisions=require('campaign.wave_decisions')
local order=require('campaign.target_order')
local roster=require('campaign.wave_roster')
local work=require('campaign.work_phases')
local chain=require('campaign.wave_chain')
local wave_log=require('campaign.wave_log')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_meeting=require('campaign.wave_meeting')
local wave_dispatch=require('campaign.wave_dispatch')
local wave_home=require('campaign.wave_home')
local wave_completion=require('campaign.wave_completion')
local wave_groups=require('campaign.wave_groups')
local wave_march=require('campaign.wave_march')
local wave_dig=require('campaign.wave_dig')
local wave_hunt=require('campaign.wave_hunt')
local wave_watch=require('campaign.wave_watch')
local wave_strays=require('campaign.wave_strays')
local groups=require('field.recruitment')
local units=require('campaign.brood_units')
local engagements=require('field.engagements')
local waves={poll_budget=4}

local BUDGET,STALE=waves.poll_budget,wave_steps.stale_ticks
-- With a large factory (rules.large_factory) dozens of waves are out at once: so many are watched in a slot of 15
-- ticks, and so many of those that hold are asked each second whether they go.
local WATCHED,HOLDERS=12,6
-- Of the full checks, each with a look around, it has so many in a slot then, and so many support groups follow
-- their front.
local CHECKED=2
local FOLLOWED=2
local STAYING,COMING,MERGE_NEAR=wave_meeting.staying,wave_meeting.coming,wave_meeting.merge_near
-- No completed order for 18,000 ticks makes a wave stale even while it fights.
local STALE_CEILING=18000

-- Then the waves have these turns one after another in the ticks between the slots (waves.turn), so that no tick bears the
-- looks and plans of a dozen: PAIRS ticks with WATCHED/PAIRS watches each, and one for each full check.
local PAIRS=6

-- The corridors a wave weighed go: the version before may have chosen them by other rules.
-- The one it walks stays its plan; that of 0.32 does not say which turrets it comes near.
-- The clocks of its fight start anew.
function waves.migrate()
  for _,wave in pairs(wave_registry.state().records) do
    wave.planned,wave.siege=nil,nil
    if wave.corridor then wave.corridor.near=wave.corridor.near or {} end
  end
  breach.state()
end

-- Why the Director does not command waves now, or nil when it does.
local function off_reason(options)
  local nauvis=game.surfaces.nauvis
  if not (options and options.enabled and options.recruitment=='free-units') or game.simulation then return 'disabled' end
  if options.reference then return 'reference' end
  if not nauvis or nauvis.peaceful_mode then return 'peaceful' end
end

-- The Director commands waves only on an enabled map with free units, outside
-- reference mode, on a Nauvis outside peaceful mode. Otherwise every wave is
-- dissolved in place in this tick with the reason, and false is returned.
function waves.switch(options)
  local reason=off_reason(options)
  if not reason then return true end
  if storage.fed_waves and next(storage.fed_waves.records) then wave_steps.dissolve_all(reason) end
  return false
end

local function wave_of(group)
  return group and group.valid and roster.wave(group.unique_id)
end

-- True when the group is a commanded wave or its support group.
function waves.is_wave(group)
  return wave_of(group) and true or false
end

-- The engine replaced the wave's order by one of its own: the wave gets its order back.
local function restore(wave,tick)
  if wave.waiting then wave_completion.recover(wave,tick) else wave_steps.advance(wave,tick) end
end

-- Factorio clears a group's command before it reports the completion. A group
-- that already holds a command of the type the Director last gave it reports
-- an order the Director replaced, and a unit's own completion may carry the
-- same number as a wave: neither is the wave's. A command of another type was
-- given by the engine, which replaced the wave's order: the wave gets its
-- order back. Only the command's type is compared; its destination is never
-- read. A group that is gone with the event has its wave settled at once.
function waves.on_command_completed(event)
  local wave=roster.wave(event.unit_number)
  if not wave then return false end
  local own=wave.support and wave.support.id==event.unit_number and wave.support.group or wave.group
  if not own.valid then
    wave_groups.settle(wave,event.tick)
    return true
  end
  -- Nobody of it lives, though its group is still there: no unit to plan for, and the next check ends the wave. Both
  -- engines report no completed order of an emptied group, so this only keeps a script error out.
  if next(wave.members)==nil then return true end
  if own~=wave.group then return chain.completed(wave_registry.state(),wave,event) end
  if own.unique_id~=event.unit_number then return false end
  local current=wave.group.command
  if current and current.type==wave.issued then return false end
  -- The stop in which it waited for its turn to look around completes nothing.
  -- Neither does a wall on the way in: what the wave goes in for does.
  local step=wave.steps[wave.step]
  if not (wave.turn or step and step.dig) then wave.stale=0 end
  wave.completed=event.tick
  if current then restore(wave,event.tick)
  elseif wave.waiting and not wave.release_due then wave_completion.recover(wave,event.tick)
  elseif event.result==defines.behavior_result.success then
    wave_completion.succeeded(wave)
    wave_completion.strike_on(wave)
    wave_completion.proceed(wave,event.tick)
  else wave_groups.failed(wave,function() wave_completion.failed(wave,event.tick) end) end
  return true
end

-- A group of the enemy on Nauvis that a script made and that is no party of the Director's: another mod commands
-- animals. Three of them are no accident, and then the support report says so (waves.status). Nothing else follows.
-- The engine tells of a group as it sets out, when a party of the Director's is not filed yet, so the next poll looks at it.
-- storage.fed_waves.sighted={group}, others=how many were seen.
local OTHERS,SIGHTED=3,8
local function sight(group)
  local s=wave_registry.state()
  if not (group.valid and group.is_script_driven and group.force.name=='enemy' and group.surface.name=='nauvis') then return end
  s.sighted=s.sighted or {}
  if #s.sighted<SIGHTED then table.insert(s.sighted,group) end
end
local function count_others(s)
  for _,group in ipairs(s.sighted or {}) do
    local unit=group.valid and group.members[1]
    if unit and not (waves.is_wave(group) or groups.pledged(unit.unit_number)) then s.others=(s.others or 0)+1 end
  end
  s.sighted=nil
end

-- A vanilla group finished gathering: adoption decides whether it becomes a
-- wave, and a new wave gets its first order in the same tick, or joins the one that
-- waits at its base. A group that belongs to a wave already is none. The one the wave came with has
-- taken in more units and holds the engine's order by now; any other was made by the Director and starts on its own.
function waves.on_gathered(event)
  local known=wave_of(event.group)
  if known then
    if known.id==event.group.unique_id then restore(known,event.tick) end
    return
  end
  local options=map_rules.get()
  local wave=options and adoption.adopt(event.group,event.tick,budget.rules(options),wave_registry.register,waves.is_wave)
  if not wave then return not off_reason(options) and sight(event.group) or nil end
  funnel.count('waves_adopted',1)
  local rules=budget.wave_rules(storage.fed_director,budget.rules(options),event.tick)
  cycle.on_adopted(storage.fed_combat,wave,event.tick,rules)
  adaptation.ask(bases.get(storage.fed_combat,wave.base),event.tick)
  wave_home.gather(wave,event.tick,rules,true)
end

-- A wave's group is gone: the next check ends the wave with its outcome, or
-- lets its support group take over.
function waves.on_destroyed(event)
  local s=storage.fed_waves
  local id=s and s.registrations[event.registration_number]
  if not id then return end
  s.registrations[event.registration_number]=nil
  local wave=s.records[id]
  if not (wave and wave.registration==event.registration_number) then return end
  s.marked[id]=true
end

local function lose(wave,unit)
  local number=unit.unit_number
  if not wave.members[number] then return end
  wave.members[number]=nil
  wave.slots=wave.slots-wave_registry.slots(unit)
  wave_registry.state().marked[wave.id]=true
end

-- A unit died: a tracked member of a wave is lost. Any other entity is a
-- player defense, which may be a breach (5.2.6).
function waves.entity_died(event)
  if event.entity.type~='unit' then
    breach.record(event)
    return
  end
  local commandable=event.entity.commandable
  local wave=wave_of(commandable and commandable.parent_group)
  if not wave then return end
  if wave.members[event.entity.unit_number] then
    notes.death(wave,event.entity,event.damage_type,wave_registry.slots(event.entity))
  end
  lose(wave,event.entity)
end

-- A unit left a group of a wave. One that stands in the wave's other group
-- by now (a chain formed or ended) has not left the wave. One that is gone by now is found missing at the next check.
function waves.unit_removed(event)
  local wave=wave_of(event.group)
  if not wave then return end
  if not event.unit.valid then
    wave_registry.state().marked[wave.id]=true
    return
  end
  local commandable=event.unit.commandable
  local now=commandable and commandable.parent_group
  if now and now.valid and now.unique_id~=event.group.unique_id and wave_of(now)==wave then return end
  if wave.members[event.unit.unit_number] then wave_strays.left(wave,event.group,event.unit,event.tick) end
  lose(wave,event.unit)
end

-- While the Director commands, a recon unit the engine adds to a group goes
-- back to its party, and one that the Director does not lead, as a flyer of another mod, leaves the wave;
-- any other unit joining a wave is tracked.
function waves.unit_added(event)
  if not event.unit.valid then return end
  if not off_reason(map_rules.get()) and adoption.guard(event.unit,event.tick,waves.is_wave) then return end
  local wave=wave_of(event.group)
  if not wave or wave.members[event.unit.unit_number] then return end
  if not units.role(event.unit.name) then return adoption.free(event.unit,event.tick) end
  wave.members[event.unit.unit_number]=event.unit
  wave.slots=wave.slots+wave_registry.slots(event.unit)
end

-- A budgeted visit: the members are settled, the wave observes and delivers
-- (a new turret seen asks a wave on an attack plan or on its way to a staging point to
-- re-plan), and a stale
-- wave gets its next step or is released.
local function check(wave,tick)
  if not wave_groups.settle(wave,tick) then return end
  local g=wave.group
  local s=storage.fed_combat
  wave_steps.inside(wave,tick)
  if #notes.observe(s,wave,tick)>0 and (wave.plan or wave.phase=='staging') then wave.replan=true end
  -- What it was on its way to has fallen meanwhile: it goes on at once.
  local fallen=orders.fallen(wave,tick)
  if fallen then
    wave.step=fallen
    wave_groups.pull_out(wave,function() wave_steps.advance(wave,tick) end)
    return
  end
  notes.deliver(s,wave,tick)
  if wave.replan then wave_march.replan(wave,tick) end
  -- Stale: finished without a command, or 3,600 ticks (more on a long way, patience) with
  -- neither a completed order nor a slot that saw the group fight (state
  -- attacking_target or attacking_distraction, the engine's state of the wave
  -- itself), counted since the last completion, the last stale verdict or the order itself.
  -- Inside one attack_area the group passes through moving between targets,
  -- so a seen fight refreshes this quiet clock. No completed order for
  -- 18,000 ticks makes a wave stale in any state. Only a completion resets
  -- the count, so a wave stale twice in a row had none in between. A walk home or to a
  -- staging point that brings the wave on is not stale: it gets its leg again. A walk
  -- home that does not ends in place.
  local quiet=math.max(wave.completed,wave.stale_tick or wave.completed)
  local idle=(g.state==defines.group_state.finished and not g.command)
    or tick-math.max(quiet,wave.fought or quiet,wave.ordered or quiet)>=(wave.patience or STALE)
  if idle or tick-quiet>=STALE_CEILING then
    if wave_watch.gets_on(wave) then
      wave.stale_tick=tick
      return wave_steps.advance(wave,tick)
    end
    if wave.phase=='home' then return wave_steps.home_blocked(wave,tick) end
    wave_watch.stale(wave,tick,not idle)
  end
end

-- The wave is in a fight when its group, or its chain's support group, attacks its target or
-- what distracted it, or when one that is out was hit by a turret lately: units that look for a way
-- to it read as walking.
local function fights(wave,tick)
  if roster.fights(wave.group) or wave.support~=nil and roster.fights(wave.support.group) then return true end
  return (wave.phase=='staging' or wave_registry.sent_phases[wave.phase]==true)
    and wave.hurt~=nil and tick-wave.hurt<=wave_steps.lull_ticks
end

-- A barred wave is at the building it was turned to (wave_dig). While its units look for the way there they read as
-- walking, but the clocks of its fight run on.
local function turned(wave)
  local step=wave.steps[wave.step]
  return step~=nil and step.raze==true and step.serves~=nil
end

-- What every slot does with a wave that is out: over walls, under fire, and in a fight, for which it returns the follow
-- steps it gave.
local function watch_walls(wave,tick) if wave and wave.group.valid then wave_dig.watch(wave,tick) end end
local function watch_fire(wave,tick) if wave and wave.group.valid then wave_march.watch(wave,tick) end end
local function watch_fight(wave,tick)
  if not (wave and wave.group.valid) then return 0 end
  if roster.fights(wave.group) then
    if not wave.engaged or tick-(wave.fought or 0)>wave_steps.lull_ticks then wave.engaged=tick end
    wave.fought=tick
  end
  local why=(fights(wave,tick) or turned(wave)) and wave_watch.stuck(wave,tick)
  if why then wave_watch.lift(wave,tick,why)
  elseif wave.focus then return wave_watch.watch(wave,tick) end
  return 0
end

-- Safety net, every 15-tick slot: the members that another mod sent off come back, every wave a member event marked, or whose group
-- is gone, has its members settled, then at most 4 records
-- round-robin by unique_id get the full check (with the scan and the
-- delivery), then every wave that stands before walls goes in (wave_dig), every one that is shot at on
-- its way decides about it (wave_march), every other slot each looks for a player beside it (wave_hunt), every wave that
-- fights is noted (a fight reads otherwise for 2 ticks of every 30, which every visit of a
-- wave may meet), its fight without headway is given up, also one in which it only stands
-- under fire, and every focused wave's turret is watched. A marked wave stays
-- in the round-robin, so every wave gets a full check within ceil(n/4) slots. Returns
-- the number of distinct waves visited and the follow steps the watch gave.
-- With a large factory the watches over walls, fire and fights take turns, WATCHED waves in a slot, and they and the full
-- checks are only chosen here (s.turns): each has a tick of its own after it.
function waves.poll(tick,rules)
  local s=wave_registry.state()
  local visited,n={},0
  wave_strays.recall(tick)
  count_others(s)
  for id,wave in pairs(s.records) do
    if not (wave.group.valid and (not wave.support or wave.support.group.valid)) then s.marked[id]=true end
  end
  for _,id in ipairs(ordered.keys(s.marked)) do
    s.marked[id]=nil
    local wave=s.records[id]
    if wave then
      visited[id],n=true,n+1
      wave_groups.settle(wave,tick)
    end
  end
  local ids=ordered.keys(s.records)
  local first=1
  for i,id in ipairs(ids) do
    if id>s.cursor then first=i break end
  end
  local crowded,checks=work.crowded(),{}
  for i=0,math.min(rules.large_factory and CHECKED or BUDGET,#ids)-1 do
    local id=ids[(first-1+i)%#ids+1]
    s.cursor=id
    local wave=s.records[id]
    if wave then
      if not visited[id] then visited[id],n=true,n+1 end
      if crowded then checks[#checks+1]=id else check(wave,tick) end
    end
  end
  for _,id in ipairs(ids) do
    local wave=s.records[id]
    if wave and wave.group.valid then
      local support=wave.support
      if support and support.track and support.group.valid then breach.track(support) end
      if wave.phase=='home' then wave.track=nil
      elseif not wave.inside then
        breach.track(wave)
        if STAYING[wave.phase] then wave.track.from=nil end
      end
    end
  end
  local watched
  watched,s.watch_turn=work.share(ids,rules.large_factory and WATCHED or #ids,s.watch_turn or 0)
  local looks={}
  for _,id in ipairs(watched) do looks[id]=s.records[id] end
  local turns,followed=wave_dig.turns(looks),0
  s.turns=crowded and {watch=turns,check=checks} or nil
  if crowded then
    wave_hunt.poll(ids,tick)
    return n,followed
  end
  -- A wave that ended in one of them has no record any more.
  for _,id in ipairs(turns) do watch_walls(s.records[id],tick) end
  for _,id in ipairs(watched) do watch_fire(s.records[id],tick) end
  wave_hunt.poll(ids,tick)
  for _,id in ipairs(watched) do followed=followed+watch_fight(s.records[id],tick) end
  return n,followed
end

-- The waves whose turn it is in the step after the poll, 1 to PAIRS+CHECKED. Returns the follow steps their watches gave.
function waves.turn(tick,step)
  local s,followed=storage.fed_waves,0
  local turns=s and s.turns
  if not turns then return followed end
  local each=WATCHED/PAIRS
  for i=(step-1)*each+1,step*each do
    local id=turns.watch[i]
    if id then
      watch_walls(s.records[id],tick)
      watch_fire(s.records[id],tick)
      followed=followed+watch_fight(s.records[id],tick)
    end
  end
  local wave=s.records[turns.check[step-PAIRS]]
  if wave then check(wave,tick) end
  return followed
end

-- A wave that waits is held by a fight in which nobody hits anything: for 200 ticks no member hit or was hit.
local function idles(wave,tick)
  return roster.fights(wave.group) and wave.engaged~=nil
    and tick-math.max(wave.engaged,wave.struck or 0,wave.shot or 0,wave.hurt or 0)>wave_steps.lull_ticks
end

-- Decisions due every 60 ticks, under the current difficulty and evolution: a wave that
-- waits at its base or in front of the defence goes once it waits no longer, out of the fight it is in, and before
-- that it leaves a fight that is none (idles); a
-- holding one under a turret moves off, out of its fight as well. One that defends a nest leaves the fight once that
-- is over, and its way back once it waits no longer. A called clutch follows its wave. One whose
-- group is gone waits for its check. With a large factory each has its turn in one of the steps, by its unique_id: the
-- first one chooses the holding ones that are asked (s.asked).
function waves.decide(tick,rules,step)
  local s=wave_registry.state()
  local ids,asked=ordered.keys(s.records),{}
  if (step or 1)==1 then
    local holders={}
    for _,id in ipairs(ids) do
      if s.records[id].phase=='holding' then holders[#holders+1]=id end
    end
    s.asked,s.holder_turn=work.share(holders,rules.large_factory and HOLDERS or #holders,s.holder_turn or 0)
  end
  for _,id in ipairs(s.asked or {}) do asked[id]=true end
  for _,id in ipairs(ids) do
    local wave=(not step or id%work.decides==step-1) and s.records[id]
    if wave and wave.clutch and STAYING[wave.phase] and wave.group.valid then wave_meeting.follow(wave,tick)
    elseif wave and wave.phase=='gathering' and wave.group.valid and not wave.release_due then
      if idles(wave,tick) then wave_groups.pull_out(wave,function() wave_home.gather(wave,tick,rules,true) end)
      else wave_home.gather(wave,tick,rules) end
    elseif wave and wave.phase=='defending' and wave.group.valid and not wave.release_due then
      if wave.defense.base then
        if not wave_home.defends(wave,tick) then wave_home.turn_back(wave,tick) end
      elseif not wave_home.gathers(wave,tick,rules) then wave_home.gather(wave,tick,rules,true) end
    elseif wave and wave.phase=='holding' and asked[id] and wave.group.valid then
      wave_dispatch.refresh(wave,rules)
      if wave.hold_deadline then
        if wave_dispatch.waits(wave,tick,rules) then wave_dispatch.stay(wave,tick,rules)
        else wave_groups.pull_out(wave,function() wave_dispatch.go(wave,tick,rules) end) end
      end
    end
  end
end

-- A called wave takes its order, out of the fight it is in.
local function take_call(row,tick,rules)
  wave_groups.pull_out(row.wave,function() wave_dispatch.to_breach(row.wave,row.order,tick,rules) end)
end

-- Each chain takes its follow step when 120 ticks have passed since its last, with a large factory FOLLOWED of them in
-- a slot. Returns how many did.
local function follow(tick)
  local s,due=wave_registry.state(),{}
  for _,id in ipairs(ordered.keys(s.records)) do
    local support=s.records[id].support
    if support and tick-support.followed>=chain.follow_ticks then due[#due+1]=id end
  end
  if work.crowded() then due,s.follow_turn=work.share(due,FOLLOWED,s.follow_turn or 0) end
  local steps=0
  for _,id in ipairs(due) do
    local wave=s.records[id]
    if wave and wave.support then
      chain.follow(s,wave,tick)
      steps=steps+1
    end
  end
  return steps
end

-- The next waves of a breach call that is under way take their orders. With a large factory the chains follow in every slot.
function waves.call(tick,rules)
  if work.crowded() then work.count('follow_steps',follow(tick)) end
  for _,row in ipairs(breach.calls(storage.fed_combat,tick,rules)) do take_call(row,tick,rules) end
end

-- The field work, every call (each 60 ticks): the witnesses take their
-- decided moves, the breach queue calls its next entry, and the waves it
-- reaches take their breach orders; then each chain takes its follow step
-- when 120 ticks have passed since its last.
-- Returns the work done: the breach entries processed and the follow steps.
function waves.field(tick,rules)
  local done={breach=0,follow=0}
  for _,row in ipairs(breach.update(storage.fed_combat,tick,rules)) do take_call(row,tick,rules) end
  -- An entry that calls no wave is processed too.
  if breach.state().processed==tick then done.breach=1 end
  done.follow=follow(tick)
  return done
end

-- What a wave does, for the player to read. A fight reads otherwise for some ticks of every 30
-- (waves.poll), so one that was seen lately still goes on.
local function deed(wave,tick)
  if wave.phase=='staging' or wave_registry.sent_phases[wave.phase] then
    if fights(wave,tick) or wave.fought and tick-wave.fought<=wave_steps.lull_ticks then return 'fight' end
    return wave.phase=='breach' and 'breach' or 'coming'
  end
  if wave.phase=='adopted' then return 'gathering' end
  return wave.phase
end

-- The deeds of waves that are out, and what the player is told first.
local OUT={fight=true,breach=true,coming=true,holding=true}
local DEEDS={'fight','breach','coming','holding','gathering','defending'}

-- What the colonies do now, the most pressing first, and how many waves are out: why the
-- Director commands nothing (disabled, recruitment, peaceful, reference), else the deed of a
-- wave, else resting after a heavy attack, scouting or quiet.
function waves.situation(options,tick)
  local reason=off_reason(options)
  if reason then return reason=='disabled' and options.enabled and 'recruitment' or reason,0 end
  local seen,out={},0
  for _,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    local now=deed(wave,tick)
    seen[now]=true
    if OUT[now] then out=out+1 end
  end
  if engagements.defending() then seen.defending=true end
  for _,now in ipairs(DEEDS) do
    if seen[now] then return now,out end
  end
  local state=storage.fed_director
  if budget.phase(state,budget.rules(options),tick)~='build' then return 'resting',out end
  return budget.recon_parties(state)>0 and 'scouting' or 'quiet',out
end

-- The newest attacks and how they went (wave_log.recent): one that still runs fights, is on
-- its way or walks home. Of a split wave the half with the more pressing deed speaks.
function waves.attacks(limit,tick)
  return wave_log.recent(limit,function(id)
    local seen={}
    for _,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
      if wave.id==id or wave.half_of==id then
        local now=deed(wave,tick)
        seen[(now=='fight' or now=='home') and now or 'coming']=true
      end
    end
    return seen.fight and 'fight' or seen.coming and 'coming' or seen.home and 'home' or nil
  end)
end

function waves.status()
  local s=storage.fed_waves
  local status={commanded=0,holding=0,engaged=0,breaches=0,released={},cycle=cycle.status()}
  if not s then return status end
  for _,wave in pairs(s.records) do
    status.commanded=status.commanded+1
    if wave.phase=='holding' then status.holding=status.holding+1
    elseif wave.phase=='breach' then status.breaches=status.breaches+1
    elseif fights(wave,game.tick) then status.engaged=status.engaged+1 end
  end
  for reason,n in pairs(s.released) do status.released[reason]=n end
  status.other_groups=(s.others or 0)>=OTHERS and s.others or nil
  return status
end

-- Another wave of the base walks to a staging point within 16 tiles of
-- the wave's for its sector, where they would merge (5.2.14 merge).
local function coming(wave) return wave_meeting.fellow(wave,COMING,MERGE_NEAR)~=nil end

cycle.bind{register=wave_registry.register,start=wave_dispatch.start,waiting=wave_home.waiting,overfull=wave_meeting.overfull,host=wave_meeting.host,
  call=wave_meeting.call,stands=wave_meeting.stands,take=wave_registry.take,target_slots=budget.target_slots,hold_deadline=wave_dispatch.hold_deadline,
  slots_of=wave_registry.slots_of}
order.bind{slots_of=wave_registry.slots_of,coming=coming}
decisions.bind{awaits=wave_meeting.awaits}
wave_meeting.bind{pull_out=wave_groups.pull_out}
wave_dispatch.bind{pull_out=wave_groups.pull_out}
wave_home.bind{pull_out=wave_groups.pull_out}

return waves
