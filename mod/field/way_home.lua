-- The way home of a scout. A trail scout: why its trail ended, which nest it goes to, and its
-- walk back along its own leg endpoints, round what it has seen; the state is the trip
-- (field.trail). Any other scout has no such points: it goes straight or round the turrets it
-- knows (passage), and so does a messenger on its way to another nest. Its state is its
-- caution (field.trip_caution), with home, the place it walks to now on its way back. Both may have to
-- dash out from between the turrets they know.
local bases=require('field.bases')
local deadlines=require('field.deadlines')
local funnel=require('field.funnel')
local plane=require('field.plane')
local footing=require('field.footing')
local route=require('field.route')
local turret_cover=require('field.turret_cover')
local line_notes=require('field.line_notes')
local trip_caution=require('field.trip_caution')
local trail_legs=require('field.trail_legs')
local wave_log=require('campaign.wave_log')
local units=require('campaign.brood_units')
local way_home={}

local point,dist2,toward,bearing,slack=plane.point,plane.dist2,plane.toward,plane.bearing,plane.slack
local leg,step,turns=trail_legs.leg,trail_legs.step,trail_legs.turns
-- The scout stands at a trail point within 4 tiles of it.
local passed=4
-- Three walks home in a row that bring the scout less than 4 tiles nearer than
-- it has been change how it goes on (spec 5.8).
local home_walks,home_gain=3,4
-- So long a scout stands where no walk keeps clear of the turrets it knows.
way_home.pent_ticks=600

-- The way home is measured from where the scout stands, to the nest it goes to.
local function measure(op,unit)
  local t=op.field_notes.trail
  local h=t.homing or {changes=0}
  t.homing=h
  h.nest,h.best,h.walks=op.nest.unit_number,math.sqrt(dist2(unit.position,op.nest.position)),0
end

-- The nest a party goes home to: the nearest living member of its base outside
-- the actual reach of every turret it knows, or without one the nearest. A trail
-- keeps its choice on the whole way home, unless another becomes safer, or it is
-- to choose anew. Members its way home failed to reach are left out, until all
-- have failed. A party without a trail walks straight home: a member it reaches
-- through no known reach comes first.
function way_home.answer(s,op,unit,anew)
  local notes=op.field_notes
  local t=notes.trail
  local h=t and t.homing
  local turrets=(t or notes.caution or {}).turrets or {}
  local homes=bases.homes(s,bases.get(s,op.base),unit)
  local safe=false
  for _,row in ipairs(homes) do
    row.outside=true
    for _,turret in ipairs(turrets) do
      if dist2(turret.position,row.position)<(turret.actual or turret.reach)^2-slack then row.outside=false break end
    end
    safe=safe or row.outside
  end
  local function choose(test)
    for _,row in ipairs(homes) do
      if (row.outside or not safe) and (not test or test(row)) then return row.nest end
    end
  end
  local function untried(row) return not (h and h.failed and h.failed[row.id]) end
  local nest
  if not t then
    local here=unit.position
    nest=choose(function(row) return turret_cover.exposure(turrets,{here,row.position})==0 end)
  elseif h and not anew and h.nest==op.nest.unit_number then
    nest=choose(function(row) return row.id==h.nest and untried(row) end)
  end
  nest=nest or choose(untried)
  if not nest and h then
    h.failed=nil
    nest=choose()
  end
  op.nest=nest or op.nest
  if t and not (h and h.nest==op.nest.unit_number) then measure(op,unit) end
end

