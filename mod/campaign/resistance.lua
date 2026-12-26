-- What an adapted animal resists. The game knows resistances only by kind of animal, so an adapted one stays the
-- plain animal it is, with its name in every list and statistic, and carries a mark: the set of damage types it
-- resists and the step in percent. As a hit lands the script gives back what the animal resists of it.
--
-- * Types: those that turrets and ammunition deal (damage_types). A set is one of them, two, or all, named by
--   its types, as "physical", "laser+physical" or "all".
-- * How much: the step in percent against every type of the set, or what the animal has by itself where that is
--   more. A type that comes in many small hits, as from a gun or a laser, also loses a flat part of each hit, the
--   more the larger the animal: a share of the usual hit of that type, on top of what the animal takes off by
--   itself. One heavy hit, as of a rocket, is not answered so, nor is fire, whose tiny hits a flat part would undo
--   as a whole. From HARD on, the highest step of Nightmare for a set of this size, the percent alone is hard enough.
-- * Small animals go no higher than SMALL_MOST: the first defences of a map must hold them. One of another mod with more
--   health than a biter of the Nightmare tier goes only as far as that one is tough at 90 percent (compat.species).
-- * A hit is reckoned as the engine does it (rest_of). The engine has taken the damage off when the script hears
--   of it, so the script puts the difference back. That also holds for a hit that would kill: an animal without
--   health lives on if it gets some in that event. Such a hit does not tell what the animal had, so the mark
--   keeps it.
--
-- storage.fed_adaptation.marks = {[unit number]={unit=, name=, against=set, step=percent, health=, tick=}}: health
-- is what the animal had at the tick it was marked or last hit.
-- numbers = {the unit numbers of the marks}, swept = the place in it that was looked at last: an animal that
-- vanished without an event loses its mark in its turn (sweep).
local species=require('compat.species')
local units=require('campaign.brood_units')
local resistance={}

-- The share of a usual hit that the flat part takes off at FULL percent, by size; less at a lower step.
local FLAT,FULL={0,0.1,0.15,0.2,0.25},90
-- The step without a flat part, of one type, a pair and all.
local HARD={90,80,75}
local SMALL_MOST=50
-- So many marks are looked at in a tick.
local SWEEP=4

-- The fed-damage-types mod-data, read once for each set of prototypes, and what was reckoned from it by animal, set
-- and step.
local source,types,known,profiles
local function damage_types()
  if source~=prototypes then
    source,types,known,profiles=prototypes,prototypes.mod_data['fed-damage-types'].data,{},{}
    for _,kind in ipairs(types.kinds) do known[kind]=true end
  end
  return types
end

-- The name of a set of damage types, in whatever order they come. The set of all is called "all".
function resistance.set_of(kinds)
  local list={table.unpack(kinds)}
  table.sort(list)
  return table.concat(list,'+')
end

-- Whether the set of damage types holds this one. A type whose mod is gone is in none.
function resistance.holds(set,kind)
  damage_types()
  return known[kind]==true and (set=='all' or ('+'..set..'+'):find('+'..kind..'+',1,true)~=nil)
end

