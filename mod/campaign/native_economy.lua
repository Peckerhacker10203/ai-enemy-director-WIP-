local native = {}
local factors = {easy=1.25, medium=1, hard=0.80, nightmare=0.60}

-- Data stage. Only these Wube prototypes opt into a different birth interval.
function native.hatching(spawners, preset)
  local factor = factors[preset]
  if not factor or factor == 1 then return end
  for _, name in ipairs{'biter-spawner', 'spitter-spawner'} do
    local spawner = spawners[name]
    if spawner then
      local old = spawner.spawning_cooldown
      spawner.spawning_cooldown = {old[1] * factor, old[2] * factor}
    end
  end
end

local cost = 'enemy_attack_pollution_consumption_modifier'
local low, high = 'min_expansion_cooldown', 'max_expansion_cooldown'
-- How many steps the engine looks for ways in a tick, and from how many groups and units it takes requests before the
-- others wait. The game's own numbers are made for a few groups at a time. With a large factory a hundred are out:
-- groups stood for 400 ticks before the engine began to look for their way, in sight of the defence as well. The work
-- is only done while somebody looks for a way.
-- So each is ten times the game's own, unless the map or another mod has it higher already.
local budget = {max_steps_worked_per_tick=10000, max_work_done_per_tick=80000, max_clients_to_accept_any_new_request=100,
  max_clients_to_accept_short_new_request=1000}
local search = {'max_steps_worked_per_tick', 'max_work_done_per_tick', 'max_clients_to_accept_any_new_request',
  'max_clients_to_accept_short_new_request'}
local fields = {pollution={cost}, enemy_expansion={low, high}, path_finder=search}
-- Only these sections carry an enabled switch of the map.
local switchable = {pollution=true, enemy_expansion=true}

local function scaled(key, base, factor)
  if key == cost then
    local value = base * factor
    if value == math.huge then return base end
    return math.max(math.min(base, 0.1), value)
  end
  if budget[key] then return math.max(base, budget[key]) end
  if base == 0 then return 0 end
  return math.max(1, math.min(4294967295, math.floor(base * factor + 0.5)))
end

-- Sections returned by game.map_settings are live proxies. Only write the
-- fields we own, and keep the expansion range ordered between writes.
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

-- Up to 0.41 the mod raised the price of a way through an entity in place of the search. The map gets its own back,
-- unless somebody else changed it since.
local PRICE = 'general_entity_collision_penalty'
local function return_price()
  local owned = storage.fed_native_pathing and storage.fed_native_pathing.path_finder
  local values = game.map_settings.path_finder
  if owned and values[PRICE] == owned.applied[PRICE] then values[PRICE] = owned.base[PRICE] end
  storage.fed_native_pathing, storage.fed_native_walks = nil, nil
end

local function route(options)
  local factor = options.native_pathing and active(options) or nil
  if storage.fed_native_pathing then return_price() end
  local state = storage.fed_native_search
  if not factor and not state then return end
  state = state or {}
  sync_section(state, 'path_finder', factor)
  storage.fed_native_search = options.native_pathing and next(state) and state or nil
end

-- True while either setting is on or still holds a value of the map.
function native.engaged(options)
  return options.native_map_pacing or options.native_pathing or storage.fed_native_map_pacing ~= nil
    or storage.fed_native_search ~= nil or storage.fed_native_pathing ~= nil
end

function native.sync(options)
  pace(options)
  route(options)
end

return native
