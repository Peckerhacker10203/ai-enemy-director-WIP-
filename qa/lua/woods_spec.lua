-- Woods (field/woods): what they cost a group on its way, and what the plans of a wave make of that.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={}}
defines.compound_command={return_last=2}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script={active_mods={base='2.1.28'},register_on_object_destroyed=function() return 1 end}
prototypes.mod_data={['fed-turret-priors']=f.priors,['fed-roles']={data={units={}}}}
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 480 end,tile_width=2,tile_height=2,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}

local woods=require('field.woods')
local exposure=require('field.walk_exposure')
local function close(a,b) return math.abs(a-b)<1e-6 end

-- The wood: trees a tile where the place lies in it.
local wood=function() return 0 end
local mask,reads=prototypes.entity['small-biter'].collision_mask,0
prototypes.entity['small-biter']=setmetatable({},{__index=function(_,key) assert(key=='collision_mask') reads=reads+1 return mask end})
f.map.count_entities_filtered=function(q)
  assert(q.type[1]=='tree' and q.type[2]=='simple-entity' and #q.type==2,'it counts other things than trees and rocks')
  assert(q.collision_mask==mask.layers,'it counts trees that units walk through')
  local n=0
  for x=q.area[1][1]+.5,q.area[2][1] do for y=q.area[1][2]+.5,q.area[2][2] do n=n+wood(x,y) end end
  return n
end
local function thick(x) return x>=100 and .3 or 0 end

-- 1 + 20 times the trees a tile, stretch by stretch.
wood=thick
local walk={{x=60,y=0},{x=92,y=0},{x=108,y=0},{x=124,y=0}}
assert(close(woods.length{{x=0,y=0},{x=64,y=0}},64) and close(woods.length{{x=108,y=0},{x=124,y=0}},16*7),'the length in open tiles: '..woods.length{{x=108,y=0},{x=124,y=0}})
assert(close(woods.length(walk),32+16*4+16*7),'the length over several stretches: '..woods.length(walk))
assert(close(woods.slowness(walk),(32+16*4+16*7)/64) and woods.slowness{{x=0,y=0},{x=0,y=0}}==1,'how much a walk is slowed')
assert(reads==1,'the layers of the smallest recruit are read '..reads..' times')
prototypes.entity['small-biter']={collision_mask=mask}
print('PASS a wood costs what a group needs to get through it')

-- The rest of a walk from the first reach on.
local function gun(id,x,y) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0} end
local rest=exposure.rest({gun(1,100,0),gun(2,70,0)},{{x=0,y=0},{x=40,y=0},{x=40,y=0},{x=100,y=0},{x=100,y=50}})
assert(#rest==3 and close(rest[1].x,52) and rest[2].x==100 and rest[3].y==50,'the rest of a walk')
rest=exposure.rest({gun(1,10,0)},{{x=0,y=0},{x=40,y=0}})
assert(#rest==2 and rest[1].x==0,'a walk that starts in a reach')
assert(not exposure.rest({gun(1,0,99)},{{x=0,y=0},{x=40,y=0}}) and not exposure.rest({},{{x=0,y=0},{x=40,y=0}}))
print('PASS a walk is cut where it comes under fire')

local engagements=require('field.engagements')
local bases=require('field.bases')
local staging=require('campaign.wave_staging')
local order=require('campaign.target_order')
local orders=require('campaign.wave_orders')
local s=engagements.state()
local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)
prototypes.entity['small-biter'].speed=.2
order.bind{slots_of=function() return 1 end,coming=function() return false end}
local goal={x=200,y=0}
local function wave_of(n)
  local list={}
  for i=1,n do
    list[i]=f.entity('unit','small-biter',0,0,f.enemy)
    list[i].prototype.attack_parameters={cooldown=30,range=1,ammo_type={action={{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=60,type='physical'}}}}}}}}}
  end
  local members={}
  for _,u in ipairs(list) do members[u.unit_number]=u end
  local card={id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}
  base.book.cards={card}
  return {id=1,base=base.id,slots=n,members=members,group=f.group{valid=true,position={x=0,y=0},members=list},steps={},step=1,
    target={kind='sector',goal=goal,card=card,sector='nauvis/6,0'}}
