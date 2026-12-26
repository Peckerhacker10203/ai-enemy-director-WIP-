-- A wave at its base: it waits there for its mass and answers a fight at a nest meanwhile.
--
-- * Mass (5.2.4, ruling WS-1): a wave below 0.8 of its target size waits at its base
--   (phase gathering, since wave.gathers) for the next group or clutch of the base, which
--   leaves with it, at most three hold windows, fewer on Hard and Nightmare. With fed-night-attacks a
--   wave of any size waits there for the dark (rules.by_day). An open hole in reach ends either wait.
--   Meanwhile the groups of a base join up to the size of one wave, and what is more waits as another.
--   One whose target is known to go dark soon waits for that, up to a minute more (night.departure).
--   For all that waited by day (wave.by_day) the wait ends at once, and each weighs its targets and works
--   out its way as it leaves: of those one leaves in a decision.
-- * Company: a wave that would leave with less than a quarter of its target size at a line it cannot beat waits
--   on for more, in all three minutes on Nightmare and five else (wave.company, wave_dispatch.start).
-- * On the prowl: a wave that waits does not stand in a block beside its nests. It walks from one side of them to
--   another, on ways out of the reach of the turrets its base knows, and rests a few seconds at each place.
-- * At home (update 0.33, topic E): a wave that gathers answers a fight at a nest near it
--   (nest_help, wave_home.defend_home; phase defending). It attacks around the fight for
--   1,800 ticks, and for as long again while that goes on and it would only wait at home, then
--   walks back to where it waited and waits on. Its wait runs on meanwhile: a
--   wave whose time is over, or that has its mass, leaves from the fight or the walk back,
--   so whoever pokes a nest holds a wave back by 1,800 ticks at most, however often he does.
--   A breach call takes it out of the fight like out of its wait. A wave on its way to its
--   staging point, there, or sent keeps its order, whatever happens at home, and so does a
--   called clutch; one that waits at its nests is among the units a nest sends.
local ordered=require('field.ordered')
local work=require('campaign.work_phases')
local bases=require('field.bases')
local breach=require('field.breach')
local engagements=require('field.engagements')
local point=require('field.plane').point
local budget=require('campaign.wave_budget')
local night=require('campaign.night')
local targets=require('campaign.wave_targets')
local woods=require('field.woods')
local deadlines=require('field.deadlines')
local orders=require('campaign.wave_orders')
local wave_log=require('campaign.wave_log')
local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local wave_meeting=require('campaign.wave_meeting')
local wave_dispatch=require('campaign.wave_dispatch')
local nest_posts=require('campaign.nest_posts')
local roster=require('campaign.wave_roster')
local turret_cover=require('field.turret_cover')
local wave_home={}

-- A wave below MASS of the
-- target size waits at its base for at most GATHER_WINDOWS hold windows: on Hard and
-- Nightmare the bank pays the clutch that fills it up, which hatches within one.
local MASS,GATHER_WINDOWS=0.8,{easy=3,medium=3,hard=2,nightmare=1}
-- A wave at home fights for a nest for at most 1,800 ticks, and answers only where it can
-- be within half of that.
local DEFEND_TICKS=1800
local HOLD_TICKS,LULL_TICKS=wave_dispatch.hold_ticks,wave_steps.lull_ticks

-- A wave on the prowl goes to places PROWL tiles from a nest, turned by the golden angle from one to the next, so
-- that two of one nest lie some 26 tiles apart, and rests there for REST ticks. One less than STEP tiles from where it
-- stands is no walk. It looks at LOOKS of them at most.
local PROWL,TURN,STEP,REST,LOOKS=14,math.pi*(3-math.sqrt(5)),10,240,6

local pull_out
-- The service of the groups: pull_out(wave, command) gives an order to a wave that may be in a fight.
function wave_home.bind(given) pull_out=given.pull_out end

-- The attack around a fight at a nest.
local function defense_at(p)
  return {type='attack_area',destination=point(p),radius=engagements.help_radius,distraction='by_enemy'}
end

local function evolution() return game.forces.enemy.get_evolution_factor(game.surfaces.nauvis) end

-- The wave that waits at the base (the lowest unique_id) and has room for the given one, or for the
-- party (wave_meeting.overfull). One whose group the engine took apart is none until its check.
function wave_home.waiting(base,party)
  return wave_meeting.lowest(function(wave)
    return wave~=party and wave.phase=='gathering' and wave.base==base and wave.group.valid and not wave.release_due
      and not wave_meeting.overfull(wave,party)
  end)
