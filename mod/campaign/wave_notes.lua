-- Wave notes (spec 5.7.1, 5.2.7): a commanded wave carries what its own
-- members saw and suffered, and its base learns it only when the wave comes
-- back within the base's call radius of a living member nest. A wave that
-- never comes back files nothing but its loss record.
--
-- Record shapes (shared interface):
--   wave.notes = {
--     cards={card},               -- the scout's card shape (intelligence); a
--                                 -- wave card names no origin nest
--     defenses={sighting},        -- {id, name, type, position, reach, quality=name, seen, destroyed=tick|nil,
--                                 -- silent=tick|nil: it showed that it cannot fire (defences),
--                                 -- stranger=true|nil: it belongs to no players and is no target}
--     sightings_changed=true|nil, -- defenses changed since the last delivery
--     gone={[turret id]=tick}|nil, -- turrets of the book alone whose spot a member
--                                 -- saw empty: mined or replaced
--     missing={[card id]=tick}|nil, -- cards of the book whose spot a member saw
--                                 -- without the building
--     breaches={{position, tick, type, near}}, -- near as in the book, below
--     closed={[place]=tick}|nil,  -- breaches of the book whose hole a member saw
--                                 -- closed again (intelligence.note_closed)
--     open_traps={[place]=tick}|nil, -- traps of the book a member saw without a
--                                 -- turret (intelligence.note_open_traps)
--     deaths={[sector]={[damage_type]=slots}},  -- the base has not been told of:
--                                 -- the sector the wave was sent to, else where
--                                 -- they died
--     help_deaths={[sector]=slots}|nil, -- those of them that died defending a nest
--     repair={[key]={rate, tick}},              -- by kind of turret (defences.key), 24 at most
--     fire={[key]={damage, ticks, hits, tick}}|nil, -- what seen turrets dealt the
--                                 -- wave, over the ticks they fired and in how many
--                                 -- hits (notes.hit); no hits in a note of a 0.33 save
--     reaches={[name]={factor, tick}}|nil, -- the kinds of turrets that hit the wave from beyond
--                                 -- their reach, and far those of one such hit, with its tick (defences)
--     unreachable={[sector]={seen=tick}}|nil, -- as in the book, below
--     firing={[turret id]={from, last, till}}|nil, -- the turrets firing on it now
--     spot={id, position, found, others={[id]=true}, company, single=tick, told}|nil,
--                                 -- what it found where its target's card sent it (judge)
--     lures={{position, seen, company}}|nil, -- lures of earlier spots and merged waves,
--                                 -- until the base is told of them
--     scanned=tick}               -- the last scan (one scan per tick)
--   wave.fire = {gun=tick, support=tick, nowhere=tick, foe=tick, unknown=unit}|nil -- when a turret it can keep out of
--                                 -- hit a member last, one of its support group, and one where nothing it knew fires,
--                                 -- and when anybody who is no building did; the member that sees one that
--                                 -- fires on it and that neither its notes nor its book hold
--   book.defenses[i].destroyed = tick  -- a survivor saw the turret gone;
--                                      -- a later sighting replaces the record
--   book.defenses[i].unconfirmed = tick -- a unit saw its spot empty; a later
--                                      -- sighting replaces the record
--   book.breaches = {{position, tick, type, near}}, newest first, at most 16
--     of walls and gates and 16 of turrets, from waves and reconnaissance
--     parties (intelligence.file_breaches); near={[turret id]=true} stood at
--     the spot when it opened
--   book.repair = {[key]={rate, tick}}    -- health per second regained by
--                                         -- attacked defenses; Task 19 reads
--                                         -- it, 0 when absent
--   book.fire = {[key]={rate, hit, tick}}   -- damage per second, before the
--                                         -- victims' resistances, that one
--                                         -- turret of the kind deals while it
--                                         -- fires, and the mean damage of one of
--                                         -- its hits (nil in a row of a 0.33
--                                         -- save); target_order reads it
--   book.reaches = {[name]={factor, tick}} -- how many times as far as its prototype says
--                                         -- a kind of turret was felt to fire, and when that
--                                         -- was proven last, 24 at most
--   book.unreachable = {[sector]={seen=tick}} -- target sectors a wave could not
--                                         -- walk to, or where it attacked without
--                                         -- headway (bases.note_unreachable), the 32
--                                         -- newest; wave_targets reads it
--   book.vanished = {{id, seen=tick}}     -- cards whose spot a unit saw without
--                                         -- the building (intelligence.forget_cards),
--                                         -- the 32 newest
--   book.lures = {{position, seen, company}} -- spots where a wave found only the
--                                         -- building it was sent to and at most two more
--                                         -- (company=true where there were any)
--                                         -- (bases.note_lure), the 16 newest
--   book.deaths, book.help_deaths         -- death_memory.lua
--   book.traps, book.lost_ways            -- traps.lua
-- Books are reached through bases.book (bases.get for a base id).
local intel=require('field.intelligence')
local deaths=require('campaign.death_memory')
local roster=require('campaign.wave_roster')
local contacts=require('field.contact_map')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local registry=require('field.nest_registry')
local ordered=require('field.ordered')
local weapons=require('compat.weapons')
local defences=require('compat.defences')
local traps=require('field.traps')
local won_places=require('campaign.won_places')
local adaptation=require('campaign.adaptation')
local notes={call_radius={easy=96,medium=128,hard=160,nightmare=192}}
local CARDS,DEFENSES=intel.trip_cards,intel.trip_defenses
-- A turret fires on while it hits again within its cooldown and a second. Its
-- kind has a rate from 300 ticks of fire on, all its turrets together. The
-- notes follow at most 64 turrets at once.
local FIRE_PAUSE,FIRE_TICKS,FIRING=60,300,64
-- So long after it felled what gives or carries power a wave takes guns that fall silent for its doing: a laser shows
-- its sign three seconds after its line is cut (defences).
local DARKENS=600

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

