-- Ways round the turrets a wave knows of (spec 5.2.5): the least exposed way over a coarse
-- grid, as the corners a group walks to one after another.
--
-- * Grid. Cells of 16 tiles over the box of both ends and of the circles that can matter,
--   with 64 tiles around it for a way round water, at most 48 by 48: a longer box has
--   larger cells. A circle is {position, reach, arc}, a seen
--   turret or a trap of the base; one with an arc (field.turret_cover) is only the part of it in there,
--   with the same distances kept beside it. It covers a cell whose centre lies within its reach, 15
--   tiles and the spread of the group (wave_roster.spread): the way is walked by the group's
--   centre and its members stand around that. A step across a corner takes 3 of the 15 and
--   ground beside the place up to 4 (wave_roster.ground_search), so every member keeps the 8
--   outside a reach that count as free (route.edge).
-- * Cost. A step to a free cell costs its length, to a covered one 7 times that, and 12 times
--   more for each circle whose own reach holds the centre. So a way goes round a line
--   wherever it ends, and where it does not through it at the place where the fewest turrets
--   fire. How many circles cover a cell from outside their reach counts for nothing: a goal
--   close behind a line would else draw every way through it to the nearest place.
-- * Length. A way to one goal is never longer than its limit, by default twice the straight
--   line. The limit holds inside the search: where the free way is too long the result is
--   the cheapest crossing, not none.
-- * Land. A way to one goal leads over generated ground only. The search reads terrain, as
--   the search for a staging point does: terrain shows nothing of the player's.
-- * Corners. The cells are cut to the corners between which the straight walk comes no
--   nearer to a circle than that, or than its own ends where they lie closer.
--   The last free cell before covered ground and the first one after it stay corners. The
--   step between two free cells that touch at a corner may come 3 tiles nearer.
-- * Crossing. Where the way goes through reaches after all, its corners there move by 4 or 8
--   tiles together where fewer turrets fire then: the weakest place of a line may lie
--   between two rows of cells.
-- * One search from a base answers for all its targets (route.field, route.to), without the
--   ground. The four newest are kept by everything they were worked out from, and with each
--   the ways cut from it, so a peer that has none of them gets the same ways and only takes
--   longer. Whether a way leads over land is looked up each time: the ground can change. The
--   work counters take a kept
--   field like a new one: a count of the misses would differ between peers.
--
-- Costs and lengths are whole numbers inside the search, and equal costs are taken in the
-- order of the cells, so the order of the circles changes nothing.
local exposure=require('field.walk_exposure')
local turret_cover=require('field.turret_cover')
local walker=require('field.walker')
local work=require('campaign.work_phases')
-- edge: how far outside a reach every member of a group stays on a walk that counts as free:
-- the engine lets some stray from the others by a few tiles.
local route={cell=16,cells=48,margin=15,room=64,edge=8,covered=6,fired=12,detour=2,kept=4}

local CELL,CELLS,MARGIN,ROOM,DETOUR=route.cell,route.cells,route.margin,route.room,route.detour
local COVERED,FIRED=route.covered,route.fired
-- The length of a step to the next cell and to the one across the corner, in fifths of a cell.
local SIDE,ACROSS=5,7
-- How far beside the centre of a cell its ground may lie.
local ASIDE={{0,0},{4,0},{-4,0},{0,4},{0,-4}}
-- Where the corners of a crossing are tried beside their cells.
local SHIFTS={{0,4},{0,-4},{4,0},{-4,0},{0,8},{0,-8},{8,0},{-8,0}}
-- What rounding may make of two equal distances, squared.
local SLACK=1e-6

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function length_of(way)
  local length=0
  for i=2,#way do length=length+dist(way[i-1],way[i]) end
  return length
end

-- Generated ground that bars no unit at the place, or 4 tiles beside it.
local function land(p,surface)
  for _,o in ipairs(ASIDE) do
    local x,y=math.floor(p.x+o[1]),math.floor(p.y+o[2])
    if surface.is_chunk_generated{x=math.floor(x/32),y=math.floor(y/32)}
        and not walker.barred(surface.get_tile(x,y)) then
      return true
    end
  end
  return false
end

-- Whether land(place) holds every 8 tiles along the straight stretch.
local function over_land(a,b,on_land)
  local n=math.ceil(dist(a,b)/(CELL/2))
  for i=1,n-1 do
    if not on_land{x=a.x+(b.x-a.x)*i/n,y=a.y+(b.y-a.y)*i/n} then return false end
  end
  return true
end

local function all_over_land(way,on_land)
  for i=1,#way-1 do
    if not over_land(way[i],way[i+1],on_land) then return false end
  end
  return true
end

