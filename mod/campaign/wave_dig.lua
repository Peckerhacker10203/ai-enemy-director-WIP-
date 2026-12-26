-- How a wave gets through a closed line.
--
-- * It never stands before one. The engine looks for the way to a target behind a line for
--   every unit, and until it is found the units neither move nor strike back (field/dig). So a
--   wave that was sent, or walks home, and whose front neither moved nor hit anything for 60
--   ticks looks for the way in itself and tears down what is in it, one thing after another and all of
--   it at the same one. Then its order goes on.
-- * It never stands under fire. Hits draw the units off their walk to a turret behind a line, and
--   they stand before that though the way of their order is open. So a wave that was sent goes
--   at the turret that has it in its reach, and then on (wave_orders.against), also while it still bites at the wall
--   beside an open way: its order would only be the same again. One on its march leaves its way there for good
--   (wave_march.break_in). One on its walk to a
--   staging point that stands in such a reach, or before a line, leaves for its target from there
--   (wave_dispatch.strike), and so does one on a trail march in a reach, for what it has found.
-- * It never waits for nothing. An attack whose way is open, and that still does not come on for 300 ticks, or 1,200 toward
--   a far goal, while nobody fires, is over (lapsed): the wave takes its next one.
-- * It breaks in at one place. In an attack on an area every unit tears at another thing, and a
--   group that does takes no new order (wave_groups.pull_out). So a wave whose front hits a wall, or a
--   building that is not what it came for, in such an attack leaves it: it goes in the same way, and attacks
--   what stands at its goal one by one (wave_orders.instead). A front that waits for its support
--   group waits no more, there or once it is hit. So does one that razes a building and hits only others instead (wave_watch).
--   Where the way is open only a wall counts: other buildings beside it are the factory the wave has come for, and
--   in one attack on an area it razes far more of that than building by building.
-- * It never stands wedged. A unit caught between two trees stays there under every order that leads on the same way (2.1.28: a
--   lone spitter 4,000 ticks through four attacks, two of them in new groups), and gets free on a walk another way. So a
--   front all of whose units the engine calls stuck, and that did nothing for 600 ticks, steps back 16 tiles and then goes
--   on. That does not free each of them: the second time at one place, or the third in all, it goes home.
-- * Headway decides, not hits. An order gets on while what it attacks falls to a new lowest health, the
--   nearest of the front comes a tile nearer to it, or fewer trees and rocks stand between. No event tells
--   of a hit on a tree, so a front that eats its way through a wood hits nothing.
-- * It tries twice. Where its front stands without headway for 200 ticks, or nothing gets weaker for
--   1,200 (wave_watch), it looks for a way in that keeps 8 tiles from there. When that
--   fails as well, or there is none, it is barred: it attacks the area of its target,
--   where the engine finds what it can, and what it gives up then counts toward its way home: at once where it only
--   stands under fire (wave_watch). The clocks of
--   its fight run on over the whole way in, and while it turns from the area to a building it sees and back. Once it has razed something behind the line it may try again.
--   What failed belongs to its goal: a wave that goes on to another, more than 16 tiles away, tries twice there
--   too, but not at the places that failed.
-- * The way in is part of its plan: no breach calls the wave away from it, while the
--   first wall that falls calls the others.
--
-- wave.stands={x, y, tick, some={{unit=, x=, y=}}} is where the front, and under fire up to 9 of its members, were when
-- it last went on, and when, wave.struck the tick its front last hit something, wave.shot the same for its spitters and
-- artillery, which shoot over the line while the others stand, wave.torn the tick it last hit a wall on
-- an order that is no attack on one thing, or beside what it attacks, or another building in the way,
-- wave.torn_wall the same for walls alone, and wave.dug the tick it
-- last looked for a way in, nil once it goes on to another target. One search runs in a slot, whatever the number of waves, for the one whose last
-- look is the oldest: storage.fed_waves.dug is its tick. wave.met is the tick its order changed where it stood: it
-- looks as soon as it can. wave.gain={ordered=the order it is about, tick=its last headway, looked=, health=,
-- off=how far its nearest unit stood, area=the ground between, wood=the trees and rocks there}, each at its lowest.
-- wave.behind={x, y, tick, helped=} is where the front was first seen left behind by its group, and whether it got a new one there.
-- wave.wedged={x, y, times} is where it last stepped back, and how often it did on its way out or home. A step with back is
-- such a step.
-- wave.breakin={goal=, shut={place}, failed=the ways that failed, open={[turret]=how often the way to it was
-- open or none and it stood under its fire all the same}, 0 for no turret, barred=true}.
local dig=require('field.dig')
local contacts=require('field.contact_map')
local deadlines=require('field.deadlines')
local turret_cover=require('field.turret_cover')
local work=require('campaign.work_phases')
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local roster=require('campaign.wave_roster')
local wave_log=require('campaign.wave_log')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_dispatch=require('campaign.wave_dispatch')
local wave_completion=require('campaign.wave_completion')
local chain=require('campaign.wave_chain')
local wave_groups=require('campaign.wave_groups')
local wave_march=require('campaign.wave_march')
local ordered=require('field.ordered')
local seen_turret=require('field.seen_turret')
local woods=require('field.woods')
local wave_dig={stand_ticks=wave_march.stand_ticks,again_ticks=300,idle_ticks=200,near=28,ways=2,apart=8,beside=8,told_by=9,behind=4,far_ticks=1200,left_ticks=1800,wedged_ticks=600,back=16}

