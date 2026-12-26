-- Field notes belong to the animal carrying them. A nest stores only coordinates
-- and dated observations, never remote LuaEntity handles.
local contacts = require("field.contact_map")
local groups = require("field.recruitment")
local survey=require('field.industry_survey')
local funnel=require('field.funnel')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local registry=require('field.nest_registry')
local trail=require('field.trail')
local turret_cover=require('field.turret_cover')
local lost_routes=require('field.lost_routes')
local dead_ends=require('field.dead_ends')
local line_notes=require('field.line_notes')
local trip_caution=require('field.trip_caution')
local trail_legs=require('field.trail_legs')
local perimeter=require('field.perimeter')
local way_home=require('field.way_home')
local brood=require('campaign.brood')
local budget=require('campaign.wave_budget')
local deaths=require('campaign.death_memory')
local kinds=require('campaign.mission_kinds')
local ordered=require('field.ordered')
local intel = {}
local fresh_ticks, report_ticks, search_ticks, memory_ticks = 1800, bases.report_ticks, 3600, bases.memory_ticks
-- Trip guards are technical bounds, never a reason to turn home. book_cards
-- bounds the book's current cards and its older ones alike.
local trip_cards, trip_defenses, book_cards, book_defenses, searches_per_base = 24, 64, 12, 256, 2
-- The turrets a scout's far look reads at most, and the buildings that one tells it of for the first time. Between
-- two looks for buildings it walks 16 tiles.
local far_defenses,far_cards,far_step=256,12,16
-- A book and a trip hold their 16 newest breaches of walls and gates and their
-- 16 newest of turrets. A wall breach stands for its line 24 tiles around.
local kept_breaches,breach_gap=16,24
-- A turret whose reach comes this near a walk is one a way round may meet.
local way_margin=24
-- A base asks this many others for open targets, until told ones fill half of its cards it still goes by.
local asked_bases,told_cards=8,book_cards/2
-- The look an admin asked for waits so long for a scout.
local ordered_ticks=18000
-- A messenger tells of the turrets this near the building it reports, and of those that reach it.
local guard_radius=48
-- A book remembers the 32 cards it heard gone last.
local kept_vanished=32
-- A wave's notes keep the trip bounds when two waves merge.
intel.trip_cards,intel.trip_defenses=trip_cards,trip_defenses
-- Dated notebook lists keep their newest records within these limits.
local dated={{'defenses',book_defenses},{'visits',12},{'radars',8},{'overdue_scouts',4},
  {'weak_points',8},{'line_ends',line_notes.kept_ends},{'lost_routes',8},{'dead_ends',dead_ends.kept}}
local kept={}
for _,list in ipairs(dated) do kept[list[1]]=list[2] end
local directions = {{x=1,y=0},{x=0,y=1},{x=-1,y=0},{x=0,y=-1}}
local weapons=require('compat.weapons')
local defences=require('compat.defences')
local industry=weapons.facility_roles
local purpose=require('field.target_purpose')
local arrival=require('field.arrival')
local traps=require('field.traps')
local work=require('campaign.work_phases')
local walker=require('field.walker')

local function point(p) return {x=p.x,y=p.y} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function chunk(p) return {x=math.floor(p.x/32),y=math.floor(p.y/32)} end
local function key(p) return math.floor(p.x/32)..","..math.floor(p.y/32) end
local function learning(rules)
  if rules and rules.experience~=nil then return rules.experience end
  local switch=settings and settings.global and settings.global["fed-experience"]
  return not switch or switch.value
end

-- What scouts deliver belongs to the nest's base (bases.book). Readings taken
-- at the nest's own position stay with the nest: its pollution and its alarm
-- pace.
local function readings(s,n)
  if not contacts.is_nest(n) then return end
  local entry=s.nests[s.index[n.unit_number] or 0]
  if not entry or entry.nest~=n then return end
  entry.readings=entry.readings or {}
  return entry.readings
end

local function record(list,item,limit)
  for i,old in ipairs(list) do
    if old.id==item.id then
      if old.seen>=item.seen then return false end
      table.remove(list,i)
      break
    end
  end
  table.insert(list,1,item)
  if #list>limit then table.remove(list) end
  return true
end

local function get(list,id)
  for _,item in ipairs(list) do if item.id==id then return item end end
end
local function by_id(row) return row.id end

local function clone(row)
  local copy={}
  for k,v in pairs(row) do copy[k]=v end
  return copy
end

local live=contacts.acts

local function generated(surface,p)
  return not surface.is_chunk_generated or surface.is_chunk_generated(chunk(p))
end

-- Order dated cards as seen from one point. The card a trip was sent for leads;
-- those in the set of lured cards come last.
local function ranked(cards,from,wanted,lured)
  local rows={}
  for _,card in ipairs(cards) do
    rows[#rows+1]={card=card,id=card.id,risk=card.risk,purpose_rank=card.purpose_rank or 0,
      distance=dist(from,card.position),lure=lured and lured[card.id]}
  end
  table.sort(rows,function(a,b)
    if wanted and (a.id==wanted)~=(b.id==wanted) then return a.id==wanted end
    return contacts.rank_sighting(a,b)
  end)
  local result={}
  for i,row in ipairs(rows) do result[i]=row.card end
  return result
end

-- Dated cards in the order a trip keeps them, as seen from the point, with the
-- lures its base knows.
function intel.rank_cards(cards,from,lures) return ranked(cards,from,nil,contacts.lured(cards,lures)) end