function notes.of(wave)
  wave.notes=wave.notes or {cards={},defenses={},breaches={},deaths={},repair={}}
  return wave.notes
end

-- The sector the wave was sent to by its last order (ruling T37-3): the breach
-- it was called to, also on its way back from there, the target it stages for
-- while it holds, whatever its plan strikes, else its target. For a wave that defends a
-- nest it is the sector of that. Nil while it marches a trail.
local function sent_to(wave)
  if wave.phase=='defending' then return wave.defense.sector end
  local target=wave.phase=='holding' and wave.aim or wave.target
  return wave.breach_sector or target and target.sector
end

-- A tracked member died: its slots count for the sector the wave was sent to,
-- whose guns reach into the ones beside it, else where it died, under the damage
-- type that killed it, the unit the death memory and the loss record use. What a wave
-- loses at a nest it defends counts among the helpers' deaths too (nest_help).
function notes.death(wave,unit,damage_type,slots)
  local sector=sent_to(wave) or contacts.sector(unit.position)
  local own=notes.of(wave)
  local row=own.deaths[sector] or {}
  own.deaths[sector]=row
  local kind=damage_type and damage_type.name or 'unknown'
  row[kind]=(row[kind] or 0)+slots
  if wave.phase=='defending' then
    own.help_deaths=own.help_deaths or {}
    own.help_deaths[sector]=(own.help_deaths[sector] or 0)+slots
  end
end

local function follow(own,id,tick,till)
  local count=0
  for known,bout in pairs(own.firing) do
    if bout.till<tick then own.firing[known]=nil else count=count+1 end
  end
  if count<FIRING then own.firing[id]={from=tick,last=tick,till=till} end
end

-- A turret that the wave has not felt for a while hit it: one that it had for silent is not, and it plans anew.
local function awake(wave,own,book,turret,tick)
  local bout=own.firing and own.firing[turret.unit_number]
  if bout and bout.till>=tick or not intel.fires(own,book,turret,tick) then return end
  if wave.plan or wave.phase=='staging' then wave.replan=true end
end

local function holds(defenses,id)
  for _,d in ipairs(defenses or {}) do
    if d.id==id then return true end
  end
  return false
end

