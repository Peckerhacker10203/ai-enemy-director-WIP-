-- Wave orders: turns a wave step into one engine command, and builds the
-- steps of the take-over (spec 5.2.4, 5.2.5, 5.2.7, 5.2.14). A step is
-- {type="go_to"|"attack_area"|"attack"|"stop"|"compound", destination=,
-- radius=, target_id=, name=, position=, surface=, distraction=, ticks=,
-- commands=, plan=, strike=, raze=, gun=}: distraction names a defines.distraction ("none",
-- "by_enemy", "by_damage", "by_anything"), target_id is the unit number of
-- the seen turret an attack step kills and name, position and surface (its
-- name) the place it was seen at (seen_turret finds the entity there when
-- the step is given), ticks is a
-- stop's ticks_to_wait, a compound step lists its steps in commands and runs
-- them as one return_last command, and plan marks the steps of an attack
-- plan from its compound dispatch or its focus fire on, which a re-plan
-- replaces. strike marks the attack_area that goes at targets, not at a place on
-- the way, and raze the attack on a building it left standing (orders.left_standing).
-- gun is the id of the turret an attack_area widens a hole at. hunt is the index of the player whose character an
-- attack goes for (wave_hunt), position where he was last seen. blind marks the strike of a push that goes in to look, at nothing it knows of.
-- dig marks the attack on a building of the way in (wave_dig), and serves is the step it is made for; the turns of a
-- wave that finds no way in have it as well (orders.around).
--
-- A walk is cut into legs the wave walks in at most 3,000 ticks at its group pace, so
-- each completes well inside the 3,600 ticks after which a wave counts as stale. An
-- attack or a dispatch with a longer way gets more time (waves). A leg's end point is a
-- standable tile in a generated chunk; where there is none, the next leg is longer.
--
-- A wave that was sent is deaf on its walks (orders.walk_distraction): its members carry the walk out whoever
-- shoots at them. With by_damage every animal decided for itself, and the first bullet ended the plan for
-- all. What it does about the fire is one decision for the whole wave (campaign/wave_march). A walk to a
-- staging point, a hold and the legs of a trail march fight back.
--
-- A walk to a staging point and the way of an attack plan go round the turrets the wave
-- knows of (wave_staging.round), corner by corner: the group's centre comes to each corner,
-- so its members round it outside their reach. The engine would lead a group sent straight
-- at the last place of such a way along the wall, or through it.
local defences=require('compat.defences')
local deadlines=require('field.deadlines')
local bases=require('field.bases')
local turret_cover=require('field.turret_cover')
local strike_plan=require('campaign.strike_plan')
local route=require('field.route')
local exposure=require('field.walk_exposure')
local notes=require('campaign.wave_notes')
local contacts=require('field.contact_map')
local seen_turret=require('field.seen_turret')
local staging=require('campaign.wave_staging')
local targets=require('campaign.wave_targets')
local order=require('campaign.target_order')
local units=require('campaign.brood_units')
local wave_cards=require('campaign.wave_cards')
local roster=require('campaign.wave_roster')
local orders={leg_ticks=3000,walk_radius=8,attack_radius=order.attack_radius,hold_ticks=600,split_slots=150,split_delay=60,
  raze_near=64,before=32}

local COMMANDS={go_to='go_to_location',attack_area='attack_area',attack='attack',stop='stop',compound='compound'}
local LEG_TICKS,WALK_RADIUS,ATTACK_RADIUS=orders.leg_ticks,orders.walk_radius,orders.attack_radius
local RAZE_NEAR,BEFORE=orders.raze_near,orders.before
local RAILS={}
for _,kind in ipairs(contacts.rails) do RAILS[kind]=true end
-- The search for ground.
local LEG_SEARCH=roster.ground_search
-- So long after its centre came through a hole a push still brings the rest of the front in.
local TRAIL_TICKS=600

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function command(step)
  local c={type=defines.command[COMMANDS[step.type]],distraction=step.distraction and defines.distraction[step.distraction]}
  if step.type=='compound' then
    c.structure_type=defines.compound_command.return_last
    c.commands={}
    for i,sub in ipairs(step.commands) do c.commands[i]=command(sub) end
  elseif step.type=='stop' then c.ticks_to_wait=step.ticks
  elseif step.type=='attack' then c.target=seen_turret.find(step.target_id,step)
  else c.destination,c.radius=step.destination,step.radius end
  return c
end

-- Whether every member of the group is a spitter or artillery.
function orders.all_ranged(group)
  for _,unit in ipairs(group.members) do
    if unit.valid and units.role(unit.name)~='ranged' then return false end
  end
  return true
end

-- One set_command per step. The wave remembers the type it gave, so a command
-- of another type found on its group later is the engine's. A group of spitters that tears down a
-- wall shoots over it at the turrets in its range first; the others get at a turret only through
-- the hole.
function orders.issue(wave,step)
  local c=command(step)
  if step.dig and orders.all_ranged(wave.group) then c.distraction=defines.distraction.by_enemy end
  wave.group.set_command(c)
  wave.issued=c.type
end

