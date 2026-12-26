-- Nests at won outposts (setting fed-outpost-nests): where a wave destroyed an outpost, a nest of its base may
-- send founders, as it does to a mine it saw gone (colonies). An outpost that was lost must be won back.
--
-- * Won. A wave razed a machine there: a building that produces, researches, launches, gives power or serves
--   robots. A pole, a belt, a radar or a wall is none, so a gap in a power line is no outpost. And neither the
--   book of its base nor its own notes hold another machine within 64 tiles that nobody saw gone since: with
--   one there the place is a part of a factory that stands, not an outpost that fell. That is the distance by
--   which wave_targets tells an outpost from its neighbours.
-- * Who hears of it. The wave keeps what it razed (wave.ruins={{p, tick}}, one for each place, 8 at most) until it
--   is in call of a living nest of its base and the place is won. The member nearest to the place then holds it as a
--   clearing. A wave that dies tells nobody.
-- * Bounds. Only while the map lets the enemy expand, on Hard and Nightmare, with the setting on; at most 3 such
--   nests stand on the map at a time, and 20 minutes lie between two; never beyond the distances of the map's own
--   expansion, in the range of artillery or within 8 tiles of the reach of any turret the base knows.
-- * On the spot. The founders look for a machine of a player within 64 tiles (the outpost stands again, or a factory nobody had seen
--   lies there), a turret of any force the enemy fights within 32 and a nest within 32. Where they find one they go home, and nobody
--   comes again. Belts, pipes, poles, rails, chests, walls, radars and ghosts are what is left of an outpost that fell:
--   they stop nobody, and the nest goes to the nearest free spot, 16 tiles off at most. All the bounds hold for that
--   spot as well.
-- * One nest a place. A nest counts among the 3 as long as it stands, whatever else grows beside it. Once it is
--   dead it counts no more, but for an hour its place is free only after a wave razed an outpost there again.
--   What a scout saw gone there is no way round these bounds; anywhere else they do not hold for it.
--
-- fed_colonies.won={{p, seen=the tick of the last razing, nest=, founded=, fell=the ticks of the nest there|nil}}, 16 at
-- most, for as long as lasts() says. won_ready is the tick from which the next nest may be founded.
local bases=require('field.bases')
local contacts=require('field.contact_map')
local turret_cover=require('field.turret_cover')
local weapons=require('compat.weapons')
local map_rules=require('campaign.map_rules')
local roster=require('campaign.wave_roster')
local sites=require('campaign.colony_sites')
local won={memory=72000}

local PAUSE,STANDING,KEPT,RUINS=72000,3,16,8
local PLACE,APART,ASIDE=sites.place_radius,64,16

local function within(a,b,radius) return sites.distance(a,b)<=radius^2 end