local STAND,AGAIN,IDLE=wave_dig.stand_ticks,wave_dig.again_ticks,wave_dig.idle_ticks
local NEAR,WAYS,APART,BESIDE=wave_dig.near,wave_dig.ways,wave_dig.apart,wave_dig.beside
local TOLD_BY,LULL,BEHIND=wave_dig.told_by,wave_steps.lull_ticks,wave_dig.behind
local FAR_TICKS,LEFT_TICKS=wave_dig.far_ticks,wave_dig.left_ticks
local WEDGED,BACK=wave_dig.wedged_ticks,wave_dig.back
local SENT,SAME=wave_registry.sent_phases,orders.attack_radius
-- The phases in which a wave is on a way.
local WALKS={staging=true,dispatched=true,breach=true,home=true}

-- The tick the front hit something last. What its spitters hit counts where nobody else is left.
local function last_hit(wave)
  return math.max(wave.struck or 0,orders.all_ranged(wave.group) and wave.shot or 0)
end

-- Up to 9 members of the front, spread over its list, and where they are.
local function some_of(wave)
  local members,list=wave.group.members,{}
  for i=1,#members,math.max(1,math.ceil(#members/TOLD_BY)) do
    local p=members[i].position
    list[#list+1]={unit=members[i],x=p.x,y=p.y}
  end
  return list
end

-- The unit still walks with the front: not in the support group, another half or no group at all.
local function in_front(wave,unit)
  local group=unit.valid and unit.commandable.parent_group
  return group and group.valid and group.unique_id==wave.group.unique_id
end

-- The front went on: its centre moved a tile, and so did half of the members noted then, under fire, that are still
-- in it. A few that walk or die draw the centre along while the others stand.
local function went_on(wave,last)
  local p=wave.group.position
  if (p.x-last.x)^2+(p.y-last.y)^2<1 then return false end
  local gone,there=0,0
  for _,noted in ipairs(last.some or {}) do
    if in_front(wave,noted.unit) then
      local q=noted.unit.position
      if (q.x-noted.x)^2+(q.y-noted.y)^2>=1 then gone=gone+1 else there=there+1 end
    end
  end
  return gone>=there
end

-- The front neither moved nor hit anything for 60 ticks of its order, or stood here before it got that.
local function stands(wave,tick)
  local p,last=wave.group.position,wave.stands
  local fire=wave.hurt~=nil and tick-wave.hurt<=LULL
  if not last or went_on(wave,last) then
    last={x=p.x,y=p.y,tick=tick,some=fire and some_of(wave) or nil}
    wave.stands=last
  end
  if wave.met and tick-wave.met<AGAIN then return true end
  return tick-math.max(last.tick,wave.ordered or 0)>=STAND and tick-last_hit(wave)>=STAND
end

-- The member of the front that stands nearest the place, and how far that is squared. Nearest the centre it stands
-- for the front: the centre itself may lie in a wall or behind it.
local function nearest_to(wave,p)
  local best,nearest
  for _,unit in ipairs(roster.among(wave,{wave.group})) do
    local d=(unit.position.x-p.x)^2+(unit.position.y-p.y)^2
    if not best or d<nearest then best,nearest=unit,d end
  end
  return best,nearest
end

-- The goal, or the place 28 tiles on the way there: the search is a small one.
function wave_dig.ahead(from,goal)
  local d=math.sqrt((goal.x-from.x)^2+(goal.y-from.y)^2)
  if d<=NEAR then return goal end
  return {x=from.x+(goal.x-from.x)*NEAR/d,y=from.y+(goal.y-from.y)*NEAR/d}
end

-- The seen turret nearest the unit that has it in its reach, first one that the wave has not given up; second
-- whether it has. Nil where none reaches it.
local function shooter(wave,unit)
  local best,nearest,out
  for _,t in ipairs(order.seen(storage.fed_combat,wave)) do
    local d=(t.position.x-unit.position.x)^2+(t.position.y-unit.position.y)^2
    if turret_cover.fires_at(t,unit.position) then
      local given=orders.gave_up(wave,t)
      if not best or out and not given or out==given and (d<nearest or d==nearest and t.id<best.id) then best,nearest,out=t,d,given end
    end
  end
  return best,out
end

-- The tick of the last headway of the wave's current order, nil before the first: what it attacks fell to a new
-- lowest health, the nearest of the front came a tile nearer, or a tree or rock went that stood between or
-- up to 8 tiles beside. It looks every 60 ticks, the first time only to take the measures.
local function headway(wave,step,tick)
  local goal,gain=orders.goal(step),wave.gain
  if not gain or gain.ordered~=wave.ordered then
    gain={ordered=wave.ordered}
    wave.gain=gain
  end
  if not goal or gain.looked and tick-gain.looked<STAND then return gain.tick end
  gain.looked=tick
  local _,nearest=nearest_to(wave,goal)
  if not nearest then return gain.tick end
  if not gain.area then
    local p=wave.group.position
    local q=wave_dig.ahead(p,goal)
    gain.area={{math.min(p.x,q.x)-BESIDE,math.min(p.y,q.y)-BESIDE},{math.max(p.x,q.x)+BESIDE,math.max(p.y,q.y)+BESIDE}}
  end
  -- True when the measure fell by that much.
  local function fell(what,value,by)
    local least=gain[what]
    if not value or least and value>least-by then return false end
    gain[what]=value
    return least~=nil
  end
  local e=step.type=='attack' and seen_turret.find(step.target_id,step)
  local weaker,nearer=fell('health',e and e.health,.01),fell('off',math.sqrt(nearest),1)
  local cleared=fell('wood',game.surfaces.nauvis.count_entities_filtered(woods.among(gain.area)),1)
  if weaker or nearer or cleared then
    gain.tick=tick
    -- The clocks of its fight (wave_watch) see hits alone.
    local siege=wave.siege
    if siege then siege.from,siege.beyond=tick,cleared and math.min(tick,siege.beyond+STAND) or siege.beyond end
  end
  return gain.tick
end

-- What tears down the way in from the unit toward the place (field/dig), a building at the price of the
-- walk the front could make meanwhile. What stands near a way that failed is out.
local function way_in(wave,unit,goal,wide)
  local felling,pace=order.felling(roster.units(wave)),deadlines.pace(wave.group.members)
  local function price(proto,quality)
    local ticks=felling(proto,quality)
    return ticks and ticks*pace
  end
  return dig.way(unit.surface,unit.position,wave_dig.ahead(unit.position,goal),{layers=unit.prototype.collision_mask.layers,
    forces=contacts.hostile_forces(unit),price=price,wide=wide,shut=wave.breakin and wave.breakin.shut,apart=APART})
end

-- What failed at the wave's goal, the place its steps end at, nil when nothing did.
local function failures(wave)
  local b,last=wave.breakin,wave.steps[#wave.steps]
  local goal=last and orders.goal(last)
  if b and b.goal and goal and (goal.x-b.goal.x)^2+(goal.y-b.goal.y)^2>SAME^2 then return nil,goal end
  return b,goal
end

local function record(wave)
  local b,goal=failures(wave)
  if not b then
    b={goal=goal and {x=goal.x,y=goal.y},shut=wave.breakin and wave.breakin.shut or {},failed=0,open={}}
    wave.breakin=b
  end
  return b
end

-- The wave tries no other way in to its goal (the support report tells of it).
local function bar(wave,tick)
  local b=record(wave)
  if b.barred then return end
  b.barred=true
  wave_log.event(wave,'barred',wave.group.position,nil,tick)
end

-- True for a wave that found no way in to its goal.
function wave_dig.barred(wave)
  local b=failures(wave)
  return b~=nil and b.barred==true
end

-- A wave that found no way in stood for 200 ticks of its attack on the area under fire and hit nothing: the engine
-- finds no way for its units either.
function wave_dig.trapped(wave,tick)
  local last=wave.stands
  return last~=nil and wave_dig.barred(wave) and wave.hurt~=nil and tick-wave.hurt<=LULL
    and tick-math.max(last.tick,wave.ordered or 0,last_hit(wave))>=IDLE
end

-- The steps take the place of the current one, and the wave gets the first of them out of its fight.
local function go_on(wave,steps,tick)
  table.remove(wave.steps,wave.step)
  for i,step in ipairs(steps) do table.insert(wave.steps,wave.step+i-1,step) end
  wave_groups.pull_out(wave,function() wave_steps.advance(wave,tick) end)
end

-- The wave found no way in: no attack on one thing, before which it would stand, but the area of
-- its target; a walk is left out.
local function barred(wave,tick)
  local step=wave.steps[wave.step]
  bar(wave,tick)
  if step.type=='go_to' and wave.steps[wave.step+1] then return go_on(wave,{},tick) end
  go_on(wave,{orders.around(step)},tick)
end

-- The way in failed at its current step: what is left of it goes, and the wave looks for another
-- in the next slot, or is barred. With done it is, and the caller gives it its next order.
function wave_dig.fail(wave,tick,done)
  local step=wave.steps[wave.step]
  local b=record(wave)
  b.failed,b.shut[#b.shut+1]=b.failed+1,{x=step.position.x,y=step.position.y}
  wave_log.event(wave,'gave_up',wave.group.position,nil,tick)
  repeat
    table.remove(wave.steps,wave.step)
    step=wave.steps[wave.step]
  until not (step and step.dig)
  if done or b.failed>=WAYS then bar(wave,tick) end
  if done then return end
  if b.barred and step and SENT[wave.phase] then return barred(wave,tick) end
  -- The next way gets its own 1,200 ticks, but not its own 3,600 at walls.
  if wave.siege then wave.siege.from=tick end
  if not b.barred then wave.dug,wave.met=nil,tick end
  wave_groups.pull_out(wave,function() wave_steps.advance(wave,tick) end)
end

-- True for a tick that lies in the wave's current order.
local function since(tick,wave) return tick~=nil and tick>=(wave.ordered or 0) end

-- The way of the wave leads through a hole its base knows, and it is not in yet.
local function through_hole(wave,step)
  return not wave.inside and (step.through or wave.way~=nil or wave.breach~=nil)
end

-- What the wave does in the place of its step: the way in, then what it came for;
-- where the way is open and it stands in the reach of a turret it has not given up, the attack on that, to which it
-- looks for the way in the next slot, and its step again. False where it is barred, nil where the step stands. Second
-- the way, also where that is open and nothing holds the wave.
-- gained is the tick of its last headway. A wave that hits buildings beside an open way, and does not stand,
-- keeps its step. One that tore at a wall beside it gets its order again, unless it is under fire: each hit turns the
-- units from their walk to the turret behind the wall, however often the order is given. On its way through a hole it
-- lets no such turret draw it away. A wave on its march turns on no single turret: where it stands under fire it
-- breaks in, and as long as it only bites on its way it walks on (wave_march).
local function instead(wave,step,unit,still,gained,tick)
  local goal=orders.goal(step)
  -- An attack of an older save does not say where.
  if not goal then return end
  local rest=orders.instead(storage.fed_combat,wave,step)
  local way=way_in(wave,unit,goal,not (rest[1] and rest[1].type=='attack'))
  local turret,given=shooter(wave,unit)
  local fire,wall=wave.hurt~=nil and tick-wave.hurt<=LULL,since(wave.torn_wall,wave)
  if orders.marches(wave) and not (way and way[1]) then
    if still and turret then return wave_march.break_in(wave,tick) end
    if fire and not still then return end
  end
  local held=(still or wall and fire) and turret and not given and turret.id~=step.target_id and not through_hole(wave,step)
  if way and (way[1] or wall and not held) then
    local steps=orders.through(way,rest[1] or step)
    for _,after in ipairs(rest) do steps[#steps+1]=after end
    return steps,way
  end
  if way and not (held or turret and still) then return nil,way end
  local steps=turret and not given and turret.id~=step.target_id and orders.against(wave,turret) or {}
  if steps[1] then
    steps[2],wave.met,wave.dug=step,tick,nil
    return steps,{}
  end
  -- Nothing else to turn on: the engine may still find the way, or clear it, but not for ever.
  wave.dug=tick-AGAIN+IDLE
  if gained and tick-gained<IDLE then return end
  local b,id=record(wave),turret and turret.id or 0
  b.open[id]=(b.open[id] or 0)+1
  if not way and (turret or b.failed>0) or b.open[id]>=WAYS then return false end
end

-- For so many ticks the front neither moved nor hit anything on its order, nor got on in another way.
local function idles(wave,gained,tick)
  return tick-math.max(wave.stands.tick,wave.ordered or 0,last_hit(wave),gained or 0)
end

-- The centre of the group has gone ahead and waits, and the member nearest to it, more than 4 tiles off, came no 4 tiles
-- on in 1,800 ticks. A large front in a thick wood sorts itself out within some 1,200 and goes on, and a new group would
-- only make it look for its way anew. Once at a place: where a new group did not help, another would not either.
local function left_behind(wave,unit,tick)
  local p,q,at=unit.position,wave.group.position,wave.behind
  if (p.x-q.x)^2+(p.y-q.y)^2<=BEHIND^2 then return false end
  if not at or (p.x-at.x)^2+(p.y-at.y)^2>BEHIND^2 then
    wave.behind={x=p.x,y=p.y,tick=tick}
    return false
  end
  if at.helped or tick-at.tick<LEFT_TICKS then return false end
  at.helped=true
  return true
end

-- The front did nothing for 600 ticks, whatever orders it got meanwhile, nobody fired at it, its support group hit nothing
-- either, and the engine calls each of its units stuck.
local function is_wedged(wave,tick)
  local support=wave.support or {}
  if tick-math.max(wave.stands.tick,last_hit(wave),wave.hurt or 0,support.shot or 0,support.struck or 0)<WEDGED then return false end
  local units=roster.among(wave,{wave.group})
  for _,unit in ipairs(units) do
    if unit.commandable.moving_state~=defines.moving_state.stuck then return false end
  end
  return units[1]~=nil
end

-- A wedged front steps back from where its order leads, in a new group, and then goes on. The second time at a place, and
-- the third in all, it goes home, or ends where it stands when it is on its way there. The way home has a count of its own.
local function step_back(wave,step,tick)
  local unit,last,goal=nearest_to(wave,wave.stands),wave.wedged or {times=0},orders.goal(step)
  local p=unit.position
  local again=last.times>=2 or last.x~=nil and (p.x-last.x)^2+(p.y-last.y)^2<=BEHIND^2
  if again and wave.phase=='home' then return wave_steps.home_blocked(wave,tick) end
  -- It has its time anew: a new group stands where the old one stood.
  wave.wedged,wave.stands={x=p.x,y=p.y,times=again and 1 or last.times+1},nil
  if again then return wave_groups.left_behind(wave,unit,function() wave_steps.release(wave,'stale') end) end
  local off=goal and math.sqrt((p.x-goal.x)^2+(p.y-goal.y)^2) or 0
  local place=off>0 and unit.surface.find_non_colliding_position(roster.largest(wave),
    {x=p.x+(p.x-goal.x)*BACK/off,y=p.y+(p.y-goal.y)*BACK/off},BACK/2,1)
  if place then
    local leg=orders.leg(wave,place,'none',p)
    leg.back,leg.around=true,step.around
    table.insert(wave.steps,wave.step,leg)
  end
  wave_groups.left_behind(wave,unit,function() wave_steps.advance(wave,tick) end)
end

-- An attack that nothing holds and that does not come on: the way there is open, no turret fires at the
-- front, and still that neither moved nor hit anything for 300 ticks. Where the goal is farther than 28 tiles the engine
-- may look for a way for up to 1,010 (600 tiles of wood, 2.1.28), so the front has 1,200 there. The engine never ends an
-- attack on an area where only rails or a train are left which nobody there reaches (2.1.28), and units may be stuck in
-- the fight of their group.
local function lapsed(wave,step,unit,gained,tick)
  if step.type~='attack' and not orders.by_area(step) then return false end
  local p,goal=unit.position,orders.goal(step)
  return idles(wave,gained,tick)>=((goal.x-p.x)^2+(goal.y-p.y)^2<=NEAR^2 and AGAIN or FAR_TICKS)
end

-- Such an attack is over: one on an area like one that the engine ended, so what stands there is next, and what one on a
-- single thing was for is given up.
local function pass_over(wave,step,tick)
  wave_log.event(wave,'gave_up',wave.group.position,nil,tick)
  wave_groups.pull_out(wave,function()
    if orders.by_area(step) then wave_completion.strike_on(wave) else orders.give_up(wave,step) end
    wave_steps.next_step(wave,tick)
  end)
end

-- A wave on its walk to its staging point stands before a line, or one on a trail march in the reach
-- of a turret: it leaves for its target from there, the march for what it has found. True when it does.
-- One that tears at a line beside an open way gets its walk again.
local function sets_out(wave,unit,torn,tick)
  if not shooter(wave,unit) then
    if wave.march then return false end
    local way=way_in(wave,unit,orders.goal(wave.steps[wave.step]),true)
    if not (way and way[1]) then
      if torn and way then wave_groups.pull_out(wave,function() wave_steps.advance(wave,tick) end) end
      return true
    end
  end
  -- The way in is the next thing it looks for, in the next slot.
  wave.dug=nil
  wave_log.event(wave,'met',wave.group.position,nil,tick)
  wave_groups.pull_out(wave,function()
    if wave.march then return wave_completion.end_march(wave,tick) end
    wave_dispatch.strike(wave,tick,wave_dispatch.rules_now(tick))
  end)
  wave.met=tick
  return true
end

-- Every slot of a wave: one that stands before a line, or tears at it, goes in.
function wave_dig.watch(wave,tick)
  local step=wave.steps[wave.step]
  local still=stands(wave,tick)
  -- For a player nobody tears a wall down (wave_hunt).
  if not (WALKS[wave.phase] and step) or step.hunt or wave.waiting or wave.release_due then return end
  local gained=(step.dig or SENT[wave.phase]) and headway(wave,step,tick) or nil
  if step.dig then
    if tick-math.max(wave.stands.tick,wave.ordered,gained or 0)>=IDLE then wave_dig.fail(wave,tick) end
    return
  end
  local torn=since(wave.torn,wave)
  -- A front that waits does not wait at a line, and not for its support group under fire. The engine ends no stop
  -- while something distracts the units.
  if step.type=='stop' then
    if torn or step.head and since(wave.hurt,wave) then
      wave_groups.pull_out(wave,function()
        if not chain.skip_head(wave) then wave.step=wave.step+1 end
        wave_steps.advance(wave,tick)
      end)
    end
    return
  end
  if is_wedged(wave,tick) then return step_back(wave,step,tick) end
  if wave_dig.barred(wave) then
    if still and SENT[wave.phase] and not step.back and not wave.march and not orders.by_area(step) and orders.goal(step) then barred(wave,tick) end
    return
  end
  local s=wave_registry.state()
  if not (torn or still) or wave.dug and tick-wave.dug<AGAIN or s.dug==tick then return end
  local met=wave.met
  wave.dug,s.dug,wave.met=tick,tick,nil
  local unit=nearest_to(wave,wave.stands)
  if not unit then return end
  if still and left_behind(wave,unit,tick) then
    return wave_groups.left_behind(wave,unit,function() wave_steps.advance(wave,tick) end)
  end
  if (wave.phase=='staging' or wave.march) and sets_out(wave,unit,torn,tick) then return end
  if not work.claim(tick) then
    wave.dug,wave.met=nil,met
    return
  end
  local steps,way=instead(wave,step,unit,still,gained,tick)
  if steps==false then
    if wave.march then wave_groups.pull_out(wave,function() wave_completion.end_march(wave,tick) end)
    elseif SENT[wave.phase] then barred(wave,tick) end
    return
  end
  if not steps then
    if way and still and lapsed(wave,step,unit,gained,tick) then pass_over(wave,step,tick) end
    return
  end
  if way[1] then wave_log.event(wave,'dig',way[1].position,#way,tick) end
  go_on(wave,steps,tick)
end

-- The waves in the order in which they look: the one whose last look is the oldest first, so that none waits
-- for ever while many stand at a line.
function wave_dig.turns(records)
  local ids=ordered.keys(records)
  table.sort(ids,function(a,b)
    local x,y=records[a].dug or 0,records[b].dug or 0
    if x~=y then return x<y end
    return a<b
  end)
  return ids
end

return wave_dig
