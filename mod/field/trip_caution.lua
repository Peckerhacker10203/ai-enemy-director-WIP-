-- The turrets a scouting party knows on its trip, and how far it keeps from them: which it was
-- told of as it left, which it sees, which are gone, and whether a straight walk stays clear.
-- The state is a table with margin and turrets (id, position, reach, arc of a long one, actual where the trip
-- counts with a shorter reach, seeded while the party only heard of it), reaches, how far its base
-- felt turrets to fire (defences), and strayed, the
-- walks the engine led toward a turret (stray): the trip of a trail scout (field.trail) or
-- the caution of any other party.
local defences=require('compat.defences')
local bases=require('field.bases')
local plane=require('field.plane')
local exposure=require('field.walk_exposure')
local turret_cover=require('field.turret_cover')
local lost_routes=require('field.lost_routes')
local line_notes=require('field.line_notes')
local units=require('campaign.brood_units')
local trip_caution={}

local point,dist2,slack=plane.point,plane.dist2,plane.slack
local margin,wide_margin,cluster=turret_cover.margin,turret_cover.wide_margin,turret_cover.cluster
-- What stands within 36 tiles of the nest is near home.
trip_caution.near_home=36
-- A trip keeps 128 turrets when a scout carries it, which sees far, any other party 64.
local turret_guard,scout_guard=64,128
function trip_caution.guard(unit) return units.is_scout(unit.name) and scout_guard or turret_guard end
-- A walk is over once the group's centre or the scout comes within 4 tiles of a reach, and for a
-- party that only passes by within 6: both go up to 4.5 tiles from one update to the next. A
-- trail follows a line for minutes, 8 tiles off, and 6 brought it nothing (2.1.28, 72 trails and
-- escorts: none in a reach with either, home in time 67 with 4 tiles and 64 with 6). The
-- same walk is one to within 8 tiles of the same place from within 8 tiles of the same spot.
-- A trip remembers its 16 newest.
local led_room,passing_room,same_way,kept_strays=margin/2,6,8,16
trip_caution.same_way=same_way

-- How often the way home has changed for want of progress (progress).
function trip_caution.changes(t) return t.homing and t.homing.changes or 0 end

-- The trip counts with a shorter reach of a turret near its nest, and remembers
-- the actual one.
function trip_caution.cut_reach(turret,reach)
  if reach<turret.reach then turret.reach,turret.actual=reach,turret.reach end
end

-- How far the trip keeps from a turret it knows: reach + the trip's margin, and
-- never less than the actual reach. After the third change of the way home it
-- keeps half the margin from the actual reach. On the last walk, to a nest nearer
-- to the turret than that, it keeps as far off as the nest itself stands: else
-- that walk would never be clear.
function trip_caution.kept(t,turret,home)
  local actual=turret.actual or turret.reach
  local off=math.max(turret.reach+t.margin,actual)
  local homing=t.homing
  if homing and homing.changes and homing.changes>=3 then off=math.min(off,actual+t.margin/2) end
  return home and math.min(off,math.sqrt(dist2(home,turret.position))) or off
end

-- A walk is acceptable while its straight path and endpoint stay that far from
-- every turret the trip knows. On the perimeter, and for a scout inside a
-- margin as it leaves (leaving) or on its way home, a walk that starts closer
-- may only lead away: it never comes closer than where it starts.
local function closes(t,turret,from,to,retreat,home)
  local limit=trip_caution.kept(t,turret,home)^2
  if retreat or t.leaving then limit=math.min(limit,dist2(from,turret.position)) end
  local d=exposure.aimed2(turret,from,to,t.margin)
  return d~=nil and d<limit-slack
end
function trip_caution.keeps_off(t,from,to,retreat,home)
  for _,turret in ipairs(t.turrets) do
    if closes(t,turret,from,to,retreat,home) then return false end
  end
  return true
end

-- The straight walk keeps off the turrets, and the engine did not lead the party astray on it.
function trip_caution.clear(t,from,to,retreat,home)
  for _,walk in ipairs(t.strayed or {}) do
    if dist2(walk.from,from)<=same_way^2 and dist2(walk.to,to)<=same_way^2 then return false end
  end
  return trip_caution.keeps_off(t,from,to,retreat,home)
end

-- The engine leads a group round trees, cliffs and water by a way that nobody judged: its
-- centre goes ahead, and the scout runs after it. True when one of the places lies within 4
-- tiles (t.room) of the reach of a turret the party knows, and more than a tile nearer to it than the
-- start and the end of the walk. One on its dash (way_home) goes through reaches knowingly.
function trip_caution.astray(t,places,from,to)
  if t.dash then return false end
  for _,turret in ipairs(t.turrets) do
    local p=turret.position
    local limit=math.min((turret.actual or turret.reach)+(t.room or led_room),math.sqrt(math.min(dist2(from,p),dist2(to,p)))-1)
    for _,place in ipairs(places) do
      if limit>0 and dist2(place,p)<limit^2 and turret_cover.aims(turret,place,t.room or led_room) then return true end
    end
  end
  return false
