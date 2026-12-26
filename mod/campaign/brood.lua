local budget=require("campaign.wave_budget")
local units=require("campaign.brood_units")
local adaptation=require("campaign.adaptation")
local nightmare_nests=require("campaign.nightmare_nests")
local families=require("compat.enemy_families")
local nest_posts=require("campaign.nest_posts")
local funnel=require("field.funnel")
local arrival=require("field.arrival")
local limits=require("field.command_limits")
local bases=require("field.bases")
local ordered=require("field.ordered")
local route=require("field.route")
local recruitment=require("field.recruitment")
local work=require("campaign.work_phases")
local strays=require("campaign.wave_strays")
local brood={role=units.role,origin=units.origin}

local function state(tick)
  local s=storage.fed_brood
  if not s then
    s={scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots={},
      spent=0,failed=0,lost=0}
    storage.fed_brood=s
  end
  return s
end

-- The stock by nests: storage.fed_brood.herds[the nest an animal belongs to][its unit number]=its record. A large factory
-- has thousands of animals in the stock, and whoever asks for those of one base reads its nests and not all of them. A
-- save from before 0.41 gets them at the first question. A record from before 0.7.3 names no home and is in none.
local function join_herd(s,id,record)
  if not record.home then return end
  local herd=s.herds[record.origin] or {}
  s.herds[record.origin],herd[id]=herd,record
end

local function leave_herd(s,id,record)
  local herd=s.herds and s.herds[record.origin]
  if not herd then return end
  herd[id]=nil
  if next(herd)==nil then s.herds[record.origin]=nil end
end

local function herds(s)
  if not s.herds then
    s.herds={}
    for id,record in pairs(s.stock) do join_herd(s,id,record) end
  end
  return s.herds
end

-- The hatch-spot cursors, by nest unit number. A 0.20 brood counted spots in
-- one number for every nest, and an older save has none: a nest starts its
-- own cursor at its area's first spot. A nest that stands no more takes its
-- cursor with it, so the store holds the living nests' cursors only.
local function tidy_cursors(s)
  if type(s.spots)~="table" then s.spots={} end
  for id,cursor in pairs(s.spots) do
    if not cursor.nest.valid then s.spots[id]=nil end
  end
end

local SIZES={"small","medium","big","behemoth"}
-- The unit an egg hatches whose special unit no longer exists: fed-<kind>-<biter|spitter>-<size>.
local function successor(name)
  local chassis,tier=name:match("^fed%-%l+%-(%l+)%-(%d)$")
  if not chassis or units.row(name) then return name end
  tier=tonumber(tier)
  return SIZES[tier] and SIZES[tier].."-"..chassis or "fed-"..chassis.."-5"
end

