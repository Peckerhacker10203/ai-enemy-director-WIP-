-- What a turret or a wall of any mod is to a unit, told by what it does and never by its name.
-- compat/weapons describes the prototype, and what it returns is part of the hash that a save
-- compares (compat/rules): so what is known beyond it lives here, beside it. The data stage
-- reads the shots (campaign/turret_priors); prototypes never change while a map runs, so each
-- table is read once.
--
-- * Kinds. A turret that hurts units is one that fires. One that only heals ('support'), or does
--   nothing to a unit or never aims at one ('none'), as a turret that collects loot, has
--   no reach for a unit. One that only slows units down ('hinder') keeps its reach and has no
--   fire. One whose shot nobody can read ('unread') keeps its reach, and its fire is
--   guessed (turret_fire).
-- * Rates. What a base observed of a turret, its fire and its repair, is filed by its class for
--   those of the base game and of Space Age, as every save holds it, and by its name for any
--   other: seven turrets of a mod may share a class and nothing else.
-- * Guns nobody can stay out of. The estimate of a fight counts every gun with its true reach. What
--   plans a way, a place to stage or a target leaves out one that reaches too far to be
--   walked round, as it always left out artillery: everything lies in its fire.
-- * Reach felt. Some ammunition carries farther than its gun. Nobody looks into a magazine: a
--   party learns it from the hits it takes. reaches={[name]={factor, tick}}, the 24 newest, are the kinds of
--   guns that were felt to fire so many times as far as their prototype says, and when that was proven
--   last. Like an observed rate it holds for 36,000 ticks: the player may load something else.
--   far={[name]={factor, tick}} those of a first such hit. One shot may hit many times, so the second
--   counts from 120 ticks later on: a shell flies for less. Damage that strays from where the
--   gun aimed teaches nothing (turret_priors): a rocket hits a unit that walks off far beyond the
--   reach it was fired from. A sighting keeps the reach it was filed with;
--   who reads it multiplies (defences.felt). In the notes of a wave or a trip, and in a book.
-- * Silent guns. A gun without power, ammunition, fuel or fluid shows a warning sign to whoever sees it. A laser whose
--   line is cut stops firing at once: it shows nothing for three seconds, then low power until its store has drained.
--   The sighting holds the tick of that (silent), and for 1,800 ticks from then on a wave does not count the gun among what
--   fires (defences.loud), unless somebody saw it fire since (intelligence.fires). A magazine that
--   is nearly empty shows nothing, and low power on a network that has a plant is no silence. Scouts keep away from a
--   silent gun as from any other.
-- * Fences. A small building that bars the way and hurts who hits it, as the beams of a laser fence, is a
--   wall, whatever the type its mod gave it.
local weapons=require('compat.weapons')
local walker=require('field.walker')
local defences={wave_reach=64,kept=24,dead_zone=8,long=45,hush=1800}

-- The classes whose rates a book holds by their class.
local CLASSES={gun=true,laser=true,flame=true,artillery=true,wall=true,gate=true,railgun=true,tesla=true}

local shots
function defences.shots()
  if not shots then
    local entry=prototypes and prototypes.mod_data and prototypes.mod_data['fed-turret-priors']
    shots=entry and entry.data or {}
  end
  return shots
end

-- The kind of a turret that does not fire, as above, or nil.
function defences.kind(name)
  local kinds=defences.shots().kinds
  return kinds and kinds[name]
end

-- The turret does units no damage: whatever it does is not fire.
function defences.fireless(name)
  local kind=defences.kind(name)
  return kind~=nil and kind~='unread'
end

-- Whether a unit within its range has to do with the turret at all.
function defences.reaches_units(name)
  local kind=defences.kind(name)
  return kind~='none' and kind~='support'
end

-- The reach of a turret of the profile that a walking unit meets.
function defences.reach(profile,name,quality)
  return defences.reaches_units(name) and weapons.walker_reach(profile,quality) or 0
end

-- How near to the turret it cannot fire, where that is worth knowing: a flamethrower's few
-- tiles are not, the next one reaches there.
function defences.dead(profile)
  return profile.min_range>defences.dead_zone and profile.min_range or nil
