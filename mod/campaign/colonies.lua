local sites=require("campaign.colony_sites")
local won_places=require("campaign.won_places")
local worms=require("campaign.brood_units").fortifications
local groups=require("field.recruitment")
local bridge=require("inference.map_session")
local contacts=require("field.contact_map")
local arrival=require("field.arrival")
local bases=require("field.bases")
local route=require("field.route")
local trip_caution=require("field.trip_caution")
local colonies={
  sample=sites.sample,observe=sites.observe,deliver=sites.deliver,on_damage=sites.on_damage,
  on_built=sites.on_built,on_build_arrived=sites.on_build_arrived,next_origin=sites.next_origin
}
function colonies.on_nest_died(event)
  sites.on_nest_died(event)
  won_places.on_nest_died(event)
end
local HIGH=sites.founding
local works={fortify=true,settle=true}
-- The jobs a colony has. A save of 0.33 may still run a guard or a nest role, which end.
local jobs={supply=true,["seek-supply"]=true,evacuate=true,fortify=true,settle=true}
local rolling={"locomotive","cargo-wagon","fluid-wagon","artillery-wagon"}

local function data(n)
  local s=storage.fed_colonies
  return n and n.valid and s and s.sites[n.unit_number]
end

local function supplied(e,tick)
  -- Previous saves recorded the next scheduled convoy, one interval after arrival.
  local expires=e.supply_until or ((e.next_supply or 0)+3600)
  return e.supplied and (tick or game.tick or 0)<expires
end

function colonies.raid_allowed(n,tick,rules)
  if not sites.usable(n) then return false end
  local e=data(n)
  if (rules and not HIGH[rules.difficulty]) or not e or not e.parent or not sites.expanding() then return true end
  return supplied(e,tick)==true
end

local function candidate(e,job,p,limit,minimum,other)
  local x,y=math.floor(p.x),math.floor(p.y)
  local key=other and other.id or (x..":"..y)
  return {id="colony:"..e.id..":"..job..":"..key,nest=e.nest,kind="colony",job=job,
    destination=sites.copy(p),limit=limit,min_count=minimum,other=other and other.id}
end

-- No way led round the turrets the base knows to the place: the nest sends nobody there for so
-- long. e.closed={["x:y"]=the tick until then}.
local closed_ticks=1800
local function place_key(p) return math.floor(p.x)..":"..math.floor(p.y) end
local function closed(e,p,tick)
  local until_tick=e.closed and e.closed[place_key(p)]
  return until_tick~=nil and tick<until_tick
end
local function close(e,p,tick)
  local kept={}
  for key,until_tick in pairs(e.closed or {}) do if tick<until_tick then kept[key]=until_tick end end
  kept[place_key(p)]=tick+closed_ticks
  e.closed=kept
end

