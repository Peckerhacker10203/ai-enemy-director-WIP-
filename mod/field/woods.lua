-- Woods on a walk: how thick the trees and rocks stand on it, and what that costs.
--
-- Units do not fell a wood, they squeeze through between its trees. 30 medium biters come on at 0.65 of
-- their pace at 0.04 trees a tile, at 0.54 at 0.08, at a quarter at 0.16 to 0.24 and at an eighth at 0.32 (40 tiles of
-- wood without a way round, 2.1.28, spitters and small biters much the same). So a tile of wood takes as long as
-- 1 + 20 times its trees a tile.
--
-- A tree or a rock counts where it stands in the way. Mods have trees that units walk through, and
-- helpers of the type of a rock on a layer of their own, which nobody sees.
local walker=require('field.walker')
local woods={toll=20}

local KINDS,TOLL={'tree','simple-entity'},woods.toll
-- The walk is looked at in stretches of 32 tiles, each in a box with at least 8 tiles on both sides.
local STRETCH,BESIDE=32,8

-- The layers of the smallest recruit, read once: a walk is looked at in many stretches.
local smallest

-- What a search for the trees and rocks in the area asks for: those in the way of a unit with the layers, by
-- default of the smallest recruit.
function woods.among(area,layers)
  smallest=smallest or walker.layers()
  return {area=area,type=KINDS,collision_mask=layers or smallest}
end

-- Calls visit(length, trees and rocks for each tile) for each stretch of the straight walk over the points.
local function each(points,visit)
  local surface=game.surfaces.nauvis
  for i=1,#points-1 do
    local a,b=points[i],points[i+1]
    local dx,dy=b.x-a.x,b.y-a.y
    local length=math.sqrt(dx*dx+dy*dy)
    local n=math.max(1,math.ceil(length/STRETCH))
    for k=1,n do
      local x1,y1,x2,y2=a.x+dx*(k-1)/n,a.y+dy*(k-1)/n,a.x+dx*k/n,a.y+dy*k/n
      local left,top,right,bottom=math.min(x1,x2)-BESIDE,math.min(y1,y2)-BESIDE,math.max(x1,x2)+BESIDE,math.max(y1,y2)+BESIDE
      local count=surface.count_entities_filtered(woods.among{{left,top},{right,bottom}})
      visit(length/n,count/((right-left)*(bottom-top)))
    end
  end
end

-- The length of the walk in open tiles: what a group could walk on open ground in the same time.
function woods.length(points)
  local sum=0
  each(points,function(length,trees) sum=sum+length*(1+TOLL*trees) end)
  return sum
end

-- How many times longer the walk takes than on open ground.
function woods.slowness(points)
  local sum,open=0,0
  each(points,function(length,trees) sum,open=sum+length*(1+TOLL*trees),open+length end)
  return open>0 and sum/open or 1
end

return woods