-- The circles as a group of the spread keeps away from them: their places, their own reach
-- and the distance it keeps.
local function widened(circles,spread)
  local list={}
  for i,c in ipairs(circles) do
    list[i]={x=c.position.x,y=c.position.y,position=c.position,arc=c.arc,reach=c.reach,far=c.reach+MARGIN+spread}
  end
  return list
end

-- The box over the points and the circles with the room around it, as {left, top, right,
-- bottom}.
local function box_of(points,circles,room)
  local box={math.huge,math.huge,-math.huge,-math.huge}
  local function add(p,r)
    box[1],box[2]=math.min(box[1],p.x-r),math.min(box[2],p.y-r)
    box[3],box[4]=math.max(box[3],p.x+r),math.max(box[4],p.y+r)
  end
  for _,p in ipairs(points) do add(p,0) end
  for _,c in ipairs(circles) do add(c,c.far) end
  return {box[1]-room,box[2]-room,box[3]+room,box[4]+room}
end

-- The grid over the box with a free cell around it: the size of a cell, the cell the first
-- column and row stand for, and the columns and rows. Around that lies a frame no way enters.
local function grid_of(box)
  local cell=math.max(CELL,math.ceil(math.max(box[3]-box[1],box[4]-box[2])/(CELLS-3)))
  local x,y=math.floor(box[1]/cell)-1,math.floor(box[2]/cell)-1
  return {cell=cell,x=x-1,y=y-1,columns=math.floor(box[3]/cell)-x+4,rows=math.floor(box[4]/cell)-y+4}
end

-- The number of the cell the place lies in; nil outside the grid and in its frame.
local function cell_at(g,p)
  local x,y=math.floor(p.x/g.cell)-g.x,math.floor(p.y/g.cell)-g.y
  if x<1 or y<1 or x>g.columns-2 or y>g.rows-2 then return end
  return y*g.columns+x+1
end

local function centre(g,k)
  local x=(k-1)%g.columns
  return {x=(g.x+x+0.5)*g.cell,y=(g.y+(k-1-x)/g.columns+0.5)*g.cell}
end

-- How many times its length a step to each covered cell costs more, by the number of the
-- cell. None for a free one.
local function covers(g,circles)
  local cover,cell,columns={},g.cell,g.columns
  -- The centre of the cell looked at, one table for all of them: with arcs there are thousands.
  local p={}
  for _,c in ipairs(circles) do
    local px,py,near,far,arc=c.x,c.y,c.reach^2,c.far^2,c.arc
    local left,right=math.max(1,math.floor((px-c.far)/cell)-g.x),math.min(columns-2,math.floor((px+c.far)/cell)-g.x)
    for y=math.max(1,math.floor((py-c.far)/cell)-g.y),math.min(g.rows-2,math.floor((py+c.far)/cell)-g.y) do
      p.y=(g.y+y+0.5)*cell
      local high=(p.y-py)^2
      for x=left,right do
        p.x=(g.x+x+0.5)*cell
        local d=(p.x-px)^2+high
        if d<far and (not arc or turret_cover.aims(c,p,c.far-c.reach)) then
          local k=y*columns+x+1
          cover[k]=(cover[k] or COVERED)+(d<near and (not arc or turret_cover.aims(c,p)) and FIRED or 0)
        end
      end
    end
  end
  return cover
end