end

local signs,low
-- The building shows the sign that it lacks what it fires with, or the one of low power where no plant is on its network.
function defences.silent(e)
  if not signs then
    signs={}
    for _,name in ipairs{'no_power','not_plugged_in_electric_network','no_ammo','no_fuel','no_input_fluid'} do
      local status=defines.entity_status[name]
      if status then signs[status]=true end
    end
    low=defines.entity_status.low_power
  end
  local status=e.status
  return status~=nil and (signs[status]==true or status==low and not e.is_connected_to_electric_network())
end

-- The sightings without the guns that were seen silent lately; the list itself where none was.
function defences.loud(turrets)
  local list={}
  for _,t in ipairs(turrets) do
    if not t.silent or game.tick-t.silent>defences.hush then list[#list+1]=t end
  end
  return #list<#turrets and list or turrets
end

-- The name a rate observed of the turret, or of another building, is filed by.
function defences.key(name,proto) return defences.filed(weapons.profile(proto,name,proto.type),name) end
function defences.filed(profile,name) return (profile.known or not profile.stationary) and profile.class or name end

-- Whether anything in this game still reads a rate filed by that name.
function defences.rated(key) return CLASSES[key] or prototypes.entity[key]~=nil end

-- At most 24 rates stay, the newest (ties: the first by name goes).
function defences.bound_rates(rates)
  while table_size(rates)>defences.kept do
    local oldest
    for key,row in pairs(rates) do
      local old=oldest and rates[oldest]
      if not old or row.tick<old.tick or row.tick==old.tick and key<oldest then oldest=key end
    end
    rates[oldest]=nil
  end
end

-- How far a gun may reach that a scout of the sight can still keep out of: it runs up to 9 tiles
-- between two looks, and keeps 8 from the reach. Sights below 80 tiles do not decide: with those
-- a scout learns of a longer gun from others.
function defences.scout_reach(sight) return sight<80 and 92 or sight-17 end

local ranges={}
-- The range of the prototype, without quality and ammunition: so no turret of the base game is
-- ever too long.
local function range(name)
  if not ranges[name] then
    local proto=prototypes.entity[name]
    local attack=proto and proto.attack_parameters
    ranges[name]=attack and attack.range or 0
  end
  return ranges[name]
end

-- The gun reaches farther than the limit, and nobody plans his way by it.
function defences.beyond(name,limit) return range(name)>limit end

-- The gun covers all the country: a wave can neither keep out of its reach nor turn on it. The artillery of the game says
-- so by its type: its prototype has no attack.
function defences.covers_country(kind,name)
  return kind=='artillery-turret' or kind=='artillery-wagon' or defences.beyond(name,defences.wave_reach)
end

-- The turrets of the list, in its order, that a plan can keep out of.
function defences.avoidable(turrets,limit)
  local list={}
  for _,t in ipairs(turrets) do
    if not defences.beyond(t.name,limit) then list[#list+1]=t end
  end
  return #list<#turrets and list or turrets
end

-- The longest reach among the guns of the list that reach 45 tiles or more and that a wave can keep
-- out of; 0 without one.
function defences.longest(turrets)
  local most=0
  for _,t in ipairs(turrets) do
    if t.reach>=defences.long and t.reach>most and not defences.beyond(t.name,defences.wave_reach) then most=t.reach end
  end
  return most
end

-- How far apart two hits are at least that count as two shots, and how long what was felt holds: as long as a
-- sighting counts (bases.memory_ticks).
defences.apart,defences.memory=120,36000
local function holds(row) return row~=nil and game.tick-row.tick<=defences.memory end

-- How many times as far as its prototype says a kind of gun was felt to fire, by either list.
local function factor(name,reaches,own)
  local times=1
  if reaches and holds(reaches[name]) then times=reaches[name].factor end
  if own and holds(own[name]) then times=math.max(times,own[name].factor) end
  return times
end

-- The sightings with the reach their guns were felt to have; the list itself where nothing was felt.
function defences.felt(turrets,reaches,own)
  if not (reaches or own) then return turrets end
  local list={}
  for i,t in ipairs(turrets) do
    local times=factor(t.name,reaches,own)
    if times>1 then
      local row={}
      for k,v in pairs(t) do row[k]=v end
      row.reach=t.reach*times
      t=row
    end
    list[i]=t
  end
  return list
end

-- Takes over what another list holds, of each kind the longer reach, and of two alike the later proof. Of a full
-- list the oldest goes. Lists share their rows: nobody changes one.
function defences.learn(holder,reaches)
  local names={}
  for name in pairs(reaches or {}) do names[#names+1]=name end
  table.sort(names)
  for _,name in ipairs(names) do
    local new,old=reaches[name],holder.reaches and holder.reaches[name]
    if holds(new) and (not holds(old) or new.factor>old.factor or new.factor==old.factor and new.tick>old.tick) then
      holder.reaches=holder.reaches or {}
      holder.reaches[name]=new
      defences.bound_rates(holder.reaches)
    end
  end
end

-- The part of the reaches that belongs to the turrets of the list, or nil: what goes with a report of them.
function defences.reaches_of(turrets,reaches)
  local part
  for _,t in ipairs(reaches and turrets or {}) do
    if reaches[t.name] then
      part=part or {}
      part[t.name]=reaches[t.name]
    end
  end
  return part
end

-- A hit={factor, tick} that only a longer reach explains. One of a second shot proves what both show; what
-- the first or the second shows beyond that waits for another.
function defences.note_far(notes,name,hit)
  local far=notes.far or {}
  local first=far[name]
  if not holds(first) then far[name]=hit
  elseif math.abs(hit.tick-first.tick)>=defences.apart then
    defences.learn(notes,{[name]={factor=math.min(first.factor,hit.factor),tick=math.max(first.tick,hit.tick)}})
    if first.factor==hit.factor then far[name]=nil
    elseif first.factor<hit.factor then far[name]=hit end
  end
  notes.far=next(far) and far
end

-- A turret hit a unit of the party (on_entity_damaged), whose base knows the reaches given. Only from past half the
-- way between the reach known and that of the least ammunition that explains the hit it shows the longer one: a unit
-- goes a few steps while a shell flies. A hit from beyond every ammunition explains nothing. One that the reach
-- known explains, and that of the gun alone does not, proves that anew.
function defences.hit(notes,known,event)
  local turret,shots=event.cause,defences.shots()
  local lengths=shots.lengths and shots.lengths[turret.name]
  if not lengths or shots.stray[turret.name][event.damage_type.name] then return end
  local p,at=turret.position,event.entity.position
  local reach=weapons.walker_reach(weapons.of(turret),turret.quality and turret.quality.range_multiplier)
  local off,times=math.sqrt((p.x-at.x)^2+(p.y-at.y)^2)/reach,factor(turret.name,known,notes.reaches)
  for _,longer in ipairs(lengths) do
    if longer>=times and off<=longer then
      if off>((longer>times and times or 1)+longer)/2 then defences.note_far(notes,turret.name,{factor=longer,tick=event.tick}) end
      return
    end
  end
end

-- The sightings a book or the notes of a wave hold that a wave plans by.
function defences.planned(holder)
  return defences.avoidable(defences.felt(holder.defenses or {},holder.reaches),defences.wave_reach)
end

local fences,fence_names
-- The names of the small buildings that hurt who touches them and bar the way of a unit: a wall
-- that a mod built of other parts.
function defences.fences()
  if fence_names then return fence_names end
  fences,fence_names={},{}
  for _,name in ipairs(defences.shots().fences or {}) do
    local proto=prototypes.entity[name]
    if proto and walker.meets(proto.collision_mask.layers) then fences[name],fence_names[#fence_names+1]=true,name end
  end
  return fence_names
end

-- What a building counts as in a line of defence: a fence is a wall.
function defences.line_type(e)
  defences.fences()
  return fences[e.name] and 'wall' or e.type
end

return defences
