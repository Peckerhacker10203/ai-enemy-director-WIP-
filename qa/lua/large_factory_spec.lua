-- What a large factory (wave_budget, large_factory) changes in the wave cycle, the brood and the slots: the neighbours of
-- a base strike one place with it by one plan, animals that came home are a clutch again, bases tell each other of a
-- target, neighbours buy one after another, and one dear piece of work is done in a slot.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
f.enemy.get_evolution_factor=function() return .5 end
f.map.peaceful_mode=false
f.map.count_entities_filtered=function() return 0 end
f.map.is_chunk_generated=function() return true end
f.map.find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end
settings={global={['fed-difficulty']={value='nightmare'}}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
prototypes.mod_data={['fed-turret-priors']=f.priors,['fed-roles']={data={units={['small-biter']={role='biter',tier=1,slots=1,price=1,evolution=0}}}}}
local work=require('campaign.work_phases')
local strike_plan=require('campaign.strike_plan')

-- The one turn of a tick. The work of a phase that was refused comes first in the same tick a second later, and only then.
do
  storage={}
  assert(work.claim(0) and work.claim(0,true) and storage.fed_work==nil,'without a large factory work waits for a turn')
  work.crowd(true)
  assert(work.claim(0) and not work.claim(0) and not work.claim(0,true),'two turns in one slot')
  assert(work.claim(15,true) and work.claim(30))
  assert(not work.claim(60) and work.claim(60,true),'the purchase of phase 0 was refused twice')
  assert(work.claim(120),'a debt that was paid still holds')
  assert(work.claim(180) and not work.claim(180,true) and work.claim(195) and not work.claim(240) and work.claim(300),'a debt holds for more than a second')
  work.crowd(nil)
  assert(work.claim(120),'a small factory waits for a turn')
end
print('PASS one dear piece of work has its turn in a slot')

-- The plan of a strike: every wave has a place of its own beside the staging point, 20 tiles apart, five in a row across
-- the walk, the next row behind. A place under fire is none. A plan goes an hour part after its strike.
do
  storage={}
  strike_plan.open(1,{goal={x=0,y=0}},1000,0)
  local plan=strike_plan.of{blow={id=1,shared=true}}
  assert(plan and not strike_plan.of{blow={id=1}} and not strike_plan.of{},'who has a plan')
  plan.staging,plan.places={x=100,y=0},1
  local got={}
  for i=1,6 do
    local p=strike_plan.place(plan,{x=0,y=0},'small-biter',{})
    got[i]=p.x..','..p.y
  end
  assert(table.concat(got,' ')=='100,20 100,-20 100,40 100,-40 120,0 120,20',table.concat(got,' '))
  plan.places=1
  local gun={id=1,position={x=100,y=30},reach=15}
  local p=strike_plan.place(plan,{x=0,y=0},'small-biter',{gun})
  assert(p==plan.staging,'a wave waits under a turret')
  strike_plan.open(2,{},9000,8199)
  assert(storage.fed_strikes[1])
  strike_plan.open(3,{},9000,8201)
  assert(not storage.fed_strikes[1] and storage.fed_strikes[2],'an old plan stays in the save')
end
print('PASS the waves of a strike wait side by side')

-- The cycle. Bases of one nest each stand at x; known holds the card of a base.
local known,asked,told,deaf,standing,weight
local function card(id,x) return {id=id,seen=0,position={x=x,y=2000}} end
package.loaded['field.breach']={open_near=function() end}
package.loaded['campaign.wave_targets']={known=function(_,id) return known[id] end,
  candidates=function(_,id) asked=asked+1 return {{goal=known[id].position,card=known[id],sector='s'}} end,
  inquire=function(_,party)
    asked=asked+1
    party.weighed={tick=game.tick,slots=party.slots,list={{goal=known[party.base].position,card=known[party.base],sector='s'}}}
  end,
  kept=function(party,tick) return party.weighed and tick-party.weighed.tick<=300 and party.weighed.slots==party.slots and party.weighed.list end,
  refuses=function() return false end,
  takes=function(s,id,from,c)
    told=told+1
    assert(known[from].id==c.id,'a base told of a card it does not hold')
    if deaf then return false end
    if not known[id] then
      known[id]=c
      table.insert(s.bases[id].book.cards,c)
    end
    return true
  end}
local bases=require('field.bases')
local brood=require('campaign.brood')
local budget=require('campaign.wave_budget')
local cycle=require('campaign.wave_cycle')
local s=require('field.engagements').state()
local started
cycle.bind{waiting=function() end,host=function() end,stands=function(blow) return standing==blow end,start=function(wave) started[#started+1]=wave end,slots_of=function() return weight or 1 end,
  target_slots=function() return 40 end,hold_deadline=function(_,tick) return tick+3000 end,register=function(group,id) return {id=id,base=id,group=group} end}
local economy={}
for _,option in ipairs(require('campaign.wave_settings')) do economy[option.key]=option.default end
local function rules(chunks,level)
  storage.fed_factory={count=chunks,built={},cells={}}
  local r=budget.rules{difficulty=level or 'nightmare',economy=economy,factory_growth=true}
  r.joint_rest=0
  return r
end
local function animal(nest,record)
  local u=f.entity('unit','small-biter',nest.position.x+3,0,f.enemy)
  u.ai_settings={join_attacks=true}
  u.commandable={set_command=function(c) u.commandable.command=c end}
  record.unit,record.origin,record.home,record.post=u,nest.unit_number,nest,false
  storage.fed_brood.stock[u.unit_number]=record
  storage.fed_brood.stock_size=storage.fed_brood.stock_size+1
  require('campaign.brood_units').wait_at_nest(u)
  return u
end
-- size animals at each base: a ready clutch, or with returned such as came home, while the base owes a clutch.
local function colony(places,size,returned)
  known,asked,told,started,standing={},0,0,{},nil
  storage={fed_combat=s,fed_work=nil}
  s.nests,s.index,s.bases,s.base_cells,s.queues,s.next_base={},{},nil,nil,nil,nil
  storage.fed_brood={scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots={},spent=0,failed=0,lost=0}
  storage.fed_cycle={bases={},bought=0,alone=0,ended={},outcomes={}}
  storage.fed_director=budget.new(0)
  local nests={}
  for i,x in ipairs(places) do
    local nest=f.entity('unit-spawner','biter-spawner',x,0,f.enemy)
    nests[i],s.nests[i],s.index[nest.unit_number]=nest,{id=nest.unit_number,nest=nest},i
  end
  bases.migrate(s)
  for i,nest in ipairs(nests) do
    storage.fed_cycle.bases[i]=returned and {owed={from=nest.position,last=0,tick=0}} or {clutch={bought=0,ready=0}}
    for _=1,size do animal(nest,returned and {inherited=true} or {clutch=true}) end
  end
  work.crowd(true)
  return storage.fed_cycle.bases,nests
end
local function play(from,to,r)
  for tick=from,to,60 do
    game.tick=tick
    cycle.send_off(s,tick,r)
  end
end

-- The neighbours of the first base that knows a target go with it, told of it, those next to it first and no more than
-- the factor; the two that are left strike later. The strike chooses one
-- target, and one wave sets out in an update.
do
  local r=rules(300)
  assert(r.joint_strikes==5 and r.large_factory)
  local rows=colony({0,100,200,350,2000,250,300,-100},9)
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  for tick=1215,1215+60*40,60 do
    game.tick=tick
    local before=#started
    cycle.send_off(s,tick,r)
    assert(#started<=before+1,'two waves set out in an update')
  end
  local got={}
  for _,wave in ipairs(started) do
    assert(#wave.group.members==9)
    if wave.blow and wave.blow.id==1 then
      assert(wave.blow.shared)
      got[#got+1]=wave.base
    end
  end
  table.sort(got)
  assert(table.concat(got,' ')=='1 2 3 6 8','who strikes together: '..table.concat(got,' '))
  assert(#started==7 and asked==2,'two strikes of '..#started..' waves chose their targets '..asked..' times')
  assert(storage.fed_strikes[1].target.card==known[1],'the plan holds another target')
  assert(rows[5].clutch and not known[5],'a base far away heard of the target: '..tostring(rows[5].clutch)..' '..tostring(known[5]))
end
print('PASS neighbours strike one place together')

-- One chunk more never makes a strike smaller: six ready bases side by side, below and above the limit of a large factory.
do
  local last=3
  for _,chunks in ipairs{30,77,78,150,274,400} do
    local r=rules(chunks)
    colony({0,100,200,300,-100,-200},9)
    work.crowd(r.large_factory)
    for id=1,6 do known[id]=card(7,0) s.bases[id].book.cards={known[id]} end
    for tick=1200,7200,15 do
      game.tick=tick
      local phase=work.phase(tick)
      if phase==0 then cycle.update(s,tick,r) elseif phase==1 then cycle.send_off(s,tick,r) end
    end
    local first=0
    for _,wave in ipairs(started) do
      if wave.blow and wave.blow.id==1 then first=first+1 end
    end
    assert(first>=last and #started==6,chunks..' chunks: '..first..' waves in the first strike, '..#started..' in all')
    last=first
  end
  assert(last==6)
end
print('PASS a strike does not get smaller as the factory grows')

-- A slot in which another piece of work had its turn lets nobody leave, and the clutch goes in the next one.
do
  local r=rules(300)
  colony({0},4)
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  local rows,tick=storage.fed_cycle.bases,1215
  repeat
    play(tick,tick,r)
    tick=tick+60
  until rows[1].clutch.leaves
  for _=1,20 do
    game.tick,tick=tick,tick+60
    work.claim(game.tick,true)
    cycle.send_off(s,game.tick,r)
  end
  assert(#started==0,'a wave left beside another dear piece of work')
  play(tick,tick+60,r)
  assert(#started==1)
end
print('PASS a wave waits for its turn to leave')

-- While a neighbour hatches a clutch they wait for it, but no longer than two minutes after the first was ready, and not
-- for one that hatches only after that.
for _,case in ipairs{{due=7000,waits=true},{due=7300}} do
  local r=rules(300)
  local rows=colony({0,100,200},9)
  for id=1,3 do known[id]=card(7,0) s.bases[id].book.cards={known[id]} end
  rows[3].clutch.ready=nil
  storage.fed_brood.assault_jobs[1]={assault=3,remaining=4,units={},prices={},due=case.due}
  play(1215,7175,r)
  assert(#started==(case.waits and 0 or 2),'a clutch that is hatched at '..case.due..' and those before it that left: '..#started)
  play(7215,9000,r)
  assert(#started==2,'they wait for ever')
end
print('PASS a strike waits for the neighbours that hatch in time')

-- A leader asks a few bases in an update, and each of them once, also those that do not come along: one whose animals are
-- in a fight as it is asked, and all others where nobody takes the card. The strike waits for none of them.
for _,case in ipairs{{busy=true,strikes=7},{busy=true,chunks=300,strikes=5},{deaf=true}} do
  local r=rules(case.chunks or 2500)
  colony({0,40,80,120,160,200,240,280},9)
  deaf=case.deaf
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  for _,record in pairs(storage.fed_brood.stock) do
    if case.busy and record.origin==s.nests[3].id then record.unit.commandable.distraction_command={} end
  end
  local most=0
  for tick=1215,1215+60*30,60 do
    game.tick=tick
    local before=told
    cycle.send_off(s,tick,r)
    most=math.max(most,told-before)
  end
  -- Beside the leader one base that knows no target asks the leader in an update (hear_word).
  assert(most>=2 and most<=5,'asked in an update: '..most)
  assert(not case.busy or told<=10,'asked again: '..told)
  local together=0
  for _,wave in ipairs(started) do if wave.blow and wave.blow.id==1 then together=together+1 end end
  assert(together==(case.strikes or 0) and not cycle.gathers_for(1),together..' waves in the strike')
end
deaf=nil
print('PASS a leader asks each base around it once, a few at a time')

-- A clutch whose animals fight as its strike leaves is not waited for.
do
  local r=rules(300)
  local rows=colony({0},9)
  rows[1].clutch.leaves,rows[1].clutch.blow=1200,{id=4,ends=9000,shared=true}
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  for _,record in pairs(storage.fed_brood.stock) do record.unit.commandable.distraction_command={} end
  assert(cycle.gathers_for(4))
  play(1215,1215,r)
  assert(#started==0 and rows[1].clutch and not cycle.gathers_for(4),'the strike waits for one that fights at home')
end
print('PASS a strike does not wait for who fights at home')

-- Bases that have only a few animals between them open no strike together: each goes by itself, weighed as it leaves.
do
  local r=rules(300)
  colony({0,100},4)
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  play(1215,1215+60*40,r)
  assert(#started==2 and not started[1].blow and not started[2].blow and not storage.fed_strikes,'eight animals open a joint strike')
end
print('PASS a few animals are no strike')

-- A clutch that is still at its nests while a wave of its strike stands at the staging point leaves at once.
do
  local r=rules(300)
  local rows=colony({0,100},9)
  rows[1].clutch.leaves,rows[1].clutch.blow=9000,{id=4,ends=9000,shared=true}
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  play(1215,1215,r)
  assert(#started==0)
  standing=4
  play(1275,1275,r)
  assert(#started==1 and started[1].blow.id==4,'it waits though the strike stands there')
end
print('PASS who comes late to a strike leaves at once')

-- A leader that forgets its target while it gathers its party holds up nobody.
do
  local r=rules(300)
  local rows=colony({0,3000},9)
  known[2]=card(8,0)
  s.bases[2].book.cards={known[2]}
  storage.fed_cycle.leader=1
  play(1215,1215+60*10,r)
  assert(#started==1 and started[1].base==2 and rows[1].clutch,'the leader without a target keeps the turn')
end
print('PASS a leader without a target gives up its turn')

-- A leader that weighed while it knew nothing weighs anew once it hears of a target.
do
  local r=rules(300)
  local rows=colony({0},9)
  rows[1].clutch.view={base=1,slots=9,weighed={tick=1200,slots=9,list={}}}
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  play(1215,1215+60*8,r)
  assert(#started==1 and asked==1,'the leader without a list')
end
print('PASS an empty list is no choice')

-- An admin's order takes a clutch out of a strike at another place, and it leaves now.
do
  local r=rules(300)
  local rows=colony({0},9)
  rows[1].clutch.leaves,rows[1].clutch.blow=9000,{id=4,ends=9000,shared=true}
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  game.tick=1215
  assert(cycle.order_strike(s,{1},1215,r)==1)
  -- It chooses its target in one update and sets out in the next.
  play(1275,1275,r)
  assert(#started==0 and asked==1)
  play(1335,1335,r)
  assert(#started==1 and not started[1].blow and started[1].weighed.tick==1275 and asked==1,'it went with its strike')
end
print('PASS a named place comes before the strike of others')

-- Animals that came home are a clutch of their base again, though the bank is empty: those of at least a quarter of the
-- target size, 18 slots of 70. Fewer wait for the clutch their base owes.
do
  local r=rules(300)
  local rows=colony({0,1000},8,true)
  weight=2
  animal(s.nests[2].nest,{inherited=true})
  for tick=0,240,60 do game.tick=tick cycle.update(s,tick,r) end
  weight=nil
  assert(rows[1].owed and not rows[1].clutch,'sixteen slots are a clutch')
  assert(rows[2].clutch and not rows[2].owed and brood.clutch(2)==9,'eighteen slots wait for the bank')
end
print('PASS animals that came home are a clutch again')

-- With a full bank the bases that hold a card buy one after another, those around the first before the others, also
-- when none of them ever looked for a clutch. Who holds no card buys nothing.
do
  local r=rules(300)
  local places={0,3000,100,200,6000}
  -- Twelve around the first hold only cards too old for a wave.
  for i=1,12 do places[#places+1]=-60*i end
  local rows=colony(places,0,true)
  for i,nest in ipairs(s.nests) do nest.nest.prototype={spawn_cooldown={min=360,max=150},result_units={{unit='small-biter',spawn_points={{evolution_factor=0,weight=1}}}}} end
  for id=1,4 do known[id]=card(id,0) s.bases[id].book.cards={known[id]} end
  deaf=true
  storage.fed_director.credits=1000
  storage.fed_director.maturity=100
  -- One without a card stood in the line before the others.
  rows[5].waits=0
  for id=6,#places do s.bases[id].book.cards={card(id,0)} end
  local order={}
  for tick=0,60*16,60 do
    game.tick=tick
    cycle.update(s,tick,r)
    for id,row in ipairs(rows) do
      if row.clutch and not order[id] then order[id],order[#order+1]=true,id end
    end
  end
  local got={}
  for _,id in ipairs(order) do if id~=true then got[#got+1]=id end end
  assert(rows[1].clutch and rows[3].clutch and rows[4].clutch and rows[2].clutch and not rows[5].clutch and not rows[6].clutch,'a base with a target and a full bank bought nothing')
  deaf=nil
  local jobs=storage.fed_brood.assault_jobs
  assert(jobs[s.nests[2].id].due>math.max(jobs[s.nests[3].id].due,jobs[s.nests[4].id].due),'the far base bought before the neighbours')
end
print('PASS neighbours buy one after another')

-- A base that was told to strike now buys before those that wait longer, and in the rest after an attack too, when
-- nobody else does.
for _,rest in ipairs{false,true} do
  local r=rules(300)
  r.defense_only=rest or nil
  local rows=colony({0,3000,100},0,true)
  for _,nest in ipairs(s.nests) do nest.nest.prototype={spawn_cooldown={min=360,max=150},result_units={{unit='small-biter',spawn_points={{evolution_factor=0,weight=1}}}}} end
  for id=1,3 do known[id]=card(id,0) s.bases[id].book.cards={known[id]} end
  storage.fed_director.credits,storage.fed_director.maturity=1000,100
  rows[1].waits,rows[3].waits=0,0
  rows[2].strike=60
  game.tick=60
  cycle.update(s,60,r)
  assert(rows[2].clutch and not rows[1].clutch and not rows[3].clutch,'the base that was told waits for its turn')
  game.tick=120
  cycle.update(s,120,r)
  assert((rows[1].clutch~=nil or rows[3].clutch~=nil)==not rest,'who buys in a rest')
end
print('PASS who is told to strike buys first')

-- On Medium and Easy a base buys without a target too: after those that know one, and one after another.
for _,case in ipairs{{'medium',30},{'medium',160},{'easy',500}} do
  local r=rules(case[2],case[1])
  assert((r.large_factory~=nil)==(case[2]>30))
  local rows=colony({0,400,800},0,true)
  work.crowd(r.large_factory)
  for _,nest in ipairs(s.nests) do nest.nest.prototype={spawn_cooldown={min=360,max=150},result_units={{unit='small-biter',spawn_points={{evolution_factor=0,weight=1}}}}} end
  known[3]=card(3,0)
  s.bases[3].book.cards={known[3]}
  storage.fed_director.credits,storage.fed_director.maturity=1000,100
  local at={}
  for tick=0,600,60 do
    game.tick=tick
    cycle.update(s,tick,r)
    for id,row in ipairs(rows) do if row.clutch and not at[id] then at[id]=tick end end
  end
  assert(at[1] and at[2] and at[3],case[1]..' at '..case[2]..' chunks: a base without a target buys nothing')
  assert(case[2]==30 or at[3]<at[1] and at[1]<at[2],'who knows a target comes first')
end
print('PASS bases without a target buy on Medium and Easy')

-- Who knows a target tells the nearest base that knows none, one in an update.
do
  local r=rules(300)
  colony({0,300,100,3000},1)
  storage.fed_cycle.bases={}
  known[1]=card(7,0)
  s.bases[1].book.cards={known[1]}
  local order={}
  for tick=0,60,60 do
    game.tick=tick
    cycle.update(s,tick,r)
    order[#order+1]=(known[2] and 'far ' or '')..(known[3] and 'near' or '')
  end
  assert(order[1]=='near' and order[2]=='far near' and not known[4],table.concat(order,', '))
end
print('PASS bases tell their neighbours of a target')

-- The stock is looked at in turns, and an animal that dies leaves it at once.
do
  local r=rules(300)
  local _,nests=colony({0,100,200,300,400,500,600,700,800,900},10)
  for _,nest in ipairs(nests) do
    nest.prototype={spawn_cooldown={min=360,max=150},result_units={}}
    storage.fed_brood.local_count[nest.unit_number]=10
  end
  local ids=require('field.ordered').keys(storage.fed_brood.stock)
  storage.fed_brood.stock[ids[100]].unit.valid=false
  r.model_missions=true
  local ensure=brood.ensure_scouts
  brood.ensure_scouts=function() end
  game.tick=0
  brood.update(0,r)
  assert(storage.fed_brood.stock_size==100,'more than a share of the stock was looked at')
  brood.died(ids[100])
  assert(storage.fed_brood.stock_size==99 and not storage.fed_brood.stock[ids[100]],'the dead hold their places')
  storage.fed_brood.stock[ids[99]].unit.valid=false
  brood.update(60,r)
  assert(storage.fed_brood.stock_size==98,'the second share')
  -- One whose walk home ended has the next look, whichever nests have it, and goes to its post.
  local late=storage.fed_brood.stock[ids[95]]
  local before=storage.fed_brood.stock_turn
  storage.fed_brood.stock_turn=nests[10].unit_number
  late.homing={tile=late.unit.position,since=60,reissues=0}
  late.unit.commandable.command=nil
  defines.behavior_result=defines.behavior_result or {success=1,fail=2,deleted=3}
  brood.command_completed{unit_number=ids[95],result=defines.behavior_result.success,tick=61}
  assert(late.homing.walked)
  nests[10].prototype.radius=3
  brood.update(90,r)
  assert(not late.homing and late.post and not storage.fed_brood.walked,'it stands where its walk ended')
  storage.fed_brood.stock_turn=before
  -- A small factory looks at all of them in each update.
  storage.fed_brood.stock[ids[98]].unit.valid=false
  brood.update(120,rules(30))
  brood.ensure_scouts=ensure
  assert(storage.fed_brood.stock_size==97)
end
print('PASS the stock is looked at in turns')

-- Many far apart that may leave at once, told to strike or after a long pause, leave one after the other and do not wait
-- for each other for good.
do
  weight=nil
  for _,paused in ipairs{false,true} do
    local r=rules(2500)
    local places={}
    for i=1,20 do places[i]=(i-1)*3000 end
    colony(places,9)
    local ids={}
    for id=1,20 do ids[id],known[id]=id,card(id,0) s.bases[id].book.cards={known[id]} end
    local from=1215
    if paused then
      r.held,r.early,r.defense_only=true,true,true
      play(from,from+54000,r)
      assert(#started==0,'one left in a pause')
      r.held,r.early,r.defense_only,from=false,false,false,from+54060
    else game.tick=from cycle.order_strike(s,ids,from,r) end
    play(from,from+18000,r)
    assert(#started==20,(paused and 'after a pause ' or 'told ')..#started..' of 20 left in five minutes')
  end
end
print('PASS many leave one after the other')

-- Of many trips three have their look in an update, and all of them within a round. Those of a small factory, three at
-- most, have it in each.
do
  storage={fed_combat=s,fed_work=nil}
  local missions=require('field.missions')
  local gone={}
  require('field.intelligence').record_loss=function(_,op) gone[#gone+1]=op.id end
  require('inference.map_session').finished=function() end
  s.missions={}
  for id=1,8 do s.missions[id]={id=id,group={valid=false},scout={valid=false},spec={kind='scout'},cost=1,sector='s'} end
  local most=0
  for tick=0,30,15 do
    game.tick=tick
    local before=#gone
    local out=missions.update(s,tick,{})
    most=math.max(most,#gone-before)
    for id in pairs(out) do assert(s.missions[id],'a trip that ended still counts') end
    assert(table_size(out)==table_size(s.missions),'a trip that waits for its turn does not count')
  end
  assert(most==3 and #gone>=6,'the trips had '..most..' looks at once and '..#gone..' in all')
  -- With a large factory four in a slot, each in a tick of its own, and none in phase 2, which is the planner's. Ten that
  -- go on have their look within a second, whichever slot is the first.
  for first=0,3 do
    storage.fed_work,s.missions,gone=nil,{},{}
    work.crowd(true)
    local function trip(id) s.missions[id]={id=id,group={valid=false},scout={valid=false},spec={kind='scout'},cost=1,sector='s'} end
    for id=1,10 do trip(id) end
    local looked={}
    for slot=first,first+3 do
      for tick=15*slot,15*slot+14 do
        game.tick,gone=tick,{}
        missions.update(s,tick,{})
        assert(#gone<=(work.phase(tick)==2 and 0 or tick%15>=10 and 1 or 0),'tick '..tick..': '..#gone)
        for _,id in ipairs(gone) do
          looked[id]=true
          trip(id)
        end
      end
    end
    assert(table_size(looked)==10,'from slot '..first..' on '..table_size(looked)..' trips had a look in a second')
  end
  -- One that ends in its turn takes none from the others of the slot.
  storage.fed_work,s.missions,gone=nil,{},{}
  work.crowd(true)
  for id=1,4 do s.missions[id]={id=id,group={valid=false},scout={valid=false},spec={kind='scout'},cost=1,sector='s'} end
  for tick=10,13 do
    game.tick=tick
    missions.update(s,tick,{})
  end
  assert(table.concat(gone,' ')=='1 2 3 4','the trips that had their turn: '..table.concat(gone,' '))
end
print('PASS trips take turns')