end

-- The wave, which would leave now, waits until its target goes dark. It works that out once (wave.leaves, the tick it
-- leaves, or false), with the list of targets it leaves with.
local function awaits_dark(s,wave,tick,rules)
  if wave.leaves==nil then
    local book,surface=bases.get(s,wave.base).book,game.surfaces.nauvis
    if not night.knows_dark(book,surface,tick,rules) then return false end
    local target=targets.weighed(s,wave,tick)[1]
    local walk=target and woods.length(target.way or {wave.group.position,target.goal})/deadlines.pace(wave.group.members)
    wave.leaves=target and night.departure(book,surface,target.goal,walk,tick,tick) or false
  end
  return wave.leaves and tick<wave.leaves
end

-- The wave is too small to leave and its time is not over: it is below 0.8 of its target size, or, once it waits for
-- company, still only a few animals.
local function too_small(wave,tick,rules)
  if wave.company then return tick<wave.company and budget.few(wave.slots,rules,evolution()) end
  return wave.slots<MASS*budget.target_slots(rules,evolution())
    and tick<wave.gathers+GATHER_WINDOWS[rules.difficulty]*HOLD_TICKS[rules.difficulty]
end

-- By day the waves leave one by one: with a large factory one in a second, over which their decisions are spread
-- (waves.decide), else one in a tick.
local function has_left(tick)
  local left=wave_registry.state().left
  return left==tick or left~=nil and work.crowded() and math.floor(left/60)==math.floor(tick/60)
end

-- The wave waits on at its base: it is too small, or it waits for the dark or then for its turn to leave, and no hole
-- in reach is open.
function wave_home.gathers(wave,tick,rules)
  local s=storage.fed_combat
  local turn=not (wave.by_day and has_left(tick))
  return bases.get(s,wave.base)~=nil and (rules.by_day or not turn or too_small(wave,tick,rules) or awaits_dark(s,wave,tick,rules))
    and not breach.open_near(s,wave.base,wave.group.position,tick,rules)
end

