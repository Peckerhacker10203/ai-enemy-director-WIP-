-- The setting fed-native-pathing lends the engine five times the budget of its search for ways, and gives it back.
--
-- Variant budget: 240 groups stand in a bay of a lake and get an order to a place behind it in the same tick, first with the
-- setting on, then as many in a bay of their own with it off, for the engine remembers ways. The map holds the lent values,
-- then its own, and with the lent ones the groups set out sooner.
-- The Director commands nothing here. The scene runs inside the mod, for only a mod itself may switch its settings.
--
-- Variant save-035: a save of 0.35 holds a raised price of a way through an entity in place of that, as those
-- up to 0.41 do. Phase raised writes it. After the load, in phase returned, the map has its own price back and the lent budget.
local NAME='pathing'
local checkpoint=require('enemy-director-qa-phase')
local SETTING='fed-native-pathing'
local OWN={max_steps_worked_per_tick=1000,max_work_done_per_tick=8000,max_clients_to_accept_any_new_request=10,
  max_clients_to_accept_short_new_request=100}
-- How many times its own the map holds while the setting is on.
local LENT=5
local PRICE,OWN_PRICE='general_entity_collision_penalty',10
-- The price that 0.35 set on Nightmare, by engine series.
local RAISED={['2.0']=1000,['2.1']=300}
local ROWS,LIMIT=60,3600
local BAYS={{x=4000,y=4000},{x=4000,y=6000}}

local function holds(factor,price)
  local values=game.map_settings.path_finder
  for key,own in pairs(OWN) do
    assert(values[key]==own*factor,NAME..': '..key..' is '..values[key]..', not '..own*factor)
  end
  assert(values[PRICE]==price,NAME..': the price is '..values[PRICE]..', not '..price)
end

local function pass(evidence)
  log('PATHING '..helpers.table_to_json(evidence))
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

local function at(o,x,y) return {x=o.x+x,y=o.y+y} end

-- Grass, with a lake that is open to the west only between where the groups stand and where they go.
local function prepare(s,o)
  for x=-160,384,32 do
    for y=-288,288,32 do s.request_to_generate_chunks(at(o,x,y),0) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{area={at(o,-160,-288),at(o,384,288)}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  local tiles={}
  for x=-160,383 do
    for y=-288,287 do
      local wet=x>=140 and x<180 and math.abs(y)<220 or x>=-60 and x<140 and math.abs(y)>=205 and math.abs(y)<220
      tiles[#tiles+1]={name=wet and 'deepwater' or 'grass-1',position=at(o,x,y)}
    end
  end
  s.set_tiles(tiles)
end

local function send(s,o)
  local groups={}
  for row=0,ROWS-1 do
    for column=0,3 do
      local p=at(o,column*24,(row-ROWS/2)*6)
      local g=s.create_unit_group{position=p,force='enemy'}
      for i=0,2 do g.add_member(assert(s.create_entity{name='small-biter',position={p.x+i*1.5,p.y},force='enemy'})) end
      g.set_command{type=defines.command.go_to_location,destination=at(o,300,(row-ROWS/2)*6),radius=8,distraction=defines.distraction.none}
      g.start_moving()
      groups[#groups+1]={group=g,units=g.members,from=p}
    end
  end
  return groups
end

-- The ticks until half of the groups and until all of them have set out.
local function watch(round)
  local left=0
  for _,row in ipairs(round.groups) do
    if not row.gone then
      local u=row.units[1]
      if (u.position.x-row.from.x)^2+(u.position.y-row.from.y)^2>4 then row.gone=true else left=left+1 end
    end
  end
  local ticks=game.tick-round.start
  if left<=#round.groups/2 then round.half=round.half or ticks end
  if left==0 then round.all=ticks end
  assert(left==0 or ticks<LIMIT,NAME..': '..left..' groups have not set out after '..ticks..' ticks')
  return left==0
end

local function budget(tick)
  local q,s=storage.qa_pathing,game.surfaces.nauvis
  if not q then
    holds(LENT,OWN_PRICE)
    for _,o in ipairs(BAYS) do prepare(s,o) end
    storage.qa_pathing={lent={start=tick,groups=send(s,BAYS[1])}}
  elseif not q.lent.all then
    if not watch(q.lent) then return end
    for _,row in ipairs(q.lent.groups) do
      for _,u in ipairs(row.units) do if u.valid then u.destroy() end end
    end
    settings.global[SETTING]={value=false}
    q.off=tick
  elseif not q.own then
    -- The engine drops the requests of the first round before the second.
    if tick<q.off+60 then return end
    holds(1,OWN_PRICE)
    q.own={start=tick,groups=send(s,BAYS[2])}
  elseif watch(q.own) then
    local lent,own=q.lent,q.own
    local evidence={lent={half=lent.half,all=lent.all},own={half=own.half,all=own.all}}
    -- With five times the budget all have set out in 169 and 192 ticks, else in 234 and 275 (2.0.77, 2.1.28).
    assert(lent.half<own.half and lent.all*1.25<own.all,NAME..': the budget does not help '..helpers.table_to_json(evidence))
    q.done=true
    pass(evidence)
  end
end

local function raised()
  if storage.qa_saved then return end
  local series=script.active_mods.base:match('^2%.%d')
  assert(game.map_settings.path_finder[PRICE]==RAISED[series],NAME..': 0.35 did not raise the price')
  storage.qa_saved=true
  if checkpoint=='raised' then game.server_save('qa-raised') else pass{price=RAISED[series]} end
end

local function returned(tick)
  storage.qa_loaded=storage.qa_loaded or tick
  if storage.qa_done or tick<storage.qa_loaded+120 then return end
  storage.qa_done=true
  holds(LENT,OWN_PRICE)
  assert(not storage.fed_native_pathing and not storage.fed_native_walks,NAME..': something of 0.35 is left')
  pass{price=OWN_PRICE}
end

local phases={budget=budget,raised=raised,returned=returned}

script.on_nth_tick(1,function(event)
  local phase=script.test_arg or checkpoint
  if not phase or event.tick<600 then return end
  local q=storage.qa_pathing
  if not (q and q.done) then phases[phase](event.tick) end
end)
