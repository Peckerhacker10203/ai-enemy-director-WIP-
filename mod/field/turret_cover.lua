-- What turrets cover: points and walks inside the reach of a list of turrets, plain or with a
-- margin around it. A turret here is a row with its position and its reach.
--
-- * Arc. A turret that does not turn all around, as a flamethrower, fires only into the arc it was
--   built to face. A sighting holds it as arc, the two directions into it across its edges
--   (weapons.edges): nothing beside or behind it is under its fire. What a wave asks counts that
--   (in_reach, fires_at, off, near_walk, exposure, and the walks of walk_exposure). A sighting without an
--   arc, as every one of an older save until the turret is seen again, covers the whole circle, and so does
--   every turret for a weak point, and one of up to 40 tiles for a scout on its trip, which keep a margin from
--   all they saw. Of a longer one a scout keeps out of the arc and the margin beside it (scout_arc): else a rocket
--   turret of 80 tiles that looks away would close half the map to it.
--   Settlers go by the arcs of all their base knows, as their way does (trip_caution.of_base).
-- * Dead zone. Close to it a turret may not fire either. For a flamethrower that is left out, the next one
--   reaches there. Of one that cannot fire within more than 8 tiles a sighting holds how far that goes
--   (dead, compat/defences): a wave that stands there is not under its fire. A scout keeps out of
--   the whole circle, its way in would lead through the fire.
local plane=require('field.plane')
local exposure=require('field.walk_exposure')
local turret_cover={}

local dist2,slack=plane.dist2,plane.slack
-- A trip keeps its caution margin of reach + 8 tiles from every seen turret,
-- reach + 16 when every heading has a recent loss; "reach + 8" in the modules of the
-- trail means the trip's margin. A weak point stays clear of reach + 8 tiles in any case, and
-- from the first line it meets on so does every trip: from reach + 16 it would not see one of
-- lasers.
turret_cover.margin,turret_cover.wide_margin,turret_cover.weak_margin=8,16,8
-- Turrets within 6 tiles of each other are one cluster: paired turrets and second rows.
turret_cover.cluster=6
local weak_margin=turret_cover.weak_margin

-- A turret's reach plus the given margin. The trip cuts the reach of one that
-- stands inside the margin of the nest below zero (trail.begin): it then
-- covers nothing.
function turret_cover.radius(turret,extra) return math.max(0,turret.reach+extra) end

-- A seen turret covers a point within its reach plus the given margin (turret_cover.radius). A
-- base asks this for many cards and turrets at once, so the distance is worked out in place.
function turret_cover.covers(turrets,p,extra)
  for _,turret in ipairs(turrets) do
    local at,reach=turret.position,turret.reach+extra
    local dx,dy=at.x-p.x,at.y-p.y
    if reach>0 and dx*dx+dy*dy<reach*reach-slack then return true end
  end
  return false
end

-- A weak point is covered once a seen turret's reach comes within 8 tiles.
function turret_cover.covered(defenses,p) return turret_cover.covers(defenses,p,weak_margin) end
-- A point lies on the ground a seen turret fires on.
function turret_cover.in_reach(turrets,p)
  for _,turret in ipairs(turrets) do
    if turret_cover.fires_at(turret,p) then return true end
  end
  return false
end
-- A place at the squared distance lies too near to the turret for it to fire there.
function turret_cover.too_near(turret,d2) return turret.dead~=nil and d2<turret.dead^2 end
-- The squared distance below which a point lies within the one turret's reach.
function turret_cover.reach2(turret) return turret_cover.radius(turret,0)^2-slack end
-- The point lies in the arc the turret fires into, or not farther beside it than the margin.
function turret_cover.aims(turret,p,margin)
  if not turret.arc then return true end
  for _,edge in ipairs(turret.arc) do
    if (p.x-turret.position.x)*edge.x+(p.y-turret.position.y)*edge.y<-(margin or 0)-slack then return false end
  end
  return true
