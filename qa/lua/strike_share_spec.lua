-- The waves of a strike with a large factory (campaign.strike_plan) go by one target, one staging point and one plan: the
-- first wave works each of them out, however many come after it. Any other wave works out its own.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
f.map.is_chunk_generated=function() return true end
f.map.find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local strike_plan=require('campaign.strike_plan')
local targets=require('campaign.wave_targets')
local order=require('campaign.target_order')
local orders=require('campaign.wave_orders')
local staging=require('campaign.wave_staging')
local meeting=require('campaign.wave_meeting')
local steps=require('campaign.wave_steps')
local dispatch=require('campaign.wave_dispatch')
local bases=require('field.bases')
storage.fed_combat={bases={},nests={},index={}}
local counts={weigh=0,approach=0,options=0,peripheral=0}
local own={kind='sector',card={id=9},sector='own',goal={x=500,y=0}}
targets.weigh=function() counts.weigh=counts.weigh+1 return {own} end
orders.approach=function() counts.approach=counts.approach+1 return {x=100,y=0} end
orders.walk=function(_,to) return {{type='go_to',destination=to}} end
order.seen=function() return {} end
staging.apart=function(_,c) return c end
meeting.fellow=function() end
local advance=steps.advance
steps.advance=function() end
bases.get=function() return {book={}} end
require('campaign.wave_cards').known=function() return {} end
require('campaign.wave_roster').largest=function() return 'small-biter' end
require('field.breach').open_near=function() end
require('field.traps').entered=function() return {} end

local shared={kind='sector',card={id=7},sector='shared',goal={x=0,y=0}}
strike_plan.open(3,shared,5000,0)
local function wave(id,blow)
  return {id=id,base=id,blow=blow,members={},slots=10,group={position={x=300,y=id},valid=true,members={}}}
end
local function start(w)
  dispatch.start(w,100,{difficulty='nightmare'})
  return w.staging and w.staging.x..','..w.staging.y
end
local list,places={},{}
for i=1,4 do
  list[i]=wave(i,{id=3,shared=true,ends=5000})
  places[i]=start(list[i])
  assert(list[i].target==shared,'wave '..i..' has a target of its own')
end
assert(counts.weigh==0 and counts.approach==1,'four waves weighed their targets '..counts.weigh..' times and looked for a way '..counts.approach..' times')
assert(table.concat(places,' ')=='100,0 100,20 100,-20 100,40','they wait at '..table.concat(places,' '))
-- One that has to leave its place for another looks for it itself.
local moved=wave(5,{id=3,shared=true,ends=5000})
moved.target=shared
start(moved)
assert(counts.approach==1)
local lone=wave(6)
assert(start(lone)=='100,0' and lone.target==own and counts.weigh==1 and counts.approach==2,'a wave without a strike shares something')
print('PASS a strike has one target and one way')

-- One that would lose looks for another target beside its way, but not one of a strike.
do
  order.bind{coming=function() return false end,slots_of=function() return 1 end}
  local corridors,peripheral=order.corridors,order.peripheral
  order.corridors=function() return {{kind='direct',set={},estimate={band='low',win=0,time_under_fire=0,destroyed_value=0}}},{} end
  order.peripheral=function() counts.peripheral=counts.peripheral+1 end
  order.options({},list[1],100)
  assert(counts.peripheral==0,'a wave of a strike looked for a target of its own')
  order.options({},lone,100)
  assert(counts.peripheral==1)
  order.corridors,order.peripheral=corridors,peripheral
end
print('PASS a wave of a strike stays with it')

-- The plan. One that waits to merge is no plan for the others, and one for another target is not theirs.
do
  local corridor={path={{x=300,y=0},{x=100,y=0},{x=0,y=0}},staging={x=100,y=0},set={}}
  local kind='merge'
  order.options=function() counts.options=counts.options+1 return {},{kind=kind,corridor=corridor,steps={}} end
  orders.plan_default({},list[1],200)
  kind='suppress'
  for i=1,4 do
    assert(orders.plan_default({},list[i],200))
    assert(list[i].plan=='suppress' and list[i].corridor==corridor,'wave '..i..' has the plan '..tostring(list[i].plan))
  end
  assert(counts.options==2,'the strike was planned '..counts.options..' times')
  list[4].target=own
  orders.plan_default({},list[4],200)
  orders.plan_default({},lone,200)
  assert(counts.options==4,'a wave took the plan for another target')
