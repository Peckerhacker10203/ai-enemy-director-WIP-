-- Target order estimates and the attack plan (spec 5.2.14): before it
-- attacks, a wave estimates from witnessed data and prototypes which seen
-- turrets it must kill and whether killing them first pays, and builds its
-- plan options, of which it takes the default. Seen turrets are the base book's defense sightings that
-- count as standing (targets.seen), less those the wave's own notes saw
-- destroyed or gone, plus those its notes alone hold standing (order.seen); a
-- sighting covers a point inside its reach, which holds the quality's range, and its arc.
-- Every estimate is plain arithmetic over ordered lists, so every peer computes
-- the same numbers. The module gives no command: wave_orders turns the option
-- into steps.
--
-- * Samples. A corridor is sampled every 4 tiles along its path from the
--   staging point (path[2]) to the objective (the last point), and on the
--   4-tile grid of the objective area (radius 8).
-- * Suppression set (point 2). The seen turrets covering any sample of the
--   corridor: killing them opens it, and no other turret matters (point 3:
--   a coverage gap, not a wall gap), so the set is every one of them, not
--   a smaller cover (decision 40). A gun that reaches farther than anybody can keep out of
--   (defences.wave_reach) is in none: it only fires, as the estimate counts it. The wave attacks them in the focus order below.
-- * Wave damage (point 4). Each member, a chain's support group included
--   (wave_roster), deals its prototype's attack per cooldown: the damage of
--   its attack's instant effects and projectiles times the damage modifier.
--   A spitter of fed-roles (units.role ranged) spits a stream, whose damage
--   the runtime does not expose: its damage is its damage modifier as acid,
--   as the role table defines it. That of another mod deals what the data stage
--   read (compat.species), and one whose damage nobody could read counts nothing.
--   Against a turret each hit counts (damage - decrease) x (1 - percent)
--   of the turret prototype's resistance to its type, at least 0; a
--   prototype without one resists nothing.
-- * Time to kill: the turret's health as seen (entity.health while a member
--   sees it, else the prototype's maximum at the quality it was seen with)
--   over the wave's DPS less the repair rate for the turret's kind, in ticks
--   rounded up: the higher of the base's (book.repair) and the wave's own,
--   filed in its notes and not delivered yet, 0 when never observed or not for
--   36,000 ticks. A turret whose repair reaches the DPS is unkillable: it has
--   no time to kill, and the estimate says killable=false and holds no time
--   under fire, damage taken or cost, so no infinite number ever reaches
--   storage. A wave
--   with a member that cannot move (speed 0) never walks a corridor that
--   enters seen reach, nor to a turret: its estimate is killable=false as well; a walk
--   outside every reach takes no time.
-- * Focus order (the suppression set as it is attacked): by the way of the wave. From where
--   it turns on the set it takes the turret with the least walk and time to kill together,
--   from there the next, ties to the lower unit number, unkillable turrets last. So it opens
--   the front row before it goes at what stands behind it. It turns on the set at its
--   staging point, on a way round at the last corner before a turret of the set fires on
--   the way, and where it stands once the staging point lies behind it (corridor.from).
-- * Time under fire: the corridor path's length inside seen reach at the
--   wave's group pace, plus the time to kill of the set and the walks between its turrets:
--   what the way to each is longer than going on to the goal.
-- * Damage taken: each seen turret fires at the observed rate of its kind (defences.key)
--   (book.fire, damage per second before its victims' resistances, while the
--   base has one of the last 36,000 ticks), else at the prior of its shot
--   (campaign/turret_fire). Resistances
--   take their part of each hit, so the hits of the prior are scaled to the mean hit
--   observed with the rate (book.fire hit): the ammunition loaded may hit harder. It
--   fires while the walk is inside its own reach, and on, while it covers the
--   corridor, until it dies in focus order (a turret outside the set until the
--   set is dead). Within its dead zone it does not (turret_cover).
-- * Priors (campaign/turret_fire): a turret firing on the wave with an unknown prior and no
--   observed rate counts as two gun turrets, makes the estimate prior_known=false and its
--   chance medium at best: a guess is no reason to go before a way that is known.
-- * A sighting whose prototype a removed mod took away stands for nothing:
--   it dies at once and deals no damage.
-- * Win chance: the share of the wave's slots alive when the set is dead.
--   Members absorb the damage weakest first (effective health against the
--   turrets' damage types after their own resistances, ties to the lower
--   unit number); an unkillable set wins nothing. high from 0.6, medium
--   from 0.3, else low.
-- * Traps of the base (ruling T37-12), for a wave that is not inside: the walk in one
--   counts as time under fire, and the share of the slots lost there is gone from the
--   win chance. What fires there nobody may have seen.
-- * Destroyed value: the witnessed targets in the objective area, the
--   objective twice, once the band is medium or high; 0 when low.
-- * What a way costs: of two estimates the one with the higher win chance is the cheaper,
--   then the one with fewer slots lost in traps, then the one whose fire is known, then the
--   one that takes less damage, at last the one with less time under fire. Overlapping
--   reaches count once in the time, so six turrets on a short stretch take less of it than
--   one on a longer stretch.
-- * Corridors: the direct, left, right and around approaches (wave_staging) and one
--   corridor per filed weak point leading to the target, each through its
--   weak point from its own staging point: the direct one toward the weak point, at least
--   12 tiles before it. The weak points are the one
--   the target card was seen through, then every scout-filed weak point of
--   the book (5.7.3) within 24 tiles of the walk from the anchor to the goal
--   that no seen turret covers (turret_cover.covered), then every breach that
--   still counts as a weak point within those 24 tiles; one per section
--   (the position to a tile), at most 4. Killable corridors come first,
--   sorted by what they cost; ties to the one on which the group comes
--   near the reach of fewer turrets, then to direct, left, right, around, then
--   the weak points in that order. Beside a weak point a way round counts only where it is
--   under less fire and leads over ground that a scout saw open, round the end of a line
--   its base holds (book.line_ends): nobody sees the walls between the turrets, and a hole
--   the base knows keeps its rank before a way that may end at one.
-- * A wave that stands nearer to its goal than its approaches stage, as one does that
--   walked in before it knew of the line, goes on from there where none of them is
--   safer: its only approach is the straight walk.
-- * A wave's corridors are worked out again at once for another target,
--   or changed repair rates in its notes, and for a changed set of seen
--   turrets at most once per 120 ticks (wave.planned); otherwise the plan
--   stands. A merge or a split drops it, since it counts the wave's units.
--   A wave already attacking keeps the corridor it chose: its re-plan
--   (point 6, order.refresh) works out only that corridor's set and estimate again.
-- * The plan options (point 7, order.options) and the default: see there. Two
--   readings shape the default. The destroyed value counts the targets at
--   the objective, the same for every way to it, so among a target's
--   options with a medium or high win chance it never differs, and the
--   default is the one that costs the least. The direct strike
--   kills the same set as the suppression on its approach in the same time, only
--   unfocused, so it takes more damage; a tie goes to the suppression, the first option.
--
-- A corridor is {kind="direct"|"left"|"right"|"around"|"weak"|"peripheral",
-- staging=, path=, exposure=, near=, limit=, weak_point={position, radius}, section=,
-- objective=, from=, set=, estimate=, cost=the time under fire}; limit is how long a way round may be
-- (wave_staging); weak_point and section
-- only through a weak point, objective (the card) only for a peripheral
-- strike, whose path runs straight from where the wave stands, or as one of the kind around round what fires on
-- that. avoided marks the way of a
-- wave that went on from a target it reached past a line (order.avoided).
local bases=require('field.bases')
local ordered=require('field.ordered')
local turret_cover=require('field.turret_cover')
local line_notes=require('field.line_notes')
local exposure=require('field.walk_exposure')
local woods=require('field.woods')
local seen_turret=require('field.seen_turret')
local deadlines=require('field.deadlines')
local route=require('field.route')
local traps=require('field.traps')
local breach=require('field.breach')
local intel=require('field.intelligence')
local funnel=require('field.funnel')
local defences=require('compat.defences')
local fire=require('campaign.turret_fire')
local resistance=require('campaign.resistance')
local units=require('campaign.brood_units')
local roster=require('campaign.wave_roster')
local staging=require('campaign.wave_staging')
local wave_cards=require('campaign.wave_cards')
local targets=require('campaign.wave_targets')
local order={sample=4,objective_area=8,attack_radius=16,replan_ticks=120,high=0.6,medium=0.3,weak_corridors=4,
  peripheral_targets=3,further_places=6,further_turrets=48}