end
-- The arc of a sighting that counts for a scout.
local full_circle=40
function turret_cover.scout_arc(sighting) return sighting.reach>full_circle and sighting.arc or nil end
-- How far the turret reaches toward the point, not farther beside its arc than the margin; 0 where it does not aim.
function turret_cover.reach_toward(turret,p,margin) return turret_cover.aims(turret,p,margin) and turret.reach or 0 end
-- The point lies within the one turret's reach and arc, and not in its dead zone. The distance is worked out in place.
function turret_cover.fires_at(turret,p)
  local at,reach=turret.position,turret.reach
  local dx,dy=at.x-p.x,at.y-p.y
  local d2=dx*dx+dy*dy
  return reach>0 and d2<reach*reach-slack and not turret_cover.too_near(turret,d2) and turret_cover.aims(turret,p)
end
-- How far the point lies outside the ground the turret fires on, at least; below zero on it.
function turret_cover.off(turret,p)
  local off=math.sqrt(dist2(turret.position,p))-turret.reach
  for _,edge in ipairs(turret.arc or {}) do
    off=math.max(off,(turret.position.x-p.x)*edge.x+(turret.position.y-p.y)*edge.y)
  end
  return off
end
-- The walk along the path comes within the margin of the ground the turret fires on.
local function enters(turret,path,margin)
  local reach=(turret.reach+margin)^2-slack
  for i=1,#path-1 do
    local d=exposure.aimed2(turret,path[i],path[i+1],margin)
    if d and d<reach then return true end
  end
  return false
end
-- The seen turrets whose reach comes within the margin of a straight walk along the path,
-- in their order; with a limit nil once there are more than so many. A wave that looks
-- around asks this for every turret and target, so the distance is worked out in place for those
-- without an arc.
function turret_cover.near_walk(turrets,path,margin,limit)
  local legs,list={},{}
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local dx,dy=b.x-a.x,b.y-a.y
    local square=dx*dx+dy*dy
    -- A leg without a length is the start of the next.
    if square>0 or i==#path-1 then legs[#legs+1]={x=a.x,y=a.y,dx=dx,dy=dy,square=square} end
  end
  for _,turret in ipairs(turrets) do
    local p=turret.position
    local x,y,reach=p.x,p.y,(turret.reach+margin)^2
    local near=turret.arc and enters(turret,path,margin)
    for i=1,turret.arc and 0 or #legs do
      local leg=legs[i]
      local ox,oy,dx,dy,square=x-leg.x,y-leg.y,leg.dx,leg.dy,leg.square
      local f=ox*dx+oy*dy
      if f>=square then ox,oy=ox-dx,oy-dy
      elseif f>0 then ox,oy=ox-dx*f/square,oy-dy*f/square end
      if ox*ox+oy*oy<reach then
        near=true
        break
      end
    end
    if near then
      list[#list+1]=turret
      if limit and #list>limit then return end
    end
  end
  return list
end
-- The seen turrets whose reach a straight walk along the path enters. A plan asks this for every way it looks at, so the
-- distance (walk_exposure.dist2) is worked out in place for those without an arc.
function turret_cover.exposure(turrets,path)
  local legs,count={},0
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local dx,dy=b.x-a.x,b.y-a.y
    legs[i]={x=a.x,y=a.y,dx=dx,dy=dy,square=dx*dx+dy*dy}
  end
  for _,turret in ipairs(turrets) do
    local p,reach=turret.position,turret.reach^2-slack
    local x,y,entered=p.x,p.y,turret.arc and enters(turret,path,0)
    for i=1,turret.arc and 0 or #legs do
      local leg=legs[i]
      local t=leg.square>0 and math.max(0,math.min(1,((x-leg.x)*leg.dx+(y-leg.y)*leg.dy)/leg.square)) or 0
      if (x-(leg.x+t*leg.dx))^2+(y-(leg.y+t*leg.dy))^2<reach then
        entered=true
        break
      end
    end
    if entered then count=count+1 end
  end
  return count
end

-- No turret of the list fires on the straight way from a to b. One whose reach a trip has cut
-- (trip_caution.cut_reach) still fires as far as it does.
function turret_cover.free_way(turrets,a,b)
  for _,turret in ipairs(turrets) do
    local d=exposure.aimed2(turret,a,b,0)
    if d and d<(turret.actual or turret.reach)^2-slack then return false end
  end
  return true
end

-- The straight way from a to b keeps reach + 8 tiles from every seen turret.
function turret_cover.open_way(turrets,a,b)
  for _,turret in ipairs(turrets) do
    if exposure.dist2(turret.position,a,b)<turret_cover.radius(turret,weak_margin)^2-slack then return false end
  end
  return true
end

return turret_cover
