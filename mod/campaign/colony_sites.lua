-- Knowledge belonging to each nest. Native construction events contain no
-- parent ID, so a daughter is linked only to a single witnessed migration.
--
-- * Artillery. A gun that covers all the country closes no way (compat/defences), but nests die
--   under it one after another. Settlers keep out of the range of every one their base knows, and a place
--   where a nest fell to such a gun rests for an hour. st.fallen={{p, tick}}, the 32 newest.
-- * What a daughter knows. Her founders bring the targets along that stand open in the book of her mother's
--   base, 6 at most with those her base was told before (intelligence.ask), so a new colony need not find them again.
--   On Hard and Nightmare only, where bases tell each other of targets at all.
local contacts=require("field.contact_map")
local bases=require("field.bases")
local registry=require("field.nest_registry")
local intelligence=require("field.intelligence")
local map_rules=require("campaign.map_rules")
local weapons=require("compat.weapons")
local defences=require("compat.defences")
local sites={}
-- A minimum expansion distance is configurable on the 2.1 branch.
local supports_expansion_minimum=not (script and script.active_mods and script.active_mods.base:match("^2%.0%."))
local observer_limit=512
-- What lies within so many tiles of each other is one place.
sites.place_radius=32
-- The difficulties on which the colonies found nests.
sites.founding={hard=true,nightmare=true}
-- For how long a place rests where a nest fell, and for how long the sight of artillery counts.
sites.rest_ticks=216000
local kept_fallen=32