-- A turret of a player hit a tracked member that sees it (on_entity_damaged):
-- the observed fire rate of its kind (spec 5.2.14, point 4) is the damage over
-- the ticks between its hits. The first volley only starts the clock. One that hits it from beyond
-- the reach known shows that also where the member does not see it (defences.hit). wave.hurt is the tick a
-- member was hit last, wave.fire says by what (wave_march). The group is that of the member.
function notes.hit(event,group)
  local unit,turret=event.entity,event.cause
  local wave=turret and turret.valid and roster.within(unit,group)
  if not wave then return end
  wave.hurt=event.tick
  -- Nobody turns on artillery that covers all the country.
  local gun,far=contacts.player_defense(turret),defences.covers_country(turret.type,turret.name)
  wave.fire=wave.fire or {}
  if not gun then
    if turret.force~=unit.force and not far then wave.fire.foe=event.tick end
    return
  end
  if not far then
    wave.fire.gun=event.tick
    if wave.support and group.unique_id==wave.support.id then wave.fire.support=event.tick end
  end
  local own,base=notes.of(wave),bases.get(storage.fed_combat,wave.base)
  defences.hit(own,base and base.book.reaches,event)
  awake(wave,own,base and base.book,turret,event.tick)
  if distance(unit.position,turret.position)>units.sight(unit)^2 then return end
  local profile,tick=weapons.of(turret),event.tick
  local id,till=turret.unit_number,tick+FIRE_PAUSE+(profile.cooldown or 0)
  own.firing=own.firing or {}
  local bout=own.firing[id]
  if not bout or bout.till<tick then
    if not (holds(own.defenses,id) or base and holds(base.book.defenses,id)) then wave.fire.unknown=unit end
    return follow(own,id,tick,till)
  end
  if tick==bout.from then return end
  own.fire=own.fire or {}
  local key=defences.filed(profile,turret.name)
  local row=own.fire[key] or {damage=0,ticks=0,hits=0}
  own.fire[key]=row
  row.damage,row.ticks,row.tick=row.damage+event.original_damage_amount,row.ticks+tick-bout.last,tick
  row.hits=row.hits and row.hits+1
  defences.bound_rates(own.fire)
  bout.last,bout.till=tick,till
end

-- The health a turret of the key was given back a second while the wave attacked it.
function notes.note_repair(wave,key,rate,tick)
  local rates=notes.of(wave).repair
  rates[key]={rate=rate,tick=tick}
  defences.bound_rates(rates)
end

-- The tracked member nearest the group position (ties to the lower unit
-- number): it scans for the wave and probes its trail.
function notes.observer(wave)
  local g=wave.group
  local p=g.position
  local best,nearest
  for _,unit in ipairs(g.members) do
    if unit.valid and wave.members[unit.unit_number] then
      local d=distance(unit.position,p)
      if not best or d<nearest or (d==nearest and unit.unit_number<best.unit_number) then best,nearest=unit,d end
    end
  end
  return best
end

-- The wave's spot is a lure that is not in its list yet.
local function lure(own)
  local spot=own.spot
  return spot and spot.single and not spot.company and not spot.told and spot or nil
end

-- It goes into the wave's list, which outlives the spot, as a book keeps it.
local function keep_lure(own)
  local spot=lure(own)
  if not spot then return end
  bases.note_lure(own,spot.position,spot.single,spot.others and true)
  spot.told=true
end

-- The decoy lure (spec 5.7.6): a wave on its way from staging to its target's
-- card judges the spot. It is a lure when the wave saw a building there, stood
-- within half its sight of it, and saw no turret and at most two other objectives
-- within 24 tiles of it on the whole way: a few cheap buildings side by side are
-- as good a decoy as one. An objective on the spot itself is that building: a
-- decoy may have been built again. A target the wave goes on to says nothing: it
-- may have razed the others itself. A crowded scan proves nothing.
local function judge(wave,own,unit,cards,defenses,tick)
  local target=wave.phase=='dispatched' and wave.target
  local card=target and target.kind~='further' and target.card
  if not card then return end
  if not own.spot or own.spot.id~=card.id then
    keep_lure(own)
    own.spot={id=card.id,position={x=card.position.x,y=card.position.y}}
  end
  local spot=own.spot
  for _,e in ipairs(cards) do
    if contacts.on_spot(e.position,spot.position) then spot.found=true
    elseif contacts.together(e.position,spot.position) then
      spot.others=spot.others or {}
      spot.others[e.id]=true
    end
  end
  spot.company=spot.company or table_size(spot.others or {})>contacts.decoys
  for _,d in ipairs(defenses) do spot.company=spot.company or contacts.together(d.position,spot.position) end
  if spot.found and not defenses.crowded
      and distance(unit.position,spot.position)<=(units.sight(unit)/2)^2 then spot.single=tick end