-- The damage types of the set, the most common first, and the place of its size in HARD.
local function kinds_of(set)
  local list={}
  for _,kind in ipairs(damage_types().kinds) do
    if resistance.holds(set,kind) then list[#list+1]=kind end
  end
  return list,set=='all' and 3 or #list
end

-- The step that an animal of the name can have where a wave has the given one.
function resistance.step(name,step)
  if units.tier(name)==1 then return math.min(step,SMALL_MOST) end
  return math.min(step,species.most_resisted(name))
end

local function build(name,set,step)
  local proto,tier,hits=prototypes.entity[name],units.tier(name),damage_types().hits
  local kinds,size=kinds_of(set)
  local profile={resisted={},resistances={},list={},heals=proto.healing_per_tick or 0}
  for kind,entry in pairs(proto.resistances or {}) do profile.resistances[kind]=entry end
  for i,kind in ipairs(kinds) do
    local own=profile.resistances[kind] or {decrease=0,percent=0}
    local flat=hits[kind] and step<HARD[size] and hits[kind]*FLAT[tier]*step/FULL or 0
    local entry={decrease=own.decrease+math.floor(flat*10+.5)/10,percent=math.max(step/100,own.percent)}
    profile.better=profile.better or entry.percent>own.percent
    profile.resisted[kind],profile.resistances[kind]=entry,entry
    profile.list[i]={kind=kind,percent=math.floor(entry.percent*100+.5)}
  end
  return profile
end

-- What an animal with the mark resists: resisted, {decrease=, percent=0 to 1} by the types of the set, as a
-- prototype has them; resistances, the same with those of its own beside them; list, {kind=, percent=0 to 100} of
-- the set; heals, its health per tick; better, whether that is more than it has by itself.
local function profile_of(mark)
  damage_types()
  local name,set,step=mark.name,mark.against,mark.step
  local sets=profiles[name]
  if not sets then sets={} profiles[name]=sets end
  local steps=sets[set]
  if not steps then steps={} sets[set]=steps end
  local profile=steps[step]
  if not profile then
    profile=build(name,set,step)
    steps[step]=profile
  end
  return profile
end

-- Whether an animal of the name resists more with the set at the step than by itself. A scout takes no mark.
function resistance.helps(name,set,step)
  return units.tier(name)~=nil and profile_of{name=name,against=set,step=step}.better==true
end

function resistance.state()
  local s=storage.fed_adaptation
  if not s then
    s={leaving={},asked={},exchanged={},hatched={},marks={},numbers={},swept=0}
    storage.fed_adaptation=s
  end
  return s
end

-- The mark of the animal, or nil.
function resistance.of(unit)
  local s=storage.fed_adaptation
  return s and s.marks[unit.unit_number]
end

-- The animal resists the set at the step from now on, and nothing that it was marked with before.
function resistance.mark(unit,set,step)
  local s,number=resistance.state(),unit.unit_number
  if not s.marks[number] then s.numbers[#s.numbers+1]=number end
  s.marks[number]={unit=unit,name=unit.name,against=set,step=step,health=unit.health,tick=game.tick}
end

-- The animal is dead.
function resistance.forget(number)
  local s=storage.fed_adaptation
  if s then s.marks[number]=nil end
end

-- The resistances of the animal by damage type, as a prototype has them, those of its mark with them.
function resistance.against(unit)
  local mark=resistance.of(unit)
  return mark and profile_of(mark).resistances or unit.prototype.resistances
end

-- What the mark resists for a reader: {kind=, percent=0 to 100} for each type of the set.
function resistance.list(mark) return profile_of(mark).list end

-- What the engine leaves of a hit: the flat part goes off first, though it never undoes a hit as a whole, then the
-- percent.
local function rest_of(amount,entry)
  local rest=amount-entry.decrease
  if amount<1 then rest=amount/(entry.decrease+1)
  elseif rest<1 then rest=1/(2-rest) end
  return rest*(1-entry.percent)
end

-- A hit on an animal, before anybody else hears of it. A marked one gets back what it resists, and the event tells
-- of the damage and the health that are left.
function resistance.hit(event)
  local s=storage.fed_adaptation
  local mark=s and s.marks[event.entity.unit_number]
  if not mark then return end
  local profile=profile_of(mark)
  local entry=profile.resisted[event.damage_type.name]
  local dealt,health=event.final_damage_amount,event.final_health
  local rest=entry and rest_of(event.original_damage_amount,entry) or dealt
  if rest<dealt then
    local victim=event.entity
    -- What it has now: another mod may have changed it since the hit.
    health=victim.health
    if health<=0 then health=math.min(victim.max_health,mark.health+(event.tick-mark.tick)*profile.heals)-dealt end
    health=math.max(0,health+dealt-rest)
    if health>0 then victim.health=health end
    event.final_damage_amount,event.final_health=rest,health
  end
  mark.health,mark.tick=health,event.tick
end

-- Every tick: a few marks are looked at, and those of animals that are gone go.
function resistance.sweep()
  local s=storage.fed_adaptation
  local numbers=s.numbers
  for _=1,math.min(SWEEP,#numbers) do
    local at=s.swept<#numbers and s.swept+1 or 1
    local number=numbers[at]
    local mark=s.marks[number]
    if mark and mark.unit.valid then s.swept=at
    else
      s.marks[number]=nil
      numbers[at]=numbers[#numbers]
      numbers[#numbers]=nil
      s.swept=at-1
    end
  end
end

-- The mods changed: an animal may be gone or have another name, and what a mark names may be known no more.
function resistance.migrate()
  local s=resistance.state()
  for _,number in ipairs(s.numbers) do
    local mark=s.marks[number]
    if mark then
      mark.name=mark.unit.valid and mark.unit.name
      if not (mark.name and resistance.helps(mark.name,mark.against,mark.step)) then s.marks[number]=nil end
    end
  end
end

return resistance
