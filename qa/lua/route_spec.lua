-- The ways round seen turrets (field/route, spec 5.2.5): round the end of a line, through
-- it at the weakest place where no end is near enough, over land, and the same for every
-- peer whatever the order of the turrets or what it kept.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
storage={}
local route=require('field.route')
local work=require('campaign.work_phases')

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function gun(x,y,reach) return {position={x=x,y=y},reach=reach or 18} end
local function text(way)
  local list={}
  for i,p in ipairs(way) do list[i]=string.format('%.0f,%.0f',p.x,p.y) end
  return table.concat(list,' > ')
end
-- Pairs of guns every 16 tiles on x = 300, one gun alone at the given places.
local function line(from,to,single)
  local list={}
  for y=from,to,16 do
    list[#list+1]=gun(300,y)
    if y~=single then list[#list+1]=gun(302,y) end
  end
  return list
end
-- Every 2 tiles along the way: the least distance to a reach, and where it lies.
local function clearance(way,guns,from,to)
  local least=math.huge
  for i=from or 1,(to or #way)-1 do
    local a,b=way[i],way[i+1]
    local n=math.ceil(dist(a,b)/2)
    for k=0,n do
      local p={x=a.x+(b.x-a.x)*k/n,y=a.y+(b.y-a.y)*k/n}
      for _,g in ipairs(guns) do least=math.min(least,dist(p,g.position)-g.reach) end
    end
  end
  return least
end
local function shuffled(list)
  local other={}
  for i=1,#list do table.insert(other,i%3==0 and 1 or #other+1,list[#list+1-i]) end
  return other
end
local wet,shallow=function() return false end,false
f.map.get_tile=function(x,y)
  local water=wet(x,y)
  return {name=not water and 'grass-1' or shallow and 'water-shallow' or 'water',
    collides_with=function(layer) return water and (layer=='water_tile' or layer=='player' and not shallow) end}
end

local home={x=0,y=0}

-- The line ends 72 tiles south of the straight way: the way goes round that end for a goal
-- behind the line and one deep inside, and the centre of the group keeps 12 tiles and the
-- spread of the group from every reach, less the 3 between two cells that touch at a
-- corner, so a member on its edge keeps 9.
do
  local guns=line(-200,72,40)
  for _,case in ipairs{{goal={x=330,y=0},spread=0},{goal={x=330,y=40},spread=9},{goal={x=400,y=60},spread=9},
      {goal={x=400,y=60},spread=20}} do
    local found=route.find(home,case.goal,guns,case.spread)
    local way,label=found.way,text(found.way)
    assert(dist(way[1],home)==0 and dist(way[#way],case.goal)==0,'the way does not lead from the base to the goal: '..label)
    local crossed
    for i=1,#way-1 do
      local a,b=way[i],way[i+1]
      if (a.x-300)*(b.x-300)<0 then crossed=a.y+(b.y-a.y)*(300-a.x)/(b.x-a.x) end
    end
    assert(crossed and crossed>=72+18+9+case.spread,'the way does not go round the end: '..label)
    -- The goal 30 tiles behind the line lies nearer to it than a group keeps.
    local last=case.goal.x==330 and #way-1 or #way
    assert(clearance(way,guns,1,last)>=9+case.spread,'the group comes too near to a turret: '..label)
    assert(clearance(way,guns,last)>=10-0.01,'the last stretch comes nearer than the goal lies: '..label)
    assert(found.length<=2*dist(home,case.goal) and math.abs(found.length-(function()
      local l=0 for i=2,#way do l=l+dist(way[i-1],way[i]) end return l end)())<1e-9,'the length of the way')
  end
  -- Without anything in the way it is the straight walk.
  assert(text(route.find(home,{x=330,y=130},guns,9).way)=='0,0 > 330,130')
  assert(text(route.find(home,{x=330,y=0},{},9).way)=='0,0 > 330,0')
end
print('PASS a way leads round the end of a line, and its members stay 9 tiles outside every reach')

-- The nearer end is taken, whichever it is.
do
  local goal={x=330,y=0}
  local south=route.find(home,goal,line(-232,72),9).way
  local north=route.find(home,goal,line(-72,232),9).way
  assert(south[2].y>72 and north[2].y<-72,'not the near end: '..text(south)..' / '..text(north))
end
print('PASS the way takes the nearer end')

-- Both ends are too far: the way crosses where one turret stands instead of two, and is
-- never longer than its limit. A shorter limit takes the detour away the same way.
do
  local goal={x=330,y=0}
  local function crossing(guns,limit)
    local found=route.find(home,goal,guns,9,limit)
    assert(found and found.length<=(limit or 2*330),'the way is longer than it may be')
    for i=1,#found.way-1 do
      local a,b=found.way[i],found.way[i+1]
      if a.x<=300 and b.x>300 then return a.y+(b.y-a.y)*(300-a.x)/(b.x-a.x),found end
    end
  end
  local y,found=crossing(line(-600,600,40))
  assert(math.abs(y-40)<=8,'a closed line is not crossed at the single turret: '..text(found.way))
  -- The place before the reach is a corner: there the wave fights the turrets.
  assert(clearance(found.way,line(-600,600,40),1,2)>=18,text(found.way))
  assert(crossing(line(-200,72,40))>100,'the end in reach is not used')
  y,found=crossing(line(-200,72,40),420)
  assert(math.abs(y-40)<=8,'a limit of 420 tiles still gives the way round: '..text(found.way))
  -- A ring.
  local ring,open={},{x=400,y=0}
  for a=0,350,10 do
    local r=math.rad(a)
    ring[#ring+1]=gun(400+60*math.cos(r),60*math.sin(r))
    if a~=90 then ring[#ring+1]=gun(400+62*math.cos(r),62*math.sin(r)) end
  end
  local way=route.find(home,open,ring,0).way
  local inside=way[#way-1]
  assert(inside.y>0 and math.abs(inside.x-400)<=24,'the ring is not entered beside its single turret: '..text(way))
end
print('PASS a line without an end within twice the straight way is crossed at its weakest place')

-- No way is shorter than the straight line: with less left to walk there is none.
do
  local goal={x=330,y=40}
  local straight=dist(home,goal)
  for _,limit in ipairs{0,straight/2,straight-1,-5} do
    for _,guns in ipairs{{},line(-200,72,40)} do
      assert(route.find(home,goal,guns,9,limit)==nil,'a way of '..limit..' tiles over '..straight)
    end
  end
  assert(text(route.find(home,{x=330,y=0},{},9,400).way)=='0,0 > 330,0')
end
print('PASS a limit below the straight line gives no way')

-- Every member of a group on a free way keeps 8 tiles outside every reach, also where a step
-- leads across the corner of a cell and the ground of a corner lies 4 tiles aside.
do
  for x=290,322 do
    for _,to in ipairs{60,67,75} do
      local guns={}
      for y=-200,to,16 do guns[#guns+1]=gun(x,y) end
      for _,spread in ipairs{0,9} do
        local way=route.find(home,{x=x+130,y=0},guns,spread).way
        assert(clearance(way,guns)-spread-4>=route.edge,x..' '..to..': a member comes '..clearance(way,guns)-spread-4 ..' near to a reach: '..text(way))
      end
    end
  end
end
print('PASS every member of a group on a free way keeps 8 tiles outside every reach')

-- Equal inputs in another order give the same way, also for a search that answers for many.
do
  local goals={{x=330,y=0},{x=400,y=60},{x=330,y=130}}
  for _,guns in ipairs{line(-200,72,40),line(-600,600,40)} do
    local other=shuffled(guns)
    for _,goal in ipairs(goals) do
      assert(text(route.find(home,goal,guns,9).way)==text(route.find(home,goal,other,9).way),'the order of the turrets changes the way')
      local a,b=route.to(route.field(home,goals,guns,9),goal),route.to(route.field(home,goals,other,9),goal)
      assert((a and text(a.way))==(b and text(b.way)),'the order of the turrets changes the way of a field')
    end
  end
end
print('PASS the order of the turrets changes no way')

-- Land. A lake at the end of the line moves the way round the lake; water without an end
-- leaves the crossing; and an island is out of reach.
do
  local guns,goal=line(-200,72,40),{x=330,y=0}
  wet=function(x,y) return y>80 and y<180 and x>240 and x<380 end
  local way=route.find(home,goal,guns,9).way
  for i=1,#way-1 do
    local a,b=way[i],way[i+1]
    for k=0,20 do
      local p={x=a.x+(b.x-a.x)*k/20,y=a.y+(b.y-a.y)*k/20}
      -- Within the 4 tiles the ground may lie beside a cell's centre, and the cell.
      assert(not wet(p.x+12,p.y+12) or not wet(p.x-12,p.y-12),'the way leads through the lake: '..text(way))
    end
  end
  -- Straight across is shorter, with nothing to fire on the way either.
  wet=function(x,y) return x>90 and x<230 and math.abs(y)<60 end
  way=route.find(home,goal,{},9).way
  assert(#way>=3,'the way leads through the lake: '..text(way))
  for i=1,#way-1 do
    for k=0,40 do
      local x,y=way[i].x+(way[i+1].x-way[i].x)*k/40,way[i].y+(way[i+1].y-way[i].y)*k/40
      assert(not (x>106 and x<214 and math.abs(y)<44),'the way is cut through the lake: '..text(way))
    end
  end
  wet=function(x,y) return y>80 or y<-208 end
  way=route.find(home,goal,guns,9).way
  local before
  for i=1,#way do before=before or way[i].x>300 and way[i-1] end
  assert(math.abs(before.y-40)<=16,'a line between two lakes is not crossed at its single turret: '..text(way))
  wet=function(x,y) return dist({x=x,y=y},goal)>20 and dist({x=x,y=y},goal)<60 end
  assert(route.find(home,goal,{},9)==nil,'a way leads over water to an island')
  -- Water that units wade through, as the game's shallow water is, is land.
  shallow=true
  assert(text(route.find(home,goal,{},9).way)=='0,0 > 330,0','no way leads through a ford')
  shallow=false
  -- Ground nobody generated yet is none.
  wet=function() return false end
  f.map.is_chunk_generated=function(c) return c.y<=1 end
  way=route.find(home,goal,guns,9).way
  for i=1,#way do assert(way[i].y<96,'the way leads over ground that is not there: '..text(way)) end
  f.map.is_chunk_generated=function() return true end
  -- A field does not know the water; the way it gives is then none.
  wet=function(x,y) return y>80 end
  local field=route.field(home,{goal},guns,9)
  assert(route.to(field,goal)==nil,'a field leads over water')
  wet=function() return false end
  assert(route.to(route.field(home,{goal},line(-600,300),9),goal)==nil,'a field gives a way longer than twice the straight one')
  assert(text(route.to(field,goal).way)==text(route.find(home,goal,guns,9).way),'a field and a search give two ways')
end
print('PASS a way leads over land only')

-- What a peer kept changes neither a way nor a counter: a field of the same inputs, one of
-- other inputs, and more of them than are kept.
do
  local goals={{x=330,y=0},{x=400,y=60}}
  local function counted(guns,spread,from)
    local before=work.status()
    local way=route.to(route.field(from or home,goals,guns,spread),goals[1])
    local after=work.status()
    return (way and text(way.way) or 'none')..' '..after.route_searches-before.route_searches..' '..after.route_cells-before.route_cells
  end
  local near,far=line(-200,72),line(-72,200)
  local warm,other=counted(near,8),counted(far,8)
  assert(warm~=other,'two lines give one way')
  assert(counted(near,8)==warm and counted(near,8)==warm,'a kept field counts or leads otherwise')
  assert(counted(near,20)~=warm,'the spread is not part of what is kept')
  for i=1,route.kept do counted(near,8,{x=-i,y=0}) end
  assert(counted(near,8)==warm,'a field dropped in between leads otherwise')
  package.loaded['field.route']=nil
  local cold=require('field.route')
  assert(text(cold.to(cold.field(home,goals,near,8),goals[1]).way)==warm:match('^(.*) %d+ %d+$'),'a peer without the field takes another way')
  -- Nor is a field taken for one of another spread or reach over the same cells.
  local fields={}
  for spread=8,12 do
    local field=route.field(home,goals,near,spread)
    assert(not fields[field],'a field of another spread is given')
    fields[field]=true
    route.kept=99
  end
  route.kept=4
  local strong={}
  for i,g in ipairs(near) do strong[i]=g end
  strong[16]=gun(near[16].position.x,near[16].position.y,19)
  assert(route.field(home,goals,near,10)~=route.field(home,goals,strong,10),'a field of another reach is given')
  -- A turret that moves by a tile is another field.
  near[#near]=gun(302,90)
  assert(counted(near,8)~=warm)
end
print('PASS a kept field changes nothing but the time')

-- A kept field cuts the way to a goal once. What a caller does with it stays with the
-- caller, and water that came since is seen: only the arithmetic is kept.
do
  local guns,goal=line(-200,72,40),{x=400,y=0}
  local exposure=require('field.walk_exposure')
  local dist2,asked=exposure.dist2,0
  exposure.dist2=function(...) asked=asked+1 return dist2(...) end
  local field=route.field(home,{goal},guns,9)
  local first=route.to(field,goal)
  local cut=asked
  assert(cut>0 and #first.way>2)
  local name=text(first.way)
  first.way[2].x=-999
  table.remove(first.way)
  local again=route.to(route.field(home,{goal},guns,9),goal)
  exposure.dist2=dist2
  assert(asked==cut,'the way to a goal is cut again')
  assert(text(again.way)==name and math.abs(again.length-first.length)<1e-9,'a caller changed the kept way: '..text(again.way))
  wet=function(x) return x>100 and x<160 end
  assert(route.to(field,goal)==nil,'the way leads over the water that came since')
  wet=function() return false end
  assert(text(route.to(field,goal).way)==name)
end
print('PASS a kept field cuts each way once and still looks at the ground')

-- A turret that fires north alone leaves the ground behind it free, wherever its arc begins.
do
  local flame=gun(300,0,60)
  flame.arc={{x=0,y=-1},{x=0,y=-1}}
  local from,to={x=0,y=40},{x=600,y=40}
  local found=route.find(from,to,{flame},5)
  assert(text(found.way)=='0,40 > 600,40','behind a turret that looks away: '..text(found.way))
  local field,covered=route.field(from,{to},{flame},5),0
  for k in pairs(field.cover) do
    local row=math.floor((k-1)/field.grid.columns)
    covered=covered+1
    assert((field.grid.y+row+.5)*field.grid.cell<=20,'the search shuns a cell behind it')
  end
  assert(covered>0,'nothing lies in its fire')
  flame.arc={{x=0,y=1},{x=0,y=1}}
  assert(#route.find(from,to,{flame},5).way>2,'the way leads through the fire')
end
print('PASS the ground behind a turret is free')

-- The work has a bound: no search looks at more than 48 by 48 cells, however far the goal
-- and however many turrets.
do
  for _,far in ipairs{330,1500,6000} do
    local guns={}
    for y=-far,far,24 do guns[#guns+1]=gun(far*0.9,y,30) end
    local before=work.status().route_cells
    route.find(home,{x=far,y=0},guns,28)
    route.field(home,{{x=far,y=0},{x=-far,y=far}},guns,28)
    local cells=work.status().route_cells-before
    assert(cells>0 and cells<=2*48*48,far..': '..cells..' cells')
  end
end
print('PASS a search looks at 48 by 48 cells at most')

-- A wave that stands inside a reach gets out of it, and one whose goal is covered into it.
do
  local guns={gun(10,0),gun(300,0)}
  local way=route.find(home,{x=310,y=0},guns,5).way
  assert(#way>=4 and clearance(way,{guns[1]},3)>=14 and way[#way].x==310,text(way))
end
print('PASS a way leads out of a reach and into one')
