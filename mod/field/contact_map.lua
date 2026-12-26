local observations = {}
local weapons=require('compat.weapons')
local defences=require('compat.defences')
local units=require('campaign.brood_units')
local walker=require('field.walker')
local origin_sight = 36
local families=require("compat.enemy_families")

local function distance2(a,b)
  local x, y = a.x-b.x, a.y-b.y
  return x*x+y*y
end

function observations.sector(position)
  return "nauvis/"..math.floor(position.x/32)..","..math.floor(position.y/32)
end

-- The forces of the enemy and of nobody, read once in a tick: who asks for them asks thousands of times a second, and
-- the game makes a new object each time.
local read_of,forces_tick,enemy_force,neutral_force
local function sides()
  if read_of~=game or forces_tick~=game.tick then
    local forces=game.forces
    read_of,forces_tick,enemy_force,neutral_force=game,game.tick,forces.enemy,forces.neutral
  end
  return enemy_force,neutral_force
end

function observations.is_nest(n)
  return n and n.valid and families.is_nest(n.name) and n.force == sides() and
    n.surface.name == "nauvis"
end

-- The nest may act: one of the enemy that lives, where animals fight.
function observations.acts(n)
  if not (observations.is_nest(n) and n.active) then return false end
  local surface=n.surface
  return not surface.peaceful_mode and not surface.no_enemies_mode
end

-- The air a nest stands in: the most polluted of the 3x3 chunks around its own.
-- A spawner absorbs the pollution of its own chunk, which then reads 0 while
-- the plume stands next to it. A read 32 tiles off lands in the next chunk.
-- Nil on a surface without pollution. Given the tick of a look, a nest reads its
-- nine chunks once in that tick, however often it is asked (ruling R13). Pollution
-- does not change while a tick's handlers run.
local read_tick,read_air
function observations.air(n,tick)
  if not tick then
    local _,most=observations.air_source(n)
    return most
  end
  if tick~=read_tick then read_tick,read_air=tick,{} end
  local id=n.unit_number
  local value=read_air[id]
  if value==nil then
    local _,most=observations.air_source(n)
    value=most or false
    read_air[id]=value
  end
  return value or nil
end

-- Where that air comes from: the centre of the most polluted of the 3x3 chunks
-- and its reading, the first in row order (north-west first) on a tie. Nil on a
-- surface without pollution.
function observations.air_source(n)
  local surface,p=n.surface,n.position
  if not surface.get_pollution then return end
  local source,most
  for dy=-32,32,32 do
    for dx=-32,32,32 do
      local x,y=p.x+dx,p.y+dy
      local reading=surface.get_pollution{x=x,y=y}
      if not most or reading>most then
        source,most={x=math.floor(x/32)*32+16,y=math.floor(y/32)*32+16},reading
      end
    end
  end
  return source,most
end

-- The force fights the other one.
local function fights(own, other)
  local _,neutral=sides()
  return own ~= other and other ~= neutral and not own.get_friend(other) and not own.get_cease_fire(other)
end

-- The enemy fights the force of the entity. Every shot of a battle asks, so each force is looked at once in a tick, by its
-- number: the objects of the forces are made anew whenever they are read.
local asked_tick,asked=-1
local function opposed(e)
  if asked_tick~=game.tick then asked_tick,asked=game.tick,{} end
  local index=e.force_index
  if asked[index]==nil then asked[index]=fights(sides(),e.force) end
  return asked[index]
end

function observations.hostile(observer, target)
  if not (target and target.valid and target.surface == observer.surface and target.destructible
      and target.health and target.health > 0) then return false end
  return fights(observer.force, target.force)
end

-- The force belongs to players: the player force, or one that has players, away or not. What the enemy goes for and what
-- counts as their land is theirs. Other hostile forces, a mod's ruins for example, are a danger or stand in the way,
-- never a target.
function observations.of_players(force) return force==game.forces.player or #force.players>0 end

-- The observer may take the entity for a target.
function observations.prey(observer, target)
  return observations.hostile(observer, target) and observations.of_players(target.force)
end

