-- What only the engine knows of the awkward traits of other mods (data.lua), against what the mod makes of
-- them (compat/defences, campaign/turret_priors).
--
--   turrets  each turret beside a unit that stands: what it is taken for, what it does to the unit against
--            what the estimate expects, and from how far; and a fence, a healing wall and a
--            turret of a force without players
--   buildings  what a unit sees of a wind plant among belts, of helpers and of large buildings; the way into a line
--            that a protected building closes; a wood that units walk through, and a ford
--   recipes  the graph of what a player can build (campaign/brood_technology) with 5,000 recipes more. Its time is
--            only in the log, as AWKWARD-TIME, and that of the data stage in the log of the engine.
--   rocket   one explosive rocket at a unit that walks off: in how many events it hits, how far away, and that
--            nobody learns a longer reach from it
--   silent   the sign each kind of vanilla gun shows without power, ammunition or fluid, and with it; that it does no
--            harm then; and for how long a laser fires on from its store after its line was cut, whatever it shows
--   scout    a scout before a line with a gun of 45 tiles among guns of 18: it stays out of the reach of both, and
--            brings home the plant 25 tiles behind the long gun
--
-- Every variant logs its measured values as AWKWARD <variant> <json> and passes only when every
-- expectation held.
local NAME='awkward'
local contacts=require('field.contact_map')
local intel=require('field.intelligence')
local engagements=require('field.engagements')
local defences=require('compat.defences')
local weapons=require('compat.weapons')
local fire=require('campaign.turret_fire')
local dig=require('field.dig')
local woods=require('field.woods')
local walker=require('field.walker')
local route=require('field.route')
local seen_turret=require('field.seen_turret')
local tech=require('campaign.brood_technology')
local bases=require('field.bases')
local units=require('campaign.brood_units')