local function index(st,e,protected)
  if protected then
    st.protected[#st.protected+1]=e.id;e.protected_slot=#st.protected
  elseif #st.order<observer_limit then
    st.order[#st.order+1]=e.id;e.observer_slot=#st.order
  else
    local at=st.replace
    st.sites[st.order[at]]=nil
    st.order[at]=e.id;e.observer_slot=at
    st.replace=at%observer_limit+1
  end
end

local function remove_slot(st,list,e,field)
  local slot=e[field]
  if not slot then return end
  local last=st.sites[list[#list]]
  if last~=e then list[slot]=last.id;last[field]=slot end
  list[#list]=nil;e[field]=nil
end

local function keep(e,tick)
  return e.parent or #e.children>0 or (e.relief and #e.relief>0) or e.mission or e.incoming or (e.worm and e.worm.valid)
    or tick<(e.ready or 0) or tick<(e.build_ready or 0)
end

function sites.state()
  if not storage.fed_colonies then
    storage.fed_colonies={sites={},order={},protected={},replace=1,visit=1,arrivals={},missions={},claims={},
      counts={delivered=0,failed=0,built=0}}
  end
  local st=storage.fed_colonies
  if not st.protected then
    -- The former single ring has at most 512 entries. Migrate only once.
    local old=st.order
    st.order={};st.protected={};st.replace=1;st.visit=1
    for _,id in ipairs(old) do
      local e=st.sites[id]
      if e then
        index(st,e,keep(e,game.tick or 0))
        for i,child_id in ipairs(e.children) do
          local child=st.sites[child_id];if child then child.child_slot=i end
        end
      end
    end
  end
  return st
end

function sites.copy(p) return {x=p.x,y=p.y} end
function sites.distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

sites.usable=contacts.acts

function sites.expanding()
  local expansion=game.map_settings and game.map_settings.enemy_expansion
  return expansion and expansion.enabled
end

-- The place lies within the distances of the map's own expansion from the nest.
function sites.in_distance(n,p)
  local expansion=game.map_settings.enemy_expansion
  local most=(expansion.max_expansion_distance or 7)*32
  local least=(supports_expansion_minimum and expansion.min_expansion_distance or 1)*32
  local d=sites.distance(n.position,p)
  return d>=least^2 and d<=most^2
end

function sites.get(n)
  if not sites.usable(n) then return end
  local st=sites.state()
  local id=n.unit_number
  local e=st.sites[id]
  if e then return e end
  e={nest=n,id=id,children={},mines={},clearings={},failed=0}
  index(st,e,false)
  st.sites[id]=e
  return e
end

function sites.protect(e)
  if e.protected_slot then return end
  local st=sites.state()
  remove_slot(st,st.order,e,"observer_slot")
  index(st,e,true)
end

local function scan_protected(tick,cursor)
  if not storage.fed_colonies then return end
  local st=sites.state()
  if #st.protected==0 then return end
  local at=st[cursor] or 1
  if at>#st.protected then at=1 end
  st[cursor]=at
  local e=st.sites[st.protected[at]]
  if not e.nest.valid and not e.mission and not e.incoming then
    local parent=st.sites[e.parent]
    if parent and e.child_slot then
      local last_id=parent.children[#parent.children]
      parent.children[e.child_slot]=last_id
      local last=st.sites[last_id];if last then last.child_slot=e.child_slot end
      parent.children[#parent.children]=nil
    end
    remove_slot(st,st.protected,e,"protected_slot")
    st.sites[e.id]=nil
  elseif not keep(e,tick) then
    remove_slot(st,st.protected,e,"protected_slot")
    index(st,e,false)
  else
    st[cursor]=at%#st.protected+1
    if sites.usable(e.nest) then return e.nest end
  end
end

-- Independent scheduling and collection cursors. A disabled colony profile
-- still releases destroyed families while the map's observation system runs.
function sites.next_origin(tick) return scan_protected(tick,"visit") end

local function collect(tick)
  local st=sites.state()
  if not st.collected or tick-st.collected>=60 then
    st.collected=tick
    scan_protected(tick,"sweep")
  end
end

-- A daughter close by belongs to her mother's base, whose book holds nothing new for her.
local function inherit(parent,child,tick)
  local options=map_rules.get()
  if not (options and sites.founding[options.difficulty]) then return end
  local s=storage.fed_combat
  local from=bases.of(s,parent)
  if not (from and registry.remember(s,child,tick)) then return end
  intelligence.ask(s,bases.of(s,child).id,nil,tick,{{base=from.id,from=child}})
end

local function link(parent,child,tick)
  if not sites.usable(parent) or not sites.usable(child) or parent==child then return end
  local st=sites.state()
  local existing=st.sites[child.unit_number]
  if existing and existing.parent then return end
  local a=sites.get(parent)
  sites.protect(a)
  local b=sites.get(child)
  sites.protect(b)
  b.parent=a.id
  b.supplied=false
  b.next_supply=tick
  a.children[#a.children+1]=b.id
  b.child_slot=#a.children
  inherit(parent,child,tick)
  return true
end
sites.link=link

function sites.on_build_arrived(event)
  if not sites.expanding() then return end
  local group,unit=event.group,event.unit
  local origins,origin,position,surface={},nil,nil,nil
  local uncertain=false
  local common=group and group.valid and group.spawner
  local function inspect(u)
    if not (u and u.valid and u.type=="unit" and u.force==game.forces.enemy and u.surface.name=="nauvis"
      and not u.surface.no_enemies_mode and not u.surface.peaceful_mode) then return end
    position=position or sites.copy(u.position)
    surface=u.surface.index
    local n=(u.commandable and u.commandable.spawner) or common
    if sites.usable(n) and n.surface==u.surface then origins[n.unit_number]=true;origin=n else uncertain=true end
  end
  if group and group.valid then
    for _,u in ipairs(group.members) do inspect(u) end
  else inspect(unit) end
  if not position then return end
  local first=next(origins)
  local unique=first and next(origins,first)==nil and not uncertain
  local arrivals=sites.state().arrivals
  for i=#arrivals,1,-1 do if event.tick-arrivals[i].tick>3600 then table.remove(arrivals,i) end end
  if #arrivals>=32 then table.remove(arrivals,1) end
  arrivals[#arrivals+1]={mother=unique and origin or nil,p=position,tick=event.tick,surface=surface}
end

function sites.on_built(event)
  local n=event.entity
  if not sites.usable(n) or not sites.expanding() then return end
  collect(event.tick)
  local record=sites.get(n)
  if not record or record.registered then return end
  record.registered=true
  local match
  for _,a in ipairs(sites.state().arrivals) do
    if event.tick-a.tick<=3600 and a.surface==n.surface.index and sites.distance(a.p,n.position)<=20^2 then
      if not sites.usable(a.mother) or (match and match~=a.mother) then return end
      match=a.mother
    end
  end
  if match then link(match,n,event.tick) end
end

-- A look at the nest: it has its record, and a family that is gone leaves the store.
function sites.sample(n,tick)
  collect(tick)
  sites.get(n)
end

function sites.on_damage(event)
  local n,source=event.entity,event.cause
  if not sites.usable(n) or not (source and source.valid and source.surface==n.surface)
      or source.force==n.force or source.force==game.forces.neutral
      or n.force.get_friend(source.force) or n.force.get_cease_fire(source.force)
      or sites.distance(n.position,source.position)>36^2 or event.final_damage_amount<=0 then return end
  local e=sites.get(n)
  if not e then return end
  local dx,dy=source.position.x-n.position.x,source.position.y-n.position.y
  local x,y=0,0
  if math.abs(dx)>=math.abs(dy) then x=dx<0 and -1 or 1 else y=dy<0 and -1 or 1 end
  local last=e.threat
  if last and event.tick-last.tick<60 then return end
  local repeated=last and last.x==x and last.y==y and event.tick-last.tick<=1800
  e.threat={x=x,y=y,p=sites.copy(source.position),tick=event.tick,count=repeated and math.min(3,last.count+1) or 1}
end

-- The turrets of the book that settlers take to stand. The sight of a gun that covers all the country counts for an hour:
-- it closes too much of it, and one deep in a factory is never seen gone.
function sites.standing(book,tick)
  local list={}
  for _,d in ipairs(book and book.defenses or {}) do
    if bases.standing(d) and (tick-d.seen<sites.rest_ticks or not defences.covers_country(d.type,d.name)) then list[#list+1]=d end
  end
  return defences.felt(list,book and book.reaches)
end

-- The artillery the book knows of now, each {p=, range=}: what units saw standing, and the guns that shell a
-- nest of the base (intelligence.shelled) for as long as the book holds their cards. Nobody reads the research that
-- lengthens the range: a gun that shelled a nest reaches as far as it stood from there, at least.
function sites.artillery(book,tick)
  local guns={}
  local function add(row,kind,reach)
    guns[#guns+1]={p=row.position,range=math.max(weapons.profile(prototypes.entity[row.name],row.name,kind).range,reach)}
  end
  for _,d in ipairs(sites.standing(book,tick)) do
    if defences.covers_country(d.type,d.name) then add(d,d.type,d.reach) end
  end
  for _,card in ipairs(book and book.cards or {}) do
    if card.shelled then add(card,card.kind,card.shot_range or 0) end
  end
  return guns
end

-- A nest died. When a gun did it that covers all the country, its place rests.
function sites.on_nest_died(event)
  local n,gun=event.entity,event.cause
  if not (contacts.is_nest(n) and gun and gun.valid and defences.covers_country(gun.type,gun.name)) then return end
  local st=sites.state()
  st.fallen=st.fallen or {}
  table.insert(st.fallen,1,{p=sites.copy(n.position),tick=event.tick})
  st.fallen[kept_fallen+1]=nil
end

-- No artillery the nest's base knows of reaches the place, and none destroyed a nest there within an hour.
function sites.safe(n,p,tick)
  for _,row in ipairs(sites.state().fallen or {}) do
    if tick-row.tick<sites.rest_ticks and sites.distance(row.p,p)<=sites.place_radius^2 then return false end
  end
  for _,gun in ipairs(sites.artillery((bases.book(storage.fed_combat,n)),tick)) do
    if sites.distance(gun.p,p)<=gun.range^2 then return false end
  end
  return true
end

local function stash(list,item)
  for i=#list,1,-1 do
    if sites.distance(list[i].p,item.p)<=3^2 then
      if list[i].seen>item.seen then return end
      table.remove(list,i)
    end
  end
  table.insert(list,1,item)
  if #list>4 then table.remove(list) end
end

-- The nest holds the place as a clearing. won: a wave of its base destroyed an outpost there (won_places).
function sites.clear(n,p,tick,won) stash(sites.get(n).clearings,{p=p,seen=tick,won=won}) end

-- The nest gives up its clearings at the place.
function sites.forget_clearings(n,p)
  local list=sites.get(n).clearings
  for i=#list,1,-1 do
    if sites.distance(list[i].p,p)<=sites.place_radius^2 then table.remove(list,i) end
  end
end

-- Sight travels as a plain snapshot with the traveller. Reading this function
-- away from the nest never writes back into its knowledge.
function sites.observe(n,u,tick)
  local e=sites.get(n)
  if not e or not (u and u.valid and u.surface==n.surface and u.force==n.force) then return end
  local report={tick=tick,origin=n.unit_number,mines={},cleared={}}
  local drills=u.surface.find_entities_filtered{position=u.position,radius=14,type="mining-drill",limit=12}
  for _,d in ipairs(drills) do
    if d.valid and d.force~=n.force and d.force~=game.forces.neutral and not n.force.get_friend(d.force)
        and not n.force.get_cease_fire(d.force) then report.mines[#report.mines+1]=sites.copy(d.position) end
  end
  for _,known in ipairs(e.mines) do
    if sites.distance(u.position,known.p)<=8^2 then
      local empty=true
      for _,p in ipairs(report.mines) do if sites.distance(p,known.p)<=4^2 then empty=false end end
      if empty then report.cleared[#report.cleared+1]=sites.copy(known.p) end
    end
  end
  if #report.mines+#report.cleared>0 then return report end
end

function sites.deliver(n,r,tick)
  if not sites.usable(n) or not r or r.origin~=n.unit_number or r.tick>tick or tick-r.tick>3600 then return end
  local e=sites.get(n)
  if not e then return end
  for _,p in ipairs(r.mines) do
    stash(e.mines,{p=p,seen=r.tick})
    for i=#e.clearings,1,-1 do
      if sites.distance(e.clearings[i].p,p)<=4^2 and e.clearings[i].seen<=r.tick then table.remove(e.clearings,i) end
    end
  end
  for _,p in ipairs(r.cleared) do
    for _,m in ipairs(e.mines) do
      if sites.distance(m.p,p)<=4^2 and m.seen<r.tick then stash(e.clearings,{p=p,seen=r.tick}) break end
    end
  end
end

return sites