-- A walk of the way home has ended. The trip keeps the nearest the scout has
-- been to its nest, and three walks in a row that bring it less than 4 tiles
-- nearer change the way home (spec 5.8). First the go-around turns to the other
-- side, once. Then the scout makes straight for the member nearest to it. If that
-- fails too it goes to the next one, and so on, with half its margin from the
-- turrets. A trail point with a clear way still comes first: the scout knows
-- that ground, each point is offered once, and the ground on the straight way
-- may hold turrets it has not seen.
function way_home.progress(s,op,unit)
  local h=op.field_notes.trail.homing
  if not h or h.nest~=op.nest.unit_number or math.sqrt(dist2(unit.position,op.nest.position))<=h.best-home_gain then
    return measure(op,unit)
  end
  h.walks=h.walks+1
  if h.walks<home_walks then return end
  h.changes,h.walks=h.changes+1,0
  if h.changes>=3 then
    h.failed=h.failed or {}
    h.failed[h.nest]=true
  end
  if h.changes>=2 then way_home.answer(s,op,unit,true) end
end

-- A walk toward the place, turned as a trail leg turns, a leg long or, closer in, a perimeter
-- step long; nil when none is clear. The side -1 tries the other turns first.
local function round_walk(t,unit,goal,side)
  local here=unit.position
  local heading=bearing(here,goal)
  for _,length in ipairs{leg,step} do
    for _,turn in ipairs(turns) do
      local p=toward(here,heading+side*turn,length)
      if footing.ground(unit,p) and trip_caution.clear(t,here,p) then return p end
    end
  end
end

-- The next walk of a scout without a trail to the goal, a nest: straight there, or a leg along
-- the way round the turrets it knows (field.route, at most twice the straight line), or where
-- it cannot take that one a turned walk. The way is looked for anew at the end of each leg. Nil
-- where no way leads round. With homeward it takes any clear walk then: it must get home.
function way_home.passage(t,unit,goal,homeward)
  local here=unit.position
  local retreat=trip_caution.inside(t,here)
  -- One that was led close to a reach goes a whole step away first, as along a line.
  local away=trip_caution.close_by(t,here) and trail_legs.back_out(t,unit)
  if away then return away end
  if trip_caution.clear(t,here,goal,retreat,goal) then return point(goal) end
  local found=route.find(here,goal,t.turrets,math.max(0,t.margin-route.margin))
  local open=found and turret_cover.exposure(t.turrets,found.way)==0
  if open then
    -- The farthest corner in a clear line. No leg is shorter than a step: the engine calls a
    -- walk of a few tiles done where the scout stands.
    for i=#found.way-1,2,-1 do
      local corner=found.way[i]
      if trip_caution.clear(t,here,corner,retreat) then
        local length=math.max(step,math.min(leg,units.sight(unit),math.sqrt(dist2(here,corner))))
        local p=footing.at(unit,toward(here,bearing(here,corner),length),function(p)
          return trip_caution.clear(t,here,p,retreat)
        end)
        if p then return point(p) end
      end
    end
  elseif not homeward then return end
  if retreat then return trail_legs.back_out(t,unit) end
  return round_walk(t,unit,goal,1)
end

-- The scout stands between the reaches it knows, and no walk out of them is clear. After 600 ticks of that it
-- goes all the same, by the way home that the fewest of them fire on (field.route), corner by corner: what it knows
-- is worth more at home than there, and nobody would come for it. On its dash it judges its walks no more, for each
-- would turn it back. A turret that it sees only then may stand on the rest of its way (trip_caution.sight): it works
-- that out anew. t.pent={tick, x, y} is where it first found no walk, and holds while it stays within 8 tiles, also when
-- it finds walks on which the engine leads it astray. t.dash holds the corners still ahead of it, with anew once such a
-- turret joined.

-- The corners of that way from where the scout stands. The trip gets time for it.
local function corners(op,t,unit,home)
  local circles={}
  for i,turret in ipairs(t.turrets) do
    circles[i]={position=turret.position,reach=turret.actual or turret.reach,arc=turret.arc}
  end
  local found=route.find(unit.position,home,circles,0)
  local way=found and found.way or {unit.position,home}
  op.deadline=math.max(op.deadline,deadlines.at(deadlines.length(way),deadlines.pace(op.group.members),game.tick))
  table.remove(way)
  table.remove(way,1)
  return way
end