local function add(list,e,job,p,limit,minimum,other)
  list[#list+1]=candidate(e,job,p,limit,minimum,other)
end

local function due(mother,child,tick)
  if not child or not child.parent or not sites.usable(child.nest) or child.incoming then return false end
  local supplier=child.supplier
  if supplier then
    local partner=sites.state().sites[supplier]
    if not partner or not sites.usable(partner.nest) or tick>=child.supplier_until then
      child.supplier=nil
      supplier=nil
    end
  end
  -- One behind a closed way does not keep the convoys from the others.
  return (supplier or child.parent)==mother.id and tick>=child.next_supply and not closed(mother,child.nest.position,tick)
end

local function supply_target(st,e,tick)
  for i=#(e.relief or {}),1,-1 do
    local child=st.sites[e.relief[i]]
    if due(e,child,tick) then return child end
    if not child or not sites.usable(child.nest) or child.supplier~=e.id or tick>=child.supplier_until then
      table.remove(e.relief,i)
    end
  end
  local count=#e.children
  if count==0 then return end
  if e.supply_tick~=tick then
    e.supply_start=math.min(e.supply_cursor or 1,count);e.supply_tick=tick
    e.supply_cursor=(e.supply_start-1+math.min(4,count))%count+1
  end
  for offset=0,math.min(4,count)-1 do
    local id=e.children[(e.supply_start-1+offset)%count+1]
    if due(e,st.sites[id],tick) then return st.sites[id] end
  end
end

local function defer_partner(e,id,tick)
  local tried=e.partner_retries or {}
  for i=#tried,1,-1 do
    if tried[i].id==id or tried[i].until_tick<=tick then table.remove(tried,i) end
  end
  if #tried>=4 then table.remove(tried,1) end
  tried[#tried+1]={id=id,until_tick=tick+1800}
  e.partner_retries=tried
end

-- The convoy did not bring the daughter anything: after the second time in a row it is without supply and
-- asks elsewhere.
local function undelivered(child,origin,tick)
  child.failed=math.min(2,child.failed+1)
  if child.failed>=2 then
    child.supplied=false
    if child.supplier==origin then
      defer_partner(child,origin,tick)
      child.supplier=nil
    end
  end
  child.next_supply=tick+300
  local counts=sites.state().counts
  counts.failed=counts.failed+1
end

local function waiting_for_partner(e,id,tick)
  for _,row in ipairs(e.partner_retries or {}) do
    if row.id==id and tick<row.until_tick then return true end
  end
  return e.failed_partner==id and tick<(e.retry_partner or 0)
end

local function nearby_supplier(e,tick)
  local n=e.nest
  local best,best_distance
  for _,other in ipairs(n.surface.find_entities_filtered{type='unit-spawner',force=n.force,position=n.position,radius=36,limit=32}) do
    if other~=n and other.unit_number~=e.parent and sites.usable(other)
        and not waiting_for_partner(e,other.unit_number,tick) then
      local donor=sites.get(other)
      local distance=sites.distance(n.position,other.position)
      if (not donor.parent or colonies.raid_allowed(other,tick)) and #(donor.relief or {})<4
        and (not best or distance<best_distance or (distance==best_distance and donor.id<best.id)) then
        best,best_distance=donor,distance
      end
    end
  end
  return best
end

local function next_clearing(e,tick,previous)
  local fallback
  for _,site in ipairs(e.clearings) do
    if tick-site.seen<=(site.won and won_places.memory or 21600) and sites.in_distance(e.nest,site.p)
        and (not previous or sites.distance(previous,site.p)>12^2) and not closed(e,site.p,tick)
        and won_places.allows(e.nest,site.p,tick,site.won) and sites.safe(e.nest,site.p,tick) then
      local warning=e.route_warning
      local dx,dy=site.p.x-e.nest.position.x,site.p.y-e.nest.position.y
      if not warning or not warning.p or tick-warning.tick>3600 then return site.p end
      local origin=e.nest.position
      local projection=((warning.p.x-origin.x)*dx+(warning.p.y-origin.y)*dy)/(dx^2+dy^2)
      local along=math.max(0,math.min(1,projection))
      local nearest={x=origin.x+dx*along,y=origin.y+dy*along}
      if sites.distance(nearest,warning.p)>12^2 then return site.p end
      fallback=fallback or site.p
    end
  end
  return fallback
end

-- The strongest worm the base game's expansions may build at the evolution.
local function worm_of(n)
  local evolution=n.force.get_evolution_factor(n.surface)
  for i=#worms,1,-1 do
    if evolution>=worms[i].evolution then return worms[i].name end
  end
end

-- The units the nest can spare for a colony job, at most limit: it keeps one, and what the
-- bank paid for waits there for an attack. Settlers die for their nest, so no giant of a mod goes.
local function spare(n,limit) return groups.capacity(n,limit,1,nil,true,true) end

-- Colony jobs are fronts: an offer whose fronts are gated serves reconnaissance only.
function colonies.propose(s,n,tick,rules)
  local list={}
  if not rules or rules.front_gate or (rules.defense_only and not rules.model_missions) or not HIGH[rules.difficulty] or not sites.usable(n) then return list end
  sites.sample(n,tick)
  local e=sites.get(n)
  if not e or e.mission or tick<(e.ready or 0) then return list end
  local st=sites.state()
  local p=n.position
  if sites.expanding() then
    if e.parent then
      local parent=st.sites[e.parent]
      local isolated=e.failed>=2 or not parent or not sites.usable(parent.nest)
      local partner=e.supplier and st.sites[e.supplier]
      if isolated and not e.incoming and tick>=(e.next_supply or 0)
          and not (partner and sites.usable(partner.nest) and tick<e.supplier_until) then
        local nearby=nearby_supplier(e,tick)
        if nearby then
          add(list,e,"seek-supply",nearby.nest.position,1,1,nearby)
        end
      end
      if e.failed>=2 and not e.evacuated and parent and sites.usable(parent.nest) then
        add(list,e,"evacuate",parent.nest.position,3,1,parent)
      end
    end
    if colonies.raid_allowed(n,tick) then
      local b=supply_target(st,e,tick)
      if b then add(list,e,"supply",b.nest.position,2,1,b) end
      local t=e.threat
      if not rules.defense_only and t and t.count>=3 and tick-t.tick<=3600 and not (e.worm and e.worm.valid) and tick>=(e.build_ready or 0) then
        add(list,e,"fortify",{x=p.x+t.x*12,y=p.y+t.y*12},3,2)
      end
      if not rules.defense_only and tick>=(st.settle_ready or 0) then
        local target=next_clearing(e,tick)
        if target then add(list,e,"settle",target,4,3) end
      end
    end
  end
  for i=#list,1,-1 do
    if closed(e,list[i].destination,tick) then table.remove(list,i) end
  end
  return list
end

function colonies.valid(spec,tick,rules)
  if not spec or not spec.nest or not rules or rules.front_gate or (rules.recruit_limit or 0)<spec.min_count then return false end
  -- A supply is checked for its own daughter: the family's bounded scheduling
  -- window may have moved on to another one.
  if spec.job=="supply" then
    local e=data(spec.nest)
    local b=e and sites.state().sites[spec.other]
    return HIGH[rules.difficulty] and (not rules.defense_only or rules.model_missions)
      and sites.usable(spec.nest) and sites.expanding() and e and not e.mission and tick>=(e.ready or 0)
      and colonies.raid_allowed(e.nest,tick,rules) and due(e,b,tick)
      and sites.distance(b.nest.position,spec.destination)<0.01
      and spare(spec.nest,math.min(spec.limit,rules.recruit_limit))>=spec.min_count
  end
  for _,current in ipairs(colonies.propose(nil,spec.nest,tick,rules)) do
    if current.id==spec.id then
      return spare(spec.nest,math.min(spec.limit,rules.recruit_limit))>=spec.min_count
    end
  end
  return false
end

-- How near the centre comes to a corner of the way before the party goes on.
local corner_room=10
-- What the nest's base knows of turrets.
local function caution(n) return trip_caution.of_base((bases.book(storage.fed_combat,n))) end

-- The corners of the way round the turrets the nest's base knows, and whether there is a way.
local function way(n,from,to) return route.corners(from,to,caution(n).turrets) end

-- To the next corner of its way, or to where it goes.
local function travel(m)
  m.commanded=sites.copy(m.via and m.via[1] or m.p)
  m.walk_from=sites.copy(m.group.position)
  m.stop=false
  m.group.set_command{type=defines.command.go_to_location,destination=m.commanded,radius=0,distraction=defines.distraction.none}
  m.group.start_moving()
end

local function halt(m)
  m.commanded=nil
  m.stop=true
  m.group.set_command{type=defines.command.stop,distraction=defines.distraction.none}
end

local function owned(m)
  local g=m.group
  if not (g and g.valid and g.is_script_driven and not g.parent_group) then return false end
  local cmd=g.command
  if not cmd then return true end
  if m.stop then return cmd.type==defines.command.stop end
  return cmd.type==defines.command.go_to_location and cmd.destination and m.commanded
      and sites.distance(cmd.destination,m.commanded)<0.01
end

-- No party leaves for a closed way: for the daughter it is a convoy that failed, for the nest that asks a neighbour a
-- partner that did not help.
local function refuse(spec,tick)
  local e=sites.get(spec.nest)
  close(e,spec.destination,tick)
  if spec.job=="supply" then undelivered(sites.state().sites[spec.other],e.id,tick)
  elseif spec.job=="seek-supply" then defer_partner(e,spec.other,tick) end
end

function colonies.launch(spec,rules,tick)
  if not colonies.valid(spec,tick,rules) then return end
  local n=spec.nest
  local via,open=way(n,n.position,spec.destination)
  if not open then return refuse(spec,tick) end
  local group,_,count=groups.recruit(n,math.min(spec.limit,rules.recruit_limit),1,nil,true,true)
  if not group then return end
  if #group.members<spec.min_count then group.destroy() return end
  count=#group.members
  local members={}
  for _,u in ipairs(group.members) do members[u.unit_number]=true end
  local e=sites.get(n)
  sites.protect(e)
  local m={id=group.unique_id,group=group,origin=e.id,spec=spec,p=spec.destination,phase="out",started=tick,
    deadline=tick+7200,members=members,cost=count,sector=contacts.sector(n.position),via=via,
    won=spec.job=="settle" and won_places.holds(spec.destination,tick)}
  e.mission=m.id
  local st=sites.state()
  st.missions[m.id]=m
  if spec.job=="supply" then
    st.sites[spec.other].incoming=m.id
    local t=e.route_warning or e.threat
    if t and t.p and tick-t.tick<=3600 then m.warning={p=sites.copy(t.p),tick=t.tick} end
  end
  travel(m)
  return m.id,count
end

local function real_members(m)
  local units={}
  for _,u in ipairs(m.group.members) do
    if u.valid and m.members[u.unit_number] and u.commandable and u.commandable.parent_group==m.group then units[#units+1]=u end
  end
  table.sort(units,function(a,b) return a.unit_number<b.unit_number end)
  return units
end

local function present(m,units)
  local result={}
  for _,u in ipairs(units) do
    -- Home is a free tile next to the spawner, judged by the arrival rule.
    if m.phase=="home" then
      if arrival.reached({group=m.group,scout=u},m.p,true) then result[#result+1]=u end
    -- Factorio stops the group's centre at its formation radius. Even when
    -- aimed at the exact site the fourth builder can stand nine tiles away.
    elseif sites.distance(u.position,m.p)<=10^2 then result[#result+1]=u end
  end
  return result
end

local function travel_home(m,e,tick)
  local units=real_members(m)
  m.phase="home";m.train_until=nil;m.deadline=tick+2400
  m.p=units[1] and sites.copy(arrival.home_point(e.nest,units[1])) or sites.copy(e.nest.position)
  m.via=(way(e.nest,m.group.position,m.p))
  travel(m)
end

-- At a corner of its way the party goes on to the next one.
local function turn(m)
  if not (m.via and sites.distance(m.group.position,m.via[1])<=corner_room^2) then return end
  table.remove(m.via,1)
  if not m.via[1] then m.via=nil end
  if not m.stop then travel(m) end
end

-- The engine leads the party round a wood toward a reach its base knows, as it does with a scout
-- (field.trip_caution): it turns home while it lives, and nobody goes there for a while.
local function led_astray(m,e,units)
  if m.phase~="out" or m.stop or not m.walk_from then return false end
  local places={m.group.position}
  for i,u in ipairs(units) do places[i+1]=u.position end
  return trip_caution.astray(caution(e.nest),places,m.walk_from,m.commanded)
end

-- A convoy on its way goes on with its losses and turns home when none of its
-- carriers is left at half health or more.
local convoys={supply=true,settle=true}
local function spent(m,units)
  if m.phase~="out" or not convoys[m.spec.job] then return false end
  for _,u in ipairs(units) do if u.get_health_ratio()>=0.5 then return false end end
  return true
end

-- The convoy waits for a train at a level crossing. One overhead hits nobody.
local function crossing(m,u,tick)
  if m.rail_check and tick-m.rail_check<30 then return m.train_until~=nil end
  m.rail_check=tick
  local p=u.position
  local rails=u.surface.find_entities_filtered{type=contacts.ground_rails,position=p,radius=9,limit=12}
  if #rails>0 then
    local trains=u.surface.find_entities_filtered{type=rolling,position=p,radius=18,limit=12}
    for _,t in ipairs(trains) do
      if math.abs(t.speed)>0.01 then
        m.train_until=tick+90
        if not m.stop then halt(m) end
        return true
      end
    end
  end
  if m.train_until then
    if tick<m.train_until then return true end
    m.train_until=nil;travel(m)
  end
  return false
end

-- First actual occupation wins. Check by physical distance across cell borders.
local function claim(m)
  local claims=sites.state().claims
  for id,p in pairs(claims) do
    if id~=m.id and sites.distance(m.p,p)<=12^2 then return false end
  end
  claims[m.id]=sites.copy(m.p)
  return true
end

local function place(m,e,at,tick)
  if not sites.expanding() or #at<m.spec.min_count then return false end
  local st=sites.state()
  local surface,n=e.nest.surface,e.nest
  local clearing=m.spec.job=="settle"
  -- A nest that its mod never lets grow on a map, but sets there by a script, founds one of the game's own.
  local name=clearing and (n.prototype.autoplace_specification and n.name or "biter-spawner") or worm_of(n)
  local spots={}
  for i,offset in ipairs{{0,0},{4,0},{0,4},{-4,0},{0,-4}} do spots[i]={x=m.p.x+offset[1],y=m.p.y+offset[2]} end
  if clearing then
    if not won_places.allows(n,m.p,tick,m.won) then return false end
    if won_places.holds(m.p,tick) then spots={won_places.spot(n,m.p,tick)}
    else
      local nearby=surface.find_entities_filtered{type={"mining-drill","unit-spawner"},position=m.p,radius=16,limit=1}
      if #nearby>0 or not sites.safe(n,m.p,tick) then return false end
    end
  end
  for _,p in ipairs(spots) do
    if surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
        and surface.can_place_entity{name=name,position=p,force=n.force} then
      local built=surface.create_entity{name=name,position=p,force=n.force}
      if built and built.valid then
        if clearing and not sites.link(n,built,tick) then
          built.destroy()
          return false
        end
        for i=1,m.spec.min_count do at[i].destroy() end
        if clearing then
          won_places.settled(n,m.p,built,tick)
          st.settle_ready=tick+math.max(3600,game.map_settings.enemy_expansion.min_expansion_cooldown or 14400)
        else e.worm=built;e.build_ready=tick+14400 end
        st.counts.built=st.counts.built+1
        return true
      end
    end
  end
  return false
end

local function finish(m,e,tick,success,can_release)
  local st=sites.state()
  if m.spec.job=="supply" then
    local child=st.sites[m.spec.other]
    if child and child.incoming==m.id then
      child.incoming=nil
      if not success then undelivered(child,m.origin,tick) end
    end
  end
  if m.spec.job=="seek-supply" and not success and e then defer_partner(e,m.spec.other,tick) end
  if e then e.mission=nil;e.ready=tick+120 end
  if storage.fed_link then
    local outcome=not can_release and "aborted" or (success and "success" or "failure")
    bridge.finished(m.id,m.spec.job,m.sector,outcome,tick,string.format("%d recruits committed. %s.",
      m.cost,success and "Physical objective confirmed" or "Objective not confirmed"))
  end
  st.missions[m.id]=nil
  st.claims[m.id]=nil
  if can_release and owned(m) then m.group.destroy() end
end

local function progress(m,e,tick)
  local st=sites.state()
  if not owned(m) then finish(m,e,tick,false,false) return end
  if not jobs[m.spec.job] or not e or not sites.usable(e.nest) or (m.spec.other and
      (not st.sites[m.spec.other] or not sites.usable(st.sites[m.spec.other].nest))) then
    finish(m,e,tick,false,true) return
  end
  local units=real_members(m)
  local job=m.spec.job
  if #units==0 then finish(m,e,tick,m.accomplished==true,true) return end
  if tick>=m.deadline then
    if m.phase=="home" then finish(m,e,tick,m.accomplished==true,true)
    else travel_home(m,e,tick) end
    return
  end
  if (works[job] or job=="supply" or job=="seek-supply" or job=="evacuate") and not sites.expanding() then
    finish(m,e,tick,false,true) return
  end
  if (job=="supply" or job=="seek-supply" or job=="evacuate") and crossing(m,units[1],tick) then return end
  if led_astray(m,e,units) then
    close(e,m.p,tick)
    travel_home(m,e,tick)
    return
  end
  turn(m)
  local at=present(m,units)
  if #at<m.spec.min_count and spent(m,units) then travel_home(m,e,tick) return end
  if m.phase=="home" then
    if #at>0 then finish(m,e,tick,m.accomplished==true,true) end
    return
  end
  if #at<m.spec.min_count then
    if m.work_tick then m.work_tick=nil;st.claims[m.id]=nil end
    return
  end
  if job=="seek-supply" then
    local donor=st.sites[m.spec.other]
    local parent=st.sites[e.parent]
    if e.incoming or (e.failed<2 and parent and sites.usable(parent.nest)) or (donor.parent and not supplied(donor,tick))
        or spare(donor.nest,1)<1 then
      finish(m,e,tick,false,true);return
    end
    donor.relief=donor.relief or {}
    for i=#donor.relief,1,-1 do if donor.relief[i]==e.id then table.remove(donor.relief,i) end end
    if #donor.relief>=4 then finish(m,e,tick,false,true);return end
    sites.protect(donor)
    donor.relief[#donor.relief+1]=e.id
    e.supplier,e.supplier_until=donor.id,tick+7200
    finish(m,e,tick,true,true)
  elseif job=="supply" then
    local child=st.sites[m.spec.other]
    if child.supplier==m.origin then child.supplier_until=tick+7200 end
    child.supplied=true;child.evacuated=false;child.failed=0;child.next_supply=tick+3600
    child.supply_until=tick+7200
    if m.warning and tick-m.warning.tick<=3600 then child.route_warning=m.warning end
    st.counts.delivered=st.counts.delivered+1
    finish(m,e,tick,true,true)
  elseif job=="evacuate" then
    e.evacuated=true
    finish(m,e,tick,true,true)
  elseif works[job] then
    if not m.work_tick then
      if not claim(m) then
        local other=not m.redirected and job=="settle" and next_clearing(e,tick,m.p)
        local via,open=nil,false
        if other then via,open=way(e.nest,m.group.position,other) end
        if not open then return travel_home(m,e,tick) end
        m.redirected,m.p,m.via,m.won=true,sites.copy(other),via,won_places.holds(other,tick)
        travel(m)
        return
      end
      m.work_tick=tick
      if rendering then
        local viewers={}
        local chunk={x=math.floor(m.p.x/32),y=math.floor(m.p.y/32)}
        for _,player in pairs(game.connected_players) do
          if player.force.is_chunk_visible(e.nest.surface,chunk) then viewers[#viewers+1]=player end
        end
        if #viewers>0 then
          rendering.draw_circle{color={r=0.9,g=0.55,b=0.15,a=0.8},radius=4,width=3,filled=false,
            target=m.p,surface=e.nest.surface,time_to_live=600,draw_on_ground=true,players=viewers}
        end
      end
      halt(m)
    elseif tick-m.work_tick>=600 then
      m.accomplished=place(m,e,at,tick)
      st.claims[m.id]=nil
      if #units<=m.spec.min_count and m.accomplished then finish(m,e,tick,true,true)
      else travel_home(m,e,tick) end
    end
  end
end

function colonies.update(tick,rules)
  local st=storage.fed_colonies
  local live={}
  if not st then return live end
  local ids={}
  for id in pairs(st.missions) do ids[#ids+1]=id end
  table.sort(ids)
  for _,id in ipairs(ids) do
    local m=st.missions[id]
    progress(m,st.sites[m.origin],tick)
    if st.missions[id] then live[id]=true end
  end
  return live
end

function colonies.status()
  local st=storage.fed_colonies
  local result={active=0,daughters=0,supplied=0,delivered=0,failed=0,built=0}
  if not st then return result end
  for k,v in pairs(st.counts) do result[k]=v end
  for _,e in pairs(st.sites) do
    if e.nest.valid and e.parent then
      result.daughters=result.daughters+1
      if supplied(e,game.tick) then result.supplied=result.supplied+1 end
    end
    if e.mission then result.active=result.active+1 end
  end
  return result
end

function colonies.suspend()
  local st=storage.fed_colonies
  if not st then return end
  for _,m in pairs(st.missions) do
    if owned(m) then m.group.destroy() end
    local e=st.sites[m.origin];if e then e.mission=nil end
    local child=st.sites[m.spec.other];if child and child.incoming==m.id then child.incoming=nil end
  end
  st.missions={};st.claims={}
end

return colonies
