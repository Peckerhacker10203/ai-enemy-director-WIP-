-- Real pollution (rulings R0 to R2): a small enemy base of three spawners and, about
-- 100 tiles east of it, a block of boilers that burn coal. The boilers are the only
-- polluters on the map and no script pollutes a chunk: their plume spreads from chunk to
-- chunk as the engine spreads it. A spawner absorbs the pollution of its own chunk, so
-- the base must read the plume in the chunks around its nests. Within bounded ticks
-- (a) the census files a scent row of the base while that nest's own chunk reads 0,
-- (b) a scout clutch hatches at the polluted nest, the nursery, (c) a trail leaves from
-- that nest with one of its scouts, and (d) the trail brings a card of the boilers home
-- to the base's book: no such card was there when it left, and the card is delivered as
-- the trail comes home (ruling R12).
-- Every credit and every unit comes from the Director's own work; the scene only
-- builds the map, keeps the boilers fed and watches.
local engagements=require('field.engagements')
local planner=require('campaign.operation_planner')
local contacts=require('field.contact_map')
local units=require('campaign.brood_units')
local bases=require('field.bases')

local NAME='real-pollution'
-- The nest stands in the west of chunk 216,-217; the boilers fill chunk 219,-217, so
-- the plume must cross chunks 218 and 217 to reach the chunks around the nest.
local NEST={x=6916,y=-6928}
local BLOCK={x=7010,y=-6942}
local COLUMNS,ROWS=6,6
-- Ticks from the setup to the scent row, then from each stage to the next.
local SCENT,HATCH,TRAIL,CARD=12000,4800,3600,6000

local function at(o,x,y) return {x=o.x+x,y=o.y+y} end

local function check(condition,message,detail)
  if not condition then error(NAME..': '..message..(detail and (' '..serpent.line(detail)) or ''),2) end
end

local function note(label,value) log('REAL-POLLUTION '..label..' '..helpers.table_to_json(value)) end

local function build(s,name,p,force)
  return assert(s.create_entity{name=name,position=p,force=force or 'player',raise_built=force=='enemy'},'could not place '..name)
end

