-- What went wrong in the operator's live game of 2026-12-23 (0.35.21), in his tiles, with real entities:
--
--   live_round  a wave on its way round the north end of his double wall, past five guns it knows. On 0.35 it left
--               that way at the first shot and bit at the wall until it was dead
--   live_sixth  the same with a sixth gun nobody knew, beside its way
--   live_hole   two waves called to a hole whose guns are dead, and what stands behind it. On 0.35 they went to
--               widen at the dead guns, tore at walls and went home past three drills
--   live_shore  14 biters on a lake shore from where every order failed. On 0.35 the base took its whole west
--               for out of reach
--   live_wall   a double wall without a gun, and how long a wave stands before it; live_wall_gun the same with one
--   player_*    a character five tiles from a wave that tears its way through a drill inside, with three empty turrets
--               round him. On 0.35 nobody turned on him before the drill fell. none is the same without him
--
-- Every variant logs its measured values as LIVE-WALL <variant> <json> and passes only when every
-- expectation held.
local NAME='live-wall'
local engagements=require('field.engagements')
local bases=require('field.bases')
local breach=require('field.breach')
local contacts=require('field.contact_map')
local purpose=require('field.target_purpose')
local orders=require('campaign.wave_orders')
local adoption=require('campaign.wave_adoption')
local wave_log=require('campaign.wave_log')
local waves=require('campaign.waves')
local wave_registry=require('campaign.wave_registry')
local roster=require('campaign.wave_roster')
local wave_steps=require('campaign.wave_steps')
-- 0.35 hunts nobody and has no such module.
local hunts,prey=pcall(require,'field.prey')
local wave_hunt=hunts and require('campaign.wave_hunt')