end

-- A turret of the book that should stand in the unit's sight and that the scan
-- does not show is gone (ruling T37-4), with the tick of the first look, until it
-- is seen again. The wave's own sightings carry their mark themselves.
local function note_gone(own,book,unit,defenses,known,tick)
  local gone,p,sight=own.gone or {},unit.position,units.sight(unit)
  for _,d in ipairs(book and book.defenses or {}) do
    if defenses.standing[d.id] then gone[d.id]=nil
    elseif not (known[d.id] or gone[d.id]) and bases.standing(d) and distance(d.position,p)<=sight^2 then
      gone[d.id]=tick
    end
  end
  own.gone=next(gone) and gone
end

-- The member that a turret nobody knew has hit since the last scan, once: it stands where the turret is seen.
local function hit_by_unknown(wave)
  local unit=wave.fire and wave.fire.unknown
  if not unit then return end
  wave.fire.unknown=nil
  return unit.valid and wave.members[unit.unit_number] and unit or nil
end

-- One scan per poll visit from the member hit by an unknown turret, else from the observing one, within its own sight.
-- A turret the notes hold inside that sight which a full scan no longer shows
-- is marked destroyed, one only the book holds is gone. A turret that hits the wave is not silent, whatever sign it
-- shows. When turrets fell silent since the wave cut their power (wave.cut, its tick), the nearest of them is the place that
-- went dark (wave.dark), which calls the others (field/breach).
-- Returns the defense sightings new to the notes, and those of turrets that were silent and are no more.
function notes.observe(s,wave,tick)
  local unit=hit_by_unknown(wave) or notes.observer(wave)
  if not unit then return {} end
  local own=notes.of(wave)
  own.scanned=tick
  local base,known,last=bases.get(s,wave.base),{},{}
  for _,d in ipairs(own.defenses) do known[d.id],last[d.id]=true,d end
  -- Of two sightings the wave goes by the newer (wave_cards.turrets).
  for _,held in ipairs(base and base.book.defenses or {}) do
    if not last[held.id] or held.seen>last[held.id].seen then last[held.id]=held end
  end
  local defenses,cards=intel.wave_scan(own,unit,tick,base and base.anchor or wave.group.position,
    base and bases.lures(base.book,tick) or {})
  intel.confirm(own,base and base.book,unit,tick)
  intel.note_closed(own,base and base.book,unit,tick)
  intel.note_open_traps(own,base and base.book,unit,tick,defenses)
  judge(wave,own,unit,cards,defenses,tick)
  local seen,fresh,dark={},{},{}
  for _,d in ipairs(defenses) do
    seen[d.id]=true
    local bout=own.firing and own.firing[d.id]
    if bout and bout.till>=tick then d.silent=nil end
    if not known[d.id] or last[d.id].silent and not d.silent then fresh[#fresh+1]=d end
    if d.silent and not d.stranger and last[d.id] and not last[d.id].silent then dark[#dark+1]=d end
  end
  if dark[1] and wave.cut and tick-wave.cut<=DARKENS then
    local p=unit.position
    table.sort(dark,function(a,b)
      local da,db=distance(a.position,p),distance(b.position,p)
      return da<db or da==db and a.id<b.id
    end)
    wave.cut,wave.dark=nil,{type=dark[1].type,position={x=dark[1].position.x,y=dark[1].position.y},tick=tick}
  end
  if #defenses>0 then own.sightings_changed=true end
  if not defenses.blind then
    note_gone(own,base and base.book,unit,defenses,known,tick)
    local p,sight=unit.position,units.sight(unit)
    for _,d in ipairs(own.defenses) do
      if not seen[d.id] and not d.destroyed and distance(d.position,p)<=sight^2 then
        d.destroyed=tick
        own.sightings_changed=true
      end
    end
  end
  return fresh
end

-- The living member nest of the wave's base nearest the group, within the
-- base's call radius. A member standing at a home tile is always inside it.
local function receiver(s,wave)
  local base=bases.get(s,wave.base)
  if not base then return end
  local radius=notes.call_radius[settings.global['fed-difficulty'].value]
  local p=wave.group.position
  local best,nearest
  for _,e in ipairs(bases.members(s,base)) do
    local n=e.nest
    if contacts.is_nest(n) and n.active then
      local d=distance(n.position,p)
      if d<=radius^2 and (not best or d<nearest) then best,nearest=n,d end
    end
  end
  return best
end

local function copy(t)
  local c={}
  for k,v in pairs(t) do c[k]=v end
  return c
end

-- The kinds of turrets the wave saw fire long enough for a rate, in order.
local function fired(own)
  local keys={}
  for _,key in ipairs(ordered.keys(own.fire)) do
    if own.fire[key].ticks>=FIRE_TICKS then keys[#keys+1]=key end
  end
  return keys
end

-- The newer rate of a kind of turret replaces the older, with the mean hit of a fire rate.
local function file_rate(rates,key,rate,tick,hit)
  local old=rates[key]
  if not old or old.tick<=tick then rates[key]={rate=rate,hit=hit,tick=tick} end
  defences.bound_rates(rates)
end

-- Something the base has not been told yet.
local function pending(own)
  return own.sightings_changed or own.gone or own.missing or own.closed or own.open_traps or own.unreachable or own.lures or lure(own)
    or #own.cards>0 or next(own.deaths)~=nil or #own.breaches>0 or next(own.repair)~=nil or #fired(own)>0 or own.reaches
end

-- The base learns what the wave lost at the nests it defended.
local function file_help(s,base_id,own,tick)
  for _,sector in ipairs(ordered.keys(own.help_deaths)) do deaths.record_help(s,base_id,sector,own.help_deaths[sector],tick) end
end

-- The sectors one holder could not reach join another's.
local function join_unreachable(into,from)
  for _,sector in ipairs(ordered.keys(from)) do bases.note_unreachable(into,sector,from[sector].seen) end
end

-- The way the wave is inside by, else the one its front came in by before it died there
-- (breach.regroup).
local function way_in(wave) return wave.inside or wave.entered end

-- What a wave that came in through a hole makes of it (ruling T37-12): 'won' as soon as
-- it destroyed a building behind it, also while it fights on, and once it is on its way
-- back or at its end 'open' when it did, or 'trap' when it did not and lost half its
-- dispatch slots, with the slots lost. nil while it has nothing new to say.
local function verdict(wave,ending)
  local way=way_in(wave)
  if not way or way.told then return end
  if way.beside and not way.razed then return end
  local out=not ending and (wave.phase=='dispatched' or wave.phase=='breach')
  if way.razed then return not out and 'open' or not way.known and 'won' or nil end
  local sent=wave.dispatch_slots or way.slots
  if not out and 2*wave.slots<=sent then return 'trap',sent-wave.slots end
end

-- Delivers the notes at the receiving nest and keeps the wave's own defense
-- sightings for its next scans. Returns true when the wave delivered; notes
-- with nothing new deliver nothing, and the nest witnesses nothing. ending is true for
-- a wave that is dissolved now.
function notes.deliver(s,wave,tick,ending)
  local own=notes.of(wave)
  local base=bases.get(s,wave.base)
  won_places.report(s,wave,function() return receiver(s,wave) end,tick)
  local judged,lost=verdict(wave,ending)
  if not (base and (judged or pending(own))) then return false end
  local nest=receiver(s,wave)
  if not nest then return false end
  local book=base.book
  -- The book gets copies: the wave keeps scanning its own sightings.
  local filed={}
  for i,d in ipairs(own.defenses) do filed[i]=copy(d) end
  intel.file_sightings(s,nest,own.cards,filed,tick)
  for _,d in ipairs(own.defenses) do
    if d.destroyed then intel.mark_gone(book,d.id,'destroyed',d.destroyed) end
  end
  for _,id in ipairs(ordered.keys(own.gone)) do intel.mark_gone(book,id,'unconfirmed',own.gone[id]) end
  intel.forget_cards(book,own.missing)
  intel.file_breaches(book,own.breaches)
  intel.close_breaches(book,own)
  if judged then
    local way=way_in(wave)
    if judged=='trap' then traps.file(book,way.position,lost,way.tick)
    elseif not way.beside then (judged=='open' and traps.clear or traps.won)(book,way.position) end
    way.known,way.told=way.razed,judged~='won' or nil
  end
  intel.open_traps(book,own)
  join_unreachable(book,own.unreachable)
  local fell={}
  for _,sector in ipairs(ordered.keys(own.deaths)) do
    local row=own.deaths[sector]
    for _,kind in ipairs(ordered.keys(row)) do
      deaths.record(s,base.id,sector,kind,row[kind],tick)
      fell[kind]=(fell[kind] or 0)+row[kind]
    end
  end
  deaths.learn(s,base.id,fell,wave.slots)
  file_help(s,base.id,own,tick)
  book.repair=book.repair or {}
  for _,key in ipairs(ordered.keys(own.repair)) do
    file_rate(book.repair,key,own.repair[key].rate,own.repair[key].tick)
  end
  book.fire=book.fire or {}
  for _,key in ipairs(fired(own)) do
    local row=own.fire[key]
    file_rate(book.fire,key,row.damage*60/row.ticks,row.tick,row.hits and row.damage/row.hits)
    own.fire[key]=nil
  end
  defences.learn(book,own.reaches)
  own.reaches=nil
  keep_lure(own)
  for _,row in ipairs(own.lures or {}) do bases.note_lure(book,row.position,row.seen,row.company) end
  registry.witness(s,nest.unit_number,tick)
  own.cards,own.breaches,own.deaths,own.repair={},{},{},{}
  own.help_deaths=nil
  own.sightings_changed,own.gone,own.missing,own.closed,own.open_traps,own.unreachable,own.lures=nil,nil,nil,nil,nil,nil,nil
  return true
end

-- The spots either wave saw empty, without those where the merged sightings saw
-- the turret stand since.
local function join_gone(a,b)
  local gone=a.gone or {}
  for _,id in ipairs(ordered.keys(b.gone)) do gone[id]=math.max(gone[id] or 0,b.gone[id]) end
  for _,d in ipairs(a.defenses) do
    if gone[d.id] and d.seen>gone[d.id] then gone[d.id]=nil end
  end
  a.gone=next(gone) and gone
end

-- The latest destroyed mark per turret id in the lists.
local function destroyed_marks(lists)
  local marks={}
  for _,list in ipairs(lists) do
    for _,d in ipairs(list) do
      if d.destroyed and (not marks[d.id] or d.destroyed>marks[d.id]) then marks[d.id]=d.destroyed end
    end
  end
  return marks
end

-- A merged wave's notes go to the wave that took its units. Cards: the newer
-- copy per id, without those either wave saw missing since, then the
-- best-ranked from the base anchor within the trip bound, as a trip keeps
-- them. Defense sightings: the newer copy per id within the trip bound, and a
-- destroyed mark from either wave stands unless the kept sighting saw the
-- turret standing after it, and so does the spot one of them saw empty. Deaths
-- and fire are summed, breaches joined within the book's bounds without those either
-- saw closed since, the newer repair rate per kind of turret kept, and the sectors neither
-- could walk to. The lures its base was not told of go along, and so do the longer reaches of turrets
-- they felt: a first such hit on each makes two.
function notes.absorb(s,into,from)
  local a,b=notes.of(into),notes.of(from)
  local function id(row) return row.id end
  local base=bases.get(s,into.base)
  local cards=intel.rank_cards(bases.merge(a.cards,b.cards,math.huge,'seen',id),base and base.anchor or into.group.position,
    base and bases.lures(base.book,math.max(a.scanned or 0,b.scanned or 0)) or {})
  for _,id in ipairs(ordered.keys(b.missing)) do
    a.missing=a.missing or {}
    a.missing[id]=math.max(a.missing[id] or 0,b.missing[id])
  end
  intel.drop_cards(cards,a.missing)
  a.cards={}
  for i=1,math.min(CARDS,#cards) do a.cards[i]=cards[i] end
  local marks=destroyed_marks{a.defenses,b.defenses}
  a.defenses=bases.merge(a.defenses,b.defenses,DEFENSES,'seen',id)
  for _,d in ipairs(a.defenses) do
    local mark=marks[d.id]
    if mark and d.seen<=mark then d.destroyed=mark end
  end
  join_gone(a,b)
  a.sightings_changed=a.sightings_changed or b.sightings_changed
  for _,sector in ipairs(ordered.keys(b.deaths)) do
    local row=a.deaths[sector] or {}
    a.deaths[sector]=row
    for _,kind in ipairs(ordered.keys(b.deaths[sector])) do row[kind]=(row[kind] or 0)+b.deaths[sector][kind] end
  end
  for _,sector in ipairs(ordered.keys(b.help_deaths)) do
    a.help_deaths=a.help_deaths or {}
    a.help_deaths[sector]=(a.help_deaths[sector] or 0)+b.help_deaths[sector]
  end
  a.breaches=intel.merge_breaches(a.breaches,b.breaches)
  for _,name in ipairs{'closed','open_traps'} do
    for _,place in ipairs(ordered.keys(b[name])) do
      a[name]=a[name] or {}
      a[name][place]=math.max(a[name][place] or 0,b[name][place])
    end
  end
  intel.close_breaches(a,a)
  for _,key in ipairs(ordered.keys(b.repair)) do
    local rep,old=b.repair[key],a.repair[key]
    if not old or old.tick<rep.tick then a.repair[key]=rep end
  end
  defences.bound_rates(a.repair)
  keep_lure(b)
  for _,row in ipairs(b.lures or {}) do bases.note_lure(a,row.position,row.seen,row.company) end
  join_unreachable(a,b.unreachable)
  for _,key in ipairs(ordered.keys(b.fire)) do
    a.fire=a.fire or {}
    local row,more=a.fire[key],b.fire[key]
    a.fire[key]=row and {damage=row.damage+more.damage,ticks=row.ticks+more.ticks,
      hits=row.hits and more.hits and row.hits+more.hits,tick=math.max(row.tick,more.tick)} or more
  end
  defences.bound_rates(a.fire or {})
  defences.learn(a,b.reaches)
  for _,name in ipairs(ordered.keys(b.far)) do defences.note_far(a,name,b.far[name]) end
end

-- The way the base sent the wave and where to: to the hole it was called to, else to its target. One that
-- defends a nest has no way. Nil where the base knows no place.
local function sent_by(base,wave)
  if wave.phase=='defending' then return nil,wave.defense.post end
  local target=not wave.breach_sector and wave.target or {}
  local place=target.goal or wave.way and wave.way.position
  return place and (target.way or {base.anchor,place}),place
end

-- A wave that never came back, sent out or not, or that was dissolved on its way:
-- the slots the base has not been told are dead count as deaths in the sector it was
-- sent to, those lost at a nest it defended also as helpers' deaths, and the base knows
-- which way it sent it (ruling T37-12). Nothing else reaches the base, not even how they
-- died: it takes the turrets it knows on that way for their killers, by their fire.
function notes.file_loss(s,wave,tick)
  local base,way=bases.get(s,wave.base),wave.way
  local came=way_in(wave)
  if base and way and not (came and (came.known or came.told)) then
    traps.lose(base.book,way.position,wave.half_of or wave.id,way.slots,tick)
  end
  local sector,slots=sent_to(wave),0
  local own=notes.of(wave)
  local rows=own.deaths
  for _,place in ipairs(ordered.keys(rows)) do
    for _,kind in ipairs(ordered.keys(rows[place])) do slots=slots+rows[place][kind] end
  end
  if base and sector and slots>0 then
    local path,place=sent_by(base,wave)
    local shares=adaptation.suspects(base.book,path,place,tick)
    if not next(shares) then deaths.record(s,wave.base,sector,nil,slots,tick) end
    for _,kind in ipairs(ordered.keys(shares)) do
      shares[kind]=slots*shares[kind]
      deaths.record(s,wave.base,sector,kind,shares[kind],tick)
    end
    deaths.learn(s,wave.base,shares,wave.slots)
  end
  file_help(s,wave.base,own,tick)
end

return notes