-- The eggs of animals that went with their mod leave the clutch, and their price goes back to the bank.
local function drop_unknown(s,job)
  local names,prices={},{}
  for i=1,job.remaining do
    if prototypes.entity[job.units[i]] then names[#names+1],prices[#prices+1]=job.units[i],job.prices[i]
    else
      s.spent=s.spent-job.prices[i]
      budget.refund_brood(storage.fed_director,job.prices[i])
    end
  end
  job.units,job.prices,job.remaining=names,prices,#names
end

-- Saves from before the scout stock start without scout clutches, saves
-- from before assaults without assault clutches. A 0.20 brood drops its
-- research, its unlocked and active branches, its manoeuvre, its project, its
-- queued branch clutches and its siege warning, a brood before 0.41 its trials of mixes; nothing is refunded. A unit the
-- 0.20 siege-ii recall held back waits at its nest again. A 0.20 assault
-- clutch paid one main-bank credit per egg, and its eggs keep that price. The eggs of
-- the special units that were there before 0.41 hatch what the units themselves became
-- (migrations/0.41.0.json): the vanilla unit of their size.
function brood.migrate()
  local s=storage.fed_brood
  if not s then return end
  s.scout_jobs,s.assault_jobs,s.lost=s.scout_jobs or {},s.assault_jobs or {},s.lost or 0
  tidy_cursors(s)
  for id,job in pairs(s.assault_jobs) do
    for i,name in ipairs(job.units or {}) do job.units[i]=successor(name) end
    if not job.prices then
      job.prices={}
      for i=1,job.remaining do job.prices[i]=1 end
    end
    if job.units then drop_unknown(s,job) end
    if job.remaining==0 then s.assault_jobs[id]=nil end
  end
  for _,job in pairs(s.jobs or {}) do s.failed=s.failed+job.remaining end
  s.jobs,s.active,s.warning=nil,nil,nil
  s.research,s.research_tick,s.research_spent,s.unlocked=nil,nil,nil,nil
  s.maneuver,s.project,s.switch_after=nil,nil,nil
  s.retired,storage.fed_brood_trials=nil,nil
  for _,record in pairs(s.stock) do
    local u=record.unit
    if record.quarantined then
      record.quarantined=nil
      if u.valid and not u.commandable.parent_group then units.wait_at_nest(u) end
    end
  end
end

local function local_nest(n)
  return n and n.valid and n.active and n.unit_number and n.surface and n.surface.name=="nauvis"
    and not n.surface.peaceful_mode and not n.surface.no_enemies_mode and game and game.forces
    and n.force and n.force==game.forces.enemy and n.force.get_evolution_factor
    and families.is_nest(n.name)
end

-- Scout and assault clutches share the stock limits: the clutches and the animals with
-- their eggs that the rules allow on the map (wave_budget), and 16 animals per nest.
local most_here=16

-- The clutches and eggs of all nests, and the animals and eggs of this one.
local function clutch_load(s,nest)
  local clutches,eggs,here=0,0,s.local_count[nest.unit_number] or 0
  for _,list in ipairs{s.scout_jobs,s.assault_jobs} do
    for id,j in pairs(list) do
      clutches=clutches+1;eggs=eggs+j.remaining
      if id==nest.unit_number then here=here+j.remaining end
    end
  end
  return clutches,eggs,here
end

-- A nest holds one clutch of each kind. The room is the size of the largest clutch the
-- nest could start.
local function clutch_room(s,jobs,nest,rules)
  local clutches,eggs,here=clutch_load(s,nest)
  if jobs[nest.unit_number] or clutches>=rules.brood_clutches then return 0 end
  return math.max(0,math.min(rules.brood_stock-s.stock_size-eggs,most_here-here))
end

-- Whether the stocked animal lives and is a scout. A large stock is asked that again and again, so its record keeps
-- the answer (record.scout).
local function living_scout(record)
  if record.scout==false or not record.unit.valid then return false end
  if record.scout==nil then record.scout=units.is_scout(record.unit.name) end
  return record.scout
end

-- The records of the living scouts. With a large factory they are read once in a tick while no animal hatches or leaves
-- the stock: a draft of the planner asks for the scouts of one nest after another. It is worked out from the stock alone.
local seen_scouts={}
local function scout_records(s)
  if not work.crowded() or seen_scouts.stock~=s.stock or seen_scouts.tick~=game.tick or seen_scouts.born~=s.born or seen_scouts.size~=s.stock_size then
    seen_scouts={stock=s.stock,tick=game.tick,born=s.born,size=s.stock_size,list={}}
    for _,record in pairs(s.stock) do
      if living_scout(record) then table.insert(seen_scouts.list,record) end
    end
  end
  return seen_scouts.list
end

-- A scout clutch: two scouts at one recon credit each, hatching after 10 s.
local scout_batch,scout_price,scout_delay=2,1,600

-- The nursery keeps a minimum scout stock, which the planner tops up while no
-- mission leaves until six scouts, more with a large factory (rules.scouts_most), live on the map (ruling R11). Scout clutches are
-- paid from recon credits when they start and, as basic colony function, run
-- whether or not past experience is used.
-- Living scouts homed at a living nest, at home or out with a party, and queued scout eggs.
local function scout_stock(s)
  local count=0
  for _,record in ipairs(scout_records(s)) do
    if record.unit.valid and record.home.valid then count=count+1 end
  end
  for _,j in pairs(s.scout_jobs) do count=count+j.remaining end
  return count
end

-- The nursery's own scouts, at home or out with a party, and its queued scout eggs.
-- A trail takes a scout of its own nest only, so scouts homed elsewhere do not
-- stock the nursery (ruling R1).
local function nursery_stock(s,nest)
  local count=0
  for _,record in ipairs(scout_records(s)) do
    if record.origin==nest.unit_number and record.unit.valid then count=count+1 end
  end
  local job=s.scout_jobs[nest.unit_number]
  return count+(job and job.remaining or 0)
end

-- A scout clutch could start at the nest but for its price: model missions
-- run, the nest is a living local nest on a map that lets it hatch, and the
-- brood has room for the clutch.
local function scout_place(s,nest,rules)
  return rules.model_missions and local_nest(nest) and clutch_room(s,s.scout_jobs,nest,rules)>=scout_batch
end

local let_go

-- Scouts roam from one nest after another where no smoke reaches any. Those of the nests
-- before have no work there: the idle ones go, down to the most a colony keeps, or they would
-- fill the stock in a few hours.
local function dismiss(s,nursery,tick,most)
  local count=scout_stock(s)
  if count<=most or #budget.scent_origins(storage.fed_director,storage.fed_combat,tick)>0 then return end
  for _,id in ipairs(ordered.keys(s.stock)) do
    if count<=most then return end
    local record=s.stock[id]
    local u=record.unit
    if living_scout(record) and record.origin~=nursery.unit_number and not u.commandable.parent_group
        and not recruitment.pledged(id) then
      let_go(s,id,record)
      count=count-1
    end
  end
end

-- Starts a scout clutch at the nursery while the stock counted is below the
-- limit. The scouts' tier is chosen when they hatch. Without a nursery none starts.
local function start_scouts(tick,rules,nest,limit,stock)
  local s=state(tick)
  if not scout_place(s,nest,rules) or stock(s,nest)>=limit
    or not budget.spend_recon(storage.fed_director,scout_batch*scout_price,tick,rules) then return false end
  dismiss(s,nest,tick,rules.scouts_most)
  s.scout_jobs[nest.unit_number]={nest=nest,branch="scout",remaining=scout_batch,due=tick+scout_delay,
    expires=tick+scout_delay+1800}
  return true
end

local guard_area,homeward_ticks=20,3600
local function distance2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- Stocked scouts of a nest that are in no party, stand in its guard area and
-- are not walking home, by unit number.
function brood.scouts(nest)
  local list={}
  local s=storage and storage.fed_brood
  if not (s and nest and nest.valid) then return list end
  for _,record in ipairs(scout_records(s)) do
    local u=record.unit
    if record.origin==nest.unit_number and u.valid and not u.commandable.parent_group
        and not record.homing and distance2(u.position,nest.position)<=guard_area^2 then
      list[#list+1]=u
    end
  end
  table.sort(list,function(a,b) return a.unit_number<b.unit_number end)
  return list
end

-- The caller admits the scout to its party at once; a scout in a party is not offered again.
function brood.take_scout(nest)
  return brood.scouts(nest)[1]
end

-- The herds of every base, by base id. Those whose nest fell belong to the base each of them had last.
local function herds_by_base()
  local s,combat,all=storage.fed_brood,storage.fed_combat,{}
  local function add(base,herd)
    if not base then return end
    all[base.id]=all[base.id] or {}
    table.insert(all[base.id],herd)
  end
  for _,herd in pairs(s and herds(s) or {}) do
    local _,any=next(herd)
    if any.home.valid then add(bases.of(combat,any.home),herd)
    else
      for id,record in pairs(herd) do add(bases.get(combat,record.base),{[id]=record}) end
    end
  end
  return all
end

-- The stocked animals of the base by unit number. sorted is a table that the looks of one update share, empty before the
-- first (waiting).
local function animals_of(base_id,sorted)
  sorted.herds=sorted.herds or herds_by_base()
  sorted.bases=sorted.bases or {}
  local list=sorted.bases[base_id]
  if not list then
    local all={}
    list={}
    for _,herd in ipairs(sorted.herds[base_id] or {}) do
      for id,record in pairs(herd) do all[id]=record end
    end
    for i,id in ipairs(ordered.keys(all)) do list[i]=all[id] end
    sorted.bases[base_id]=list
  end
  return list
end

-- The stocked animal waits at its nest until somebody takes it. A fighter goes to a post of its own (nest_posts), so
-- that a clutch stands among the inhabitants and not in a block; without a free one it stays where it is. The few
-- scouts stay where they are too. looks is a table that all who look for a post in one step share, empty before the
-- first: the stock by bases (animals_of), what each base holds, and the seed at which the search of each nest goes on. A
-- post is held by an animal that waits: one that left, or whose group ended, gave it up. record.post is false where no
-- post was free, and nil for an animal of a save from before 0.41 that nobody has asked yet (rejoin).
local function wait_at_home(u,record,looks)
  record.post=nil
  if not units.is_scout(u.name) then
    local home,id=record.home,record.base or 0
    looks.held=looks.held or {}
    local held=looks.held[id]
    if not held then
      held={taken={},turrets={},from={}}
      looks.held[id]=held
      for _,other in ipairs(animals_of(id,looks)) do
        local ai=other.post and other.unit.valid and other.unit.commandable
        if ai and not ai.parent_group and units.standby(other.unit,ai.command) then nest_posts.take(held.taken,other.post) end
      end
      local base=bases.get(storage.fed_combat,record.base)
      for _,d in ipairs(base and base.book.defenses or {}) do
        if bases.standing(d) then held.turrets[#held.turrets+1]=d end
      end
    end
    local post,from=nest_posts.find(home,u.name,held.taken,held.turrets,held.from[home.unit_number])
    record.post,held.from[home.unit_number]=post or false,from
    if post then nest_posts.take(held.taken,post) end
  end
  units.wait_at_nest(u,record.post)
end

local function walk_home(u,homing)
  homing.failed_at,homing.walked=nil,nil
  u.commandable.set_command{type=defines.command.go_to_location,destination=homing.via and homing.via[1] or homing.tile,radius=2,
    distraction=defines.distraction.none}
end

-- So many animals more or fewer have a place in the stock and at the nest.
local function count_places(s,nest,n)
  local here=(s.local_count[nest] or 0)+n
  s.local_count[nest]=here>0 and here or nil
  s.stock_size=s.stock_size+n
end

-- The units, which wait with their wave for company (wave_dispatch.start), give their places free until they are home
-- again (record.placeless): the company has to hatch at the same nests.
function brood.make_room(list)
  local s=storage.fed_brood
  for _,unit in ipairs(list) do
    local record=s and s.stock[unit.unit_number]
    if record and not record.placeless then
      record.placeless=true
      count_places(s,record.origin,-1)
    end
  end
end

-- A scout that leaves its party alive waits at its nest again, as when it
-- hatched. Outside the nest's guard area it first walks to the nest's home
-- tile on its own, round the turrets its party knew, if given; it still counts toward the
-- stock but is not offered.
function brood.release(u,tick,turrets,looks)
  local s=storage.fed_brood
  local record=s and s.stock[u.unit_number]
  local home=record and record.home
  if record and record.placeless then
    record.placeless=nil
    count_places(s,record.origin,1)
  end
  if not (home and home.valid and home.surface==u.surface) or distance2(u.position,home.position)<=guard_area^2 then
    -- It may have been on its way to a nest that fell (rehome).
    if not (home and home.valid) then units.wait_at_nest(u)
    else
      record.homing=nil
      wait_at_home(u,record,looks or {})
    end
    return
  end
  local tile=arrival.home_point(home,u)
  record.homing={tile=tile,since=tick,reissues=0,via=(route.corners(u.position,tile,turrets or {}))}
  walk_home(u,record.homing)
end

-- The base a stocked animal belongs to: its home's, also once the home is gone.
local function base_of(record)
  local combat,home=storage.fed_combat,record.home
  if home.valid then return bases.of(combat,home) end
  return bases.get(combat,record.base)
end

-- A stocked fighter waits at its nest for a wave of its base. A hatchling is
-- part of its base's clutch (record.clutch) until the clutch goes, whatever
-- becomes of its nest (rehome). An inherited fighter (record.inherited) belongs
-- to no clutch and goes with any: one that the clutch left behind, and every one
-- whose group ended (rejoin): a wave, a trip, a defense or a colony party.
-- The fighters of a save from before the wave Director are the first clutch of
-- their base, as are its queued assault eggs. One left in the field walks home.
-- A fighter in a group or pledged to a trip stays with it, and a record from
-- before 0.7.3 names no home. Returns the ids of the bases with a living nest
-- that have such fighters or eggs, in order.
function brood.inherit(tick)
  local s=storage.fed_brood
  local found,looks={},{}
  if not s then return found end
  for _,id in ipairs(ordered.keys(s.stock)) do
    local record=s.stock[id]
    local u=record.unit
    if record.home and u.valid and u.force==game.forces.enemy and not units.is_scout(u.name)
        and not u.commandable.parent_group and not recruitment.pledged(id) then
      record.clutch=true
      brood.release(u,tick,nil,looks)
      local base=base_of(record)
      if bases.home(storage.fed_combat,base,u) then found[base.id]=true end
    end
  end
  for _,job in pairs(s.assault_jobs) do
    local base=bases.of(storage.fed_combat,job.nest)
    if base then found[base.id]=true end
  end
  return ordered.keys(found)
end

-- The base's fighters that wait for a wave, by unit number: the inherited ones,
-- and with clutch the hatchlings of its clutch. sorted is a table that all looks of one
-- update share, empty before the first: that one finds the nests of all bases for the
-- others. Who waits is read anew in each look, so it stays right while waves take clutches
-- along; it does not outlive the update, as animals hatch and nests fall.
local function waiting(base_id,clutch,sorted)
  local list,enemy={},game.forces.enemy
  for _,record in ipairs(animals_of(base_id,sorted or {})) do
    if (record.inherited or (clutch and record.clutch)) and record.unit.valid and record.unit.force==enemy then
      list[#list+1]=record
    end
  end
  return list
end

-- The fighters that came home from a group that ended and stand at the nests of each base, by base id, in no order.
function brood.returned(sorted)
  sorted.herds=sorted.herds or herds_by_base()
  local lists={}
  for id,held in pairs(sorted.herds) do
    for _,herd in ipairs(held) do
      for _,record in pairs(herd) do
        if record.inherited and not record.homing and record.unit.valid then
          lists[id]=lists[id] or {}
          table.insert(lists[id],record.unit)
        end
      end
    end
  end
  return lists
end

-- The number of living hatchlings of the base's clutch, and whether one of them
-- walks to its nest, or lost its nest and has not been sent to another yet.
function brood.clutch(base_id,sorted)
  local living,away=0,false
  for _,record in ipairs(waiting(base_id,true,sorted)) do
    if record.clutch then
      living=living+1
      away=away or record.homing~=nil or not record.home.valid
    end
  end
  return living,away
end

-- The base's inherited fighters, and with clutch those of its clutch, that are
-- free at their nests, and the records of the others. With a large factory (sorted.free) the looks of one update
-- read the fighters of a base once, until a wave takes them (brood.take).
function brood.free(base_id,clutch,sorted)
  local known=clutch and sorted and sorted.free and sorted.free[base_id]
  if known then return known.list,known.rest end
  local list,rest={},{}
  for _,record in ipairs(waiting(base_id,clutch,sorted)) do
    if not record.homing and record.home.valid and recruitment.eligible(record.unit,record.home) then
      list[#list+1]=record.unit
    else rest[#rest+1]=record end
  end
  if clutch and sorted and sorted.free then
    sorted.free[base_id]={list=list,rest=rest}
  end
  return list,rest
end

-- The fighters that are free at the base's nests are its clutch.
function brood.enlist(base_id,sorted)
  for _,unit in ipairs((brood.free(base_id,true,sorted))) do
    local record=storage.fed_brood.stock[unit.unit_number]
    record.clutch,record.inherited=true,nil
  end
end

-- Hands a wave the free ones. With any of them the clutch has gone: what it
-- leaves behind (in a fight or with a party) goes with a later clutch or wave.
function brood.take(base_id,clutch,sorted)
  local list,rest=brood.free(base_id,clutch,sorted)
  if #list==0 then return list end
  if sorted and sorted.free then sorted.free[base_id]=nil end
  local stock=storage.fed_brood.stock
  for _,unit in ipairs(list) do stock[unit.unit_number].inherited,stock[unit.unit_number].clutch=nil,nil end
  for _,record in ipairs(rest) do record.inherited,record.clutch=true,nil end
  return list
end

-- A clutch that comes back waits at its nests again.
function brood.wait(list,tick)
  local looks={}
  for _,unit in ipairs(list) do
    local record=storage.fed_brood.stock[unit.unit_number]
    if record then
      record.clutch=true
      brood.release(unit,tick,nil,looks)
    end
  end
end

-- The home walk of a released scout reports its own command result. The
-- event names a unit or a group; a stocked unit that still holds a command
-- did not report. A walk that succeeds more than 10 tiles from the home tile
-- is walked again, like a failed one. At a corner of its way it goes on to the next one.
function brood.command_completed(event)
  local s=storage.fed_brood
  local record=s and event.unit_number and s.stock[event.unit_number]
  local homing=record and record.homing
  local u=record and record.unit
  if not homing or event.was_distracted or not u.valid or u.commandable.command then return end
  local result=event.result
  local corner=homing.via and homing.via[1]
  if result==defines.behavior_result.success and corner and distance2(u.position,corner)<=10^2 then
    table.remove(homing.via,1)
    walk_home(u,homing)
  elseif result==defines.behavior_result.success then
    if not corner and distance2(u.position,homing.tile)<=10^2 then homing.walked=true else homing.walked,homing.failed_at=nil,event.tick end
  elseif result==defines.behavior_result.fail or result==defines.behavior_result.deleted then
    homing.walked,homing.failed_at=nil,event.tick
  end
  -- Where the stock is looked at in turns it has the next one, and does not stand where its walk ended until then.
  if s.stock_turn then
    s.walked=s.walked or {}
    s.walked[event.unit_number]=true
  end
end

function brood.ensure_scouts(tick,rules,nest) return start_scouts(tick,rules,nest,rules.scout_minimum,nursery_stock) end
function brood.top_up_scouts(tick,rules,nest) return start_scouts(tick,rules,nest,rules.scouts_most,scout_stock) end

-- Read-only: an offer never creates the brood state.
local unborn={scout_jobs={},assault_jobs={},stock={},herds={},stock_size=0,local_count={}}

-- Recon credits that only a scout clutch may spend: its price until one
-- clutch's worth of the nursery's own scouts is stocked or queued, while a
-- clutch could start there, so reconnaissance cannot starve the clutch where
-- trails leave (ruling R2). Topping the stock up to the minimum then competes
-- with reconnaissance. Without a nursery, or where no clutch can start, such
-- as on a peaceful map, nothing is held back.
function brood.scout_reserve(rules,nursery)
  local s=storage.fed_brood or unborn
  return scout_place(s,nursery,rules) and nursery_stock(s,nursery)<scout_batch and scout_batch*scout_price or 0
end

-- Assault clutches (R77) hatch a mix of units split by weight (largest
-- remainder, ties in mix order). The mix is what the nest itself
-- spawns at the current evolution, as a vanilla spawner does: each of its
-- result units is weighted by its spawn points, linearly between points and
-- held at the end values, so assault strength grows with evolution from
-- small to behemoth units. Only units with a known role (melee or ranged)
-- and a price are hatched: no flyer and no giant of another mod (compat.species). On the Nightmare difficulty the
-- Nightmare tier takes over a part of the behemoths from evolution 0.95 on, unless a mod made them worth more than
-- it is, as it does in the nests with Nightmare hatching; on any other difficulty no clutch holds it. A unit costs its fed-roles price in main-bank
-- credits and takes the nest's spawn cooldown at the current evolution
-- (spawn_cooldown.min at 0, .max at 1).
local function spawn_weight(points,evolution)
  local before,after
  for _,p in ipairs(points) do
    if p.evolution_factor<=evolution then before=p elseif not after then after=p end
  end
  if not before then return after and after.weight or 0 end
  if not after then return before.weight end
  local f=(evolution-before.evolution_factor)/(after.evolution_factor-before.evolution_factor)
  return before.weight+(after.weight-before.weight)*f
end

-- The nest's own spawn now: {{unit, w}} in result-unit order.
local function spawn_mix(nest)
  local evolution=nest.force.get_evolution_factor(nest.surface)
  local nightmare=settings.global["fed-difficulty"].value=="nightmare"
  local listed,mix={},{}
  local function add(name,w)
    if w>0 then mix[#mix+1]={unit=name,w=w} end
  end
  for _,d in ipairs(nest.prototype.result_units or {}) do listed[d.unit]=true end
  for _,d in ipairs(nest.prototype.result_units or {}) do
    local row=units.row(d.unit)
    local price=units.role(d.unit) and units.price(d.unit)
    local w=price and (nightmare or not (row and row.nightmare)) and spawn_weight(d.spawn_points,evolution) or 0
    local top=nightmare and units.nightmare[d.unit]
    if top and price and not listed[top] and (units.price(top) or 0)>=price then
      local moved=nightmare_nests.moved(w,spawn_weight(d.spawn_points,1),evolution)
      add(d.unit,w-moved)
      add(top,moved)
    else add(d.unit,w) end
  end
  return mix
end

-- The dearest unit that the nest spawns now (ties to the first name), as a mix of its own.
local function dearest(nest)
  local best
  for _,row in ipairs(spawn_mix(nest)) do
    local price=units.price(row.unit)
    if not best or price>best.price or price==best.price and row.unit<best.unit then best={unit=row.unit,price=price} end
  end
  return best and {{unit=best.unit,w=1}} or {}
end

-- The units an assault of the nest marches with besides its free units:
-- what the nest can hatch now at the current evolution, and what the
-- assault's clutches will hatch.
function brood.assault_spawn(nest,id)
  local names={}
  for _,row in ipairs(spawn_mix(nest)) do names[#names+1]=row.unit end
  -- Only the slowest of them counts, so the walk order decides nothing.
  local s=storage.fed_brood
  for _,j in pairs(s and s.assault_jobs or {}) do
    if j.assault==id then for _,name in ipairs(j.units) do names[#names+1]=name end end
  end
  return names
end

-- count units of the mix, split by weight: largest remainder, ties in mix
-- order. The remainders are kept as multiples of the total weight, so whole
-- weights split exactly. Nil for an empty mix.
local function split(mix,count)
  local total=0
  for _,r in ipairs(mix) do total=total+r.w end
  if total==0 then return end
  local rows,given={},0
  for i,r in ipairs(mix) do
    local n=math.floor(count*r.w/total)
    rows[i]={unit=r.unit,n=n,rest=count*r.w-n*total,i=i}
    given=given+n
  end
  local order={}
  for i,r in ipairs(rows) do order[i]=r end
  table.sort(order,function(a,b) if a.rest~=b.rest then return a.rest>b.rest end return a.i<b.i end)
  for i=1,count-given do order[i].n=order[i].n+1 end
  local list={}
  for _,r in ipairs(rows) do for _=1,r.n do list[#list+1]=r.unit end end
  return list
end

-- The places of the map's stock that assault clutches may still take: those of a scout
-- clutch stay free.
function brood.vacant(rules)
  local s=storage.fed_brood or unborn
  local places=rules.brood_stock-scout_batch-s.stock_size
  for _,list in ipairs{s.scout_jobs,s.assault_jobs} do
    for _,j in pairs(list) do places=places-j.remaining end
  end
  return places
end

-- The largest assault clutch the nest could start now. An assault always
-- leaves the next scout clutch its room (R85): one clutch slot, one scout
-- batch of the stock and, at the nursery, one scout batch of the nest's own
-- room. Assault units hold that room until they die, so the reserve holds
-- whatever the scout stock is now.
function brood.assault_room(nest,nursery,rules)
  local s=storage.fed_brood or unborn
  if not local_nest(nest) or (s.assault_jobs or {})[nest.unit_number] then return 0 end
  local clutches,eggs,here=clutch_load(s,nest)
  local slots,stock,own=rules.brood_clutches-clutches-1,rules.brood_stock-s.stock_size-eggs-scout_batch,most_here-here
  if nest==nursery then own=own-scout_batch end
  if slots<1 then return 0 end
  return math.max(0,math.min(stock,own))
end

-- The ticks the nest takes for an egg of an assault clutch. At runtime
-- spawn_cooldown.min is the cooldown at evolution 0 and .max at evolution 1
-- (2.0.77 and 2.1.25 read min=360, max=150 for biter spawners).
local function hatch_ticks(nest)
  local cooldown=nest.prototype.spawn_cooldown
  return cooldown.min+(cooldown.max-cooldown.min)*nest.force.get_evolution_factor(nest.surface)
end

-- How many places of the map's stock a base could have at most: those that nobody holds who stays whatever comes, the
-- scouts and, own naming the nests of the base, the fighters of other bases that are in no group.
local function left_over(s,places,own)
  for _,record in pairs(s.stock) do
    local u=record.unit
    if u.valid and (units.is_scout(u.name) or not own[record.origin] and not u.commandable.parent_group) then places=places-1 end
  end
  return math.max(0,places)
end

-- The room of a base's nests for one purchase that hatches within the ticks: the
-- largest assault clutch each of them could start now, in the given order, and the
-- most places all of them can have while no fighter of the base is out. Scouts
-- keep their places, and so do, of the
-- map's limit, the fighters of other bases that are in no group.
function brood.places(nests,nursery,ticks,rules)
  local s=storage.fed_brood or unborn
  local own,kept,left={},{},rules.brood_stock-scout_batch
  for _,n in ipairs(nests) do
    local id=n.unit_number
    own[id],kept[id]=true,0
    for _,record in pairs(herds(s)[id] or {}) do
      if record.unit.valid and units.is_scout(record.unit.name) then kept[id]=kept[id]+1 end
    end
  end
  local slots,stock=rules.brood_clutches-1,rules.brood_stock-scout_batch-s.stock_size
  for id,j in pairs(s.scout_jobs) do
    if own[id] then kept[id]=kept[id]+j.remaining end
    slots,stock,left=slots-1,stock-j.remaining,left-j.remaining
  end
  for id,j in pairs(s.assault_jobs or {}) do
    slots,stock=slots-1,stock-j.remaining
    if not own[id] then left=left-j.remaining end
  end
  local room,most={},0
  for i,n in ipairs(nests) do
    local hatching=math.floor(ticks/hatch_ticks(n))
    local now=slots>0 and math.max(0,math.min(brood.assault_room(n,nursery,rules),hatching,stock)) or 0
    if now>0 then slots,stock=slots-1,stock-now end
    room[i]=now
    if i<rules.brood_clutches then
      local here=most_here-kept[n.unit_number]-(n==nursery and scout_batch or 0)
      most=most+math.max(0,math.min(here,hatching))
    end
  end
  -- Who holds a place is counted only where all of the stock together could leave too few.
  return room,left-s.stock_size<most and math.min(most,left_over(s,left,own)) or most
end

-- Eggs queued in the clutches of one assault.
function brood.assault_eggs(id)
  local s=storage.fed_brood
  local eggs=0
  for _,j in pairs(s and s.assault_jobs or {}) do if j.assault==id then eggs=eggs+j.remaining end end
  return eggs
end

-- The tick at which the last egg of the assault hatches, nil without one.
function brood.hatched_by(id)
  local last
  for _,j in pairs(storage.fed_brood.assault_jobs) do
    if j.assault==id and (not last or j.due>last) then last=j.due end
  end
  return last
end

-- Starts an assault clutch at the nest: up to count units of the nest's own
-- spawn, with dear all of them the dearest one, in no more than the given slots, though always one of them,
-- no more than the brood room holds
-- and can hatch by the given tick, and the most of them the main bank pays
-- at their fed-roles prices, for no more than the given credits when a limit is given. The
-- bank pays at once; each egg keeps its price.
-- Returns the clutch size, its due tick, its units and its cost.
function brood.start_assault(nest,count,tick,rules,id,nursery,by,limit,dear,most_slots)
  local s=state(tick)
  s.assault_jobs=s.assault_jobs or {}
  local director=storage.fed_director
  local each=hatch_ticks(nest)
  count=math.min(count,brood.assault_room(nest,nursery,rules),math.floor((by-tick)/each))
  if count<1 or not director then return 0 end
  local mix=dear and dearest(nest) or spawn_mix(nest)
  for n=count,1,-1 do
    local list=split(mix,n)
    if not list then return 0 end
    local prices,cost,slots={},0,0
    for i,name in ipairs(list) do
      prices[i]=units.price(name)
      cost,slots=cost+prices[i],slots+units.slots(name)
    end
    if (n==1 or not most_slots or slots<=most_slots) and cost<=(limit or cost) and budget.spend_brood(director,cost,tick,rules) then
      local due=tick+math.ceil(n*each)
      s.spent=s.spent+cost
      s.assault_jobs[nest.unit_number]={nest=nest,units=list,prices=prices,remaining=n,due=due,expires=due+1800,assault=id}
      adaptation.ask(bases.get(storage.fed_combat,id),tick)
      return n,due,list,cost
    end
  end
  return 0
end

-- The stock and its per-nest count stop counting an animal.
local function forget(s,id,record)
  if not record.placeless then count_places(s,record.origin,-1) end
  leave_herd(s,id,record)
  s.stock[id]=nil
end

-- An animal died: where the stock is looked at in turns its place is free at once.
function brood.died(unit_number)
  local s=storage.fed_brood
  local record=s and s.stock_turn and s.stock[unit_number]
  if record then forget(s,unit_number,record) end
end

-- The stock lets an animal go. A scout of the Director that no party holds leaves the map
-- too: it is in no group that could take it, nothing of the Director looks at it again, and
-- every one left standing would be one more beside its replacement. Any other unit stays a
-- plain unit. Returns whether the scout was removed.
let_go=function(s,id,record)
  local u=record.unit
  forget(s,id,record)
  if units.is_scout(u.name) and u.force==game.forces.enemy and not u.commandable.parent_group
      and not recruitment.pledged(id) then
    u.destroy{raise_destroy=true}
    return true
  end
  return false
end

-- A walking scout reaches home within 7 tiles of the home tile, or within 10
-- once its walk completed: a lone walker is its own group centre. A walk that
-- failed is given again on the command-retry limits. A scout that cannot get
-- home in time leaves the stock and the map, so the minimum stock hatches a
-- replacement.
local function bring_home(s,ids,tick,looks)
  for _,id in ipairs(ids) do
    local record=s.stock[id]
    local homing=record and record.homing
    local u=homing and record.unit
    if homing and u.valid then
      local d=distance2(u.position,homing.tile)
      if d<=7^2 or (homing.walked and d<=10^2) then
        record.homing=nil
        wait_at_home(u,record,looks)
      elseif tick-homing.since>=homeward_ticks or (homing.failed_at and homing.reissues>=limits.reissues) then
        if not let_go(s,id,record) then u.commandable.set_command{type=defines.command.stop} end
      elseif homing.failed_at and tick-homing.failed_at>=limits.spacing then
        homing.reissues=homing.reissues+1
        walk_home(u,homing)
      end
    end
  end
end

-- A stocked fighter whose group ended stands or wanders where it was left, and
-- nothing takes it there: it goes home, inherited unless its clutch still waits.
-- One in a fight goes once the fight is over. One of an older save that waits in a block goes to its post.
local function rejoin(id,record,tick,looks)
  local u,home=record.unit,record.home
  local ai=u.commandable
  if units.is_scout(u.name) or record.homing or not (home and home.valid) or ai.parent_group or ai.distraction_command then return end
  -- Most of the stock waits at its posts: whether a party holds the animal is asked last, as that reads all parties.
  local waits=units.standby(u,ai.command)
  if waits and record.post~=nil or recruitment.pledged(id) then return end
  if waits then return wait_at_home(u,record,looks) end
  record.inherited=not record.clutch or nil
  brood.release(u,tick,nil,looks)
end

-- The animals of a wave that ended at home or in the field. Where the stock is looked at in turns they go to their nests
-- at once: they would stand in a block until the turn of their nests.
function brood.disband(list,tick)
  local s=storage.fed_brood
  if not (s and s.stock_turn) then return end
  local looks={}
  for _,unit in ipairs(list) do
    local record=unit.valid and s.stock[unit.unit_number]
    if record then rejoin(unit.unit_number,record,tick,looks) end
  end
end

-- A stocked animal belongs to its home's base. When the home dies it moves
-- to the living member of that base nearest to it and, outside a party,
-- walks there; with no member left it leaves the stock once it is in no party,
-- a scout the map too, any other unit as a plain unit. A record from before 0.7.3 names no home.
local function rehome(s,id,record,tick,looks)
  local combat=storage.fed_combat
  local u,home=record.unit,record.home
  if not home then return end
  if home.valid then
    local base=bases.of(combat,home)
    record.base=base and base.id or record.base
    return
  end
  local free=not u.commandable.parent_group
  local nest=bases.home(combat,bases.get(combat,record.base),u)
  if not nest then
    if free then let_go(s,id,record) end
    return
  end
  if not record.placeless then
    count_places(s,record.origin,-1)
    count_places(s,nest.unit_number,1)
  end
  leave_herd(s,id,record)
  record.origin,record.home=nest.unit_number,nest
  if s.herds then join_herd(s,id,record) end
  if free then brood.release(u,tick,nil,looks) end
end

local function prune(s,ids,tick,looks)
  local enemy,away=game.forces.enemy,strays.waiting()
  for _,id in ipairs(ids) do
    local record=s.stock[id]
    if not record.unit.valid then forget(s,id,record)
    elseif record.unit.force==enemy and not away[id] then
      rehome(s,id,record,tick,looks)
      -- A scout without a home left is gone.
      if record.unit.valid then rejoin(id,record,tick,looks) end
    end
  end
end

-- Hatchlings are placed in the nest's spawning area (R88), as the engine
-- places a spawner's own units: within its prototype's spawning radius of
-- the nest's edge (2.1.25 base spawners declare radius 2 and spacing 1 and
-- spawn about 4.7 tiles from their centre; 2.0.77 declares 10 and 3). Units
-- do not block each other's placement, so a clutch searched from one point
-- hatched on one tile, and units stacked exactly on one tile never move
-- (2.1 megabase: 12 of 19 and 14 of 41 assault units stood on one tile
-- through the whole muster, R82). Each hatchling therefore starts from its
-- own spot: rings one spacing apart from the area's rim inward, and on each
-- ring spots at least one spacing apart. Every spawner prototype declares
-- both values; a spacing below one tile is raised to one tile (R82), and a
-- radius below the spacing still holds one ring. An entity without them is
-- no spawner, and the engine never spawns units there either: nil.
local function spawning_area(nest)
  local proto=nest.prototype
  local radius,spacing=proto.spawning_radius,proto.spawning_spacing
  if not (radius and spacing) then return end
  spacing=math.max(1,spacing)
  radius=math.max(spacing,radius)
  local inner=proto.radius
  local rings,count={},0
  for k=0,math.ceil(radius/spacing-1e-9)-1 do
    local r=inner+radius-k*spacing
    -- Spots whose chord is the spacing; the rounding allowance keeps the
    -- six spots of a ring whose radius is the spacing itself.
    local slots=math.max(1,math.floor(math.pi/math.asin(math.min(1,spacing/(2*r)))+1e-9))
    rings[#rings+1]={r=r,slots=slots}
    count=count+slots
  end
  return {inner=inner,outer=inner+radius,radius=radius,spacing=spacing,rings=rings,count=count}
end

-- The n-th spot of the area, cycling through all of them.
local function spot(p,area,n)
  n=n%area.count
  for k,ring in ipairs(area.rings) do
    if n<ring.slots then
      -- Each ring is turned by a further share of a spot, so the rings'
      -- first spots do not line up on one ray.
      local angle=2*math.pi*(n+(k-1)/#area.rings)/ring.slots
      return {x=p.x+ring.r*math.cos(angle),y=p.y+ring.r*math.sin(angle)}
    end
    n=n-ring.slots
  end
end

-- A found position counts when it lies within the area and ground the unit can
-- walk on joins it to the nest's edge (nest_posts.joined).
-- The engine keeps positions on a 1/256-tile grid, so a spot on the rim may
-- come back up to 1/128 tile farther out.
local function joined(surface,name,c,area,pos)
  if distance2(pos,c)>(area.outer+1/128)^2 then return false end
  return nest_posts.joined(surface,name,c,area.inner,pos)
end

-- Each hatchling takes the next spot whose search finds joined ground. A nest
-- keeps one cursor, shared by every clutch it hatches, scouts and fighters
-- alike, so the hatchlings of one nest start from distinct spots. The cursor
-- runs through the area's spots in turn, so a spot comes round again only
-- after a full cycle, and by then an earlier hatchling may still stand on it,
-- as units do not block the search. A hatchery with no such spot in a whole
-- cycle is blocked, and a blocked hatchery keeps its clutch until the clutch
-- expires.
local function hatch_position(s,surface,name,nest,area)
  local cursor=s.spots[nest.unit_number]
  if not cursor then
    cursor={nest=nest,at=0}
    s.spots[nest.unit_number]=cursor
  end
  for _=1,area.count do
    local pos=surface.find_non_colliding_position(name,spot(nest.position,area,cursor.at),area.radius,area.spacing)
    cursor.at=(cursor.at+1)%area.count
    if pos and joined(surface,name,nest.position,area,pos) then return pos end
  end
end

-- The clutch's queued eggs fail: an assault clutch's main-bank credits for
-- them are lost, as nothing is refunded.
local function fail(s,j)
  s.failed=s.failed+j.remaining
  for i=1,j.prices and j.remaining or 0 do s.lost=s.lost+j.prices[i] end
end

-- An assault clutch names its units and their prices; what its base learned of the defence
-- decides what they resist as they hatch. A scout clutch hatches the scout
-- of the current evolution.
local function hatch(s,jobs,id,tick,rules,looks)
  local j=jobs[id]
  if not local_nest(j.nest) or tick>j.expires then
    fail(s,j);jobs[id]=nil;return
  end
  if tick<j.due then return end
  local surface=j.nest.surface
  local area=spawning_area(j.nest)
  if not area then return end
  local scout=not j.units and units.scout_name(j.nest.force.get_evolution_factor(surface),rules.difficulty=="nightmare")
  local base=bases.of(storage.fed_combat,j.nest)
  local answer=not scout and adaptation.plan(storage.fed_combat,base,nil,tick)
  for _=1,j.remaining do
    local name=scout or j.units[j.remaining]
    local pos=hatch_position(s,surface,name,j.nest,area)
    if not pos then break end
    -- Other mods hear of hatched units as of any script-built entity; the
    -- Director's own registration handler ignores units.
    local u=surface.create_entity{name=name,position=pos,force=j.nest.force,raise_built=true}
    if not u or not u.valid then break end
    if answer then adaptation.hatched(u,answer) end
    local record={unit=u,origin=id,home=j.nest,base=base and base.id,clutch=j.assault~=nil or nil}
    s.stock[u.unit_number]=record
    if s.herds then join_herd(s,u.unit_number,record) end
    wait_at_home(u,record,looks)
    count_places(s,id,1)
    s.born=s.born+1;j.remaining=j.remaining-1
    if j.branch=="scout" then funnel.count("scouts_hatched_auto",1,"scout") end
  end
  if j.remaining==0 then jobs[id]=nil end
end

-- Nest order also determines placement when two hatcheries share open ground.
local function hatch_all(s,jobs,tick,rules,looks)
  local ids={}
  for id in pairs(jobs) do ids[#ids+1]=id end
  table.sort(ids)
  for _,id in ipairs(ids) do hatch(s,jobs,id,tick,rules,looks) end
end

local function cancel(s,jobs)
  for _,job in pairs(jobs) do fail(s,job) end
end

function brood.suspend()
  local s=storage.fed_brood
  if not s then return end
  cancel(s,s.scout_jobs);cancel(s,s.assault_jobs or {})
  s.scout_jobs,s.assault_jobs={},{}
end

-- With a large factory the animals of so many nests are looked at in one update, every 60 ticks, in turns.
local LOOKS=6

-- The animals of the stock that have their look in this update, by unit number: with a large factory those of the next
-- nests, and those whose walk home ended since the last one.
local function turn(s,rules)
  if not (rules and rules.large_factory) then
    s.stock_turn=nil
    return ordered.keys(s.stock)
  end
  local all,nests=herds(s)
  nests,s.stock_turn=work.share(ordered.keys(all),LOOKS,s.stock_turn or 0)
  local share={}
  for id in pairs(s.walked or {}) do share[id]=s.stock[id] and true end
  s.walked=nil
  for _,nest in ipairs(nests) do
    for id in pairs(all[nest]) do share[id]=true end
  end
  return ordered.keys(share)
end

-- Scouts hatch at the given nursery whether or not past experience is used.
function brood.update(tick,rules,nursery)
  local s=storage.fed_brood
  -- All who look for a post in this update share it (wait_at_home).
  local looks={}
  if s and (next(s.stock) or next(s.scout_jobs) or next(s.assault_jobs or {})) then
    local share=turn(s,rules)
    prune(s,share,tick,looks)
    bring_home(s,share,tick,looks)
  end
  if not rules or not rules.model_missions then
    brood.suspend()
    return
  end
  s=state(tick)
  s.assault_jobs=s.assault_jobs or {}
  tidy_cursors(s)
  hatch_all(s,s.scout_jobs,tick,rules,looks)
  hatch_all(s,s.assault_jobs,tick,rules,looks)
  brood.ensure_scouts(tick,rules,nursery)
end

function brood.status()
  local s=storage.fed_brood or {}
  local queued=0
  for _,jobs in ipairs{s.scout_jobs or {},s.assault_jobs or {}} do
    for _,j in pairs(jobs) do queued=queued+j.remaining end
  end
  return {queued=queued,
    -- scout_stock reads the stock and jobs a brood not yet born lacks (unborn).
    scouts=scout_stock(storage.fed_brood or unborn),
    born=s.born or 0,stock=s.stock_size or 0,spent=s.spent or 0,
    failed=s.failed or 0,lost=s.lost or 0}
end

return brood