end

-- A base in a wood with one side cleared, no turret known: the wave stages before the cleared side.
local function corridors(defenses)
  base.book.defenses=defenses or {}
  return staging.corridors(s,base.id,goal,'small-biter',base.book.defenses,5)
end
wood=function() return 0 end
local open=corridors()
assert(open.direct and close(open.direct.slow,1) and not open.left and not open.right,'open ground has flanks')
local wave=wave_of(8)
assert(orders.approach(s,wave,1).staging.x==160)
-- The goal lies in a clearing that is open to the south.
local function clearing(x,y) return x>120 and not (math.abs(x-200)<12 and math.abs(y)<12 or y>0 and math.abs(x-200)<=30) and .3 or 0 end
wood=clearing
local found=corridors()
local south=found.left and found.left.staging.y>0 and found.left or found.right
assert(south and south.staging.y>20 and south.slow<=.75*found.direct.slow,'no flank on the cleared side')
local north=south==found.left and found.right or south==found.right and found.left
assert(not north,'a flank as wooded as the direct way is kept')
assert(orders.approach(s,wave,1).staging.y==south.staging.y,'the wave stages in the wood')
wave.planned=nil
local list=order.corridors(s,wave,1)
assert(list[1].staging.y==south.staging.y,'its plan leads through the wood')
-- A flank that is more exposed is weighed, but nobody stages there unasked.
base.book.defenses={gun(10,200,40)}
found=corridors(base.book.defenses)
assert(staging.barer({slow=3},{slow=4}) and not staging.barer({slow=3.1},{slow=4}))
local chosen=orders.approach(s,wave,1)
for _,side in ipairs{'left','right'} do
  if found[side] and found[side].exposure>found.direct.exposure then assert(chosen~=found[side] and chosen.staging.y~=found[side].staging.y,'it stages on the more exposed side') end
end
print('PASS a wave comes to a factory in the woods over its cleared side')

-- The corner of a square line leaves no room beside it: in a wood the flank lies up to 24 tiles farther out.
local square={gun(20,226,26),gun(21,226,-26),gun(22,174,26),gun(23,174,-26),gun(24,200,26),gun(25,200,-26),gun(26,174,0),gun(27,226,0)}
wood=function() return 0 end
found=corridors(square)
assert(not found.left and not found.right,'the case')
wood=function(x,y) return x<156 and .3 or 0 end
found=corridors(square)
local flank=found.left or found.right
assert(flank and math.sqrt((flank.staging.x-200)^2+flank.staging.y^2)>math.sqrt((found.direct.staging.x-200)^2),'no flank beside a square line')

-- Where the direct way is hardly wooded they are not looked for so far out.
local share=.3*.42/(found.direct.slow-1)
wood=function(x) return x<156 and share or 0 end
found=corridors(square)
assert(close(found.direct.slow,1.42) and not found.left and not found.right,'flanks far out where the direct way is hardly wooded')
-- Only the way from the first known reach on counts: the wood before it costs time, not units.
wood=function(x,y) return x>=100 and x<170 and .3 or 0 end
assert(close(corridors{gun(10,200,0)}.direct.slow,1),'the wood before the reach slows the last leg')

-- A flank through barer ground that a turret more fires on is no place to stage at, the safer one of two is.
do
  local approaches=order.approaches
  local function corridor(name,exposure,slow) return {name=name,exposure=exposure,trapped=0,slow=slow,near={}} end
  local function taken(direct,left,right)
    order.approaches=function() return {direct=direct,left=left,right=right} end
    return orders.approach(s,wave,1).name
  end
  local direct=corridor('direct',1,4)
  assert(taken(direct,corridor('left',2,1))=='direct' and taken(direct,corridor('left',1,1))=='left' and taken(direct,corridor('left',1,3.5))=='direct')
  assert(taken(direct,corridor('left',0,4))=='direct','a safer flank on the same ground is the choice of the plan')
  assert(taken(direct,corridor('left',1,2),corridor('right',0,2))=='right' and taken(nil,corridor('left',1,1),corridor('right',1,1))=='left')
  order.approaches=approaches