end

-- The walk from here to there led astray: the trip does not take it again.
function trip_caution.stray(t,from,to)
  t.strayed=t.strayed or {}
  table.insert(t.strayed,1,{from=point(from),to=point(to)})
  t.strayed[kept_strays+1]=nil
end

-- What closes the trail's way: the place of the first turret, or of the one it already walks
-- past, and whether one outside that turret's cluster closes it too. Two make a line.
function trip_caution.closing(t,from,to)
  local first,line=t.aside and t.aside.past,false
  for _,turret in ipairs(t.turrets) do
    if closes(t,turret,from,to) then
      first=first or turret.position
      line=line or dist2(turret.position,first)>=cluster^2
    end
  end
  return first,line
end

-- Nearer to a known turret than the trip keeps off the last walk.
function trip_caution.inside(t,p)
  for _,turret in ipairs(t.turrets) do
    if dist2(turret.position,p)<trip_caution.kept(t,turret)^2-slack and turret_cover.aims(turret,p,t.margin) then return true end
  end
  return false
end

-- Within 4 tiles (t.room) of the reach of a known turret, which the trip never walks along.
function trip_caution.close_by(t,p)
  for _,turret in ipairs(t.turrets) do
    local off=math.min((turret.actual or turret.reach)+(t.room or led_room),trip_caution.kept(t,turret))
    if dist2(turret.position,p)<off^2-slack and turret_cover.aims(turret,p,t.room or led_room) then return true end
  end
  return false
end

