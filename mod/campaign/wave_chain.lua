-- Attack chains (spec 5.6): tanks draw fire, spitters and artillery fire
-- from behind them.
--
-- * The split. A wave that leaves with melee and ranged members becomes a
--   chain: its spitters and artillery (units.role ranged) move into a script
--   group made where the wave stands, the support group. Everything else,
--   runners included, stays in the wave's own group, the front, which keeps
--   every order of the wave and walks at its slowest member's pace. At most
--   one support group per wave and 64 chains; a wave above that goes whole.
-- * Exploding animals. Where at least 2 of the melee explode (compat.species) and others do not, the exploding ones are the
--   front alone, and the others go with the support group, which waits until the front has entered the first reach or hole, or
--   is 12 tiles before its target where neither is known: the blasts then open the wall and hit none of the others. Two are
--   enough for that (2.1.28). Once they are gone the rest splits anew into melee and ranged (wave_groups.settle).
-- * Arriving together. The way runs from where the wave leaves through its walks to the first thing it attacks, for a
--   breach push its way through the passage. The front enters the reach of a turret first. So the support group waits
--   30 tiles before the first reach of a turret the wave knows, or the hole of a push, until the front is so near to
--   it that it enters first, however much faster it walks. Where the first reach begins within 30 tiles of where they
--   leave, it stays there until the front has set out, in stops of 15 ticks. From then on, and at once where there is
--   no such place, nothing holds it back. One that is faster than the front walks no farther than that stands, until it
--   has entered the reach. Where that ground is blocked it takes none inside a known reach that begins farther on, but
--   looks up to 32 tiles back along the way. Nobody waits for a front that fights: the support group fights there.
-- * The head start. The front's faster pace would bring it to a far target alone. So as a wave is sent for the first
--   time the front waits in stops of at most 600 ticks, 2,400 in all, worked out from both paces and the way to 2 tiles
--   before the first reach or hole, else to the stand-off before the target. Where that reach begins within 30 tiles it
--   does not wait: it would stand in sight of the guns, and to a gun 12 tiles into whose reach they come the spitters
--   need hardly more time than it. A wave that leaves from where it met a line, or was sent before, waits only while it
--   has hit nothing and no turret it knows is within 30 tiles beyond its reach: what is sent on to a further target
--   stands among the player's buildings. A front in the reach of a turret it knows does not wait, and one that is hit
--   waits no longer (wave_dig). It does not run at what it only sees.
-- * One wave. The support group is no wave of its own: its units stay the
--   wave's tracked members, so its slots, losses, sightings of a dead
--   defense and the outcome are the wave's (wave_roster finds the wave of
--   either group).
-- * The same attack. Every 120 ticks the support group gets its order again. Once nothing holds it back it makes the
--   attack of the front itself, while that still walks there: on the turret of a focus step (5.2.14), else the first
--   attack the front has before it. It shoots from its own range, so it needs no place behind the front. As long as the
--   front is deaf on its walk (orders.marches) so is this attack: a gun beside the way would draw the group off.
-- * Following. Only while the front walks on to a further target, or hunts a player, the support group follows it: to
--   the point on the approach that lies the stand-off behind the front, the shortest range of the support group's
--   living members less 2 tiles, at most back at the start of the approach. While the front fights on such a walk
--   (attacking_target or attacking_distraction) it attacks the area there instead (radius the stand-off, by_enemy).
-- * Its own walk. Where the straight walk to its place would bring it nearer to the reach of a known turret than 8
--   tiles and its spread, or than the place itself lies, and nearer than the way of the wave does, its order is a leg
--   to the farthest corner of that way it can walk straight to, and the next one follows there: the engine would lead it
--   through the line by the shortest way, and alone it would draw the first shot. On its walks it is as deaf as its
--   front (wave_orders.walk_distraction).
-- * An order that changes nothing is not given again: the same attack, an
--   area within the 2 tiles of slack the stand-off leaves, a walk within its
--   own radius.
-- * Out of a fight. A group in a fight takes no order before that is over. So the support
--   group leaves one in a new group for the attack on what the front attacks now, and for any
--   order once it tears at walls (support.torn, the tick it last hit one on an order that is no
--   attack on one thing). At a wall of the way in (wave_dig) it helps, and shoots at the
--   turrets in its range first.
-- * Razing. Where the front takes one building after another the support group begins at the last of them (other_end).
-- * Completions (5.2.2): each gives the next order in the same event: the one
--   that is due now, or, when that is the order just done or
--   failed, a stop of 60 ticks, before a reach only until the front opens the way
--   (at least 15). A failed order is given again after the stop. The engine ends an attack on an area
--   after one round of blows: that is given again at once, but after 60 ticks when it was over within 15.
-- * Out of a place without room. A group that has not moved yet is made in the middle of another one, where
--   perhaps no body fits, and then all its orders may fail. So the first order that fails forms it
--   anew where its largest have room (make_room), as the front does (wave_groups.failed).
-- * The end. When the wave goes home the support group's units join the
--   front again, and the wave walks as one group. When the front dies the
--   support group becomes the wave's group and goes on with the wave's step
--   (waves). A wave dissolved in place unlinks both.
--   set_autonomous() is never used.
--
-- Shapes: wave.support={id=unique_id, group=, from=where the front last
-- left for an attack, step=the last order given (a wave_orders step with
-- aim=the point it was worked out for; nil once it failed), issued=its
-- command's type, given=the tick it was given, followed=the last follow step's tick, failed=the tick an
-- order last failed, or nil, passed=the last corner of the way it came to, moved=true from
-- the new group a failed order made until an order succeeds, or nil, apart=true behind exploding animals}. A step of the wave
-- with head=true is a stop
-- of the head start.
local turret_cover=require('field.turret_cover')
local route=require('field.route')
local roster=require('campaign.wave_roster')
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local units=require('campaign.brood_units')
local species=require('compat.species')
local breach=require('field.breach')
local crossing=require('field.line_crossing')
local deadlines=require('field.deadlines')
local exposure=require('field.walk_exposure')
local seen_turret=require('field.seen_turret')
local limits=require('field.command_limits')
local chain={limit=64,follow_ticks=120,slack=2,head_ticks=600,head_stops=4,lead_radius=1,gate=30,gate_ticks=15,set_out=1,
  back_step=4,back_steps=8,exploding=2,apart=12}