-- A turret, wall or gate of a force hostile to the enemy, standing or dying:
-- its loss is a breach (spec 5.2.6).
local line={turret=true,['ammo-turret']=true,['electric-turret']=true,['fluid-turret']=true,wall=true,gate=true}
function observations.player_defense(e) return line[defences.line_type(e)] and opposed(e) or false end

function observations.at_nest(nest, target)
  return observations.hostile(nest, target) and distance2(nest.position,target.position) <= origin_sight^2
end

-- A saturated circular query returns the first native matches. Sample each
-- quarter of the same view before ranking, with a fixed extra read budget.
local function visible_entities(observer,radius,types,limit,forces)
  local origin=observer.position
  local surface=observer.surface
  local first=surface.find_entities_filtered{position=origin,radius=radius,type=types,force=forces,limit=limit}
  if #first<limit then return first end
  local united,seen={},{}
  local function add(found)
    for _,entity in ipairs(found) do
      local id=entity.unit_number
      if id and not seen[id] and distance2(origin,entity.position)<=radius^2 then
        seen[id]=true
        united[#united+1]=entity
      end
    end
  end
  for x=-1,1,2 do
    for y=-1,1,2 do
      local corner={x=origin.x+x*radius,y=origin.y+y*radius}
      local area={{math.min(origin.x,corner.x),math.min(origin.y,corner.y)},
        {math.max(origin.x,corner.x),math.max(origin.y,corner.y)}}
      add(surface.find_entities_filtered{area=area,type=types,force=forces,limit=math.ceil(limit/4)})
    end
  end
  add(first)
  united.saturated=true
  return united
end

local industries=weapons.facilities
local line_types=weapons.defenses
local weapon_class={["ammo-turret"]="G",["electric-turret"]="L",["fluid-turret"]="F"}
local cover_code={G=1,L=2,F=3,W=4}

-- One look: where the observer stands, and what it finds out once about all it sees: which forces it fights, by
-- their index, and what each kind of building is, by its name. A dense base shows a hundred buildings of a few kinds to
-- every look, and each question to the game takes its time. It holds for the look alone.
function observations.look_from(observer,sight)
  local p=observer.position
  return {x=p.x,y=p.y,far=sight^2,surface=observer.surface,force=observer.force,foes={},owners={},kinds={}}
end

-- The look shows the building as one of a force the observer fights (observations.hostile). A search of the
-- observer's own surface found it in this tick.
function observations.in_look(look,e)
  local p=e.position
  if (look.x-p.x)^2+(look.y-p.y)^2>look.far or not (e.valid and e.destructible) then return false end
  local health,force=e.health,e.force
  if not health or health<=0 then return false end
  local index=force.index
  if look.foes[index]==nil then look.foes[index]=fights(look.force,force) end
  return look.foes[index]
end

-- The building of a look belongs to players (observations.of_players).
function observations.owned_in(look,e)
  local force=e.force
  local index=force.index
  if look.owners[index]==nil then look.owners[index]=observations.of_players(force) end
  return look.owners[index]
end

-- What a kind of building is. objective: is_objective; target: one that is no part of a defence and that a player can
-- select. fires: it is a turret that has to do with units, and not one that covers all the country alike.
-- special: a turret whose weapon counts by itself, a foreign emplacement for example. idle: neither a turret nor a
-- part of a wall.
function observations.kind_of(look,e)
  local name=e.name
  local kind=look.kinds[name]
  if not kind then
    local p,line=weapons.of(e),defences.line_type(e)
    local wall=line=='wall' or line=='gate'
    kind={type=e.type,profile=p,wall=wall,idle=not (p.stationary or wall),
      objective=observations.is_objective(e),target=observations.role(line)~='defense' and not observations.helper(e),
      fires=p.offensive and defences.reaches_units(name) and not defences.beyond(name,defences.wave_reach),
      special=not wall and p.class~='gun' and p.class~='laser' and p.class~='flame',near=p.min_range^2,round=p.turn_range>=1}
    look.kinds[name]=kind
  end
  return kind
end

-- A building as the front key reads it: far is the square of its reach.
local function row_of(look,e)
  local kind,p=observations.kind_of(look,e),e.position
  local row={kind=kind,position=p,x=p.x,y=p.y,id=e.unit_number or e}
  if kind.fires then
    row.quality=e.quality and e.quality.range_multiplier
    local reach=weapons.walker_reach(kind.profile,row.quality)
    row.far=reach*reach
  end
  if not kind.round then row.facing=e.direction end
  return row
end

-- The turrets and walls of the list, each once.
function observations.cover_rows(look,list)
  local rows,seen={},{}
  for _,e in ipairs(list) do
    if not observations.kind_of(look,e).idle then
      local row=row_of(look,e)
      if not seen[row.id] then rows[#rows+1],seen[row.id]=row,true end
    end
  end
  return rows
end

-- Whether a unit at the point stands in the fire of the turret (weapons.arc). Asked for every turret of a look and every
-- building in it, so the distance is worked out in place.
local function fires_at(row,p)
  local kind,dx,dy=row.kind,p.x-row.x,p.y-row.y
  local d=dx*dx+dy*dy
  if row.far<=0 or d>row.far or d<kind.near then return false end
  return kind.round or weapons.arc(kind.profile,row.position,row.facing,p,row.quality)
end

-- The class in which a gun over a building counts, or none and true for a special weapon, which counts alone.
local function class_of(profile,kind)
  local plain=profile.class=='gun' or profile.class=='laser' or profile.class=='flame'
  if not plain and (profile.known or not weapon_class[kind]) then return nil,true end
  return weapon_class[kind],false
end

-- The one scale of risk, for what stands near and for what a scout makes out from afar: up to three guns of each class and
-- every special weapon over the building, a wall beside it, the water and up to three guns on the way, and one more
-- where the look may not show everything.
local function risk_of(counts,special,wet,approach,partial)
  return counts.G+counts.L+counts.F+counts.W+special+wet+math.min(3,approach)+(partial and 1 or 0)
end

-- The sightings of turrets that cover a building count in their classes. Returns the special weapons among them.
local function count_covering(counts,covering)
  local special=0
  for _,turret in ipairs(covering) do
    local class,alone=class_of(weapons.profile(prototypes.entity[turret.name],turret.name,turret.type),turret.type)
    if alone then special=special+1 elseif class then counts[class]=math.min(3,counts[class]+1) end
  end
  return special
end

-- The three places on the straight way between two points at which a look reads it, and how many lie in water.
local function samples(from,goal)
  local list={}
  for i=1,3 do list[i]={x=from.x+(goal.x-from.x)*i/4,y=from.y+(goal.y-from.y)*i/4} end
  return list
end
local function wet_places(surface,places)
  local wet=0
  for _,p in ipairs(surface.get_tile and places or {}) do
    if walker.barred(surface.get_tile(math.floor(p.x),math.floor(p.y))) then wet=wet+1 end
  end
  return wet
end

-- Estimate nominal coverage from a direct sighting. Magazine contents, power
-- and targets beyond the observer's view are not queried. Coverage is the
-- fire a walking unit meets, so vanilla artillery covers nothing.
-- The rows of the turrets and walls in view serve all targets of one look (cover_rows): a dense line takes
-- milliseconds to read. partial: the look may not show everything. The sightings given beside them are of turrets beyond
-- the view that cover the target: they count for its risk and its guns, and not for the key, which tells what stands in view.
function observations.front_in(look,target,rows,partial,covering)
  local goal=row_of(look,target)
  local counts={G=0,L=0,F=0,W=0}
  local layout,route_layout,extra,guns,approach_guns=0,0,0,0,0
  local at=goal.position
  local approach=samples(look,at)
  local details={}
  for i=goal.kind.idle and 1 or 0,#rows do
    local row=i==0 and goal or rows[i]
    local kind=row.kind
    local dx,dy=row.x-goal.x,row.y-goal.y
    local detailed,beside=kind.special,kind.wall and dx*dx+dy*dy<=8^2
    if (kind.fires or detailed or beside) and (i==0 or row.id~=goal.id) then
      local p=kind.profile
      -- A foreign emplacement with an unknown weapon is named only by its
      -- delivery platform. Never interpret its supply as a firing mechanism.
      if detailed then
        local detail=details[p.class] or {count=0,mask=0}
        details[p.class]=detail
        detail.count=detail.count+1
        if not kind.round then
          local bit=2^(row.facing or 0)
          if math.floor(detail.mask/bit)%2==0 then detail.mask=detail.mask+bit end
        end
      end
      local goal_covered=kind.fires and fires_at(row,at)
      local class
      if beside then class='W'
      elseif goal_covered then
        guns=guns+1
        local special
        class,special=class_of(p,kind.type)
        if special then extra=extra+1 end
      end
      local covers_route=false
      if kind.fires and not goal_covered then
        for _,sample in ipairs(approach) do
          if fires_at(row,sample) then
            approach_guns=approach_guns+1
            covers_route=true
            break
          end
        end
      end
      if class then
        counts[class]=class=='W' and 1 or math.min(3,counts[class]+1)
      end
      if row~=goal and (class or detailed or covers_route) then
        -- Coarse relative positions allow a repaired replacement in the same
        -- layout to be compared. Moving a covering turret can start a new trial.
        local x=math.floor(dx/6+.5)+16
        local y=math.floor(dy/6+.5)+16
        local code=cover_code[class] or (not detailed and cover_code[weapon_class[kind.type]]) or 5
        if detailed then for i=1,#p.class do code=(code*31+p.class:byte(i))%251 end end
        local cell=((code*32+x)*32+y)*16+(row.facing or 0)
        if class or detailed then layout=(layout+cell*cell)%16777213 end
        if covers_route then route_layout=(route_layout+cell*cell)%16777213 end
      end
    end
  end
  local tags={}
  for class,row in pairs(details) do
    tags[#tags+1]='|'..class..'='..row.count..(row.mask~=0 and string.format('@%x',row.mask) or '')
  end
  table.sort(tags)
  local wet=wet_places(look.surface,approach)
  local terrain=look.surface.get_tile and 'T'..wet or ''
  local key=string.format('G%dL%dF%dW%d%s%s%s%s%s',counts.G,counts.L,counts.F,counts.W,terrain,
    route_layout>0 and string.format('R%x',route_layout) or '',
    layout>0 and string.format('P%x',layout) or '',table.concat(tags),partial and '+' or '')
  if covering then extra,guns=extra+count_covering(counts,covering),guns+#covering end
  return key,risk_of(counts,extra,wet,approach_guns,partial),guns,approach_guns
end

-- The parts of a railway, by their types: the rails on which a train meets units on the ground, and with them those of Elevated Rails
-- and what carries them. The engine knows all of them, also without that mod.
observations.ground_rails={"straight-rail","curved-rail-a","curved-rail-b","half-diagonal-rail",
  "legacy-straight-rail","legacy-curved-rail","rail-ramp"}
observations.rails={"elevated-straight-rail","elevated-curved-rail-a","elevated-curved-rail-b","elevated-half-diagonal-rail","rail-support"}
for _,kind in ipairs(observations.ground_rails) do table.insert(observations.rails,kind) end
local objectives={radar=true}
for _,types in ipairs{industries,line_types} do
  for _,kind in ipairs(types) do objectives[kind]=true end
end

-- Whether the kind of the entity is a building, read once: prototypes never change while a map runs.
local buildings={}
local function is_building(entity)
  local name=entity.name
  if buildings[name]==nil then buildings[name]=entity.prototype and entity.prototype.is_building or false end
  return buildings[name]
end

function observations.is_objective(entity)
  return entity and entity.valid and entity.unit_number and (objectives[entity.type] or is_building(entity))
end

-- The unit fights the force of the building, which its hit may just have
-- destroyed.
function observations.strikes(unit,target)
  return observations.is_objective(target) and fights(unit.force,target.force) or false
end

function observations.role(kind)
  if kind=='radar' then return 'surveillance' end
  if weapons.facility_roles[kind] then return weapons.facility_roles[kind] end
  return objectives[kind] and 'defense' or 'infrastructure'
end

local helpers={}
-- A building nobody can select. Mods hide such helpers in their machines, for power or an effect: what a
-- player cannot point at is no target, the machine around it is one.
function observations.helper(e)
  local known=helpers[e.name]
  if known==nil then
    local p=e.prototype
    known=p~=nil and weapons.hidden(p)
    helpers[e.name]=known
  end
  return known
end

-- The role of the building: a fence is a defence like a wall.
function observations.role_of(e) return observations.role(defences.line_type(e)) end

-- The forces that the unit fights.
local function hostile_forces(observer)
  local forces,own={},observer.force
  for _,force in pairs(game.forces) do
    if fights(own,force) then forces[#forces+1]=force end
  end
  return forces
end

observations.hostile_forces=hostile_forces

-- Those of them that belong to players: whose buildings are targets.
local function player_forces(observer)
  local forces={}
  for _,force in ipairs(hostile_forces(observer)) do
    if observations.of_players(force) then forces[#forces+1]=force end
  end
  return forces
end

observations.player_forces=player_forces
-- The parts of a fence that a look counts at most, and the power plants of mods that it finds.
local fences_read,plants_read=48,12

-- The types that come last among them: a factory has more belts than anything else, and they hide the rest.
local belts={['transport-belt']=true,['underground-belt']=true,splitter=true,['lane-splitter']=true,loader=true,
  ['loader-1x1']=true,['linked-belt']=true}
local belt_types,sparse_types

-- The other building types without the belts, and the belts. Prototypes never change while a map runs.
local function other_types()
  local types,plants=weapons.other_building_types()
  if not sparse_types and #types>0 then
    belt_types,sparse_types={},{}
    for _,kind in ipairs(types) do table.insert(belts[kind] and belt_types or sparse_types,kind) end
  end
  return sparse_types,belt_types,plants
end

-- The other buildings of players in view, twelve at most, the belts last, and on top of them the fences there and the
-- power plants of mods: those do not take the places of the others. The plants are looked for by their names,
-- else a mod's wind turbine drowns among belts and pipes.
function observations.infrastructure(observer,radius)
  local types,last,plants=other_types()
  if not types then return {} end
  local forces=player_forces(observer)
  if #forces==0 then return {} end
  local fences,beside=defences.fences(),0
  if fences[1] then
    beside=observer.surface.count_entities_filtered{position=observer.position,radius=radius,name=fences,force=forces,limit=fences_read}
  end
  local found=plants[1] and observer.surface.find_entities_filtered{position=observer.position,radius=radius,name=plants,force=forces,limit=plants_read} or {}
  local listed,left={},12+beside+#found
  for _,e in ipairs(found) do listed[e.unit_number]=true end
  for _,kinds in ipairs{types,last} do
    if left>0 and kinds[1] then
      local others=visible_entities(observer,radius,kinds,left,forces)
      left=left-#others
      found.saturated=others.saturated
      for _,e in ipairs(others) do
        if not listed[e.unit_number] then found[#found+1]=e end
      end
    end
  end
  return found
end

-- Whether the force defends itself: one of players, or one whose turret hit a unit once (storage.fed_combat.fought).
-- Mods keep turrets that are only part of a machine in forces of their own.
local function defends(force)
  local fought=storage.fed_combat and storage.fed_combat.fought
  return fought and fought[force.index] or observations.of_players(force)
end

-- A turret hit a unit: from now on its force counts as one that defends itself. Each force is asked once in a tick.
local fired_tick,fired=-1
function observations.fired(s,turret)
  if not (s and turret and turret.valid and observations.player_defense(turret)) then return end
  if fired_tick~=game.tick then fired_tick,fired=game.tick,{} end
  local index=turret.force_index
  if fired[index] then return end
  fired[index]=true
  if not defends(turret.force) then
    s.fought=s.fought or {}
    s.fought[index]=true
  end
end

-- Turrets are read by their own query of hostile turrets, so a view crowded
-- with walls, poles and machines cannot hide them. A query that fills its
-- limit is blind: it cannot show that no other turret stands in view.
function observations.turrets(observer,radius,limit)
  local forces={}
  for _,force in ipairs(hostile_forces(observer)) do
    if defends(force) then forces[#forces+1]=force end
  end
  if #forces==0 then return {} end
  local found=observer.surface.find_entities_filtered{position=observer.position,radius=radius,
    type=weapons.turrets,force=forces,limit=limit}
  found.blind=#found>=limit or nil
  return found
end

local wall_types,standing_types={'wall','gate'},{}
for _,kind in ipairs(weapons.targets) do
  if kind~='wall' and kind~='gate' then standing_types[#standing_types+1]=kind end
end

-- What a look shows: machines, poles, guns and radar, 48 at most, as many walls and gates, and the other
-- buildings. The walls have a search of their own, else a double wall takes all places and hides the drills
-- behind it from everyone who stands there. It is saturated once one of the searches may not show everything.
function observations.scout_contacts(unit,sight)
  local seen=visible_entities(unit,sight,standing_types,48)
  for _,list in ipairs{visible_entities(unit,sight,wall_types,48),observations.infrastructure(unit,sight)} do
    for _,e in ipairs(list) do seen[#seen+1]=e end
    seen.saturated=seen.saturated or list.saturated
  end
  return seen
end

local works={}
for _,kind in ipairs(weapons.facilities) do
  if kind~='electric-pole' then works[#works+1]=kind end
end
-- The poles of a power line that a far look counts at most.
local poles_read=16

-- How many walls, gates and fences of the forces stand around the place, the limit at most.
local function walls_around(surface,p,radius,forces,limit)
  local count=surface.count_entities_filtered{position=p,radius=radius,type=wall_types,force=forces,limit=limit}
  local fences=defences.fences()
  if fences[1] and count<limit then
    count=count+surface.count_entities_filtered{position=p,radius=radius,name=fences,force=forces,limit=limit-count}
  end
  return count
end

-- The buildings of players that a scout makes out from afar: machines, power, labs and roboports, 48 at most, with the power
-- plants of mods and the poles of a power line on top of them. No belts, small poles or walls: of those it tells
-- whose it saw, if any (walls_of). Like a look at what is near it is partial once it holds 48 things.
function observations.far_buildings(observer,radius)
  local forces=player_forces(observer)
  if #forces==0 then return {} end
  local found=visible_entities(observer,radius,works,48,forces)
  local _,_,plants=other_types()
  for _,row in ipairs{{plants or {},plants_read},{weapons.line_poles(),poles_read}} do
    local names,limit=row[1],row[2]
    for _,e in ipairs(names[1] and observer.surface.find_entities_filtered{position=observer.position,radius=radius,name=names,force=forces,limit=limit} or {}) do
      found[#found+1]=e
    end
  end
  local walls=found[1] and walls_around(observer.surface,observer.position,radius,forces,48) or 0
  found.walls_of,found.partial=walls>0 and forces or nil,#found+walls>=48
  return found
end

-- What a building seen from afar risks, by the sightings of the turrets that cover it and of the others on the
-- straight way there, and by the look that shows it (far_buildings).
function observations.far_risk(observer,goal,covering,approach,look)
  local counts={G=0,L=0,F=0,W=0}
  local special=count_covering(counts,covering)
  if look.walls_of then counts.W=walls_around(observer.surface,goal,8,look.walls_of,1) end
  return risk_of(counts,special,wet_places(observer.surface,samples(observer.position,goal)),#approach,look.partial)
end

-- A building stands on a card's spot within a tile of its position.
local spot=1
function observations.on_spot(a,b) return distance2(a,b)<=spot^2 end

-- Whether the unit sees the card's spot, and then the card's building if it stands
-- there. The spot itself is looked at: a crowded scan does not show every building.
function observations.look(unit,card)
  if distance2(card.position,unit.position)>(units.sight(unit)-spot)^2 then return false end
  for _,e in ipairs(unit.surface.find_entities_filtered{position=card.position,radius=spot}) do
    if e.unit_number==card.id then return true,e end
  end
  return true
end

-- The unit sees the card's spot, and the card's building is not there.
function observations.vanished(unit,card)
  local seen,building=observations.look(unit,card)
  return seen and not building
end

-- What stands around the place of the types, and of the fences, and belongs to a force that the enemy fights. The game
-- picks them out, so that nobody asks each wall of a long line for its force.
function observations.line_at(surface,p,radius,types)
  local forces=hostile_forces{force=game.forces.enemy}
  if not forces[1] then return {} end
  local found,fences=surface.find_entities_filtered{position=p,radius=radius,type=types,force=forces},defences.fences()
  for _,e in ipairs(fences[1] and surface.find_entities_filtered{position=p,radius=radius,name=fences,force=forces} or {}) do found[#found+1]=e end
  return found
end

-- The unit sees a wall or gate stand in the hole again.
local in_hole=.75
function observations.closed(unit,p)
  if distance2(p,unit.position)>units.sight(unit)^2 then return false end
  return observations.line_at(unit.surface,p,in_hole,{'wall','gate'})[1]~=nil
end

-- The other turrets the unit sees standing within 3 tiles of a dead defense, as a set of
-- unit numbers: they are not rebuilt there (only a player's can match a sighting).
observations.breach_spot=3
function observations.standing_at(dead,unit)
  local near,sight={},units.sight(unit)
  for _,e in ipairs(dead.surface.find_entities_filtered{position=dead.position,radius=observations.breach_spot,type=weapons.turrets}) do
    if e~=dead and e.valid and distance2(e.position,unit.position)<=sight^2 then near[e.unit_number]=true end
  end
  return near
end

-- Objectives within 24 tiles of each other stand together. A building with at most
-- two others beside it may be a decoy (spec 5.7.6): a spot where a wave found no more
-- is a lure.
local together,lure_radius=24,32
observations.decoys=2
function observations.together(a,b) return distance2(a,b)<=together^2 end

-- The cards, by id, that stand unguarded, with at most two others beside them, within 32
-- tiles of a lure, and those of them that stand alone near one where a wave found nothing else.
function observations.lured(cards,lures)
  local function company(card)
    local others=0
    for _,other in ipairs(cards) do
      if other~=card and observations.together(card.position,other.position) then others=others+1 end
    end
    return others
  end
  local set,alone={},{}
  for _,card in ipairs(cards) do
    local near,lone=false,false
    for _,lure in ipairs(card.guns==0 and lures or {}) do
      if distance2(card.position,lure.position)<=lure_radius^2 then near,lone=true,lone or not lure.company end
    end
    local others=near and company(card)
    if near and others<=observations.decoys then set[card.id],alone[card.id]=true,lone and others==0 or nil end
  end
  return set,alone
end

-- The building of players nearest to the place, no farther off than the radius, that a wave of the nest may be sent at:
-- one that a player can select and that is no part of a defence. A machine goes before a radar or a pole, those before a pipe or a chest, and a belt is none. Ties go to the lower unit number.
function observations.building_near(nest,p,radius)
  local surface,forces=nest.surface,player_forces(nest)
  if not forces[1] then return end
  local look=observations.look_from({position=p,surface=surface,force=nest.force},radius)
  local best,nearest
  for _,types in ipairs{works,{'radar','electric-pole'},(other_types())} do
    for _,e in ipairs(surface.find_entities_filtered{position=p,radius=radius,type=types,force=forces}) do
      local d,kind=distance2(e.position,p),observations.kind_of(look,e)
      if kind.objective and kind.target and (not best or d<nearest or d==nearest and e.unit_number<best.unit_number)
          and observations.in_look(look,e) then best,nearest=e,d end
    end
    if best then return best end
  end
end

-- Every sighting is ordered the same way: lures last, then observed risk, then
-- purpose, then squared distance from the viewpoint, then id. A card without
-- observed risk (a reported hit, an old save, a changed ruleset) follows the
-- observed ones.
function observations.rank_sighting(a,b)
  if a.lure~=b.lure then return b.lure~=nil end
  if (a.risk==nil)~=(b.risk==nil) then return b.risk==nil end
  if a.risk~=b.risk then return a.risk<b.risk end
  if a.purpose_rank~=b.purpose_rank then return a.purpose_rank>b.purpose_rank end
  if a.distance~=b.distance then return a.distance<b.distance end
  return a.id<b.id
end

return observations
