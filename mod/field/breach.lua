-- Breach exploitation (spec 5.2.6): a hole a wave knocks into a defense line
-- pulls in more waves, which widen it and push through.
--
-- * Recognition. A breach is recorded when a player turret, wall or gate
--   dies and either the killer is a tracked member of a commanded wave or a
--   living tracked member stands within its own sight of the dead entity.
--   Only what a living member saw counts. The witness wave files the breach
--   in its notes (delivered as 5.7.1) and marks the dead turret destroyed.
--   A wall or gate is filed only where the notes hold no breach within 24
--   tiles yet: one wave files at most one wall breach per 24 tiles between
--   deliveries. The notes and the book hold the same number of breaches at
--   most (intelligence.merge_breaches). While the Director commands no wave,
--   nothing is looked for.
-- * The call. A base calls at most once per 600 ticks (a wave without a
--   base counts as its own), into a queue of at most 16 entries; one entry is
--   processed per 60 ticks. It reaches commanded waves within the call radius
--   (96 / 128 / 160 / 192 tiles by difficulty) that wait at their base, are on
--   their way to or at a staging point or out at a target, all of them, nearest
--   first, each wave at most once per 1,800 ticks. They get their orders 4 in a
--   slot of 15 ticks, so that no slot carries a large call alone. A Director clutch
--   on its way to its base's wave is not called; it goes with its wave when that
--   one is (waves). A wave in focus fire (5.2.14) is not called either: it has
--   a step ahead that attacks a turret still standing. Nor is a wave that was
--   sent and stands before an open hole of its own, more than 24 tiles from the
--   new one: it goes on through that. A called wave learns only the breach
--   point and the seen turrets the witness held within 24 tiles of it, less those that
--   fell since: a turret that a wave saw fall leaves every entry, and one its base knows
--   to be gone is not told.
-- * Widen and push. One called wave per neighbouring seen turret attacks
--   the area at that turret (radius 12, by_damage), from farther off after the walk to the place before the
--   passage (below); the waves beyond the
--   assigned turrets go through. A wave widens in its own order: first the turret
--   whose walk from where the wave stands lies least inside the reach of
--   the other turrets it sees standing (walk_exposure), then the one
--   nearest the breach, then the lower id. After each order a wave attacks
--   the next turret in that order it still sees standing within 24 tiles
--   and has not attacked yet. After the last of them it pushes, whatever still
--   stands: nobody waits at an open hole (ruling WS-1). A turret it widens at that it knows
--   to be dead ends that order at once. The push is an attack_area
--   at its own goal (a called wave only if that lies behind the line, and never a turret),
--   else at the best building it or its base knows to stand open behind it, at most 64 tiles from it, in
--   the order of the razing, or at the nearest where none does, else 32 tiles inward along its approach. The approach runs from where the wave came from (a called wave: where
--   the call found it; the witness: its staging point, else where it gathered) through
--   the breach. After the push it goes on with the targets around it like any wave
--   (wave_orders.further). Any wave that finds none and stands at an open hole goes 32
--   tiles in through it before it goes home (breach.enter), whether it was called or not.
-- * The way through. A wave that is not inside and pushes at a point behind the line walks
--   through the passage: in a hole of a wall where the wall is open, in a gap of a turret
--   line the middle of the gap (of two seen turrets standing on opposite sides of the
--   breach whose line passes within 6 tiles of it, the pair with the most other turrets on
--   their line, then the closest, the point between them
--   farthest outside their reach; the breach where there is none). It forms up out from the
--   line there, toward the side it came from
--   (back along the approach at a breach), at the first place from 8 to 48 tiles out, farther
--   before guns that reach 45 tiles and more, where
--   its largest member can stand and its members stand 8 tiles outside every reach (for its
--   centre 8 tiles, the spread of the group and the 4 tiles a leg may end aside where the
--   ground is), and goes out from the line first (16, 32 or
--   48 tiles, where the member can stand) where its straight way there runs longer through
--   their reach. Its centre comes all the way to each of these places. A wave nearer to the
--   passage than the place it forms up at goes straight through, and a wave inside skips that
--   way. Whether one turret at most covers the passage, the witness judges by the same
--   turrets as its push: those whose reach comes within 24 tiles of the breach.
-- * Inside (ruling T37-11, breach.passed). A wave that crossed the line at a hole and
--   stands behind it is inside: wave.inside={position=the hole, tick, slots=what it had
--   then, beside=true when it came in through none of the holes known,
--   razed=true once it destroyed a building there, known=true once its base knows that,
--   told=true once it knows what became of the wave (wave_notes)}. It takes no more
--   calls and no move at a breach.
-- * The way (ruling T37-12). wave.way={position, slots} is the hole its base last sent
--   the wave through and with what: the one its plan leads through (breach.led), or the
--   breach it was called to. A wave that does not come back leaves its base that alone.
--   A seen turret leaves a gap uncovered only from about where a wave stages for it, so a
--   staging point often lies behind the gap: the walk there counts like a plan until the
--   wave has arrived. One that holds was sent through none.
-- * The witness takes its move as its entry is processed: push with at least half
--   its dispatch slots and 2 slots per seen turret around the hole, through the reach of
--   one seen turret at the passage at most, else widen
--   toward the side with fewer seen turrets, among the sides that have any (ties to
--   the left); with no seen turret on either side it pushes. A witness on its way through
--   the hole its plan leads through, more than 24 tiles from there, takes no move: a turret
--   it met before the line and killed opens no way. Nor does one in focus
--   fire: the fall of a turret of its set, or of a wall on the way to
--   it, is part of its plan (ruling T37-1). Nor does one on its way in through the walls
--   (campaign/wave_dig), until its plan is over.
-- * A wave that is inside as its order ends widens no more: it pushes, and goes on
--   (ruling T37-11).
-- * Open. A queue entry is open for 3,600 ticks. A breach the base book holds
--   (delivered by survivors) counts as a weak point for 36,000 ticks (ruling
--   T37-13), from the last time a wave came in through it alive, or until a unit
--   sees a wall or gate in it again (intelligence.note_closed). Either closes once
--   a turret is seen standing at the breach spot (within 3 tiles: a turret rebuilt
--   there) after the breach, as the deciding base's book shows it. A turret the
--   witness saw standing at the spot when the breach opened (beside the dead wall)
--   does not close it.
-- * A trap of the base (ruling T37-12) is no weak point, and no wave is called there.
-- * Darkness. Guns that a wave sees fall silent after it felled what gives or carries power (wave_notes.observe) call like
--   a torn wall, to the nearest of them: an entry marked dark. It is open for
--   1,800 ticks, as long as a gun seen silent counts for none (defences.loud), or until the deciding base's book shows
--   one at the spot that fires again. The wave that cut the power goes there as the others do: what it came for has
--   fallen. No breach is filed: the line still stands.
-- * The call radius comes from the wave rules' difficulty, for the call
--   and for the default order alike.
--
-- Shapes: storage.fed_breaches = {queue={entry}, called={[base id]=tick}, next_id,
-- processed=tick, calls={entry=id, waves={id}}: the call under way and the waves that
-- wait for their order, nil when none}; entry = {id, position, tick, type, dead=unit
-- number of what fell, none where dark=true: a place that went dark, wave=witness id, base, turrets={sighting},
-- reaches={[name]={factor, tick}}|nil, near={[turret
-- id]=true}, assigned={[turret id]=true}, called=tick}; a filed breach is {position,
-- tick, type, near}; wave.breach = {entry=id, point, from, type, near, done={[turret
-- id]=true}, pushed, own=true for the witness, dark=true
-- where the place went dark}; wave.breach_sector is the sector of the
-- breach it was called to, none once it pushes at its own goal (wave_notes); an order
-- is {kind="widen"|"push", position, blind=true for a push at nothing that is known, gun=the id of the turret it widens at, way=the points it
-- walks to the passage first, and for a push through it}.
local defences=require('compat.defences')
local notes=require('campaign.wave_notes')
local exposure=require('field.walk_exposure')
local turret_cover=require('field.turret_cover')
local work=require('campaign.work_phases')
local crossing=require('field.line_crossing')
local units=require('campaign.brood_units')
local wave_cards=require('campaign.wave_cards')
local roster=require('campaign.wave_roster')
local contacts=require('field.contact_map')
local intel=require('field.intelligence')
local seen_turret=require('field.seen_turret')
local bases=require('field.bases')
local funnel=require('field.funnel')
local weapons=require('compat.weapons')
local traps=require('field.traps')
local ordered=require('field.ordered')
local breach={queue_limit=16,process_ticks=60,calls_limit=4,base_cooldown=600,wave_cooldown=1800,
  widen_radius=12,near=24,inward=32,known_near=64,open_ticks=3600,spot=contacts.breach_spot,push_slots=2,front_near=8,front_far=48,margin=8}