local function machine(kind) return weapons.facility_roles[kind]~=nil and kind~='electric-pole' end
local machines={}
for _,kind in ipairs(weapons.facilities) do
  if machine(kind) then machines[#machines+1]=kind end
end

-- The map and its settings let founders go to a won place.
local function permitted()
  local options=map_rules.get()
  return options and options.outpost_nests and sites.founding[options.difficulty] and sites.expanding()
end

-- A member of a wave razed a building of a player.
function won.razed(event)
  local wave,p=roster.of(event.cause),event.entity.position
  if not wave or not machine(event.entity.type) then return end
  wave.ruins=wave.ruins or {}
  for _,ruin in ipairs(wave.ruins) do
    if within(ruin.p,p,PLACE) then
      ruin.tick=event.tick
      return
    end
  end
  if #wave.ruins<RUINS then wave.ruins[#wave.ruins+1]={p=sites.copy(p),tick=event.tick} end
end

-- The base or the wave knows another machine near the place that nobody saw gone.
local function left_standing(book,notes,p,tick)
  local missing=notes.missing or {}
  for _,cards in ipairs{book.cards,notes.cards} do
    for _,card in ipairs(cards) do
      if machine(card.kind) and tick-card.seen<=bases.memory_ticks and within(card.position,p,APART)
          and not (missing[card.id] and card.seen<=missing[card.id]) then return true end
    end
  end
  return false
end

local function stands(row) return row.nest~=nil and row.nest.valid end

-- The place still binds who would settle there: one that waits for founders for 20 minutes, one that had them as long
-- as their nest stands and an hour longer. Of a nest that vanished without dying the founding counts.
local function lasts(row,tick)
  if not row.founded then return tick-row.seen<=won.memory end
  return stands(row) or tick-(row.fell or row.founded)<sites.rest_ticks
end

-- The living member nest of the base nearest to the place among those that may send founders so far, ties to the lower
-- unit number.
local function nearest(s,base,p)
  local best,least
  for _,entry in ipairs(bases.members(s,base)) do
    local n=entry.nest
    if sites.usable(n) and sites.in_distance(n,p) then
      local d=sites.distance(n.position,p)
      if not best or d<least then best,least=n,d end
    end
  end
  return best
end

-- The won place that what fell at the point belongs to, the nearest one, or nil. A place stays where it was first won:
-- would it move on with what falls beside it, its old clearings were free of the bounds.
local function place_of(p,tick)
  local place,least
  for _,row in ipairs(sites.state().won or {}) do
    local d=sites.distance(row.p,p)
    if d<=PLACE^2 and lasts(row,tick) and (not place or d<least) then place,least=row,d end
  end
  return place
end

-- The place is won, a known one or a new one: the nest holds it as a clearing. Not where such a nest stands, or was
-- founded since.
local function take(n,ruin,place,tick)
  if place and (stands(place) or place.founded and ruin.tick<=place.founded) then return end
  if not place then
    local st,rows=sites.state(),{}
    for _,row in ipairs(st.won or {}) do if lasts(row,tick) then rows[#rows+1]=row end end
    st.won=rows
    if #rows==KEPT then return end
    place={p=ruin.p,seen=ruin.tick}
    rows[#rows+1]=place
  end
  place.seen,place.nest,place.founded,place.fell=math.max(place.seen,ruin.tick),nil,nil,nil
  sites.clear(n,place.p,place.seen,true)
end

-- The wave tells its base of the places it won, once a member nest hears it (hears() is that nest or nil).
function won.report(s,wave,hears,tick)
  local base=wave.ruins and bases.get(s,wave.base)
  if not (base and permitted() and hears()) then return end
  local kept={}
  for _,ruin in ipairs(wave.ruins) do
    local place=place_of(ruin.p,tick)
    local n=nearest(s,base,place and place.p or ruin.p)
    if not n or left_standing(base.book,wave.notes,ruin.p,tick) then kept[#kept+1]=ruin
    else take(n,ruin,place,tick) end
  end
  wave.ruins=kept[1] and kept
end

-- The won places the point belongs to.
local function rows_at(p,tick)
  local rows={}
  for _,row in ipairs(sites.state().won or {}) do
    if within(row.p,p,PLACE) and lasts(row,tick) then rows[#rows+1]=row end
  end
  return rows
end

-- The point belongs to a won place.
function won.holds(p,tick) return rows_at(p,tick)[1]~=nil end

-- A turret that the nest's base knows to stand reaches the place or comes near to it, wherever it faces: a nest is wide.
local function in_reach(n,p,tick)
  return turret_cover.covered(sites.standing((bases.book(storage.fed_combat,n)),tick),p)
end

-- Whether founders of the nest may go to the place, or build there now. Any place that is not a won one is free; one that
-- the nest or its founders hold for won is closed once it is none any more.
function won.allows(n,p,tick,marked)
  local here=rows_at(p,tick)
  if not here[1] then return not marked end
  for _,row in ipairs(here) do if row.founded then return false end end
  local st,standing=sites.state(),0
  for _,row in ipairs(st.won) do if stands(row) then standing=standing+1 end end
  return permitted() and standing<STANDING and tick>=(st.won_ready or 0) and not in_reach(n,p,tick)
end

-- The founders of the nest find something near the point that keeps them from settling there.
local function occupied(n,p)
  local surface=n.surface
  local function finds(types,radius,owners)
    if owners and not owners[1] then return false end
    return surface.find_entities_filtered{type=types,force=owners,position=p,radius=radius,limit=1}[1]~=nil
  end
  return finds('unit-spawner',PLACE) or finds(machines,APART,contacts.player_forces(n))
    or finds(weapons.turrets,PLACE,contacts.hostile_forces(n))
end

-- Where the founders of the nest build at a won place, or nil: then they do not come again.
function won.spot(n,p,tick)
  local spot=not occupied(n,p) and n.surface.find_non_colliding_position(n.name,p,ASIDE,1)
  if spot and not occupied(n,spot) and sites.in_distance(n,spot) and sites.safe(n,spot,tick) and not in_reach(n,spot,tick) then
    return spot
  end
  sites.forget_clearings(n,p)
end

-- The nest founded another one there.
function won.settled(n,p,built,tick)
  local here=rows_at(p,tick)
  if not here[1] then return end
  for _,row in ipairs(here) do row.nest,row.founded=built,tick end
  sites.state().won_ready=tick+PAUSE
  sites.forget_clearings(n,p)
end

-- A nest died: its place rests from now on.
function won.on_nest_died(event)
  for _,row in ipairs(storage.fed_colonies and storage.fed_colonies.won or {}) do
    if row.nest==event.entity then row.fell=event.tick end
  end
end

return won
