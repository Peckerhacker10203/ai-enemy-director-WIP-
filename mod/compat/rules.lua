-- What a base learned holds while the game it was learned in stays the same: the turrets, the
-- units of the nests, the walls and the hatching preset of this mod. A patch of Factorio or
-- another mod that changes none of them leaves the knowledge as it is.
local bases=require('field.bases')
local contacts=require('field.contact_map')
local ordered=require('field.ordered')
local trail=require('field.trail')
local weapons=require('compat.weapons')
local defences=require('compat.defences')
local units=require('campaign.brood_units')
local families=require('compat.enemy_families')
local rules={}
-- The Director's own part: advance it when Director changes the rules that interpret those
-- observations. 0.30 replaced the units that 0.20 trials were measured with.
rules.REVISION='0.30'

local function hash(text)
  local value=5381
  for i=1,#text do value=(value*33+text:byte(i))%4294967296 end
  return string.format('%08x',value)
end

local function flatten(value)
  if type(value)~='table' then return type(value)..':'..tostring(value) end
  local parts={}
  for k,v in pairs(value) do parts[#parts+1]=flatten(k)..'='..flatten(v) end
  table.sort(parts)
  return '{'..table.concat(parts,';')..'}'
end

local function prototypes_of(kinds)
  if not prototypes or not prototypes.get_entity_filtered then return {} end
  local filters={}
  for i,kind in ipairs(kinds) do filters[i]={filter='type',type=kind} end
  return prototypes.get_entity_filtered(filters)
end

-- The turret prototypes by name with their weapon, their damage and their health. The saves
-- since 0.30 hold this value, so what it reads stays as it is.
local function turrets()
  local rows={}
  for name,p in pairs(prototypes_of(weapons.turrets)) do
    local a=p.attack_parameters
    rows[name]={weapons.profile(p),a and a.damage_modifier or 0,p.get_max_health()}
  end
  return hash(flatten(rows))
end

-- The damage a bite deals. A spitter deals its damage modifier.
local function bite(attack)
  local hits={}
  for _,action in ipairs(attack.ammo_type and attack.ammo_type.action or {}) do
    for _,delivery in ipairs(action.action_delivery or {}) do
      for _,effect in ipairs(delivery.target_effects or {}) do
        if effect.type=='damage' then hits[#hits+1]={effect.damage.type,effect.damage.amount} end
      end
    end
  end
  return hits
end

-- The units the nests of Nauvis hatch and the Director's own, by name: what they stand, see
-- and walk through, and how they fight.
local function fighters()
  local hatched,rows={},{}
  for name,nest in pairs(prototypes_of{'unit-spawner'}) do
    if families.is_nest(name) then
      for _,row in ipairs(nest.result_units) do hatched[row.unit]=true end
    end
  end
  for name,p in pairs(prototypes_of{'unit'}) do
    if hatched[name] or units.own(name) then
      local a,box=p.attack_parameters,p.collision_box
      rows[name]={p.get_max_health(),p.resistances or {},p.speed,p.vision_distance,p.collision_mask.layers,
        {box.right_bottom.x-box.left_top.x,box.right_bottom.y-box.left_top.y},
        {a.range,a.min_range or 0,a.cooldown,a.damage_modifier or 1,bite(a)}}
    end
  end
  return hash(flatten(rows))
end

local function walls()
  local rows={}
  for name,p in pairs(prototypes_of{'wall','gate'}) do rows[name]={p.get_max_health(),p.resistances or {}} end
  return hash(flatten(rows))
end

-- Both neutral hatching presets use exactly the prototype values, and so does no preset.
local function own_settings(startup)
  local rows={}
  for name,setting in pairs(startup) do
    local neutral=name=='fed-native-hatching' and (setting.value=='map-default' or setting.value=='medium')
    if units.own(name) and not neutral then rows[name]=setting.value end
  end
  return hash(flatten(rows))
end

-- 0.40 and older held their special units under units and settings: those went with 0.41, and what the
-- bases know does not depend on them.
local PARTS={'revision','turrets','fighters','walls','hatching'}

function rules.describe(startup)
  local profile={revision=rules.REVISION,turrets=turrets(),fighters=fighters(),walls=walls(),hatching=own_settings(startup)}
  local row={}
  for i,part in ipairs(PARTS) do row[i]=profile[part] end
  profile.signature='p2-'..hash(table.concat(row,' '))
  return profile
end

-- Whether the game is another one than the one the knowledge comes from. A save of 0.30 to
-- 0.33 names its turrets only. The rest it cannot tell, and what it cannot tell does not count
-- against the knowledge: a sighting that is wrong ends when a unit looks again, a base without
-- its knowledge walks into the same guns. A save of 0.20 or older names none of them, and its
-- knowledge is of other units.
local function changed(prior,profile)
  if not prior.turrets then return true end
  for _,part in ipairs(PARTS) do
    if prior[part] and prior[part]~=profile[part] then return true end
  end
  return false
end

local function removed(card)
  return card.name and card.kind~='unknown' and prototypes and prototypes.entity and not prototypes.entity[card.name]
end

-- The force of the card's building, nil when nobody can tell any more. A hit that was reported names none, so what stands
-- on its spot is asked.
local function owner(card)
  if card.force_index then return game.forces[card.force_index] end
  for _,e in ipairs(game.surfaces.nauvis.find_entities_filtered{position=card.position,radius=1}) do
    if e.unit_number==card.id then return e.force end
  end
end

-- A building that belongs to no players: saves before 0.43 hold the ruins of mods among their targets.
local function ruin(card)
  local force=owner(card)
  return force~=nil and not contacts.of_players(force)
end

local function sweep(cards)
  for i=#cards,1,-1 do
    if removed(cards[i]) or ruin(cards[i]) then table.remove(cards,i) end
  end
end

-- Everything that is under way for the bases: their defenses and their trips.
local function parties(combat)
  local list={}
  for _,group in ipairs{combat.operations or {},combat.missions or {}} do
    for _,party in pairs(group) do list[#list+1]=party end
  end
  return list
end

-- How far a turret of a removed mod fired nobody asks any more.
local function sweep_reaches(notes)
  for _,reaches in ipairs{notes.reaches or {},notes.far or {}} do
    for _,name in ipairs(ordered.keys(reaches)) do
      if not prototypes.entity[name] then reaches[name]=nil end
    end
  end
end

-- The rates of turrets that no mod defines any more, and those that a save before 0.40 filed for all
-- turrets of a type alike.
local function sweep_rates(holder)
  for _,rates in ipairs{holder.repair or {},holder.fire or {}} do
    for _,key in ipairs(ordered.keys(rates)) do
      if not defences.rated(key) then rates[key]=nil end
    end
  end
  sweep_reaches(holder)
end

-- A building whose prototype went with its mod is no target, whatever else stayed the same, and a ruin is none.
local function forget_no_targets()
  local combat=storage.fed_combat
  for _,book in ipairs(combat and bases.books(combat) or {}) do
    sweep(book.cards)
    sweep_rates(book)
  end
  for _,party in ipairs(combat and parties(combat) or {}) do
    local spec=party.spec
    if party.field_notes then
      sweep(party.field_notes.cards)
      sweep_reaches(party.field_notes)
    end
    if spec and spec.payload and (removed(spec.payload) or ruin(spec.payload)) then spec.payload=nil end
  end
  for _,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    if wave.notes then
      sweep(wave.notes.cards)
      sweep_rates(wave.notes)
    end
  end
end

-- Preserve the witnessed objective and its date while its surroundings are
-- unknown under the new rules. The same dated card can also be in transit.
local function forget_surroundings(card)
  card.front,card.risk,card.guns,card.weak_point=nil,nil,nil,nil
end

-- What a trip or a wave saw and judged by the old weapons: its cards keep their date and
-- lose their surroundings, its turret sightings, weak points and line ends go.
local function forget_sightings(notes)
  for _,card in ipairs(notes.cards) do forget_surroundings(card) end
  notes.defenses,notes.weak_points,notes.line_ends={},nil,nil
  notes.reaches,notes.far=nil,nil
end

local function forget_shooter(danger)
  if danger then danger.source_class,danger.turret_seen=nil,nil end
end

function rules.install(next_profile,existing)
  local prior=storage.fed_compatibility
  storage.fed_compatibility=next_profile
  forget_no_targets()
  if prior and not changed(prior,next_profile) or not prior and not existing then return false end
  storage.fed_generation=(storage.fed_generation or 0)+1
  storage.fed_brood_observations=nil
  storage.fed_turret_fire=nil
  local combat=storage.fed_combat
  for _,m in pairs(storage.fed_colonies and storage.fed_colonies.missions or {}) do
    -- A question of 0.20 about the casualties of the convoy.
    m.casualties,m.casualty_answered,m.casualty_retry,m.generation=nil,nil,nil,nil
  end
  if combat then
    combat.origin_reports,combat.new_origin=nil,nil
    for _,op in ipairs(parties(combat)) do
      op.legacy_profile=true
      if op.battle then
        op.battle.source_class,op.battle.source_name,op.battle.turret_seen=nil,nil,nil
      end
      forget_shooter(op.known_danger)
      local notes,spec=op.field_notes,op.spec
      if notes then
        forget_sightings(notes)
        notes.approach,notes.changes=nil,nil
        local way=notes.trail or notes.caution
        if way then trail.forget_reaches(way) end
      end
      if spec then
        if spec.payload then forget_surroundings(spec.payload) end
        spec.approach=nil
      end
    end
    -- Preserve the sighting and its age.
    -- Weak points, line ends, the stops along a line and dated defense sightings were measured
    -- with the old
    -- weapon reaches, and the repair and fire rates of their classes with the
    -- old weapons; lost routes are only headings and stay, and so do the traps
    -- unless the turrets themselves changed. Hits still carried
    -- home by a 0.20 combat-mod save belong to the old profile.
    for _,book in ipairs(bases.books(combat)) do
      forget_shooter(book.danger)
      book.routes,book.approved,book.industry,book.opening,book.returning_hits=nil,nil,nil,nil,nil
      book.weak_points,book.line_ends,book.stops,book.defenses=nil,nil,nil,{}
      book.repair,book.fire,book.reaches=nil,nil,nil
      if not prior or not prior.turrets or prior.turrets~=next_profile.turrets then book.traps,book.lost_ways=nil,nil end
      for _,card in ipairs(book.cards) do forget_surroundings(card) end
    end
  end
  -- A wave under way keeps its steps and its corridor, and plans them again from what it
  -- sees now: its sightings and the corridors worked out from them were measured with the
  -- old reaches, and its next delivery would file them in the cleared books.
  for _,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    if wave.notes then
      forget_sightings(wave.notes)
      wave.notes.repair,wave.notes.fire={},nil
    end
    wave.planned=nil
    wave.replan=wave.plan and true or nil
    if wave.march then trail.forget_reaches(wave.march.trail) end
  end
  return true
end

return rules