end
print('PASS a strike has one plan')

-- With a large factory one wave that arrives works out its plan in a tick, or looks around where its steps are done, also
-- when an event of the game asks for it. The others stop for a tick and ask again. A small one lets all of them.
do
  local work=require('campaign.work_phases')
  local decided,looked={},{}
  dispatch.rules_now=function() return {} end
  dispatch.decide_here=function(w) decided[#decided+1]=w.id end
  orders.further=function(_,w) looked[#looked+1]=w.id return {target=own,steps={}} end
  orders.take=function() return {{type='go_to',destination={x=0,y=0}}} end
  local given={}
  steps.give=function(w,step) given[w.id]=step.type..tostring(step.ticks or '') end
  steps.leave=function() end
  steps.advance=advance
  require('field.command_retry').forget=function() end
  for _,large in ipairs{false,true} do
    decided,looked,given=decided and {},looked and {},{}
    storage.fed_waves=nil
    work.crowd(large)
    for i=11,13 do
      local w=wave(i)
      w.phase,w.arrival,w.steps,w.step='staging','staging',{{type='go_to'}},1
      dispatch.arrive(w,307)
    end
    assert(#decided==(large and 1 or 3) and given[12]==(large and 'stop1' or nil),'plans in one tick: '..#decided)
    local w=wave(14)
    w.phase,w.steps,w.step='dispatched',{},1
    steps.advance(w,307)
    assert(#looked==(large and 0 or 1) and (given[14]=='stop1')==large,'a wave looks around beside a plan')
    if large then
      steps.advance(w,308)
      assert(#looked==0)
      w.steps,w.step={},1
      steps.advance(w,309)
      assert(looked[1]==14,'its turn never comes')
    end
  end
  work.crowd(nil)
end
print('PASS plans that events ask for take turns')

-- With a large factory the parts of one plan take a turn each: the corridors, the other targets of the base where those
-- promise little, and the decision. A few animals look at one target in a turn, and go for the one they would have taken.
do
  local work=require('campaign.work_phases')
  local saved={order.corridors,targets.weigh,dispatch.decide_here}
  local band,log,tick,hole='low',{},1000
  local function part(name) log[#log+1]=name end
  local function ways(_,w,now)
    part('ways to '..w.target.sector)
    w.planned={tick=now,target=w.target,seen=';',repair='',corridors={{kind='direct',set={},estimate={band=w.target.band or band}},hole}}
    return w.planned.corridors
  end
  order.corridors=ways
  targets.weigh=function(_,w,now) part('targets') w.weighed={tick=now,slots=w.slots,list={own}} return {own} end
  dispatch.decide_here=function() part('decision') end
  local function arrives(large,promises,blow)
    storage.fed_waves,log,band=nil,{},promises
    work.crowd(large)
    local w=wave(20,blow)
    w.target,w.phase,w.arrival,w.steps,w.step=own,'staging','staging',{{type='go_to'}},1
    repeat
      tick=tick+1
      dispatch.arrive(w,tick)
    until not w.arrival or #log>5
    return table.concat(log,', ')
  end
  assert(arrives(false,'low')=='decision')
  assert(arrives(true,'low')=='ways to own, targets, decision',arrives(true,'low'))
  assert(arrives(true,'medium')=='ways to own, decision',arrives(true,'medium'))
  assert(arrives(true,'low',{id=8,shared=true})=='ways to own, decision','a wave of a strike looks for other targets')
  hole={kind='weak',set={},estimate={band='medium'}}
  assert(arrives(true,'low')=='ways to own, decision','a wave with a fair way through a hole looks for other targets')
  hole=nil
  -- A plan holds as long as nothing the wave knows has changed, however old it is, and then the wave decides at once.
  order.corridors=saved[1]
  local view,approaches=order.view,order.approaches
  order.view=function() return {planned={}} end
  order.approaches=function() part('ways') return {},{} end
  for _,case in ipairs{{60,';','decision'},{600,';','decision'},{60,'1:18;','decision'},{600,'1:18;','ways, decision'}} do
    storage.fed_waves,log=nil,{}
    work.crowd(true)
    local w=wave(23)
    w.target,w.phase,w.arrival,w.steps,w.step=own,'staging','staging',{{type='go_to'}},1
    w.planned={tick=tick,target=own,seen=case[2],repair='',corridors={{kind='direct',set={},estimate={band='medium'}}}}
    for turn=0,5 do
      if w.arrival then dispatch.arrive(w,tick+case[1]+turn) end
    end
    assert(table.concat(log,', ')==case[3],'a plan of '..case[1]..' ticks: '..table.concat(log,', '))
  end
  order.view,order.approaches=view,approaches
  order.corridors=ways
  -- The few.
  local budget=require('campaign.wave_budget')
  local few=budget.few
  budget.few=function() return true end
  local function row(sector,chance,last) return {kind='sector',card={id=30},sector=sector,goal={x=500,y=0},band=chance,last=last} end
  local far,near,last=row('far','low'),row('near','medium'),row('last','high')
  local function go(list)
    local w=wave(21)
    w.gathers,w.weighed,log=tick,{tick=tick,slots=w.slots,list=list},{}
    -- Its turns come late, and the list still counts.
    local now=tick
    while not dispatch.tried(w,now,{difficulty='nightmare'}) do
      assert(not w.target,'a wave that has not started has a target')
      log[#log+1]='turn'
      now=now+200
      assert(targets.kept(w,now),'the list grew old before the wave started')
    end
    dispatch.start(w,now,{difficulty='nightmare'})
    return table.concat(log,', '),w.target
  end
  local turns,target=go{far,near,last}
  assert(turns=='ways to far, turn, ways to near, turn' and target==near,turns)
  turns,target=go{far,row('gone','high','unreachable'),far,last}
  assert(turns=='ways to far, turn, turn, ways to far, turn' and not target,turns)
  -- A wave at its base finds its targets in one turn and starts in the next.
  local home=require('campaign.wave_home')
  local gathers,inquire,begin=home.gathers,targets.inquire,dispatch.start
  home.bind{pull_out=function(_,give) give() end}
  home.gathers=function() return false end
  budget.few=function() return false end
  targets.inquire=function(_,w,now) part('targets') w.weighed={tick=now,slots=w.slots,list={own}} return true end
  dispatch.start=function() part('start') end
  local w=wave(22)
  w.phase,w.steps,w.step,log='gathering',{},1,{}
  for turn=1,2 do
    home.gather(w,tick+60*turn,{difficulty='nightmare'})
    assert(#log==turn,'turn '..turn..': '..table.concat(log,', '))
  end
  assert(log[2]=='start')
  -- By day one leaves in a second, in whichever of its ticks the next one is asked; with a small factory one in a tick.
  home.gathers=gathers
  local leave={difficulty='nightmare',by_day=false}
  budget.target_slots=function() return 0 end
  storage.fed_waves=nil
  for _,case in ipairs{{true,6035,6041,true},{true,6035,6044,true},{true,6044,6095,false},{false,6035,6035,true},{false,6035,6041,false}} do
    work.crowd(case[1])
    local late=wave(24)
    late.by_day,late.gathers,late.leaves=true,0,false
    require('campaign.wave_registry').state().left=case[2]
    assert(home.gathers(late,case[3],leave)==case[4],'one that left at '..case[2]..' and one asked at '..case[3])
  end
  home.gathers,targets.inquire,dispatch.start=gathers,inquire,begin
  budget.few=few
  order.corridors,targets.weigh,dispatch.decide_here=table.unpack(saved)
  work.crowd(nil)
end
print('PASS the parts of a plan take turns')
