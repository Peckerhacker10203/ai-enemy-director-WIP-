-- A base whose every known target has guns on the way asks the bases around for one that stands
-- open (intel.ask, wave_targets.weigh). Measured on 2.1.28 (scene war-map, base fortress,
-- Nightmare): of 134 waves that went at the main place under fire, 40 had a base beside theirs
-- that knew an open pole of the power line; waves at such a target destroyed 24 times as much.
package.path='mod/?.lua;'..package.path
local fixture=dofile('qa/lua/front_fixture.lua')
local intel=require('field.intelligence')
local bases=require('field.bases')
local targets=require('campaign.wave_targets')
local TICK=20000

local function point(x,y) return {x=x,y=y or 0} end
local function world(places,difficulty)
  local f=fixture()
  settings={global={}}
  data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
  dofile('mod/settings.lua')
  settings.global['fed-difficulty']={value=difficulty or 'nightmare'}
  storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
  require('campaign.map_rules').change('fed-difficulty',difficulty or 'nightmare')
  local s={nests={},index={}}
  local nests,books={},{}
  for i,p in ipairs(places) do
    local n=f.entity('unit-spawner','biter-spawner',p.x,p.y,f.enemy)
    nests[i]=n
    s.nests[i]={id=n.unit_number,nest=n}
    s.index[n.unit_number]=i
  end
  bases.migrate(s)
  storage.fed_combat=s
  for i,n in ipairs(nests) do books[i]=bases.book(s,n) end
  return s,nests,books
end
local function card(id,p,seen,rank)
  return {id=id,name='big-electric-pole',kind='electric-pole',position=p,seen=seen or 19000,delivered=seen or 19000,risk=1,guns=0,
    purpose_rank=rank or 1,hops=0,trail={0}}
end
local function gun(id,p) return {id=id,name='gun-turret',type='ammo-turret',position=p,reach=18,seen=19000} end
local function get(list,id) for _,row in ipairs(list) do if row.id==id then return row end end end

-- The first base knows a lab behind two guns, the second a pole that nobody guards.
local function pair(places,difficulty)
  local s,nests,books=world(places or {point(0),point(0,200)},difficulty)
  books[1].cards={card(500,point(100),nil,3)}
  books[1].defenses={gun(601,point(90)),gun(602,point(95))}
  books[2].cards={card(510,point(-120,200))}
  return s,nests,books
end
local function weigh(s,id) return targets.weigh(s,{id=1,base=id or 1,slots=40},TICK) end

