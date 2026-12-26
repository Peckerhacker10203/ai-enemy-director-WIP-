-- How much land the players hold, and how much stronger the enemy is for it (fed-factory-growth).
--
-- * Measure: the chunks of Nauvis with a building of players (contact_map.of_players), whatever it is: a rail
--   through the land takes it as a factory does. Ruins of a mod take none. Vehicles, robots, characters and ghosts are no buildings.
-- * The count goes round over all chunks of the surface, CHUNKS of them in each slot of 15 ticks, and never
--   ends. The sum changes with each chunk it comes to. So a building moves it by one chunk at most, and a
--   save that is counted for the first time climbs from factor 1 within its first round of some minutes.
-- * Factor: 1 up to 30 chunks, then (chunks / 30) ^ e with the exponent of the difficulty. It has no upper
--   end. What a player has to hold grows with about the root of his land, so with an exponent above a half
--   each piece of his line is pressed harder the more land he takes.
-- * What grows with it stands in campaign.wave_budget (rules).
-- * From LARGE times as strong on the factory is a large one, until the factor falls below SMALL: a chunk more or less
--   does not change back and forth how the enemy works.
-- * The land also tells which nests are near the factory: those that stand in a cell of 8 by 8 chunks with a
--   building in it or in a cell beside one, so all within 256 tiles (field.nest_registry).
-- * A chunk that is no longer on the map leaves the count at the end of the round that did not come to it.
--
-- storage.fed_factory = {count=the chunks with buildings, built={[chunk]=the round that came to it last}, cells={[cell]=how many of them},
-- chunks=the iterator of the round, rounds=, large=true with a large factory}, nil while the setting is off.
local contacts=require('field.contact_map')
local weapons=require('compat.weapons')
local factory={free_chunks=30,exponents={easy=.25,medium=.42,hard=.58,nightmare=.728}}

local CHUNKS,CELL=16,8
local LARGE,SMALL=2,1.8
local buildings

-- Every type a building has here, read once: prototypes never change while a map runs.
local function building_types()
  if not buildings then
    buildings={}
    for _,list in ipairs{weapons.targets,(weapons.other_building_types())} do
      for _,kind in ipairs(list) do buildings[#buildings+1]=kind end
    end
  end
  return buildings
end

local function key(x,y) return x..','..y end
local function cell_key(x,y) return key(math.floor(x/CELL),math.floor(y/CELL)) end

-- Whether the chunk holds a building of the forces. Most hold nothing of a player: without the types that is told at
-- a third of the cost.
local function holds_building(surface,chunk,forces)
  local x,y=chunk.x*32,chunk.y*32
  local filter={area={{x,y},{x+32,y+32}},force=forces,limit=1}
  if surface.count_entities_filtered(filter)==0 then return false end
  filter.type=building_types()
  return surface.count_entities_filtered(filter)>0
end

local function count(s,x,y,step)
  local cell=cell_key(x,y)
  local left=(s.cells[cell] or 0)+step
  s.count,s.cells[cell]=s.count+step,left>0 and left or nil
end

local function note(s,chunk,built)
  local id=key(chunk.x,chunk.y)
  if built~=(s.built[id]~=nil) then count(s,chunk.x,chunk.y,built and 1 or -1) end
  s.built[id]=built and s.rounds or nil
end

-- The round came to every chunk of the map.
local function finish(s)
  for id,round in pairs(s.built) do
    if round~=s.rounds then
      local x,y=id:match('(.+),(.+)')
      count(s,tonumber(x),tonumber(y),-1)
      s.built[id]=nil
    end
  end
  s.chunks,s.rounds=nil,s.rounds+1
end

-- The next chunks of the round, every 15 ticks. Returns those of them near the factory that hold no building.
function factory.update(options)
  if not options.factory_growth then
    storage.fed_factory=nil
    return {}
  end
  local s=storage.fed_factory
  if not s then
    s={count=0,built={},cells={},rounds=0}
    storage.fed_factory=s
  end
  s.large=factory.large(factory.factor(options)) or nil
  local surface=game.surfaces.nauvis
  local open={}
  if not surface then return open end
  if not (s.chunks and s.chunks.valid) then s.chunks=surface.get_chunks() end
  local forces=contacts.player_forces{force=game.forces.enemy}
  if not forces[1] then return open end
  for _=1,CHUNKS do
    local chunk=s.chunks()
    if not chunk then
      finish(s)
      return open
    end
    if surface.is_chunk_generated(chunk) then
      local built=holds_building(surface,chunk,forces)
      note(s,chunk,built)
      if not built and factory.near{x=chunk.x*32,y=chunk.y*32} then open[#open+1]=chunk end
    end
  end
  return open
end

-- The counted chunks, 0 while nothing is counted.
function factory.chunks()
  local s=storage and storage.fed_factory
  return s and s.count or 0
end

-- How many times as strong the enemy is under the options for so many chunks, by default those counted.
function factory.factor(options,chunks)
  if not options.factory_growth then return 1 end
  local exponent=factory.exponents[options.difficulty] or factory.exponents.medium
  return math.max(1,(chunks or factory.chunks())/factory.free_chunks)^exponent
end

-- Whether a factory of the factor is a large one.
function factory.large(factor)
  local s=storage and storage.fed_factory
  return factor>=(s and s.large and SMALL or LARGE)
end

-- Whether the place is near the factory. Without a count every place is.
function factory.near(p)
  local s=storage.fed_factory
  if not s then return true end
  local x,y=math.floor(p.x/32/CELL),math.floor(p.y/32/CELL)
  for dy=-1,1 do
    for dx=-1,1 do
      if s.cells[key(x+dx,y+dy)] then return true end
    end
  end
  return false
end

return factory
