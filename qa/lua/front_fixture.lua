-- Native map and unit-group services shared by the Lua front scenarios.
local live=dofile((qa_dir or 'qa/lua')..'/live_object.lua')
local rules=dofile((qa_dir or 'qa/lua')..'/engine_rules.lua')
-- The engine's count of a table.
function table_size(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
return function()
  local enemy={index=2,get_friend=function() return false end,get_cease_fire=function() return false end,
    get_evolution_factor=function() return 0 end}
  local function unseen() return false end
  -- A force without research and without radars.
  local player={index=1,players={},recipes={['firearm-magazine']={enabled=true}},is_chunk_visible=unseen,
    get_ammo_damage_modifier=function() return 0 end,get_gun_speed_modifier=function() return 0 end,get_turret_attack_modifier=function() return 0 end}
  local map={name='nauvis',index=1,count_tiles_filtered=function() return 0 end,find_tiles_filtered=function() return {} end,entity_prototype_collides=function() return false end,get_chunks=function() return setmetatable({valid=true},{__call=function() end}) end,get_random_chunk=function() end,
    is_chunk_generated=function() return true end,
    get_tile=function() return {name='grass-1',collides_with=function() return false end} end,
    find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end}
  -- The vanilla unit group settings (data/base/prototypes/map-settings.lua).
  game={forces={enemy=enemy,neutral={index=3,is_chunk_visible=unseen},player=player},tick=0,surfaces={nauvis=map},connected_players={player},is_multiplayer=function() return false end,
    map_settings={unit_group={min_group_radius=5,max_group_radius=30,min_group_gathering_time=3600,max_group_gathering_time=36000,
      max_unit_group_size=200},path_finder={max_steps_worked_per_tick=1000,max_work_done_per_tick=8000,
        max_clients_to_accept_any_new_request=10,max_clients_to_accept_short_new_request=100}}}
  -- What the data stage reads of the base game's gun turret and its first magazine (turret_priors).
  local priors={data={turrets={},kinds={},made={['firearm-magazine']={'firearm-magazine'}},magazines={}}}
  -- A turret that fires the magazine, or one of the damage given.
  local function loads(name,cooldown,amount)
    priors.data.magazines[name]={{item='firearm-magazine',hits={{amount=amount or 5,type='physical'}},cooldown=cooldown,category='bullet'}}
  end
  loads('gun-turret',6)
  prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}},mod_data={['fed-turret-priors']=priors}}
  -- The values Factorio 2.0.77 and 2.1.25 report.
  defines={compound_command={return_last=2},moving_state={stale=0,moving=1,adaptive=2,stuck=3},command={attack=1,go_to_location=2,compound=3,group=4,attack_area=5,wander=6,build_base=7,flee=8,stop=9},
    distraction={none=0,by_enemy=1,by_anything=3,by_damage=4},entity_status={working=1}}
  storage={fed_generation=1,fed_link={roles={operation='ready',tactic='ready'},session='s',world='w',
    seq=0,pending={},host_port=10}}
  local packets={}
  helpers={table_to_json=function(p) packets[#packets+1]=p return tostring(#packets) end,
    json_to_table=function(k) return packets[tonumber(k)] end}
  local world={}
  -- The entities a spec places itself, as a list or by unit number. The
  -- turrets of these scenarios are book sightings: none stands in this world
  -- unless a spec places it.
  local services={placed=function() return {} end}
  local sequence=0
  local function entity(kind,name,x,y,force)
    sequence=sequence+1
    local u={unit_number=sequence,name=name,type=kind,valid=true,active=true,health=100,max_health=100,
      surface=map,position={x=x,y=y},force=force,quality={name='normal'},tile_width=1,tile_height=1,prototype={vision_distance=32,speed=.2,collision_mask={layers={player=true}},tile_width=1,tile_height=1,
      get_max_health=function() return 100 end,collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}},destructible=true}
    -- Spawners carry the spawning area and radius base-game spawners report
    -- on 2.1.25 (data/base/prototypes/entity/enemies.lua).
    -- A unit has an attack range; what it deals a spec says.
    if kind=='unit' then u.prototype.attack_parameters={range=1,cooldown=0} end
    if kind:find('%-turret$') then u.priority_targets={} end
    if kind=='unit-spawner' then u.prototype.spawning_radius,u.prototype.spawning_spacing,u.prototype.radius=2,1,3.11 end
    u.get_health_ratio=function() return u.health/u.max_health end
    u=live('LuaEntity',u)
    world[#world+1]=u
    return u
  end
  -- A placed turret without a prototype has the gun turret's collision box
  -- (data/base/prototypes/entity/turrets.lua).
  local GUN_BOX={left_top={x=-0.7,y=-0.7},right_bottom={x=0.7,y=0.7}}
  -- A search at a position without a radius finds the entities whose
  -- collision box holds it, of any quality unless the filter names one.
  local function standing_at(q)
    local found={}
    for _,list in ipairs{world,services.placed()} do
      for _,e in pairs(list) do
        if e.valid and e.name==q.name and (not q.quality or q.quality==(e.quality and e.quality.name or 'normal')) then
          local box=e.prototype and e.prototype.collision_box or GUN_BOX
          local x,y=q.position.x-e.position.x,q.position.y-e.position.y
          if x>=box.left_top.x and x<=box.right_bottom.x and y>=box.left_top.y and y<=box.right_bottom.y then found[#found+1]=e end
        end
      end
    end
    return found
  end
  function map.find_entities_filtered(q)
    rules.search(q)
    if q.position and not q.radius then return standing_at(q) end
    local kinds,found,names={},{},{}
    for _,name in ipairs(type(q.name)=='table' and q.name or {q.name}) do names[name]=true end
    for _,kind in ipairs(type(q.type)=='table' and q.type or {q.type}) do kinds[kind]=true end
    local forces={}
    for _,force in ipairs(type(q.force)=='table' and not q.force.get_friend and q.force or {q.force}) do forces[force]=true end
    local function inside(p)
      if not (q.area or q.position) then return true end
      if q.area then return p.x>=q.area[1][1] and p.x<=q.area[2][1] and p.y>=q.area[1][2] and p.y<=q.area[2][2] end
      return (p.x-q.position.x)^2+(p.y-q.position.y)^2<=q.radius^2
    end
    for _,u in ipairs(world) do
      -- With a collision mask what units run into: here all of a type that is asked for, else the buildings.
      if u.valid and (not q.collision_mask or q.type or u.prototype.is_building) and (not q.type or kinds[u.type]) and (not q.name or names[u.name]) and (not q.force or forces[u.force]) and inside(u.position) then
        found[#found+1]=u
        if #found==q.limit then break end
      end
    end
    return found
  end
  function map.count_entities_filtered(q) return #map.find_entities_filtered(q) end
  -- A unit group with the fields. What a spec records on it stays readable.
  local RECORDS={log=true,joined=true,started=true}
  local function group(fields) return live('LuaCommandable',fields,RECORDS) end
  local made=0
  function map.create_unit_group(q)
    made=made+1
    local g=group{unique_id=made,valid=true,members={},is_script_driven=true,force=q.force,surface=map,position=q.position,log={}}
    function g.set_command(c) g.command=c g.log[#g.log+1]=c end
    function g.start_moving() end
    function g.add_member(u)
      local old=u.commandable.parent_group
      if old then
        for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
      end
      u.commandable.parent_group=g
      g.members[#g.members+1]=u
    end
    -- As the engine does, a destroyed group leaves each member wandering.
    function g.destroy()
      for _,u in ipairs(g.members) do
        if u.valid then
          u.commandable.parent_group=nil
          u.commandable.command={type=defines.command.wander,radius=10,distraction=defines.distraction.by_enemy}
        end
      end
      g.members={}
      g.valid=false
    end
    return g
  end
  local function guard(nest,name)
    local u=entity('unit',name,nest.position.x+1,nest.position.y,enemy)
    u.commandable=live('LuaCommandable',{valid=true,spawner=nest,set_command=function(c) u.commandable.command=c end})
    u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
    return u
  end
  -- The group is adopted and sets out at once, as with the mass a wave waits for at its
  -- base. Returns its record.
  function services.sets_out(waves,g,tick)
    game.tick=tick
    local budget,wave_registry=require('campaign.wave_budget'),require('campaign.wave_registry')
    local size=budget.target_slots
    budget.target_slots=function() return 0 end
    waves.on_gathered{group=g,tick=tick}
    budget.target_slots=size
    return wave_registry.state().records[g.unique_id]
  end
  -- From now on another wave counts as on its way to every wave of fewer slots, so that
  -- it holds to its deadline; without slots only a real one does.
  function services.awaited(slots)
    local order=require('campaign.target_order')
    services.coming=services.coming or order.coming
    order.coming=slots and function(wave) return wave.slots<slots or services.coming(wave) end or services.coming
  end
  services.priors,services.loads=priors,loads
  services.entity,services.guard,services.enemy,services.player,services.map,services.group=entity,guard,enemy,player,map,group
  services.packets,services.count=packets,function() return made end
  return services
end