local SAMPLE,AREA,ATTACK_RADIUS,REPLAN=order.sample,order.objective_area,order.attack_radius,order.replan_ticks
local HIGH,MEDIUM,WEAK_CORRIDORS,PERIPHERAL=order.high,order.medium,order.weak_corridors,order.peripheral_targets
local FURTHER,CROWD=order.further_places,order.further_turrets
-- The win chances, best first.
local BANDS={high=1,medium=2,low=3}
-- The best chance against a gun whose fire is only guessed, just below high.
local GUESSED=HIGH-0.01
local INF=math.huge
local KINDS={direct=1,left=2,right=3,around=4,weak=5}
-- On the 2.0 branch only what fights heals: the engine leaves walls, gates and chests as they are, whatever their prototype says.
local walls_heal=not (script and script.active_mods and script.active_mods.base:match('^2%.0%.'))

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function dist(a,b) return math.sqrt(dist2(a,b)) end
local function point(p) return {x=p.x,y=p.y} end
local function section(p) return string.format('%d,%d',math.floor(p.x+.5),math.floor(p.y+.5)) end

local services
-- The wave services: slots_of(name); coming(wave), true while another wave
-- of the base walks to a staging point the wave would merge at.
function order.bind(given) services=given end

local function wave_services()
  return assert(services,'campaign.waves binds the target order services when it loads; require it first')
end

-- True while another wave of the base walks to a staging point the wave
-- would merge at.
function order.coming(wave) return wave_services().coming(wave) end

-- R86: on the way through a weak point the wave attacks only within an
-- area that never reaches into a seen turret's reach (at most 16 tiles, at
-- least 1).
function order.through_radius(p,seen)
  local radius=ATTACK_RADIUS
  for _,t in ipairs(seen) do radius=math.min(radius,turret_cover.off(t,p)) end
  return math.max(1,math.floor(radius))
end

-- Whether the wave came to where it fights past the fire of a line: through a hole, or round
-- an end of it, also when it has gone on to another target since (corridor.avoided).
function order.avoided(wave)
  local c=wave.corridor
  return wave.inside~=nil or wave.breach~=nil or c~=nil and (c.kind=='weak' or c.kind=='around' or c.avoided==true)
end

-- The radius of the wave's strike at its goal: 16 tiles, and for a wave that avoided the fire
-- of a line less where that area would reach into a seen turret's reach: it must not be drawn
-- into it after all. One that attacks a line head-on fights what stands there. A smaller
-- strike still holds the building at the goal (its card) and the range of the member that
-- comes nearest to it. A goal that lies in a reach itself is fought for as a whole.
function order.strike_radius(s,wave,goal,card)
  if not order.avoided(wave) then return ATTACK_RADIUS end
  local seen=order.seen(s,wave)
  if turret_cover.in_reach(seen,goal) then return ATTACK_RADIUS end
  local members=roster.units(wave)
  local proto=card and prototypes.entity[card.name]
  local needed=math.ceil((proto and proto.radius or 0)+(members[1] and roster.shortest(members) or 0))
  return math.min(ATTACK_RADIUS,math.max(needed,order.through_radius(goal,seen)))
end