do
  local s,nests,books=pair()
  books[2].defenses={gun(620,point(-120,240))}
  books[2].defenses[1].arc={{x=0,y=1},{x=1,y=0}}
  books[1].weak_points={{id='-120,235',position=point(-120,235),span=30,seen=18000}}
  assert(targets.candidates(s,1,TICK,40)[1].score>0,'the scene has an open target')
  local list=weigh(s)
  assert(list[1].card.id==510 and list[1].score<=0,'the base did not ask for the open target beside it')
  assert(list[2].card.id==500,'its own target is gone')
  local told,source=get(books[1].cards,510),books[2].cards[1]
  assert(told~=source and told.trail~=source.trail,'two books share a report')
  assert(told.seen==19000 and told.delivered==TICK and told.hops==1,'the report has another date or way')
  local told_gun=get(books[1].defenses,620)
  assert(told_gun and told_gun==books[2].defenses[1],'the turrets around it did not come along, or as a copy')
  assert(told_gun.arc and told_gun.arc[1].y==1 and told_gun.arc[2].x==1,'a turret lost the arc it fires into on the way')
  assert(#books[1].weak_points==0,'a reported turret left the gap it covers open')
  -- A messenger does not bring it again, and asking anew leaves no more marks.
  local marks=#source.trail
  assert(source.trail[marks]==nests[1].unit_number)
  assert(s.nests[1].witnessed==TICK,'the base is not among those that learned something')
  books[1].cards={books[1].cards[2].id==500 and books[1].cards[2] or books[1].cards[1]}
  weigh(s)
  assert(get(books[1].cards,510) and #source.trail==marks,'every question makes the report longer')
  -- What one of them sees fall stands on for the other, which has not heard of it.
  intel.mark_gone(books[1],620,'destroyed',TICK)
  assert(get(books[1].defenses,620).destroyed==TICK and not books[2].defenses[1].destroyed,'a base knows what only its neighbour saw')
  -- A save of 0.41 has a copy in each book: equal ones become one row, others stay what they are.
  local function row(id,seen,mark) local d=gun(id,point(0)) d.seen,d.destroyed=seen,mark return d end
  books[1].defenses={row(1,5),row(2,5),row(3,5)}
  books[2].defenses={row(3,5,7),row(2,6),row(1,5)}
  intel.migrate(s)
  local a,b=books[1].defenses,books[2].defenses
  assert(a[1]==b[3] and a[2]~=b[2] and a[3]~=b[1] and b[1].destroyed==7 and b[2].seen==6,'the copies of an old save')
end

-- How far the guns around the target were felt to fire comes along, of other guns nothing.
do
  local s,_,books=pair()
  books[2].defenses={gun(620,point(-120,240))}
  books[2].reaches={['gun-turret']={factor=1.1,tick=7},other={factor=1.5,tick=7}}
  weigh(s)
  local row=books[1].reaches['gun-turret']
  assert(row.factor==1.1 and row.tick==7 and not books[1].reaches.other,'the reach told')
end

-- A gun that reaches the building is told however far it stands (0.40), one that does not within 48 tiles.
do
  local s,_,books=pair()
  local function away(id,y,reach)
    local g=gun(id,point(-120,y))
    g.reach,g.arc=reach,{{x=0,y=1},{x=1,y=1}}
    return g
  end
  books[2].defenses={away(620,255,60),away(621,256,54),away(622,247,18),away(623,250,18)}
  books[2].reaches={['gun-turret']={factor=1.05,tick=0}}
  weigh(s)
  local told={}
  for i=620,623 do told[i]=get(books[1].defenses,i)~=nil end
  assert(told[620] and told[621] and told[622] and not told[623],'the guns told')
  assert(get(books[1].defenses,621).reach==54,'the reach is told twice')
end

-- It keeps to what it knows: with an open target of its own, and without any target.
do
  local s,_,books=pair()
  books[1].defenses={}
  assert(weigh(s)[1].card.id==500 and #books[1].cards==1,'a base with an open target asked')
  books[1].cards={}
  assert(not weigh(s)[1] and #books[1].cards==0,'a base that knows nothing asked')
end

-- The reach is that of the messengers: none below Hard, 144 tiles on Hard, 320 on Nightmare.
for _,case in ipairs{{'easy',90,false},{'medium',90,false},{'hard',140,true},{'hard',150,false},{'nightmare',310,true},{'nightmare',330,false}} do
  local s,_,books=pair({point(0),point(0,case[2])},case[1])
  books[2].cards={card(510,point(-120,case[2]))}
  weigh(s)
  assert((get(books[1].cards,510)~=nil)==case[3],case[1]..' at '..case[2]..' tiles')
end

-- A base without a living nest answers nothing.
do
  local s,nests,books=pair()
  nests[2].active=false
  weigh(s)
  assert(not get(books[1].cards,510),'a dead base answered')
end

-- What does not come along.
local cases={
  ['what the neighbour was told']=function(c) c.hops=1 end,
  ['a gun that shells a nest']=function(c) c.shelled=true end,
  ['a building seen with guns over it']=function(c) c.guns=1 end,
  ['a building that was only hit, so that nobody counted its guns']=function(c) c.guns=nil end,
  ['a sighting too old for a target']=function(c) c.seen=TICK-36001 end,
  ['a building in reach of a turret the neighbour knows']=function(_,_,there) there.defenses={gun(620,point(-120,215))} end,
  ['a building in reach of a turret the base knows']=function(_,own) own.defenses[3]=gun(620,point(-120,215)) end,
  ['a building the base heard is gone']=function(_,own) own.vanished={{id=510,seen=19000}} end,
}
for what,change in pairs(cases) do
  local s,_,books=pair()
  change(books[2].cards[1],books[1],books[2])
  weigh(s)
  assert(not get(books[1].cards,510) and #books[2].cards[1].trail==1,'the base took in '..what)
end
do
  local s,_,books=pair()
  books[2].defenses={gun(620,point(-120,215))}
  books[2].defenses[1].destroyed=19500
  books[1].vanished={{id=510,seen=18999}}
  weigh(s)
  assert(get(books[1].cards,510),'a fallen turret or an older report of its end kept the target back')
end
-- A gun that nobody can keep out of, as the laser artillery of Krastorio 2 (2.1.5), closes no target.
do
  local s,_,books=pair()
  prototypes.entity['kr-laser-artillery-turret']={attack_parameters={range=224}}
  books[2].defenses={gun(620,point(-120,300))}
  books[2].defenses[1].name,books[2].defenses[1].reach='kr-laser-artillery-turret',224
  books[1].defenses[3]=books[2].defenses[1]
  assert(weigh(s)[1].card.id==510,'artillery over the whole country kept the target back')
  assert(targets.candidates(s,1,TICK,40)[1].seen_turrets==0 and targets.outpost(books[1],get(books[1].cards,510),TICK),'it counts on the way there')
end
-- A turret beside an outpost that is no weapon, as the loot collector of Angel's Exploration (1.1.0),
-- does not end it; a gun does.
do
  local s,_,books=pair()
  weigh(s)
  local far=get(books[1].cards,510)
  require('compat.defences').shots().kinds['angels-gathering-turret']='none'
  prototypes.entity['angels-gathering-turret']={attack_parameters={range=60}}
  books[1].defenses={gun(620,point(-90,200))}
  assert(not targets.outpost(books[1],far,TICK),'an outpost has a gun beside it')
  books[1].defenses[1].name,books[1].defenses[1].reach='angels-gathering-turret',0
  assert(targets.outpost(books[1],far,TICK),'a loot collector guards an outpost')
end
-- A possible decoy.
do
  local s,_,books=pair()
  books[2].lures={{position=point(-120,200),seen=19000}}
  assert(next((targets.lured(books[2],TICK))),'the scene has no decoy')
  weigh(s)
  assert(not get(books[1].cards,510),'the base took in a decoy')
end
-- What the base saw later itself stands.
do
  local s,_,books=pair()
  local own=card(510,point(-120,200),19500)
  own.guns=4
  books[1].cards[2]=own
  assert(not intel.ask(s,1,320,TICK),'a base says it learned what it knew')
  assert(get(books[1].cards,510)==own and #books[2].cards[1].trail==1,'an older report replaced its own sighting')
end

-- Of two reports of one building the newer one comes, whoever is nearer.
for _,newer in ipairs{2,3} do
  local s,_,books=pair{point(0),point(0,200),point(0,-210)}
  books[2].cards={card(510,point(-120),newer==2 and 19100 or 19000)}
  books[3].cards={card(510,point(-120),newer==3 and 19100 or 19000)}
  weigh(s)
  assert(get(books[1].cards,510).seen==19100,'the older report came')
end

-- The gap a report is tied to comes along, but none at a trap.
do
  local s,_,books=pair()
  books[2].weak_points={{id='-120,180',position=point(-120,180),span=30,seen=19000}}
  books[2].cards[1].weak_point={id='-120,180',position=point(-120,180),seen=19000}
  weigh(s)
  assert(#books[1].weak_points==1 and books[1].weak_points[1]~=books[2].weak_points[1],'the gap did not come along')
  -- One the base knows better is not filed, but its target comes all the same.
  books[1].weak_points[1].seen=19500
  books[1].cards={}
  for i=1,12 do books[1].cards[i]=card(700+i,point(100,i),19000,5) end
  weigh(s)
  assert(get(books[1].cards,510) and books[1].weak_points[1].seen==19500,'a gap the base knew kept the target back')
  books[1].cards,books[1].weak_points={card(500,point(100),nil,3)},{}
  books[1].traps={{position=point(-120,180),seen=19000,lost=40}}
  weigh(s)
  assert(get(books[1].cards,510) and #books[1].weak_points==0,'a trap became a gap again')
end

-- A full book lets one of its own go for an open target, and keeps its bound.
do
  local s,_,books=pair()
  for i=1,12 do books[1].cards[i]=card(700+i,point(100,i),19000,5) end
  books[2].cards={card(511,point(-120,190),nil,2),card(510,point(-120,200)),card(512,point(-120,210))}
  assert(weigh(s)[1].card.id==511 and #books[1].cards==12,'a full book did not keep the best open target')
  -- What came at one question does not push itself out, so the next one brings nothing.
  for _,c in ipairs(books[2].cards) do assert(get(books[1].cards,c.id),'an open target pushed out another') end
  assert(not intel.ask(s,1,320,TICK),'a full book hears the same at every question')
  -- Nor does one that comes with a gap.
  books[1].cards={}
  for i=1,12 do books[1].cards[i]=card(700+i,point(100,i),19000,5) end
  books[2].weak_points={{id='-120,170',position=point(-120,170),span=30,seen=19000}}
  for _,c in ipairs(books[2].cards) do c.weak_point={id='-120,170',position=point(-120,170),seen=19000} end
  weigh(s)
  assert(#books[1].weak_points==1)
  for _,c in ipairs(books[2].cards) do assert(get(books[1].cards,c.id),'a target with a gap pushed out another') end
end

-- What it was told fills at most half a book, however often it asks: it does not forget what its
-- own scouts saw. What is there stays, and what comes next waits until some of it is gone.
do
  local s,_,books=pair()
  for i=1,12 do books[1].cards[i]=card(700+i,point(100,i),19000,5) end
  for i=1,9 do books[2].cards[i]=card(800+i,point(-120,170+4*i),19000,1) end
  local function count()
    local own,told=0,{}
    for _,c in ipairs(books[1].cards) do if c.hops==0 then own=own+1 else told[#told+1]=c.id end end
    table.sort(told)
    return own,table.concat(told,' ')
  end
  assert(intel.ask(s,1,320,TICK))
  local own,first=count()
  assert(own==6 and first=='801 802 803 804 805 806','a full book holds '..own..' of its own and '..first)
  -- Better ones that the neighbour finds later push out neither the told ones nor its own.
  for i=1,3 do table.insert(books[2].cards,card(900+i,point(-100,100),19500,4)) end
  for _=1,2 do
    assert(not intel.ask(s,1,320,TICK),'a base with half a book of told targets took in more')
    local still,now=count()
    assert(still==6 and now==first,'the told targets changed to '..now..' beside '..still..' of its own')
  end
  -- Two of them fell: the two best of what is left come beside those that stand.
  intel.forget_cards(books[1],{[801]=TICK,[802]=TICK})
  assert(intel.ask(s,1,320,TICK))
  own,first=count()
  assert(first=='803 804 805 806 901 902','the free places took '..first)
  assert(own==6,'its own cards became '..own)
end
-- A newer sighting of a target it was told of takes no place of its own, whichever ranks higher.
for _,y in ipairs{190,210} do
  local s,_,books=pair()
  weigh(s)
  for i=1,4 do
    books[1].cards[#books[1].cards+1]=card(820+i,point(-200,-8*i))
    books[1].cards[#books[1].cards].hops=1
  end
  books[2].cards={card(510,point(-120,200),19500),card(511,point(-120,y),19500)}
  assert(intel.ask(s,1,320,TICK) and get(books[1].cards,510).seen==19500 and get(books[1].cards,511),
    'a newer sighting took the place of another target')
  -- With all places taken it does not ask at all.
  books[2].cards[1].seen=19800
  assert(not intel.ask(s,1,320,TICK) and get(books[1].cards,510).seen==19500,'a base without a free place asked')
end
-- Told ones too old to be a target hold no place.
do
  local s,_,books=pair()
  weigh(s)
  for i=1,6 do
    books[1].cards[#books[1].cards+1]=card(820+i,point(-200,-8*i),TICK-36001)
    books[1].cards[#books[1].cards].hops=1
  end
  books[2].cards={card(510,point(-120,200),19500)}
  assert(intel.ask(s,1,320,TICK) and get(books[1].cards,510),'targets it forgot long ago kept a base from asking')
end

-- The nearest 8 bases are asked, and the best 6 targets come.
do
  local places={point(0)}
  for i=1,10 do places[i+1]=point(-150+(i-1)%5*70,i<=5 and 200+i or 270+i) end
  local s,nests,books=pair(places)
  local links=bases.links(s,bases.get(s,1),320,TICK)
  assert(#links==10,'the scene has '..#links..' neighbours')
  for i=2,11 do books[i].cards={} end
  for i,link in ipairs(links) do
    local theirs=bases.get(s,link.base).book
    theirs.cards={card(800+i,point(-200,-20*i),19000,1)}
    local asked=intel.ask(s,1,320,TICK)
    assert(asked==(i<=8),'neighbour '..i..(asked and ' was asked' or ' was not asked'))
    theirs.cards,books[1].cards={},{card(500,point(100),nil,3)}
  end
  s,nests,books=pair()
  for i=1,20 do books[2].cards[i]=card(800+i,point(-200,-8*i),19000,i<=8 and 1 or 4) end
  weigh(s)
  local best,others=0,0
  for _,c in ipairs(books[2].cards) do
    if #c.trail==2 then if c.purpose_rank==4 then best=best+1 else others=others+1 end end
  end
  assert(best==6 and others==0,'not the best six came: '..best..' and '..others)
end

-- A gun that shells the nests of a base (0.40). One base at a time goes for it, and one that only heard of it as
-- long as the base it shells has no wave.
local function shelled(places,difficulty)
  local s,nests,books=world(places or {point(0),point(0,200),point(0,400)},difficulty)
  storage.fed_waves={records={},groups={},cursor=0,registrations={},marked={},released={}}
  local function artillery(id,x,y)
    return {type='artillery-turret',name='artillery-turret',unit_number=id,valid=true,active=true,destructible=true,
      position=point(x,y),health=2000,max_health=2000,force=game.forces.player,surface=nests[1].surface}
  end
  local gun_entity=artillery(900,200,200)
  local function shell(i,tick,by)
    intel.shelled(s,{entity=nests[i],cause=by or gun_entity,final_damage_amount=5,tick=tick or 19000})
  end
  local function first(i) return targets.weigh(s,{id=90+i,base=i,slots=40},TICK)[1] end
  local function goes(i,id,target,phase)
    storage.fed_waves.records[id]={id=id,base=i,phase=phase or 'dispatched',target=target}
  end
  return s,books,shell,first,goes,artillery
end
do
  local s,books,shell,first,goes,artillery=shelled()
  local id=900
  shell(1)
  shell(2,18000)
  books[1].defenses={gun(620,point(180,200))}
  local own=first(1)
  assert(own and own.card.id==id and own.card.hops==0,'the shelled base does not go for the gun')
  assert(first(2).card.id==id,'a base without a rival does not go for the gun')
  -- A third base hears of it, with the guns around it, and keeps its own books in order.
  local told=first(3)
  assert(told and told.card.id==id and told.card.hops==1 and told.card.shelled,'the neighbour did not hear of the gun')
  assert(told.card~=own.card and told.card~=books[2].cards[1] and s.bases[3].shelled~=s.bases[2].shelled,'two books share a report')
  assert(s.bases[3].shelled.id==id and s.bases[3].shelled.tick==18000,'its date changed on the way')
  -- The second base sends a wave to it: the gun is nobody else's target until that is over.
  goes(2,7,{kind='sector',card=books[2].cards[1]})
  assert(not first(1) and not first(3) and first(2).card.id==id,'two bases go for one gun')
  assert(not targets.known(s,1,TICK) and targets.known(s,2,TICK),'the gun counts as known to a base that may not go for it')
  goes(2,7,{kind='sector',card=books[2].cards[1]},'home')
  assert(first(1).card.id==id and first(3).card.id==id,'a wave on its way home holds the gun')
  -- A wave of the shelled base at something else: that base may go, the one that only heard may not.
  goes(2,7,{kind='trail'})
  assert(first(1).card.id==id and not first(3),'the neighbour goes though the shelled base has a wave')
  -- Also once the nest that it hit is dead.
  local hit=s.index[books[3].cards[1].origin]
  s.index[books[3].cards[1].origin]=nil
  assert(not first(3),'the neighbour goes though the base that lost the nest has a wave')
  s.index[books[3].cards[1].origin],s.bases[3].links=hit,nil
  goes(1,7,{kind='trail'})
  assert(first(3).card.id==id,'a wave of a base the report does not come from holds it back')
  -- Its sector has another card: that stands for it then.
  goes(1,7,{kind='sector',card=books[1].cards[1]})
  books[2].cards[2]=card(500,point(202,202),nil,1)
  assert(first(2).card.id==500,'the gun hides the building beside it')
  storage.fed_waves.records={}
  -- What a base heard is gone does not come back by hearsay, and does not count as a told target.
  intel.forget_cards(books[3],{[id]=TICK})
  assert(not intel.hear_shelling(s,3,320,TICK) and not first(3) and #books[3].cards==0,'a gun it saw gone came back')
  books[3].vanished=nil
  first(3)
  for i=1,5 do books[3].cards[1+i]=card(820+i,point(-200,-8*i)) books[3].cards[1+i].hops=1 end
  books[2].cards[3]=card(510,point(-120,200))
  assert(intel.ask(s,3,320,TICK),'the gun it heard of takes the place of a told target')
  -- A gun that shells it itself takes the place of the one it heard of.
  local other=artillery(901,-300,400)
  shell(3,18500,other)
  assert(s.bases[3].shelled.id==other.unit_number and not get(books[3].cards,id) and get(books[3].cards,other.unit_number).hops==0,
    'a base holds on to a gun it heard of while another shells it')
  -- The gun of its own stays, whatever the neighbours have.
  shell(3,19950)
  assert(s.bases[3].shelled.id==other.unit_number and not intel.hear_shelling(s,3,320,TICK),'a base took in a second gun')
end
-- As far as a messenger goes, and from a base that is shelled itself only.
for _,case in ipairs{{'medium',90,false},{'hard',140,true},{'hard',150,false},{'nightmare',310,true}} do
  local _,books,shell,first=shelled({point(0),point(0,case[2])},case[1])
  shell(1)
  assert((first(2)~=nil)==case[3],case[1]..' at '..case[2]..' tiles')
  assert(#books[2].cards==(case[3] and 1 or 0))
end
do
  local _,books,shell,first=shelled({point(0),point(0,300),point(0,600)})
  shell(1)
  first(2)
  assert(#books[2].cards==1 and not first(3) and #books[3].cards==0,'what a base heard goes on to the next')
end
print('PASS one base at a time goes for a gun that shells nests, and neighbours hear of it')

-- The turrets on the way (0.40). From a real game: a base sent 52 animals straight at a drill with "0 seen turrets,
-- chance high" while its neighbour, 100 tiles away, knew three guns there. A base asks also when it takes the way for open.
do
  local function scene(difficulty)
    local s,_,books=world({point(0),point(0,100)},difficulty)
    storage.fed_waves={records={},groups={},cursor=0,registrations={},marked={},released={}}
    books[1].cards={card(500,point(200),nil,3)}
    return s,books
  end
  local function first(s) return targets.weigh(s,{id=1,base=1,slots=40},TICK)[1] end
  local s,books=scene()
  -- 24 tiles from the reach of a gun to the way are near enough, as a way round could meet it.
  books[2].defenses={gun(620,point(190)),gun(621,point(100,41)),gun(622,point(100,43)),gun(623,point(300))}
  assert(first(s).seen_turrets==1 and first(s).score==1,'the base does not count the gun its neighbour knows at the target')
  assert(get(books[1].defenses,620)==books[2].defenses[1] and get(books[1].defenses,620).seen==19000,'a book has a copy of a sighting, or its date changed')
  assert(get(books[1].defenses,621) and #books[1].defenses==2,'the base heard of '..#books[1].defenses..' guns')
  -- What it knows to be gone since stays so, and a newer sighting of the neighbour counts.
  local function seen_again(tick)
    books[2].defenses[1]=gun(620,point(190))
    books[2].defenses[1].seen=tick
  end
  for _,id in ipairs{620,621} do intel.mark_gone(books[1],id,'destroyed',19050) end
  seen_again(19040)
  assert(not intel.ask_guns(s,1,{{point(0),point(200)}},320,TICK) and first(s).seen_turrets==0,'a turret it saw fall stands again')
  seen_again(19100)
  assert(first(s).seen_turrets==1,'a turret its neighbour saw later does not count')
  assert(not intel.ask_guns(s,1,{{point(0),point(200)}},320,TICK),'what it knows is news at every question')
  -- Gone by the neighbour's own book, or a gun nobody can keep out of: nothing to tell.
  for what,change in pairs{fallen=function(d) d.destroyed=19000 end,missing=function(d) d.unconfirmed=19000 end,
      artillery=function(d) d.name,d.reach='kr-laser-artillery-turret',224 end} do
    s,books=scene()
    prototypes.entity['kr-laser-artillery-turret']={attack_parameters={range=224}}
    books[2].defenses={gun(620,point(190))}
    change(books[2].defenses[1])
    assert(first(s).seen_turrets==0 and #books[1].defenses==0,'it was told of one that is '..what)
  end
  s,books=scene()
  books[2].defenses={gun(620,point(190))}
  assert(not intel.ask_guns(s,1,{{point(0),point(200)}},320,55001) and #books[1].defenses==0,'it was told of one seen 36,001 ticks ago')
  assert(intel.ask_guns(s,1,{{point(0),point(200)}},320,55000),'it was not told of one seen 36,000 ticks ago')
  -- How far such guns were felt to fire comes along, and decides which are near.
  s,books=scene()
  books[2].defenses={gun(620,point(100,45))}
  books[2].reaches={['gun-turret']={factor=1.25,tick=7}}
  first(s)
  assert(books[1].reaches['gun-turret'].factor==1.25 and books[1].defenses[1].reach==18,'the reach told')
  -- The nearest 64 come first, the others with the next question.
  s,books=scene()
  books[1].cards[1].position=point(300)
  for i=1,70 do books[2].defenses[i]=gun(700+i,point(290-2*i)) end
  local walk={point(0),point(300)}
  assert(intel.ask_guns(s,1,{walk,walk},320,TICK) and #books[1].defenses==64 and not get(books[1].defenses,701),'the guns told at once')
  first(s)
  assert(#books[1].defenses==70,'the others never come: '..#books[1].defenses)
  -- Where the base goes round a line, the guns on the way round count.
  s,books=scene()
  for i=1,5 do books[1].defenses[i]=gun(600+i,point(100,-60+20*i)) end
  local round=targets.candidates(s,1,TICK,40)[1].way
  assert(round and math.abs(round[2].y)>60,'the scene has no way round')
  books[2].defenses={gun(620,point(round[2].x,round[2].y))}
  first(s)
  assert(get(books[1].defenses,620),'a gun on the way round was not told')
  -- Of two neighbours the later sighting counts.
  s,_,books=world{point(0),point(0,100),point(0,-100)}
  storage.fed_waves={records={},groups={},cursor=0,registrations={},marked={},released={}}
  books[1].cards={card(500,point(200),nil,3)}
  books[2].defenses,books[3].defenses={gun(620,point(190))},{gun(620,point(190))}
  books[3].defenses[1].seen=19900
  assert(first(s).seen_turrets==1 and books[1].defenses[1].seen==19900 and #books[1].defenses==1,'the older sighting counts')
  -- One of them saw it fall, whoever is asked first; one that was seen since stands.
  for gone=2,3 do
    for _,mark in ipairs{'destroyed','unconfirmed'} do
      for _,seen in ipairs{19100,19600} do
        books[1].defenses,books[2].defenses,books[3].defenses={},{gun(620,point(190))},{gun(620,point(190))}
        books[gone].defenses[1][mark],books[5-gone].defenses[1].seen=19500,seen
        assert(first(s).seen_turrets==(seen>19500 and 1 or 0),'a gun '..mark..' by neighbour '..gone..' and seen at '..seen)
      end
    end
  end
  -- A target that comes up in the list once the first is known to be guarded is asked for as well.
  s,books=scene()
  for i=1,4 do books[1].cards[i]=card(500+i,point(200,-120+60*i),nil,3) end
  books[1].cards[5]=card(510,point(-250),nil,1)
  for i=1,4 do books[2].defenses[i]=gun(620+i,point(195,-120+60*i)) end
  books[2].defenses[5]=gun(630,point(-240))
  local list=targets.weigh(s,{id=1,base=1,slots=40},TICK)
  for _,t in ipairs(list) do assert(t.seen_turrets>0,'card '..t.card.id..' passes for open') end
  -- Also on the way to a target it was told of, but at the next question: three lists of targets are the most in one step.
  s,_,books=world{point(0),point(0,100),point(0,-100)}
  storage.fed_waves={records={},groups={},cursor=0,registrations={},marked={},released={}}
  books[1].cards,books[1].defenses={card(500,point(200),nil,3)},{gun(601,point(190))}
  books[2].cards={card(510,point(-300))}
  books[3].defenses={gun(630,point(-150)),gun(631,point(190,5))}
  local candidates,lists=targets.candidates,0
  targets.candidates=function(...) lists=lists+1 return candidates(...) end
  first(s)
  assert(lists==3 and get(books[1].defenses,631) and get(books[1].cards,510) and not get(books[1].defenses,630),'one choice works out '..lists..' lists')
  first(s)
  targets.candidates=candidates
  assert(get(books[1].defenses,630),'the gun on the way to a told target was not told')
  -- A newer date alone is filed without a new list; a gun that fell silent, or fires again, is news.
  s,books=scene()
  books[1].defenses,books[2].defenses={gun(620,point(190))},{gun(620,point(190))}
  for i,case in ipairs{{nil,false},{19002,true},{19003,false},{nil,true}} do
    books[2].defenses={gun(620,point(190))}
    books[2].defenses[1].seen,books[2].defenses[1].silent=19000+i,case[1]
    assert(intel.ask_guns(s,1,{{point(0),point(200)}},320,TICK)==case[2],'the answer to sighting '..i)
    assert(books[1].defenses[1].seen==19000+i and books[1].defenses[1].silent==case[1] and #books[1].defenses==1,'sighting '..i..' was not filed')
  end
  -- What it does not know comes before what is only newer.
  s,books=scene()
  for i=1,64 do books[1].defenses[i],books[2].defenses[i]=gun(700+i,point(2*i)),gun(700+i,point(2*i)) books[2].defenses[i].seen=19001 end
  books[2].defenses[65]=gun(790,point(190))
  assert(intel.ask_guns(s,1,{{point(0),point(200)}},320,TICK) and get(books[1].defenses,790),'newer dates kept a gun back')
  -- Newer dates from the nearest neighbour do not end the question either.
  s,_,books=world{point(0),point(0,100),point(0,-110)}
  for i=1,64 do books[1].defenses[i],books[2].defenses[i]=gun(700+i,point(2*i)),gun(700+i,point(2*i)) books[2].defenses[i].seen=19001 end
  books[3].defenses={gun(790,point(190))}
  assert(intel.ask_guns(s,1,{{point(0),point(200)}},320,TICK) and get(books[1].defenses,790),'the second neighbour was not asked')
  -- Bases on Medium have no messengers and tell nothing.
  s,books=scene('medium')
  books[2].defenses={gun(620,point(190))}
  assert(first(s).seen_turrets==0,'a base on Medium asked')
end
print('PASS neighbours tell the turrets on the ways to the targets of a base')

-- A large factory: the neighbours know more guns than a book holds. The base forgets none on its ways for those it is
-- told of, and the questions end: a choice works its list out once again.
do
  local function around(guns_of,cards)
    local places={point(0)}
    for i=1,8 do places[i+1]=point(-150+i%4*60,-140-50*math.floor(i/4)) end
    local s,_,books=world(places)
    storage.fed_waves={records={},groups={},cursor=0,registrations={},marked={},released={}}
    books[1].cards=cards or {card(500,point(300),nil,3)}
    for i=1,9 do books[i].defenses=guns_of(i) end
    local work,lists=targets.candidates,0
    local function choose()
      targets.candidates=function(...) lists=lists+1 return work(...) end
      lists=0
      targets.weigh(s,{id=1,base=1,slots=40},TICK)
      targets.candidates=work
      return lists
    end
    return books[1],choose
  end
  local function block(first,count,x,y)
    local list={}
    for i=0,count-1 do list[i+1]=gun(first+i,point(x+i%16*8,y+math.floor(i/16)*2)) end
    return list
  end
  local function own(book,count)
    local n=0
    for i=1000,999+count do if get(book.defenses,i) then n=n+1 end end
    return n
  end
  local book,choose=around(function(i) return block(1000*i,256,100,-16) end)
  for _=1,3 do assert(choose()==1 and own(book,256)==256 and #book.defenses==256,'a full book lost guns of its own for told ones') end
  -- With some room left it takes in as many as it has room for, and no more.
  book,choose=around(function(i) return block(1000*i,i==1 and 226 or 256,100,-16) end)
  assert(choose()==2 and own(book,226)==226 and #book.defenses==256,'the room of the book was not used')
  assert(choose()==1 and own(book,226)==226,'the question does not end')
  -- Guns far from its ways, and fallen ones, make room.
  book,choose=around(function(i) return block(1000*i,i==1 and 256 or 20,100,i==1 and 400 or -16) end)
  assert(choose()==2 and get(book.defenses,2000) and #book.defenses==256,'a book full of guns elsewhere hears nothing')
  for _=1,3 do choose() end
  assert(choose()==1 and get(book.defenses,9019),'the guns on the way are asked for again and again')
  book,choose=around(function(i)
    local list=block(1000*i,i==1 and 256 or 1,100,i==1 and -16 or 40)
    if i==1 then list[7].destroyed=19000 end
    return list
  end)
  assert(choose()==2 and own(book,256)==255 and #book.defenses==256 and not get(book.defenses,1006),'a fallen gun kept its place')
  -- A full book still hears that a gun it knows fell silent.
  book,choose=around(function(i) return block(1000*i,256,100,-16) end)
  local theirs=storage.fed_combat.bases[bases.links(storage.fed_combat,storage.fed_combat.bases[1],320,TICK)[1].base].book
  local dark=gun(1240,point(100,14))
  dark.seen,dark.silent=19500,19500
  table.insert(theirs.defenses,dark)
  assert(intel.ask_guns(storage.fed_combat,1,{{point(0),point(300)}},320,TICK) and get(book.defenses,1240).silent==19500,'a full book did not hear of a gun that fell silent')
  -- The guns beside a way round stay as well, where no straight way leads by.
  book=around(function(i) return i==1 and block(1000,200,100,400) or block(1000*i,60,-300+i%2*40,-100) end)
  local round,last={{point(0),point(-300,-100),point(-300)}}
  for _=1,12 do last=intel.ask_guns(storage.fed_combat,1,round,320,TICK) end
  assert(not last and #book.defenses==256 and own(book,200)==0,'the guns beside a way round come and go')
  -- Also when others came in since that stand elsewhere.
  for _=1,2 do table.remove(book.defenses) end
  for i=1,2 do table.insert(book.defenses,1,gun(1000+i,point(100,400))) end
  local kept=book.defenses[256].id
  assert(intel.ask_guns(storage.fed_combat,1,round,320,TICK) and get(book.defenses,kept) and own(book,200)==0,'a gun elsewhere pushed one out')
end
print('PASS told turrets push out none of the base, and the questions about them end')

-- In turns (targets.inquire) each works out one list, and the last one is that of a wave that weighs at once. Where the
-- neighbour knows a gun on the way as well as an open target both questions bring news, in a turn each.
for want,guns in pairs{[2]={},[3]={gun(630,point(50,5))}} do
  local s,_,books=pair()
  books[2].defenses=guns
  local at_once=weigh(s)
  s,_,books=pair()
  books[2].defenses=guns
  local lists,candidates=0,targets.candidates
  targets.candidates=function(...) lists=lists+1 return candidates(...) end
  local view,turns={base=1,slots=40},0
  repeat
    turns=turns+1
    lists=0
    targets.inquire(s,view,TICK+60*turns)
    local done=not view.asks
    assert(lists==1,'a turn works out '..lists..' lists')
    assert(done or turns<4)
  until done
  targets.candidates=candidates
  assert(turns==want and #view.weighed.list==#at_once and view.weighed.list[1].card.id==510 and at_once[1].card.id==510,'after '..turns..' turns another choice')
  assert(get(books[1].cards,510) and (not guns[1] or get(books[1].defenses,630)) and not view.asks)
end
print('PASS what a wave weighs at once a large factory weighs in turns')

-- A card that goes from base to base (targets.takes) names on each copy the nest that saw it and the one that was told, not
-- all those before, and leaves the card of who told it as it was. A base that knows that the building is gone is told nothing.
do
  local places={}
  for i=1,12 do places[i]=point(70*i) end
  local s,nests,books=world(places)
  books[1].cards={card(500,point(-100),nil,3)}
  books[12].vanished={{id=500,seen=19000}}
  local first=nests[1].unit_number
  books[1].cards[1].trail={first}
  local told,tell=0,intel.tell
  intel.tell=function(...) told=told+1 return tell(...) end
  for i=2,12 do
    assert(targets.takes(s,i,i-1,books[i-1].cards[1],TICK)==(i<12),'base '..i)
  end
  for i=2,11 do
    local own=books[i].cards[1]
    assert(own.hops==i-1 and own.trail[1]==first and own.trail[2]==nests[i].unit_number and not own.trail[3],'base '..i..' names '..#own.trail..' nests')
  end
  assert(#books[1].cards[1].trail==1 and told==10 and #books[12].cards==0)
  intel.tell=tell
end
print('PASS a card that is passed on stays small')

print('PASS a base under fire on every way asks its neighbours for an open target')