local SLACK,WALK_RADIUS,WAIT=chain.slack,orders.walk_radius,limits.spacing
local HEAD_TICKS,HEAD_STOPS,LEAD_RADIUS=chain.head_ticks,chain.head_stops,chain.lead_radius
local GATE,GATE_TICKS,SET_OUT=chain.gate,chain.gate_ticks,chain.set_out
local BACK_STEP,BACK_STEPS=chain.back_step,chain.back_steps

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function place(group) return {x=group.position.x,y=group.position.y} end

local function units_in(wave,group) return roster.among(wave,{group}) end

-- The way the front came, as its points (where a leg brings the group's centre, not past
-- it): from where the breach call found the wave along its way through the passage (else
-- through the breach), to its push
-- point when it pushes, or from its staging point along its corridor, or just its
-- staging point or the place it gathered at.
local function approach(wave)
  if wave.breach then
    local points={wave.breach.from}
    for _,step in ipairs(wave.steps) do
      if step.through then points[#points+1]=step.to or step.destination end
    end
    -- The way through the hole ends in it, that to a turret beside it before it.
    if #points==1 or not wave.breach.pushed then points[#points+1]=wave.breach.point end
    points[#points+1]=wave.breach.pushed and breach.struck(wave) or nil
    return points
  end
  local points={wave.staging or wave.origin}
  if wave.corridor then
    for i=2,#wave.corridor.path do points[i]=wave.corridor.path[i] end
  end
  return points
end

-- The point d tiles behind p: back to the start of the approach's stretch
-- nearest p and on along the approach, at most to its start.
local function behind(points,p,d)
  local stretch,nearest=1
  for i=1,#points-1 do
    local off=exposure.dist2(p,points[i],points[i+1])
    if not nearest or off<nearest then stretch,nearest=i,off end
  end
  for i=stretch,1,-1 do
    local q=points[i]
    local length=dist(p,q)
    if length>=d then return {x=p.x+(q.x-p.x)*d/length,y=p.y+(q.y-p.y)*d/length} end
    p,d=q,d-length
  end
  return {x=p.x,y=p.y}
end

-- The stand-off: the shortest range of the units that are ranged less 2, for melee behind exploding ones 12 tiles.
local function stand_off(list)
  local ranged={}
  for _,unit in ipairs(list) do
    if units.role(unit.name)=='ranged' then ranged[#ranged+1]=unit end
  end
  return ranged[1] and roster.shortest(ranged)-SLACK or chain.apart
end

-- The way to what the wave attacks first, as its points (where a leg brings the group's
-- centre, not past it), the ticks its orders still stop
-- on it, for a breach push the index of the hole among the points: the end of its way
-- through the passage, else the breach, and the index of the point its current walk leads to, nil
-- when it is on none. Nil when it has none or has made that attack.
local function way(wave)
  local pushed=wave.breach and wave.breach.pushed
  local points,stops,hole,leg={wave.support.from},0
  for i,step in ipairs(wave.steps) do
    for _,c in ipairs(step.commands or {step}) do
      local target=c.type=='attack' and seen_turret.find(c.target_id,c)
      local p=c.to or c.destination or (target and target.position)
      if c.type=='stop' then
        if i>=wave.step then stops=stops+c.ticks end
      elseif c.type=='go_to' then
        if not pushed then points[#points+1]=p
        elseif c.through then points[#points+1],hole=p,#points+1 end
        if i==wave.step and points[#points]==p and orders.walks(wave) then leg=leg or #points end
      elseif i<wave.step then return
      elseif p then
        if pushed and not hole then points[#points+1],hole=wave.breach.point,#points+1 end
        points[#points+1]=p
        return points,stops,hole,leg
      end
    end
  end
end

-- How far along the way the place nearest p lies, and its distance from p.
local function locate(points,p)
  local walked,best,off=0
  for i=1,#points-1 do
    local a,b=points[i],points[i+1]
    local dx,dy,length=b.x-a.x,b.y-a.y,dist(a,b)
    local t=length>0 and math.max(0,math.min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/length^2)) or 0
    local d=dist(p,{x=a.x+t*dx,y=a.y+t*dy})
    if not off or d<off then best,off=walked+t*length,d end
    walked=walked+length
  end
  return best,off
end

-- The point the given length along the way, at least its start.
local function point_at(points,length)
  length=math.max(length,0)
  for i=1,#points-1 do
    local a,b=points[i],points[i+1]
    local stretch=dist(a,b)
    if length<stretch then return {x=a.x+(b.x-a.x)*length/stretch,y=a.y+(b.y-a.y)*length/stretch} end
    length=length-stretch
  end
  return {x=points[#points].x,y=points[#points].y}
end

-- How far along the way each seen turret's reach begins, and the hole a push
-- goes through: there the front goes first. Those behind exploding animals wait before what they attack where neither is known.
local function entries(wave,points,hole)
  local list={hole and deadlines.length({table.unpack(points,1,hole)}) or nil}
  for _,t in ipairs(order.seen(storage.fed_combat,wave)) do list[#list+1]=exposure.entry(t,points) end
  if wave.support.apart and not list[1] then list[1]=math.max(0,deadlines.length(points)-chain.apart) end
  return list
end

-- Where the support group waits for the front while that is on its way to its first target: 30 tiles before the
-- first reach, or the hole of a push, until the front is so near to it that it enters first, however much faster it
-- walks. The way's points and the length along it; and the ticks until the support group sets out. Where the first
-- reach begins nearer than that, it stays where it is until the front has gone a tile (stays). Nil when nothing
-- holds the support group back. The front is looked for up to the end of its current walk only: one that left its way
-- may stand nearest to a stretch it has not begun, and its spitters would go there alone. A support group that is the
-- faster one walks no farther than the front stands until that has entered the reach. Those behind exploding animals wait
-- until these have entered it.
local function gate(wave,ranged)
  local points,_,hole,leg=way(wave)
  if not points then return end
  local front,apart=wave.group,wave.support.apart
  local walked=locate({table.unpack(points,1,leg or #points)},front.position)
  local pace,own=deadlines.pace(front.members),deadlines.pace(ranged)
  local ahead,limit=(own>pace or apart) and 0 or (GATE-SLACK)*pace/own
  -- One that attacks its target without a step, as a wall before it, has set out as well.
  local out=walked>=SET_OUT or wave.focus and front.state==defines.group_state.attacking_target
  for _,entry in ipairs(entries(wave,points,hole)) do
    local waits
    if apart then waits=walked<entry else waits=own<=pace and not out end
    if waits and entry<=GATE then return {stays=true},0 end
    if entry-ahead>walked and (own>pace or entry>GATE) then limit=math.min(limit or math.huge,entry) end
  end
  if not limit then return end
  local length=limit-GATE
  if own>pace then length=apart and math.min(walked,length) or walked end
  return {points=points,length=length},(limit-ahead-walked)/pace
end

-- What the support group razes while the front razes its focus (orders.left_standing): the building it is at, else
-- the last of the plan that stands and that no seen turret covers. The front begins at the other end, and what it is
-- at falls before the spitters are there: a group whose target is gone goes at what stands beside it, a wall as a rule.
local function other_end(wave)
  local running,seen,last=wave.support.step
  for i=#wave.steps,wave.step+1,-1 do
    local step=wave.steps[i]
    if step.raze and seen_turret.find(step.target_id,step) then
      if running and running.target_id==step.target_id then return step end
      seen=seen or order.seen(storage.fed_combat,wave)
      last=last or not turret_cover.in_reach(seen,step.position) and step or nil
    end
  end
  return last or wave.focus
end

-- What the front attacks now, or first once it has done its walk: the support group makes the same attack, deaf as
-- long as its front is: else what stands beside the way would draw it off. Nil on a walk to a further target, on which
-- it follows the front, and for the hunt of a player.
local function attack_of(wave)
  local focus=wave.focus
  if focus then
    local at=focus.raze and other_end(wave) or focus
    local attack={type='attack',target_id=at.target_id or at.id,name=at.name,position=at.position,surface=at.surface,
      distraction=focus.distraction or 'none',dig=focus.dig}
    return not orders.gone(attack) and attack or nil
  end
  if not orders.strikes(wave.steps[wave.step]) and not way(wave) then return end
  local deaf=orders.marches(wave) and 'none'
  for i=wave.step,#wave.steps do
    for _,c in ipairs(wave.steps[i].commands or {wave.steps[i]}) do
      if c.hunt then return end
      if c.type=='attack' and not orders.gone(c) then
        return {type='attack',target_id=c.target_id,name=c.name,position=c.position,surface=c.surface,
          distraction=deaf or c.distraction}
      elseif c.type=='attack_area' then
        return {type='attack_area',destination=c.destination,aim=c.destination,radius=c.radius,
          distraction=deaf or 'by_enemy'}
      end
    end
  end
end

-- Ground near the point that the unit can stand on.
local function ground(name,p) return game.surfaces.nauvis.find_non_colliding_position(name,p,WALK_RADIUS,1) end

-- Ground for the support group ahead on the way, outside every seen reach that
-- begins beyond its place or beside the way: near its place there, else farther back along the
-- way in 4-tile steps, at most 32 tiles and to its start; nil when all of it
-- is blocked.
local function ground_ahead(wave,name,ahead)
  local closed={}
  for _,t in ipairs(order.seen(storage.fed_combat,wave)) do
    local entry=exposure.entry(t,ahead.points)
    if not entry or entry>ahead.length then closed[#closed+1]=t end
  end
  local function open(q)
    for _,t in ipairs(closed) do
      if dist(q,t.position)<t.reach and turret_cover.aims(t,q) then return false end
    end
    return true
  end
  for i=0,BACK_STEPS do
    local length=ahead.length-i*BACK_STEP
    local q=ground(name,point_at(ahead.points,length))
    if q and open(q) then return q end
    if length<=0 then return end
  end
end

-- How near the walk along the path comes to the ground the turret fires on, math.huge when it never comes
-- before it.
local function off_walk(t,path,margin)
  local least=math.huge
  for i=1,#path-1 do
    local d=exposure.aimed2(t,path[i],path[i+1],margin)
    if d then least=math.min(least,math.sqrt(d)-t.reach) end
  end
  return least
end

-- The corner of the wave's way that the support group walks to first on its way to the
-- place: the farthest before it to which the straight walk is free of every seen turret: it comes no nearer
-- to its reach than 8 tiles and the spread of the group, or than the place it leads to less the slack, unless
-- the way over the corners comes as near, and leaves them in no
-- reach longer than that way does. Nil when that is so for
-- the place itself.
local function corner_before(wave,ranged,to)
  local points=way(wave)
  if not points then return end
  local support,list,length=wave.support,{},0
  local from=place(support.group)
  local walked,goal=locate(points,from),locate(points,to)
  for i=2,#points-1 do
    length=length+dist(points[i-1],points[i])
    if support.passed and dist(points[i],support.passed)==0 then list={}
    elseif length>walked+WALK_RADIUS and length<goal then list[#list+1]=points[i] end
  end
  if not list[1] then return end
  list[#list+1]=to
  local seen,margin=order.seen(storage.fed_combat,wave),roster.spread_of(#ranged)+route.edge
  local function free(n)
    local over={from}
    for i=1,n do over[i+1]=list[i] end
    local straight={from,list[n]}
    for _,t in ipairs(turret_cover.near_walk(seen,straight,margin)) do
      local off=off_walk(t,straight,margin)
      if off<turret_cover.off(t,list[n])-SLACK and off<off_walk(t,over,margin) then return false end
      -- One that fires at the end of the way does not open the walk through its reach.
      if exposure.within(t,straight)>exposure.within(t,over)+SLACK then return false end
    end
    return true
  end
  for n=#list,1,-1 do
    if free(n) then return n<#list and list[n] or nil end
  end
end

-- The order for the support group as the front stands now; nil when either group
-- is gone: the wait for the front at its place before a reach or where it stands,
-- the attack of the front, or the walk behind it. The point is ground the wave's
-- largest unit can stand on, else the front's own position. Also returns the ticks
-- until the front opens the way on, when the support group waits for it. A front
-- that fights is not waited for: the support group fights where that does. So it does, or walks behind its front, once the
-- front's attack on an area brought it no hit (support.missed, the step of that attack): what is left there it cannot
-- reach, while the front may bite its way from one building to the next elsewhere for minutes.
local function follow_up(wave,ranged)
  local front=wave.group
  local ahead,opens=gate(wave,ranged)
  local missed=wave.support.missed
  local attack=not ahead and not (missed and missed==wave.steps[wave.step]) and attack_of(wave)
  if attack then return attack end
  local d,fights=stand_off(ranged),roster.fights(front)
  if fights then ahead=nil
  elseif ahead and ahead.stays then return {type='stop',ticks=GATE_TICKS,distraction='by_damage'},opens end
  local name,p,q=roster.largest(wave)
  if ahead then p,q=point_at(ahead.points,ahead.length),ground_ahead(wave,name,ahead)
  else
    p=behind(approach(wave),front.position,d)
    q=ground(name,p)
  end
  q=q or front.position
  local destination={x=q.x,y=q.y}
  if fights then return {type='attack_area',destination=destination,aim=p,radius=d,distraction='by_enemy'} end
  return {type='go_to',destination=destination,aim=p,radius=ahead and LEAD_RADIUS or WALK_RADIUS,
    distraction=orders.walk_distraction(wave)},opens
end

-- The same order, or first the leg to the corner of the way before it.
local function following(wave)
  local support=wave.support
  local ranged=units_in(wave,support.group)
  if #ranged==0 or #units_in(wave,wave.group)==0 then return end
  local step,opens=follow_up(wave,ranged)
  if step.type=='stop' then return step,opens end
  local corner=corner_before(wave,ranged,step.destination or step.position)
  if not corner then return step,opens end
  local leg=orders.leg({group=support.group,members=wave.members},corner,orders.walk_distraction(wave))
  leg.aim=leg.to
  return leg
end

-- True when the second step would change nothing about the first.
local function same(a,b)
  if not a or a.type~=b.type or a.target_id~=b.target_id or a.radius~=b.radius or a.distraction~=b.distraction then return false end
  return not a.aim or dist(a.aim,b.aim)<=(a.type=='go_to' and a.radius or SLACK)
end

-- The wave's units change to its other group and stay tracked, whenever the
-- engine reports the change: the caller counts the wave again.
local function transfer(wave,list,group)
  for _,unit in ipairs(list) do
    group.add_member(unit)
    wave.members[unit.unit_number]=unit
  end
end

-- The support group's units go on in a new group (as in wave_groups.pull_out), made at the place
-- or where the old one stands. There perhaps no unit has room again, so make_room may help once more.
local function pull_out(s,wave,at)
  local support=wave.support
  local old,id=support.group,support.id
  local list=units_in(wave,old)
  support.group=game.surfaces.nauvis.create_unit_group{position=at or old.position,force=old.force}
  support.id,support.moved=support.group.unique_id,nil
  s.groups[support.id]=wave.id
  transfer(wave,list,support.group)
  s.groups[id]=nil
  if old.valid then old.destroy() end
end

-- An order of the support group failed: it goes on in a new group where its largest have room. Once
-- until an order succeeds or the group leaves a fight: where that did not help, another group would not
-- either, and a group whose orders all fail must not make one after another as long as the front lives.
-- True when it did.
local function make_room(s,wave)
  local support=wave.support
  if support.moved then return false end
  local at=roster.room(units_in(wave,support.group))
  if not at then return false end
  pull_out(s,wave,at)
  support.moved=true
  return true
end

-- Gives the support group the step, where it must out of the fight it is in.
local function give(s,wave,step)
  local support=wave.support
  local moved=roster.fights(support.group) and (support.torn~=nil or step.type=='attack')
  if moved then pull_out(s,wave) end
  support.step,support.torn,support.given=step,nil,game.tick
  orders.issue(support,step)
  if moved then support.group.start_moving() end
end

-- A dispatched wave's ranged members, and the melee that has to keep away from exploding ones, become its support group,
-- which starts with its first order. from: where the way began of which the wave has walked a part, else it begins here.
-- Returns wave.support, or nil when the wave does not split.
function chain.split(s,wave,tick,from)
  if wave.support then return end
  local behind,melee,exploding={},{},0
  for _,unit in ipairs(roster.units(wave)) do
    if units.role(unit.name)=='ranged' then behind[#behind+1]=unit
    elseif species.explodes(unit.name) then exploding=exploding+1
    else melee[#melee+1]=unit end
  end
  local apart=exploding>=chain.exploding and #melee>0 or nil
  if apart then
    for _,unit in ipairs(melee) do behind[#behind+1]=unit end
  elseif #melee+exploding==0 then return end
  if #behind==0 then return end
  local chains=0
  for _,other in pairs(s.records) do
    if other.support then chains=chains+1 end
  end
  if chains>=chain.limit then return end
  local group=game.surfaces.nauvis.create_unit_group{position=wave.group.position,force=wave.group.force}
  wave.support={id=group.unique_id,group=group,apart=apart,from=from or place(wave.group),
    track=not wave.inside and wave.track and crossing.copy(wave.track) or nil}
  s.groups[wave.support.id]=wave.id
  transfer(wave,behind,group)
  chain.follow(s,wave,tick)
  group.start_moving()
  return wave.support
end

-- The front's head start stops, before the wave's current step: what the support group needs longer than the front to
-- 2 tiles before the first reach or hole that the front enters, else to its stand-off before the first target, less
-- what the front waits anyway. None where that reach or hole begins within 30 tiles, for there the support group stays
-- until the front sets out (gate).
local function head_start(wave)
  local ranged=units_in(wave,wave.support.group)
  local points,stops,hole=way(wave)
  if not points or #ranged==0 then return end
  if turret_cover.in_reach(order.seen(storage.fed_combat,wave),wave.group.position) then return end
  local fast,slow=deadlines.pace(wave.group.members),deadlines.pace(ranged)
  local walked,off=locate(points,wave.support.group.position)
  local length,first=deadlines.length(points),nil
  for _,entry in ipairs(entries(wave,points,hole)) do first=math.min(first or math.huge,entry) end
  if first and first<=GATE then return end
  local ticks=((first and first-SLACK or length-stand_off(ranged))-walked+off)/slow-(first or length)/fast
  ticks=math.min(math.ceil(ticks-stops),HEAD_TICKS*HEAD_STOPS)
  while ticks>0 do
    table.insert(wave.steps,wave.step,{type='stop',ticks=math.min(ticks,HEAD_TICKS),distraction='by_damage',head=true})
    ticks=ticks-HEAD_TICKS
  end
end

-- The wave goes another way from where it stands: its support group follows on that.
function chain.turn(s,wave,tick)
  wave.support.from,wave.support.passed=place(wave.group),nil
  chain.follow(s,wave,tick)
end

-- The wave stands within 30 tiles beyond the reach of a turret it knows.
function chain.before_guns(wave)
  for _,t in ipairs(order.seen(storage.fed_combat,wave)) do
    if turret_cover.off(t,wave.group.position)<GATE then return true end
  end
  return false
end

-- Whether a wave that was sent before, on a march, may still wait for its support group: it has hit nothing yet, and
-- stands before no turret. One that goes on to another target stands among the player's buildings.
local function waits_for(wave) return not (wave.struck or chain.before_guns(wave)) end

-- The wave leaves for an attack on its current step, the first time it is sent or a later one: as a chain when it
-- can, and a chain with its head start, a later time only where it is safe (waits_for). True when it split.
function chain.depart(s,wave,tick,first)
  local formed=chain.split(s,wave,tick)
  if not wave.support then return false end
  if not formed then chain.turn(s,wave,tick) end
  if first or waits_for(wave) then head_start(wave) end
  return formed~=nil
end

-- The front no longer waits for a support group: the stops of its head start
-- that are left are skipped. True when one was.
function chain.skip_head(wave)
  local first=wave.step
  while wave.steps[wave.step] and wave.steps[wave.step].head do wave.step=wave.step+1 end
  return wave.step>first
end

-- A follow step: the support group gets the order that follows the front
-- now, unless it runs that order or waits after a failure.
function chain.follow(s,wave,tick)
  local support=wave.support
  support.followed=tick
  if support.failed and tick-support.failed<WAIT then return end
  local step=following(wave)
  if not step then return end
  local command=support.group.command
  if command and command.type==support.issued and same(support.step,step) then return end
  give(s,wave,step)
end

-- The support group's order completed. As for a wave, a group that already
-- holds a command of the type last given reports an order the Director
-- replaced, and a command of another type was given by the engine: the
-- support group gets its order back. False when the event is not its own.
function chain.completed(s,wave,event)
  local support=wave.support
  if not support.group.valid then return false end
  local current=support.group.command
  if current and current.type==support.issued then return false end
  local done=support.step
  if done and done.to and not current and event.result==defines.behavior_result.success then support.passed=done.to end
  local failed=event.result~=defines.behavior_result.success
  if done and not (failed or current) then
    support.moved=nil
    if done.type=='attack_area' and math.max(support.shot or 0,support.struck or 0)<(support.given or 0) then support.missed=wave.steps[wave.step] end
  end
  local moved=failed and not current and done and not orders.gone(done) and make_room(s,wave)
  local tick,step,opens=event.tick,following(wave)
  -- An attack on an area is over after one round of blows, whatever still stands there; one that was over at once
  -- found nothing.
  local again=not failed and orders.strikes(step) and tick-(support.given or 0)>=GATE_TICKS
  if step and (current or again or not same(support.step,step)) then give(s,wave,step)
  else
    if failed then support.step,support.failed=nil,tick end
    local ticks=opens and math.max(GATE_TICKS,math.min(WAIT,math.ceil(opens))) or WAIT
    orders.issue(support,{type='stop',ticks=ticks,distraction=step and not orders.strikes(step) and 'by_damage' or 'by_enemy'})
  end
  if moved then support.group.start_moving() end
  return true
end

-- The chain ends: the support group's units join the front again, also when the
-- engine deleted their group, or with the reason dissolved go free, and the
-- support group is unlinked.
function chain.finish(s,wave,reason)
  local support=wave.support
  if not support then return end
  if reason~='dissolved' then
    transfer(wave,support.group.valid and units_in(wave,support.group) or roster.free(wave),wave.group)
  end
  wave.support,s.groups[support.id]=nil,nil
  if support.group.valid then support.group.destroy() end
end

-- Each check of the wave: a support group without members ends the chain, and what
-- the engine left of it joins the front.
-- When the front is gone, the support group becomes the wave's group under
-- the same record. Returns what wave.support was then: the caller gives the wave its order.
function chain.settle(s,wave)
  local support,front=wave.support,wave.group
  if #units_in(wave,support.group)==0 then
    return chain.finish(s,wave,'rejoin')
  end
  if #units_in(wave,front)>0 then return end
  wave.group,wave.support=support.group,nil
  wave.registration=script.register_on_object_destroyed(support.group)
  s.registrations[wave.registration]=wave.id
  if front.valid then front.destroy() end
  return support
end

return chain