local QUEUE,PROCESS,BASE_COOLDOWN,WAVE_COOLDOWN=breach.queue_limit,breach.process_ticks,breach.base_cooldown,breach.wave_cooldown
local CALLS=breach.calls_limit
local NEAR,INWARD,KNOWN,OPEN,SPOT=breach.near,breach.inward,breach.known_near,breach.open_ticks,breach.spot
local FRONT_NEAR,FRONT_FAR,MARGIN=breach.front_near,breach.front_far,breach.margin
-- How far from a place the ground a wave forms up on is looked for, and how far from it a
-- leg may end where the ground is (wave_orders.leg).
local STAND=roster.ground_search
-- The longest sight of a wave member: units.sight caps every unit but a
-- scout at 36 tiles, and scouts never join a wave.
local SIGHT=36
-- The holes a wave is looked at for having come in through (breach.passed), and how far
-- from its track they lie at most.
local LOOKS,OFF=3,crossing.off
local WALLS={wall=true,gate=true}
breach.walls=WALLS
local CALLED={gathering=true,defending=true,staging=true,holding=true,dispatched=true,breach=true}
local SENT={dispatched=true,breach=true}

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end

function breach.state()
  local st=storage.fed_breaches
  if not st then
    st={queue={},called={},next_id=0}
    storage.fed_breaches=st
  end
  return st
end

-- The queue entry with the id, or nil.
function breach.entry(id)
  local st=storage.fed_breaches
  for _,entry in ipairs(st and st.queue or {}) do
    if entry.id==id then return entry end
  end
end

-- The commanded wave that tracks the unit, or nil.
local function wave_of(unit)
  local commandable=unit.valid and unit.type=='unit' and unit.commandable
  local group=commandable and commandable.parent_group
  local wave=group and group.valid and roster.wave(group.unique_id)
  return wave and wave.members[unit.unit_number] and wave or nil
end

-- The witness wave and its member: the killer, else the tracked member
-- nearest the dead entity (ties to the lower unit number) that sees it.
local function witness(event)
  local cause=event.cause
  local wave=cause and wave_of(cause)
  if wave then return wave,cause end
  local e=event.entity
  local best,nearest
  for _,unit in ipairs(e.surface.find_entities_filtered{position=e.position,radius=SIGHT,type='unit',force=game.forces.enemy}) do
    local d=dist2(unit.position,e.position)
    local owner=d<=units.sight(unit)^2 and wave_of(unit)
    if owner and (not best or d<nearest or (d==nearest and unit.unit_number<best.unit_number)) then
      best,nearest,wave=unit,d,owner
    end
  end
  return wave,best
end

-- A wall or gate already filed within 24 tiles is the same breach.
local function filed(own,p)
  for _,b in ipairs(own.breaches) do
    if dist2(b.position,p)<=NEAR^2 then return true end
  end
  return false
end

local function copy(d) return {id=d.id,name=d.name,type=d.type,position=point(d.position),reach=d.reach,quality=d.quality,
  arc=d.arc,dead=d.dead,seen=d.seen,silent=d.silent} end

