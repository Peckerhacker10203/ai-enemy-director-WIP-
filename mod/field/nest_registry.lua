-- The nest registry: s.nests is a dense array of at most 512 entries, more where the enemy
-- grows with the factory (registry.grow), and s.index maps a nest's unit number to its slot. remember is the only path
-- that writes either. A full registry evicts from its least recently
-- witnessed base (spec 5.2.1): a delivery or observation at one member
-- (registry.witness) witnesses every member of its base at that tick, and a
-- nest that joins a witnessed base takes the base's time. A base never
-- witnessed counts as older than every witnessed one; its nests go in the
-- order they were registered. Two queues keep that order: s.queues.fresh
-- holds the entries never witnessed, by registration, and s.queues.seen the
-- witnessed ones, by witness tick; an entry links to its neighbors by unit
-- number (e.older, e.newer). The eviction walk moves the protected entries it
-- passes to the newest end of their queue, so a protected run is passed over
-- once per turn instead of on every insert. The new nest takes the evicted
-- slot in place, so the array stays dense, its length never shrinks and every
-- cursor over it stays valid. Before all that, and before a new slot is opened, a
-- new nest takes the entry of one that left its base (s.cleared, bases.remove):
-- cleared nests never cost a living one its place.
-- Nests near the factory (field.factory_size) come first: a third queue, s.queues.far, holds
-- those never witnessed that stand far from it. It is emptied before the others, and a nest that stands
-- far away takes a place from it alone. As the factory grows or shrinks an entry changes its
-- queue when the look at the quiet nests comes to it (registry.place).
local contacts=require('field.contact_map')
local bases=require('field.bases')
local budget=require('campaign.wave_budget')
local factory_size=require('field.factory_size')
local registry={limit=512}
local LIMIT=registry.limit
local ORDER={'far','fresh','seen'}
local REFUSAL_TICKS=60

local function entry_of(s,id) return s.nests[s.index[id] or 0] end

local function unlink(s,e)
  local q=s.queues[e.queue]
  if e.older then entry_of(s,e.older).newer=e.newer else q.oldest=e.newer end
  if e.newer then entry_of(s,e.newer).older=e.older else q.newest=e.older end
  e.older,e.newer,e.queue=nil,nil,nil
end

local function append(s,name,e)
  local q=s.queues[name]
  e.queue,e.older,e.newer=name,q.newest,nil
  if q.newest then entry_of(s,q.newest).newer=e.id else q.oldest=e.id end
  q.newest=e.id
end

-- Places e right after the entry before in that entry's queue.
local function insert_after(s,before,e)
  local q=s.queues[before.queue]
  e.queue,e.older,e.newer=before.queue,before.id,before.newer
  if before.newer then entry_of(s,before.newer).older=e.id else q.newest=e.id end
  before.newer=e.id
end

-- The entry and every other member of its base (at most 16).
local function base_entries(s,e)
  local base=bases.get(s,e.base)
  return base and bases.members(s,base) or {e}
end

-- The queues; a registry from before witness dates lines its entries up as
-- never witnessed, in slot order.
local function queues(s)
  if not s.queues then
    s.queues={fresh={},seen={}}
    for _,e in ipairs(s.nests) do append(s,'fresh',e) end
  end
  s.queues.far=s.queues.far or {}
  return s.queues
end

-- The queue of a nest that witnessed nothing yet.
local function unseen(nest) return factory_size.near(nest.position) and 'fresh' or 'far' end

-- The entry moves to the other queue of the unwitnessed once the factory came near its nest or left it.
function registry.place(s,e)
  if not (e.queue and e.queue~='seen' and e.nest.valid) then return end
  local name=unseen(e.nest)
  if e.queue==name then return end
  queues(s)
  unlink(s,e)
  append(s,name,e)
end

-- How many nests the registry may hold for the growth of the enemy. One that holds more keeps them.
function registry.grow(s,growth) s.room=growth>1 and math.floor(LIMIT*growth) or nil end