-- A scout without a walk has stood its 600 ticks: it dashes from now on.
local function dashes(op,t,unit,home)
  local here,since=unit.position,t.pent
  if not since or dist2(since,here)>trip_caution.same_way^2 then
    since={tick=game.tick,x=here.x,y=here.y}
    t.pent=since
  end
  if game.tick-since.tick<way_home.pent_ticks then return false end
  t.dash=corners(op,t,unit,home)
  return true
end

-- The next walk of the dash: to its next corner, and after the last one to the nest.
local function dash(op,t,unit,home)
  local notes=op.field_notes
  if t.dash.anew then t.dash=corners(op,t,unit,home) end
  local corner=table.remove(t.dash,1)
  t.home=corner or point(home)
  notes.stage=corner and 'back' or 'home'
  return {position=point(t.home)}
end

-- The next point on the way home: the newest trail point, then the nest,
-- that the scout does not already stand at, that lies outside what the trip
-- keeps from every seen turret (kept) and that a straight walk reaches without
-- coming nearer; a scout nearer already takes a walk that never comes closer
-- than where it stands. Without such a point (R95) a scout too near backs out,
-- and any other goes around: a walk toward its next point home (the newest
-- trail point ahead that it does not stand at, else the nest), turned as a
-- trail leg turns, a leg long or, closer in, a perimeter step long; from its
-- end it chooses again. A straight walk to a point too near could cross a
-- turret's reach. With no way at all the scout stands where it is and judges
-- again on the next update, until it dashes. After the first change of its way home
-- (progress) the go-around tries its other side first, and after the second it
-- heads for the nest and no longer for a trail point.
function way_home.homeward(s,op,unit)
  way_home.answer(s,op,unit)
  local notes=op.field_notes
  local t=notes.trail
  local here,home=unit.position,op.nest.position
  if t.dash then return dash(op,t,unit,home) end
  local retreat=trip_caution.inside(t,here)
  for i=t.back-1,0,-1 do
    local p=i>0 and t.legs[i] or home
    if (i==0 or dist2(here,p)>passed^2 and not trip_caution.inside(t,p)) and trip_caution.clear(t,here,p,retreat,i<1 and home) then
      t.back,t.home=i,point(p)
      if i<1 then notes.stage='home' end
      return {position=point(p)}
    end
  end
  local way
  if retreat then way=trail_legs.back_out(t,unit)
  else
    local next_point=home
    for i=trip_caution.changes(t)>=2 and 0 or t.back-1,1,-1 do
      if dist2(here,t.legs[i])>passed^2 then next_point=t.legs[i] break end
    end
    way=round_walk(t,unit,next_point,trip_caution.changes(t)>=1 and -1 or 1)
  end
  -- Without another way it tries again those the engine led it astray on.
  if not way then
    if dashes(op,t,unit,home) then return dash(op,t,unit,home) end
    t.strayed=nil
  end
  t.home=way or point(here)
  return {position=point(t.home)}
end

-- The walk home in flight is still acceptable from where the scout stands. On a dash each is, unless it
-- saw a new turret.
function way_home.home_clear(t,unit,goal,home)
  if t.dash then return not t.dash.anew end
  return trip_caution.clear(t,unit.position,goal,trip_caution.inside(t,unit.position),home)
end

-- A trail ends once, for its first reason: turned home for one of its own, out
-- of time or with its carrier lost on the way out. The funnel counts the ends
-- (spec 5.9.5). A line it probed to the end is a perimeter done, whether or not
-- it found a weak point, and a scan too full to judge a way from blocks it.
local ends={budget='budget',no_gain='no_gain',blocked='blocked',blind='blocked',perimeter='perimeter_done',weak_point='perimeter_done',
  objective='unguarded_target',hit='hit',water='water',lost='lost',timeout='timeout'}
function way_home.finish(op,reason)
  local t=op.field_notes.trail
  if t.ended then return end
  t.ended=reason
  funnel.count('trail_end_'..ends[reason],1,op.spec.kind)
  wave_log.trail(op,reason,game.tick)
end

