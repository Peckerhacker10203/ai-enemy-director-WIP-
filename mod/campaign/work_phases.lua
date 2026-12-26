-- The four work phases (spec 5.9.1). The game update runs every 15 ticks;
-- the work due every 60 ticks is spread over its four slots by
-- (tick / 15) % 4, so no slot carries all of it. The phase depends only on
-- the tick: a loaded save and a joining peer go on in the same phase.
--
--   0  the bank, the brood and the Director clutches; the native map pacing settings
--   1  the front watch and the nest observation
--   2  the wave decisions due; the missions' wide scans and the planner's
--      draft; reference play's defense
--   3  the breach queue and the follow steps of the attack chains
--
-- What must answer within 15 ticks runs in every slot and is a small bounded
-- visit there: the map switch, the fire reaction, the wave poll (with the
-- focus watch), the waves a breach call has still to reach, the operations,
-- missions and colony jobs, the quiet nests and the operation model's replies.
--
-- Work is bounded and shed by count, never by measured time: a time differs
-- between peers, and a decision on it would break the lockstep. The declared
-- counts, totals since the store began, go into status() and the support
-- report:
--
--   nests_observed  looks at nests (a front nest the cursor meets counts again)
--   waves_polled    waves the poll visited
--   breach_entries  breach entries processed, each one look over the
--                   commanded waves, of which there are at most 256
--   follow_steps    follow steps of the chains, in phase 3 and, while the front
--                   attacks its focused turret, in every slot's poll
--   route_searches  ways asked for round the turrets (field/route), and
--   route_cells     the cells of at most 2,304 each took to find
--
-- The profiler (spec 5.10.4) writes the script time of each slot to the log
-- while it is on, and in a second line that of the event handlers since the slot
-- before. Its flag is in storage, so every peer, a joining one too,
-- measures the same slots; the times go to the log alone and nothing reads
-- them.
--
-- storage.fed_work = {counts={[key]=n}, profiling=true or nil, crowded=true with a large factory,
-- claimed=the tick of the last turn, waiting={[tick%60]=the tick in which scheduled work had none}}
local work={}

local KEYS={'nests_observed','waves_polled','breach_entries','follow_steps','route_searches','route_cells'}
local DECLARED={}
for _,key in ipairs(KEYS) do DECLARED[key]=true end

local function state()
  local s=storage.fed_work
  if not s then
    s={counts={}}
    storage.fed_work=s
  end
  return s
end

function work.phase(tick) return math.floor(tick/15)%4 end

-- With a large factory (wave_budget, large_factory) dozens of waves and scouts and hundreds of bases want something
-- worked out that takes several milliseconds: a way, a plan, a purchase, a draft of the missions. Then one of them has
-- its turn in a tick, and the others ask again in a later one. Whether something may take a turn is told by the
-- tick and the turns taken, never by a time. The looks at the waves and the trips, which every slot has many of, are
-- spread over its ticks then (work.wave_step, work.trip_step).
function work.crowd(large) state().crowded=large and true or nil end
function work.crowded() return storage.fed_work~=nil and storage.fed_work.crowded==true end

-- Whether the caller may do such a piece of work now. Always without a large factory. The work of a phase (scheduled) that
-- was refused, since something else had the turn in its tick, is the first in the same tick of the phase a second later.
-- What an event of the game asks for (wave_steps, wave_dispatch) has its turn in any tick.
function work.claim(tick,scheduled)
  if not work.crowded() then return true end
  local s=state()
  s.waiting=s.waiting or {}
  local place=tick%60
  local first=s.waiting[place]==tick-60 and not scheduled
  if s.claimed==tick or first then
    if scheduled then s.waiting[place]=tick end
    return false
  end
  s.claimed=tick
  return true
end

-- With a large factory the first tick of a slot has the poll and the breaches, the sixth the work of the phase and the
-- eleventh the trips and what the planner starts. Between them the waves have their steps, 1 to 8 (waves.turn), and the
-- trips the rest of theirs, 2 to 4 (missions.update). Nil for a tick in which none has any.
function work.wave_step(tick)
  local t=tick%15
  return (t>0 and t<5) and t or (t>5 and t<10) and t-1 or nil
end
function work.trip_step(tick)
  local t=tick%15-9
  return t>0 and t<5 and t or nil
end

-- The waves that gather and hold have their decisions in phase 2 (waves.decide), in the ticks of its trips, which have none
-- then, and before the planner: the step 1 to DECIDES, or nil.
work.decides=5
function work.decide_step(tick)
  local t=tick%15
  if work.phase(tick)~=2 then return end
  return t==5 and 1 or t>10 and t-9 or nil
end

-- At most limit of the ids (ascending), and the cursor for the next call.
-- More ids than that are taken in turns, the next ones above the cursor,
-- which is the last id taken: an id that stays has its turn within
-- ceil(n / limit) calls, whichever others come and go.
function work.share(ids,limit,cursor)
  if #ids<=limit then return ids,cursor end
  local first=1
  for i,id in ipairs(ids) do
    if id>cursor then first=i break end
  end
  local share={}
  for i=1,limit do share[i]=ids[(first+i-2)%#ids+1] end
  return share,share[limit]
end

-- Whether the holder, a trip, has its look of each second now: in phase 2, or where trips take turns and may never come to
-- that phase, once 60 ticks have passed since its last.
function work.second(holder,tick)
  if not work.crowded() then return work.phase(tick)==2 end
  if holder.second and tick-holder.second<60 then return false end
  holder.second=tick
  return true
end

function work.count(key,n)
  assert(DECLARED[key],key)
  local counts=state().counts
  counts[key]=(counts[key] or 0)+n
end

function work.status()
  local counts=storage.fed_work and storage.fed_work.counts or {}
  local status={}
  for _,key in ipairs(KEYS) do status[key]=counts[key] or 0 end
  return status
end

-- The time of the handlers since the last slot. An event raised by an order of the
-- Director runs inside the slot or the handler that gave it, and its time is theirs.
local handlers,measuring

function work.profile(enabled)
  state().profiling=enabled and true or nil
  handlers=nil
end

local function profiling() return storage.fed_work and storage.fed_work.profiling end

local function measure(handler,event)
  local profiler=helpers.create_profiler()
  measuring=true
  handler(event)
  measuring=nil
  profiler.stop()
  return profiler
end

-- The event handler, with its script time added up while the profiler is on.
function work.timed(handler)
  return function(event)
    if measuring or not profiling() then return handler(event) end
    local time=measure(handler,event)
    handlers=handlers or helpers.create_profiler(true)
    handlers.add(time)
  end
end

-- Runs the slot of the event, with the script times in the log while the
-- profiler is on.
function work.run(slot,event)
  if not profiling() then return slot(event) end
  local time=measure(slot,event)
  log{'','[enemy-director] work phase ',work.phase(event.tick),' tick ',event.tick,' ',time}
  log{'','[enemy-director] event handlers until tick ',event.tick,' ',handlers or helpers.create_profiler(true)}
  handlers=nil
end

return work
