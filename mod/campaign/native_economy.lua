local woods = require('field.woods')
local native = {}
local factors = {easy=1.25, medium=1, hard=0.80, nightmare=0.60}

-- Data stage. nests: those the Director leads, of whatever mod (compat.enemy_families).
function native.hatching(nests, preset)
  local factor = factors[preset]
  if not factor or factor == 1 then return end
  for _, nest in pairs(nests) do
    local old = nest.spawner.spawning_cooldown
    nest.spawner.spawning_cooldown = {old[1] * factor, old[2] * factor}
  end
end

local cost = 'enemy_attack_pollution_consumption_modifier'
local low, high = 'min_expansion_cooldown', 'max_expansion_cooldown'
local penalty = 'general_entity_collision_penalty'
local fields = {pollution={cost}, enemy_expansion={low, high}, path_finder={penalty}}
-- Only these sections carry an enabled switch of the map.
local switchable = {pollution=true, enemy_expansion=true}

-- The price of going through an entity, by difficulty. The pathfinder goes through
-- rocks and walls when the detour costs more than that, so a higher price makes units
-- walk round them. Easy keeps the vanilla 10. The 2.0 engine needs about three times
-- the price of 2.1 for the same detour (measured, not explained).
local prices = {
  ['2.0']={medium=100, hard=300, nightmare=1000},
  ['2.1']={medium=30, hard=100, nightmare=300}
}
-- To the pathfinder a tree is an entity like a wall, and it has one price for both. Units do not fell
-- trees, they squeeze through at a small part of their pace, and that is worth a detour of some
-- tiles, not of 300. With the prices above no way leads close enough past the trees: 30 medium biters
-- before 40 tiles of wood (0.32 trees a tile, no way round, 2.1.28) set out after 550 ticks in place of 190, and
-- in 3,500 ticks none came through in place of 26. So the map has its own price while a party of the Director
-- sets out through woods.
--
-- The engine reads the price only while it looks for a way, once for each part of an order, as
-- that part begins. Meanwhile the group's place does not move, not even when it was on the way. One
-- search took 10 to 530 ticks for up to 400 tiles, at most 1,010 for 600 tiles of wood, and several at once share
-- the engine's time. Units that fall behind look for ways of their own later on, so the price stays low for 300 ticks more.
-- Each tick of it is paid back by one without it. Once 1,200 are open it rests until all are paid: many parties one
-- after the other get it for no more than half of the time.
--
-- Where the only ways lead through walls and buildings, to a place among the player's machines, the search at the
-- prices above has no end: it goes over all ground that is cheaper to walk than one wall. 48 units stood for 4,000
-- ticks before a walk of 180 tiles that they began after 105 at the price of the game, and the engine took 110 ms in
-- one tick to drop such a search (2.0.77; on 2.1.28 as well). A search goes on at the price of the moment. So a
-- party that still waits 600 ticks after its order has the map's own price too, from the same 1,200 ticks. When they
-- are used up or the price rests, it waits on at the higher price, until its order ends or goes stale.
local beyond, longest, patience = 300, 1200, 600

local function scaled(key, base, factor)
  if key == penalty then return math.max(base, factor) end
  if key == cost then
    local value = base * factor
    if value == math.huge then return base end
    return math.max(math.min(base, 0.1), value)
  end
  if base == 0 then return 0 end
  return math.max(1, math.min(4294967295, math.floor(base * factor + 0.5)))
end

-- Sections returned by game.map_settings are live proxies. Only write the
-- fields we own, and keep the expansion range ordered between writes. A factor of 0 for the path
-- price writes the map's own value and still owns the field.
local function sync_section(state, name, factor)
  local owned = state[name]
  if owned == false or (not factor and not owned) then return end
  local values = game.map_settings[name]
  if switchable[name] and not values.enabled then factor = nil end
  if not factor and not owned then return end

  local keys = fields[name]
  local conflict = false
  if owned then
    for _, key in ipairs(keys) do
      if values[key] ~= owned.applied[key] then conflict = true end
    end
  else
    owned = {base={}, applied={}}
    for _, key in ipairs(keys) do
      owned.base[key] = values[key]
      owned.applied[key] = values[key]
    end
  end

  local targets = {}
  for _, key in ipairs(keys) do
    targets[key] = values[key]
    if values[key] == owned.applied[key] then
      targets[key] = owned.base[key]
      if factor and not conflict then targets[key] = scaled(key, targets[key], factor) end
    end
  end
  if name ~= 'enemy_expansion' or targets[low] <= targets[high] then
    if name == 'enemy_expansion' and targets[low] > values[high] then values[high] = targets[high] end
    for _,key in ipairs(keys) do
      if values[key] ~= targets[key] then values[key] = targets[key] end
    end
  end
  if conflict then
    -- Yield this subsystem until the current opt-in session ends.
    state[name] = false
  elseif factor then
    for _, key in ipairs(keys) do owned.applied[key] = values[key] end
    state[name] = owned
  else
    state[name] = nil
  end
end

-- The map is the Director's to change: its rules are on, it commands free units and
-- Nauvis has enemies.
local function active(options)
  if not (options.enabled and options.recruitment == 'free-units') or game.simulation then return false end
  local surface = game.surfaces.nauvis
  return surface and not surface.peaceful_mode and not surface.no_enemies_mode
end