-- The nest delivered or observed something at the tick; its whole base
-- witnessed it. Costs one move per member, at most 16.
function registry.witness(s,unit_number,tick)
  local e=entry_of(s,unit_number)
  if not e then return end
  queues(s)
  for _,member in ipairs(base_entries(s,e)) do
    unlink(s,member)
    member.witnessed=tick
    append(s,'seen',member)
  end
end

-- A new entry joins its base's place: right after the member last witnessed,
-- with that time, or else at the newest end of the never-witnessed queue.
local function enqueue(s,e)
  local mate
  for _,member in ipairs(base_entries(s,e)) do
    if member~=e and member.witnessed and (not mate or member.witnessed>mate.witnessed) then mate=member end
  end
  if not mate then return append(s,unseen(e.nest),e) end
  e.witnessed=mate.witnessed
  insert_after(s,mate,e)
end

-- Bases that an active mission, operation, colony job or commanded wave
-- belongs to.
local function busy_bases(s)
  local busy={}
  local function hold(nest)
    local base=bases.of(s,nest)
    if base then busy[base.id]=true end
  end
  for _,op in pairs(s.missions or {}) do
    if op.base then busy[op.base]=true end
  end
  for _,op in pairs(s.operations or {}) do hold(op.nest) end
  local colonies=storage.fed_colonies
  for _,job in pairs(colonies and colonies.missions or {}) do hold(job.spec.nest) end
  local waves=storage.fed_waves
  for _,wave in pairs(waves and waves.records or {}) do
    if wave.base then busy[wave.base]=true end
  end
  return busy
end

local function recent_card(book,tick)
  for _,card in ipairs(book.cards) do
    if card.seen<=tick and tick-card.seen<=bases.report_ticks then return true end
  end
  return false
end

-- The entry to free, or nil when every entry is protected. The walk starts
-- at the least recently witnessed entry. An entry whose nest is gone, though
-- nobody reported its death, is freed on sight. A living entry is protected
-- while it stands in the scent list (the trail origins), or while its base has
-- an active job, a commanded wave or a card younger than report_ticks. The
-- protected run the walk passed
-- moves as one block to the newest end of its queue, so every entry is read
-- at most once per walk and the block costs two more reads. A nest that stands far from the factory frees
-- none but its like.
local function victim(s,tick,far)
  local busy,fresh,scented=busy_bases(s),{},{}
  local director=storage.fed_director
  for _,e in ipairs(director and budget.scent_origins(director,s,tick) or {}) do scented[e.id]=true end
  local function protected(base)
    if busy[base.id] then return true end
    if fresh[base.id]==nil then fresh[base.id]=recent_card(base.book,tick) end
    return fresh[base.id]
  end
  local all=queues(s)
  for _,name in ipairs(far and {'far'} or ORDER) do
    local q=all[name]
    local first,passed
    local id=q.oldest
    while id do
      local e=entry_of(s,id)
      local base=bases.get(s,e.base)
      if not contacts.is_nest(e.nest) or not (scented[e.id] or (base and protected(base))) then
        if passed then
          -- The protected run first..passed moves behind the newest entry.
          local newest=entry_of(s,q.newest)
          newest.newer,first.older=first.id,newest.id
          passed.newer,q.newest=nil,passed.id
          e.older,q.oldest=nil,e.id
        end
        return e
      end
      first,passed=first or e,e
      id=e.newer
    end
  end
end

-- The entry of a cleared nest, the last one first, or nil. Every nest in the list has
-- its entry still and no base.
local function cleared(s)
  local slot=s.index[table.remove(s.cleared or {})]
  return slot and s.nests[slot]
end