local function at(o,x,y) return {x=o.x+x,y=o.y+y} end
local function round(v) return math.floor(v*1000+0.5)/1000 end
local function expect(q,condition,message)
  if not condition then q.failures[#q.failures+1]=message end
  return condition
end

local variants={}

local function finish(q)
  q.done=true
  q.m.failures=q.failures
  log('AWKWARD '..q.variant..' '..helpers.table_to_json(q.m))
  if #q.failures>0 then error(NAME..' '..q.variant..': '..table.concat(q.failures,'; ')) end
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

-- Grass without anything on it, far from any nest.
local function clear(s,o,x1,y1,x2,y2)
  for x=o.x+x1,o.x+x2+32,32 do
    for y=o.y+y1,o.y+y2+32,32 do s.request_to_generate_chunks({x,y},1) end
  end
  s.force_generate_chunk_requests()
  -- Nests and worms of the new chunks around it: their animals would come for the guns.
  for _,e in ipairs(s.find_entities_filtered{type={'unit-spawner','turret'}}) do e.destroy() end
  for _,e in ipairs(s.find_entities_filtered{area={{o.x+x1,o.y+y1},{o.x+x2,o.y+y2}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  local tiles={}
  for x=o.x+x1,o.x+x2-1 do
    for y=o.y+y1,o.y+y2-1 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
end
local function build(s,name,p,force)
  return (assert(s.create_entity{name=name,position=p,force=force or 'player'},'could not place '..name))
end

-- rocket --------------------------------------------------------------------

-- The rocket follows its target far beyond the 36 tiles it was fired from (compat/defences, stray damage).
local rocket={limit=1200}
variants.rocket=rocket
function rocket.setup(q)
  local s=game.surfaces.nauvis
  game.map_settings.enemy_expansion.enabled=false
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  local o={x=1000,y=0}
  clear(s,o,-16,-16,240,16)
  q.turret=s.create_entity{name='qa-rocket-launcher',position=o,force='player',direction=defines.direction.east}
  q.turret.insert{name='explosive-rocket',count=1}
  q.walker=build(s,'qa-walker',at(o,27,0),'enemy')
  q.walker.commandable.set_command{type=defines.command.go_to_location,destination=at(o,230,0),distraction=defines.distraction.none}
  q.notes,q.m.hits={},{}
end

function rocket.damaged(q,event)
  if event.entity~=q.walker then return end
  local p,o=q.walker.position,q.turret.position
  q.m.hits[#q.m.hits+1]={after=event.tick-q.start,cause=event.cause and event.cause.name or 'none',type=event.damage_type.name,
    damage=round(event.final_damage_amount),off=round(math.sqrt((p.x-o.x)^2+(p.y-o.y)^2))}
  if event.cause==q.turret then defences.hit(q.notes,nil,event) end
end

function rocket.update(q,tick)
  if tick<q.start+900 then return end
  local first=q.m.hits[1]
  if expect(q,first,'the rocket hit nothing') then
    expect(q,first.off>36,'the rocket hit within its range, at '..first.off..' tiles: the scene shows nothing')
    for _,hit in ipairs(q.m.hits) do expect(q,hit.cause=='qa-rocket-launcher','the cause of a hit is '..hit.cause) end
  end
  expect(q,not (q.notes.far or q.notes.reaches),'a rocket that followed a unit taught a longer reach')
  finish(q)
end

-- scout ---------------------------------------------------------------------

-- The nest stands in smoke that rises toward the line, and its stocked scout follows it. The Director is on.
local scout={limit=16000}
variants.scout=scout
local LINE=150
function scout.setup(q)
  local s=game.surfaces.nauvis
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.map_settings.pollution.enemy_attack_pollution_consumption_modifier=1000
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  storage.fed_combat=nil
  local o={x=1008,y=16}
  clear(s,o,-64,-140,260,140)
  s.clear_pollution()
  q.o=o
  q.nest=assert(s.create_entity{name='biter-spawner',position=o,force='enemy',raise_built=true})
  q.guns={}
  for y=-96,96,8 do
    local gun=build(s,y==0 and 'qa-long-gun' or 'gun-turret',at(o,LINE,y))
    gun.insert{name='firearm-magazine',count=50}
    q.guns[#q.guns+1]={entity=gun,reach=y==0 and 45 or 18}
    if y==0 then q.long=gun end
  end
  q.plant=build(s,'solar-panel',at(o,LINE+25,0))
end

-- The brood keeps its scouts so (campaign/brood): the scene hatches one by hand once the Director runs.
local function stock(q)
  local brood,name=storage.fed_brood,units.scout_name(0,false)
  if not (brood and brood.stock) then return end
  local u=build(q.nest.surface,name,q.nest.surface.find_non_colliding_position(name,at(q.o,-12,0),4,1),'enemy')
  brood.stock[u.unit_number]={unit=u,origin=q.nest.unit_number,home=q.nest}
  -- The brood notes the animals of each nest anew at its next look.
  brood.stock_size,brood.herds=brood.stock_size+1,nil
  brood.local_count[q.nest.unit_number]=(brood.local_count[q.nest.unit_number] or 0)+1
  units.wait_at_nest(u)
  q.scout=u
end

function scout.update(q,tick)
  local s=q.nest.surface
  if tick%60==0 then
    for x=0,6 do
      for y=-2,2 do
        local p,want=at(q.o,32*x,32*y),(10+25*x)/(1+math.abs(y))
        local now=s.get_pollution(p)
        if now<want then s.pollute(p,want-now) end
      end
    end
  end
  if not q.scout then return stock(q) end
  local director,trip=storage.fed_director,nil
  director.credits,director.grace_until=0,0
  for _,op in pairs(engagements.state().missions or {}) do if op.scout==q.scout then trip=op end end
  -- A trail leaves once the census has ranked the nest by its air; before that a short scout would take the credit.
  director.recon_credits=(trip or q.trip or #director.scent==0) and 0 or 1
  q.trip=trip or q.trip
  if q.scout.valid then
    for _,gun in ipairs(q.guns) do
      local p,g=q.scout.position,gun.entity.position
      local off=math.sqrt((p.x-g.x)^2+(p.y-g.y)^2)-gun.reach
      local label=gun.entity==q.long and 'room_to_long' or 'room_to_guns'
      q.m[label]=math.min(q.m[label] or off,off)
    end
  end
  if not q.trip or trip then return end
  local notes,book=q.trip.field_notes,bases.book(engagements.state(),q.nest)
  q.m.ended,q.m.hit=notes.trail and notes.trail.ended,notes.hit or false
  q.m.ticks=tick-q.start
  expect(q,q.scout.valid and not notes.hit,'the scout was hit')
  expect(q,q.m.room_to_long>0 and q.m.room_to_guns>0,'the scout went into a reach')
  local plant,long
  for _,card in ipairs(book.cards) do plant=plant or card.id==q.plant.unit_number and card end
  for _,d in ipairs(book.defenses) do long=long or d.id==q.long.unit_number and d end
  if expect(q,plant,'nobody knows the plant behind the long gun') then
    q.m.plant={risk=plant.risk,guns=plant.guns}
    expect(q,(plant.risk or 0)>0,'the plant behind the line passes for open')
  end
  if expect(q,long,'nobody knows the long gun') then expect(q,long.reach==45,'its reach is '..long.reach) end
  finish(q)
end

-- turrets -------------------------------------------------------------------

local turrets={limit=2400}
variants.turrets=turrets
local WINDOW=1200
-- Each turret, how far before it the unit stands, what it loads, and what the mod takes it for: the kind (nil: it
-- fires), the reach, and the part of the damage expected that arrives at least (nil: none may).
local ROWS={
  {'qa-trail-turret',14,'qa-trail-magazine',nil,42,.9},
  -- The pellets spread: some go past a single unit, but more than one of twelve arrives.
  {'qa-shotgun-turret',6,'shotgun-shell',nil,17,.25},
  {'qa-better-gun',14,'firearm-magazine',nil,19,.9},
  {'qa-medic-turret',14,'qa-repair-capsule','support',0},
  {'qa-collector',14,nil,'none',0},
  {'qa-flak',14,nil,'none',0},
  {'qa-laser-artillery',100,nil,nil,224,.9},
  {'qa-rocket-turret',50,nil,nil,80,.9},
  {'qa-rocket-turret',20,nil,nil,80,0},
  {'qa-script-turret',14,nil,'unread',24},
  -- Loaded with shells that carry farther, from beyond its 28 tiles.
  {'qa-cannon',33,'qa-long-shell',nil,28,.9}}

function turrets.setup(q)
  local s=game.surfaces.nauvis
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  q.rows,q.m.turrets={},{}
  for i,row in ipairs(ROWS) do
    -- 300 tiles apart, so that the laser artillery reaches its own unit alone.
    local o={x=1000,y=(i-6)*300}
    clear(s,o,-16,-16,row[2]+16,16)
    local turret=s.create_entity{name=row[1],position=o,force='player',direction=defines.direction.east}
    if row[3] then turret.insert{name=row[3],count=200}
    else
      build(s,'substation',at(o,-6,0))
      local source=build(s,'electric-energy-interface',at(o,-6,4))
      source.electric_buffer_size,source.power_production,source.energy=1e12,1e10,1e12
    end
    local dummy=build(s,'qa-dummy',at(o,row[2],0),'enemy')
    dummy.commandable.set_command{type=defines.command.stop,ticks_to_wait=turrets.limit,distraction=defines.distraction.none}
    dummy.health=dummy.max_health/2
    local profile=weapons.of(turret)
    local label=row[1]..'@'..row[2]
    local known=fire.of({},row[1],turret.prototype,game.tick)
    local reach=defences.reach(profile,row[1])
    q.rows[dummy.unit_number]={label=label,row=row,turret=turret,dummy=dummy,total=0,expected=known.per_second,notes={}}
    q.m.turrets[label]={kind=defences.kind(row[1]) or 'fires',key=defences.key(row[1],turret.prototype),reach=reach,expected=round(known.per_second),
      known=known.known}
    expect(q,defences.kind(row[1])==row[4],label..' is taken for '..tostring(defences.kind(row[1])))
    expect(q,math.abs(reach-row[5])<0.01,label..' reaches '..reach)
    expect(q,defences.key(row[1],turret.prototype)==row[1],label..' is filed as '..defences.key(row[1],turret.prototype))
  end

  -- A fence is a wall to the units: the dying beam is a wall that fell, and is no building to strike at.
  local o={x=1400,y=-3000}
  clear(s,o,-40,-40,40,40)
  local beams={}
  for y=-6,6 do beams[#beams+1]=build(s,'qa-fence',at(o,10,y+.5)) end
  q.scout=build(s,'small-biter',at(o,0,0),'enemy')
  q.scout.commandable.set_command{type=defines.command.stop,ticks_to_wait=turrets.limit,distraction=defines.distraction.none}
  q.beam=beams[7]
  local fence=q.beam.prototype
  q.m.fence={names=defences.fences(),is_building=fence.is_building,type=fence.type,
    collides=not s.can_place_entity{name='small-biter',position=q.beam.position,force='enemy'}}
  expect(q,#q.m.fence.names==1 and q.m.fence.names[1]=='qa-fence','the fences are '..serpent.line(q.m.fence.names))
  expect(q,contacts.player_defense(q.beam) and q.m.fence.collides,'a beam is no defense, or lets units through')
  local panel=build(s,'solar-panel',at(o,14,0))
  local _,cards=intel.wave_scan({cards={},defenses={}},q.scout,game.tick,o)
  expect(q,#cards==1 and cards[1].id==panel.unit_number,'a unit sees '..#cards..' buildings behind the fence')
  -- The healing wall gets back what it lost, and the prototype says so. On 2.0 the prototype says so too, and it does
  -- not (campaign/target_order).
  q.wall=build(s,'qa-mending-wall',at(o,-20,0))
  q.wall.damage(500,'enemy')
  q.wall_health=q.wall.health
  expect(q,q.wall.prototype.healing_per_tick==1,'healing_per_tick is '..tostring(q.wall.prototype.healing_per_tick))
  -- A turret in a force without players is not seen until it hit a unit.
  local inner=game.create_force('qa-inner')
  local hidden=build(s,'gun-turret',at(o,-14,-14),inner)
  local function seen() return #contacts.turrets(q.scout,30,64) end
  q.m.forces={players=#inner.players,before=seen()}
  contacts.fired(engagements.state(),hidden)
  q.m.forces.after=seen()
  expect(q,q.m.forces.before==0 and q.m.forces.after==1,'the scan shows '..q.m.forces.before..' and then '..q.m.forces.after..' turrets of a force without players')
  hidden.destroy()
end

function turrets.damaged(q,event)
  local row=q.rows[event.entity.unit_number]
  if not row then return end
  row.cause=event.cause and event.cause.name or 'none'
  row.first=row.first or event.tick
  if event.tick-row.first<WINDOW then row.total=row.total+event.final_damage_amount end
  if event.cause==row.turret then defences.hit(row.notes,nil,event) end
end

function turrets.died(q,event)
  if event.entity==q.beam then q.fell=true end
end

function turrets.update(q,tick)
  if tick==q.start+60 then
    q.m.wall_healed=q.wall.health-q.wall_health
    expect(q,script.active_mods.base:match('^2%.0%.') and q.m.wall_healed==0 or q.m.wall_healed>=50,
      'the wall healed '..q.m.wall_healed..' in 60 ticks')
    q.beam.die('enemy')
    expect(q,q.fell,'the death of a beam raises no event')
  end
  if tick<q.start+1800 then return end
  for _,row in pairs(q.rows) do
    local m,least=q.m.turrets[row.label],row.row[6]
    m.dealt,m.cause=round(row.total*60/WINDOW),row.cause
    m.learned=row.notes.reaches and row.notes.reaches[row.row[1]] and row.notes.reaches[row.row[1]].factor
    if not least or least==0 then expect(q,row.total<=0,row.label..' hurts the unit by '..m.dealt)
    else
      expect(q,row.expected>0 and m.dealt>=least*row.expected and m.dealt<=1.15*row.expected,row.label..' deals '..m.dealt..', not '..m.expected)
      expect(q,row.cause==row.row[1],row.label..': the damage comes from '..tostring(row.cause))
    end
  end
  local cannon=q.m.turrets['qa-cannon@33']
  expect(q,cannon.learned==1.25,'the longer reach of the shells was learned as '..tostring(cannon.learned))
  finish(q)
end

-- silent --------------------------------------------------------------------

-- The gate of defences.silent on both engines: what a gun shows that cannot fire.
local silent={limit=2400}
variants.silent=silent
local CUT,OVER=600,2100
-- Each gun, what it is given (nil: nothing), whether it stands on a dead line, and whether it must show a sign.
local GUNS={
  {'laser without a line','laser-turret',nil,false,true},
  {'laser on a dead line','laser-turret',nil,true,true},
  {'laser with power','laser-turret','power',false,false},
  {'laser cut off','laser-turret','power',false,true},
  {'gun without a magazine','gun-turret',nil,false,true},
  {'gun with magazines','gun-turret','firearm-magazine',false,false},
  {'flamethrower without oil','flamethrower-turret',nil,false,true},
  {'flamethrower with oil','flamethrower-turret','crude-oil',false,false}}

function silent.setup(q)
  local s=game.surfaces.nauvis
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  q.rows,q.signs,q.m.guns={},{},{}
  for name,value in pairs(defines.entity_status) do q.signs[value]=name end
  for i,row in ipairs(GUNS) do
    local o={x=1000,y=(i-4)*200}
    clear(s,o,-16,-16,40,16)
    local gun=s.create_entity{name=row[2],position=o,force='player',direction=defines.direction.east}
    local source
    if row[3]=='power' or row[4] then build(s,'substation',at(o,-6,0)) end
    if row[3]=='power' then
      source=build(s,'electric-energy-interface',at(o,-6,4))
      source.electric_buffer_size,source.power_production,source.energy=1e12,1e10,1e12
    elseif row[3]=='crude-oil' then gun.insert_fluid{name='crude-oil',amount=100}
    elseif row[3] then gun.insert{name=row[3],count=200} end
    local dummy=build(s,'qa-dummy',at(o,12,0),'enemy')
    dummy.commandable.set_command{type=defines.command.stop,ticks_to_wait=silent.limit,distraction=defines.distraction.none}
    local m={}
    q.m.guns[row[1]]=m
    q.rows[dummy.unit_number]={row=row,gun=gun,source=source,m=m}
  end
end

function silent.damaged(q,event)
  local row=q.rows[event.entity.unit_number]
  if not row or event.cause~=row.gun then return end
  row.m.last_hit=event.tick-q.start
  -- Hits by a gun that shows the sign: a laser that fires on from its store.
  if row.m.sign_at then row.m.after_sign=(row.m.after_sign or 0)+1 end
end

function silent.update(q,tick)
  local now=tick-q.start
  for _,row in pairs(q.rows) do
    if now==CUT and row.row[1]=='laser cut off' then row.source.destroy() end
    if defences.silent(row.gun) then row.m.sign_at=row.m.sign_at or now
    elseif row.m.sign_at then row.m.sign_at,row.m.flickers=nil,(row.m.flickers or 0)+1 end
    if now==CUT then row.m.sign_before,row.m.hit_before=row.m.sign_at~=nil,row.m.last_hit~=nil end
  end
  if now<OVER then return end
  for _,row in pairs(q.rows) do
    local m,label=row.m,row.row[1]
    m.shows=q.signs[row.gun.status] or 'nothing'
    m.energy=row.gun.energy
    expect(q,(m.sign_at~=nil)==row.row[5],label..' shows '..m.shows)
    if label=='laser cut off' then
      expect(q,not m.sign_before and m.hit_before,label..' showed a sign or did not fire before the cut')
      -- A wave takes the guns that fall silent within 600 ticks for its doing (campaign/wave_notes).
      expect(q,m.sign_at and m.sign_at-CUT<=600,label..' shows its sign too late')
      expect(q,m.last_hit<=CUT+60,label..' fires on')
    else expect(q,(m.last_hit~=nil)==not row.row[5],label..(m.last_hit and ' hurts the unit' or ' does not fire')) end
  end
  finish(q)
end

-- buildings -----------------------------------------------------------------

local buildings={limit=2400}
variants.buildings=buildings

local function fill(s,name,o,x1,y1,x2,y2)
  local tiles={}
  for x=o.x+x1,o.x+x2 do
    for y=o.y+y1,o.y+y2 do tiles[#tiles+1]={name=name,position={x,y}} end
  end
  s.set_tiles(tiles,false)
end
local function within(o,x1,y1,x2,y2) return {{o.x+x1,o.y+y1},{o.x+x2,o.y+y2}} end
local function walk(q,label,s,from,to)
  local unit=build(s,'small-biter',from,'enemy')
  unit.commandable.set_command{type=defines.command.go_to_location,destination=to,radius=2,distraction=defines.distraction.none}
  q.walks[label]={unit=unit,to=to}
end

function buildings.setup(q)
  local s=game.surfaces.nauvis
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do e.destroy() end
  q.walks={}
  local layers=walker.layers()

  -- The protected part stands in a line that ends beyond what the search looks at: the way leads through a
  -- wall beside it, and with nothing but it there is none.
  local o={x=1000,y=-2000}
  clear(s,o,-32,-48,64,48)
  build(s,'qa-aerial',at(o,10.5,.5))
  local core=build(s,'qa-aerial-core',at(o,10.5,.5))
  core.destructible=false
  local walls={}
  for y=-40,40 do if y<-5 or y>5 then walls[#walls+1]=build(s,'stone-wall',at(o,10.5,y+.5)) end end
  local unit=build(s,'small-biter',at(o,.5,.5),'enemy')
  local function way(price)
    return dig.way(s,unit.position,at(o,24.5,.5),{layers=layers,forces=contacts.hostile_forces(unit),price=function() return price end})
  end
  q.m.core={blocks=not s.can_place_entity{name='small-biter',position=at(o,13.5,3.5),force='enemy'},health=core.health}
  local found=way(20)
  q.m.core.way=found and #found
  expect(q,q.m.core.blocks,'an energy interface lets units through')
  expect(q,found and #found==1 and found[1].name=='stone-wall','the way in leads through '..serpent.line(found and found[1] and found[1].name))
  expect(q,way(1000)==nil,'there is a way in through the protected part')

  -- A plant among belts, and helpers.
  o={x=1000,y=-1600}
  clear(s,o,-64,-48,64,48)
  unit=build(s,'small-biter',o,'enemy')
  for i=0,39 do build(s,'transport-belt',at(o,6+i%10,2.5+math.floor(i/10))) end
  local plant=build(s,'qa-wind-plant',at(o,11.5,10.5))
  local helpers={}
  for i,name in ipairs{'qa-field-helper','qa-flag-helper','qa-box-helper'} do helpers[name]=build(s,name,at(o,-12.5,4*i-8)) end
  local _,cards=intel.wave_scan({cards={},defenses={}},unit,game.tick,at(o,-400,0))
  local by_id={}
  for _,card in ipairs(cards) do by_id[card.id]=card end
  local card=by_id[plant.unit_number]
  q.m.plant={rank=card and card.purpose_rank,is_building=plant.prototype.is_building,power=plant.power_production}
  expect(q,card and card.purpose_rank==5,'the wind plant is seen as '..serpent.line(q.m.plant))
  q.m.helpers={}
  for name,e in pairs(helpers) do
    q.m.helpers[name]={selectable=e.prototype.selectable_in_game,helper=contacts.helper(e)}
    -- The engine reads the field and the box. The flag alone changes nothing: a player can select what has only that.
    expect(q,contacts.helper(e)==(name~='qa-flag-helper') and (by_id[e.unit_number]==nil)==contacts.helper(e),
      name..' is '..(contacts.helper(e) and 'a helper' or 'a target'))
  end
  expect(q,not contacts.helper(plant),'the wind plant is a helper')
  -- The product hears of a hit on it.
  q.plant=plant
  plant.damage(5,'enemy')
  expect(q,q.struck,'no event tells of a hit on an energy interface')
  -- Which types are buildings to the game. Only measured.
  q.m.is_building={}
  for name,p in pairs(prototypes.entity) do
    if p.type:find('^simple%-entity') or p.type=='electric-energy-interface' then q.m.is_building[p.type]=p.is_building end
  end

  -- A building of 21 tiles, and one beside its centre.
  o={x=1000,y=-1200}
  clear(s,o,-64,-48,64,48)
  unit=build(s,'small-biter',at(o,-14,0),'enemy')
  local tower,aside=build(s,'qa-tower',at(o,.5,.5)),build(s,'qa-aside',at(o,-14,14))
  _,cards=intel.wave_scan({cards={},defenses={}},unit,game.tick,at(o,-400,0))
  by_id={}
  for _,row in ipairs(cards) do by_id[row.id]=row end
  local function place(e) return {name=e.name,position=e.position,surface=s.name} end
  for label,e in pairs{tower=tower,aside=aside} do
    local _,looked=contacts.look(unit,{id=e.unit_number,position=e.position})
    q.m[label]={card=by_id[e.unit_number]~=nil,looked=looked==e,found=seen_turret.find(e.unit_number,place(e))==e}
  end
  expect(q,q.m.tower.card and q.m.tower.looked and q.m.tower.found,'the large building is not found again: '..serpent.line(q.m.tower))
  found=dig.way(s,unit.position,tower.position,{layers=layers,forces=contacts.hostile_forces(unit),price=function() return 20 end})
  expect(q,found and #found==0,'the way to the large building leads through another')

  -- Three walks of 56 tiles: over grass, through a wood that bars nobody, and through one that does.
  q.m.woods={}
  for i,name in ipairs{'open','qa-soft-tree','tree-01'} do
    o={x=1000,y=-900+i*100}
    clear(s,o,-16,-32,80,32)
    if name~='open' then
      for x=0,48,2 do for y=-14,14,2 do build(s,name,at(o,x+.5,y+.5),'neutral') end end
      build(s,'qa-rock-helper',at(o,24,4),'neutral')
    end
    local line={at(o,0,0),at(o,48,0)}
    q.m.woods[name]=round(woods.slowness(line))
    walk(q,name,s,at(o,-4,.2),at(o,52,.2))
  end
  expect(q,q.m.woods['qa-soft-tree']==1 and q.m.woods['tree-01']>3,'the woods count '..serpent.line(q.m.woods))

  -- A river without an end, first without and then with a ford. It is 28 tiles wide: the search for ways looks at the
  -- centres of cells of 16 tiles.
  o={x=1000,y=0}
  clear(s,o,-96,-160,128,160)
  fill(s,'deepwater',o,20,-160,47,159)
  local from,to=at(o,-10,0),at(o,60,0)
  local before=route.find(from,to,{},0)
  fill(s,'water-shallow',o,20,-6,47,5)
  local ford,river=within(o,21,-5,46,4),within(o,21,20,46,40)
  local function bars(area) return s.count_tiles_filtered{area=area,collision_mask=layers} end
  q.m.ford={before=before~=nil,after=route.find(from,to,{},0)~=nil,bars=bars(ford),river=bars(river),
    water=s.count_tiles_filtered{area=ford,collision_mask='water_tile'},tile=s.get_tile(o.x+25,o.y).name}
  expect(q,not q.m.ford.before and q.m.ford.after,'the ways over the river are '..serpent.line(q.m.ford))
  expect(q,q.m.ford.bars==0 and q.m.ford.river>0 and q.m.ford.water>0,'the tiles that bar a unit are '..serpent.line(q.m.ford))
  walk(q,'ford',s,from,to)
end

function buildings.damaged(q,event)
  if event.entity==q.plant then q.struck=true end
end

function buildings.update(q,tick)
  local left=0
  for label,row in pairs(q.walks) do
    if not row.ticks then
      left=left+1
      local p=expect(q,row.unit.valid,'the unit of the walk '..label..' is gone') and row.unit.position or row.to
      if (p.x-row.to.x)^2+(p.y-row.to.y)^2<=16 then row.ticks=tick-q.start end
    end
  end
  if left>0 and tick<q.start+buildings.limit-60 then return end
  q.m.ticks={}
  for label,row in pairs(q.walks) do q.m.ticks[label]=row.ticks or 'never' end
  local open,soft=q.walks.open.ticks,q.walks['qa-soft-tree'].ticks
  expect(q,open and soft and soft<=1.2*open,'the walks take '..serpent.line(q.m.ticks))
  expect(q,q.walks.ford.ticks,'the unit does not wade through the ford')
  finish(q)
end

-- recipes -------------------------------------------------------------------

local recipes={limit=3600}
variants.recipes=recipes

function recipes.setup(q)
  local force=game.forces.player
  local graph=prototypes.mod_data['fed-nauvis-counter-supply'].data
  q.m.rules=#graph.rules
  expect(q,q.m.rules>5000,'the graph kept '..q.m.rules..' rules')
  force.enable_all_recipes()
  tech.invalidate()
end

-- The graph is worked out, asked again within the ticks it holds, and worked out again after them.
function recipes.update(q,tick)
  local label=({[60]='first',[420]='kept',[3300]='again'})[tick-q.start]
  if not label then return end
  local profiler=helpers.create_profiler()
  local answered=tech.has_answer('physical')
  profiler.stop()
  log{'','AWKWARD-TIME ',label,' ',profiler}
  q.m[label]=answered
  expect(q,answered,'nobody can build anything but guns')
  if label=='again' then finish(q) end
end

-- events --------------------------------------------------------------------

local function current()
  local q=storage.qa_awkward
  if q and not q.done then return q,variants[q.variant] end
end

-- The product's handler goes on and the scenario listens after it.
for name,key in pairs{on_entity_damaged='damaged',on_entity_died='died'} do
  local id=defines.events[name]
  local product,filters=script.get_event_handler(id),script.get_event_filter(id)
  script.on_event(id,function(event)
    product(event)
    local q,row=current()
    if q and row[key] then row[key](q,event) end
  end,filters)
end

-- The mod itself has the handler of every 15 ticks.
script.on_nth_tick(1,function(event)
  local name=script.test_arg
  if not name or event.tick<60 then return end
  local q=storage.qa_awkward
  if not q then
    local row=assert(variants[name],NAME..': unknown variant '..tostring(name))
    q={variant=name,start=event.tick,m={},failures={}}
    storage.qa_awkward=q
    row.setup(q)
    return
  end
  if q.done then return end
  variants[q.variant].update(q,event.tick)
  if not q.done and event.tick-q.start>=variants[q.variant].limit then
    expect(q,false,'timed out')
    finish(q)
  end
end)