-- What the base tells a party as it leaves (spec 5.7.2): its defense
-- sightings of the last 36,000 ticks that no unit saw destroyed or gone,
-- because turrets rarely move. They are seeded until the trip sees them. One
-- the party does not see standing as it leaves counts only while its reach +
-- the margin lies below how far its look around reached, seen: kept off farther than it sees,
-- the party could never find it gone. A gun no scout can keep out of closes nothing.
function trip_caution.known(book,tick,unit,margin,seen)
  local list,radius,standing={},seen and seen.radius or units.sight(unit),seen and seen.standing or {}
  local limit=defences.scout_reach(units.gun_sight(unit))
  for _,d in ipairs(book and defences.avoidable(defences.felt(book.defenses or {},book.reaches),limit) or {}) do
    if bases.standing(d) and d.seen<=tick and tick-d.seen<=bases.memory_ticks
        and (standing[d.id] or d.reach+margin<radius) then
      list[#list+1]={id=d.id,position=point(d.position),reach=d.reach,arc=turret_cover.scout_arc(d),seeded=true}
    end
  end
  return list
end

-- The turrets nearest the straight route, as many as the unit's trip keeps, the nearest first
-- (ties: the lower unit number), so new sightings push out the farthest.
function trip_caution.along(turrets,from,to,unit)
  local off={}
  for _,turret in ipairs(turrets) do off[turret.id]=exposure.dist2(turret.position,from,to) end
  table.sort(turrets,function(a,b)
    if off[a.id]~=off[b.id] then return off[a.id]<off[b.id] end
    return a.id<b.id
  end)
  for i=#turrets,trip_caution.guard(unit)+1,-1 do turrets[i]=nil end
  return turrets
end

-- The party takes along how far its base felt turrets to fire.
function trip_caution.told(t,book)
  for name,row in pairs(book and book.reaches or {}) do
    t.reaches=t.reaches or {}
    t.reaches[name]=row
  end
end

-- The sightings of a scan that a scout with its sight can keep out of, with the reach that its base or
-- the party itself felt.
function trip_caution.avoidable(t,notes,defenses)
  return defences.felt(defences.avoidable(defenses,defences.scout_reach(defenses.sight)),t.reaches,notes.reaches)
end

-- Over the limit of a scout's trip those with the most room between the scout and their
-- reach go: a far look brings more than it keeps, and the gun beside the scout must stay.
local function keep_nearest(turrets,from,limit)
  local rows={}
  for i,turret in ipairs(turrets) do
    rows[i]={turret=turret,room=math.sqrt(dist2(from,turret.position))-(turret.actual or turret.reach)}
  end
  table.sort(rows,function(a,b) return a.room<b.room or a.room==b.room and a.turret.id<b.turret.id end)
  for i=1,#turrets do turrets[i]=i<=limit and rows[i].turret or nil end
end

-- Every turret of the list that the scan saw joins a caution list with its reach, the last one
-- first. The newest sightings are kept, or those nearest to a scout (scan.from), within the limit of
-- the trip. True when a turret not on the list joined it.
local function note_turrets(turrets,defenses,scan)
  local seen,old,joined={},{},false
  for _,d in ipairs(defenses) do seen[d.id]=true end
  for i,turret in ipairs(turrets) do
    if seen[turret.id]==nil then old[#old+1]=turret else seen[turret.id]='known' end
    turrets[i]=nil
  end
  for i=#defenses,1,-1 do
    local d=defenses[i]
    turrets[#turrets+1]={id=d.id,position=point(d.position),reach=d.reach,arc=scan.from and turret_cover.scout_arc(d)}
    joined=joined or seen[d.id]~='known'
  end
  for _,turret in ipairs(old) do turrets[#turrets+1]=turret end
  local limit=scan.kept or turret_guard
  if scan.from and #turrets>limit then keep_nearest(turrets,scan.from,limit) end
  for i=#turrets,limit+1,-1 do turrets[i]=nil end
  return joined
end

-- A trip that stayed as far off a turret near its own nest as off any other would
-- find no way out or back: within 36 tiles of the nest it keeps half the margin,
-- and from no turret more than the nest itself lies off.
local function near_nest(t,turret,home)
  local off=math.sqrt(dist2(turret.position,home))
  trip_caution.cut_reach(turret,math.min(off<=trip_caution.near_home and turret.reach-t.margin/2 or turret.reach,off-t.margin))
end
function trip_caution.goes_home(t,home)
  for _,turret in ipairs(t.turrets) do
    if not turret.actual then near_nest(t,turret,home) end
  end
end

-- The party takes over the turrets of a scan. One on its dash (way_home) works out its way anew for a new one. A wave on the march has no nest to return to.
function trip_caution.sight(notes,scan,home)
  local t=notes.trail or notes.caution
  local defenses=trip_caution.avoidable(t,notes,scan)
  if note_turrets(t.turrets,defenses,scan) and t.dash then t.dash.anew=true end
  if #defenses>0 then line_notes.drop_ends(notes.line_ends,t.turrets) end
  if not home then return end
  local fresh={}
  for _,d in ipairs(defenses) do fresh[d.id]=true end
  for _,turret in ipairs(t.turrets) do
    if fresh[turret.id] then near_nest(t,turret,home) end
  end
end

-- The turret is gone: it leaves the trip, which plans its way anew.
function trip_caution.forget(t,id)
  for i,turret in ipairs(t.turrets) do
    if turret.id==id then
      table.remove(t.turrets,i)
      t.reopened=true
      return
    end
  end
end

-- The seeded turrets whose spot lies where the observer's turret scan looked and that it
-- does not show leave the trip (spec 5.7.2). A full scan shows no
-- spot empty.
function trip_caution.drop_missing(t,unit,defenses)
  if defenses.blind then return end
  local gone,radius={},defenses.radius or units.sight(unit)
  for _,turret in ipairs(t.turrets) do
    if turret.seeded and not defenses.standing[turret.id] and dist2(unit.position,turret.position)<=radius^2 then
      gone[#gone+1]=turret.id
    end
  end
  for _,id in ipairs(gone) do trip_caution.forget(t,id) end
end

-- Caution for every other scouting party that carries a scout (R79): the
-- trail's margin and segment clearance against the turrets it has seen on
-- the trip and those its base knows, those nearest the straight route
-- (spec 5.7.2). The margin widens to 16 when every heading has a recent lost
-- route. seen is what the carrier sees as it leaves.
function trip_caution.of_party(book,tick,unit,to,seen)
  local recent,open=lost_routes.recent(book.lost_routes,tick),false
  for i=0,11 do open=open or not lost_routes.avoids(recent,i*30) end
  local t={margin=open and margin or wide_margin,room=passing_room}
  trip_caution.told(t,book)
  t.turrets=trip_caution.along(trip_caution.known(book,tick,unit,t.margin,seen),unit.position,to,unit)
  return t
end
-- The caution of a party without a base's scout: the turrets its base knows to stand.
function trip_caution.of_base(book)
  local t={margin=margin,room=passing_room,turrets={}}
  for _,d in ipairs(book and defences.planned(book) or {}) do
    if bases.standing(d) then t.turrets[#t.turrets+1]=d end
  end
  return t
end
function trip_caution.party_sight(notes,scan)
  local t=notes.caution
  return note_turrets(t.turrets,trip_caution.avoidable(t,notes,scan),scan)
end
-- A party that stands inside a margin may walk out of it.
function trip_caution.way_clear(t,from,to) return trip_caution.clear(t,from,to,trip_caution.inside(t,from)) end

-- The point a cautious party observes its goal from: the goal itself when
-- the straight walk to it stays clear, otherwise the farthest point on that
-- line it can still walk to clear, to half a tile.
function trip_caution.stand_off(t,from,to)
  if trip_caution.way_clear(t,from,to) then return point(to) end
  local low,high=0,1
  local length=math.sqrt(dist2(from,to))
  while (high-low)*length>0.5 do
    local mid=(low+high)/2
    if trip_caution.way_clear(t,from,{x=from.x+(to.x-from.x)*mid,y=from.y+(to.y-from.y)*mid}) then low=mid else high=mid end
  end
  return {x=from.x+(to.x-from.x)*low,y=from.y+(to.y-from.y)*low}
end

return trip_caution