-- The go_to legs of a straight walk from one point to the other; one leg for a group with a
-- member that cannot move.
local function legs_to(wave,from,to,distraction)
  local length,pace=dist(from,to),deadlines.pace(wave.group.members)
  local legs=pace>0 and math.ceil(length/(pace*LEG_TICKS)) or 1
  local name=legs>1 and roster.largest(wave)
  local surface=game.surfaces.nauvis
  local steps={}
  for i=1,legs-1 do
    local p={x=from.x+(to.x-from.x)*i/legs,y=from.y+(to.y-from.y)*i/legs}
    local q=name and surface.find_non_colliding_position(name,p,WALK_RADIUS*2,1)
    if q and surface.is_chunk_generated{x=math.floor(q.x/32),y=math.floor(q.y/32)} then
      steps[#steps+1]={type='go_to',destination={x=q.x,y=q.y},radius=WALK_RADIUS,distraction=distraction}
    end
  end
  steps[#steps+1]={type='go_to',destination={x=to.x,y=to.y},radius=WALK_RADIUS,distraction=distraction}
  return steps
end

-- One leg that brings the group's centre to its end point, from the group's position or
-- from another point. The engine ends a group's walk once its centre is the radius and the
-- group's spread from the destination (wave_roster.spread): 28 tiles for 220 units, nearly
-- a whole leg of a trail march. So the order goes that far past the end point, on along
-- the walk, or to the last spot before it where the largest member can stand (without a
-- member to measure, to the end point). The leg keeps the end point (to): where the group
-- will stand.
function orders.leg(wave,to,distraction,from)
  from=from or wave.group.position
  local surface=game.surfaces.nauvis
  local length=dist(from,to)
  local name=roster.largest(wave)
  local destination=to
  local past=WALK_RADIUS+roster.spread(wave)
  while past>0 and length>0 do
    local p={x=to.x+(to.x-from.x)*past/length,y=to.y+(to.y-from.y)*past/length}
    local q=name and surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
      and surface.find_non_colliding_position(name,p,LEG_SEARCH,1)
    if q then
      destination={x=q.x,y=q.y}
      break
    end
    past=past-2*LEG_SEARCH
  end
  return {type='go_to',destination=destination,to={x=to.x,y=to.y},radius=WALK_RADIUS,distraction=distraction}
end

-- The legs over the places in their order, from the group's position; its centre comes all
-- the way to each (orders.leg).
local function legs_over(wave,places,distraction)
  local steps,from={},wave.group.position
  for _,p in ipairs(places) do
    local legs=legs_to(wave,from,p,distraction)
    legs[#legs]=orders.leg(wave,p,distraction,legs[#legs-1] and legs[#legs-1].destination or from)
    for _,step in ipairs(legs) do steps[#steps+1]=step end
    from=p
  end
  return steps
end

-- The places the wave walks over to the point, the point last: round the turrets it knows
-- of and the traps of its base where the straight walk brings a member within 8 tiles of the
-- reach of more turrets than the way round does, else straight there. A group that cannot move looks
-- for no way.
local function places_to(wave,to)
  local s,from,spread=storage.fed_combat,wave.group.position,roster.spread(wave)
  local margin=spread+route.edge
  local seen=order.seen(s,wave)
  local straight=#turret_cover.near_walk(seen,{from,to},margin)
  local name=straight>0 and deadlines.pace(wave.group.members)>0 and roster.largest(wave)
  local way=name and staging.round(bases.get(s,wave.base),{x=from.x,y=from.y},{x=to.x,y=to.y},name,seen,spread)
  if not way or #turret_cover.near_walk(seen,way,margin)>=straight then return {to} end
  table.remove(way,1)
  return way
end

-- The walk to a staging point.
function orders.walk(wave,to,distraction)
  local corners=places_to(wave,to)
  corners[#corners]=nil
  local steps=legs_over(wave,corners,distraction)
  for _,step in ipairs(legs_to(wave,corners[#corners] or wave.group.position,to,distraction)) do steps[#steps+1]=step end
  return steps
end

-- Whether what is left of the wave's walk leads into a reach its base does not know, of a
-- line it knows in part: the reach of a turret the members found touches that of one it
-- holds. A wave that meets a line nobody knew sees it from so near that it loses as much on
-- the way round as in the attack (scene blind of engine-calls).
function orders.met(s,wave)
  local path,held,found={wave.group.position},{},{}
  for i=wave.step,#wave.steps do path[#path+1]=wave.steps[i].to or wave.steps[i].destination end
  local line=defences.avoidable(targets.seen(s,wave.base),defences.wave_reach)
  for _,t in ipairs(line) do held[t.id]=true end
  for _,t in ipairs(order.seen(s,wave)) do
    if not held[t.id] then found[#found+1]=t end
  end
  if not path[2] or turret_cover.exposure(found,path)==0 then return false end
  for _,t in ipairs(found) do
    for _,k in ipairs(line) do
      if dist(t.position,k.position)<=t.reach+k.reach then return true end
    end
  end
  return false
end

-- The walk of a wave that moves off to the point without fighting. Its centre
-- comes all the way: a group that stops short of the point, as a walk ends,
-- stands on the side it left.
function orders.withdraw(wave,to) return legs_over(wave,places_to(wave,to),'none') end

-- The walk home to the tile without fighting, round the traps of the base and the
-- turrets the wave knows of (wave_staging.around): the legs to the flank are marked
-- around, and its centre comes all the way there, or it turns for home too near to what
-- it goes round. Straight where there is no such way, and without a search when told so.
function orders.homeward(s,wave,tile,straight)
  local base=not straight and bases.get(s,wave.base)
  local name=base and roster.largest(wave)
  local p=wave.group.position
  local way=name and staging.around(base,{x=p.x,y=p.y},name,order.seen(s,wave))
  if not way then return legs_to(wave,p,tile,'none') end
  local steps=legs_over(wave,{way.staging},'none')
  for _,step in ipairs(steps) do step.around=true end
  for _,step in ipairs(legs_to(wave,way.staging,tile,'none')) do steps[#steps+1]=step end
  return steps
end

-- The length of the walk the group has before it from the step on.
function orders.left(wave,from)
  local way={wave.group.position}
  for i=from,#wave.steps do way[#way+1]=wave.steps[i].destination end
  return deadlines.length(way)
end

-- What draws the members of a wave that was sent off its walks: nothing, but whoever hits them for one that has given up
-- its way (wave.broke), or that turns on somebody who follows it (wave.answers).
function orders.walk_distraction(wave) return (wave.broke or wave.answers) and 'by_damage' or 'none' end

-- The legs over the places in their order, marked through: a wave that is inside by then
-- skips them. Places at the start that the group stands at already are left out. Second the
-- place they end at.
local function legs_through(wave,way)
  local places,from={},wave.group.position
  for _,p in ipairs(way) do
    if places[1] or dist(from,p)>WALK_RADIUS then places[#places+1]=p end
  end
  local steps=legs_over(wave,places,orders.walk_distraction(wave))
  for _,step in ipairs(steps) do step.through=true end
  return steps,places[#places] or from
end

-- A walk that ends in an attack: the go_to legs of a walk to the point, over the given
-- places in their order (legs_through), the last leg replaced by the attack_area there.
function orders.strike(wave,attack,way)
  local steps,from=legs_through(wave,way or {})
  for _,step in ipairs(legs_to(wave,from,attack.destination,orders.walk_distraction(wave))) do steps[#steps+1]=step end
  steps[#steps]=attack
  return steps
end

-- The wave's strike at the goal: attack_area (by_enemy, radius 16 as in R81, less beside a
-- seen reach for a wave that avoided the line: target_order.strike_radius). The card is what stands there, by default the
-- wave's own when that is its place.
function orders.strike_at(wave,goal,card)
  local own=wave.target and wave.target.card
  card=card or own and contacts.on_spot(own.position,goal) and own
  return {type='attack_area',destination={x=goal.x,y=goal.y},radius=order.strike_radius(storage.fed_combat,wave,goal,card),
    distraction='by_enemy',strike=true}
end

-- A strike of the wave's plan.
local function planned(wave,goal,card)
  local step=orders.strike_at(wave,goal,card)
  step.plan=true
  return step
end

-- The walk before a strike straight at a goal. Where no turret is to be killed on the way (open), or the wave leaves those it stands
-- at for a far target inside, and the goal lies more than
-- 64 tiles off, it is a march to 32 tiles before it: an attack over the whole way would let everything beside it draw the
-- members off. Else the legs of the walk but for the last, which is the attack.
local function march_to(wave,goal,open)
  local from=wave.group.position
  local d=dist(from,goal)
  if not open or d<=RAZE_NEAR then
    local legs=legs_to(wave,from,goal,orders.walk_distraction(wave))
    legs[#legs]=nil
    return legs
  end
  local place={x=goal.x+(from.x-goal.x)*BEFORE/d,y=goal.y+(from.y-goal.y)*BEFORE/d}
  local steps=legs_over(wave,{place},orders.walk_distraction(wave))
  for _,step in ipairs(steps) do step.plan=true end
  return steps
end

-- The walk to the corridor's staging point: the legs to the corners before it, where it
-- goes round something, and the step to it (radius 8). All of it is part of the
-- plan.
local function to_staging(wave,corridor)
  local corners=places_to(wave,corridor.staging)
  corners[#corners]=nil
  local distraction=orders.walk_distraction(wave)
  local steps=legs_over(wave,corners,distraction)
  for _,step in ipairs(steps) do step.plan=true end
  return steps,
    {type='go_to',destination={x=corridor.staging.x,y=corridor.staging.y},radius=WALK_RADIUS,distraction=distraction,plan=true}
end

-- The dispatch: one compound return_last order, a go_to the corridor's
-- staging point, through the corridor's weak point if it has one, then the
-- strike at the goal.
local function dispatch_steps(wave,corridor,goal)
  local steps,last=to_staging(wave,corridor)
  local commands={last}
  local w=corridor.weak_point
  if w then commands[2]={type='attack_area',destination=w.position,radius=w.radius,distraction='by_enemy'} end
  commands[#commands+1]=orders.strike_at(wave,goal)
  steps[#steps+1]={type='compound',commands=commands,plan=true}
  return steps
end

-- The places of a way round, its corners: with focus only as far as the last before a
-- turret of the corridor's set fires on the way.
local function corners(wave,corridor,focus)
  local places,path=places_to(wave,corridor.staging),corridor.path
  for i=3,focus and order.last_corner(path,corridor.set) or #path-1 do places[#places+1]=path[i] end
  return places
end

-- The steps on a way round: its corners in legs, then the strike at the goal, or with focus
-- the focus steps. Every step is part of the plan: a turret seen on the way plans the rest
-- anew (orders.replan).
local function round_steps(wave,corridor,focus)
  local places,steps=corners(wave,corridor,focus)
  if focus then
    steps=legs_through(wave,places)
    for _,step in ipairs(orders.focus_steps(wave,corridor)) do steps[#steps+1]=step end
  else steps=orders.strike(wave,planned(wave,corridor.path[#corridor.path]),places) end
  for _,step in ipairs(steps) do step.plan=true end
  return steps
end

-- The corridor the wave stages on for its target: the direct one, or with none, or one through a wood
-- where a flank no more exposed is much barer, the least exposed flank (ties to the left), or the way round where the group comes near fewer turrets
-- on it, so that it need not walk along the line from one to the other; nil when none exists.
-- A turret that only the wave's own notes hold, seen on its march, counts as well.
function orders.approach(s,wave,tick)
  local c=order.approaches(s,wave,order.seen(s,wave),tick)
  local corridor=c.direct
  for _,side in ipairs{'left','right'} do
    local flank=c[side]
    if flank and (not corridor or corridor~=c.direct and staging.safer(flank,corridor)
        or staging.barer(flank,corridor) and not staging.safer(corridor,flank)) then corridor=flank end
  end
  if c.around and (not corridor or #c.around.near<#corridor.near) then corridor=c.around end
  return corridor
end

-- The members saw the turret fall, or its spot without it, or the base knows of it by others. Nothing comes back under
-- the same number.
local function dead(wave,id)
  local base=bases.get(storage.fed_combat,wave.base)
  for _,defenses in ipairs{wave.notes and wave.notes.defenses or {},base and base.book.defenses or {}} do
    for _,d in ipairs(defenses) do
      if d.id==id and d.destroyed then return true end
    end
  end
  return false
end

-- True for an attack step whose turret no longer stands, and for an attack on the area at a turret
-- (gun) that the wave knows to be dead: it is skipped.
function orders.gone(step,wave)
  if step.gun then return dead(wave,step.gun) end
  return step.type=='attack' and not seen_turret.find(step.target_id,step)
end

-- More than a fifth of the front is still before the hole through which its push leads it in, up to 600 ticks after its
-- centre came through. With an attack on one thing behind the line each of them would look for its own way there, and tear
-- at the wall beside the hole.
local function trails(wave,push,tick)
  local hole=wave.inside
  if not hole or tick-hole.tick>TRAIL_TICKS then return false end
  local p,q=hole.position,push.destination
  local units,out=wave.group.members,0
  for _,unit in ipairs(units) do
    if (unit.position.x-p.x)*(q.x-p.x)+(unit.position.y-p.y)*(q.y-p.y)<=0 then out=out+1 end
  end
  return 5*out>#units
end

-- The step that has lost what the wave is on its way to, nil while that stands: a widening at a turret it
-- knows to be dead, however far it has come, and an attack on one it still tears its way in to. A strike at no building
-- (blind) has done its work once the wave is in the factory, and the most of its front with it (trails).
function orders.fallen(wave,tick)
  local i,last=wave.step,wave.steps[#wave.steps]
  if last and last.gun then return dead(wave,last.gun) and #wave.steps or nil end
  local push=wave.steps[i]
  if push and push.blind and order.within(storage.fed_combat,wave,tick) and not trails(wave,push,tick) then return i+1 end
  while wave.steps[i] and wave.steps[i].dig do i=i+1 end
  local step=wave.steps[i]
  return i>wave.step and step~=nil and step.type=='attack' and dead(wave,step.target_id) and i or nil
end

-- True for an order that attacks: a step of any kind with an attack in it.
function orders.strikes(step)
  for _,c in ipairs(step and (step.commands or {step}) or {}) do
    if c.type=='attack' or c.type=='attack_area' then return true end
  end
  return false
end

-- Whether the wave has given the card up: never what it attacks now, and its target only by itself, not with
-- a place near by.
function orders.gave_up(wave,card)
  local step,own=wave.steps[wave.step],wave.target and wave.target.card
  if step and step.target_id==card.id then return false end
  for _,row in ipairs(wave.aside or {}) do
    if row.gave and (row.id==card.id or not (own and own.id==card.id) and wave_cards.means(row,card)) then return true end
  end
  return false
end

-- The strike or the razing the step stands for has failed for good, is stale or makes no
-- headway. What it fought for without end (held) counts again once nothing else is left
-- (orders.further).
function orders.give_up(wave,step,held)
  local last=step and step.commands and step.commands[#step.commands] or step
  if not (last and (last.raze or last.strike)) then return end
  wave_cards.set_aside(wave,{id=last.target_id,position=last.destination,held=held,gave=true})
  local goal=wave.target and wave.target.card
  for _,row in ipairs(held and wave.aside or {}) do
    if row.id and row.id==(last.target_id or goal and goal.id) then row.held=true end
  end
end

-- The part of the step that comes last: what a compound order is given for.
local function last_of(step) return step.commands and step.commands[#step.commands] or step end

-- The place the step leads to.
function orders.goal(step)
  local last=last_of(step)
  return last.position or last.destination
end

-- True for an order that ends in an attack on an area.
function orders.by_area(step) return last_of(step).type=='attack_area' end

-- The attacks on the sightings of the rows {card=} that a member sees standing, in their order. The
-- members turn on a turret or a player that comes into their reach (by_enemy) as in a strike, and
-- then on the building again; with no distraction they let a turret shoot them. They serve what the step
-- they are made from serves. A rail is left to the attacks on an area: a group that is told to attack one it does not
-- reach yet never sets out (2.1.28).
local function attacks_on(wave,rows,plan,serves)
  local members,steps=roster.units(wave),{}
  for _,row in ipairs(rows) do
    for _,unit in ipairs(members) do
      local seen,e=contacts.look(unit,row.card)
      if e and contacts.strikes(unit,e) and not RAILS[e.type] then
        steps[#steps+1]={type='attack',target_id=e.unit_number,name=e.name,position={x=e.position.x,y=e.position.y},
          surface=unit.surface.name,distraction='by_enemy',plan=plan,raze=true,serves=serves}
      end
      if seen then break end
    end
  end
  return steps
end

-- What the strike that the engine reports as completed left standing (ruling
-- T37-9). An attack_area is one round of attacks: the engine ends it when the members
-- have struck once (both engines, 60 to 120 ticks), whatever still stands, while an
-- attack on an entity goes on round by round until that is gone. So the wave attacks
-- each target within the strike's radius that a member sees standing: the building at
-- its own goal, then the cards of its base and of its own notes, in the order of the
-- razing. Returns the attack steps, none for another order.
function orders.left_standing(s,wave,step)
  local strike=last_of(step)
  if not strike.strike then return {} end
  local goal,rows,known=wave.target and wave.target.goal,{},{}
  local function add(sighting)
    local d=dist(sighting.position,strike.destination)
    if d<=strike.radius and not known[sighting.id] then
      known[sighting.id]=true
      rows[#rows+1]={card=sighting,d=d,goal=goal~=nil and contacts.on_spot(sighting.position,goal)}
    end
  end
  if wave.target and wave.target.card then add(wave.target.card) end
  for _,card in ipairs(wave_cards.known(s,wave)) do add(card) end
  -- A march without a card ends at a turret.
  for _,d in ipairs(wave.notes and wave.notes.defenses or {}) do
    if goal and contacts.on_spot(d.position,goal) then add(d) end
  end
  return attacks_on(wave,wave_cards.raze_order(rows),step.plan,strike.serves)
end

-- The steps that take the place of an attack on an area in which the wave tears at walls: for
-- a strike the attacks on what stands at its goal, for any other the attack on the turret it
-- was given for. None once one of the wave is there, or of its support group, and nobody sees anything of the kind: a
-- front that tears at walls all over the place may keep its centre far from there for good. Before that, and for any
-- other step, the step itself.
function orders.instead(s,wave,step)
  local area=last_of(step)
  if area.type~='attack_area' then return {step} end
  local steps=orders.left_standing(s,wave,step)
  if not area.strike then
    for _,t in ipairs(order.seen(s,wave)) do
      if contacts.on_spot(t.position,area.destination) then steps=attacks_on(wave,{{card=t}},step.plan) end
    end
  end
  if steps[1] then return steps end
  for _,unit in ipairs(roster.units(wave)) do
    if dist(unit.position,area.destination)<=ATTACK_RADIUS then return {} end
  end
  return {step}
end

-- The attack on the one turret, none where no member sees it stand.
function orders.against(wave,turret) return attacks_on(wave,{{card=turret}}) end

-- The step whose fight the step belongs to: the one it is made for, else itself.
function orders.served(step) return step.serves or step end

-- The attack on the area around the place the step leads to: that of a wave that finds no way in. However often it
-- is turned from there to a building it sees and back, all of it serves the step it came with.
function orders.around(step)
  local goal=orders.goal(step)
  return {type='attack_area',destination={x=goal.x,y=goal.y},radius=ATTACK_RADIUS,distraction='by_enemy',strike=true,plan=step.plan,
    serves=orders.served(step)}
end

-- The attacks on the buildings of the way in (field/dig), in their order. They serve the step that
-- comes after them.
function orders.through(way,after)
  local steps,serves={},orders.served(after)
  for i,e in ipairs(way) do
    steps[i]={type='attack',target_id=e.unit_number,name=e.name,position={x=e.position.x,y=e.position.y},
      surface=e.surface.name,distraction='none',dig=true,serves=serves}
  end
  return steps
end

-- The target of a wave that goes on to the card.
function orders.onward_to(card)
  return {kind='further',card=card,sector=contacts.sector(card.position),goal={x=card.position.x,y=card.position.y}}
end

-- The plan option for the best of the rows (target_order.further), which is the goal of the wave once; nil without one.
function orders.toward(s,wave,rows,tick)
  local option=order.further(s,wave,rows,tick)
  if not option then return end
  if option.held then wave_cards.take_back(wave,rows) end
  option.kind,option.corridor.avoided='peripheral',order.avoided(wave) or nil
  if option.corridor.estimate.band=='low' then
    option.steps=march_to(wave,option.target.goal,true)
    option.steps[#option.steps+1]=planned(wave,option.target.goal,option.target.card)
  else option.steps=orders.plan_steps(wave,option) end
  wave_cards.set_aside(wave,{id=option.target.card.id})
  return option
end

-- Where a wave goes on once its steps are done (5.2.14 point 5, rulings T37-10 and
-- T37-11, WS-1): it looks around, and the cards and turrets it knows within 64 tiles,
-- seen within 36,000 ticks, are its next targets in the razing order, the turrets after
-- the buildings (target_order.further chooses). It takes the way there like a
-- peripheral strike; with a low chance it does not stop for the turrets. Each is its
-- goal once, but with nothing else left it goes again for what it sees and gave up
-- without headway. Rails are none of them. Returns a plan option (orders.take), or nil when nothing is left.
function orders.further(s,wave,tick)
  local own=notes.of(wave)
  if own.scanned~=tick then notes.observe(s,wave,tick) end
  -- Without a member nobody looked.
  if own.scanned~=tick then return end
  local from,rows=wave.group.position,{}
  local cards,again=wave_cards.known(s,wave,tick)
  for _,card in ipairs(cards) do
    local d=dist(card.position,from)
    if d<=RAZE_NEAR and card.seen<=tick and tick-card.seen<=targets.card_ticks and wave_cards.worth(card) then
      rows[#rows+1]={card=card,d=d,held=again[card.id],turret=card.reach~=nil,target=orders.onward_to(card)}
    end
  end
  return orders.toward(s,wave,wave_cards.raze_order(rows),tick)
end

-- The attack of the plan on the one seen turret.
local function focus_on(wave,t)
  return {type='attack',target_id=t.id,name=t.name,position={x=t.position.x,y=t.position.y},
    surface=wave.group.surface.name,distraction='none',plan=true}
end

-- Focus fire (5.2.14 point 5) on the corridor: a per-entity attack
-- (distraction none) on each turret of its set in the estimate's focus
-- order, then through its weak point if it has one (a step with through=true, which a
-- wave that came in there skips), and the objective's
-- attack_area (radius 16, by_enemy).
function orders.focus_steps(wave,corridor)
  local steps,seen={},{}
  for _,t in ipairs(corridor.set) do seen[t.id]=t end
  for _,id in ipairs(corridor.estimate.focus) do
    steps[#steps+1]=focus_on(wave,seen[id])
  end
  local w=corridor.weak_point
  if w then
    steps[#steps+1]={type='attack_area',destination={x=w.position.x,y=w.position.y},radius=w.radius,distraction='by_enemy',
      plan=true,through=true}
  end
  steps[#steps+1]=planned(wave,corridor.path[#corridor.path],corridor.objective)
  return steps
end

-- The steps of a plan option (target_order.options):
-- * on a way round its corners in legs (round_steps);
-- * a direct strike, or an option whose corridor has no suppression set,
--   is the compound dispatch (5.2.5);
-- * a suppression or breach walks to its corridor's staging point
--   (radius 8), then takes the focus steps;
-- * a peripheral strike walks toward its target (march_to), then takes the focus steps;
-- * waiting to merge has no steps: the wave holds.
function orders.plan_steps(wave,option)
  if option.kind=='merge' then return {} end
  local c=option.corridor
  local goal=c.path[#c.path]
  local focus=option.kind~='direct' and (#c.set>0 or option.kind=='peripheral')
  if c.kind=='around' then return round_steps(wave,c,focus) end
  if not focus then return dispatch_steps(wave,c,goal) end
  local steps
  if option.kind=='peripheral' then steps=march_to(wave,goal,not c.set[1] or option.target.kind=='further')
  else
    local last
    steps,last=to_staging(wave,c)
    steps[#steps+1]=last
  end
  for _,step in ipairs(orders.focus_steps(wave,c)) do steps[#steps+1]=step end
  return steps
end

-- The wave takes the plan option: its corridor, a peripheral strike's
-- target, and whether it holds to merge. Returns the option's steps
-- (orders.further gives its own).
function orders.take(wave,option)
  wave.plan,wave.merging=option.kind,option.kind=='merge' or nil
  if option.corridor then wave.corridor=option.corridor end
  if option.target then wave.target=option.target end
  return option.steps or orders.plan_steps(wave,option)
end

-- The default plan (5.2.14 point 7): the steps of the default option
-- (target_order), which the wave takes; nil when no corridor leads to its
-- target. A wave that goes now (leaving) is offered no wait to merge, and one
-- the operation model sent at its target (sent) no peripheral strike. The waves of a strike take the plan of the first.
function orders.plan_default(s,wave,tick,leaving,sent)
  local plan=strike_plan.of(wave)
  if plan and plan.option and wave.target==plan.target then return orders.take(wave,plan.option) end
  local _,option=order.options(s,wave,tick,leaving,sent)
  if plan and option and option.kind~='merge' and wave.target==plan.target then plan.option=option end
  return option and orders.take(wave,option)
end

-- The plan of a wave that is at the line already: it kills the turrets on the straight way to its
-- target one by one, then strikes there. It walks to no staging point: that would lead it out of the
-- fire and back in.
function orders.plan_here(s,wave,tick)
  local corridor=order.from_here(s,wave,tick)
  orders.take(wave,{kind=#corridor.set>0 and 'suppress' or 'direct',corridor=corridor,steps={}})
  return orders.focus_steps(wave,corridor)
end

-- What is left of the plan of a wave on its march to a hole that no turret it knows covers: the turrets on its way from
-- where it stands, the hole, then its target. Nil for any other wave.
local function through_hole(s,wave,tick)
  local c,p=wave.corridor,wave.group.position
  local w=c and c.weak_point
  if not w or turret_cover.covered(order.seen(s,wave),w.position) then return end
  wave.corridor=order.refresh(s,wave,c,tick,nil,{x=p.x,y=p.y})
  return orders.focus_steps(wave,wave.corridor)
end

-- The steps of a wave that gives up its way and breaks in where it stands: first the turrets of the list, which have
-- it under fire, that its plan from here leaves out, then that plan, or for a wave at a breach what
-- it was to attack there. One that met them before the hole of its plan goes on through that: the straight way to
-- its target would lead it along the line, whose turrets draw it to them.
function orders.break_in(s,wave,turrets,tick)
  local steps,rest,held={},{},{}
  local plans=not wave.breach and wave.target~=nil and wave.target.goal~=nil
  if plans then rest=through_hole(s,wave,tick) or orders.plan_here(s,wave,tick)
  else
    for i=wave.step,#wave.steps do
      if wave.steps[i].type~='go_to' then rest[#rest+1]=wave.steps[i] end
    end
  end
  for _,step in ipairs(rest) do
    if step.target_id then held[step.target_id]=true end
  end
  for _,t in ipairs(turrets) do
    if not held[t.id] and t.id~=(rest[1] and rest[1].gun) then
      steps[#steps+1]=focus_on(wave,t)
      steps[#steps].plan=plans or nil
    end
  end
  for _,step in ipairs(rest) do steps[#steps+1]=step end
  return steps
end

-- True once a wave on the compound dispatch has its corridor's staging point
-- behind it: it stands nearer the corridor from there to the goal than the
-- way there from the staging point it held at. A straight strike begins where the wave stood and has none.
local function past_staging(wave,corridor)
  if corridor.kind=='peripheral' then return true end
  local p,path=wave.group.position,corridor.path
  local to=corridor.staging
  local way,past=exposure.dist2(p,wave.staging,to),false
  for i=2,#path-1 do
    past=past or path[i].x==to.x and path[i].y==to.y
    if past and exposure.dist2(p,path[i],path[i+1])<=way then return true end
  end
  return false
end

-- Whether the wave is still on the walk of its current step: a leg, or the part of a compound order before
-- its attack.
function orders.walks(wave)
  local step=wave.steps[wave.step]
  if step and step.type=='compound' then return step.commands[1].type=='go_to' and not past_staging(wave,wave.corridor) end
  return step~=nil and step.type=='go_to'
end

-- Whether a wave that was sent is on a walk on which it is deaf.
function orders.marches(wave)
  if not (wave.phase=='dispatched' or wave.phase=='breach') or not orders.walks(wave) then return false end
  local step=wave.steps[wave.step]
  return (step.commands and step.commands[1] or step).distraction=='none'
end

-- The walks a wave that was sent has before it are given as it takes them now (orders.walk_distraction). New
-- steps: the halves of a split wave hold the same.
function orders.retune(wave)
  local distraction=orders.walk_distraction(wave)
  local function tuned(step)
    if not (step.type=='go_to' or step.type=='compound') then return step end
    local copy={}
    for key,value in pairs(step) do copy[key]=value end
    if step.type=='go_to' then copy.distraction=distraction
    else
      copy.commands={}
      for i,part in ipairs(step.commands) do copy.commands[i]=tuned(part) end
    end
    return copy
  end
  for i=wave.step,#wave.steps do wave.steps[i]=tuned(wave.steps[i]) end
end

-- Whether a tenth of the slots the wave left with died on its march lately, or a quarter since that began
-- (wave.march_loss, wave_march).
function orders.worn(wave)
  local from=wave.march_loss
  if not from then return false end
  local sent=wave.dispatch_slots or from.left
  return 10*(from.slots-wave.slots)>=sent or 4*(from.left-wave.slots)>=sent
end

-- Whether the walk the wave is on brings all of its front out of the fire of the turrets it knows within the tiles, or
-- ends within them. With its support group whether that one's does: to its attack, or its walk and then that of the
-- front. Looked at every 2 tiles.
function orders.leaves(s,wave,tiles,support)
  local group=support and support.group or wave.group
  local seen,spread=order.seen(s,wave),roster.spread_of(#group.members)
  local from,walked,places=group.position,0,{}
  local own=support and support.step
  if own then places[1]=own.to or own.destination or own.position end
  local attacks=orders.strikes(own)
  if support and not attacks then places[#places+1]=wave.group.position end
  for i=wave.step,attacks and 0 or #wave.steps do
    local walk=wave.steps[i].commands and wave.steps[i].commands[1] or wave.steps[i]
    if walk.type~='go_to' then break end
    places[#places+1]=walk.to or walk.destination
  end
  local function clear(p)
    for _,t in ipairs(seen) do
      if turret_cover.off(t,p)<spread then return false end
    end
    return true
  end
  for _,to in ipairs(places) do
    local length=dist(from,to)
    for d=0,length,2 do
      if walked+d>tiles then return false end
      if clear{x=from.x+(to.x-from.x)*d/math.max(length,1),y=from.y+(to.y-from.y)*d/math.max(length,1)} then return true end
    end
    from,walked=to,walked+length
  end
  return true
end

-- The wave's current step for another group: a leg that brings the group's centre to its
-- place (orders.leg) goes as far past it as this group spreads. A new step: the halves of a
-- split wave hold the same steps (orders.split).
function orders.refit(wave)
  local step=wave.steps[wave.step]
  if not (step and step.to) then return end
  local fitted={}
  for key,value in pairs(step) do fitted[key]=value end
  fitted.destination=orders.leg(wave,step.to,step.distraction).destination
  wave.steps[wave.step]=fitted
end

-- The wave's current step for a group that takes it over on the way: the
-- compound dispatch without the walk to the staging point behind it. One that lost that walk before keeps its attacks.
function orders.take_over(wave)
  local step=wave.steps[wave.step]
  if step.type~='compound' or step.commands[1].type~='go_to' or not past_staging(wave,wave.corridor) then return end
  local commands={}
  for i=2,#step.commands do commands[i-1]=step.commands[i] end
  wave.steps[wave.step]={type='compound',commands=commands,plan=true}
end

-- What the wave has still before it on its corridor, from where it stands. A way round has
-- its limit from its search; any other way may become twice the straight line long as well.
local function ahead(s,wave)
  local old,p=wave.corridor,wave.group.position
  local path={{x=p.x,y=p.y},{x=p.x,y=p.y}}
  for i=wave.step,#wave.steps do
    local step=wave.steps[i]
    if step.type=='go_to' then path[#path+1]=step.to or step.destination
    elseif step.type=='compound' and not past_staging(wave,old) then path[#path+1]=old.staging end
  end
  path[#path+1]=old.path[#old.path]
  local c=staging.corridor(bases.get(s,wave.base),path,order.seen(s,wave),roster.spread(wave))
  c.kind,c.route=old.kind,old.route
  local limit=old.limit or route.detour*dist(old.path[1],old.path[#old.path])
  c.limit=math.min(limit,limit-deadlines.length(old.path)+deadlines.length(path))
  return c
end

-- The wave on an attack plan may still leave its way for one round what it meets. A way
-- through a hole stands, and so does one to a target it went on to; a wave in a fight, by
-- its order or under fire, fights on. On its march it turns under fire as well, until a tenth of it is lost there.
-- One that is on its way round (walks) may always, and one on its straight way to a peripheral target only on its march.
local function turns(s,wave,step,walks)
  local marches,kind=orders.marches(wave),wave.corridor.kind
  local under_fire=turret_cover.in_reach(order.seen(s,wave),wave.group.position)
  -- The waves of a strike go in where the others do.
  local plan=strike_plan.of(wave)
  if wave.inside or plan and wave.target==plan.target or under_fire and orders.worn(wave) then return false end
  if walks then return true end
  return step.type~='attack' and kind~='weak' and wave.target.kind~='further'
    and (marches or kind~='peripheral' and not under_fire)
end

-- The group comes near a turret on its way that it did not on the old one.
local function closer(old,corridor)
  local known={}
  for _,id in ipairs(old.near) do known[id]=true end
  for _,id in ipairs(corridor.near) do
    if not known[id] then return true end
  end
  return false
end

-- A re-plan (5.2.14 point 6) of a wave on an attack plan, whatever its kind: it
-- takes its own corridor worked out again as it counts the turrets now. Returns
-- the steps that replace its plan from the given step on, or nil when no
-- standing turret joined the corridor's set: then the plan stands. They are the focus
-- steps. A wave that learned of a turret near the way it has still before it looks for
-- another way first, no longer than what is left of the limit, whatever the kind of its
-- corridor (turns): so it follows a line it did not know the end of outward, and crosses it
-- at the weakest place it has seen once that is farther than it may go. With a low
-- chance it stands too for a wave that is inside or went on to a further
-- target: it goes on for what it can destroy (ruling T37-11). In place of the
-- compound dispatch (a direct strike, or a breach without a set) the wave first
-- walks to the corridor's staging point unless that lies behind it.
function orders.replan(s,wave,step,tick)
  local known,old={},wave.corridor
  for _,t in ipairs(old.set) do known[t.id]=true end
  -- At the place where its way goes through a line it has no corner left before it and
  -- keeps the turrets it chose there.
  local round=old.kind=='around' and step.through
  local rest=ahead(s,wave)
  local walks=round and not wave.inside
  local back=(step.type=='compound' or step.type=='go_to' and not step.through) and not past_staging(wave,old)
  local p,view=wave.group.position,order.view(s,wave,tick)
  local corridor=order.refresh(s,wave,round and rest or old,tick,view,not (walks or back) and {x=p.x,y=p.y} or nil)
  wave.corridor=corridor
  if turns(s,wave,step,walks) and closer(old,rest) then
    corridor.near=rest.near
    local other=order.way_round(s,wave,tick,rest.limit,nil,view)
    if other and order.ahead(other,round and corridor or order.refresh(s,wave,rest,tick,view)) then
      wave.corridor=other
      return orders.plan_steps(wave,{kind='suppress',corridor=other})
    end
  end
  local steps,joined={},false
  if walks then
    steps=legs_through(wave,corners(wave,corridor,true))
    for _,leg in ipairs(steps) do leg.plan=true end
  elseif back then
    local last
    steps,last=to_staging(wave,corridor)
    steps[#steps+1]=last
  end
  for _,focus in ipairs(orders.focus_steps(wave,corridor)) do
    if not orders.gone(focus) then
      steps[#steps+1]=focus
      if focus.type=='attack' and not known[focus.target_id] then joined=true end
    end
  end
  if joined and not (corridor.estimate.band=='low' and (wave.inside or wave.target.kind=='further')) then return steps end
end

-- The wave holds: a stop of 600 ticks, renewed in each completion until it
-- goes, then the given steps. It only fights back (by_damage): a unit sees as
-- far as a staging point lies from a gun turret, and would leave for it.
function orders.hold(wave,steps)
  wave.phase='holding'
  wave.steps,wave.step={{type='stop',ticks=orders.hold_ticks,distraction='by_damage'}},1
  for _,step in ipairs(steps) do wave.steps[#wave.steps+1]=step end
end

-- Moves the donor's tracked units into the host, by unit number, while both
-- groups stay valid; an emptied donor group is destroyed (it only unlinks).
-- The host plans again with the units it has now. Returns the units moved.
function orders.merge(host,donor,tick)
  local units={}
  for _,unit in ipairs(donor.group.members) do
    if unit.valid and donor.members[unit.unit_number] then units[#units+1]=unit end
  end
  table.sort(units,function(a,b) return a.unit_number<b.unit_number end)
  local moved=0
  for _,unit in ipairs(units) do
    if not (host.group.valid and donor.group.valid) then break end
    donor.members[unit.unit_number]=nil
    host.members[unit.unit_number]=unit
    host.group.add_member(unit)
    moved=moved+1
  end
  host.planned=nil
  if donor.group.valid and host.group.valid and next(donor.members)==nil then donor.group.destroy() end
  return moved
end

-- The units leave the wave for a new wave of the same base, registered through register(group, base, tick), the wave
-- layer's service. It shares the target, staging point and corridor, and gets the given steps before those the wave
-- still has. The group stands where the first of them does, or at the given place. Returns the new wave.
function orders.detach(wave,units,first,tick,register,place)
  local group=game.surfaces.nauvis.create_unit_group{position=place or units[1].position,force=wave.group.force}
  for _,unit in ipairs(units) do
    wave.members[unit.unit_number]=nil
    group.add_member(unit)
  end
  local second=register(group,wave.base,tick)
  second.target,second.staging,second.corridor,second.hold_from=wave.target,wave.staging,wave.corridor,wave.hold_from
  second.aim=wave.aim
  second.plan,wave.planned=wave.plan,nil
  second.phase='dispatched'
  second.steps,second.step={first},1
  for i=wave.step,#wave.steps do second.steps[#second.steps+1]=wave.steps[i] end
  return second
end

-- A wave above 150 slots, or of more units than max_unit_group_size, splits: a
-- new group at its position takes the highest-numbered tracked units until it
-- holds half the slots (orders.detach), and waits 60 ticks before its first step. Each half plans again with
-- the units it has. slots(unit) counts a unit's slots. Returns the new wave, or
-- nil when the wave is not above either.
function orders.split(wave,tick,register,slots)
  local most=game.map_settings.unit_group.max_unit_group_size
  if wave.slots<=orders.split_slots and table_size(wave.members)<=most then return end
  local units,leaving,moved={},{},0
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] then units[#units+1]=unit end
  end
  table.sort(units,function(a,b) return a.unit_number>b.unit_number end)
  for _,unit in ipairs(units) do
    if moved>=wave.slots/2 then break end
    leaving[#leaving+1]=unit
    moved=moved+slots(unit)
  end
  return orders.detach(wave,leaving,{type='stop',ticks=orders.split_delay,distraction='by_enemy'},tick,register,wave.group.position)
end

return orders
