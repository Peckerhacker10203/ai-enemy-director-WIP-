-- Where an animal that waits at its nest stands: a post of its own, among the inhabitants.
--
-- * The posts of a nest are looked for around it in the order of the seeds of a sunflower, the nearest
--   first, so that no ring forms: from 7 tiles off, or from the edge of a larger nest of another mod, and up to 18
--   where many stand on little ground. With the search for a free spot (SEARCH) that is within the 20 tiles in which
--   a nest finds its animals (recruitment.free_units).
-- * A post is free when nobody of the same base has one within 4 tiles: the nests of a base stand side by side. A
--   circle of 6 tiles then holds about 8 animals, where a clutch that stayed as it hatched had 19 and more. Where
--   that ground is full, as at a dozen nests in one place, 2.5 tiles are enough.
-- * It is on ground that joins the nest, and out of the reach of every turret its base knows.
local walker=require('field.walker')
local turret_cover=require('field.turret_cover')
local nest_posts={apart=4,close=2.5,near=7,far=18}

local APART,CLOSE,NEAR,FAR=nest_posts.apart,nest_posts.close,nest_posts.near,nest_posts.far
-- The first post lies so far from the edge of a nest at least.
local CLEAR=3.5
-- The n-th seed lies GROWTH times the root of n from the centre, turned by the golden angle from the one before.
local GROWTH,TURN=2,math.pi*(3-math.sqrt(5))
local LAST=math.floor((FAR/GROWTH)^2)
-- A tree or a rock on the post moves it so far at most.
local SEARCH=2

-- Ground the unit can walk on joins the position to the nest's edge, checked tile by tile along the straight
-- line: a unit across water (on a lake island, say) could never walk home.
function nest_posts.joined(surface,name,c,inner,pos)
  local dx,dy=pos.x-c.x,pos.y-c.y
  local d=math.sqrt(dx*dx+dy*dy)
  for step=inner,d,1 do
    if walker.barred(surface.get_tile(math.floor(c.x+dx*step/d),math.floor(c.y+dy*step/d)),name) then return false end
  end
  return not walker.barred(surface.get_tile(math.floor(pos.x),math.floor(pos.y)),name)
end

-- The posts that are taken lie in a grid of APART tiles, so that a look at one place asks the nine cells around it and
-- not all the posts of a large base.
local ROW=2^20
local function cell(p) return math.floor(p.x/APART)+math.floor(p.y/APART)*ROW end

-- Notes a post in the grid, an empty table at first.
function nest_posts.take(taken,p)
  local k=cell(p)
  taken[k]=taken[k] or {}
  table.insert(taken[k],p)
end

local function free(taken,p,apart)
  local at=cell(p)
  for dy=-ROW,ROW,ROW do
    for dx=-1,1 do
      for _,q in ipairs(taken[at+dx+dy] or {}) do
        if (q.x-p.x)^2+(q.y-p.y)^2<apart^2 then return false end
      end
    end
  end
  return true
end

-- The first free post of the nest for a unit of the name, or nil, and the seed after it. taken holds the posts of the
-- others of its base (nest_posts.take), turrets those the base knows as standing. from is the seed at which the search
-- begins: who looks for the posts of many units in one tick goes on where the one before ended. Beyond LAST the seeds
-- come once more, for the closer posts.
function nest_posts.find(nest,name,taken,turrets,from)
  local surface,c,inner=nest.surface,nest.position,nest.prototype.radius
  local first=math.min(LAST,math.ceil((math.max(NEAR,inner+CLEAR)/GROWTH)^2))
  local ends=2*LAST-first+1
  for n=from or first,ends do
    local seed,apart=n,APART
    if n>LAST then seed,apart=n-LAST+first-1,CLOSE end
    local r,angle=GROWTH*math.sqrt(seed),seed*TURN
    local spot={x=c.x+r*math.cos(angle),y=c.y+r*math.sin(angle)}
    if free(taken,spot,apart) then
      local p=surface.find_non_colliding_position(name,spot,SEARCH,.5)
      if p and free(taken,p,apart) and not turret_cover.in_reach(turrets,p) and nest_posts.joined(surface,name,c,inner,p) then
        return {x=p.x,y=p.y},n+1
      end
    end
  end
  return nil,ends+1
end

return nest_posts