-- Each setting keeps its own state, so switching one never moves what the other lent.
local function pace(options)
  local factor
  if options.native_map_pacing and active(options) then
    factor = factors[options.difficulty]
    if factor == 1 then factor = nil end
  end
  local state = storage.fed_native_map_pacing
  if not factor and not state then return end
  state = state or {}
  sync_section(state, 'pollution', factor)
  sync_section(state, 'enemy_expansion', factor)
  -- A neutral difficulty or temporarily inactive map releases ordinary ownership.
  -- Preserve any yielded sections until the player explicitly ends the opt-in.
  storage.fed_native_map_pacing = options.native_map_pacing and next(state) and state or nil
end

-- storage.fed_native_walks = {parties=, waited=, low=, used=, looked=, rests=}: the parties that have not set out on the last
-- part of their order by the id of their group, when one of them last waited for its way, whether the map has its own price
-- now, how many ticks of it are not paid back, when they were last counted (nil while there is nothing to count), and whether
-- it rests until they are. A party holds its group, for each part of its order whether that leads through woods, how many
-- parts are left with the one it is on, since when and from where it waits for its way, and when it was last seen to
-- fight there.

local function fights(group)
  local states = defines.group_state
  return group.state == states.attacking_target or group.state == states.attacking_distraction
end

-- Whether a party waits for its way through woods, or has waited 600 ticks for any other, and whether one has woods
-- before it. One that gathers first waits as well, one that fights where it stands does not. One that set out on
-- the last part of its order, or never did, is forgotten.
local function waits(walks, tick)
  local any, wooded = false, false
  for id, party in pairs(walks.parties) do
    local group, stays = party.group, false
    local command = group.valid and group.command
    -- The engine takes each part it has done out of a compound order.
    local left = command and (command.commands and #command.commands or 1) or 0
    if left < party.left then
      local place = left > 0 and group.position
      party.left, party.since, party.from = left, tick, place and {x=place.x, y=place.y}
    end
    if left > 0 then
      local place, part = group.position, #party.woods - party.left + 1
      if party.from and math.max(math.abs(place.x - party.from.x), math.abs(place.y - party.from.y)) > 1 then party.from = nil end
      stays = party.from ~= nil and tick - party.since < 2 * longest
      if stays then
        if fights(group) then party.fought = tick
        elseif party.woods[part] or tick - math.max(party.since, party.fought or 0) >= patience then any = true end
        wooded = wooded or party.woods[part]
      end
      for i = part + 1, #party.woods do stays, wooded = true, wooded or party.woods[i] end
    end
    if not stays then walks.parties[id] = nil end
  end
  return any, wooded
end

-- Counts the ticks since the last look: with the map's own price, or paid back.
local function count(walks, tick)
  local passed = tick - walks.looked
  walks.used = walks.low and walks.used + passed or math.max(0, walks.used - passed)
  walks.looked = tick
  if walks.used >= longest then walks.rests = true elseif walks.used == 0 then walks.rests = nil end
end

-- Whether the map gets its own price: a party waits for its way, or did less than 300 ticks ago.
local function lowers(walks, tick)
  walks.low = not walks.rests and walks.waited ~= nil and tick - walks.waited < beyond
  return walks.low
end

local function route(options)
  local price
  if options.native_pathing and active(options) then
    local legacy = script.active_mods and script.active_mods.base:match('^2%.0%.')
    price = prices[legacy and '2.0' or '2.1'][options.difficulty]
  end
  local state, walks = storage.fed_native_pathing, storage.fed_native_walks
  if walks and price and not (state and state.path_finder == false) then
    if walks.looked then count(walks, game.tick) end
    local any, wooded = waits(walks, game.tick)
    if any then walks.waited, walks.looked = game.tick, game.tick end
    if lowers(walks, game.tick) then price = 0
    elseif not next(walks.parties) and walks.used == 0 then storage.fed_native_walks = nil
    elseif not wooded and walks.used == 0 then walks.looked = nil end
  else storage.fed_native_walks = nil end
  if not price and not state then return end
  state = state or {}
  sync_section(state, 'path_finder', price)
  storage.fed_native_pathing = options.native_pathing and next(state) and state or nil
end

-- A group gets the order to walk from the first of the points over the others now, one part of the order
-- to each: where a part leads through woods the map has its own price as the party sets out on it, elsewhere
-- once it has waited too long.
function native.walk(group, points)
  local state, walks, tick = storage.fed_native_pathing, storage.fed_native_walks, game.tick
  if not (state and state.path_finder) then return end
  local parts, any = {}, false
  for i = 2, #points do
    parts[i-1] = woods.on_walk{points[i-1], points[i]} >= woods.thick
    any = any or parts[i-1]
  end
  if walks then walks.parties[group.unique_id] = nil end
  if #parts == 0 then return end
  walks = walks or {parties={}, used=0}
  if any then walks.looked = walks.looked or tick end
  storage.fed_native_walks = walks
  walks.parties[group.unique_id] = {group=group, woods=parts, left=#parts, since=tick, from={x=points[1].x, y=points[1].y}}
  if not parts[1] then return end
  walks.waited = tick
  if lowers(walks, tick) then sync_section(state, 'path_finder', 0) end
end

-- True while either setting is on or still holds a value of the map.
function native.engaged(options)
  return options.native_map_pacing or options.native_pathing
    or storage.fed_native_map_pacing ~= nil or storage.fed_native_pathing ~= nil
end

function native.sync(options)
  pace(options)
  route(options)
end

return native