-- Nearest the point first, ties to the lower id.
local function by_distance(list,p)
  table.sort(list,function(a,b)
    local da,db=dist2(a.position,p),dist2(b.position,p)
    if da~=db then return da<db end
    return a.id<b.id
  end)
  return list
end

-- The witness's seen turrets within 24 tiles of the breach, as copies.
local function seen_near(wave,p)
  local list={}
  for _,d in ipairs(notes.of(wave).defenses) do
    if not d.destroyed and dist2(d.position,p)<=NEAR^2 then list[#list+1]=copy(d) end
  end
  return by_distance(list,p)
end

-- How long the entry takes waves.
local function lasts(entry) return entry.dark and defences.hush or OPEN end

-- An entry leaves the queue once old, and the tick of a base's call once it
-- may call again.
local function prune(st,tick)
  for _,base in ipairs(ordered.keys(st.called)) do
    if tick-st.called[base]>=BASE_COOLDOWN then st.called[base]=nil end
  end
  for i=#st.queue,1,-1 do
    if tick-st.queue[i].tick>=lasts(st.queue[i]) then table.remove(st.queue,i) end
  end
end

-- Whether the queue takes one more entry. In a full one the oldest whose call is over
-- makes room: it only guides new waves, and a new hole has called nobody yet.
local function room(st)
  if #st.queue<QUEUE then return true end
  for i,entry in ipairs(st.queue) do
    if entry.called and not (st.calls and st.calls.entry==entry.id) then
      table.remove(st.queue,i)
      return true
    end
  end
  return false
end

-- A turret that a wave saw fall is told to nobody any more, and nobody goes to widen at it.
local function strike_out(st,id)
  for _,entry in ipairs(st.queue) do
    entry.assigned[id]=nil
    for i=#entry.turrets,1,-1 do
      if entry.turrets[i].id==id then table.remove(entry.turrets,i) end
    end
  end
end

-- The entry waits for its call, unless the base of the wave called within 600 ticks or the queue is full. True when it does.
local function enqueue(st,wave,entry)
  local tick,last=entry.tick
  if wave.base then last=st.called[wave.base] else last=wave.called end
  if last and tick-last<BASE_COOLDOWN or not room(st) then return false end
  st.next_id=st.next_id+1
  entry.id=st.next_id
  st.queue[#st.queue+1]=entry
  if wave.base then st.called[wave.base]=tick else wave.called=tick end
  return true
end

-- A player defense died (on_entity_died): the breach entry when a wave
-- witnessed it, else nil. The entry is queued unless the witness's base
-- called within 600 ticks or 16 entries wait for their call. A hole in the ruins of a mod is a way through and calls
-- nobody. Of a building that gives or carries power the wave
-- whose member felled it remembers the tick (wave.cut).
function breach.record(event)
  local e=event.entity
  local waves=storage.fed_waves
  if not (waves and next(waves.records)) then return end
  if weapons.facility_roles[e.type]=='power' then
    local wave=event.cause and wave_of(event.cause)
    if wave then wave.cut=event.tick end
  end
  if not contacts.player_defense(e) then return end
  local wave,unit=witness(event)
  if not wave then return end
  local tick=event.tick
  local p,kind=point(e.position),defences.line_type(e)
  local near=contacts.standing_at(e,unit)
  local own=notes.of(wave)
  for _,d in ipairs(own.defenses) do
    if d.id==e.unit_number and not d.destroyed then d.destroyed,own.sightings_changed=tick,true end
  end
  if not (WALLS[kind] and filed(own,p)) then
    local kept={}
    for id in pairs(near) do kept[id]=true end
    own.breaches=intel.merge_breaches(own.breaches,{{position=point(p),tick=tick,type=kind,near=kept}})
  end
  local st=breach.state()
  prune(st,tick)
  strike_out(st,e.unit_number)
  if not contacts.of_players(e.force) then return end
  local entry={position=p,tick=tick,type=kind,dead=e.unit_number,wave=wave.id,base=wave.base,turrets=seen_near(wave,p),near=near,
    assigned={}}
  entry.reaches=defences.reaches_of(entry.turrets,own.reaches)
  enqueue(st,wave,entry)
  return entry
end

-- The place that went dark for the wave calls the others. A gun beside it that still fires does not close it. Where its
-- base called lately, or the queue is full, it waits for up to 600 ticks.
local function darken(st,wave,tick)
  local p=wave.dark.position
  local entry={position=p,tick=tick,type=wave.dark.type,dark=true,wave=wave.id,base=wave.base,turrets=seen_near(wave,p),near={},
    assigned={}}
  for _,d in ipairs(entry.turrets) do
    if not d.silent and dist2(d.position,p)<=SPOT^2 then entry.near[d.id]=true end
  end
  entry.reaches=defences.reaches_of(entry.turrets,notes.of(wave).reaches)
  local queued=enqueue(st,wave,entry)
  if queued then funnel.count('dark_calls') end
  if queued or tick-wave.dark.tick>=BASE_COOLDOWN then wave.dark=nil end
end

-- A turret seen standing at the breach spot after the breach that did not
-- stand there when it opened, in the book. At a place that went dark only one that is not silent.
local function rebuilt(book,b)
  for _,d in ipairs(book and book.defenses or {}) do
    if bases.standing(d) and d.seen>b.tick and not (b.near and b.near[d.id]) and not (b.dark and d.silent) and dist2(d.position,b.position)<=SPOT^2 then
      return true
    end
  end
  return false
end

local function book_of(s,base)
  local b=bases.get(s,base)
  return b and b.book
end

-- The base knows the breach as a trap: it sends no wave there.
local function trapped(s,base,entry)
  local book=book_of(s,base)
  return book~=nil and traps.at(book,entry.position)~=nil
end

-- The entry takes waves while young and while the base's book shows no
-- turret rebuilt at its spot, nor a trap.
local function open(s,base,entry,tick)
  return tick-entry.tick<lasts(entry) and not rebuilt(book_of(s,base),entry) and not trapped(s,base,entry)
end

-- The nearest open queue entry within the call radius (by the rules'
-- difficulty) of the position, as the base's book knows it (ties to the
-- older entry); nil when none.
function breach.open_near(s,base,position,tick,rules)
  local st=storage.fed_breaches
  if not st then return end
  local radius=notes.call_radius[rules.difficulty]
  local best,nearest
  for _,entry in ipairs(st.queue) do
    local d=dist2(entry.position,position)
    if d<=radius^2 and open(s,base,entry,tick) and (not best or d<nearest) then best,nearest=entry,d end
  end
  return best
end

-- True when p lies within 24 tiles of the straight walk from one point to
-- the other.
function breach.near_walk(p,from,to) return exposure.dist2(p,from,to)<=NEAR^2 end

-- The breaches the book holds open, in book order, at the places that near(position)
-- accepts.
local function open_breaches(book,near,tick)
  local list={}
  for _,b in ipairs(book.breaches or {}) do
    if b.tick<=tick and tick-b.tick<bases.memory_ticks and near(b.position) and not rebuilt(book,b) then
      list[#list+1]=b
    end
  end
  return list
end

-- Those within 24 tiles of the straight walk from one point to the other that count as
-- weak points: no traps.
function breach.weak_points(book,from,to,tick)
  local list={}
  for _,b in ipairs(open_breaches(book,function(p) return breach.near_walk(p,from,to) end,tick)) do
    if not traps.at(book,b.position) then list[#list+1]=b end
  end
  return list
end

-- The side of q seen from a unit walking from one point through p.
local function side(from,p,q)
  local cross=(p.x-from.x)*(q.y-p.y)-(p.y-from.y)*(q.x-p.x)
  return cross<0 and 'left' or 'right'
end

-- The turrets in the wave's notes that it plans by: none that it saw silent lately.
local function planned(wave) return defences.loud(defences.planned(notes.of(wave))) end

-- The witness's seen turrets around the breach that a unit has to do with, left and right of its
-- approach.
local function sides(wave,entry)
  local from=wave.staging or wave.origin
  local left,right=0,0
  for _,t in ipairs(entry.turrets) do
    if defences.reaches_units(t.name) then
      if side(from,entry.position,t.position)=='left' then left=left+1 else right=right+1 end
    end
  end
  return left,right
end

-- The unit vector of the walk from one point through the other, nil when they meet.
local function across(from,at)
  local dx,dy=at.x-from.x,at.y-from.y
  local length=math.sqrt(dx*dx+dy*dy)
  if length<1 then return end
  return {x=dx/length,y=dy/length}
end

-- The distance of the point from the line through a and b, which do not meet.
local function off_line(p,a,b)
  return math.abs((b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x))/math.sqrt(dist2(a,b))
end

-- How far the point lies outside the fire of the turrets: the least distance to the ground one fires on,
-- negative on it, math.huge without turrets.
local function clearance(p,turrets)
  local c=math.huge
  for _,t in ipairs(turrets) do c=math.min(c,turret_cover.off(t,p)) end
  return c
end

-- Where a wave goes through the breach, and the way out from the line there toward the
-- side it came from. In a gap of a turret line, the narrowest one known: of two turrets on
-- opposite sides of the breach whose line passes within 6 tiles of it, the pair with the
-- most other turrets within 6 tiles of their line, which a pair across the line in front
-- of it and behind it rarely has, then the closest (ties to the first in the list), the
-- point between the two that lies farthest outside the
-- reach of the turrets, every 2 tiles, ties to the nearer to the breach, and the normal of
-- their line. In a hole of a wall, or where no such pair is known, the breach and back
-- along the approach.
local function passage(at,from,kind,turrets)
  local u=across(from,at)
  if not u then return point(at) end
  local back={x=-u.x,y=-u.y}
  if WALLS[kind] then return point(at),back end
  local a,b,shortest,most
  for i,p in ipairs(turrets) do
    for j=i+1,#turrets do
      local q=turrets[j]
      local opposite=(p.position.x-at.x)*(q.position.x-at.x)+(p.position.y-at.y)*(q.position.y-at.y)<0
      if opposite and exposure.dist2(at,p.position,q.position)<=crossing.beside^2 then
        local d,on=dist2(p.position,q.position),0
        for k,t in ipairs(turrets) do
          if k~=i and k~=j and off_line(t.position,p.position,q.position)<=crossing.beside then on=on+1 end
        end
        if not most or on>most or on==most and d<shortest then a,b,shortest,most=p.position,q.position,d,on end
      end
    end
  end
  if not a then return point(at),back end
  local length=math.sqrt(shortest)
  local best,clear
  for d=0,length,2 do
    local p={x=a.x+(b.x-a.x)*d/length,y=a.y+(b.y-a.y)*d/length}
    local c=clearance(p,turrets)
    if not best or c>clear or c==clear and dist2(p,at)<dist2(best,at) then best,clear=p,c end
  end
  local n={x=(a.y-b.y)/length,y=(b.x-a.x)/length}
  if (from.x-best.x)*n.x+(from.y-best.y)*n.y<0 then n={x=-n.x,y=-n.y} end
  return best,n
end

-- The seen turrets of the wave that stand and whose reach comes within 24 tiles of the
-- point: those its push at a breach there goes past.
local function standing_near(wave,p)
  local list={}
  for _,d in ipairs(planned(wave)) do
    if not d.destroyed and dist2(d.position,p)<=(NEAR+d.reach)^2 then list[#list+1]=d end
  end
  return list
end

-- The witness's move: push, or the side it widens the breach to. It pushes with at least
-- half its dispatch slots and 2 slots per seen turret around the breach, through the reach
-- of one of the turrets its push goes past (standing_near) at most; with no seen turret
-- around it always pushes.
function breach.move(wave,entry)
  local left,right=sides(wave,entry)
  if left+right==0 then return 'push' end
  local turrets=standing_near(wave,entry.position)
  local at=passage(entry.position,wave.staging or wave.origin,entry.type,turrets)
  local covering=0
  for _,t in ipairs(turrets) do
    if turret_cover.off(t,at)<=0 then covering=covering+1 end
  end
  if 2*wave.slots>=(wave.dispatch_slots or wave.slots) and wave.slots>=breach.push_slots*(left+right) and covering<=1 then
    return 'push'
  end
  return left>0 and (right==0 or left<=right) and 'left' or 'right'
end

-- The turrets of the list, in its order, that the base does not know to be gone since they were seen.
local function not_gone(turrets,book)
  local gone,list={},{}
  for _,d in ipairs(book and book.defenses or {}) do gone[d.id]=d.destroyed or d.unconfirmed end
  for _,d in ipairs(turrets) do
    if not (gone[d.id] and gone[d.id]>=d.seen) then list[#list+1]=d end
  end
  return list
end

-- The wave learns the told turrets and how far they were felt to fire: the newer sighting per turret, and a
-- destroyed mark of its own stands unless the kept sighting is newer.
local function learn(wave,turrets,reaches)
  local own=notes.of(wave)
  defences.learn(own,reaches)
  local marks,told={},{}
  for _,d in ipairs(own.defenses) do
    if d.destroyed then marks[d.id]=d.destroyed end
  end
  for i,d in ipairs(turrets) do told[i]=copy(d) end
  own.defenses=bases.merge(own.defenses,told,intel.trip_defenses,'seen',function(row) return row.id end)
  for _,d in ipairs(own.defenses) do
    local mark=marks[d.id]
    if mark and d.seen<=mark then d.destroyed=mark end
  end
end

-- A copy of a wave's breach state for another wave (a split half): every field,
-- its tables copied.
function breach.copy(b)
  local done={}
  for id in pairs(b.done) do done[id]=true end
  return {entry=b.entry,point=point(b.point),from=point(b.from),type=b.type,near=b.near,done=done,pushed=b.pushed,
    own=b.own,dark=b.dark}
end

local function begin(wave,entry,from,tick)
  wave.breach={entry=entry.id,point=point(entry.position),from=point(from),type=entry.type,near=entry.near,done={},dark=entry.dark}
  wave.redirected=tick
  learn(wave,entry.turrets,entry.reaches)
  local own=notes.of(wave)
  own.defenses=not_gone(own.defenses,book_of(storage.fed_combat,wave.base))
end

-- The turrets the wave widens at, in its order: those it sees standing
-- within 24 tiles of its breach that a unit has to do with and has not attacked, by the length of its
-- walk to each from where it stands inside the reach of the other turrets
-- it sees standing, then nearest the breach, then the lower id.
local function widen_order(wave,b)
  local list,all={},{}
  for _,d in ipairs(planned(wave)) do
    if not d.destroyed then
      all[#all+1]=d
      if not b.done[d.id] and defences.reaches_units(d.name) and dist2(d.position,b.point)<=NEAR^2 then list[#list+1]=d end
    end
  end
  local from=point(wave.group.position)
  local cost={}
  for _,t in ipairs(list) do
    local others={}
    for _,d in ipairs(all) do
      if d.id~=t.id then others[#others+1]=d end
    end
    cost[t.id]=exposure.length(others,{from,t.position})
  end
  table.sort(list,function(p,q)
    if cost[p.id]~=cost[q.id] then return cost[p.id]<cost[q.id] end
    local dp,dq=dist2(p.position,b.point),dist2(q.position,b.point)
    if dp~=dq then return dp<dq end
    return p.id<q.id
  end)
  return list
end

-- The point 32 tiles behind the breach along the approach. Without an approach (the wave
-- came from the breach itself) the breach.
local function inward(b)
  local u=across(b.from,b.point)
  if not u then return point(b.point) end
  return {x=b.point.x+u.x*INWARD,y=b.point.y+u.y*INWARD}
end

-- The goal of the wave's target, nil for a turret, which a march without a card ends at as
-- well: it stands on the line and not behind it. Nil also before a dark place where the wave saw its target gone: that
-- was the pole whose fall darkened it.
local function goal_of(wave)
  local t=wave.target
  local gone=wave.breach.dark and t and t.card and (notes.of(wave).missing or {})[t.card.id]
  if not t or gone or t.kind=='breach' or t.card and t.card.reach or t.kind=='trail' and not t.card then return end
  return t.goal
end

-- Whether the point lies behind the breach, seen along its approach; never without one.
local function behind(b,g)
  local u=across(b.from,b.point)
  return u~=nil and (g.x-b.point.x)*u.x+(g.y-b.point.y)*u.y>0
end

-- Whether the building stands open to a wave that comes in through the breach: whoever saw it saw no gun over it, which
-- a card that nobody could read does not say, and none of the turrets fires at it or on the straight way there.
-- One seen silent lately fires at nothing (wave_cards.turrets).
local function stands_open(card,b,turrets)
  return card.guns==0 and turret_cover.exposure(turrets,{b.point,card.position})==0
end

-- Where the wave pushes: its goal, which for a called wave must lie behind the
-- line, else a building it or its base knows within 64 tiles behind it: the first in the order of the razing among
-- those that stand open, or without one the nearest. Else inward. A scout sees far, and the most valuable of what it
-- saw may lie behind many guns. The second value is true for its own goal, the third where nothing is known.
local function push_point(wave,b,tick)
  local goal=goal_of(wave)
  if goal and b.own then return point(goal),true end
  if goal and behind(b,goal) then return point(goal),true end
  local s,cards,open=storage.fed_combat,{},{}
  local turrets=defences.avoidable(wave_cards.turrets(s,wave),defences.wave_reach)
  for _,card in ipairs((wave_cards.known(s,wave))) do
    local d=dist2(card.position,b.point)
    if d<=KNOWN^2 and tick-card.seen<=bases.memory_ticks and behind(b,card.position) then
      cards[#cards+1]=card
      if stands_open(card,b,turrets) then open[#open+1]={card=card,d=d} end
    end
  end
  local best=open[1] and wave_cards.raze_order(open)[1].card or by_distance(cards,b.point)[1]
  if best then return point(best.position) end
  return inward(b),nil,true
end

-- The spot within 4 tiles of the point, on generated ground, where the unit can stand; nil
-- when there is none. Without a unit to measure, the point.
local function ground(name,p)
  if not name then return point(p) end
  local surface=game.surfaces.nauvis
  local q=surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
    and surface.find_non_colliding_position(name,p,STAND,1)
  return q and point(q)
end

-- The place out from the passage where the wave forms up to cross: the first, every 4
-- tiles from 8 to 48 tiles out, or to the need given outside the longest gun of 45 tiles and more, where its largest member can stand (ground) that lies 8
-- tiles, the spread of the group (wave_roster.spread) and the 4 tiles its leg may end aside
-- for ground outside the reach of every turret, so that its members stand 8 tiles outside;
-- else the farthest, where the member can stand if it can.
local function before(at,out,turrets,name,need)
  local p
  local longest=defences.longest(turrets)
  for d=FRONT_NEAR,longest>0 and math.max(FRONT_FAR,math.ceil(longest+need)+3) or FRONT_FAR,4 do
    local raw={x=at.x+out.x*d,y=at.y+out.y*d}
    p=ground(name,raw)
    if p and clearance(p,turrets)>=need then return p end
    p=p or raw
  end
  return p
end

-- The way through the passage: the place before it, and first a place farther out (16, 32
-- or 48 tiles, ties to the nearer) where the largest member can stand and the straight
-- walk to the place before runs longer inside the reach of the turrets than the walk out
-- and back in. A wave nearer to the passage than the place before it goes straight through.
local function way_through(wave,at,out,turrets)
  local from,name=wave.group.position,roster.largest(wave)
  local start=before(at,out,turrets,name,MARGIN+roster.spread(wave)+STAND)
  if dist2(from,at)<=dist2(start,at) then return {at} end
  local way,least={start,at},exposure.length(turrets,{from,start})
  for _,d in ipairs{16,32,48} do
    local p=ground(name,{x=start.x+out.x*d,y=start.y+out.y*d})
    local e=p and exposure.length(turrets,{from,p,start})
    if e and e<least then way,least={p,start,at},e end
  end
  return way
end

-- The way of the wave through its breach, whose approach has a direction.
local function way_to(wave,b)
  local turrets=standing_near(wave,b.point)
  local at,out=passage(b.point,b.from,b.type,turrets)
  return way_through(wave,at,out,turrets)
end

-- The push. A wave that is not inside yet and pushes at a point behind the line goes there
-- through the passage, from a place before it outside the reach of the turrets it knows,
-- going out from the line first where its way along it runs through their reach. The engine
-- paths a group its own way: sent straight at the point, it goes through the wall where that
-- is shorter, or round the wall by a way it took before, and not to the hole.
local function push(wave,tick)
  local b=wave.breach
  b.pushed=true
  local p,own,blind=push_point(wave,b,tick)
  if own then wave.breach_sector=nil end
  return {kind='push',position=p,blind=blind,way=not wave.inside and behind(b,p) and way_to(wave,b) or nil}
end

-- The order to widen the hole at the turret, which counts as attacked from now on. A wave from farther off walks to
-- the place before the passage first, where it is on its march (wave_march): in one attack on an area over the whole way
-- each hit would draw its members off it.
local function widen(wave,t)
  local b=wave.breach
  b.done[t.id]=true
  local way=across(b.from,b.point) and way_to(wave,b) or {}
  way[#way]=nil
  return {kind='widen',position=point(t.position),gun=t.id,way=way}
end

-- The first standing turret in the wave's widen order not yet taken by
-- another wave of the entry (on the side, when one is named); nil when none.
local function free(wave,entry,which)
  local b=wave.breach
  for _,t in ipairs(widen_order(wave,b)) do
    if not entry.assigned[t.id] and (not which or side(b.from,b.point,t.position)==which) then return t end
  end
end

-- The wave's first breach order: the first free turret (on the side, when
-- one is named), else the push.
local function aim(wave,entry,tick,which)
  local t=free(wave,entry,which)
  if t then
    entry.assigned[t.id]=true
    return widen(wave,t)
  end
  return push(wave,tick)
end

-- The witness's order for its move.
function breach.order(wave,entry,tick)
  begin(wave,entry,wave.staging or wave.origin,tick)
  wave.breach.own=true
  local move=breach.move(wave,entry)
  if move=='push' then return push(wave,tick) end
  return aim(wave,entry,tick,move)
end

-- A wave goes to the open entry, called or by its default order (5.2.3): the way its
-- base sends it.
function breach.join(wave,entry,tick)
  begin(wave,entry,wave.group.position,tick)
  wave.way={position=point(entry.position),slots=wave.slots}
  wave.breach_sector=contacts.sector(entry.position)
  return aim(wave,entry,tick)
end

-- The place of the wave's last strike. The attacks on what it left standing (ruling
-- T37-9) name none.
function breach.struck(wave)
  for i=#wave.steps,1,-1 do
    if wave.steps[i].destination then return wave.steps[i].destination end
  end
end

-- The wave's next order after its breach order ended, as its members see it
-- now: the first standing turret of its widen order it has not attacked, then the
-- push, at once for a wave that is inside (ruling T37-11); nil after the push.
function breach.next(s,wave,tick)
  local b=wave.breach
  if b.pushed then return end
  if wave.inside then
    -- Where it knows of nothing it searches on (wave_search), and tears at no walls that stand about.
    local order=push(wave,tick)
    return not order.blind and order or nil
  end
  if notes.of(wave).scanned~=tick then notes.observe(s,wave,tick) end
  local t=widen_order(wave,b)[1]
  if t then return widen(wave,t) end
  return push(wave,tick)
end

-- The wave tears down its own way in, or goes on through it to what it came for (wave_dig).
local function goes_in(wave)
  if not wave.steps[wave.step] then return false end
  for _,step in ipairs(wave.steps) do
    if step.dig then return true end
  end
  return false
end

-- The wave is in focus fire: out at its target with a step ahead that attacks
-- a turret still standing, not a building it razes. What falls just now (dead)
-- stands until its death is reported. So is a wave on its way in (goes_in).
local function suppresses(wave,dead)
  if wave.phase~='dispatched' then return false end
  if goes_in(wave) then return true end
  for i,step in ipairs(wave.steps) do
    if i>=wave.step and step.type=='attack' and not step.raze and step.target_id~=dead
      and seen_turret.find(step.target_id,step) then return true end
  end
  return false
end

-- How far q lies behind p as seen from a point.
local function depth(from,p,q)
  local length=math.sqrt(dist2(from,p))
  return length>0 and ((q.x-p.x)*(p.x-from.x)+(q.y-p.y)*(p.y-from.y))/length or 0
end

-- The holes the base knows at the places that near(position, width) accepts, as
-- {position, width, breach=}: its breaches, the gaps its scouts filed and its traps. The
-- width is 0 where it is not known.
local function known(book,near,tick)
  local list={}
  for _,row in ipairs(open_breaches(book,function(p) return near(p,0) end,tick)) do
    list[#list+1]={position=row.position,width=0,breach=row}
  end
  for _,row in ipairs(book.weak_points or {}) do
    -- Without a span it is an open target, not a gap.
    if row.span>0 and near(row.position,row.span) then list[#list+1]={position=row.position,width=row.span} end
  end
  for _,row in ipairs(book.traps or {}) do
    if near(row.position,0) then list[#list+1]={position=row.position,width=0} end
  end
  return list
end

-- The hole the base of the wave knows and the walk along the points leads through, at
-- most 6 tiles beside its width: the nearest to it (ties to the first), less those the
-- wave saw closed; nil when none.
function breach.led(s,wave,points,tick)
  local base=bases.get(s,wave.base)
  local best,off
  for i=1,base and #points-1 or 0 do
    local from,to=points[i],points[i+1]
    local function on_way(p,width)
      return exposure.dist2(p,from,to)<=(width/2+crossing.beside)^2 and depth(from,p,to)>SPOT
    end
    for _,place in ipairs(known(base.book,on_way,tick)) do
      local d=exposure.dist2(place.position,from,to)
      if not (place.breach and intel.closed(wave.notes or {},place.breach)) and (not best or d<off) then best,off=place,d end
    end
  end
  return best and point(best.position)
end

-- Every slot of a wave that is neither inside nor on its way home, from its adoption on:
-- where it walks (wave.track, line_crossing), judged=true once breach.passed looked at it
-- as it is.
function breach.track(wave)
  local track=wave.track or {}
  wave.track=track
  if crossing.note(track,wave.group.position) then track.judged=nil end
end

-- The places within 30 tiles of the box the wave's track lies in, as a test of a place.
local function around(track)
  local left,right,top,bottom=math.huge,-math.huge,math.huge,-math.huge
  for _,q in ipairs(track) do
    left,right,top,bottom=math.min(left,q.x),math.max(right,q.x),math.min(top,q.y),math.max(bottom,q.y)
  end
  return function(p) return p.x>=left-OFF and p.x<=right+OFF and p.y>=top-OFF and p.y<=bottom+OFF end
end

-- The squared distance from p to the wave's track.
local function off_track(track,p)
  local best=dist2(p,track[1])
  for i=1,#track-1 do best=math.min(best,exposure.dist2(p,track[i],track[i+1])) end
  return best
end

-- The way the wave came in (ruling T37-11, wave.inside), or nil while it is not inside.
-- Its track crossed a line within 30 tiles of a hole it knows: the one it was called to,
-- those of its own notes and those its base knows, the gaps its scouts filed and its
-- traps included. It may learn of the hole long after. The nearest 3 to the track are
-- looked at, the places of fallen turrets after all others: one that stood behind the wall is
-- no hole in it. Of them it came in through the first whose width it crossed the line in;
-- else it is inside through some other hole of that line, which is evidence for none
-- (beside=true). A wave in focus fire is still at the line, but not one that leaves for it
-- now (leaves), which is looked at anew. A breach goes into the wave's notes as it was open
-- now (ruling T37-13).
function breach.passed(s,wave,tick,leaves)
  breach.track(wave)
  local track=wave.track
  if not leaves and (track.judged or suppresses(wave)) then return end
  track.judged=true
  if leaves then track.from=track.from or point(track[#track]) end
  local base,own=bases.get(s,wave.base),notes.of(wave)
  local places,close,off={},around(track),{}
  local function near(p)
    off[p]=close(p) and off_track(track,p)
    return off[p] and off[p]<=OFF^2
  end
  local function add(row,p)
    if near(p) then places[#places+1]={position=p,width=0,breach=row} end
  end
  if wave.breach then add(wave.breach,wave.breach.point) end
  for _,row in ipairs(own.breaches) do add(row,row.position) end
  for _,place in ipairs(base and known(base.book,near,tick) or {}) do places[#places+1]=place end
  for i,place in ipairs(places) do
    local kind=place.breach and place.breach.type
    place.off,place.index,place.turret=off[place.position],i,kind~=nil and not WALLS[kind]
  end
  table.sort(places,function(a,b)
    if a.turret~=b.turret then return b.turret end
    return a.off<b.off or a.off==b.off and a.index<b.index
  end)
  local beside
  for i=1,math.min(#places,LOOKS) do
    local how,at=crossing.of(track,places[i])
    if how=='through' then
      local p,hole=point(places[i].position),places[i].breach
      if hole then own.breaches=intel.merge_breaches(own.breaches,{{position=p,tick=tick,type=hole.type,near=hole.near}}) end
      return {position=point(p),tick=tick,slots=wave.slots}
    end
    beside=beside or how and at
  end
  return beside and {position=beside,tick=tick,slots=wave.slots,beside=true}
end

-- The support group of a chain goes on as the wave: its front is gone. Whether the wave is
-- inside was judged by the front, which may have died behind the hole while the support
-- group never came through, so it is judged anew by the way of that group (its own track,
-- none where the chain formed inside). A group that stands outside goes through the hole
-- after its front, from where it stands, as a called wave does: sent straight on, it would
-- tear at the wall between. Its order, or nil where the wave's own stands. What the front
-- did inside stays with the wave (entered).
function breach.regroup(s,wave,track,tick)
  if not track then return end
  local old=wave.inside
  wave.track,wave.inside=track,nil
  if not old then return end
  if breach.passed(s,wave,tick,true) then
    wave.inside,wave.track=old,nil
    return
  end
  wave.entered=old
  if not wave.breach then
    if old.beside then return end
    local hole
    for _,b in ipairs(notes.of(wave).breaches) do
      if dist2(b.position,old.position)==0 then hole=b end
    end
    wave.breach={point=point(old.position),type=hole and hole.type,near=hole and hole.near or {},done={}}
  end
  wave.breach.from=point(wave.group.position)
  return push(wave,tick)
end

-- The open hole nearest the wave within 24 tiles, among those in its notes and those its
-- base knows: not closed as far as the two know, no trap, and farther than 24 tiles from
-- the given place, if there is one; nil when none.
local function hole_at(s,wave,tick,off)
  local p,base,own=wave.group.position,bases.get(s,wave.base),notes.of(wave)
  local function here(q)
    return dist2(q,p)<=NEAR^2 and not (off and dist2(q,off)<=NEAR^2) and not (base and traps.at(base.book,q))
  end
  local best
  local function add(b)
    if not best or dist2(b.position,p)<dist2(best.position,p) then best=b end
  end
  for _,b in ipairs(own.breaches) do
    if here(b.position) then add(b) end
  end
  for _,b in ipairs(base and open_breaches(base.book,here,tick) or {}) do
    if not intel.closed(own,b) then add(b) end
  end
  return best
end

-- The wave has nothing left to attack: it goes in through the open hole it stands at, 32
-- tiles, unless it is inside or a push was the last it did. Its order, or nil.
function breach.enter(s,wave,tick)
  local hole=not (wave.inside or wave.breach) and hole_at(s,wave,tick)
  if not hole then return end
  wave.breach={point=point(hole.position),from=point(wave.staging or wave.origin),type=hole.type,near=hole.near,done={},pushed=true}
  return {kind='push',position=inward(wave.breach),blind=true}
end

-- The wave can take an order of the breach entry now: waiting at its base or defending a
-- nest of it, on its way
-- to or at its staging point or out at a target, not inside, not in focus fire nor on its way in,
-- and not redirected within 1,800 ticks.
function breach.callable(wave,entry,tick)
  return wave.group.valid and CALLED[wave.phase] and not wave.release_due and not wave.clutch
    and not wave.inside and next(wave.members)~=nil and not (wave.redirected and tick-wave.redirected<WAVE_COOLDOWN)
    and not suppresses(wave,entry.dead) and not goes_in(wave)
end

-- The wave goes through the hole its plan leads through, and what fell lies elsewhere.
local function passes(wave,entry)
  local w=wave.phase=='dispatched' and wave.corridor and wave.corridor.weak_point
  return w and dist2(w.position,entry.position)>NEAR^2 or false
end

-- The entry's call reaches the wave.
local function reached(s,wave,entry,tick,rules)
  return breach.callable(wave,entry,tick) and not trapped(s,wave.base,entry)
    and dist2(wave.group.position,entry.position)<=notes.call_radius[rules.difficulty]^2
    and not (SENT[wave.phase] and hole_at(s,wave,tick,entry.position))
end

-- The next waves the call waits to reach, at most 4: their orders as {wave=, order=}. One
-- that it does not reach any more falls out, and a hole that is closed calls no more.
function breach.calls(s,tick,rules)
  local st,result=storage.fed_breaches,{}
  local call=st and st.calls
  if not call then return result end
  local entry=breach.entry(call.entry)
  if not (entry and open(s,entry.base,entry,tick)) then call.waves={} end
  -- With a large factory they set out one after another: each works out its way.
  while #result<(work.crowded() and 1 or CALLS) and call.waves[1] do
    local wave=storage.fed_waves.records[table.remove(call.waves,1)]
    if wave and reached(s,wave,entry,tick,rules) then result[#result+1]={wave=wave,order=breach.join(wave,entry,tick)} end
  end
  if not call.waves[1] then st.calls=nil end
  return result
end

-- The next queue entry not yet called is processed, at most one per 60 ticks and none
-- while a call goes on: its witness takes its move, and the called waves their orders, the
-- nearest first (breach.calls gives those beyond the first 4 theirs). Returns the orders
-- as {wave=, order=} in that sequence. An entry the witness's base book shows closed takes
-- nobody.
function breach.update(s,tick,rules)
  local st=breach.state()
  local records=storage.fed_waves and storage.fed_waves.records or {}
  local result={}
  prune(st,tick)
  for _,id in ipairs(ordered.keys(records)) do
    if records[id].dark then darken(st,records[id],tick) end
  end
  if st.calls then return breach.calls(s,tick,rules) end
  if st.processed and tick-st.processed<PROCESS then return result end
  local entry
  for _,e in ipairs(st.queue) do
    if not e.called then entry=e break end
  end
  if not entry then return result end
  st.processed,entry.called=tick,tick
  if not open(s,entry.base,entry,tick) then return result end
  local witness_wave=records[entry.wave]
  if witness_wave and breach.callable(witness_wave,entry,tick) and not passes(witness_wave,entry) then
    result[1]={wave=witness_wave,order=(entry.dark and breach.join or breach.order)(witness_wave,entry,tick)}
  end
  local near={}
  for _,id in ipairs(ordered.keys(records)) do
    local wave=records[id]
    if wave~=witness_wave and reached(s,wave,entry,tick,rules) then near[#near+1]={id=id,position=wave.group.position} end
  end
  st.calls={entry=entry.id,waves={}}
  for i,row in ipairs(by_distance(near,entry.position)) do st.calls.waves[i]=row.id end
  for _,row in ipairs(breach.calls(s,tick,rules)) do result[#result+1]=row end
  return result
end

return breach