-- Drop the lowest-ranked cards beyond the limit, last of all those held by id and the
-- gun that shells a nest of the base (intel.shelled), which has one at most. The rest keep
-- their order.
local function keep_best(cards,from,limit,lured,held)
  while #cards>limit do
    local order=ranked(cards,from,nil,lured)
    local worst=order[#cards]
    for i=#order,1,-1 do
      if not (order[i].shelled or held and held[order[i].id]) then worst=order[i] break end
    end
    for i,card in ipairs(cards) do
      if card==worst then table.remove(cards,i) break end
    end
  end
end

local function is_wall(kind) return kind=='wall' or kind=='gate' end

local function away(outside_home,e) return not outside_home or dist(outside_home,e.position)>trip_caution.near_home^2 end

-- The dated sighting of a turret with the profile, silent when it shows that it cannot fire (defences.silent), a stranger
-- when it belongs to no players (contacts.of_players): a danger on the way, but no target.
local function sighted(e,p,tick)
  local quality=e.quality
  local reach=defences.reach(p,e.name,quality and quality.range_multiplier)
  return {id=e.unit_number,name=e.name,type=e.type,position=point(e.position),
    reach=reach,quality=quality and quality.name,
    arc=weapons.edges(p,e.direction),dead=reach>0 and defences.dead(p) or nil,
    silent=defences.silent(e) and tick or nil,stranger=not contacts.of_players(e.force) or nil,seen=tick}
end

-- That of a turret that just hit somebody: whatever sign it shows, it fires.
local function firing(e,p,tick)
  local sighting=sighted(e,p,tick)
  sighting.silent=nil
  return sighting
end

-- An empty scan of the unit: from where it looks, how far it sees turrets at best (sight), which
-- decides what it can keep out of, and how many its trip keeps.
local function scan_from(unit)
  return {standing={},from=point(unit.position),sight=units.gun_sight(unit),kept=trip_caution.guard(unit)}
end

-- The turret scan from the scout's own position: every offensive turret in
-- view becomes a dated defense sighting with the reach a walking unit meets
-- (none for vanilla artillery, nor for a turret that is no weapon), how near to it it cannot fire (dead), and the name of its quality, which its health
-- depends on. A full scan marks the sightings blind. Standing names every turret the
-- scan found, and radius how far it looked: as far as the unit sees everything.
-- Given the notes of a scout's trip it looks as far as that sees turrets, and one the notes
-- hold costs a look at its number and its sign and no more: its sighting is dated anew. One in view that does not turn all around
-- is read again, as a player may have turned it.
-- Returns the sightings and the turrets themselves.
local function turret_scan(unit,tick,notes)
  local defenses,held=scan_from(unit),{}
  defenses.radius=notes and defenses.sight or units.sight(unit)
  local turrets=contacts.turrets(unit,defenses.radius,notes and far_defenses or trip_defenses)
  defenses.blind=turrets.blind
  local look,view=contacts.look_from(unit,defenses.radius),units.sight(unit)^2
  for _,d in ipairs(notes and notes.defenses or {}) do
    if not (d.arc and dist(defenses.from,d.position)<=view) then held[d.id]=d end
  end
  for _,e in ipairs(turrets) do
    local id=e.unit_number
    local row=held[id]
    defenses.standing[id]=true
    if row then
      if dist(defenses.from,row.position)<=defenses.radius^2 then
        row.seen,row.silent=tick,defences.silent(e) and tick or nil
        defenses[#defenses+1]=row
      end
    else
      local p=contacts.in_look(look,e) and weapons.of(e)
      if p and p.offensive then defenses[#defenses+1]=sighted(e,p,tick) end
    end
  end
  return defenses,turrets
end

-- The turrets a party knows of from where it is, read once in an update: as far as a scout sees turrets, and the 40 tiles in
-- view for everybody else and where that far look is so full that it may miss the gun beside the scout.
-- Returns what turret_scan does.
local function read_guns(notes,unit,tick)
  if units.gun_sight(unit)>units.sight(unit) then
    local defenses,turrets=turret_scan(unit,tick,notes)
    notes.dense=defenses.blind
    if not defenses.blind then return defenses,turrets end
  end
  return turret_scan(unit,tick)
end

-- Whether a party looks out for turrets at this update beside its full inspections. A scout
-- looks far at the end of a walk and once in 30 ticks. It runs 9 tiles meanwhile at most, so it sees every gun
-- of up to 83 tiles while it still is outside its reach + 8. While its last far look was full, and with every
-- other carrier, the 40 tiles in view are read every 15 ticks: at 0.30 tiles per tick a turret is seen at
-- most 4.5 tiles inside them, outside the reach of any turret up to 35 tiles. Where trips take turns it looks in each of its
-- own.
local function looks_out(notes,unit,tick,arrived)
  return arrived or tick%30==0 or work.crowded() or tick%15==0 and (units.gun_sight(unit)<=units.sight(unit) or notes.dense)
end

-- The scan without the turrets within 36 tiles of the home; standing still names them.
local function without_home(defenses,home)
  local list={standing=defenses.standing,from=defenses.from,sight=defenses.sight,kept=defenses.kept,radius=defenses.radius,blind=defenses.blind}
  for _,d in ipairs(defenses) do if away(home,d) then list[#list+1]=d end end
  return list
end

-- The dated card of a building, without what covers it.
local function card_of(e,unit,tick,origin)
  local rank,evidence=purpose.observe(e,unit)
  return {id=e.unit_number,kind=e.type,name=e.name,position=point(e.position),origin=origin,
    seen=tick,hops=0,trail={origin},health=e.health,max_health=e.max_health,
    force_index=e.force.index,purpose_rank=rank,purpose=evidence}
end

-- One scan from the scout's own position. Each card keeps the defenses seen
-- covering its objective in the same scan. Defenses are no cards: every seen
-- weapon becomes a dated defense sighting of the turret scan. Entities stay
-- out of the notes. A scan too full to show every building is crowded. A
-- building within 36 tiles of home is no card, nor is one that nobody can select or that belongs to no players.
-- Where the turrets were read in this update already (read_guns), that scan serves; those it shows beyond the view
-- count for the buildings in it that they cover.
local function inspect(unit,tick,origin,wanted,observe_shift,outside_home,defenses,turrets)
  local sight=units.sight(unit)
  local seen=contacts.scout_contacts(unit,sight)
  if not defenses then defenses,turrets=turret_scan(unit,tick) end
  -- Every card of the scan is judged against one cover list: the walls and
  -- gates in view and the turrets of the turret scan.
  local look,found,cover,productive=contacts.look_from(unit,sight),{},{},false
  for _,e in ipairs(seen) do
    local kind=contacts.kind_of(look,e)
    if kind.objective and (kind.target or kind.wall) and contacts.in_look(look,e) then
      if kind.wall then cover[#cover+1]=e
      elseif contacts.owned_in(look,e) and away(outside_home,e) then
        if industry[kind.type] and e.status==defines.entity_status.working then productive=true end
        found[#found+1]=e
      end
    end
  end
  for _,e in ipairs(turrets) do
    if contacts.in_look(look,e) then cover[#cover+1]=e end
  end
  local crowded=seen.saturated or #seen>=48
  local rows,partial=found[1] and contacts.cover_rows(look,cover),crowded or #cover>=48
  -- Of those beyond it only the ones that reach into it.
  local beyond=found[1] and defenses.radius>sight and defences.avoidable(defenses,defences.wave_reach) or {}
  local reaching={}
  for _,d in ipairs(beyond) do
    local off=dist(unit.position,d.position)
    if off>sight^2 and off<(sight+d.reach)^2 then reaching[#reaching+1]=d end
  end
  local cards={}
  for _,e in ipairs(found) do
    local card=card_of(e,unit,tick,origin)
    card.productive=productive
    local covering={}
    for _,d in ipairs(reaching) do
      if turret_cover.fires_at(d,card.position) then covering[#covering+1]=d end
    end
    card.front,card.risk,card.guns=contacts.front_in(look,e,rows,partial,covering)
    -- A full scan has room for the complete eight-tile patch around this radar.
    card.isolated=e.type=="radar" and not seen.saturated and #seen<48 and not productive and dist(unit.position,e.position)<=(sight-8)^2
    cards[#cards+1]=card
  end
  defenses.crowded=crowded
  return ranked(cards,unit.position),defenses,observe_shift and survey.shift_note(unit,seen,tick,wanted) or nil
end

-- Every turret the scout sees is a dated defense sighting of its trip. Of more than it keeps those
-- nearest to it go in last and stay.
local function file_defenses(notes,defenses)
  local limit,list=defenses.kept or trip_defenses,defenses
  if defenses.from and #defenses>limit then
    list={}
    for i,d in ipairs(defenses) do list[i]=d end
    table.sort(list,function(a,b)
      local p,q=dist(defenses.from,a.position),dist(defenses.from,b.position)
      return p>q or p==q and a.id>b.id
    end)
  end
  for _,sighting in ipairs(list) do record(notes.defenses,sighting,limit) end
end

-- A turret hit the carrier: the shot shows where it stands and what it is, however far off, so the trip takes
-- it over like one it saw. A trail turns home at any hit (trail.step), and a way home is judged at every
-- update. A party on its way out judges its walk anew (astray), and one shot at by a gun that nobody can keep
-- out of goes home (flees), but a messenger: it is as near to its goal.
function intel.shot_by(op,turret,tick)
  local notes,unit,p=op.field_notes,op.scout,weapons.of(turret)
  if not p.offensive then return end
  local shooter=scan_from(unit)
  shooter[1]=firing(turret,p,tick)
  file_defenses(notes,shooter)
  notes.bearer=unit.unit_number
  local caution=notes.caution
  if notes.trail or caution and notes.stage~='out' then trip_caution.sight(notes,shooter,op.nest.valid and op.nest.position)
  elseif caution then
    if trip_caution.party_sight(notes,shooter) then notes.astray=true end
    notes.flees=op.spec.kind~='relay' and defences.beyond(turret.name,defences.scout_reach(shooter.sight)) or notes.flees
  end
end

-- A turret hit a member of a wave with the notes. True when the newer sighting of the notes and the book had it for
-- silent: the notes know better now.
function intel.fires(notes,book,turret,tick)
  local id=turret.unit_number
  local own,held=get(notes.defenses,id),book and get(book.defenses,id)
  local known=own and not (held and held.seen>own.seen) and own or held
  if not (known and known.silent) then return false end
  if not record(notes.defenses,firing(turret,weapons.of(turret),tick),trip_defenses) then own.silent=nil end
  notes.sightings_changed=true
  return true
end

-- A turret the trip found gone: destroyed when a member saw it die,
-- unconfirmed when its spot was empty. The base learns it on delivery.
local function note_gone(notes,id,mark,tick)
  notes.gone=notes.gone or {}
  table.insert(notes.gone,1,{id=id,mark=mark,tick=tick})
  if #notes.gone>book_defenses then table.remove(notes.gone) end
end

-- The turrets of the book that should stand where the unit's turret scan looked and that it
-- does not show, however long ago they were seen. A full scan shows no spot empty.
function intel.missing_defenses(book,unit,defenses)
  local list,sight,here={},(defenses.radius or units.sight(unit))^2,unit.position
  for _,d in ipairs(defenses.blind and {} or book.defenses) do
    if dist(here,d.position)<=sight and bases.standing(d) and not defenses.standing[d.id] then list[#list+1]=d.id end
  end
  return list
end

-- The book's sighting of a turret seen gone is marked with the tick, unless a
-- newer sighting replaced it. The marks are destroyed and unconfirmed: either
-- keeps it out of the caution of later trips (spec 5.7.2). The books of several bases may hold the same row
-- (intel.ask_guns), so the book gets another one with the mark.
function intel.mark_gone(book,id,mark,tick)
  for i,entry in ipairs(book.defenses) do
    if entry.id==id then
      if entry.seen<=tick then
        local marked=clone(entry)
        marked[mark]=tick
        book.defenses[i]=marked
      end
      return
    end
  end
end

-- A list of breaches, newest first, within its two bounds: walls and gates
-- never push out a turret, nor turrets a wall.
local function bound_breaches(list)
  local result,walls,turrets={},0,0
  for _,b in ipairs(list) do
    if is_wall(b.type) then walls=walls+1 else turrets=turrets+1 end
    if (is_wall(b.type) and walls or turrets)<=kept_breaches then result[#result+1]=b end
  end
  return result
end

local function place(b) return string.format('%.17g,%.17g',b.position.x,b.position.y) end

-- Two lists of breaches as one: the newest first, each place once, with the last
-- time it was open, however many units saw it.
function intel.merge_breaches(into,from) return bound_breaches(bases.merge(into,from,math.huge,'tick',place)) end

-- The holes a unit of the party sees closed (ruling T37-13) leave its notes, and
-- those its base knows are notes.closed={[place]=tick}, until the base is told.
function intel.note_closed(notes,book,unit,tick)
  local own,closed=notes.breaches or {},{}
  for i=#own,1,-1 do
    if own[i].tick<tick and contacts.closed(unit,own[i].position) then table.remove(own,i) end
  end
  for _,b in ipairs(book and book.breaches or {}) do
    local known=intel.closed(notes,b)
    closed[place(b)]=known or contacts.closed(unit,b.position) and tick or nil
  end
  notes.closed=next(closed) and closed
end

-- The tick the party saw the breach closed, or nil.
function intel.closed(notes,b)
  local tick=notes.closed and notes.closed[place(b)]
  return tick and b.tick<tick and tick or nil
end

-- The holes a party saw closed leave the holder's breaches.
function intel.close_breaches(holder,notes)
  for i=#(holder.breaches or {}),1,-1 do
    if intel.closed(notes,holder.breaches[i]) then table.remove(holder.breaches,i) end
  end
end

-- A turret the base knows to stand covers the place.
local function guarded(book,p)
  for _,d in ipairs(defences.planned(book)) do
    if bases.standing(d) and turret_cover.covered({d},p) then return true end
  end
  return false
end

-- The traps no known turret covers whose whole circle the unit sees, and in which its turret
-- scan, unless it was full, shows none that does, are notes.open_traps={[place]=tick}, until
-- the base is told (intel.open_traps).
function intel.note_open_traps(notes,book,unit,tick,defenses)
  local open,view={},math.max(0,units.sight(unit)-traps.radius)^2
  local seen=defences.avoidable(defenses,defences.wave_reach)
  for _,trap in ipairs(book and book.traps or {}) do
    local p=trap.position
    local id=place(trap)
    open[id]=notes.open_traps and notes.open_traps[id]
    if not defenses.blind and dist(unit.position,p)<=view then
      open[id]=not (turret_cover.covered(seen,p) or guarded(book,p)) and tick or nil
    end
  end
  notes.open_traps=next(open) and open
end

-- What a turret scan of a trip shows of what its base knows: the turrets that are gone
-- leave the trip and are noted, the holes closed again and the traps without a turret too.
local function confirm_defenses(notes,t,book,unit,tick,defenses)
  if t then trip_caution.drop_missing(t,unit,defenses) end
  for _,id in ipairs(intel.missing_defenses(book,unit,defenses)) do
    if not get(notes.gone or {},id) then note_gone(notes,id,'unconfirmed',tick) end
  end
  intel.note_closed(notes,book,unit,tick)
  intel.note_open_traps(notes,book,unit,tick,defenses)
end

-- The traps a party saw without a turret leave the book, unless one it knows covers them.
function intel.open_traps(book,notes)
  line_notes.open_traps(book,function(trap) return notes.open_traps and notes.open_traps[place(trap)] end)
end

-- Breaches reported at the base, by a wave or a scout.
function intel.file_breaches(book,list) book.breaches=intel.merge_breaches(book.breaches,list) end

-- A player defense died in the sight of a party's member (spec 5.2.6). A
-- turret leaves the trip; the loss is a breach in the trip's notes, except of
-- a wall or gate within 24 tiles of one they hold. The breach names the
-- turrets the member saw standing at its spot: they do not stand for one
-- rebuilt there.
function intel.defense_died(op,unit,e,tick)
  local notes,p,kind=op.field_notes,point(e.position),defences.line_type(e)
  notes.breaches=notes.breaches or {}
  if is_wall(kind) then
    for _,b in ipairs(notes.breaches) do
      if dist(b.position,p)<=breach_gap^2 then return end
    end
  else
    note_gone(notes,e.unit_number,'destroyed',tick)
    local t=notes.trail or notes.caution
    if t then trip_caution.forget(t,e.unit_number) end
  end
  table.insert(notes.breaches,1,{position=p,tick=tick,type=kind,near=contacts.standing_at(e,unit)})
  notes.breaches=bound_breaches(notes.breaches)
  notes.bearer=op.scout.unit_number
end

-- The newer sighting of a turret replaces the older, but a mark set after it
-- was made stands. A delivery bounds the book once all of its sightings are in it
-- (bound_defenses).
local function file_defense(book,sighting)
  local old=get(book.defenses,sighting.id)
  if not record(book.defenses,sighting,math.huge) or not old then return end
  for _,mark in ipairs{'destroyed','unconfirmed'} do
    if old[mark] then intel.mark_gone(book,sighting.id,mark,math.max(old[mark],sighting[mark] or 0)) end
  end
end

-- The turrets whose reach, as they were felt to have, comes within 24 tiles of one of the walks, as a set of ids.
local function beside(turrets,reaches,walks)
  local set,left={},defences.felt(turrets,reaches)
  for _,walk in ipairs(walks) do
    for _,d in ipairs(turret_cover.near_walk(left,walk,way_margin)) do set[d.id]=true end
    local rest={}
    for _,d in ipairs(left) do
      if not set[d.id] then rest[#rest+1]=d end
    end
    if not rest[1] then break end
    left=rest
  end
  return set
end

-- The turrets that the book keeps: those beside a straight walk to a card it holds, or beside one of the given walks.
local function kept_guns(book,anchor,walks)
  local all={}
  for _,walk in ipairs(walks or {}) do all[#all+1]=walk end
  for _,card in ipairs(book.cards) do all[#all+1]={anchor,card.position} end
  return beside(book.defenses,book.reaches,all)
end

-- Over its limit a book first lets the turrets go that no longer stand, then those that stand
-- beside none of its walks (kept_guns), then the
-- others, the oldest of each first: a guarded place does not look open because newer
-- reports came in. A fallen turret ends the traps it covered before it goes.
local function bound_defenses(book,anchor,walks)
  local list=book.defenses
  local over=#list-kept.defenses
  if over<=0 then return end
  line_notes.open_traps(book)
  local keeps=kept_guns(book,anchor,walks)
  local function drop(leaves)
    for i=#list,1,-1 do
      if over==0 then return end
      if leaves(list[i]) then
        table.remove(list,i)
        over=over-1
      end
    end
  end
  drop(function(d) return not bases.standing(d) end)
  drop(function(d) return not keeps[d.id] end)
  drop(function() return true end)
end

-- New sightings close the gaps they cover and carry on the lines they belong to.
local function settle_defenses(book,anchor,walks)
  line_notes.close_gaps(book)
  line_notes.close_ends(book)
  bound_defenses(book,anchor,walks)
end

-- A scout keeps every distinct sighting of its trip, the goal of the trip
-- first, then the best under the lures its base knows. The newer sighting of an
-- entity replaces the older. Returns all of them, also those beyond the limit.
local function carry(notes,cards,defenses,home,wanted,lures)
  local merged={}
  for _,card in ipairs(cards) do merged[#merged+1]=card end
  for _,card in ipairs(notes.cards) do
    if not get(cards,card.id) then merged[#merged+1]=card end
  end
  notes.cards={}
  for i,card in ipairs(ranked(merged,home,wanted,contacts.lured(merged,lures))) do
    if i>trip_cards then break end
    notes.cards[i]=card
  end
  file_defenses(notes,defenses)
  return merged
end

-- What a building seen from afar is worth is told by the straight way from the scout to it: the turrets of the same
-- look that reach it (guns), and those that fire on the way there. A front key would see neither. Its risk is
-- on the scale of one: else a building behind many guns would pass for a safer one than the same seen from near.
local function judge_far(card,unit,turrets,look)
  local covering,approach={},{}
  for _,turret in ipairs(turret_cover.near_walk(turrets,{unit.position,card.position},0)) do
    local list=turret_cover.fires_at(turret,card.position) and covering or approach
    list[#list+1]=turret
  end
  card.guns,card.risk=#covering,contacts.far_risk(unit,card.position,covering,approach,look)
end

-- A scout looks for the important buildings of a factory beyond its view, after 16 tiles and once after the end of
-- each walk of its way out, in an update without a full inspection and right after its look for turrets, the
-- scan given: that shows what covers them. Where that was too full to go beyond its view it does not look, as nobody
-- could tell what covers a building there: it would pass for an open one. A messenger does not look either. At most 12 of them are new to its trip in one look,
-- others the next time. One the trip has seen from near keeps what was seen there; one its base has keeps the front
-- that was read there. A card of this look says so (far). Returns the cards of the look and all the trip
-- saw, nil without a look.
local function look_far(op,book,unit,tick,defenses,lures)
  local notes,radius=op.field_notes,math.min(units.building_sight(unit),defenses.radius)
  if radius<=units.sight(unit) or op.spec.kind=='relay' or not work.crowded() and (tick%30~=0 or work.phase(tick)==2) then return end
  local last=notes.looked
  if last and (notes.stage~='out' or dist(last,unit.position)<far_step^2) then return end
  notes.looked=point(unit.position)
  local turrets=defences.felt(defences.avoidable(defenses,defences.wave_reach),book.reaches,notes.reaches)
  local home,origin,cards,held=op.nest.position,op.nest.unit_number,{},{}
  for _,card in ipairs(notes.cards) do held[card.id]=card end
  local look,found,fresh=contacts.look_from(unit,radius),contacts.far_buildings(unit,radius),0
  -- The next look begins with others, so that those a full trip lets go do not hide the rest.
  notes.looks=(notes.looks or 0)+1
  local first=(notes.looks-1)*far_cards
  for i=1,#found do
    local e=found[(first+i-1)%#found+1]
    local card=held[e.unit_number]
    if card and card.far then card.seen=tick
    elseif not card and fresh<far_cards and contacts.in_look(look,e) and dist(unit.position,e.position)>units.sight(unit)^2
        and away(home,e) and not contacts.helper(e) then
      local known=get(book.cards,e.unit_number)
      card,fresh=card_of(e,unit,tick,origin),fresh+1
      card.far,card.front=true,known and known.front
    else card=nil end
    if card then
      judge_far(card,unit,turrets,found)
      cards[#cards+1]=card
    end
  end
  if #cards==0 then return end
  notes.bearer=unit.unit_number
  return cards,carry(notes,cards,{},home,op.spec.contact_id or op.spec.shift_goal,lures)
end

-- Content alone turns a scout home: an unguarded worthwhile objective with a straight
-- way to it, from where the scout stands, that no turret it knows fires on. Behind a line
-- there is always one that no gun covers. A blind scan cannot show that an objective
-- is unguarded, and a turret the trip saw earlier still covers what lies in its reach.
local function worthwhile(cards,defenses,turrets,unit)
  local list={}
  for _,card in ipairs(defenses.blind and {} or cards) do
    if card.guns==0 and card.purpose_rank>=3 and not turret_cover.in_reach(turrets,card.position)
        and turret_cover.free_way(turrets,unit.position,card.position) then list[#list+1]=card end
  end
  return list
end

-- The turrets a party without a trail knows, with those of a scan that it has not taken over yet.
local function known_turrets(notes,defenses)
  local caution=notes.caution or {}
  local list={}
  for _,turret in ipairs(caution.turrets or {}) do list[#list+1]=turret end
  for _,d in ipairs(trip_caution.avoidable(caution,notes,defenses)) do list[#list+1]=d end
  return list
end

-- In the first half of its legs a trail scout turns home only for one of them
-- that is no decoy (spec 5.7.6): of rank 4 or more, or one of three objectives
-- the trip saw within 24 tiles of it, itself included.
local function no_decoy(list,seen)
  for _,card in ipairs(list) do
    if card.purpose_rank>=4 then return true end
    local count=0
    for _,other in ipairs(seen) do
      if contacts.together(card.position,other.position) then count=count+1 end
    end
    if count>=3 then return true end
  end
  return false
end

-- The cards of a scan the notebook lacks, holds stale, or holds changed.
local function news(book,cards,tick)
  local list={}
  for _,card in ipairs(cards) do
    local previous=get(book.cards,card.id)
    if not previous or tick-previous.seen>fresh_ticks or previous.front~=card.front or
        previous.purpose~=card.purpose or previous.health~=card.health then list[#list+1]=card end
  end
  return list
end

local function mark_radar(book,card)
  if not card.productive and not card.isolated then return end
  local sector=key(card.position)
  local old=get(book.radars,sector)
  if old and old.seen>=card.seen then return end
  local previous=old and card.seen-old.seen<=report_ticks and old.count or 0
  record(book.radars,{id=sector,seen=card.seen,count=card.productive and 0 or previous+1},kept.radars)
end

-- The notebook keeps the best 12 current cards as ranked from its base's
-- anchor, and beside them the best 12 older ones up to memory_ticks, which
-- still give a wave its direction (spec 5.2.3). An old card never takes a
-- current one's place, so a fresh card always finds room. A delivery holds the
-- cards it ties to a gap it files (ruling R7): the limit drops others first. So does the building an admin named (book.ordered).
local function bound_cards(book,from,tick,held)
  if book.ordered then
    held=held and clone(held) or {}
    held[book.ordered]=true
  end
  local cards,current,older=book.cards,{},{}
  for _,card in ipairs(cards) do
    local age=tick-card.seen
    if age<=report_ticks then current[#current+1]=card
    elseif age<=memory_ticks then older[#older+1]=card end
  end
  local kept,full={},#current>book_cards or #older>book_cards
  local lured=full and contacts.lured(cards,bases.lures(book,tick))
  for _,set in ipairs{current,older} do
    keep_best(set,from,book_cards,lured,held)
    for _,card in ipairs(set) do kept[card.id]=true end
  end
  for i=#cards,1,-1 do
    if not kept[cards[i].id] then table.remove(cards,i) end
  end
end

-- The cards whose building a unit saw missing from its spot, by card id and
-- tick, leave the list unless they were seen after it.
function intel.drop_cards(cards,missing)
  for i=#cards,1,-1 do
    local gone=missing and missing[cards[i].id]
    if gone and cards[i].seen<=gone then table.remove(cards,i) end
  end
end

-- They leave the book, which remembers the tick: a sighting made before it and
-- reported later does not bring the card back.
function intel.forget_cards(book,missing)
  intel.drop_cards(book.cards,missing)
  for _,id in ipairs(ordered.keys(missing)) do
    book.vanished=bases.merge(book.vanished,{{id=id,seen=missing[id]}},kept_vanished,'seen',by_id)
  end
end

-- Confirm on sight (R87): a vanished building leaves a party's own cards at once. One
-- the base still holds a card of is notes.missing={[card id]=tick}, until the base is told
-- (intel.forget_cards). What the scan of this tick just showed stands; for the rest the
-- spot itself is looked at, because a crowded scan does not show every building.
function intel.confirm(notes,book,unit,tick)
  local shown,missing={},{}
  for _,card in ipairs(notes.cards) do shown[card.id]=card.seen==tick end
  for i=#notes.cards,1,-1 do
    local card=notes.cards[i]
    if not shown[card.id] and contacts.vanished(unit,card) then table.remove(notes.cards,i) end
  end
  for _,card in ipairs(book and book.cards or {}) do
    local known=notes.missing and notes.missing[card.id]
    missing[card.id]=known or not shown[card.id] and contacts.vanished(unit,card) and tick or nil
  end
  notes.missing=next(missing) and missing
end

-- What a full scan of a trip shows of the buildings it knows, carried home by its scout.
local function confirm_trip(notes,book,unit,tick)
  intel.confirm(notes,book,unit,tick)
  if notes.missing then notes.bearer=unit.unit_number end
end

-- Whether the base heard that the building is gone, and the card is no newer than that.
function intel.gone(book,card)
  local gone=get(book.vanished or {},card.id)
  return gone~=nil and gone.seen>=card.seen
end

-- Files the cards in their order, but for those that are no news, and lets the book choose once which of them and of the
-- others it keeps. Returns those it kept.
local function file_cards(book,cards,from,tick,held)
  local filed,stay={},{}
  for _,card in ipairs(cards) do
    if not intel.gone(book,card) and record(book.cards,card,math.huge) then filed[#filed+1]=card end
  end
  if filed[1] then bound_cards(book,from,tick,held) end
  for _,card in ipairs(filed) do
    if get(book.cards,card.id)==card then stay[#stay+1]=card end
  end
  return stay
end

local function file_card(book,card,from,tick,held) return file_cards(book,{card},from,tick,held)[1]~=nil end

-- Delivery at the base dates the card (searchable counts from it). The same
-- sighting delivered again keeps its first delivery.
local function date(book,card,tick)
  local old=get(book.cards,card.id)
  if not (old and old.seen>=card.seen) then card.delivered=tick end
end

local function accept(book,card,learn,from,tick,held)
  date(book,card,tick)
  local stored=file_card(book,card,from,tick,held)
  if stored and learn then mark_radar(book,card) end
  return stored
end

-- A hit on a wall or turret is no card. Defenses only describe cover. A hit
-- is delivered when it is filed at the base.
local function field_hit(book,anchor,n,id,name,kind,position,health,seen,delivered,tick)
  if contacts.role(kind)=='defense' then return end
  file_card(book,{id=id,name=name,kind=kind,impact=true,position=point(position),health=health,
    seen=seen,delivered=delivered,origin=n.unit_number,hops=0,trail={n.unit_number}},anchor,tick)
end

function intel.impact(s,n,target,tick)
  -- A hit on a wall or turret is no card, nor is one on what nobody can select or what belongs to no players.
  if contacts.role_of(target)=='defense' or contacts.helper(target) or not contacts.of_players(target.force) then return end
  local book,base=bases.book(s,n)
  if not book then return end
  field_hit(book,base.anchor,n,target.unit_number,target.name,target.type,target.position,target.health,tick,tick,tick)
  registry.witness(s,n.unit_number,tick)
end

-- A building of players shot at the nest from beyond its sight (a hit at a nest from nearer by is an
-- alarm): the base learns where the shot came from, as a card of the first purpose that its
-- next wave takes in the usual order. The gun itself is all the risk the nest knows of, so
-- the card is marked (shelled) and never an outpost, which would go before every sector.
-- * A base holds one such card, however many guns fire and however often one is set down
--   again: the factory stays in the book, and guns that fire in turns do not turn a wave
--   round on its way. The same gun renews its card, where it stands now, once in 600 ticks.
--   Another gun takes its place when that card is gone, or when the noted one has not fired for
--   3,600 ticks: it may have been taken away.
-- * It goes when a unit saw nothing at its spot, as every card, and 36,000 ticks after the last
--   shot (intel.forget_shooters): a gun without a nest in its range is silent, and still there.
-- * The base that is shot at answers. No relay carries the card, but the bases that a messenger reaches hear of it
--   (intel.hear_shelling), as a report with its hops. Who goes for it, one base at a time, is settled in wave_targets.
-- * It holds how far the gun was from the nest it shot at, the longest such shot (shot_range).
-- base.shelled={id=,tick=,at=} names the gun and its last noted shot, and in a base that only heard of it the base it
-- shot at.
local shelled_ticks,shelled_quiet,shelled_rank,shelled_life=600,3600,5,36000
local shooters={['artillery-wagon']=true}
for _,kind in ipairs(weapons.turrets) do shooters[kind]=true end

local function shooter_card(base)
  local card=get(base.book.cards,base.shelled.id)
  return card and card.shelled and card
end

function intel.shelled(s,event)
  local n,gun,tick=event.entity,event.cause,event.tick
  if not (gun and gun.valid and shooters[gun.type] and gun.unit_number and live(n) and contacts.prey(n,gun))
    or contacts.at_nest(n,gun) or not registry.remember(s,n,tick) then return end
  local book,base=bases.book(s,n)
  if not book then return end
  local noted=base.shelled and shooter_card(base)
  if noted and noted.id~=gun.unit_number then
    -- What shells the base itself counts for more than what it heard of.
    if noted.hops==0 and tick-base.shelled.tick<shelled_quiet then return end
    intel.drop_cards(book.cards,{[noted.id]=noted.seen})
    base.shelled=nil
  end
  if base.shelled and tick-base.shelled.tick<shelled_ticks then return end
  local known=get(book.cards,gun.unit_number)
  local shot_range=math.max(math.sqrt(dist(gun.position,n.position)),known and known.shot_range or 0)
  base.shelled={id=gun.unit_number,tick=tick}
  file_card(book,{id=gun.unit_number,name=gun.name,kind=gun.type,impact=true,position=point(gun.position),health=gun.health,
    max_health=gun.max_health,force_index=gun.force.index,purpose_rank=shelled_rank,purpose='fire on a nest',risk=1,
    shelled=true,shot_range=shot_range,seen=tick,delivered=tick,origin=n.unit_number,hops=0,trail={n.unit_number}},base.anchor,tick)
  registry.witness(s,n.unit_number,tick)
end

-- The guns that shot at no nest for 36,000 ticks leave the books.
function intel.forget_shooters(s,tick)
  for _,base in pairs(s.bases or {}) do
    if base.shelled and tick-base.shelled.tick>=shelled_life then
      local card=shooter_card(base)
      if card then intel.drop_cards(base.book.cards,{[card.id]=card.seen}) end
      base.shelled=nil
    end
  end
end

-- An admin names a building (campaign.admin_orders): the base knows it from now on as if a scout had just brought it home, and it is
-- the first target of its next wave (book.ordered, the id of its card; wave_targets).
function intel.order_strike(s,base,e,tick)
  local book,nest=base.book,bases.nests(s,base)[1]
  local card=card_of(e,nest,tick,nest.unit_number)
  for key,value in pairs(get(book.cards,card.id) or {}) do
    if card[key]==nil then card[key]=value end
  end
  book.ordered=card.id
  bases.forget_unreachable(book,contacts.sector(card.position))
  accept(book,card,false,base.anchor,tick)
end

-- The base forgets its targets, what an admin or a gun made of them, its dead, and what its neighbours told of theirs.
function intel.calm(base)
  base.book.cards,base.book.ordered,base.shelled,base.heard={},nil,nil,nil
  deaths.forget(base.book)
end

local function migrate_hits(entry,book,anchor,n,tick)
  local old=entry.contacts
  if not old then return end
  entry.contacts=nil
  for i=#old,1,-1 do
    local c=old[i]
    if c.seen<=tick and tick-c.seen<=report_ticks then
      -- In 0.2 the only trustworthy saved observations are id, health, x, y
      -- and tick. Even reading c.entity.valid would disclose a later change.
      -- A 0.2 hit was filed at the nest when it was seen.
      field_hit(book,anchor,n,c.id,"reported structure","unknown",{x=c.x,y=c.y},c.health,c.seen,c.seen,tick)
    end
  end
end

-- Frontier waypoints are read from terrain only. The nest cannot see buildings
-- or cliffs there, and a blocked walk is retried later. A generated tile is
-- ground when it does not bar the smallest recruit.
local nearby={}
for y=-4,4 do
  for x=-4,4 do if x*x+y*y<=16 then nearby[#nearby+1]={x=x,y=y} end end
end
table.sort(nearby,function(a,b)
  local da,db=a.x*a.x+a.y*a.y,b.x*b.x+b.y*b.y
  if da~=db then return da<db end
  return a.y<b.y or a.y==b.y and a.x<b.x
end)

local function ground(surface,x,y)
  return generated(surface,{x=x,y=y}) and not walker.barred(surface.get_tile(x,y))
end

-- The frontier point itself, or the centre of the nearest ground tile within
-- four tiles, searched nearest first in a fixed order.
local function walkable(surface,p)
  local x,y=math.floor(p.x),math.floor(p.y)
  for i,o in ipairs(nearby) do
    if ground(surface,x+o.x,y+o.y) then
      if i==1 then return p end
      return {x=x+o.x+.5,y=y+o.y+.5}
    end
  end
end

local function frontier(n,book,own,tick,diagonal)
  local plume
  if diagonal and own.rising and own.pollution then
    for _,visit in ipairs(book.visits) do
      if visit.position and visit.pollution and visit.pollution>own.pollution+1
          and visit.seen<=tick and tick-visit.seen<=1800 and (not plume or visit.pollution>plume.pollution) then
        plume=visit
      end
    end
  end
  local chosen,oldest,alignment
  for k=0,(diagonal and 7 or 3) do
    local offset=diagonal and math.floor(k/2) or k
    local direction=directions[(n.unit_number+offset)%4+1]
    local dx,dy=direction.x*48,direction.y*48
    if diagonal and k%2==1 then
      local next_dir=directions[(n.unit_number+offset+1)%4+1]
      dx,dy=(direction.x+next_dir.x)*34,(direction.y+next_dir.y)*34
    end
    local dest=walkable(n.surface,{x=n.position.x+dx,y=n.position.y+dy})
    if dest then
      local visited=get(book.visits,key(dest))
      local missed=book.overdue_scouts and get(book.overdue_scouts,key(dest))
      local last=visited and visited.seen or -1
      local toward=plume and (dx*(plume.position.x-n.position.x)+dy*(plume.position.y-n.position.y)) or 0
      if (not missed or tick-missed.seen>=3600) and (not visited or tick-last>=900)
        and (not oldest or last<oldest or last==oldest and toward>alignment) then
        chosen,oldest,alignment=dest,last,toward
      end
    end
  end
  return chosen
end

-- A probe that came home or was lost ends the offer for the loss it left for,
-- whatever it saw.
local function probed(book,op)
  if op.spec.kind=='probe' then deaths.look(book,contacts.sector(op.spec.position),op.started) end
end

-- A messenger turned back or was lost: its base sends none to that base again while a
-- report stays current. base.unheard={[base id]=tick}.
local function unreached(s,base,op,tick)
  local there=bases.of(s,op.spec.receiver)
  if not there then return end
  base.unheard=base.unheard or {}
  base.unheard[there.id]=tick
end

local function unheard(base,tick)
  local rows=base.unheard or {}
  for id,failed in pairs(rows) do
    if tick-failed>=report_ticks then rows[id]=nil end
  end
  base.unheard=next(rows) and rows
  return rows
end

-- A reconnaissance trip whose carrier died, or whose deadline passed with the
-- carrier away from home, leaves its base a lost route: the heading and
-- sector the trip was sent toward and the tick. A trail was sent along its
-- first leg; any other trip along the bearing from its origin to its
-- waypoint. The base learns nothing of where or how the carrier was lost. A
-- lost scout or trail carrier also marks the cell it went to as overdue. A
-- lost escort's route is marked escorted: it never calls for another escort,
-- and neither does a later loss within 45 degrees of an escorted route.
function intel.record_loss(s,op,tick)
  local unit,v=op.scout,op.spec
  local alive=unit.valid and op.group.valid and unit.commandable and unit.commandable.parent_group==op.group
  funnel.count(alive and "recon_timeout" or "recon_lost",1,v.kind)
  local t=op.field_notes and op.field_notes.trail
  if t then way_home.finish(op,alive and 'timeout' or 'lost') end
  local base=bases.get(s,op.base)
  local book=base and base.book
  if not book then return end
  if v.kind=='relay' and not (op.field_notes and op.field_notes.delivered) then unreached(s,base,op,tick) end
  local sent=t and t.sent
  local goal=sent and sent.position or v.position
  local heading=sent and sent.heading or math.deg(math.atan2(goal.y-op.origin.y,goal.x-op.origin.x))%360
  probed(book,op)
  book.lost_routes=book.lost_routes or {}
  local escorted=v.kind=='escort' or lost_routes.escorted_near(book.lost_routes,heading,tick)
  table.insert(book.lost_routes,1,{heading=heading,sector=contacts.sector(goal),seen=tick,escorted=escorted or nil})
  if #book.lost_routes>kept.lost_routes then table.remove(book.lost_routes) end
  funnel.count("lost_routes",1,v.kind)
  if not alive and (v.kind=='scout' or v.kind=='trail' or v.kind=='roam') then
    book.overdue_scouts=book.overdue_scouts or {}
    record(book.overdue_scouts,{id=key(goal),seen=tick},kept.overdue_scouts)
  end
end

-- The pursuit names the goal apart from the nest that leaves for it.
local function spec(n,kind,position,suffix)
  return {source="intel",nest=n,kind=kind,position=point(position),id=kind..":"..n.unit_number..":"..suffix,
    pursuit=kind..":"..suffix,limit=1}
end

-- A trip to the position of a known card.
local function card_mission(n,kind,card,suffix)
  local v=spec(n,kind,card.position,suffix)
  v.contact_id,v.seen=card.id,card.seen
  return v
end

-- A delivered card is a wave target (spec 5.2.12, wave_targets): it is no
-- separate mission. Once its delivery is older than search_ticks, a scout
-- may search its position again. Cards from older saves carry no delivery:
-- their sighting counts as their delivery.
local function searchable(card,tick)
  return tick>(card.delivered or card.seen)+search_ticks
end

-- A nest of the base has seen the report before.
local function visited(s,report,base_id)
  for _,id in ipairs(report.trail) do
    local entry=s.nests[s.index[id] or 0]
    if entry and entry.base==base_id then return true end
  end
  return false
end

local function pursued(s,base,pursuit)
  for _,trip in pairs(s.missions or {}) do
    if trip.base==base.id and trip.spec.pursuit==pursuit then return true end
  end
  return false
end

-- Whether a scout of the base is out to look at the card, on a search or a probe.
local function sought(s,base,card)
  for _,trip in pairs(s.missions or {}) do
    if trip.base==base.id and trip.spec.contact_id==card.id then return true end
  end
  return false
end

-- A copy of a gap as the book holds it, for a relay to carry.
local function gap_copy(w)
  return {id=w.id,position=point(w.position),span=w.span,seen=w.seen,far=w.far and point(w.far)}
end

-- The standing turrets the book holds within 48 tiles of the card, or that reach it, the 64
-- nearest to it (ties: the lower unit number).
local function guards(book,card)
  local rows,felt={},defences.felt(book.defenses,book.reaches)
  for i,d in ipairs(book.defenses) do
    local off=dist(d.position,card.position)
    if bases.standing(d) and off<=math.max(guard_radius,felt[i].reach)^2 then rows[#rows+1]={sighting=d,off=off} end
  end
  table.sort(rows,function(a,b) return a.off<b.off or (a.off==b.off and a.sighting.id<b.sighting.id) end)
  local list={}
  for i=1,math.min(trip_defenses,#rows) do list[i]=rows[i].sighting end
  return list
end

-- What goes with a report of the book to another base: the turrets around its building, a
-- copy of the gap it is tied to, as they stand, and how far such turrets were felt to fire.
local function parcel(book,report)
  local gap=report.weak_point and line_notes.find_weak_point(book.weak_points or {},report.weak_point)
  local around=guards(book,report)
  return around,gap and gap_copy(gap),defences.reaches_of(around,book.reaches)
end

-- Relays carry reports only between bases: one relay per report and receiving
-- base, between the closest pair of living members, under the same identity
-- whichever member proposes it. It goes to the nearest base that no messenger failed
-- to reach lately. A report carries the turrets around its building, and one tied to
-- a gap of the book a copy of the gap as it stands (ruling R6). The books are asked
-- first: they answer most questions of a base whose neighbours know its reports.
local function relay(s,base,book,tick,rules)
  local reports={}
  for _,card in ipairs(book.cards) do if tick-card.seen<=report_ticks and card.hops<2 and not card.shelled then reports[#reports+1]=card end end
  if #reports==0 then
    base.links=nil
    return
  end
  local failed,links=unheard(base,tick),{}
  for _,link in ipairs(bases.links(s,base,rules.relay_radius,tick)) do
    if not failed[link.base] then links[#links+1]=link end
  end
  for _,report in ipairs(reports) do
    for _,link in ipairs(links) do
      local copy=get(bases.get(s,link.base).book.cards,report.id)
      if not copy or copy.seen<report.seen then
        local to=link.to
        local pursuit="relay:"..link.base..":"..report.id..":"..report.seen
        if live(to) and not visited(s,report,link.base) and not pursued(s,base,pursuit) then
          local v=spec(link.from,"relay",to.position,to.unit_number..":"..report.id..":"..report.seen)
          v.receiver,v.payload,v.pursuit=to,report,pursuit
          v.guns,v.gap,v.reaches=parcel(book,report)
          return v
        end
      end
    end
  end
end

-- The turrets the book counts as standing and a wave can keep out of.
local function standing(book)
  local list={}
  for _,d in ipairs(defences.planned(book)) do
    if bases.standing(d) then list[#list+1]=d end
  end
  return list
end

local function has_spare(n,rules)
  return groups.capacity(n,1,rules.reserve and 3 or 2)>0
end

-- One draft asks for the same proposals many times: once per origin and again
-- for every eligibility check. A draft memo, made for one draft and one rules
-- table, keeps each nest's proposals, its spare check and each base's relay
-- for that draft. Nothing a proposal reads changes within one draft.
function intel.draft_memo() return {proposals={},spare={},relays={}} end

local function spare_in(spare,n,rules)
  local id=n.unit_number
  if spare[id]==nil then spare[id]=has_spare(n,rules) end
  return spare[id]
end

-- A mission drawn from the base's knowledge leaves from the member nearest
-- its goal that has a recruit to spare, or from the nearest living member when
-- none has one, where the planner can offer breeding instead.
local function origin_for(s,base,position,rules,spare)
  local order={}
  for _,e in ipairs(bases.members(s,base)) do
    if live(e.nest) then order[#order+1]={nest=e.nest,d=dist(e.nest.position,position)} end
  end
  table.sort(order,function(a,b) return a.d<b.d or (a.d==b.d and a.nest.unit_number<b.nest.unit_number) end)
  for _,row in ipairs(order) do
    if spare_in(spare,row.nest,rules) then return row.nest end
  end
  return order[1] and order[1].nest
end

-- The probe after a lost wave (spec 5.2.7): one scout looks at the sector of the
-- freshest loss that no scout has looked at since (death_memory), at its best
-- card, unless a search of that card is out. One probe of a base is out at a
-- time.
local function loss_probe(s,base,ranked,tick,rules,spare)
  if pursued(s,base,"probe") then return end
  local among={}
  for _,card in ipairs(ranked) do
    local sector=contacts.sector(card.position)
    if tick-card.seen<=memory_ticks and not among[sector] then among[sector]=card end
  end
  local sector,lost=deaths.open(base.book,among,tick)
  local card=among[sector]
  local origin=card and not sought(s,base,card) and origin_for(s,base,card.position,rules,spare)
  if not origin then return end
  local v=card_mission(origin,"probe",card,sector..":"..lost)
  v.pursuit="probe"
  return v
end

-- A trail leaves on Medium and above from a nest in the scent list that has
-- a stocked scout. The trail is the nest's own, whatever its base knows. An
-- origin whose chosen trail did not launch offers none for one credit period.
local function scented(s,n,tick,rules)
  local director=storage and storage.fed_director
  if rules.difficulty=='easy' or not director or not brood.take_scout(n) then return false end
  for _,e in ipairs(budget.scent_origins(director,s,tick)) do
    if e.nest==n then return not (e.trail_held_until and tick<e.trail_held_until) end
  end
  return false
end

-- A chosen trail or escort that did not launch holds the trail offers of its
-- origin for one credit period, on the origin's registry entry.
function intel.trail_unlaunched(s,v,tick)
  if not (kinds.follows_trail(v.kind) and v.nest.valid) then return end
  local slot=s.index[v.nest.unit_number]
  local entry=slot and s.nests[slot]
  if entry and entry.nest==v.nest then entry.trail_held_until=tick+budget.income_period end
end

-- A scout roams from the nest the budget chose (budget.roam_nursery), one on the whole map at a
-- time. The trip carries the turn of its base: the direction of the compass it is due for.
local function roam(s,n,book,tick,rules)
  local director=storage and storage.fed_director
  if not (rules.roam and director) or budget.roam_nursery(director,s,tick,rules)~=n or not brood.take_scout(n) then return end
  for _,trip in pairs(s.missions or {}) do if trip.spec.kind=='roam' then return end end
  local entry=s.nests[s.index[n.unit_number]]
  if entry.trail_held_until and tick<entry.trail_held_until then return end
  local v=spec(n,'roam',n.position,'turn:'..(book.roams or 0))
  v.turn,v.tiles,v.pursuit=book.roams or 0,rules.roam.tiles,'roam'
  return v
end

-- An admin asked for a look at a place (s.scout_order={position, tick}): the trip there from the nearest of 8 bases that has somebody
-- to send, or nil. It waits 18,000 ticks for one.
function intel.ordered_scout(s,tick,rules)
  local order=s.scout_order
  if not order then return end
  if tick-order.tick>=ordered_ticks then
    s.scout_order=nil
    return
  end
  for _,base in ipairs(bases.nearest(s,order.position,asked_bases)) do
    local nest=origin_for(s,base,order.position,rules,{})
    if nest and (has_spare(nest,rules) or brood.take_scout(nest)) then
      local v=spec(nest,'search',order.position,'ordered:'..order.tick)
      v.ordered=true
      return v
    end
  end
end

-- Every member offers what its base knows from the same origin and under the
-- same identity, so a draft holds each base mission once. A goal the base
-- already pursues is not offered again.
function intel.propose(s,n,tick,rules,memo)
  if not live(n) then return {} end
  local book,base=bases.book(s,n)
  if not book then return {} end
  local cached=memo and memo.proposals[n.unit_number]
  if cached then return cached end
  local own=readings(s,n)
  local result,spare={},memo and memo.spare or {}
  local learn=learning(rules)
  local function shared(kind,position,suffix)
    if pursued(s,base,kind..":"..suffix) then return end
    local origin=origin_for(s,base,position,rules,spare)
    return origin and spec(origin,kind,position,suffix)
  end
  if learn and rules.alternate_route then
    local site=survey.shift_prediction(book,n.surface,tick)
    local v=site and shared('scout',site.position,'power-window:'..site.id)
    if v then
      v.shift_goal=site.id
      result[#result+1]=v
    end
  end
  local offered=0
  if rules.alternate_route then
    local known=intel.rank_cards(book.cards,base.anchor,bases.lures(book,tick))
    result[#result+1]=loss_probe(s,base,known,tick,rules,spare)
    for _,card in ipairs(known) do
      local age=tick-card.seen
      local bias=learn and get(book.radars,key(card.position))
      if age>=0 and age<=report_ticks and searchable(card,tick)
        and not (card.kind=="radar" and bias and bias.count>=2 and tick-bias.seen<=report_ticks)
        and not sought(s,base,card) then
        local origin=origin_for(s,base,card.position,rules,spare)
        if origin then
          result[#result+1]=card_mission(origin,"search",card,card.id..":"..card.seen)
          offered=offered+1
          if offered==searches_per_base then break end
        end
      end
    end
  end
  if rules.reserve then
    local relays=memo and memo.relays or {}
    if relays[base.id]==nil then relays[base.id]=relay(s,base,book,tick,rules) or false end
    if relays[base.id] then result[#result+1]=relays[base.id] end
  end
  local prediction=learn and rules.alternate_route and survey.prediction(book,tick)
  local ore=prediction and shared('scout',prediction.position,'ore:'..prediction.pole)
  if ore then
    ore.prediction=prediction.pole
    result[#result+1]=ore
  end
  local p=frontier(n,book,own,tick,learn and rules.alternate_route)
  if p then
    local cell=chunk(p)
    local v=spec(n,"scout",p,cell.x..":"..cell.y)
    v.frontier=true
    result[#result+1]=v
  end
  -- After two recent losses within 45 degrees of each other, the next scout
  -- along that route goes with an escort, while the nest has a unit to spare
  -- and the bank pays at least one; otherwise a lone trail avoids the route.
  if scented(s,n,tick,rules) then
    local route=lost_routes.pair(book.lost_routes,tick)
    local v
    if route and (rules.recruit_limit or 0)>=1 and spare_in(spare,n,rules) then
      v=spec(n,'escort',n.position,'lost:'..route.seen)
      v.heading,v.pursuit=route.heading,'escort:'..n.unit_number
    else
      v=spec(n,'trail',n.position,'scent')
      v.pursuit='trail:'..n.unit_number
    end
    result[#result+1]=v
  end
  local roaming=roam(s,n,book,tick,rules)
  if roaming then result[#result+1]=roaming end
  if memo then memo.proposals[n.unit_number]=result end
  return result
end

function intel.eligible(s,v,tick,rules,memo)
  if not live(v.nest) then return false end
  for _,trip in pairs(s.missions or {}) do
    if trip.spec.id==v.id then return false end
  end
  if v.ordered then return true end
  for _,candidate in ipairs(intel.propose(s,v.nest,tick,rules,memo)) do
    if v.id==candidate.id then return true end
    -- An offered origin stays valid while it can still send: the base still
    -- offers the same goal under the same terms, only from another member.
    local from=candidate.kind..":"..candidate.nest.unit_number..":"
    if v.pursuit and candidate.pursuit==v.pursuit and candidate.nest~=v.nest and candidate.id:sub(1,#from)==from
        and v.id==candidate.kind..":"..v.nest.unit_number..":"..candidate.id:sub(#from+1)
        and spare_in(memo and memo.spare or {},v.nest,rules) then
      return true
    end
  end
  return false
end

-- A party looks around as it leaves: turrets of the book whose spot lies in
-- its sight and that the scan does not show are unconfirmed at once, because
-- it still stands at its base (spec 5.7.2). A full scan shows no spot empty.
-- Returns the scan.
local function look_around(notes,book,unit,tick)
  local defenses=read_guns(notes,unit,tick)
  for _,id in ipairs(intel.missing_defenses(book,unit,defenses)) do intel.mark_gone(book,id,'unconfirmed',tick) end
  return defenses
end

function intel.begin(s,op,tick)
  local book=bases.book(s,op.nest)
  local own=readings(s,op.nest)
  if book and op.spec and op.spec.prediction then survey.depart(book,op.spec.prediction,tick) end
  if book and op.spec and op.spec.shift_goal then survey.depart_shift(book,op.spec.shift_goal,tick) end
  local baseline=contacts.air(op.nest)
  op.field_notes={stage="out",visits={},cards={},defenses={},pollution=baseline,rising=own and own.rising}
  if not kinds.follows_trail(op.spec.kind) then
    -- Every other scouting party keeps the trail's caution (R79), whether a
    -- scout or an ordinary unit carries it: reach + margin from the turrets
    -- its base knows (spec 5.7.2) and from every turret it sees, observing a
    -- goal inside it from outside.
    local scout=op.scout
    if book and kinds.is_recon(op.spec.kind) and scout and scout.valid then
      local caution=trip_caution.of_party(book,tick,scout,op.spec.position,look_around(op.field_notes,book,scout,tick))
      op.field_notes.caution=caution
      local p=op.spec.kind=='relay' and way_home.passage(caution,scout,op.spec.position)
        or trip_caution.stand_off(caution,scout.position,op.spec.position)
      if dist(p,op.spec.position)>0 then
        op.field_notes.standoff=p
        return {position=point(p)}
      end
    end
    return
  end
  local routes=book and book.lost_routes
  -- The pair an escort leaves for is escorted once; it is marked as it leaves.
  local first,second
  if op.spec.kind=='escort' then first,second=lost_routes.pair(routes,tick) end
  local seen=book and look_around(op.field_notes,book,op.scout,tick)
  local start=trail.begin(op,routes,tick,nil,book,seen)
  -- A scout that stays at home tells its base at once what it saw there; one that
  -- leaves carries it.
  if start.outcome and book then intel.file_sightings(s,op.nest,{},seen,tick) end
  if first and not start.outcome then first.escorted,second.escorted=true,true end
  if op.spec.kind=='roam' and book and not start.outcome then book.roams=start.next_turn or op.spec.turn+1 end
  return start
end

-- The base of the nest takes in a report of another base with its parcel. The reports of the set
-- wanted, by id, stay in a full book, as one tied to a gap does: the limit drops others first.
-- The caller settles the turrets of the book then (settle_defenses).
local function take_in(s,to,source,guns,gap,reaches,tick,learn,wanted)
  local book,base=bases.book(s,to)
  -- The report itself names the receiver too: a base that does not take it in is told
  -- once. A newer sighting is a report of its own.
  if not visited(s,source,base.id) then source.trail[#source.trail+1]=to.unit_number end
  local copy=clone(source)
  copy.trail=clone(source.trail)
  copy.hops=source.hops+1
  -- The receiver files the gap the card is tied to, none at a trap, as a scout's
  -- base does, and holds the card it ties.
  local held=wanted
  if gap and not traps.at(book,gap.position) then
    book.weak_points=book.weak_points or {}
    if line_notes.file_weak_point(book.weak_points,gap_copy(gap),kept.weak_points) then held=held or {[copy.id]=true} end
  end
  if accept(book,copy,learn,base.anchor,tick,held) then registry.witness(s,to.unit_number,tick) end
  -- Without the turrets around it the building would look unguarded there.
  for _,sighting in ipairs(guns) do file_defense(book,sighting) end
  defences.learn(book,reaches)
end

local function deliver_relay(s,op,tick,learn)
  local v=op.spec
  local to=v.receiver
  local source=v.payload
  local book,base=bases.book(s,to)
  if not source or not live(to) or tick-source.seen>report_ticks or not book then return false end
  -- The turrets of a relay under way as the rules changed were seen with the old reaches.
  take_in(s,to,source,not op.legacy_profile and v.guns or {},v.gap,not op.legacy_profile and v.reaches or nil,tick,learn)
  settle_defenses(book,base.anchor)
  return true
end

-- The cards of another base's book that are news to the asking one and stand open: its own
-- units saw them and counted no gun over them (a mere hit counts none), and no turret that
-- either base counts as standing (guns are those of the asking one) reaches them. No decoy, and
-- none the asking base heard is gone.
local function open_news(book,guns,theirs,tick)
  local list,lured,others={},contacts.lured(theirs.cards,bases.lures(theirs,tick)),standing(theirs)
  for _,card in ipairs(theirs.cards) do
    local own=get(book.cards,card.id)
    if card.hops==0 and not card.shelled and card.guns==0 and not lured[card.id] and tick-card.seen<=memory_ticks
        and not (own and own.seen>=card.seen or intel.gone(book,card))
        and not turret_cover.in_reach(others,card.position) and not turret_cover.in_reach(guns,card.position) then list[#list+1]=card end
  end
  return list
end

-- A base whose every known target has guns on the way or cost lives lately (wave_targets.weigh)
-- asks the nearest bases a messenger of its difficulty would reach, at most 8, for targets
-- that stand open, and takes in the best of them, dated as they were seen and with the turrets
-- around them. Nobody answers with what he was told himself. True when it learned of one.
-- * The best are those with the least risk seen, then the highest purpose, then the nearest to
--   the base (ranked).
-- * It takes in only until 6 cards seen in the last memory_ticks are told ones, those of messengers counted: a base
--   does not forget for them what its own scouts saw. They keep their places at a question, so
--   none pushes out another in turn; without a free place it does not ask.
-- * The question goes from nest to nest at once, as a breach call does: messengers are few,
--   and a base that waits for one goes on dying at the strongest line meanwhile.
-- * A base that knows no target at all does not ask: its wave follows the smoke.
-- * The work is bounded by 8 books of 24 cards, each against 512 turrets.
-- * With links, as bases.links gives them, it asks those bases and no others: a daughter her mother (colony_sites).
function intel.ask(s,base_id,radius,tick,links)
  local base=bases.get(s,base_id)
  if not (base and (radius or links)) then return false end
  local held,room={},told_cards
  for _,card in ipairs(base.book.cards) do
    if card.hops>0 and not card.shelled and tick-card.seen<=memory_ticks then held[card.id],room=true,room-1 end
  end
  if room<=0 then return false end
  links=links or bases.links(s,base,radius,tick)
  local guns=standing(base.book)
  local from,cards={},{}
  for i=1,math.min(asked_bases,#links) do
    local link=links[i]
    local theirs=bases.get(s,link.base).book
    for _,card in ipairs(open_news(base.book,guns,theirs,tick)) do
      local other=from[card.id]
      if not other or card.seen>other.card.seen then from[card.id]={card=card,book=theirs,nest=link.from} end
    end
  end
  for _,id in ipairs(ordered.keys(from)) do cards[#cards+1]=from[id].card end
  local best={}
  for _,card in ipairs(ranked(cards,base.anchor)) do
    -- A newer sighting of a told one takes its place.
    if held[card.id] or room>0 then
      if not held[card.id] then held[card.id],room=true,room-1 end
      best[#best+1]=card
    end
  end
  if not best[1] then return false end
  for _,card in ipairs(best) do
    local row=from[card.id]
    local guns,gap,reaches=parcel(row.book,row.card)
    take_in(s,row.nest,row.card,guns,gap,reaches,tick,learning(),held)
  end
  settle_defenses(base.book,base.anchor)
  return true
end

-- One base tells another of the card in its book, dated as it was seen and with the turrets around it. The copy names only
-- the nest that saw the building and the one that is told now: such a word goes through hundreds of bases, and with all of
-- them on each copy the save would grow with their square. False when no nest of the other lives.
function intel.tell(s,from_id,to_id,card,tick)
  local from,base=bases.get(s,from_id),bases.get(s,to_id)
  for _,entry in ipairs(bases.members(s,base)) do
    if live(entry.nest) then
      local guns,gap,reaches=parcel(from.book,card)
      local word=clone(card)
      word.trail={card.trail[1]}
      take_in(s,entry.nest,word,guns,gap,reaches,tick,learning(),{[card.id]=true})
      settle_defenses(base.book,base.anchor)
      return true
    end
  end
  return false
end

-- The turrets that the nearest 8 bases a messenger would reach know to stand beside one of the walks, as a way round
-- meets them, and that the base does not know, or saw longer ago. It takes them in dated as they were seen, at most 64 at
-- a question, those it does not know first and of them the nearest to it. True when that changes what it counts on: a
-- newer sighting of what it knows is no news.
-- * A base that takes a way for open asks too: it cannot know that it does not.
-- * It takes in only what its book has room for beside the turrets that it keeps (kept_guns): it forgets none on its ways for
--   those that it is told of, and a book full of them ends the question.
-- * What one of those asked saw fall or found gone nobody tells of by an older sighting.
-- * Nobody tells of one last seen more than memory_ticks ago: as a card, that may be long gone.
-- * The row of a sighting is shared by all the books that hold it, and nobody changes one (intel.mark_gone): with a large
--   factory 700 books know each turret of a line, and a copy in each was a third of all that the Director keeps.
-- * It stops once it found 64 that it did not know. The work is bounded by 8 books of 256 turrets, and what the base
--   knows already costs one look.
function intel.ask_guns(s,base_id,walks,radius,tick)
  local base=bases.get(s,base_id)
  if not (base and radius) then return false end
  local book,links=base.book,bases.links(s,base,radius,tick)
  local asked,held,known={},{},{}
  for _,d in ipairs(book.defenses) do held[d.id]=math.max(d.seen,d.destroyed or 0,d.unconfirmed or 0) end
  for i=1,math.min(asked_bases,#links) do
    asked[i]=bases.get(s,links[i].base).book
    for _,d in ipairs(asked[i].defenses) do
      if not bases.standing(d) then held[d.id]=math.max(held[d.id] or 0,d.destroyed or 0,d.unconfirmed or 0) end
    end
  end
  local full=#book.defenses+trip_defenses>kept.defenses
  local keeps,room=full and kept_guns(book,base.anchor,walks),kept.defenses
  for _,d in ipairs(book.defenses) do
    if bases.standing(d) then
      known[d.id]=d
      if not full or keeps[d.id] then room=room-1 end
    end
  end
  local found,rows,news={},{},0
  for _,theirs in ipairs(asked) do
    if news>=trip_defenses then break end
    local fresh={}
    for _,d in ipairs(theirs.defenses) do
      if bases.standing(d) and tick-d.seen<=memory_ticks and (known[d.id] or room>0) and d.seen>(held[d.id] or -1)
          and not defences.beyond(d.name,defences.wave_reach) then fresh[#fresh+1]=d end
    end
    local near=beside(fresh,theirs.reaches,walks)
    for _,d in ipairs(fresh) do
      if near[d.id] then
        if not found[d.id] then
          found[d.id]=#rows+1
          if not known[d.id] then news=news+1 end
        end
        rows[found[d.id]]={sighting=d,id=d.id,off=dist(d.position,base.anchor),reaches=theirs.reaches}
        held[d.id]=d.seen
      end
    end
  end
  table.sort(rows,function(a,b)
    if (known[a.id]==nil)~=(known[b.id]==nil) then return known[a.id]==nil end
    return a.off<b.off or a.off==b.off and a.id<b.id
  end)
  local changed=false
  for i=1,math.min(trip_defenses,#rows) do
    local sighting,old=rows[i].sighting,known[rows[i].id]
    if old or room>0 then
      if not old then room=room-1 end
      changed=changed or not old or (old.silent==nil)~=(sighting.silent==nil)
      file_defense(book,sighting)
      defences.learn(book,defences.reaches_of({sighting},rows[i].reaches))
    end
  end
  if changed then settle_defenses(book,base.anchor,walks) end
  return changed
end

-- A base that holds no gun that shells nests hears of one from the nearest of the 8 bases that a messenger of its
-- difficulty would reach and that is shot at itself, with the turrets around it. True when it did.
function intel.hear_shelling(s,base_id,radius,tick)
  local base=bases.get(s,base_id)
  if not (base and radius) or base.shelled and shooter_card(base) then return false end
  local links=bases.links(s,base,radius,tick)
  for i=1,math.min(asked_bases,#links) do
    local other=bases.get(s,links[i].base)
    local card=other.shelled and shooter_card(other)
    if card and card.hops==0 and not intel.gone(base.book,card) then
      local guns,gap,reaches=parcel(other.book,card)
      base.shelled={id=other.shelled.id,tick=other.shelled.tick,at=links[i].base}
      take_in(s,links[i].from,card,guns,gap,reaches,tick,learning())
      settle_defenses(base.book,base.anchor)
      return true
    end
  end
  return false
end

-- A delivered card is witnessed by the member nest that received it.
local function delivered(s,member,kind,tick)
  funnel.count("cards_delivered",1,kind)
  registry.witness(s,member.unit_number,tick)
end

-- The best card goes in last and leads the notebook. Count the cards that
-- were stored and are still kept after the notebook dropped its worst.
-- The newest defense sighting goes in last and leads its list.
local function deliver_sightings(s,member,book,cards,defenses,from,tick,learn,kind,held)
  local news={}
  for i=#cards,1,-1 do
    local card=cards[i]
    if tick-card.seen<=memory_ticks then
      date(book,card,tick)
      news[#news+1]=card
    end
  end
  for _,card in ipairs(file_cards(book,news,from,tick,held)) do
    if learn then mark_radar(book,card) end
    delivered(s,member,kind,tick)
  end
  for i=#defenses,1,-1 do file_defense(book,defenses[i]) end
end

-- A trip's field report: its sightings, then the turrets it found gone, the
-- breaches. Turrets seen at a filed gap and still standing
-- close it. The cards held by id stay in a full book.
local function deliver_field(s,op,book,cards,from,tick,learn,held)
  local notes=op.field_notes
  deliver_sightings(s,op.nest,book,cards,notes.defenses,from,tick,learn,op.spec.kind,held)
  for _,card in ipairs(cards) do deaths.look(book,contacts.sector(card.position),card.seen) end
  for _,row in ipairs(notes.gone or {}) do intel.mark_gone(book,row.id,row.mark,row.tick) end
  line_notes.close_gaps(book)
  line_notes.close_ends(book)
  if notes.breaches then intel.file_breaches(book,notes.breaches) end
  intel.close_breaches(book,notes)
  intel.open_traps(book,notes)
  bound_defenses(book,from)
  defences.learn(book,notes.reaches)
end

-- A commanded wave's scan (spec 5.7.1): the scout's card and defense rules
-- from the observing member's own position, carried in the wave's notes as a
-- trip carries them, best cards ranked from home. Returns the
-- scan's defense sightings, with blind set when its turret scan was full and
-- crowded when it cannot show every building, and its cards.
function intel.wave_scan(notes,unit,tick,home,lures)
  local cards,defenses=inspect(unit,tick,nil,nil,false,nil)
  carry(notes,cards,defenses,home,nil,lures)
  return defenses,cards
end

-- Files a wave's cards and defense sightings at the member nest of its base,
-- by the same rules as a returning scout's, ranked from the base anchor.
function intel.file_sightings(s,nest,cards,defenses,tick)
  local book,base=bases.book(s,nest)
  deliver_sightings(s,nest,book,cards,defenses,base.anchor,tick,learning(),'wave')
  settle_defenses(book,base.anchor)
end

local function deliver_home(s,book,anchor,notes,op,tick,learn)
  for _,visit in ipairs(notes.visits) do record(book.visits,visit,kept.visits) end
  if learn then
    if not op.legacy_profile then survey.deliver_shift(book,notes.shift) end
    if not op.legacy_profile then survey.deliver_landmark(book,notes.landmark,notes.landmark_tick or tick,op.spec.prediction) end
  end
  intel.forget_cards(book,notes.missing)
  -- A trail ties the cards it saw beyond the line to the gaps it filed.
  line_notes.tie(notes)
  -- The base keeps the gaps a scout found, none at a trap: it looked open before.
  -- Uncovered objectives travel as cards. They go in first: a turret the trip saw later
  -- closes them. A card tied to a gap filed here stays in a full book (ruling R7).
  local filed,held={},{}
  if notes.weak_points then
    book.weak_points=book.weak_points or {}
    for i=#notes.weak_points,1,-1 do
      local row=notes.weak_points[i]
      if row.span>0 and not traps.at(book,row.position) then
        line_notes.file_weak_point(book.weak_points,row,kept.weak_points)
        filed[row]=true
      end
    end
  end
  -- The ends of lines go in before the sightings too.
  if notes.line_ends then
    book.line_ends=book.line_ends or {}
    for i=#notes.line_ends,1,-1 do record(book.line_ends,notes.line_ends[i],kept.line_ends) end
  end
  for _,card in ipairs(notes.cards) do
    local w=card.weak_point and line_notes.find_weak_point(book.weak_points or {},card.weak_point)
    if w and filed[w] then held[card.id]=true end
  end
  deliver_field(s,op,book,notes.cards,anchor,tick,learn,held)
  probed(book,op)
  local reason=#notes.cards>0 and "Observed contacts delivered by returning scout" or "Searched ground and delivered field survey"
  local route=notes.trail
  if route then
    line_notes.file_stops(book,notes)
    dead_ends.file(book,notes,tick)
    reason=string.format("Trail of %d legs ended (%s). %s",#route.legs,route.ended,reason)
  end
  return {outcome="success",reason=reason}
end

-- Readings a 0.11 notebook took at its own nest.
local sensed={'observed','pollution','rising','last_alarm'}
-- One nest's notebook joins its base's: the best cards and the newest
-- records within each list's limit. Its ore sites and route lessons stay behind:
-- the rules revision (compat/rules.lua) ends those of a save that old.
local function merge_book(book,old,anchor)
  for i=#old.cards,1,-1 do record(book.cards,old.cards[i],math.huge) end
  keep_best(book.cards,anchor,book_cards)
  for _,list in ipairs(dated) do
    local name,limit=list[1],list[2]
    if book[name] or old[name] then book[name]=bases.merge(book[name],old[name],limit,'seen',by_id) end
  end
end

-- Up to 0.41 each book had a copy of its own of every sighting it was told of. Equal ones become one row.
local function share_sightings(s)
  local rows={}
  for _,book in ipairs(bases.books(s)) do
    for i,d in ipairs(book.defenses) do
      local name=table.concat({d.id,d.seen,d.destroyed or '-',d.unconfirmed or '-',d.silent or '-'},' ')
      rows[name]=rows[name] or d
      book.defenses[i]=rows[name]
    end
  end
end

-- Field notes from 0.11 carried a single card and no defense sightings,
-- notebooks could hold walls and turrets as cards, and 0.2 nests kept a list
-- of hits. Each registered nest kept
-- its own notebook; bases form in unit-number order and take them over in
-- that order. Runs on every configuration change.
function intel.migrate(s)
  if not s then return end
  for _,group in ipairs{s.operations or {},s.missions or {}} do
    for _,op in pairs(group) do
      local notes=op.field_notes
      if notes and not notes.cards then notes.cards,notes.card={notes.card},nil end
      if notes and not notes.defenses then notes.defenses={} end
      -- 0.33 noted the one building a search found missing by its id, and 0.20 no tick of
      -- it: there the card it was sent with.
      if notes and notes.missing and type(notes.missing)~='table' then
        notes.missing,notes.missing_seen={[notes.missing]=notes.missing_seen or op.spec.seen},nil
      end
    end
  end
  bases.migrate(s)
  local entries={}
  for _,entry in ipairs(s.nests or {}) do
    if entry.notebook then entries[#entries+1]=entry end
  end
  table.sort(entries,function(a,b) return a.id<b.id end)
  for _,entry in ipairs(entries) do
    local old=entry.notebook
    entry.notebook=nil
    for i=#old.cards,1,-1 do
      if contacts.role(old.cards[i].kind)=='defense' then table.remove(old.cards,i) end
    end
    local own=entry.readings or {}
    for _,name in ipairs(sensed) do
      if own[name]==nil then own[name]=old[name] end
    end
    entry.readings=own
    local book,base=bases.book(s,entry.nest)
    if book then merge_book(book,old,base.anchor) end
  end
  -- A 0.2 hit list joins its base's notebook as dated field hits.
  for _,entry in ipairs(s.nests or {}) do
    if entry.contacts then
      local book,base=bases.book(s,entry.nest)
      if book then migrate_hits(entry,book,base.anchor,entry.nest,game.tick) else entry.contacts=nil end
    end
  end
  -- 0.20 sent alarms to other bases and watched cars leave, to tell Mother Brain
  -- which places hang together. A relay with an alarm ends at its receiver.
  for _,entry in ipairs(s.nests or {}) do
    local own=entry.readings
    if own then own.cars,own.departures,own.last_departure,own.last_match=nil,nil,nil,nil end
  end
  for _,book in ipairs(bases.books(s)) do book.alarms,book.connections=nil,nil end
  for _,trip in pairs(s.missions or {}) do
    if trip.spec.payload and trip.spec.payload.alarm then trip.spec.payload=nil end
  end
  share_sightings(s)
end

-- A trail takes over what a turret scan shows: the turrets in view, what has changed of
-- those its base knows (confirm_defenses), and the filed gap it is on its way to.
local function watch(notes,book,unit,defenses,tick,home)
  local t=notes.trail
  trip_caution.sight(notes,defenses,home)
  confirm_defenses(notes,t,book,unit,tick,defenses)
  if not defenses.blind then trail.recheck(notes,unit,tick) end
  perimeter.viewed(notes,unit,defenses.radius)
end

-- The turrets due at this update (looks_out), filed and taken over by the trail. Returns the scan.
local function read_turrets(notes,book,unit,tick,home)
  if not looks_out(notes,unit,tick) then return end
  local defenses=read_guns(notes,unit,tick)
  if #defenses>0 then
    file_defenses(notes,defenses)
    notes.bearer=unit.unit_number
  end
  watch(notes,book,unit,defenses,tick,home)
  return defenses
end

-- A trail scout scans from where it stands at each leg end and every 60 ticks
-- on the way out. News of an unguarded worthwhile objective turns it back
-- along its trail, once half its legs lie behind it or when the objective is no
-- decoy; else it files the card and goes on, and the trip counts as one that
-- did. The trail decides its legs from what it has seen.
-- Beside those scans, on the way out and back, it looks out for turrets (looks_out).
-- Each turret read joins the trip's defense sightings. A full read of the 40 tiles in view on the
-- way out turns it home like a full scan.
local function follow_trail(s,op,unit,tick,arrived,rules)
  local notes,book=op.field_notes,bases.book(s,op.nest)
  local t,cards,defenses,seen=notes.trail
  if notes.stage=='out' and (arrived or work.second(notes,tick)) then
    cards,defenses=inspect(unit,tick,op.nest.unit_number,nil,false,op.nest.position,read_guns(notes,unit,tick))
    if arrived then notes.looked=nil end
    if #cards>0 or #defenses>0 then
      seen=carry(notes,cards,defenses,op.nest.position,nil,bases.lures(book,tick))
      notes.bearer=unit.unit_number
    end
    confirm_trip(notes,book,unit,tick)
    watch(notes,book,unit,defenses,tick,op.nest.position)
    -- A full turret scan leaves the caution list incomplete: no leg, step or
    -- weak point can be judged from it.
    if defenses.blind then return way_home.return_home(s,op,unit,'blind') end
  else
    -- On the way out a full read judges nothing either; on the way home the
    -- scout only chooses among its own trail points.
    defenses=read_turrets(notes,book,unit,tick,op.nest.position)
    if defenses and defenses.blind and notes.stage=='out' then return way_home.return_home(s,op,unit,'blind') end
    if defenses then cards,seen=look_far(op,book,unit,tick,defenses,bases.lures(book,tick)) end
  end
  local worth=cards and notes.stage=='out' and worthwhile(news(book,cards,tick),defenses,t.turrets,unit) or {}
  if #worth>0 then
    if trail_legs.halfway(t,arrived,unit.position) or no_decoy(worth,seen) then return way_home.return_home(s,op,unit,'objective') end
    if not t.passed_decoy then
      t.passed_decoy=true
      funnel.count('trail_end_lure_continue',1,op.spec.kind)
    end
  end
  return trail.step(s,op,unit,tick,arrived,rules)
end

-- A scout cannot break a wall or a rock, and the engine keeps the order of a group whose way
-- leads through one alive while its unit bites at it (2.1.28: 5,000 ticks at a closed wall).
-- A scout that has not come 4 tiles from a spot for 600 ticks under one order is held
-- there. A walk stands still for some 200 ticks at most, while its way is searched.
local held_ticks,held_room=600,4
local function is_held(op,notes,unit,tick,arrived)
  local spot,goal=notes.spot,op.destination
  if arrived or not op.group.command then
    notes.spot=nil
    return false
  end
  if not spot or dist(spot.goal,goal)>0 or dist(spot.position,unit.position)>held_room^2 then
    notes.spot={position=point(unit.position),goal=point(goal),tick=tick}
    return false
  end
  return tick-spot.tick>=held_ticks
end

-- The party goes home. One without its caution, of a base without a book or an old save, walks
-- straight.
local function turn_home(s,op,unit)
  if op.field_notes.caution then return way_home.go_home(s,op,unit) end
  op.field_notes.stage='home'
  return {position=point(op.nest.position)}
end

function intel.step(s,op,unit,tick,arrived,rules)
  local v,notes=op.spec,op.field_notes
  local book,base=bases.book(s,op.nest)
  if not notes or not live(op.nest) or not unit or not unit.valid or not book then
    return {outcome="failure",reason="Scout or reporting nest lost"}
  end
  local lures=bases.lures(book,tick)
  if v.kind=="relay" and notes.stage~="out" and not notes.delivered then unreached(s,base,op,tick) end
  local astray=notes.astray
  notes.astray=nil
  if notes.bearer and notes.bearer~=unit.unit_number then return {outcome="failure",reason="Field report carrier lost"} end
  if notes.flees then
    notes.flees=nil
    if notes.stage=='out' then return turn_home(s,op,unit) end
  end
  -- A held scout goes on as after a walk whose order failed for good: a relay turns home, a
  -- walk to the nest is given anew, and any other ends where the scout stands.
  if is_held(op,notes,unit,tick,arrived) then
    notes.spot=nil
    local caution=notes.caution
    if caution and (notes.stage~='out' or v.kind=='relay') then way_home.stray(op,unit) end
    local onward=v.kind=='relay' and notes.stage=='out' and way_home.onward(op,unit,tick)
    if onward then return onward end
    if notes.stage=='home' or v.kind=='relay' or caution and notes.stage=='back' then return turn_home(s,op,unit) end
    notes.stop,arrived=point(unit.position),true
  end
  if kinds.follows_trail(v.kind) then
    if notes.stage~='home' then return follow_trail(s,op,unit,tick,arrived,rules) end
    -- The last walk may cross ground the scout has not seen.
    if not arrived then
      local defenses=read_turrets(notes,book,unit,tick,op.nest.position)
      if defenses then look_far(op,book,unit,tick,defenses,lures) end
      local back=way_home.guard_home(s,op,unit)
      if back then return back end
    end
  end
  local caution=notes.caution
  -- Every other scout judges its way home as it goes, by what it knows and what it sees now.
  if caution and notes.stage~='out' and not (notes.stage=='home' and arrived) then
    if looks_out(notes,unit,tick) then
      local defenses=read_guns(notes,unit,tick)
      file_defenses(notes,defenses)
      if #defenses>0 then notes.bearer=unit.unit_number end
      trip_caution.sight(notes,defenses,op.nest.position)
      confirm_defenses(notes,caution,book,unit,tick,defenses)
      look_far(op,book,unit,tick,defenses,lures)
    end
    return way_home.guard(s,op,unit,arrived)
  end
  -- What it reads of turrets below serves this whole update.
  local guns,turrets
  -- A scout can see useful ground before the engine finishes its group walk.
  -- Keep a real witness and require the same return trip as a waypoint sighting.
  if not arrived and rules and rules.alternate_route and v.kind=="scout" and notes.stage=="out"
      and not v.shift_goal and not v.prediction and work.second(notes,tick) then
    guns,turrets=read_guns(notes,unit,tick)
    local cards,defenses=inspect(unit,tick,op.nest.unit_number,nil,false,op.nest.position,guns,turrets)
    if #cards>0 or #defenses>0 then
      carry(notes,cards,defenses,op.nest.position,nil,lures)
      notes.bearer=unit.unit_number
    end
    confirm_trip(notes,book,unit,tick)
    -- Only news can end the walk. A known, unchanged target was reported already.
    if #worthwhile(news(book,cards,tick),defenses,known_turrets(notes,defenses),unit)>0 then return turn_home(s,op,unit) end
  end
  -- A cautious party looks out for turrets on its way
  -- out, as a trail does, and where it stands off from its goal; a turret
  -- that makes its walk unclear stops it at the farthest clear point toward
  -- its goal. One found gone that had stopped it lets it walk on (spec
  -- 5.7.2), unless it already sees its goal from its stand-off. Unlike a trail
  -- it goes around nothing, so a turret near home would stop it there for good:
  -- it does not judge its way by those. A messenger goes round, and judges its walk at every
  -- update as a trail does.
  if caution and notes.stage=="out" and (arrived and notes.standoff or not arrived and (tick%15==0 or work.crowded())) then
    if not guns and looks_out(notes,unit,tick,arrived) then guns,turrets=read_guns(notes,unit,tick) end
    local defenses=guns and without_home(guns,op.nest.position)
    if defenses and #defenses>0 then
      file_defenses(notes,defenses)
      notes.bearer=unit.unit_number
    end
    local goal=notes.next_position or v.position
    local joined=defenses and trip_caution.party_sight(notes,defenses)
    local blocked=(joined or v.kind=='relay') and not arrived
      and not trip_caution.way_clear(caution,unit.position,notes.standoff or goal) or astray
    if defenses then
      confirm_defenses(notes,caution,book,unit,tick,defenses)
      -- What a short scout sees open from afar ends its walk like what it sees from near.
      local cards=not arrived and look_far(op,book,unit,tick,defenses,lures)
      if cards and v.kind=='scout' and rules and rules.alternate_route and not v.shift_goal and not v.prediction
          and #worthwhile(news(book,cards,tick),defenses,caution.turrets,unit)>0 then return turn_home(s,op,unit) end
    end
    local reopened=caution.reopened and notes.standoff and not (arrived and dist(unit.position,goal)<=units.sight(unit)^2)
    caution.reopened=nil
    if blocked or reopened then
      local onward=v.kind=='relay' and way_home.onward(op,unit,tick)
      if onward then return onward end
      local p=trip_caution.stand_off(caution,unit.position,goal)
      notes.standoff=dist(p,goal)>0 and p or nil
      return {position=point(p)}
    end
  end
  if not arrived then return end
  local here=unit.position
  -- The mission walks home to a free tile next to the spawner. An outbound
  -- waypoint it could not reach is observed from the stop where it stands.
  local home=notes.stage=="home"
  local expected=home and op.destination or notes.stop or notes.standoff or notes.next_position or v.position
  -- A party at its goal itself has arrived, whatever stand-off it walked to.
  if not (arrival.reached(op,expected,home or v.kind=="relay")
      or not home and notes.standoff and arrival.reached(op,notes.next_position or v.position,v.kind=="relay")) then return end
  local learn=learning(rules)
  if notes.stage=="home" then
    local delivered_home=deliver_home(s,book,base.anchor,notes,op,tick,learn)
    if v.kind~="relay" then return delivered_home end
    -- A messenger that did not get through has failed, whatever it saw on its way.
    if notes.delivered then return {outcome="success",reason="Dated report delivered to neighboring nest"} end
    return {outcome="failure",reason="Relay route failed"}
  end
  if v.kind=="relay" then
    -- A relay short of its receiver goes on round what stands between them. Without a way it
    -- delivers nothing from afar and turns home.
    if notes.standoff and not arrival.reached(op,v.position,true) then
      local onward=way_home.onward(op,unit,tick)
      if onward then return onward end
      unreached(s,base,op,tick)
      return turn_home(s,op,unit)
    end
    -- Its trip lasts until it is home: let go here it would walk back without a look.
    if deliver_relay(s,op,tick,learn) then
      notes.delivered=true
      return turn_home(s,op,unit)
    end
    return {outcome="failure",reason="Receiver or dated report expired"}
  end
  local goal=v.contact_id or v.shift_goal
  local cards,defenses,shift=inspect(unit,tick,op.nest.unit_number,goal,
    learn and v.kind=='scout' and not op.legacy_profile,nil,guns,turrets)
  local card=v.contact_id and get(cards,v.contact_id)
  if shift then notes.shift=shift end
  notes.bearer,notes.looked=unit.unit_number,nil
  if learn and v.kind=='scout' then notes.landmark,notes.landmark_tick=survey.landmark(unit),tick end
  carry(notes,cards,defenses,op.nest.position,goal,lures)
  confirm_trip(notes,book,unit,tick)
  confirm_defenses(notes,caution,book,unit,tick,defenses)
  -- Only a goal in the observer's view can be found missing. The base may hold no card of
  -- it any more, and still must not take in an older sighting that comes later.
  if v.contact_id and not card and contacts.vanished(unit,{id=v.contact_id,position=v.position}) then
    notes.missing=notes.missing or {}
    notes.missing[v.contact_id]=tick
  end
  local pollution=unit.surface.get_pollution and unit.surface.get_pollution(here)
  notes.visits[#notes.visits+1]={id=key(here),position=point(here),seen=tick,pollution=pollution}
  if v.kind=="scout" and notes.rising and #notes.cards==0 and #notes.visits==1 and pollution and notes.pollution
    and pollution>notes.pollution+1 then
    local dx,dy=v.position.x-op.origin.x,v.position.y-op.origin.y
    local length=math.sqrt(dx*dx+dy*dy)
    local next_pos={x=v.position.x+32*dx/length,y=v.position.y+32*dy/length}
    if generated(unit.surface,next_pos) then
      notes.next_position,notes.standoff=next_pos,nil
      if caution then
        local p=trip_caution.stand_off(caution,here,next_pos)
        if dist(p,next_pos)>0 then notes.standoff=p end
      end
      return {position=point(notes.standoff or next_pos)}
    end
  end
  return turn_home(s,op,unit)
end

function intel.observe(s,n,tick)
  if not live(n) then return end
  local book=bases.book(s,n)
  local own=readings(s,n)
  if not book or (own.observed and tick-own.observed<60) then return end
  own.observed=tick
  line_notes.expire_gaps(book,tick)
  local pollution=contacts.air(n,tick)
  if pollution then
    local old=own.pollution or pollution
    own.rising=pollution>old+0.5 or (own.rising and pollution>=old)
    own.pollution=pollution
  end
end

function intel.alarm(s,n,tick,rules)
  if not live(n) or not learning(rules) then return end
  local own=readings(s,n)
  if own and (not own.last_alarm or tick-own.last_alarm>=300) then
    own.last_alarm=tick
    registry.witness(s,n.unit_number,tick)
  end
end

return intel
