-- What a wave knows of the other side, from its own notes and the book of its base: the turrets that stand, and the
-- buildings it may go for: the cards it holds itself and those its base holds, less what it saw
-- missing and what it does not go for again, and the order in which it razes them. What it does with
-- them is the work of the modules that ask (wave_orders, field/breach).
local bases=require('field.bases')
local contacts=require('field.contact_map')
local defences=require('compat.defences')
local wave_cards={aside_limit=64,together=16}

local ASIDE,TOGETHER=wave_cards.aside_limit,wave_cards.together
local RAILS={}
for _,kind in ipairs(contacts.rails) do RAILS[kind]=true end

-- The targets a wave does not go for again (wave.aside, the 64 newest): {id=} of a
-- building that was its goal or that it gave up, {position=} of a strike that could not
-- reach its place or had no end, with everything within 16 tiles of it. A turret seen is a
-- target like a building once the wave goes on. gave marks what it gave up: its goal is set aside as it
-- sets out for it.
function wave_cards.set_aside(wave,row)
  wave.aside=wave.aside or {}
  table.insert(wave.aside,row)
  if #wave.aside>ASIDE then table.remove(wave.aside,1) end
end

function wave_cards.means(row,card)
  return row.id==card.id or row.position and (row.position.x-card.position.x)^2+(row.position.y-card.position.y)^2<=TOGETHER^2
end

-- Whether the wave has set the card aside, and whether only for lack of headway.
local function aside(wave,card)
  local any,held=false,true
  for _,row in ipairs(wave.aside or {}) do
    if wave_cards.means(row,card) then any,held=true,held and row.held end
  end
  return any,any and held
end

-- What the wave gave up without headway among the rows {card=, held=} is a target again.
function wave_cards.take_back(wave,rows)
  for i=#wave.aside,1,-1 do
    for _,row in ipairs(rows) do
      if wave_cards.means(wave.aside[i],row.card) then
        table.remove(wave.aside,i)
        break
      end
    end
  end
end

-- The cards a wave knows, once each: those in its own notes, then those in its
-- base's book, less those it saw missing and those it has set aside. With a tick the
-- turrets its members saw standing are in the list too, and what it sees then and gave up
-- only for lack of headway; second the ids of the latter.
function wave_cards.known(s,wave,tick)
  local base,own=bases.get(s,wave.base),wave.notes or {}
  local list,known,again={},{},{}
  for _,cards in ipairs{own.cards or {},base and base.book.cards or {},tick and own.defenses or {}} do
    for _,card in ipairs(cards) do
      if not (known[card.id] or card.destroyed or own.missing and own.missing[card.id]) then
        local out,held=aside(wave,card)
        if not out or held and card.seen==tick then
          known[card.id]=true
          again[card.id]=out or nil
          list[#list+1]=card
        end
      end
    end
  end
  return list,again
end

-- Whether a wave that is done with its plan may go on to the card. Rails are nothing to go on to: on 2.1 an
-- order on a place with rails alone never sets out, and a wave beside a railway would try one after another.
function wave_cards.worth(card) return not RAILS[card.kind] end

-- The turrets the wave counts as standing: its base book's seen turrets,
-- less those its own notes (5.7.1, not delivered yet) saw destroyed or whose
-- spot they saw empty since, and the turrets only its notes hold, standing. A
-- turret the book knows is added from the notes only when the wave saw it
-- standing after another unit found its spot empty; a destroyed one never is:
-- a unit number does not come back. Of a turret both know the newer sighting counts. Each has the
-- reach that the wave or its base felt guns of its kind to have (defences.felt). One that the newer sighting saw
-- silent lately fires at nobody and is left out (defences.loud).
local function standing(base,wave)
  local own,empty=wave.notes and wave.notes.defenses or {},wave.notes and wave.notes.gone or {}
  local gone,known,latest={},{},{}
  for _,d in ipairs(own) do
    if d.destroyed then gone[d.id]=true else latest[d.id]=d end
  end
  for _,d in ipairs(base and base.book.defenses or {}) do known[d.id]=d end
  local list={}
  for _,held in ipairs(base and base.book.defenses or {}) do
    local mine=latest[held.id]
    local d=mine and mine.seen>held.seen and mine or held
    if bases.standing(held) and not gone[d.id] and not (empty[d.id] and d.seen<=empty[d.id]) then list[#list+1]=d end
  end
  for _,d in ipairs(own) do
    local held=known[d.id]
    if not d.destroyed and (not held or not held.destroyed and held.unconfirmed and d.seen>held.unconfirmed) then
      list[#list+1]=d
    end
  end
  return list
end

function wave_cards.turrets(s,wave)
  local base=bases.get(s,wave.base)
  local list=standing(base,wave)
  return defences.felt(defences.loud(list),base and base.book.reaches,wave.notes and wave.notes.reaches)
end

-- Of those of players left out the one nearest to the group, or nil: nothing is weaker than a gun that cannot fire.
function wave_cards.silenced(s,wave)
  local list=standing(bases.get(s,wave.base),wave)
  local fires,p,best,nearest={},wave.group.position
  for _,d in ipairs(defences.loud(list)) do fires[d.id]=true end
  for _,d in ipairs(list) do
    local off=(d.position.x-p.x)^2+(d.position.y-p.y)^2
    if not fires[d.id] and not d.stranger and (not best or off<nearest or off==nearest and d.id<best.id) then best,nearest=d,off end
  end
  return best
end

-- The order in which a wave razes: the rows {card=, d=} at its goal first, then by
-- purpose rank, distance, lower id.
function wave_cards.raze_order(rows)
  table.sort(rows,function(a,b)
    if a.goal~=b.goal then return a.goal==true end
    local ra,rb=a.card.purpose_rank or 0,b.card.purpose_rank or 0
    if ra~=rb then return ra>rb end
    if a.d~=b.d then return a.d<b.d end
    return a.card.id<b.card.id
  end)
  return rows
end

return wave_cards