-- The entry of a nest that a script exchanged for another one goes on with that: its base keeps the notebook.
-- It keeps its turn in the queue.
local function renew(s,e,nest)
  local old,q=e.id,s.queues[e.queue]
  local slot=s.index[old]
  e.id,e.nest,e.position=nest.unit_number,nest,{x=nest.position.x,y=nest.position.y}
  s.index[old],s.index[e.id]=nil,slot
  if e.older then entry_of(s,e.older).newer=e.id else q.oldest=e.id end
  if e.newer then entry_of(s,e.newer).older=e.id else q.newest=e.id end
  bases.renumber(bases.get(s,e.base),old,e.id)
  return e
end

-- The nest's entry, registering it when it is unknown. Returns nil when the
-- registry is full and nothing in it may be evicted. A refused sweep refuses
-- every insert for REFUSAL_TICKS without sweeping again, so births and hits
-- at unknown nests stay cheap while memory is full; the entry of a nest whose
-- death nobody reported then waits at most that long to be freed, and so does
-- the nest that a script exchanged for another one.
function registry.remember(s,nest,tick)
  local id=nest.unit_number
  if s.index[id] then return s.nests[s.index[id]] end
  queues(s)
  local slot=#s.nests+1
  local full=slot>(s.room or LIMIT) and not next(s.cleared or {})
  local far=full and not factory_size.near(nest.position)
  local refused=far and 'far_refused_until' or 'refused_until'
  if full and s[refused] and tick<s[refused] then return end
  local vacated=bases.vacated(s,nest)
  if vacated then return renew(s,vacated,nest) end
  local old=cleared(s)
  if full then
    old=victim(s,tick,far)
    if not old then
      s[refused]=tick+REFUSAL_TICKS
      return
    end
    -- The nest gives its entry away now and may live and come back: it does not wait in
    -- the list, which was empty.
    bases.remove(s,old.id)
    s.cleared=nil
  end
  if old then
    slot=s.index[old.id]
    unlink(s,old)
    s.index[old.id]=nil
  end
  local entry={id=id,nest=nest,position={x=nest.position.x,y=nest.position.y}}
  s.nests[slot],s.index[id]=entry,slot
  bases.assign(s,entry)
  enqueue(s,entry)
  return entry
end

-- The nest that a script put in the place of the one that vanished: the nearest that nobody knows yet, or nil. A nest that died
-- left its base then (bases.remove) and has no heir.
local function heir(s,e)
  if e.nest.valid or not bases.get(s,e.base) then return end
  local p=bases.place(s,e)
  local best,nearest
  for _,nest in ipairs(game.surfaces.nauvis.find_entities_filtered{type='unit-spawner',force=game.forces.enemy,position=p,radius=bases.heir_radius}) do
    local d=(nest.position.x-p.x)^2+(nest.position.y-p.y)^2
    if contacts.is_nest(nest) and not s.index[nest.unit_number]
        and (not best or d<nearest or d==nearest and nest.unit_number<best.unit_number) then best,nearest=nest,d end
  end
  return best
end

-- Second-chance eviction kept a use flag and a hand; its entries line up as
-- never witnessed. The reconnaissance turn was kept per nest window; it is one for
-- the map now (operation_planner), so the windows' turns go. The hits on a nest were
-- counted per nest; a fight is one of its base now (engagements.on_damage). The nests
-- that are gone line up to be used again: 0.33 kept their entries.
function registry.migrate(s)
  if not s then return end
  s.replace,s.scan=nil,nil
  for _,e in ipairs(s.nests or {}) do e.used,e.recon_turn,e.damage_burst,e.targets=nil,nil,nil,nil end
  queues(s)
  for _,e in ipairs(s.nests) do
    if e.nest.valid then e.position={x=e.nest.position.x,y=e.nest.position.y} end
  end
  for _,e in ipairs(s.nests) do
    if not contacts.is_nest(e.nest) then
      local nest=heir(s,e)
      if nest then renew(s,e,nest) else bases.remove(s,e.id) end
    end
  end
  s.cleared={}
  for _,e in ipairs(s.nests) do
    if not contacts.is_nest(e.nest) then s.cleared[#s.cleared+1]=e.id end
  end
end

return registry