end
-- Of two plans that cost the same the one over barer ground goes first, whatever their order.
do
  local function plan(slow) return {slow=slow,near={},estimate={killable=true,win=1,trapped=0,prior_known=true,damage_taken=0,time_under_fire=0}} end
  assert(order.ahead(plan(1),plan(2))==true and order.ahead(plan(2),plan(1))==false and order.ahead(plan(2),plan(1.9))==nil and order.ahead(plan(nil),plan(2))==nil)
  -- The order holds for any three: what goes before one that goes before a third goes before that as well, and what is
  -- alike to two of them does not part them. A way that is barer than another by the measure of the staging lies before it.
  local ways={}
  for _,slow in ipairs{1,1.2,1.4,1.7,2,2.5,2.9,3.3,4,5,8} do
    for _,near in ipairs{0,1} do
      for _,cost in ipairs{0,1} do
        local way=plan(slow)
        way.near[1],way.estimate.damage_taken=near==1 and 7 or nil,cost
        ways[#ways+1]=way
      end
    end
    local way=plan(slow)
    way.estimate={killable=false}
    ways[#ways+1]=way
  end
  local before={}
  for i,a in ipairs(ways) do
    before[i]={}
    for j,b in ipairs(ways) do before[i][j]=order.ahead(a,b) end
  end
  for i=1,#ways do
    assert(before[i][i]==nil)
    for j=1,#ways do
      local ij=before[i][j]
      assert(ij==nil and before[j][i]==nil or ij==not before[j][i],'two ways both go first')
      if i%5==1 and j%5==1 and staging.barer(ways[i],ways[j]) then assert(ij,'a much barer way does not go first') end
      for k=1,#ways do
        if ij~=false and before[j][k]~=false then
          assert(before[i][k]==((ij or before[j][k]) or nil),'no order among ways of the slowness '..ways[i].slow..', '..ways[j].slow..' and '..ways[k].slow)
        end
      end
    end
  end
end

-- What fires on the way fires as long as the wood holds the group.
local function cost(density,at)
  wood=function(x) return x>=(at or 150) and density or 0 end
  local w=wave_of(20)
  local c={kind='direct',staging={x=140,y=0},path={{x=0,y=0},{x=140,y=0},{x=200,y=0}},near={}}
  base.book.defenses={gun(10,200,0)}
  return order.estimate(s,w,c,{},1)
end
local free,slowed=cost(0),cost(.3)
assert(close(slowed.time_under_fire,free.time_under_fire*7) and close(slowed.damage_taken,free.damage_taken*7) and slowed.win<free.win,
  'under fire in the wood: '..free.time_under_fire..' '..slowed.time_under_fire)
-- A wood before the first reach costs no fire.
wood=function(x) return x<170 and .3 or 0 end
base.book.defenses={gun(10,200,0)}
local before=order.estimate(s,wave_of(20),{kind='direct',staging={x=140,y=0},path={{x=0,y=0},{x=140,y=0},{x=200,y=0}},near={}},{},1)
assert(close(before.time_under_fire,free.time_under_fire),'the wood before the reach counts: '..before.time_under_fire)
print('PASS the estimate counts the time a wood holds a wave under fire')

-- A way round a line that leads through a wood is none where it takes longer than its limit on open ground.
local line={}
for y=-60,60,12 do line[#line+1]=gun(100+y,150,y) end
wood=function() return 0 end
local round=staging.way_round(base,nil,goal,'small-biter',line,3)
assert(round,'the case')
wood=function(_,y) return math.abs(y)>70 and .3 or 0 end
assert(not staging.way_round(base,nil,goal,'small-biter',line,3),'it goes round through the wood')
-- Where the straight way is as wooded it may.
wood=function() return .3 end
assert(staging.way_round(base,nil,goal,'small-biter',line,3),'in a wood all over it goes round no more')
print('PASS no way round leads through a wood that takes longer')
