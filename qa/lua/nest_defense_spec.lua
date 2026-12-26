-- An attack on a nest (spec 5.9.3; update 0.33, topic E): code answers it in the next
-- decision, without a model and without a credit. Every unit the nest can spare meets the
-- attacker, and once the fight goes on the nests around send their surplus.
local fixture=dofile('qa/lua/front_fixture.lua')
function table_size(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local colonies=require('campaign.colonies')
local help=require('campaign.nest_help')
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local retry=require('field.command_retry')
local recruitment=require('field.recruitment')

intel.propose=function() return {} end
colonies.propose=function() return {} end
bridge.request=function(role) assert(role=='tactic','the '..role..' model was asked about an attack on a nest') return true end

-- Nests at the given x, each with its free units; the attacker stands at 8.
local function scene(nests,difficulty)
  local f=fixture()
  defines.behavior_result={fail=1,success=2,deleted=3}
  defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
  f.enemy.get_evolution_factor=function() return 0 end
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe({})
  local options={difficulty=difficulty or 'hard',experience=false,
    economy={start_credits=40,credit_cap=40,recruit_max=30}}
  local rules=budget.rules(options)
  rules.model_missions=true
  storage.fed_director=budget.new(0,rules)
  storage.fed_director.maturity=100
  local w={f=f,nests={},units={},rules=rules}
  for i,row in ipairs(nests) do
    local n=f.entity('unit-spawner','biter-spawner',row[1],row[3] or 0,f.enemy)
    n.health=350
    combat.on_spawned{spawner=n}
    w.nests[i],w.units[i]=n,{}
    for k=1,row[2] do w.units[i][k]=f.guard(n,'small-biter') end
  end
  w.attacker=f.entity('character','character',8,0,f.player)
  function w.hit(tick,nest,attacker)
    game.tick=tick
    return combat.on_damage{entity=nest or w.nests[1],cause=attacker or w.attacker,final_damage_amount=5,tick=tick}
  end
  -- The decision at the tick: the units sent, by the nest that sent them.
  function w.decide(tick,live)
    game.tick=tick
    local offer=budget.offer(storage.fed_director,rules,tick,live or 0,combat.has_alarm(tick))
    local id,count,class=planner.launch(offer,tick)
    if not id then return end
    assert(class=='defense','a defense is booked as '..tostring(class))
    local op=combat.state().operations[id]
    assert(op and op.kind=='defend' and op.objective==w.attacker,'what left is no defense against the attacker')
    for i,n in ipairs(w.nests) do if op.nest==n then return count,i,id,offer end end
  end
  -- The nests around answer at the tick: the units each nest sent in all, and the parties.
  function w.help(tick)
    game.tick=tick
    help.update(tick,rules,false)
    local parties,by={},{}
    for id,party in pairs(combat.state().helpers or {}) do
      parties[#parties+1]=party
      for i,n in ipairs(w.nests) do if party.nest==n then by[i]=(by[i] or 0)+#party.group.members end end
    end
    table.sort(parties,function(a,b) return a.id<b.id end)
    return by,parties
  end
  -- The nest is hit every 60 ticks from the first tick to the last.
  function w.fight(from,to,nest)
    for tick=from,to,60 do w.hit(tick,nest) end
  end
  return w
end
local function sent(count,nest,units,from,label)
  assert(count==units and nest==from,label..': '..tostring(count)..' units of nest '..tostring(nest))
end
local function equal(v,want,label) assert(v==want,label..': expected '..tostring(want)..', got '..tostring(v)) end
local function funnel(key) return (storage.fed_funnel or {})[key] or 0 end
local function total(by) local n=0 for _,units in pairs(by) do n=n+units end return n end

-- The first hit is answered by all units but the one that stays, at once.
for _,difficulty in ipairs{'medium','hard','nightmare'} do
  local w=scene({{0,6}},difficulty)
  assert(w.decide(600)==nil,'units left without an attack')
  assert(w.hit(615))
  local count,nest=w.decide(630)
  sent(count,nest,5,1,difficulty..': the defense is not every unit the nest can spare')
  assert(not combat.has_alarm(630),'an answered attack still counts as one')
  assert(w.decide(690)==nil,'one attack was answered twice')
  assert(storage.fed_campaign_orders[1].selected=='defend:'..w.nests[1].unit_number..':'..w.attacker.unit_number,
    'the defense is not recorded')
  assert(combat.state().raid_reviews[1].emergency_defense==1,'the defense is not counted')
  combat.update(705,w.rules)
  assert(table_size(combat.state().operations)==1,difficulty..': the defense ended in its first update')
end
print('PASS on Medium and above the nest sends every unit it can spare at once')

-- The unit limit, the front gate and the pace of the fronts bound the defense; the bank
-- does not, and is not touched (H4).
do
  local w=scene{{0,12}}
  local state=storage.fed_director
  state.credits=0
  w.hit(615)
  local count,_,id,offer=w.decide(630)
  equal(count,11,'a defense waited for credits')
  assert(offer.front_gate=='no_credits' and not offer.building_open,'without credits a front opened for others')
  assert(budget.book_defense(state,id,count,630,offer.defense),'the ledger refused the defense')
  equal(state.credits,0,'the bank after a defense without credits')
  assert(state.booked[id]==11 and state.next_wave==930 and state.operations==1,'the defense is no front')
  assert(not budget.book_defense(state,id,count,930,offer.defense),'a defense was booked twice')
  local _,gate=budget.offer(state,w.rules,690,1,true,2)
  equal(gate,'no_credits','the gate beside a defense')

  -- Three attacks in a row leave the bank as it was.
  w=scene({{0,12},{300,12},{600,12}},'nightmare')
  state=storage.fed_director
  for i=1,3 do
    local at=w.f.entity('character','character',300*(i-1)+8,0,w.f.player)
    local tick=630+300*(i-1)
    w.attacker=at
    w.hit(tick-15,w.nests[i],at)
    local n,_,party,o=w.decide(tick)
    assert(n==11 and budget.book_defense(state,party,n,tick,o.defense),'attack '..i..' was not answered')
    equal(state.credits,40,'the bank after attack '..i)
  end
  equal(budget.active_units(state),33,'the units of the defenses')

  w=scene{{0,12}}
  w.rules.active_limit=4
  w.hit(615)
  sent((w.decide(630)),1,4,1,'a defense went over the unit limit')
  w=scene{{0,12}}
  storage.fed_director.recon_credits=2
  w.hit(615)
  assert(w.decide(630,9)==nil,'a defense left although the fronts are full')
  sent((w.decide(690)),1,11,1,'an attack that met a full front was forgotten')
  w=scene{{0,12}}
  storage.fed_director.next_wave=700
  w.hit(615)
  assert(w.decide(630)==nil,'a defense did not keep the pace of the fronts')
  sent((w.decide(720)),1,11,1,'the defense did not leave once the pace allowed it')
end
print('PASS the fronts bound a defense and it costs no credit')

-- On Easy the units of the nest fight on their own, and nobody helps.
do
  local w=scene({{0,12},{20,12}},'easy')
  w.fight(615,855)
  assert(w.decide(870)==nil and w.f.count()==0,'units were called on Easy')
  w.help(870)
  assert(w.f.count()==0 and funnel('help_calls')==0,'a nest called for help on Easy')
  help.update(1800,w.rules,false)
  assert(next(combat.state().fights)==nil,'a fight on Easy was never forgotten')
  assert(not budget.defends('easy') and budget.defends('medium') and budget.defends('nightmare'))
end
print('PASS on Easy nobody is sent')

-- What else hangs on the reserve of a difficulty stays as it was on Medium.
do
  local medium,hard=budget.rules{difficulty='medium',economy={}},budget.rules{difficulty='hard',economy={}}
  assert(medium.reserve==false and hard.reserve==true and medium.front_limit==1 and medium.help and hard.help)
  local state=budget.new(0,medium)
  assert(budget.offer(state,medium,600,0,false).building_open,'the only front of Medium closed to building')
end
print('PASS the defense on Medium leaves the reserve rules alone')

-- The last front of Hard is kept for the defense: a colony job leaves it free, but not while a
-- defense runs on the other one. Who pokes nests does not stop the colonies from growing.
do
  local propose,valid,launch=colonies.propose,colonies.valid,colonies.launch
  colonies.valid=function() return true end
  colonies.launch=function(v) return 9000,3 end
  local function building(prepare,tick,live,difficulty)
    local w=scene({{0,12},{300,12}},difficulty)
    colonies.propose=function(_,n) return n==w.nests[2] and {{id='job',kind='colony',nest=n}} or {} end
    storage.fed_director.recon_credits=2
    prepare(w,storage.fed_director)
    game.tick=tick
    local offer=budget.offer(storage.fed_director,w.rules,tick,live,combat.has_alarm(tick))
    local id,_,class=planner.launch(offer,tick)
    assert(id==nil or id==9000 and class=='front','not the colony job left')
    return id~=nil
  end
  local function defended(w,state)
    w.hit(615)
    local n,_,id,offer=w.decide(630)
    assert(budget.book_defense(state,id,n,630,offer.defense))
  end
  assert(building(function() end,960,0),'no colony job left in peace')
  assert(not building(function(_,state) state.booked[77]=3 end,960,1),'a colony job took the last front')
  assert(building(defended,960,1),'the colonies stand still while a nest is defended')
  assert(not building(defended,900,1),'a colony job did not keep the pace of the fronts')
  assert(not building(function(w,state) defended(w,state) state.booked[77]=3 end,960,2),'a third front on Hard')
  colonies.propose,colonies.valid,colonies.launch=propose,valid,launch
end
print('PASS a defense does not stop the colonies from building')

-- Help: once the fight has gone on for 120 ticks, from the nearest nests above a garrison of
-- three and the guards of their colonies. A donor need not see the attacker.
do
  local w=scene{{0,1},{40,9},{-50,9},{62,9}}
  w.hit(615) w.hit(660) w.hit(720)
  assert(next((w.help(720)))==nil,'a fight of 105 ticks called for help')
  w.hit(735)
  local by,parties=w.help(750)
  assert(by[2]==6 and by[4]==6 and by[3]==4 and total(by)==16,'the cap of Hard is not 16 units, nearest first')
  assert(storage.fed_director.credits==40 and next(storage.fed_director.booked)==nil,'helpers were booked')
  local party=parties[1]
  local c=party.group.command
  assert(c.type==defines.command.attack_area and c.radius==24 and c.distraction==defines.distraction.by_enemy
    and c.destination.x==8 and c.destination.y==0,'the helpers do not attack around the fight')
  assert(funnel('help_calls')==1 and funnel('help_donors')==3 and funnel('helpers_sent')==16,'the help is not counted')
  for id in pairs(party.recruits) do assert(recruitment.pledged(id)==party,'a helper is not pledged to its party') end
  -- The call is spent: nobody else goes for 1,800 ticks.
  w.fight(760,2500)
  equal(total((w.help(2549))),16,'the units of one call')
end
print('PASS a lasting fight calls the nests around, nearest first, within the cap')

do
  local w=scene{{0,1},{20,9}}
  w.fight(615,735)
  equal(total((w.help(750))),6,'the help took the garrison')
  w=scene{{0,1},{20,3}}
  w.fight(615,735)
  equal(total((w.help(750))),0,'the help left three units or fewer at home')
  equal(funnel('help_donors'),0,'a nest without a spare unit is a donor')
  -- It is asked again after 300 ticks, not before.
  for _=1,4 do w.f.guard(w.nests[2],'small-biter') end
  w.fight(795,1035)
  equal(total((w.help(1049))),0,'an empty nest was asked again at once')
  equal(total((w.help(1050))),4,'an empty nest was never asked again')
  w=scene{{0,1},{20,9}}
  w.nests[2].active=false
  w.fight(615,735)
  equal(total((w.help(750))),0,'an inactive nest sent help')
  -- The garrison of Medium is two.
  w=scene({{0,1},{20,9}},'medium')
  w.fight(615,735)
  equal(total((w.help(750))),7,'the help of a nest on Medium')
end
print('PASS a donor keeps its garrison')

-- The units of a Director clutch were paid for the next attack: they neither go nor count for
-- the garrison. In the defense of their own nest they fight.
do
  local units=require('campaign.brood_units')
  for difficulty,expected in pairs{medium=5,hard=4} do
    local w=scene({{0,1},{20,0},{30,12}},difficulty)
    local stock,donor={},w.nests[2]
    storage.fed_brood={stock=stock,local_count={},stock_size=12,assault_jobs={},scout_jobs={}}
    for _=1,12 do
      local u=w.f.guard(donor,'small-biter')
      u.commandable.spawner=nil
      stock[u.unit_number]={unit=u,origin=donor.unit_number,home=donor,clutch=true}
      units.wait_at_nest(u)
    end
    for _=1,7 do w.f.guard(donor,'small-biter') end
    w.fight(615,735)
    local by,parties=w.help(750)
    equal(by[2],expected,difficulty..': the units the donor hatched itself')
    equal(by[3],difficulty=='medium' and 3 or 9,difficulty..': the clutch took the place of other helpers')
    for _,u in ipairs(parties[1].group.members) do assert(not stock[u.unit_number],'a unit the bank paid for left as a helper') end
    equal(recruitment.capacity(donor,48,1),18-expected,'the clutch does not defend its own nest')
  end
end
print('PASS the units of a clutch wait for their attack')

-- The donors per call, and those of one decision: at most eight nests are looked at.
do
  local w=scene({{0,1},{10,4},{12,4},{14,4}},'medium')
  w.fight(615,735)
  local by=w.help(750)
  assert(by[2]==2 and by[3]==2 and not by[4],'Medium called more than two donors')
  local nests={{0,1}}
  for i=1,10 do nests[#nests+1]={10+i,i==10 and 9 or 2} end
  w=scene(nests)
  w.fight(615,735)
  equal(total((w.help(750))),0,'more than eight nests were looked at in one decision')
  w.hit(795)
  equal(w.help(810)[11],6,'the ninth nest was not asked in the next decision')
end
print('PASS a call has its number of donors, a decision its number of looks')

-- Empty nests nearby, however many, do not hide a full one behind them, and the looks of one
-- fight do not starve another.
do
  local nests={{0,1}}
  for i=1,45 do nests[#nests+1]={2+i*.8,1,(i%6)*3} end
  nests[#nests+1]={60,12}
  local w=scene(nests)
  local helped
  for tick=615,1815,60 do
    w.hit(tick)
    if not helped and w.help(tick+15)[#nests] then helped=tick+15 end
  end
  assert(helped and helped<=750+5*60,'45 empty nests hid the full one: '..tostring(helped))

  nests={{0,1},{1000,1},{1030,12}}
  for i=1,60 do nests[#nests+1]={2+i,1,(i%6)*3} end
  w=scene(nests,'nightmare')
  local other=w.f.entity('character','character',1008,0,w.f.player)
  helped=nil
  for tick=615,1815,60 do
    w.hit(tick)
    w.hit(tick,w.nests[2],other)
    if not helped and w.help(tick+15)[3] then helped=tick+15 end
  end
  assert(helped and helped<=810,'one fight took the looks of the other: '..tostring(helped))
end
print('PASS every nest in the radius and every fight has its turn')

-- The units, the donors and the wave of a call count over all its decisions, for 1,800 ticks.
do
  local wave_home=require('campaign.wave_home')
  local defend_home,asked=wave_home.defend_home,{}
  wave_home.defend_home=function(base,around,fight,dead,tick) asked[#asked+1]={base.id,#around,fight.sector,dead,tick} return tick>=810 and {} or nil end
  local w=scene{{0,1},{20,12},{30,1},{40,20},{50,20}}
  local s=combat.state()
  w.fight(615,735)
  game.tick=750
  help.update(750,w.rules,true)
  equal(table_size(s.helpers),2,'the donors of the first decision')
  local function sent_by(i)
    for _,party in pairs(s.helpers) do if party.nest==w.nests[i] then return #party.group.members end end
    return 0
  end
  assert(sent_by(2)==9 and sent_by(4)==7 and sent_by(5)==0,'the first decision')
  assert(s.nests[s.index[w.nests[5].unit_number]].helps_from==nil,'a nest was asked although enough were on their way')
  -- The same call has no place for more, the next one has.
  for tick=795,2475,60 do
    w.hit(tick)
    help.update(tick+15,w.rules,true)
  end
  equal(sent_by(5),0,'more units than one call takes')
  equal(funnel('help_calls'),1,'calls within 1,800 ticks')
  w.hit(2545)
  game.tick=2550
  help.update(2550,w.rules,true)
  assert(sent_by(5)==6 and funnel('help_calls')==2,'the next call was not answered')
  assert(#asked==3 and asked[1][5]==750 and asked[2][5]==810 and asked[3][5]==2550 and asked[1][1]==1 and asked[1][2]==2
    and asked[1][3]=='nauvis/0,0' and funnel('help_waves')==2,'a call asked for more than one wave, or for none')
  wave_home.defend_home=defend_home

  w=scene({{0,1},{20,3},{25,3},{30,2}},'medium')
  w.fight(615,735)
  equal(total((w.help(750))),2,'the two donors of Medium')
  for _=1,8 do w.f.guard(w.nests[4],'small-biter') end
  w.fight(795,1095)
  deaths.record_help(combat.state(),1,'nauvis/0,0',5,1100)
  equal(total((w.help(1110))),2,'a third donor answered the same call')
  equal(funnel('help_refused'),0,'a call that has its donors counts as refused')
end
print('PASS a call has its bounds over all its decisions')

-- The bases within the radius of the difficulty, measured between their anchors.
do
  local function helped(difficulty,x)
    local w=scene({{0,1},{x,9}},difficulty)
    assert(bases.of(combat.state(),w.nests[1])~=bases.of(combat.state(),w.nests[2]),'the scene has one base')
    w.fight(615,735)
    return total((w.help(750)))>0
  end
  assert(not helped('medium',40),'another base helped on Medium')
  assert(helped('hard',96) and not helped('hard',97),'the help radius of Hard is not 96')
  assert(helped('nightmare',160) and not helped('nightmare',161),'the help radius of Nightmare is not 160')
  local w=scene({{0,1},{100,20},{130,20}},'nightmare')
  w.fight(615,735)
  local by=w.help(750)
  assert(by[2]==17 and by[3]==15,'the cap of Nightmare is not 32 units')
end
print('PASS help comes from as far as the difficulty says')

-- A donor answers once in 1,800 ticks, whoever calls, and not while it was hit itself within
-- 900 ticks.
do
  local w=scene{{0,1},{40,20},{80,1}}
  w.fight(615,735)
  equal(w.help(750)[2],16,'the help of one donor')
  for _,party in pairs(combat.state().helpers) do party.group.destroy() end
  combat.state().helpers={}
  local second=w.f.entity('character','character',84,0,w.f.player)
  for tick=1000,1120,60 do w.hit(tick,w.nests[3],second) end
  equal(total((w.help(1140))),0,'a donor answered two calls within 1,800 ticks')
  for tick=2400,2530,60 do w.hit(tick,w.nests[3],second) end
  equal(total((w.help(2549))),0,'a donor answered again before 1,800 ticks')
  w.hit(2530,w.nests[3],second)
  equal(w.help(2550)[2],16,'a donor did not answer after 1,800 ticks')

  w=scene{{0,1},{40,9},{70,9}}
  local other=w.f.entity('character','character',44,0,w.f.player)
  w.hit(600,w.nests[2],other)
  w.fight(1300,1480)
  local by=w.help(1500)
  assert(not by[2] and by[3]==6,'a nest that was hit 900 ticks before gave its units away')
  for tick=1520,1700,60 do w.hit(tick) end
  equal(w.help(1801)[2],6,'a nest helped nobody long after it was hit')
end
print('PASS a donor rests after its help and after its own alarm')

-- A shot in passing, two shots far apart and an attack that is over call nobody; a fight
-- that moves from nest to nest of a base does.
do
  local w=scene{{0,1},{20,9}}
  w.fight(615,675)
  assert(total((w.help(690)))==0 and total((w.help(750)))==0,'a shot in passing called for help')
  w.hit(1276)
  equal(total((w.help(1290))),0,'two shots 601 ticks apart are one fight')
  w=scene{{0,1},{20,9}}
  w.fight(615,735)
  equal(total((w.help(856))),0,'a fight that is over called for help')
  equal(funnel('help_calls'),0,'a call nobody made was counted')
  w=scene{{0,1},{10,1},{20,9}}
  w.hit(615)
  w.nests[1].valid=false
  w.hit(740,w.nests[2])
  equal(w.help(750)[3],6,'a base that loses nest after nest called nobody')
end
print('PASS only a fight that lasts calls for help')

-- No feeding: nobody goes where half as many helpers as would come have died lately, as any
-- base around knows.
do
  for dead,expected in pairs{[3]=0,[2.9]=6} do
    local w=scene{{0,1},{40,9}}
    local s=combat.state()
    deaths.record_help(s,bases.of(s,w.nests[2]).id,'nauvis/0,0',dead,735)
    w.fight(615,735)
    equal(total((w.help(735))),expected,dead..' dead before six came')
    equal(funnel('help_refused'),expected==0 and 1 or 0,'refused calls after '..dead..' dead')
  end
  local w=scene{{0,1},{40,9}}
  local s=combat.state()
  deaths.record_help(s,1,'nauvis/0,0',8,735)
  w.fight(615,735)
  local scan=recruitment.capacity
  recruitment.capacity=function() error('a nest was looked at for a call that is refused anyway') end
  equal(total((w.help(735))),0,'units went where eight had died')
  recruitment.capacity=scan
  -- The killing ground does not end at the line of a sector: the fight goes on at a nest
  -- beside it. Two sectors away it does.
  for place,expected in pairs{['nauvis/0,0']=0,['nauvis/2,-1']=0,['nauvis/0,-1']=0,['nauvis/2,1']=0,['nauvis/3,0']=8,['nauvis/1,2']=8} do
    w=scene({{28,1},{36,1},{50,12}},'medium')
    local by_side=w.f.entity('character','character',40,10,w.f.player)
    deaths.record_help(combat.state(),1,place,30,700)
    for tick=615,735,60 do w.hit(tick,w.nests[2],by_side) end
    equal(total((w.help(750))),expected,'30 dead in '..place..', the fight in nauvis/1,0')
  end
end
print('PASS nobody is sent to a killing ground')

-- A party: it attacks again while the fight goes on, follows it to another nest, walks home
-- once it is over and is dissolved there.
local function party_of(nests,difficulty)
  local w=scene(nests or {{0,1},{40,9}},difficulty)
  w.fight(615,735)
  local _,parties=w.help(750)
  w.s,w.party=combat.state(),parties[1]
  w.group=w.party.group
  function w.complete(result,tick)
    w.group.command=nil
    retry.on_completed{unit_number=w.party.id,result=defines.behavior_result[result],tick=tick}
  end
  return w
end
do
  local w=party_of()
  equal(#w.group.members,6,'the party')
  w.complete('success',800)
  help.tend(810)
  assert(w.group.command.type==defines.command.attack_area and w.party.phase=='help','the party stopped in the middle of a fight')
  local second=w.f.entity('unit-spawner','biter-spawner',0,30,w.f.enemy)
  combat.on_spawned{spawner=second}
  w.hit(1000,second)
  w.complete('success',1010)
  help.tend(1020)
  assert(w.group.command.destination.y>15,'the party did not follow the fight')
  help.tend(1600)
  equal(w.party.phase,'help','the party left before the fight was over')
  -- A party that is shot at stays, whether a nest is hit or not.
  combat.battle_damage({entity=w.group.members[1],cause=w.attacker,tick=1590},w.group)
  help.tend(1605)
  equal(w.party.phase,'help','a party in a fight turned home')
  -- So does one that hits somebody itself.
  combat.battle_damage{entity=w.attacker,cause=w.group.members[1],tick=1700}
  help.tend(1815)
  equal(w.party.phase,'help','a party that fights turned home')
  help.tend(1821)
  local c=w.group.command
  assert(w.party.phase=='home' and c.type==defines.command.go_to_location and math.abs(c.destination.x-40)<=12
    and c.distraction==defines.distraction.by_damage,'the party did not walk home')
  local members={}
  for i,u in ipairs(w.group.members) do members[i]=u end
  w.complete('success',2000)
  help.tend(2010)
  assert(next(w.s.helpers)==nil and not w.group.valid,'the party was not dissolved at home')
  for _,u in ipairs(members) do
    assert(not recruitment.pledged(u.unit_number) and recruitment.eligible(u,w.nests[2]),'a helper is no free unit again')
    assert(u.commandable.command.type~=defines.command.stop,'a helper was left standing')
  end
  equal(deaths.count(w.s,1,'nauvis/0,0',2010),0,'deaths nobody died')
end
print('PASS helpers stay for the fight, walk home and are free units again')

-- A party goes all the way: the fight may be over before it is there, and whoever fought is
-- often at the next nest by then.
do
  local w=party_of()
  help.tend(1500)
  assert(w.party.phase=='help' and w.group.command.type==defines.command.attack_area,'the party turned round on its way')
  w.hit(1560)
  w.complete('success',1600)
  help.tend(1605)
  assert(w.party.phase=='help' and w.group.command,'the party left a fight that began again')
  w=party_of()
  w.complete('success',1600)
  help.tend(1605)
  equal(w.party.phase,'home','a party that found nobody did not turn home')
  -- Whoever it meets on the way counts as the fight.
  w=party_of()
  combat.battle_damage({entity=w.group.members[1],cause=w.attacker,tick=1400},w.group)
  help.tend(1515)
  equal(w.party.phase,'help','a party in a fight on its way turned home')
  help.tend(1521)
  equal(w.party.phase,'home','a party that beat off somebody on its way walks on to a fight that is over')
end
print('PASS helpers reach the fight before they turn home')

-- Without helpers on the map a hit asks nothing of its cause: the event comes for every hit of
-- every unit.
do
  local w=party_of()
  help.suspend()
  local cause=setmetatable({},{__index=function(_,key) error('read '..key..' of the cause of a hit') end})
  combat.battle_damage({entity=w.units[1][1],cause=cause,tick=800},w.units[1][1].commandable.parent_group)
end
print('PASS a hit costs nothing while nobody helps')

-- The deadline ends the help while the fight goes on; a walk that fails for good, a dead
-- nest, a lost group and a peaceful map dissolve the party.
do
  local w=party_of()
  local stop=w.party.deadline
  assert(stop>750+1800 and stop<750+1800+1400,'the deadline of a walk of 32 tiles: '..stop)
  w.hit(stop-60)
  help.tend(stop-15)
  equal(w.party.phase,'help','the party left before its deadline')
  help.tend(stop)
  equal(w.party.phase,'home','the party outlived its deadline')
  help.tend(w.party.deadline)
  assert(next(w.s.helpers)==nil and not w.group.valid,'a walk home without end')

  w=party_of()
  for i=1,3 do
    w.complete('fail',800+100*i)
    help.tend(870+100*i)
  end
  equal(w.party.phase,'home','a party that cannot get to the fight did not turn home')
  equal(storage.fed_funnel.by_kind.command_failures.help,3,'the failures of helpers')

  w=party_of()
  w.nests[2].valid=false
  w.complete('success',1400)
  help.tend(1500)
  assert(next(w.s.helpers)==nil and not w.group.valid,'a party without a home was not dissolved')

  -- With another nest of their base they go there, whichever base they help.
  w=party_of{{0,1},{90,1},{70,9},{64,1}}
  assert(w.party.nest==w.nests[3] and w.party.base~=w.party.home,'the scene has one base')
  w.nests[3].valid=false
  w.complete('success',1400)
  help.tend(1500)
  assert(w.party.phase=='home' and w.party.nest==w.nests[4] and math.abs(w.group.command.destination.x-64)<=12,
    'the party of a dead nest did not walk to the next one of its base')
  w.complete('success',2000)
  help.tend(2010)
  assert(next(w.s.helpers)==nil and not w.group.valid)

  w=party_of()
  local first=w.group.members[1]
  w.group.destroy()
  help.tend(765)
  assert(next(w.s.helpers)==nil and not recruitment.pledged(first.unit_number),'units stayed pledged to a lost group')

  w=party_of()
  w.f.map.peaceful_mode=true
  help.tend(765)
  assert(next(w.s.helpers)==nil and not w.group.valid,'helpers fought on a peaceful map')

  w=party_of()
  help.suspend()
  assert(next(w.s.helpers)==nil and not w.group.valid,'helpers outlived the Director')
end
print('PASS every party of helpers ends')

-- The attacked base learns whom its helpers lost, once.
do
  local w=party_of()
  for i=1,3 do
    combat.death(w.group.members[1])
    table.remove(w.group.members,1)
  end
  equal(w.party.deaths,3,'the dead of the party')
  w.complete('success',1330)
  help.tend(1336)
  equal(w.party.phase,'home','the party after the fight')
  equal(deaths.count(w.s,1,'nauvis/0,0',1336),3,'the dead the base learns of')
  combat.death(w.group.members[1])
  w.complete('success',1500)
  help.tend(1500)
  equal(deaths.count(w.s,1,'nauvis/0,0',1336),3,'the dead were filed twice')
  -- All dead: the group is gone with them.
  w=party_of()
  for _,u in ipairs(w.group.members) do combat.death(u) end
  w.group.members={}
  help.tend(765)
  equal(deaths.count(w.s,1,'nauvis/0,0',765),6,'a party that died to the last was not filed')
  assert(next(w.s.helpers)==nil)
end
print('PASS the base learns what its helpers lost')

-- The attacker may be gone by the time anybody looks: a vehicle that is mined, a turret that
-- dies. A hit without a cause or from one without a number is no alarm.
do
  local w=scene{{0,1},{20,9}}
  w.fight(615,735)
  w.attacker.valid=false
  assert(w.decide(750)==nil and not combat.has_alarm(750),'a dead attacker is an alarm')
  equal(total((w.help(750))),6,'the nests around read the dead attacker')
  assert(combat.on_damage{entity=w.nests[1],final_damage_amount=5,tick=760}==false,'a hit without a cause')
  local shell=w.f.entity('character','character',8,0,w.f.player)
  shell.unit_number=nil
  assert(combat.on_damage{entity=w.nests[1],cause=shell,final_damage_amount=5,tick=760}==false,'a cause without a number')
end
print('PASS an attacker that is gone changes nothing for the helpers')

-- Two bases attacked in one tick are both answered, and the order in which the hits came
-- does not matter.
do
  local function play(first,second)
    local w=scene({{0,1},{300,1},{20,9},{320,9}})
    local far=w.f.entity('character','character',308,0,w.f.player)
    local who={w.attacker,far}
    for tick=615,735,60 do
      w.hit(tick,w.nests[first],who[first])
      w.hit(tick,w.nests[second],who[second])
    end
    local by,parties=w.help(750)
    assert(by[3]==6 and by[4]==6,'not both attacks were answered')
    local ids={}
    for i,party in ipairs(parties) do ids[i]=party.id..':'..party.nest.unit_number..':'..party.base end
    return table.concat(ids,' ')
  end
  equal(play(1,2),play(2,1),'the parties depend on the order of the hits')
end
print('PASS attacks on two bases in one tick are both answered')

-- An attacker gone out of sight, and an alarm older than 360 ticks, are answered by nobody.
do
  local w=scene{{0,6}}
  w.hit(615)
  w.attacker.position={x=60,y=0}
  assert(w.decide(630)==nil,'units left after an attacker out of sight of the nest')
  w=scene{{0,6}}
  w.hit(615)
  assert(w.decide(990)==nil,'units left for an alarm that had passed')
end
print('PASS a passed alarm is answered by nobody')

-- Fire from beyond the sight of the nest: the base learns where the gun stands, as a card its
-- next wave takes by the usual order. Nothing else files one.
local targets=require('campaign.wave_targets')
local function shelling(nests)
  local w=scene(nests or {{0,1},{20,1}},'medium')
  w.s=combat.state()
  w.base=bases.of(w.s,w.nests[1])
  w.book=w.base.book
  function w.gun(kind,x,y)
    local e=w.f.entity(kind,kind,x,y or 0,w.f.player)
    e.force.index=1
    return e
  end
  function w.shell(cause,tick,nest)
    local event={entity=nest or w.nests[1],cause=cause,final_damage_amount=50,tick=tick}
    assert(combat.on_damage(event)==false,'a shot from out of sight is an alarm')
    intel.shelled(w.s,event)
  end
  function w.labs(count,x,risk,rank)
    for i=1,count do
      w.book.cards[#w.book.cards+1]={id=-i,name='lab',kind='lab',position={x=x+20*i,y=0},seen=600,delivered=600,risk=risk,
        purpose_rank=rank,guns=1,hops=0,trail={}}
    end
  end
  -- The guns the base knows of, and its other cards.
  function w.known()
    local guns,others={},0
    for _,card in ipairs(w.book.cards) do
      if card.shelled then guns[#guns+1]=card else others=others+1 end
    end
    return guns,others
  end
  return w
end
do
  local w=shelling()
  local first=w.gun('artillery-turret',200)
  w.shell(nil,600)
  w.shell(w.gun('character',50),600)
  w.shell(w.gun('spider-vehicle',50),600)
  equal(#w.book.cards,0,'a shooter that is no building, or an unknown one, is a card')
  w.shell(first,600)
  w.shell(w.gun('artillery-turret',230),600,w.nests[2])
  equal(#w.book.cards,1,'the cards of one base')
  local card=w.book.cards[1]
  assert(card.id==first.unit_number and card.position.x==200 and card.purpose_rank==5 and card.seen==600 and card.delivered==600,
    'the card of the gun')
  for _,v in pairs(card) do assert(type(v)~='table' or not v.valid,'a card keeps an entity') end
  local target=targets.candidates(w.s,w.base.id,1200,8)[1]
  assert(target and target.card==card,'the next wave does not know the gun')
  -- The same gun renews it once in 600 ticks, where it stands now.
  w.shell(first,1199)
  equal(w.book.cards[1].seen,600,'a card renewed within 600 ticks')
  first.position={x=210,y=0}
  w.shell(first,1200)
  assert(#w.book.cards==1 and w.book.cards[1].seen==1200 and w.book.cards[1].position.x==210,'the gun did not renew its card')
  -- The card holds the longest shot of the gun at a nest.
  equal(w.book.cards[1].shot_range,210,'how far the gun shot')
  w.shell(first,1800,w.nests[2])
  assert(w.book.cards[1].seen==1800 and w.book.cards[1].shot_range==210,'a shorter shot shortens the range')

  -- A wagon is one too. A gun within sight is an alarm, and no card; one that is gone or stands
  -- with the enemy is nothing.
  w=shelling()
  intel.shelled(w.s,{entity=w.nests[1],cause=w.gun('ammo-turret',30),final_damage_amount=5,tick=600})
  local gone=w.gun('artillery-turret',300)
  gone.valid=false
  intel.shelled(w.s,{entity=w.nests[1],cause=gone,final_damage_amount=5,tick=600})
  local own=w.gun('turret',300)
  own.force=w.f.enemy
  intel.shelled(w.s,{entity=w.nests[1],cause=own,final_damage_amount=5,tick=600})
  equal(#w.book.cards,0,'a shooter in sight, gone or of the nest\'s own side is a card')
  -- A book full of scouted cards has room for it: the base was told by a shell.
  w.labs(12,-600,2,3)
  local wagon=w.gun('artillery-wagon',260)
  w.shell(wagon,600)
  local guns,others=w.known()
  assert(#guns==1 and guns[1].id==wagon.unit_number and others==11,'the gun fell out of a full book')
  -- Also of one full of unguarded buildings, which go before it, and at the next delivery.
  w=shelling()
  w.labs(12,-600,0,3)
  wagon=w.gun('artillery-wagon',260)
  w.shell(wagon,600)
  guns,others=w.known()
  assert(#guns==1 and others==11,'the gun found no room beside unguarded buildings')
  intel.file_sightings(w.s,w.nests[1],{{id=-50,name='lab',kind='lab',position={x=100,y=0},seen=700,risk=0,purpose_rank=5,guns=0,
    hops=0,trail={}}},{},700)
  guns,others=w.known()
  assert(#guns==1 and others==11,'a delivery pushed the gun out')
end
print('PASS a base learns where fire from out of sight comes from')

-- One gun per base. Set down again and again it does not push the factory out of the book, and
-- two that fire in turns do not turn a wave round on its way.
do
  local w=shelling()
  w.labs(8,150,3,4)
  local first=w.gun('artillery-turret',-200,-60)
  w.shell(first,1000)
  for i=1,12 do w.shell(w.gun('artillery-turret',-200,-60-3*i),1000+200*i) end
  local guns,others=w.known()
  assert(#guns==1 and others==8,'twelve shells left '..#guns..' guns and '..others..' of 8 buildings')
  equal(guns[1].id,first.unit_number,'the gun the base goes for changed while its card stood')

  -- A unit that sees nothing at the spot takes the card out, and the next gun files its own.
  intel.forget_cards(w.book,{[first.unit_number]=3500})
  equal(#(w.known()),0,'a gun that was seen gone stays')
  local next_gun=w.gun('artillery-wagon',-300)
  w.shell(next_gun,3600)
  equal(w.known()[1].id,next_gun.unit_number,'the next gun is no card')
end
-- The gun that fires takes the place of one that has been quiet for 3,600 ticks: that may have been taken away.
do
  local w=shelling()
  local gone,fires=w.gun('artillery-turret',-200),w.gun('artillery-turret',-300)
  w.shell(gone,1000)
  w.shell(fires,4599)
  equal(w.known()[1].id,gone.unit_number,'the gun the base goes for changed after 3,599 ticks')
  w.shell(fires,4600)
  local guns=w.known()
  assert(#guns==1 and guns[1].id==fires.unit_number and w.base.shelled.id==fires.unit_number,'the base stays with the gun that is gone')
end
print('PASS a base holds one gun, whatever fires')

-- 36,000 ticks after its last shot the card goes; what a unit saw of the same building stays.
do
  local w=shelling()
  w.labs(1,150,3,4)
  w.book.cards[1].seen=2200
  local gun=w.gun('artillery-wagon',-200)
  w.shell(gun,1000)
  w.shell(gun,2000)
  help.update(37999,w.rules,false)
  equal(#(w.known()),1,'the card went before its time')
  help.update(38000,w.rules,false)
  local guns,others=w.known()
  assert(#guns==0 and others==1 and not w.base.shelled,'a gun that fell silent stays, or took another card along')
  w.shell(gun,38100)
  equal(#(w.known()),1,'a gun that fires again is no card')
  w.known()[1].shelled=nil
  help.update(80000,w.rules,false)
  equal(#w.book.cards,2,'a card a unit brought home went with the shots')
end
print('PASS a gun that falls silent is forgotten')

-- The gun is a sector as any other and never an outpost, which goes before all: nobody knows
-- what guards it. The building behind no turret goes first when it counts for more.
do
  local w=shelling()
  w.labs(1,150,1,4)
  w.shell(w.gun('artillery-turret',-200,-60),1000)
  local guns=w.known()
  assert(not targets.outpost(w.book,guns[1],1100),'the gun is an outpost')
  guns[1].shelled=nil
  assert(targets.outpost(w.book,guns[1],1100),'the scene has no outpost without the mark')
  guns[1].shelled=true
  -- Dead units at the gun count against it as at every sector.
  deaths.record(w.s,w.base.id,require('field.contact_map').sector(guns[1].position),nil,1,1100)
  local list=targets.candidates(w.s,w.base.id,1100,20)
  assert(#list==2 and list[1].card.kind=='lab' and list[2].card.shelled,'the gun goes before every sector')
end
print('PASS a gun is no outpost')

-- A save from 0.32 counted the hits per nest, and its alarm held them: both load, the count goes.
do
  local w=scene{{0,6},{20,9}}
  local s=combat.state()
  s.nests[1].damage_burst={started=500,hits=3}
  combat.migrate(s)
  equal(s.nests[1].damage_burst,nil,'the hits per nest of an old save')
  game.tick=630
  s.alarm={nest=w.nests[1],attacker=w.attacker,tick=615,burst={started=500,hits=3}}
  sent((w.decide(630)),1,5,1,'an alarm of an old save')
  help.tend(630)
  help.update(690,w.rules,false)
  equal(s.helpers,nil,'an old save has helpers')
end
print('PASS a save from 0.32 loads')