-- Generated grass from the base to past the boilers, with nothing on it and no enemy
-- anywhere, and no pollution yet.
local function prepare(s)
  for x=NEST.x-64,BLOCK.x+96,32 do
    for y=NEST.y-64,NEST.y+64,32 do s.request_to_generate_chunks({x,y},1) end
  end
  s.force_generate_chunk_requests()
  local area={{NEST.x-64,NEST.y-64},{BLOCK.x+64,NEST.y+64}}
  for _,e in ipairs(s.find_entities_filtered{area=area}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  local tiles={}
  for x=area[1][1],area[2][1]-1 do
    for y=area[1][2],area[2][2]-1 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  -- The engine's own attack groups stay home: the Director's scouts are the subject.
  game.map_settings.pollution.enemy_attack_pollution_consumption_modifier=1000
  -- One registry for the scene: only the nests built below are Director nests.
  storage.fed_combat=nil
end

-- A boiler with an infinity pipe that gives it water and one that takes its steam, as
-- in a running power plant; coal keeps it burning.
local function boiler(s,p)
  local e=build(s,'boiler',p)
  for _,pipe in ipairs{{2,.5,'water',1,'at-least'},{0,-1.5,'steam',0,'exactly'}} do
    local supply=build(s,'infinity-pipe',at(p,pipe[1],pipe[2]))
    supply.destructible=false
    supply.set_infinity_pipe_filter{name=pipe[3],percentage=pipe[4],mode=pipe[5]}
  end
  return e
end

local function feed(q)
  for _,e in ipairs(q.boilers) do
    if e.valid then e.get_fuel_inventory().insert{name='coal',count=20} end
  end
end

local function setup(tick)
  local s=game.surfaces.nauvis
  prepare(s)
  local q={start=tick,stage='scent',boilers={},nests={},member={}}
  for _,offset in ipairs{{0,0},{16,10},{16,-10}} do
    local nest=build(s,'biter-spawner',at(NEST,offset[1],offset[2]),'enemy')
    q.nests[#q.nests+1]=nest
    q.member[nest.unit_number]=nest
  end
  for i=0,COLUMNS-1 do
    for j=0,ROWS-1 do q.boilers[#q.boilers+1]=boiler(s,at(BLOCK,5*i+.5,4*j)) end
  end
  feed(q)
  check(#engagements.state().nests==#q.nests,'the base was not registered')
  return q
end

-- The stocked scouts homed at the nest, in the stock or out with a party.
local function scouts(nest)
  local list={}
  for _,record in pairs(storage.fed_brood and storage.fed_brood.stock or {}) do
    if record.home==nest and record.unit.valid and units.is_scout(record.unit.name) then list[#list+1]=record.unit end
  end
  return list
end

-- The air around each nest and in its own chunk, for the evidence.
local function air(q)
  local s=game.surfaces.nauvis
  local rows={}
  for _,nest in ipairs(q.nests) do
    rows[#rows+1]={nest=nest.unit_number,around=contacts.air(nest),own=s.get_pollution(nest.position)}
  end
  return rows
end

local function boilers_seen(book)
  for _,card in ipairs(book.cards) do
    local p=card.position
    if card.name=='boiler' and p.x>=BLOCK.x-2 and p.x<=BLOCK.x+5*COLUMNS and p.y>=BLOCK.y-2 and p.y<=BLOCK.y+4*ROWS then
      return card
    end
  end
end

local function update(q,tick)
  local d=storage.fed_director
  if q.stage=='scent' then
    for _,row in ipairs(d.scent) do
      local nest=q.member[row.id]
      if nest then
        q.scent,q.stage={tick=tick-q.start,id=row.id,value=row.value,air=air(q)},'hatch'
        note('scent',q.scent)
        local own,around=game.surfaces.nauvis.get_pollution(nest.position),contacts.air(nest)
        check(own==0 and around>0,'the scent row is not the plume around a nest whose own chunk reads 0',{own=own,around=around})
        return
      end
    end
    check(tick-q.start<SCENT,'the plume of the boilers made no scent row of the base',{air=air(q),scent=d.scent})
  elseif q.stage=='hatch' then
    local nursery=planner.scout_nursery(tick)
    local list=nursery and q.member[nursery.unit_number] and scouts(nursery) or {}
    if #list>=2 then
      q.nursery,q.hatched,q.stage=nursery,tick-q.start,'trail'
      note('hatched',{tick=q.hatched,nest=nursery.unit_number,scouts=#list})
      return
    end
    check(tick-q.start-q.scent.tick<HATCH,'no scout clutch hatched at the polluted nest',
      {nursery=nursery and nursery.unit_number,recon_credits=d.recon_credits,jobs=storage.fed_brood and storage.fed_brood.scout_jobs})
  elseif q.stage=='trail' then
    for id,op in pairs(engagements.state().missions or {}) do
      if op.spec.kind=='trail' then
        check(op.nest==q.nursery and units.is_scout(op.scout.name),'the trail left without a scout of the polluted nest',op.spec.id)
        local book=bases.book(engagements.state(),q.nursery)
        check(not (book and boilers_seen(book)),'the base knew the boilers before the trail left')
        q.trail,q.mission,q.stage={id=op.spec.id,tick=tick-q.start},id,'card'
        note('trail',q.trail)
        return
      end
    end
    check(tick-q.start-q.hatched<TRAIL,'no trail left from the polluted nest',{recon_credits=d.recon_credits,scent=d.scent})
  elseif q.stage=='card' then
    -- The trail ends as its scout delivers at home; this look comes at most 15 ticks later.
    if engagements.state().missions[q.mission] then
      check(tick-q.start-q.trail.tick<CARD,'the trail did not come home')
      return
    end
    local book=bases.book(engagements.state(),q.nursery)
    local card=book and boilers_seen(book)
    check(card,'the trail brought no card of the boilers home')
    check(card.delivered and card.delivered>=tick-15 and card.delivered<=tick,'the card of the boilers was not delivered as the trail came home',
      {delivered=card.delivered,ended_by=tick})
    note('evidence',{scent=q.scent,hatched=q.hatched,trail=q.trail,card={id=card.id,seen=card.seen,
      delivered=card.delivered},ticks=tick-q.start,air=air(q),status=remote.call('factorio-enemy-director','status')})
    log('ENEMY-DIRECTOR-PASS '..NAME)
    q.done=true
    script.finish_test(true)
  end
end

script.on_nth_tick(1,function(event)
  local tick=event.tick
  if tick<600 or tick%15~=1 then return end
  local q=storage.qa_real_pollution
  if not q then
    storage.qa_real_pollution=setup(tick)
    return
  end
  if q.done then return end
  if tick%600==1 then feed(q) end
  update(q,tick)
end)