-- A trip that turns home on its way round the end of a line has seen the way in all the same
-- when it knows a building behind the line and the straight way there is open. So has one that
-- stands behind the line, but left that way because it came too near to a turret.
local function seen_in(notes,unit)
  local t=notes.trail
  local round=t.round or t.gone and t.gone.round
  if not round then return end
  local e=round.line_end
  local function behind(p)
    return (p.x-e.position.x)*(round.position.x-e.position.x)+(p.y-e.position.y)*(round.position.y-e.position.y)>0
  end
  if not (t.round or behind(unit.position)) then return end
  for _,card in ipairs(notes.cards) do
    local p=card.position
    if behind(p) and turret_cover.open_way(t.turrets,unit.position,p) then return line_notes.file_end(notes,e,card.seen) end
  end
end

-- The scout turns back along its own trail and remembers why. Where it turns
-- is the trail's last endpoint.
function way_home.return_home(s,op,unit,reason)
  local notes=op.field_notes
  local t=notes.trail
  local last=t.legs[#t.legs]
  if not last or dist2(unit.position,last)>passed^2 and not trip_caution.inside(t,unit.position) then t.legs[#t.legs+1]=point(unit.position) end
  seen_in(notes,unit)
  way_home.finish(op,reason)
  notes.stage,t.back,t.leaving='back',#t.legs+1,nil
  return way_home.homeward(s,op,unit)
end

-- On the walk to the nest the scout keeps judging its way from where it
-- stands (R95). A way no longer clear turns it back to choosing among its
-- trail points, where only the nest is left.
function way_home.guard_home(s,op,unit)
  local notes=op.field_notes
  local t=notes.trail
  local nest=op.nest.unit_number
  way_home.answer(s,op,unit)
  if nest==op.nest.unit_number then
    if way_home.home_clear(t,unit,op.nest.position,op.nest.position) then return end
    way_home.progress(s,op,unit)
  end
  notes.stage,t.back='back',1
  return way_home.homeward(s,op,unit)
end

-- The walk in flight led astray or nowhere: the party does not take it again. The last walk
-- home leads to a tile beside the nest, and is judged by the nest.
function way_home.stray(op,unit)
  local notes=op.field_notes
  trip_caution.stray(notes.trail or notes.caution,unit.position,notes.stage=='home' and op.nest.position or op.destination)
end

-- The next walk of a messenger to its receiver, or nil where no way leads round, or once half
-- its time is over: the rest is for the way home. A wood can hold it for good.
function way_home.onward(op,unit,tick)
  local notes,goal=op.field_notes,op.spec.position
  if not notes.caution or 2*tick>op.started+op.deadline then return end
  local p=way_home.passage(notes.caution,unit,goal)
  if not p then return end
  notes.standoff=dist2(p,goal)>0 and p or nil
  return {position=point(p)}
end

-- A scout without a trail goes home: to the nest when the way there is clear, else a walk
-- nearer to it (stage back). Without any walk it stands where it is, and tries again those the
-- engine led it astray on, until it dashes.
function way_home.go_home(s,op,unit)
  way_home.answer(s,op,unit)
  local notes,home=op.field_notes,op.nest.position
  local c=notes.caution
  notes.standoff=nil
  if c.dash then return dash(op,c,unit,home) end
  trip_caution.goes_home(c,home)
  local p=way_home.passage(c,unit,home,true)
  if not p then
    if dashes(op,c,unit,home) then return dash(op,c,unit,home) end
    c.strayed=nil
  end
  notes.stage=p and dist2(p,home)==0 and 'home' or 'back'
  c.home=p or point(unit.position)
  return {position=point(c.home)}
end

-- It keeps judging its walk from where it stands, as a trail does. ended: the walk is over.
function way_home.guard(s,op,unit,ended)
  local notes=op.field_notes
  local last=notes.stage=='home' and op.nest.position
  if not ended and way_home.home_clear(notes.caution,unit,last or notes.caution.home,last) then return end
  return way_home.go_home(s,op,unit)
end

return way_home