-- The corridor's sample points: every 4 tiles from the staging point along
-- the path, then the 4-tile grid of the objective area.
local function samples(corridor)
  local list={}
  local path=corridor.path
  local d=0
  for i=2,#path-1 do
    local a,b=path[i],path[i+1]
    local length=math.sqrt(dist2(a,b))
    while d<length do
      list[#list+1]={x=a.x+(b.x-a.x)*d/length,y=a.y+(b.y-a.y)*d/length}
      d=d+SAMPLE
    end
    d=d-length
  end
  local goal=path[#path]
  for dx=-AREA,AREA,SAMPLE do
    for dy=-AREA,AREA,SAMPLE do
      if dx*dx+dy*dy<=AREA*AREA then list[#list+1]={x=goal.x+dx,y=goal.y+dy} end
    end
  end
  return list
end

-- How many of the points the turret covers.
local function covered(t,points)
  local x,y,limit,n=t.position.x,t.position.y,turret_cover.reach2(t),0
  for _,p in ipairs(points) do
    local d2=(p.x-x)^2+(p.y-y)^2
    if d2<limit and not turret_cover.too_near(t,d2) and turret_cover.aims(t,p) then n=n+1 end
  end
  return n
end

-- Point 2: the seen turrets covering the corridor, in the order given, but for those nobody can keep
-- out of: a wave does not cross the map for them first. counted holds the
-- number of samples by the turret's id where the caller has it (way_of).
function order.suppression_set(turrets,corridor,counted)
  local list,set=not counted and samples(corridor),{}
  for _,t in ipairs(turrets) do
    if not defences.beyond(t.name,defences.wave_reach) and (counted and counted[t.id] or covered(t,list))>0 then set[#set+1]=t end
  end
  return set
end

-- A member's attack: a spitter's damage modifier as acid, what the data stage read of a shooter of another
-- mod, else its prototype's.
local function member_attack(unit)
  if units.role(unit.name)=='ranged' then
    local foreign=units.foreign(unit.name)
    if foreign then return foreign.attack end
    local a=unit.prototype.attack_parameters
    return {hits={{amount=a.damage_modifier,type='acid'}},cooldown=a.cooldown}
  end
  return fire.attack(unit.name,unit.prototype)
end

-- The damage the hits deal after the resistances, at least 0 per hit.
local function resisted(hits,resistances)
  local total=0
  for _,hit in ipairs(hits) do
    local r=resistances and resistances[hit.type]
    total=total+(r and math.max(0,(hit.amount-r.decrease)*(1-r.percent)) or hit.amount)
  end
  return total
end

-- How long the units need to tear a building down, as a function of its prototype and its quality: the ticks, nil
-- for one they cannot hurt, or that heals as fast. Biters need room beside it: 12 get at a wall of one tile, and 8 more at
-- each tile a building is larger (30 small biters: 300 ticks for a wall, as measured); spitters
-- all shoot.
function order.felling(members)
  local kinds,list={},{}
  for _,unit in ipairs(members) do
    local kind=kinds[unit.name]
    if not kind then
      kind={attack=member_attack(unit),ranged=units.role(unit.name)=='ranged',count=0}
      kinds[unit.name]=kind
      list[#list+1]=kind
    end
    kind.count=kind.count+1
  end
  return function(proto,quality)
    local health=proto.get_max_health(quality)
    local healing=(walls_heal or proto.attack_parameters) and proto.healing_per_tick or 0
    local near,far,biters=0,0,0
    for _,kind in ipairs(list) do
      local a=kind.attack
      local dps=a and a.cooldown>0 and kind.count*resisted(a.hits,proto.resistances)*60/a.cooldown or 0
      if kind.ranged then far=far+dps else near,biters=near+dps,biters+kind.count end
    end
    local room=4+4*(proto.tile_width+proto.tile_height)
    local dps=far+near*math.min(1,room/math.max(1,biters))-healing*60
    return health and dps>0 and health/dps*60 or nil
  end
end

local function repair_rate(held,key,tick)
  local row=fire.observed(held,'repair',key,tick)
  return row and row.rate or 0
end

-- What one piece of work reads of the wave once, and no longer than that: its steps hand it on to one another. The seen
-- turrets, those of them it plans by, the current cards of its base, its members by prototype name and by what
-- they resist, and for each
-- turret name what it deals and takes (gun_of).
function order.view(s,wave,tick)
  local base=bases.get(s,wave.base)
  local view={tick=tick,base=base,book=base and base.book or {},own=wave.notes or {},seen=wave_cards.turrets(s,wave),
    members=roster.units(wave),kinds={},slots=0,cards={},guns={},health={},ways={}}
  view.planned=defences.avoidable(view.seen,defences.wave_reach)
  view.pace=deadlines.pace(view.members)
  for _,card in ipairs(view.book.cards or {}) do
    if card.seen<=tick and tick-card.seen<=targets.card_ticks then view.cards[#view.cards+1]=card end
  end
  local kinds,slots_of={},wave_services().slots_of
  for _,unit in ipairs(view.members) do
    local mark=resistance.of(unit)
    local key=mark and unit.name..' '..mark.against..' '..mark.step or unit.name
    local kind=kinds[key]
    if not kind then
      kind={key=key,attack=member_attack(unit),resistances=resistance.against(unit),slots=slots_of(unit.name),units={}}
      kinds[key]=kind
      view.kinds[#view.kinds+1]=kind
    end
    kind.units[#kind.units+1]={health=unit.health,number=unit.unit_number}
    view.slots=view.slots+kind.slots
  end
  for _,kind in ipairs(view.kinds) do
    table.sort(kind.units,function(a,b) return a.health<b.health or a.health==b.health and a.number<b.number end)
  end
  return view
end

-- The corridor as the seen turrets meet it: those that fire on the walk or the objective
-- area (seen), and how many of its samples each covers, by id (covered). With a limit nil
-- where more than so many do.
local function way_of(view,corridor,limit)
  local way=view.ways[corridor.path]
  if way then return way end
  local seen=turret_cover.near_walk(view.seen,corridor.path,AREA,limit)
  if not seen then return end
  way={seen=seen,covered={}}
  local points=samples(corridor)
  for _,t in ipairs(seen) do way.covered[t.id]=covered(t,points) end
  view.ways[corridor.path]=way
  return way
end

-- How many times longer the group walks under fire on the corridor than on open ground: what the woods cost from
-- the first reach it enters to the goal.
local function slowness(way,path)
  if not way.slow then
    local rest=exposure.rest(way.seen,path)
    way.slow=rest and woods.slowness(rest) or 1
  end
  return way.slow
end

-- The seen turret's kind: the damage per second the members deal to it after its
-- resistances, the repair observed, and what it fires (turret_fire.of). Empty for a name no loaded mod defines.
local function gun_of(view,t)
  local gun=view.guns[t.name]
  if gun then return gun end
  gun={taken={}}
  view.guns[t.name]=gun
  local proto=prototypes.entity[t.name]
  if not proto then return gun end
  gun.proto,gun.dps=proto,0
  for _,kind in ipairs(view.kinds) do
    local a=kind.attack
    if a and a.cooldown>0 then gun.dps=gun.dps+#kind.units*resisted(a.hits,proto.resistances)*60/a.cooldown end
  end
  local key=defences.key(t.name,proto)
  gun.repair=math.max(repair_rate(view.book,key,view.tick),repair_rate(view.own,key,view.tick))
  gun.shot=fire.of(view.book,t.name,proto,view.tick)
  return gun
end

-- The share of the gun's damage that a unit of the kind takes after its resistances.
local function taken(gun,kind)
  local share=gun.taken[kind.key]
  if not share then
    share=gun.shot.raw>0 and resisted(gun.shot.hits,kind.resistances)/gun.shot.raw or 1
    gun.taken[kind.key]=share
  end
  return share
end

-- The places the members see from and how far, and the box around all they see.
local function eyes(view)
  if view.eyes then return view.eyes end
  local list={left=INF,top=INF,right=-INF,bottom=-INF}
  view.eyes=list
  for i,unit in ipairs(view.members) do
    local p,sight=unit.position,units.sight(unit)
    list[i]={x=p.x,y=p.y,sight2=sight^2,unit=unit}
    list.left,list.right=math.min(list.left,p.x-sight),math.max(list.right,p.x+sight)
    list.top,list.bottom=math.min(list.top,p.y-sight),math.max(list.bottom,p.y+sight)
  end
  return list
end

-- The entity of the seen turret when a member sees its place, or nil.
local function in_sight(view,t)
  local list,p=eyes(view),t.position
  if p.x<list.left or p.x>list.right or p.y<list.top or p.y>list.bottom then return end
  for _,eye in ipairs(list) do
    if (p.x-eye.x)^2+(p.y-eye.y)^2<=eye.sight2 then
      return seen_turret.find(t.id,{name=t.name,position=p,surface=eye.unit.surface.name})
    end
  end
end

-- The turret's health as seen: the entity's while a member sees it, else
-- its prototype's maximum at the quality it was seen with. A quality whose
-- mod was removed counts as normal.
local function health(view,t,proto)
  local known=view.health[t.id]
  if known then return known end
  local e=in_sight(view,t)
  known=e and e.health or proto.get_max_health(t.quality and prototypes.quality[t.quality])
  view.health[t.id]=known
  return known
end

-- The share of the members' slots alive after the incoming damage, each
-- {amount, gun}: members absorb it weakest first.
local function survivors(view,incoming)
  if view.slots==0 then return 0 end
  local left,dead,rows=0,0,{}
  for _,row in ipairs(incoming) do left=left+row.amount end
  if left==0 then return 1 end
  for i,kind in ipairs(view.kinds) do
    local share=0
    for _,row in ipairs(incoming) do share=share+row.amount*taken(row.gun,kind) end
    rows[i]={kind=kind,factor=share/left,next=1}
  end
  while true do
    local best,least,number
    for _,row in ipairs(rows) do
      local unit=row.factor>0 and row.kind.units[row.next]
      local ehp=unit and unit.health/row.factor
      if ehp and (not best or ehp<least or ehp==least and unit.number<number) then best,least,number=row,ehp,unit.number end
    end
    if not best or left<least then return (view.slots-dead)/view.slots end
    left,dead,best.next=left-least,dead+best.kind.slots,best.next+1
  end
end

local function band(win)
  if win>=HIGH then return 'high' end
  if win>=MEDIUM then return 'medium' end
  return 'low'
end

-- The turrets that the wave plans its ways by: of those it counts as standing the ones it can keep out of (defences).
function order.seen(s,wave) return defences.avoidable(wave_cards.turrets(s,wave),defences.wave_reach) end

-- Whether the wave stands in a factory: it came through a hole of its line, or where it last razed something (wave.razed)
-- is no outpost. Who comes round the open end of a line crosses none, and nothing else tells that it is in.
function order.within(s,wave,tick)
  if wave.inside then return true end
  local base=wave.razed and bases.get(s,wave.base)
  return base~=nil and not targets.outpost(base.book,wave.razed,tick,order.seen(s,wave))
end

-- The ticks the wave needs to kill each turret of the set by its id, none for
-- one that repair keeps up: its health as seen over the members' damage less
-- the repair observed. Second whether it can kill them all.
local function times_to_kill(view,set)
  local ttk,killable={},true
  for _,t in ipairs(set) do
    local gun=gun_of(view,t)
    if not gun.proto then ttk[t.id]=0
    elseif gun.dps>gun.repair then ttk[t.id]=math.ceil(health(view,t,gun.proto)/(gun.dps-gun.repair)*60)
    else killable=false end
  end
  return ttk,killable
end

-- The ticks the group walks the tiles; none for a walk of no length, whatever the pace.
local function walk(length,pace) return length>0 and length/pace or 0 end

-- The turrets in focus order (point 5) for a wave that starts from the point: the one it
-- has killed first, then on from there, those it cannot kill last, ties to the lower unit
-- number. A group that cannot move goes by the time to kill alone.
local function in_focus_order(set,ttk,from,pace)
  local focus,rest={},{}
  for i,t in ipairs(set) do rest[i]=t end
  while rest[1] do
    local best,least
    for i,t in ipairs(rest) do
      local kill=ttk[t.id]
      local done=(pace>0 and walk(dist(from,t.position),pace) or 0)+(kill or 0)
      local first=best and ttk[rest[best].id]
      local sooner
      if not best then sooner=true
      elseif (kill==nil)~=(first==nil) then sooner=kill~=nil
      elseif done~=least then sooner=done<least
      else sooner=t.id<rest[best].id end
      if sooner then best,least=i,done end
    end
    local t=table.remove(rest,best)
    focus[#focus+1],from=t,t.position
  end
  return focus
end

-- The last corner of a way round before a turret of the set fires on the way, as its place
-- in the path.
function order.last_corner(path,set)
  local i=2
  while i<#path-1 and turret_cover.exposure(set,{path[i],path[i+1]})==0 do i=i+1 end
  return i
end

-- Where the wave turns on the set of the corridor.
local function turns_at(corridor,set)
  if corridor.from then return corridor.from end
  if corridor.kind=='around' then return corridor.path[order.last_corner(corridor.path,set)] end
  return corridor.staging or corridor.path[2]
end

-- The slots lost in the traps of the wave's base that the walk along the path enters,
-- and those traps. A wave that is inside has them behind it.
local function trapped(base,wave,path)
  if not base or wave.inside then return 0,{} end
  return (traps.exposure(base.book,path)),traps.circles(base.book)
end

-- Point 4: what suppressing the set on the corridor costs and gains. A
-- focused wave kills the set one by one, each turret firing until it dies;
-- an unfocused one (a direct strike) kills it in the same time, but every
-- turret of the set fires until the whole set is dead. The objective is
-- the corridor's (a peripheral strike's card), else the wave target's card.
function order.estimate(s,wave,corridor,set,tick,unfocused,view)
  view=view or order.view(s,wave,tick)
  local way,pace=way_of(view,corridor),view.pace
  local ttk,killable=times_to_kill(view,set)
  local from,goal=turns_at(corridor,set),corridor.path[#corridor.path]
  local row=in_focus_order(set,ttk,from,pace)
  local focus={}
  for i,t in ipairs(row) do focus[i]=t.id end
  local hopeless={ttk=ttk,focus=focus,killable=false,win=0,band='low',destroyed_value=0}
  -- A group that cannot move comes to no turret.
  if not killable or row[1] and not (pace>0) then return hopeless end
  local dies,killing,stops={},0,{}
  for _,t in ipairs(row) do
    local p,before=t.position,killing
    killing=killing+walk(dist(from,p)+dist(p,goal)-dist(from,goal),pace)+ttk[t.id]
    dies[t.id],from=killing,p
    stops[#stops+1]={position=p,ticks=killing-before,done=killing}
  end
  if unfocused then
    for _,id in ipairs(focus) do dies[id]=killing end
  end
  local lost,shut=trapped(view.base,wave,corridor.path)
  for _,t in ipairs(way.seen) do shut[#shut+1]=t end
  local exposed=exposure.length(shut,corridor.path)
  -- A member that cannot move (speed 0) never walks a corridor in reach.
  if exposed>0 and not (pace>0) then return hopeless end
  local slow=slowness(way,corridor.path)
  local time_under_fire=walk(exposed,pace)*slow+killing
  -- How long the turret fires while the wave fights: until it dies, or the set is dead. A wave that
  -- stands at a turret of the set in its dead zone, or at the turret itself, has peace of it.
  local function fires(t)
    local till=dies[t.id] or (way.covered[t.id]>0 and killing or 0)
    if not t.dead then return till end
    local ticks=0
    for _,stop in ipairs(stops) do
      if stop.done<=till and not turret_cover.too_near(t,dist2(stop.position,t.position)) then ticks=ticks+stop.ticks end
    end
    return ticks
  end
  local incoming,taken_all,prior_known={},0,true
  for _,t in ipairs(way.seen) do
    local gun=gun_of(view,t)
    if gun.proto then
      local ticks=walk(exposure.within(t,corridor.path),pace)*slow+fires(t)
      if ticks>0 and not gun.shot.known then prior_known=false end
      if gun.shot.per_second>0 and ticks>0 then
        local amount=gun.shot.per_second*ticks/60
        incoming[#incoming+1]={amount=amount,gun=gun}
        taken_all=taken_all+amount
      end
    end
  end
  local win=math.max(0,survivors(view,incoming)-(lost>0 and lost/wave.slots or 0))
  if not prior_known then win=math.min(win,GUESSED) end
  local value=0
  if band(win)~='low' then
    local objective=corridor.objective or (wave.target and wave.target.card)
    for _,card in ipairs(view.cards) do
      if dist2(card.position,goal)<=AREA^2 then
        value=value+(card.purpose_rank or 0)*(objective and card.id==objective.id and 2 or 1)
      end
    end
  end
  return {ttk=ttk,focus=focus,killable=true,prior_known=prior_known,trapped=lost,time_under_fire=time_under_fire,
    damage_taken=taken_all,win=win,band=band(win),destroyed_value=value}
end

-- The weak points of the base leading to the target, one per section, at most 4:
-- the one its card was seen through, the book's uncovered scout-filed weak
-- points near the walk, none of them a trap, then the breaches the book holds as weak
-- points near it, less those the wave saw closed.
function order.weak_points(base,wave,target,seen,tick)
  local list,taken={},{}
  local function add(p)
    local key=section(p)
    if not taken[key] and #list<WEAK_CORRIDORS and not traps.at(base.book,p) then
      taken[key]=true
      list[#list+1]=p
    end
  end
  local book,card=base.book,target.card
  local w=card and card.weak_point and line_notes.find_weak_point(book.weak_points or {},card.weak_point)
  if w then add(w.position) end
  for _,row in ipairs(book.weak_points or {}) do
    if breach.near_walk(row.position,base.anchor,target.goal) and not turret_cover.covered(seen,row.position) then
      add(row.position)
    end
  end
  for _,b in ipairs(breach.weak_points(book,base.anchor,target.goal,tick)) do
    if not intel.closed(wave.notes or {},b) then add(b.position) end
  end
  return list
end

-- Whether the way leads round the end of a line where a scout saw the ground open: it
-- crosses what would be the line beyond a filed end, no farther out than the scout saw and
-- than a way keeps off a turret.
local function seen_open(book,path,spread)
  local off=route.margin+spread+route.cell
  for _,e in ipairs(book.line_ends or {}) do
    local r=math.rad(e.heading)
    local dx,dy=math.cos(r),math.sin(r)
    for i=1,#path-1 do
      local ax,ay,bx,by=path[i].x-e.position.x,path[i].y-e.position.y,path[i+1].x-e.position.x,path[i+1].y-e.position.y
      local a,b=ax*dy-ay*dx,bx*dy-by*dx
      if (a<0)~=(b<0) then
        local out=((ax*dx+ay*dy)*b-(bx*dx+by*dy)*a)/(b-a)
        if out>0 and out<=e.open+off then return true end
      end
    end
  end
  return false
end

-- The approaches to the wave's target by their kind (staging.corridors), and the places of
-- the weak points that lead to it. Beside one of those and another approach a way round
-- nobody saw open is none.
function order.approaches(s,wave,seen,tick)
  local base,target,spread=bases.get(s,wave.base),wave.target,roster.spread(wave)
  local found=staging.corridors(s,wave.base,target.goal,roster.largest(wave),seen,spread)
  if not next(found) then return found,{} end
  local weak=order.weak_points(base,wave,target,seen,tick)
  if weak[1] and found.around and (found.direct or found.left or found.right) and not seen_open(base.book,found.around.path,spread) then
    found.around=nil
  end
  return found,weak
end

-- The straight walk to the goal from where the wave stands, where it stands nearer to it
-- than each of its approaches stages and none of them is safer; else nil.
local function onward(base,wave,goal,list,seen,spread)
  local from=point(wave.group.position)
  local d=dist2(from,goal)
  for _,c in ipairs(list) do
    if dist2(c.staging,goal)<=d then return end
  end
  local here=staging.corridor(base,{from,from,point(goal)},seen,spread)
  for _,c in ipairs(list) do
    if staging.safer(c,here) then return end
  end
  here.kind='direct'
  return here
end

-- The corridor through the weak point from its own staging point before it, else from the
-- nearest one of the approaches (ties in their order).
local function through(s,list,base,p,goal,unit_name,seen,spread)
  local from=staging.point(s,base.id,p,unit_name,seen,staging.stand_off)
  if not from then
    local nearest
    for _,c in ipairs(list) do
      local d=dist2(c.staging,p)
      if not nearest or d<nearest then from,nearest=c.staging,d end
    end
  end
  local c=staging.corridor(base,{point(base.anchor),from,point(p),point(goal)},seen,spread)
  c.kind,c.section,c.weak_point='weak',section(p),{position=point(p),radius=order.through_radius(p,seen)}
  return c
end

-- The weakest turret the wave's own members saw that it still counts as
-- standing: the first in focus order from where the wave stands. nil without one.
function order.weakest(s,wave,tick)
  local own,set={},{}
  for _,d in ipairs(wave.notes and wave.notes.defenses or {}) do own[d.id]=true end
  for _,t in ipairs(order.seen(s,wave)) do
    if own[t.id] then set[#set+1]=t end
  end
  if not set[1] then return end
  local view=order.view(s,wave,tick)
  return in_focus_order(set,(times_to_kill(view,set)),wave.group.position,view.pace)[1]
end

-- Whether the one estimate of a set the wave can kill costs it less than the other: see
-- the head of the module. nil when they are alike.
local function cheaper(a,b)
  if a.win~=b.win then return a.win>b.win end
  -- The plan of a save of 0.33 does not say what its traps cost.
  local lost,other=a.trapped or 0,b.trapped or 0
  if lost~=other then return lost<other end
  if a.prior_known~=b.prior_known then return a.prior_known end
  if a.prior_known and a.damage_taken~=b.damage_taken then return a.damage_taken<b.damage_taken end
  if a.time_under_fire~=b.time_under_fire then return a.time_under_fire<b.time_under_fire end
end

-- Whether the one estimated corridor goes before the other: killable first, then by
-- what it costs, then the one on which the group comes near fewer turrets, then the one whose
-- last leg leads over barer ground by a step. Nil when they are alike.
function order.ahead(a,b)
  local ka,kb=a.estimate.killable,b.estimate.killable
  if ka~=kb then return ka end
  local less
  if ka then less=cheaper(a.estimate,b.estimate) end
  if less~=nil then return less end
  if #a.near~=#b.near then return #a.near<#b.near end
  -- Direct ones and flanks tell what their last leg takes through the woods.
  if a.slow and b.slow then
    local wa,wb=staging.wooded(a),staging.wooded(b)
    if wa~=wb then return wa<wb end
  end
end

local function plan(s,wave,tick)
  local base=bases.get(s,wave.base)
  local target=wave.target
  if not (base and target and target.goal) then return {} end
  local view=order.view(s,wave,tick)
  local seen=view.planned
  local name,spread=roster.largest(wave),roster.spread(wave)
  local found,points=order.approaches(s,wave,seen,tick)
  local list,weak={},{}
  for _,kind in ipairs{'direct','left','right','around'} do
    local c=found[kind]
    if c then
      c.kind=kind
      list[#list+1]=c
    end
  end
  local here=list[1] and onward(base,wave,target.goal,list,seen,spread)
  for _,p in ipairs(points) do
    if not here or dist2(p,target.goal)<dist2(here.staging,target.goal) then
      weak[#weak+1]=through(s,list,base,p,target.goal,name,seen,spread)
    end
  end
  for _,c in ipairs(weak) do
    -- The way round, the last approach, beside another one.
    if list[2] and list[#list]==found.around and c.exposure<=found.around.exposure then list[#list]=nil end
  end
  if here then list={here} end
  for _,c in ipairs(weak) do list[#list+1]=c end
  local rows={}
  for i,c in ipairs(list) do
    local way=way_of(view,c)
    c.set=order.suppression_set(way.seen,c,way.covered)
    c.estimate=order.estimate(s,wave,c,c.set,tick,false,view)
    c.cost=c.estimate.time_under_fire
    rows[i]={corridor=c,index=i}
  end
  table.sort(rows,function(a,b)
    local first=order.ahead(a.corridor,b.corridor)
    if first~=nil then return first end
    if KINDS[a.corridor.kind]~=KINDS[b.corridor.kind] then return KINDS[a.corridor.kind]<KINDS[b.corridor.kind] end
    return a.index<b.index
  end)
  for i,row in ipairs(rows) do list[i]=row.corridor end
  return list,view
end

-- The base's seen turrets in order, each by its id and its reach as felt, the holes the wave saw closed and
-- the traps of its base.
local function sightings(s,wave)
  local ids,shut={},ordered.keys(wave.notes and wave.notes.closed)
  for i,t in ipairs(wave_cards.turrets(s,wave)) do ids[i]=t.id..':'..t.reach end
  table.sort(ids)
  local base=bases.get(s,wave.base)
  for _,row in ipairs(base and base.book.traps or {}) do shut[#shut+1]=section(row.position)..'='..row.lost end
  return table.concat(ids,',')..';'..table.concat(shut,' ')
end

-- The repair rates in the wave's own notes as their keys and ticks in
-- order.
local function repairs(wave)
  local rows=wave.notes and wave.notes.repair
  local list={}
  for i,key in ipairs(ordered.keys(rows)) do list[i]=key..'='..rows[key].tick end
  return table.concat(list,',')
end

-- The wave's candidate corridors to its target, killable first by
-- what they cost: worked out again at once for another target or other
-- repair rates in its notes, and for a changed set of seen turrets once 120
-- ticks have passed. Second the view of the wave, if it was read for them.
function order.corridors(s,wave,tick)
  local planned=wave.planned
  local seen,repair=sightings(s,wave),repairs(wave)
  if planned and planned.target==wave.target and planned.repair==repair
      and (planned.seen==seen or tick-planned.tick<REPLAN) then
    return planned.corridors
  end
  local list,view=plan(s,wave,tick)
  wave.planned={tick=tick,target=wave.target,seen=seen,repair=repair,corridors=list}
  return list,view
end

-- Whether the wave holds corridors to its target that a decision of now goes by, if nothing it knows has changed.
function order.planned(wave,tick)
  local planned=wave.planned
  return planned~=nil and planned.target==wave.target and tick-planned.tick<REPLAN
end

-- The best approach and the best corridor through a weak point.
local function firsts(corridors)
  local approach,weak
  for _,c in ipairs(corridors) do
    if c.kind=='weak' then weak=weak or c else approach=approach or c end
  end
  return approach,weak
end

-- The corridors the wave holds promise it little: its decision will look at the other targets of its base (order.peripheral).
function order.hopeless(wave)
  local approach,weak=firsts(wave.planned.corridors)
  return approach~=nil and approach.estimate.band=='low' and (not weak or weak.estimate.band=='low')
end

-- Drops the wave's corridors when it counts other turrets now than they
-- do: the plan of a wave the operation model sends (wave_decisions) shows what
-- it knows at this tick and does not wait for the 120 ticks.
function order.renew(s,wave)
  if wave.planned and wave.planned.seen~=sightings(s,wave) then wave.planned=nil end
end

-- Point 6: the corridor worked out again for the turrets the wave counts
-- as standing now: its suppression set and estimate. Returns a new corridor on the
-- same way; the given one, which the plan cache and the other half of a split may
-- share, stays as it is. from is where the wave turns on the set when its staging
-- point lies behind it.
function order.refresh(s,wave,corridor,tick,view,from)
  view=view or order.view(s,wave,tick)
  local way=way_of(view,corridor)
  local fresh={}
  for k,v in pairs(corridor) do fresh[k]=v end
  fresh.from=from
  fresh.set=order.suppression_set(way.seen,fresh,way.covered)
  fresh.estimate=order.estimate(s,wave,fresh,fresh.set,tick,false,view)
  fresh.cost=fresh.estimate.time_under_fire
  return fresh
end

-- The repair a focused turret shows (5.2.14 repair abort): the health it was
-- given back over the ticks. Returns the turret's key and the rate per second.
function order.repair(entity,health,ticks)
  return defences.key(entity.name,entity.prototype),health*60/ticks
end

-- The way round from where the wave stands to its target's goal, or to that of the target given, at most as long as the
-- limit, worked out like a corridor of its plan; nil when there is none. It needs no base.
function order.way_round(s,wave,tick,limit,target,view)
  local goal=(target or wave.target or {}).goal
  if not goal then return end
  view=view or order.view(s,wave,tick)
  local c=staging.way_round(view.base,wave.group.position,goal,roster.largest(wave),view.planned,roster.spread(wave),limit)
  if not c then return end
  c.kind,c.objective='around',target and target.card
  return order.refresh(s,wave,c,tick,view)
end

-- The straight way to the target from where the wave stands.
local function straight(wave,target)
  local from=point(wave.group.position)
  return {kind='peripheral',staging=from,path={from,from,point(target.goal)},objective=target.card}
end

-- The straight way to the wave's own target from where it stands, worked out like a corridor
-- of its plan: that of a wave that is at the line already.
function order.from_here(s,wave,tick) return order.refresh(s,wave,straight(wave,wave.target),tick) end

-- No seen turret covers the way and its surroundings, and it enters no trap.
local function open_way(base,wave,corridor) return #corridor.set==0 and trapped(base,wave,corridor.path)==0 end

-- The peripheral strike (point 4): of the base's next candidates for the
-- wave's slots besides its own target (at most 3), the first whose straight way from
-- where the wave stands and whose surroundings no seen turret covers and whose way enters
-- no trap, or to which such a way leads round what fires on the straight one, at most twice as long: a factory often
-- stands between a wave and an outlying target. A target in the reach of a turret has none, and is not looked at for
-- one. Else the first the wave wins on the straight way with at least a medium chance. A lured
-- card, which the candidates hold last, only when it wins nowhere else, and a sector no
-- wave could walk to never. nil when none. Returns {target, corridor}. How many waves found no open way to the three and
-- had a fourth candidate is counted (fourth_targets).
function order.peripheral(s,wave,tick,view)
  local base=bases.get(s,wave.base)
  if not base then return end
  view=view or order.view(s,wave,tick)
  local own=wave.target and wave.target.card
  local tried,beaten=0
  for _,t in ipairs(targets.weighed(s,wave,tick)) do
    if not (own and t.card.id==own.id) then
      tried=tried+1
      if t.last=='unreachable' or t.last and beaten then break end
      if tried>PERIPHERAL then
        if not wave.fourth then funnel.count('fourth_targets') end
        wave.fourth=true
        break
      end
      local c=order.refresh(s,wave,straight(wave,t),tick,view)
      -- The wave marches there and looks on the way for a better one, whichever of the two it is.
      local function strike()
        c.near=staging.near(view.planned,c.path,roster.spread(wave))
        return {target=t,corridor=c}
      end
      if open_way(base,wave,c) then return strike() end
      local round=not turret_cover.in_reach(view.planned,t.goal)
        and order.way_round(s,wave,tick,route.detour*dist(wave.group.position,t.goal),t,view)
      if round and open_way(base,wave,round) then return {target=t,corridor=round} end
      if not beaten and c.estimate.band~='low' then beaten=strike() end
    end
  end
  return beaten
end

-- The turn of a row in order.further.
local function rank(row) return row.held and 3 or row.turret and 2 or 1 end

-- The next target of a wave that is done with its plan (point 5, rulings T37-10 and
-- T37-11), among the rows {target=, turret=, held=} in razing order: the first whose
-- straight way and surroundings no seen turret covers and whose way enters no trap, else
-- the one with the best win chance for the slots the wave has left, also a low one (ruling
-- WS-1). Ties go to the first row. A turret comes only when no building is left, since
-- those that shoot at the wave are answered on the way, and a row marked held only when
-- nothing else is. At most 6 places are estimated: a target within 16 tiles of one shares
-- its chance, and beyond them the chance counts as low. So it does where more than 48 seen
-- turrets stand on one way: they are not weighed one by one, and the plan is the strike.
-- Returns {target, corridor, held} or nil.
function order.further(s,wave,rows,tick)
  local view=order.view(s,wave,tick)
  local function plan(row)
    local way=straight(wave,row.target)
    if way_of(view,way,CROWD) then way=order.refresh(s,wave,way,tick,view)
    else way.set,way.estimate={},{ttk={},focus={},killable=false,win=0,band='low',destroyed_value=0} end
    return {target=row.target,held=row.held,corridor=way}
  end
  -- The turret that covers one way often covers the next, and one whose reach holds the
  -- target covers its way: both are the quickest no.
  local last
  local function open_way(row)
    local way=straight(wave,row.target)
    if trapped(view.base,wave,way.path)>0 then return false end
    local list=samples(way)
    if last and covered(last,list)>0 or turret_cover.in_reach(view.planned,row.target.goal) then return false end
    for _,t in ipairs(turret_cover.near_walk(view.planned,way.path,AREA)) do
      if covered(t,list)>0 then
        last=t
        return false
      end
    end
    return true
  end
  local places={}
  local function chance(row)
    for _,place in ipairs(places) do
      if dist2(place.target.goal,row.target.goal)<=ATTACK_RADIUS^2 then return place.corridor.estimate.band end
    end
    if #places>=FURTHER then return 'low' end
    places[#places+1]=plan(row)
    return places[#places].corridor.estimate.band
  end
  for turn=1,3 do
    local best,band
    for _,row in ipairs(rows) do
      if rank(row)==turn and open_way(row) then return plan(row) end
    end
    for _,row in ipairs(rows) do
      if rank(row)==turn then
        local b=BANDS[chance(row)]
        if not best or b<band then best,band=row,b end
      end
    end
    if best then
      for _,place in ipairs(places) do
        if place.target==best.target then return place end
      end
      return plan(best)
    end
  end
end

local function option(kind,corridor,e)
  return {kind=kind,corridor=corridor,estimate=e,time_under_fire=e.time_under_fire,destroyed_value=e.destroyed_value,band=e.band}
end

-- Of two options with a medium or high win chance the one with the higher expected
-- destroyed value, then the one that costs less.
local function better(a,b)
  if a.destroyed_value~=b.destroyed_value then return a.destroyed_value>b.destroyed_value end
  return cheaper(a.estimate,b.estimate)
end

-- The default (point 7): the best of the options with a medium or high win
-- chance (ties in their order); else wait and merge while it is offered. nil
-- when neither.
local function default(options)
  local best
  for _,o in ipairs(options) do
    if (o.band=='medium' or o.band=='high') and (not best or better(o,best)) then best=o end
  end
  if best then return best end
  for _,o in ipairs(options) do
    if o.kind=='merge' then return o end
  end
end

-- Point 7: the plan options of a wave at its staging point with a fixed
-- target, at most four, and the default, the plan it takes:
-- * suppress: kill the suppression set of the best approach (direct, left or
--   right, by what it costs) one by one, then the objective; only while
--   that set holds a turret;
-- * direct: strike the objective along that approach without focus (the
--   unfocused estimate);
-- * breach: the best corridor through a filed weak point, its set killed one
--   by one first;
-- * merge: hold for another wave of the base on its way to a staging point it
--   would merge at (coming), while the hold deadline is ahead and the wave
--   does not go now (leaving); no estimate;
-- * peripheral: only as the default, when no option has a medium or high win
--   chance, merging is not offered and the operation model did not send the
--   wave at its target (sent; ruling T37-6): a strike at the peripheral target
--   (order.peripheral);
-- * with none of these the default is the option with the best win
--   chance (ties in this order): a wave never stops attacking (5.2.7).
-- Each option is {kind, time_under_fire, destroyed_value, band, corridor,
-- estimate}, a peripheral strike's also target; an unkillable estimate has no
-- time under fire. No corridor leads to the target: no options and no default.
function order.options(s,wave,tick,leaving,sent)
  local list,view=order.corridors(s,wave,tick)
  local approach,weak=firsts(list)
  if not approach then return {} end
  local options={}
  if #approach.set>0 then
    options[#options+1]=option('suppress',approach,approach.estimate)
  end
  local unfocused=#approach.set>0 and order.estimate(s,wave,approach,approach.set,tick,true,view) or approach.estimate
  options[#options+1]=option('direct',approach,unfocused)
  if weak then options[#options+1]=option('breach',weak,weak.estimate) end
  if not leaving and wave.hold_deadline and tick<wave.hold_deadline and order.coming(wave) then
    options[#options+1]={kind='merge',time_under_fire=0,destroyed_value=0}
  end
  local chosen=default(options)
  if not chosen then
    -- What strikes a place together with other bases (wave_cycle) looks for no other one.
    local strike=not (sent or wave.blow and wave.blow.shared) and order.peripheral(s,wave,tick,view)
    if strike then
      chosen=option('peripheral',strike.corridor,strike.corridor.estimate)
      chosen.target=strike.target
      options[#options+1]=chosen
    else
      for _,o in ipairs(options) do
        if not chosen or o.estimate.win>chosen.estimate.win then chosen=o end
      end
    end
  end
  return options,chosen
end

return order