-- The cheapest ways from one cell: to the other within the length (in fifths of a cell)
-- over the cells that open accepts, or without another to every cell. Returns the cell each
-- was reached from, how many cells were looked at, and whether it came to the other. The
-- cells wait in lists by what the way through them costs at least; the newest of a list
-- comes first, which is the one farthest on.
local function search(g,cover,from,to,most,open)
  local columns=g.columns
  local closed={}
  for x=1,columns do closed[x],closed[(g.rows-1)*columns+x]=true,true end
  for y=0,g.rows-1 do closed[y*columns+1],closed[(y+1)*columns]=true,true end
  local steps={1,-1,columns,-columns,columns+1,columns-1,1-columns,-1-columns}
  local tx,ty
  if to then tx=(to-1)%columns ty=(to-1-tx)/columns end
  -- What is left to the goal at least, worked out once for each cell: up to eight others lead to it.
  local rests={}
  local function left(k)
    local x=(k-1)%columns
    local dx,dy=math.abs(x-tx),math.abs((k-1-x)/columns-ty)
    local rest=dx>dy and SIDE*dx+(ACROSS-SIDE)*dy or SIDE*dy+(ACROSS-SIDE)*dx
    rests[k]=rest
    return rest
  end
  local cost,length,reached={[from]=0},{[from]=0},{}
  local at,waiting,looked=to and left(from) or 0,1,0
  local lists={[at]={from}}
  while waiting>0 do
    local list=lists[at]
    while list and list[1] do
      local k=list[#list]
      list[#list]=nil
      waiting=waiting-1
      if not closed[k] then
        closed[k]=true
        looked=looked+1
        if k==to then return reached,looked,true end
        if k==from or not open or open(k) then
          local spent,walked=cost[k],length[k]
          for i=1,8 do
            local n,step=k+steps[i],i<=4 and SIDE or ACROSS
            if not closed[n] then
              local c,l,old=spent+step*(1+(cover[n] or 0)),walked+step,cost[n]
              if not old or c<old then
                local rest=to and (rests[n] or left(n)) or 0
                if not most or l+rest<=most then
                  cost[n],length[n],reached[n]=c,l,k
                  local f=c+rest
                  local row=lists[f]
                  if row then row[#row+1]=n else lists[f]={n} end
                  waiting=waiting+1
                end
              end
            end
          end
        end
      end
    end
    lists[at]=nil
    at=at+1
  end
  return reached,looked,false
end

-- Whether the straight stretch comes no nearer to a circle than a group keeps from it, or
-- than the nearer end of the stretch where that is closer. Asked for every cell of a way and
-- every circle, so the distance is worked out in place.
local function clear(circles,a,b)
  local ax,ay,dx,dy=a.x,a.y,b.x-a.x,b.y-a.y
  local square=dx*dx+dy*dy
  for _,c in ipairs(circles) do
    local x,y=c.x-ax,c.y-ay
    local along=x*dx+y*dy
    -- Beside the stretch its middle is nearer than both ends, before and behind it an end is.
    if along>0 and along<square and x*x+y*y-along*along/square<c.far^2-SLACK
        and exposure.aimed2(c,a,b,c.far-c.reach) then return false end
  end
  return true
end

-- The circles whose own reach, and the margin with it, the walk from one point of the way to
-- another comes into.
local function fire_on(circles,way,from,to,margin)
  local list={}
  for _,c in ipairs(circles) do
    local near=(c.reach+margin)^2-SLACK
    for i=from,to-1 do
      local d=exposure.aimed2(c,way[i],way[i+1],margin)
      if d and d<near then
        list[#list+1]=c
        break
      end
    end
  end
  return list
end

-- Moves the corners of the way from one to another together to where the fewest circles fire
-- on them: the first of the equal places, the one they have before the others.
local function shift(circles,way,first,last,on_land)
  local from,to=first-1,last+1
  -- Every place tried lies within 8 tiles of the old one.
  circles=fire_on(circles,way,from,to,8)
  local best,least=way,#fire_on(circles,way,from,to,0)
  for _,o in ipairs(SHIFTS) do
    local moved,dry={},true
    for i=from,to do
      moved[i]=i<first and way[i] or i>last and way[i] or {x=way[i].x+o[1],y=way[i].y+o[2]}
      dry=dry and (not on_land or on_land(moved[i]))
    end
    local n=dry and #fire_on(circles,moved,from,to,0)
    if n and n<least then best,least=moved,n end
  end
  for i=first,last do way[i]=best[i] end
end

-- Moves the corners of each crossing of the way: of the stretches on which circles fire.
local function eased(circles,way,on_land)
  local first
  for i=1,#way-1 do
    local under=fire_on(circles,way,i,i+1,0)[1]
    if under then first=first or i end
    if first and (not under or i==#way-1) then
      local a,b=math.max(2,first),math.min(#way-1,under and i+1 or i)
      if a<=b then shift(circles,way,a,b,on_land) end
      first=nil
    end
  end
  return way
end

-- The way from the start over the cells to the goal, cut to its corners.
local function way_over(g,cover,reached,start,goal,to,circles,on_land)
  local cells,k={},to
  while k do cells[#cells+1],k=k,reached[k] end
  local points,free,last={},{},#cells
  for i=1,last do
    local cell=cells[last+1-i]
    points[i],free[i]=centre(g,cell),not cover[cell]
  end
  points[1],points[last]=start,goal
  if last==1 then return {start,goal} end
  local way,i={start},1
  while i<last do
    local from,j=points[i],i+1
    while j<last and not (free[j] and (not free[j+1] or not free[j-1])) and clear(circles,from,points[j+1])
        and (not on_land or over_land(from,points[j+1],on_land)) do
      j=j+1
    end
    way[#way+1]=points[j]
    i=j
  end
  return eased(circles,way,on_land)
end

-- The circles that a way of the length between the two points can come to.
local function between(circles,start,goal,limit)
  local list={}
  for _,c in ipairs(circles) do
    if dist(start,c)+dist(goal,c)<=limit+2*c.far then list[#list+1]=c end
  end
  return list
end

-- The box cut to where a way of the length between the two points can lead.
local function within(box,start,goal,limit)
  local dx,dy=goal.x-start.x,goal.y-start.y
  local x,y=(start.x+goal.x)/2,(start.y+goal.y)/2
  local wide,high=math.sqrt(math.max(0,limit^2-dy^2))/2,math.sqrt(math.max(0,limit^2-dx^2))/2
  return {math.max(box[1],x-wide),math.max(box[2],y-high),math.min(box[3],x+wide),math.min(box[4],y+high)}
end

local function count(cells)
  work.count('route_searches',1)
  work.count('route_cells',cells)
end

-- The least exposed way over land from the start to the goal for a group of the spread, at
-- most as long as the limit: {way={start, corner.., goal}, length=, straight=the length of
-- the straight line, cells=the cells of the grid, expanded=those the search looked at}; nil
-- when there is none, as with a limit shorter than the straight line.
function route.find(start,goal,circles,spread,limit)
  local straight=dist(start,goal)
  limit=limit or DETOUR*straight
  if limit<straight then return end
  local wide=between(widened(circles,spread),start,goal,limit)
  local g=grid_of(within(box_of({start,goal},wide,ROOM),start,goal,limit))
  local from,to=cell_at(g,start),cell_at(g,goal)
  local cover,known,surface=covers(g,wide),{},game.surfaces.nauvis
  local function open(k)
    if known[k]==nil then known[k]=land(centre(g,k),surface) end
    return known[k]
  end
  -- The ends lie beside the centres of their cells, up to a cell and a half together.
  local reached,looked,done=search(g,cover,from,to,math.floor((limit/g.cell-1.5)*SIDE),open)
  count(looked)
  if not done then return end
  start,goal={x=start.x,y=start.y},{x=goal.x,y=goal.y}
  local function on_land(p)
    local k=cell_at(g,p)
    return k==from or k==to or k~=nil and open(k)
  end
  -- The straight stretches may lead over cells that the search kept clear of as water.
  local way=way_over(g,cover,reached,start,goal,to,wide)
  if not all_over_land(way,on_land) then way=way_over(g,cover,reached,start,goal,to,wide,on_land) end
  return {way=way,length=length_of(way),straight=straight,cells=(g.columns-2)*(g.rows-2),expanded=looked}
end

-- For a party that must not fight: the corners between the two places where the straight walk
-- leads into a circle, none where it does not. Second false when no way leads round.
function route.corners(from,to,circles)
  local function under(way)
    for _,c in ipairs(circles) do
      for i=1,#way-1 do
        if exposure.dist2(c.position,way[i],way[i+1])<c.reach^2-SLACK then return true end
      end
    end
    return false
  end
  if not under{from,to} then return nil,true end
  local found=route.find(from,to,circles,0)
  if not found or under(found.way) then return nil,false end
  local way=found.way
  table.remove(way)
  table.remove(way,1)
  return way[1] and way or nil,true
end

-- The fields kept, the newest first.
local kept={}

-- The ways from the place to everywhere around the goals for a group of the spread.
function route.field(start,goals,circles,spread)
  local wide,points=widened(circles,spread),{start}
  for i,goal in ipairs(goals) do points[i+1]=goal end
  local g=grid_of(box_of(points,wide,0))
  local names={string.format('%.17g,%.17g,%.17g;%d,%d,%d,%d,%d',start.x,start.y,spread,g.cell,g.x,g.y,g.columns,g.rows)}
  for i,c in ipairs(wide) do
    names[i+1]=string.format('%.17g,%.17g,%.17g',c.x,c.y,c.reach)
    for _,edge in ipairs(c.arc or {}) do names[i+1]=names[i+1]..string.format(',%.17g,%.17g',edge.x,edge.y) end
  end
  local key=table.concat(names,';')
  for i,field in ipairs(kept) do
    if field.key==key then
      table.insert(kept,1,table.remove(kept,i))
      count(field.looked)
      return field
    end
  end
  local cover=covers(g,wide)
  local reached,looked=search(g,cover,cell_at(g,start))
  local field={key=key,grid=g,cover=cover,reached=reached,looked=looked,circles=wide,start={x=start.x,y=start.y},ways={}}
  table.insert(kept,1,field)
  kept[route.kept+1]=nil
  count(looked)
  return field
end

-- The way of the field to one of its goals, {way=, length=}; nil when it is longer than
-- twice the straight line or leads over water.
function route.to(field,goal)
  local name=string.format('%.17g,%.17g',goal.x,goal.y)
  local known=field.ways[name]
  if not known then
    local way=way_over(field.grid,field.cover,field.reached,field.start,{x=goal.x,y=goal.y},cell_at(field.grid,goal),field.circles)
    known={way=way,length=length_of(way)}
    field.ways[name]=known
  end
  local surface=game.surfaces.nauvis
  if known.length>DETOUR*dist(field.start,goal) or not all_over_land(known.way,function(p) return land(p,surface) end) then return end
  -- The caller's own: what it does with the places must not reach the kept way.
  local way={}
  for i,p in ipairs(known.way) do way[i]={x=p.x,y=p.y} end
  return {way=way,length=known.length}
end

return route