local variants={}
local function at(o,x,y) return {x=o.x+x,y=o.y+y} end
local function expect(q,condition,message)
  if not condition then q.failures[#q.failures+1]=message end
end

local function finish(q)
  q.done=true
  q.m.failures=q.failures
  log('LIVE-WALL '..q.variant..' '..helpers.table_to_json(q.m))
  if #q.failures>0 then error(NAME..' '..q.variant..': '..table.concat(q.failures,'; ')) end
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

-- Bare grass without an entity or an enemy.
local function prepare(o,x1,y1,x2,y2)
  local s=game.surfaces.nauvis
  for x=o.x+x1,o.x+x2+32,32 do
    for y=o.y+y1,o.y+y2+32,32 do s.request_to_generate_chunks({x,y},1) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{o.x+x1,o.y+y1},{o.x+x2,o.y+y2}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  local tiles={}
  for x=o.x+x1,o.x+x2-1 do
    for y=o.y+y1,o.y+y2-1 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  return s
end

local function build(s,name,p,force)
  return (assert(s.create_entity{name=name,position=p,force=force or 'player'},'could not place '..name))
end
local function loaded_gun(q,x,y)
  local gun=build(q.s,'gun-turret',at(q.o,x,y))
  gun.insert{name='firearm-magazine',count=40}
  return gun
end
local function sighting(e,seen)
  return {id=e.unit_number,name=e.name,type=e.type,position={x=e.position.x,y=e.position.y},reach=18,seen=seen or game.tick}
end
local function card(e,rank)
  return {id=e.unit_number,name=e.name,kind=e.type,position={x=e.position.x,y=e.position.y},seen=game.tick,purpose_rank=rank,hops=0}
end
-- A nest whose base knows nothing yet.
local function base_at(q,x,y)
  local nest=build(q.s,'biter-spawner',at(q.o,x,y),'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  local base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  base.book.cards,base.book.defenses={},{}
  return base
end
local function group_at(s,p,mix)
  local group=s.create_unit_group{position=p,force='enemy'}
  for _,row in ipairs(mix) do
    for _=1,row[2] do
      group.add_member(build(s,row[1],assert(s.find_non_colliding_position(row[1],p,24,.5),'no room for '..row[1]),'enemy'))
    end
  end
  return group
end
-- The product takes the engine's own groups alone, so this one passes for such a group.
local function adopt(group,tick)
  local eligible=adoption.eligible
  adoption.eligible=function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible=eligible
  return assert(wave_registry.state().records[group.unique_id],'the product did not adopt the group')
end
-- A wave that is on its way already, far from its nest: one that gathers there the product sends home first.
local function under_way(base,group,tick)
  return wave_registry.register(group,base.id,tick)
end
-- What the wave log says of the wave, in the tiles of the scene.
local function events(q,wave)
  local list={}
  for _,row in ipairs(wave_log.rows().waves) do
    if row.id==wave.id then
      for i,e in ipairs(row.events or {}) do
        list[i]=e.what..' '..(e.tick-q.start)..(e.at and ' '..e.at.x-q.o.x..','..e.at.y-q.o.y or '')
      end
    end
  end
  return list
end
-- Wall pieces along the straight walk from one tile to the other, without a gap for a unit.
local function wall(q,x1,y1,x2,y2)
  local steps=2*math.max(math.abs(x2-x1),math.abs(y2-y1))
  for i=0,steps do
    local x,y=math.floor(x1+(x2-x1)*i/steps)+.5,math.floor(y1+(y2-y1)*i/steps)+.5
    for _,p in ipairs{at(q.o,x,y),at(q.o,x+1,y)} do
      if q.s.can_place_entity{name='stone-wall',position=p,force='player'} then build(q.s,'stone-wall',p) end
    end
  end
end

-- live_round, live_sixth ------------------------------------------------------

-- His wall: an open double line from (-22,-60) over the north-east corner to the south-east, 13 guns behind it that the base
-- in the east knows, and as its target a pole in the open west. The wave is the one of tick 1,169,311.
local CORNERS={{-22,-61},{15,-61},{15,-20},{33,-20},{60,-1},{31,65}}
local GUNS={{9,-55},{6,-57},{6,-54},{9,-45},{9,-29},{26,-11},{28,-2},{53,4},{55,4},{57,6},{56,22},{52,34},{40,62}}
local ROUND={{'small-biter',31},{'medium-biter',7},{'small-spitter',13}}
local round_end={limit=6000}
variants.live_round=round_end
variants.live_sixth=setmetatable({sixth={9,-75}},{__index=round_end})

function round_end.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-128,-192,192,128)
  for i=1,#CORNERS-1 do
    local a,b=CORNERS[i],CORNERS[i+1]
    wall(q,a[1],a[2],b[1],b[2])
    wall(q,a[1]-3,a[2]+3,b[1]-3,b[2]+3)
  end
  local book=base_at(q,128,-70).book
  for i,p in ipairs(GUNS) do
    local blocked=q.s.find_entities_filtered{name='stone-wall',area={at(q.o,p[1]-1,p[2]-1),at(q.o,p[1]+1,p[2]+1)}}
    for _,e in ipairs(blocked) do e.destroy() end
    book.defenses[i]=sighting(loaded_gun(q,p[1],p[2]))
  end
  local sixth=variants[q.variant].sixth
  if sixth then q.sixth=loaded_gun(q,sixth[1],sixth[2]) end
  for y=-46.5,-16.5,5 do
    local pole=build(q.s,'small-electric-pole',at(q.o,-18.5,y))
    if y==-31.5 then q.pole=pole end
  end
  book.cards[1]=card(q.pole,2)
  q.wave=adopt(group_at(q.s,at(q.o,104,-70),ROUND),game.tick)
  q.units,q.first,q.past={},{},{}
  for i,u in ipairs(q.wave.group.members) do q.units[i]=u end
  q.m.bites,q.m.hits,q.m.track=0,{},{}
end

-- The front and the support group of the wave on a walk of its plan, before it attacks anything.
local function underway(wave)
  local step=wave.steps[wave.step]
  return wave.sent and step~=nil and (step.type=='go_to' or step.type=='stop')
end

function round_end.damaged(q,event)
  local e,cause=event.entity,event.cause
  if e.type=='wall' and cause and cause.valid and cause.type=='unit' and underway(q.wave) then q.m.bites=q.m.bites+1 end
  if e.type=='unit' and cause and cause==q.sixth then q.m.sixth_hit=q.m.sixth_hit or event.tick-q.start end
  if e.type~='unit' or q.first[e.unit_number] then return end
  -- What turned the front so far from the guns is the open question of that game: who is hit first, where, on which order.
  q.first[e.unit_number]=true
  local step=q.wave.steps[q.wave.step]
  local by=cause and cause.valid and cause.position
  q.m.hits[#q.m.hits+1]=string.format('%d %s %.1f,%.1f by %s on %s %s',event.tick-q.start,e.name,e.position.x-q.o.x,e.position.y-q.o.y,
    by and string.format('%.0f,%.0f',by.x-q.o.x,by.y-q.o.y) or '?',step and step.type or '-',step and step.distraction or '-')
end

function round_end.update(q,tick)
  if (tick-q.start)%15~=0 then return end
  local m,wave,living=q.m,q.wave,0
  if wave.sent and not q.sent then q.sent,m.sent,m.corridor=tick,tick-q.start,wave.corridor and wave.corridor.kind end
  if wave.group.valid and wave_registry.state().records[wave.id] and #m.track<240 then
    local p,step=wave.group.position,wave.steps[wave.step]
    m.track[#m.track+1]=string.format('%.0f,%.0f %s %d',p.x-q.o.x,p.y-q.o.y,step and step.type or '-',wave.slots)
  end
  -- Whether the wave learned of the sixth gun by its first hit or saw it before.
  for _,d in ipairs(q.sixth and not m.sixth_known and wave.notes and wave.notes.defenses or {}) do
    if q.sixth.valid and d.id==q.sixth.unit_number then m.sixth_known=tick-q.start end
  end
  for i,u in ipairs(q.units) do
    if u.valid then
      living=living+1
      -- Beyond the last corner of the way, (-1,-96), or behind the end of the line.
      if u.position.x-q.o.x<=4 then q.past[i]=true end
    end
  end
  if q.sent and tick-q.sent<=1200 then
    m.past=0
    for i=1,38 do m.past=m.past+(q.past[i] and 1 or 0) end
  end
  local over=not wave_registry.state().records[wave.id] or not q.pole.valid
  if not over and tick-q.start<round_end.limit-15 then return end
  m.ended,m.living,m.events,m.pole=tick-q.start,living,events(q,wave),not q.pole.valid
  local broke=0
  for _,e in ipairs(m.events) do broke=broke+(e:find('^breaks_in') and 1 or 0) end
  expect(q,q.sent~=nil,'the wave was never sent')
  expect(q,broke<=1,'the wave broke in '..broke..' times')
  if variants[q.variant].sixth then
    expect(q,broke==1 or m.bites==0,'it neither went round the sixth gun nor broke in, and bit '..m.bites..' times at walls')
    expect(q,m.pole or not q.sixth.valid,'neither the pole nor the sixth gun fell')
    return finish(q)
  end
  expect(q,m.bites==0,m.bites..' bites on walls on its way')
  expect(q,(m.past or 0)>=30,(m.past or 0)..' of 38 of the front came round the corner in 1,200 ticks')
  expect(q,not (m.hits[1] and m.hits[1]:find('spitter')),'a spitter drew the first shot')
  expect(q,m.pole and q.sent and tick-q.sent<=3000,'the pole did not fall in 3,000 ticks')
  finish(q)
end

-- live_hole -------------------------------------------------------------------

-- A double wall with a hole of three tiles, and behind it many walls, three drills, four poles and forty belts; 70 tiles on a
-- furnace and two drills that the base knows. The entry of the hole is 2,400 ticks old and names two guns that are gone.
-- The last three demands are the work of the search inside (wave_search) and of the look that walls do not fill. A wave goes home
-- only after it looked around three times for nothing. Once they are inside no order goes at a wall. The engine does so by
-- itself where a group begins an order or its target falls to others. Of 100 hits of the biters 10 went there on 0.35, and
-- 91 of those of the spitters, for which one spit counts for each piece it splashes. Now 4 to 6 and 28 to 48 do.
-- Only the hits of an animal that is itself behind the line count. To the path finder a wall costs little since 0.42, so
-- some of those who queue before the hole bite at the wall beside it (outer); the waves are in by 1,200 ticks all the same.
local hole={limit=6000}
variants.live_hole=hole
local NEAR_DRILLS,FAR_DRILLS={{18,-14},{22,10},{26,-4}},{{74,-6},{78,6}}

function hole.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-160,-96,160,96)
  for _,x in ipairs{0,3} do
    for y=-90,89 do
      if math.abs(y)>1 then build(q.s,'stone-wall',at(q.o,x+.5,y+.5)) end
    end
  end
  for _,x in ipairs{10,13,31} do
    for y=-26,25 do
      if math.abs(y)>2 then build(q.s,'stone-wall',at(q.o,x+.5,y+.5)) end
    end
  end
  q.drills,q.far={},{}
  for i,p in ipairs(NEAR_DRILLS) do q.drills[i]=build(q.s,'electric-mining-drill',at(q.o,p[1],p[2])) end
  for _,y in ipairs{-18,-8,6,16} do build(q.s,'small-electric-pole',at(q.o,20.5,y+.5)) end
  for y=-20,19 do build(q.s,'transport-belt',at(q.o,28.5,y+.5)) end
  local base=base_at(q,-114,0)
  for i,p in ipairs(FAR_DRILLS) do q.far[i]=build(q.s,'electric-mining-drill',at(q.o,p[1],p[2])) end
  q.far[3]=build(q.s,'stone-furnace',at(q.o,76,0))
  for i,e in ipairs(q.far) do base.book.cards[i]=card(e,3) end
  local dead={}
  for i,p in ipairs{{4,-8},{4,9}} do
    local gun=loaded_gun(q,p[1]+4,p[2])
    dead[i]=sighting(gun,game.tick-2400)
    base.book.defenses[i]=sighting(gun,game.tick-2400)
    base.book.defenses[i].destroyed=game.tick-900
    gun.destroy()
  end
  q.dead=dead
  local st=breach.state()
  st.next_id=1
  st.queue[1]={id=1,position=at(q.o,2,0),tick=game.tick-2400,type='wall',wave=0,base=base.id,turrets=dead,near={},assigned={}}
  q.waves={}
  for i,y in ipairs{-12,12} do
    q.waves[i]=adopt(group_at(q.s,at(q.o,-90,y),{{'small-biter',34},{'medium-biter',4},{'small-spitter',12}}),game.tick)
  end
  q.m.biters,q.m.spitters,q.m.wall_orders,q.m.dead_steps,q.count={hits=0,walls=0},{hits=0,walls=0},0,0,100
end

function hole.damaged(q,event)
  local e,cause=event.entity,event.cause
  if not (q.inside and e.force.name=='player' and cause and cause.valid and cause.type=='unit') then return end
  if cause.position.x<=q.o.x+4 then
    q.m.outer=(q.m.outer or 0)+1
    return
  end
  local row=q.m[cause.name:find('spitter') and 'spitters' or 'biters']
  row.hits=row.hits+1
  if e.type=='wall' then row.walls=row.walls+1 end
end

local function standing(list)
  local n=0
  for _,e in ipairs(list) do n=n+(e.valid and 1 or 0) end
  return n
end

function hole.update(q,tick)
  if (tick-q.start)%15~=0 then return end
  local m,within,living,running=q.m,0,0,0
  for _,wave in ipairs(q.waves) do
    if wave_registry.state().records[wave.id] then
      if wave.phase~='home' then running=running+1 end
      for _,u in pairs(wave.members) do
        if u.valid then
          living=living+1
          if u.position.x>q.o.x+4 then within=within+1 end
        end
      end
      local at_work=wave.steps[wave.step]
      if q.inside and wave.phase~='home' and at_work and at_work.name=='stone-wall' then m.wall_orders=m.wall_orders+1 end
      for _,step in ipairs(wave.steps) do
        local goal=orders.goal(step)
        for _,gun in ipairs(q.dead) do
          if goal and contacts.on_spot(goal,gun.position) then m.dead_steps=m.dead_steps+1 end
        end
      end
    end
  end
  if not q.inside and within>=.8*q.count then q.inside,m.inside=tick,tick-q.start end
  if standing(q.drills)==0 and not m.drills then m.drills=tick-q.start end
  if standing(q.far)==0 and not m.far then m.far=tick-q.start end
  if not (m.drills and m.far) and running>0 and tick-q.start<hole.limit-15 then return end
  m.ended,m.living,m.drills_left,m.far_left=tick-q.start,living,standing(q.drills),standing(q.far)
  m.events={events(q,q.waves[1]),events(q,q.waves[2])}
  expect(q,q.waves[1].redirected or q.waves[2].redirected,'no wave was called to the hole')
  expect(q,m.dead_steps==0,'a wave was sent to widen at a dead gun')
  expect(q,q.inside and m.inside<=1200,'the waves came in after '..tostring(m.inside)..' ticks')
  expect(q,m.wall_orders==0,'a wave inside was sent at a wall')
  expect(q,m.biters.walls*12<=m.biters.hits,m.biters.walls..' of '..m.biters.hits..' bites on walls once they were inside')
  expect(q,m.spitters.walls*4<=m.spitters.hits*3,'the spitters hit walls '..m.spitters.walls..' of '..m.spitters.hits..' times')
  expect(q,m.drills and q.inside and m.drills-m.inside<=1800,m.drills_left..' of the drills beside them stand')
  expect(q,m.far_left==0,m.far_left..' of the buildings the base knows stand')
  finish(q)
end

-- live_shore ------------------------------------------------------------------

-- 14 small biters stand round a bay of a lake, so that the middle of their group lies in the water, and four targets of their
-- base in four sectors, all of which they can walk to, each at most 64 tiles from the one before: a wave outside a factory
-- goes on no farther. In his game four orders in a row failed there.
local shore={limit=6000}
variants.live_shore=shore

function shore.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-128,-96,192,96)
  local tiles={}
  for x=-80,-57 do
    for y=-40,39 do tiles[#tiles+1]={name='water',position=at(q.o,x,y)} end
  end
  -- The bay.
  for x=-57,-52 do
    for y=-4,3 do tiles[#tiles+1]={name='water',position=at(q.o,x,y)} end
  end
  q.s.set_tiles(tiles)
  local base=base_at(q,150,0)
  q.targets={}
  for i,p in ipairs{{-28,-30},{10,-20},{-20,30},{-40,44}} do
    q.targets[i]=build(q.s,'stone-furnace',at(q.o,p[1],p[2]))
    -- With the rank a unit gives it: the wave sees some of them on its way and razes the higher rank first.
    base.book.cards[i]=card(q.targets[i],(purpose.observe(q.targets[i])))
  end
  q.base=base
  local group=q.s.create_unit_group{position=at(q.o,-54,0),force='enemy'}
  q.units={}
  for i=1,14 do
    local x,y=-56+(i-1)%5,i<=5 and -5.5 or i<=10 and 5.5 or nil
    if not y then x,y=-50.5,(i-12.5)*2 end
    q.units[i]=build(q.s,'small-biter',at(q.o,x+.5,y),'enemy')
    group.add_member(q.units[i])
  end
  local wave=under_way(base,group,game.tick)
  local first=base.book.cards[1]
  wave.target={kind='sector',card=first,sector=contacts.sector(first.position),goal={x=first.position.x,y=first.position.y}}
  wave.phase,wave.arrival,wave.staging,wave.dispatch_slots='dispatched',nil,at(q.o,-40,0),wave.slots
  wave.steps,wave.step={orders.strike_at(wave,wave.target.goal)},1
  wave_steps.leave(wave,game.tick)
  q.wave,q.groups,q.m.results=wave,{},{}
end

function shore.completed(q,event)
  if not q.groups[event.unit_number] then return end
  local result=event.result==defines.behavior_result.success and 'success' or 'other'
  q.m.results[result]=(q.m.results[result] or 0)+1
end

function shore.update(q,tick)
  -- The orders of a wave whose order failed go to a new group: the results of all its groups count.
  if q.wave.group.valid then q.groups[q.wave.group.unique_id]=true end
  if (tick-q.start)%15~=0 then return end
  local m,moved,living=q.m,0,0
  for _,u in ipairs(q.units) do
    if u.valid then
      living=living+1
      if (u.position.x-q.o.x+54)^2+(u.position.y-q.o.y)^2>16^2 then moved=moved+1 end
    end
  end
  if moved>=10 and not m.left then m.left=tick-q.start end
  local noted=0
  for _,holder in ipairs{q.wave.notes or {},q.base.book} do noted=math.max(noted,table_size(holder.unreachable or {})) end
  m.noted_most=math.max(m.noted_most or 0,noted)
  local left=standing(q.targets)
  if left>0 and wave_registry.state().records[q.wave.id] and tick-q.start<shore.limit-15 then return end
  local kept=table_size(q.base.book.unreachable or {})
  m.ended,m.living,m.targets,m.noted,m.events=tick-q.start,living,left,kept,events(q,q.wave)
  expect(q,kept==0,kept..' sectors are out of reach for the base')
  expect(q,m.left and m.left<=1200,'the animals did not leave the shore')
  expect(q,left==0,left..' targets stand')
  finish(q)
end

-- live_wall, live_wall_gun ----------------------------------------------------

-- A double wall closed all round, 60 tiles a side, a furnace 20 tiles behind it, and a wave whose order leads there: how
-- long from the first bite until four of five animals are inside, and how many animal-seconds it stood within 6 tiles of
-- the wall without a step or a bite. To be compared with the build before the change under trial; the scene itself asks only
-- that the wave comes in. A few may bite on at the wall beside the way in while it goes on: walls cost the path finder little.
local closed={limit=6000}
variants.live_wall=closed
variants.live_wall_gun=setmetatable({gun={7,4}},{__index=closed})

function closed.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-128,-96,96,96)
  for _,inset in ipairs{0,3} do
    local left,top,right,bottom=inset,inset-30,60-inset,30-inset
    wall(q,left,top,right,top)
    wall(q,left,bottom,right,bottom)
    wall(q,left,top,left,bottom)
    wall(q,right,top,right,bottom)
  end
  local base=base_at(q,-114,0)
  q.goal=build(q.s,'stone-furnace',at(q.o,23,0))
  base.book.cards[1]=card(q.goal,3)
  local gun=variants[q.variant].gun
  if gun then
    q.gun=loaded_gun(q,gun[1],gun[2])
    base.book.defenses[1]=sighting(q.gun)
  end
  local wave=under_way(base,group_at(q.s,at(q.o,-40,0),{{'small-biter',32},{'medium-biter',8},{'small-spitter',12}}),game.tick)
  wave.target={kind='sector',card=base.book.cards[1],sector=contacts.sector(q.goal.position),goal={x=q.goal.position.x,y=q.goal.position.y}}
  wave.phase,wave.arrival,wave.staging,wave.dispatch_slots='dispatched',nil,at(q.o,-40,0),wave.slots
  wave.steps,wave.step={orders.strike_at(wave,wave.target.goal)},1
  wave_steps.leave(wave,game.tick)
  q.wave,q.units,q.at,q.bit,q.m.idle,q.m.pieces=wave,{},{},{},0,0
  for _,u in pairs(wave.members) do q.units[#q.units+1]=u end
end

function closed.damaged(q,event)
  local e,cause=event.entity,event.cause
  if not (cause and cause.valid and cause.type=='unit') then return end
  q.bit[cause.unit_number]=event.tick
  if e.type=='wall' then
    q.m.first=q.m.first or event.tick-q.start
    if event.final_health<=0 then q.m.pieces=q.m.pieces+1 end
  end
end

function closed.update(q,tick)
  if (tick-q.start)%15~=0 then return end
  local m,living,within=q.m,0,0
  for _,u in ipairs(q.units) do
    if u.valid then
      local p,id=u.position,u.unit_number
      living=living+1
      if p.x>q.o.x+4 and p.x<q.o.x+56 and math.abs(p.y-q.o.y)<26 then within=within+1 end
      local last=q.at[id]
      if last and math.abs(p.x-q.o.x-2)<=6 and (p.x-last.x)^2+(p.y-last.y)^2<.04 and tick-(q.bit[id] or 0)>60 then m.idle=m.idle+.25 end
      q.at[id]={x=p.x,y=p.y}
    end
  end
  if living>0 and within>=.8*living and not m.inside then m.inside=tick-q.start end
  if living>0 and not (m.inside and not q.goal.valid) and tick-q.start<closed.limit-15 then return end
  m.ended,m.living,m.goal,m.gun,m.events=tick-q.start,living,not q.goal.valid,q.gun and not q.gun.valid,events(q,q.wave)
  expect(q,m.inside,'the wave never came in')
  expect(q,m.goal,'the furnace stands')
  finish(q)
end

-- player_* --------------------------------------------------------------------

-- Nobody plays here: a character made by script stands for the player, and moves by script. Its health is given back where
-- the variant is about what he can win while he lives (immortal).
local WALK=.15
local stand={limit=1800}
local function player(name,row) variants['player_'..name]=setmetatable(row,{__index=stand}) end

function stand.setup(q)
  local row=variants[q.variant]
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-96,-96,192,96)
  local base=base_at(q,170,0)
  q.works={}
  for i=0,8 do q.works[i+1]=build(q.s,'electric-mining-drill',at(q.o,-6-6*(i%3),math.floor(i/3)*8-8)) end
  local first=q.works[4]
  for i,e in ipairs(q.works) do base.book.cards[i]=card(e,3) end
  for i,y in ipairs{-7,7,10} do base.book.defenses[i]=sighting(build(q.s,'gun-turret',at(q.o,8,y)),game.tick) end
  -- The ring, with the first turret in it, stands before the wave does, and that a little farther off: else some of it stand
  -- in the ring, or in a gap of it.
  if row.walled then
    for _,y in ipairs{-10,-3} do wall(q,-1,y,11,y) end
    for _,x in ipairs{-1,11} do wall(q,x,-10,x,-3) end
  end
  q.waves={}
  for i=1,row.waves or 1 do
    local wave=under_way(base,group_at(q.s,at(q.o,4,row.walled and 6 or 0),{{'small-biter',34},{'medium-biter',6}}),game.tick)
    q.waves[i]=wave
    wave.target={kind='sector',card=base.book.cards[4],sector=contacts.sector(first.position),goal={x=first.position.x,y=first.position.y}}
    wave.phase,wave.arrival,wave.staging,wave.dispatch_slots,wave.sent='dispatched',nil,at(q.o,60,0),wave.slots,true
    wave.inside={position=at(q.o,30,0),tick=game.tick,slots=wave.slots}
    wave.steps,wave.step={{type='attack',target_id=first.unit_number,name=first.name,position={x=first.position.x,y=first.position.y},
      surface='nauvis',distraction='none',dig=true},orders.strike_at(wave,wave.target.goal)},1
    wave_steps.advance(wave,game.tick)
  end
  q.parties,q.bit={},{}
  q.bodies,q.m.bites,q.m.wall_bites,q.m.most,q.m.hunting={},0,0,0,0
  for i,p in ipairs(row.bodies or {{4,-6}}) do q.bodies[i]=build(q.s,'character',at(q.o,p[1],p[2])) end
  if row.car then q.car=build(q.s,'car',at(q.o,4,-6)) end
  if hunts then
    -- The engine's test has a player 1, who came into the game at tick 0 and would be left alone for ten seconds.
    wave_registry.state().appeared=nil
    prey.players=function()
      local list={}
      for i,body in ipairs(storage.qa_live_wall.bodies) do
        if body.valid then list[#list+1]={index=i,character=body,physical_vehicle=storage.qa_live_wall.car} end
      end
      return list
    end
  end
end

function stand.damaged(q,event)
  local e,cause=event.entity,event.cause
  if not (cause and cause.valid and cause.type=='unit') then return end
  if e.type=='wall' then
    q.m.wall_bites=q.m.wall_bites+1
    if event.final_health<=0 then q.m.opened=q.m.opened or event.tick-q.start end
  end
  if e.type~='character' then q.bit[cause.unit_number]=event.tick end
  if e.type~='character' then return end
  q.m.bites=q.m.bites+1
  q.m.bitten=q.m.bitten or event.tick-q.start
  if variants[q.variant].immortal and event.final_health>0 then e.health=e.max_health end
end

-- What the hunters do in the 120 ticks after their hunt: m.back holds for each party how many of them live, how many bit
-- at a building or came 3 tiles on, and how many are in a wave.
local function come_back(q,tick)
  local records=wave_registry.state().records
  for id,party in pairs(q.parties) do
    local wave=records[id]
    if not party.over and not (wave and wave.hunt) then
      party.over=tick
      for _,row in ipairs(party) do row.from=row.unit.valid and row.unit.position end
    elseif party.over and tick-party.over==120 then
      local now={left=party.over-q.start,living=0,busy=0,waves=0}
      for _,row in ipairs(party) do
        if row.unit.valid then
          local p=row.unit.position
          now.living=now.living+1
          if (q.bit[row.id] or 0)>party.over or (p.x-row.from.x)^2+(p.y-row.from.y)^2>=9 then now.busy=now.busy+1 end
          if roster.of(row.unit) then now.waves=now.waves+1 end
        end
      end
      q.m.back=q.m.back or {}
      q.m.back[#q.m.back+1]=now
    end
  end
  for id,wave in pairs(records) do
    if wave.hunt and not q.parties[id] then
      local party={}
      for number,unit in pairs(wave.members) do party[#party+1]={id=number,unit=unit} end
      q.parties[id]=party
    end
  end
end

function stand.update(q,tick)
  local row,m,t=variants[q.variant],q.m,tick-q.start
  for i,body in ipairs(q.bodies) do
    if body.valid and row.move then
      local x,y=row.move(t,i)
      body.teleport(at(q.o,x,y))
      if q.car and q.car.valid then q.car.teleport(at(q.o,x,y)) end
    end
  end
  if row.loads and t%120==0 and q.bodies[1].valid and t<=600 then
    local gun=build(q.s,'gun-turret',at(q.o,14,-22+t/40))
    gun.insert{name='firearm-magazine',count=10}
    -- As if he had set it down by hand.
    if hunts then wave_hunt.built{entity=gun,player_index=1,tick=tick} end
  end
  if t%15~=0 then return end
  come_back(q,tick)
  if q.bodies[1] and not q.bodies[1].valid and not m.dead then m.dead=t end
  local each,parties,living={},0,0
  for _,wave in pairs(wave_registry.state().records) do
    living=living+table_size(wave.members)
    if wave.hunt then
      parties=parties+1
      each[wave.hunt.player]=(each[wave.hunt.player] or 0)+table_size(wave.members)
      m.first=m.first or t
    end
  end
  for _,n in pairs(each) do m.most=math.max(m.most,n) end
  if parties>0 then m.hunting,m.last=m.hunting+15,t end
  if t<row.limit then return end
  m.razed,m.living,m.events=#q.works-standing(q.works),living,events(q,q.waves[1])
  if hunts then row.judge(q,m) end
  finish(q)
end

player('none',{bodies={},judge=function(q,m) expect(q,m.most==0,'somebody is hunted') end})
player('stands',{judge=function(q,m)
  expect(q,m.first and m.first<=60,'nobody hunts him within 60 ticks')
  expect(q,m.dead and m.dead<=300,'he lives after 300 ticks')
  expect(q,m.razed>=3,'only '..m.razed..' drills fell')
  local back=m.back and m.back[1]
  expect(q,back and back.waves==back.living and back.busy>=back.living*.7,'the hunters stand about after their hunt')
end})
-- He stands 24 tiles off, sets down a turret every 120 ticks and loads it.
player('loads',{loads=true,bodies={{16,-24}},judge=function(q,m)
  expect(q,m.first and m.first<=180,'he sets down turrets and nobody hunts him')
end})
player('slow',{move=function(t) return 4+t*WALK*.7,-6-t*WALK*.7 end,judge=function(q,m)
  expect(q,m.bitten,'who walks away is not caught')
end})
player('fast',{move=function(t) return 4,-6-math.min(t*.3,80) end,judge=function(q,m)
  expect(q,m.hunting<=270,'who runs is hunted for '..m.hunting..' ticks')
  expect(q,m.razed>=3,'only '..m.razed..' drills fell')
end})
-- m.razed beside that of player_none: at least 80 % of it.
player('circles',{immortal=true,limit=3600,move=function(t) return 12*math.cos(t/80),12*math.sin(t/80) end,judge=function(q,m)
  expect(q,m.hunting<=1245 and m.most<=24,'he draws '..m.most..' animals for '..m.hunting..' ticks')
end})
player('car',{car=true,move=function(t) return 4+t*.4%120,-6 end,judge=function(q,m) expect(q,m.most==0,'a car is hunted') end})
-- Nobody hunts him as long as the ring is closed. Single animals bite at it all the same: whoever razes by_enemy is drawn to a
-- character by the engine. Once a piece has fallen he can be got at, and is hunted like anybody.
player('walled',{walled=true,judge=function(q,m)
  expect(q,not m.first or m.opened and m.first>=m.opened,'they hunt him through a closed wall at '..tostring(m.first))
end})
player('two',{waves=2,immortal=true,bodies={{4,-6},{4,6}},judge=function(q,m)
  expect(q,m.first and m.most<=24,m.most..' animals on one player')
end})

-- events ----------------------------------------------------------------------

local function current()
  local q=storage.qa_live_wall
  if q and not q.done then return q,variants[q.variant] end
end

-- The product's handler goes on and the scenario listens after it.
for name,key in pairs{on_ai_command_completed='completed',on_entity_damaged='damaged'} do
  local id=defines.events[name]
  local product,filters=script.get_event_handler(id),script.get_event_filter(id)
  script.on_event(id,function(event)
    product(event)
    local q,row=current()
    if q and row[key] then row[key](q,event) end
  end,filters)
end

script.on_nth_tick(1,function(event)
  local name=script.test_arg
  if not name or event.tick<60 then return end
  local q=storage.qa_live_wall
  if not q then
    local row=assert(variants[name],NAME..': unknown variant '..tostring(name))
    q={variant=name,start=event.tick,m={},failures={}}
    storage.qa_live_wall=q
    return row.setup(q)
  end
  if not q.done then variants[q.variant].update(q,event.tick) end
end)