-- The next place of a wave on the prowl (wave.prowled counts them), or nil where it finds none.
local function next_place(wave)
  local s=storage.fed_combat
  local base,nests=bases.get(s,wave.base),{}
  for _,e in ipairs(bases.members(s,base)) do
    if e.nest.valid then nests[#nests+1]=e.nest end
  end
  local name,from,seen=roster.largest(wave),wave.group.position,targets.seen(s,wave.base)
  for _=1,name and nests[1] and LOOKS or 0 do
    local n=(wave.prowled or 0)+1
    wave.prowled=n
    local nest=nests[n%#nests+1]
    local c=nest.position
    local p=nest.surface.find_non_colliding_position(name,{x=c.x+PROWL*math.cos(n*TURN),y=c.y+PROWL*math.sin(n*TURN)},4,1)
    if p and (p.x-from.x)^2+(p.y-from.y)^2>=STEP^2 and not turret_cover.near_walk(seen,{from,p},0)[1]
        and nest_posts.joined(nest.surface,name,c,nest.prototype.radius,p) then return point(p) end
  end
end

-- The steps of a wave that waits: the walk to its next place and the rest there. Without a place it just rests.
local function prowl(wave)
  local place=next_place(wave)
  local rest={type='stop',ticks=place and REST or orders.hold_ticks,distraction='by_enemy'}
  return place and {orders.leg(wave,place,'by_enemy'),rest} or {rest}
end

-- The wave does not get to its place: it takes no second try there, but the next place in a second.
function wave_home.balks(wave,tick)
  wave.steps,wave.step={{type='stop',ticks=60,distraction='by_enemy'}},1
  wave_steps.advance(wave,tick)
end

-- With a large factory one wave works out where it goes in a tick, in a few turns (targets.inquire, wave_dispatch.tried),
-- and starts in the next one. The others wait on. For an open hole it does not have to choose.
local function has_chosen(wave,tick,rules)
  local s=storage.fed_combat
  if not work.claim(tick) then return false end
  if not work.crowded() or breach.open_near(s,wave.base,wave.group.position,tick,rules) then return true end
  if targets.kept(wave,tick) and not wave.asks then return wave_dispatch.tried(wave,tick,rules) end
  targets.inquire(s,wave,tick)
  return false
end

-- Mass: the wave joins with another that waits at its base. What stays goes, or waits
-- on the prowl, which goes on in each completion. With renew the given wave needs its order.
function wave_home.gather(wave,tick,rules,renew)
  wave.gathers,wave.by_day=wave.gathers or tick,wave.by_day or rules.by_day or nil
  local other=wave_home.waiting(wave.base,wave)
  local stays=other and wave_meeting.merge(wave,other,tick) or wave
  if not wave_home.gathers(stays,tick,rules) and has_chosen(stays,tick,rules) then
    if stays.by_day then wave_registry.state().left=tick end
    return pull_out(stays,function() wave_dispatch.start(stays,tick,rules) end)
  end
  if not renew or stays~=wave then return end
  -- At the end of its walk it rests.
  if wave.phase=='gathering' and wave.steps[wave.step+1] then return wave_steps.next_step(wave,tick) end
  wave.phase='gathering'
  wave.steps,wave.step=prowl(wave),1
  wave_steps.advance(wave,tick)
end

-- The wave that answered a fight has something to do there: a nest of the base was hit
-- lately, or a member hit something, and its time is not over. The state of the group
-- says nothing: it reads as attacking now and then on an area where nobody is. When its
-- time is over and it would only wait at home, it stays for as long again: the way back and
-- forth would cost the nest a third of its help. A wave that lost half of what it came with
-- does not: nobody is fed to a killing ground (nest_help).
function wave_home.defends(wave,tick)
  local d=wave.defense
  if not (engagements.fight(d.base,tick) or d.struck and tick-d.struck<=LULL_TICKS) then return false end
  if tick<d.from+DEFEND_TICKS then return true end
  if 2*wave.slots<=d.slots or not wave_home.gathers(wave,tick,wave_dispatch.rules_now(tick)) then return false end
  d.from,d.slots=tick,wave.slots
  return true
end

-- It leaves the fight for the place where it waited, or goes where it stands when it does
-- not wait any longer.
function wave_home.turn_back(wave,tick)
  wave.defense.base=nil
  local rules=wave_dispatch.rules_now(tick)
  if not wave_home.gathers(wave,tick,rules) then return wave_home.gather(wave,tick,rules,true) end
  pull_out(wave,function()
    wave.steps,wave.step=orders.walk(wave,wave.defense.post,'by_damage'),1
    wave_steps.advance(wave,tick)
  end)
end

-- The steps of a defending wave are done: the engine ends an attack on an area after one
-- round of it, so it attacks again, where the fight is now; back at its place it waits on.
function wave_home.defend_on(wave,tick)
  if not wave.defense.base then return wave_home.gather(wave,tick,wave_dispatch.rules_now(tick),true) end
  if not wave_home.defends(wave,tick) then return wave_home.turn_back(wave,tick) end
  local fight=engagements.fight(wave.defense.base,tick)
  local last=wave.steps[#wave.steps]
  wave.steps,wave.step={fight and defense_at(fight.at) or last},1
  wave_steps.advance(wave,tick)
end

-- A fight at the base: of the waves that gather at the bases around it, the one that is
-- there first comes (ties to the lowest unique_id), if it can be in half its time and the
-- dead of the sector are fewer than half its slots. The wave, or nil.
function wave_home.defend_home(base,around,fight,dead,tick)
  local s,near=wave_registry.state(),{}
  for _,b in ipairs(around) do near[b.id]=true end
  local best,soonest
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if wave.phase=='gathering' and near[wave.base] and wave.group.valid and not wave.release_due and next(wave.members)~=nil
        and not (wave.defense and tick-wave.defense.from<DEFEND_TICKS) and 2*dead<wave.slots then
      local ticks=wave_meeting.walk_ticks(wave.group.members,wave.group.position,fight.at)
      if ticks<=DEFEND_TICKS/2 and (not best or ticks<soonest) then best,soonest=wave,ticks end
    end
  end
  if not best then return end
  best.phase,best.defense='defending',{base=base.id,sector=fight.sector,from=tick,slots=best.slots,post=point(best.group.position)}
  best.steps,best.step=orders.strike(best,defense_at(fight.at)),1
  wave_steps.advance(best,tick)
  wave_log.event(best,'defend',fight.at,best.slots,tick)
  return best
end

return wave_home
