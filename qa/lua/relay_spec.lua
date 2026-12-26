-- Messengers between bases: they bring the turrets around the building they report
-- (INTEL-2), are not sent to a base again that one could not reach (INTEL-4), and ask the
-- neighbours' books before their nests (CROSS-4).
package.path='mod/?.lua;'..package.path
local fixture=dofile('qa/lua/front_fixture.lua')
local intel=require('field.intelligence')
local bases=require('field.bases')
local targets=require('campaign.wave_targets')
local compat=require('compat.rules')
local rules={reserve=true,relay_radius=320,alternate_route=false,difficulty='nightmare',experience=false}

local function point(x,y) return {x=x,y=y or 0} end
local function world(places)
  local f=fixture()
  local s={nests={},index={}}
  local nests={}
  for i,p in ipairs(places) do
    local n=f.entity('unit-spawner','biter-spawner',p.x,p.y,f.enemy)
    nests[i]=n
    s.nests[i]={id=n.unit_number,nest=n}
    s.index[n.unit_number]=i
  end
  bases.migrate(s)
  storage.fed_combat=s
  return f,s,nests
end
local function card(id,p,seen)
  return {id=id,name='lab',kind='lab',position=p,seen=seen,delivered=seen,risk=1,guns=8,purpose_rank=3,hops=0,trail={0}}
end
local function gun(id,p,seen) return {id=id,name='gun-turret',type='ammo-turret',position=p,reach=18,seen=seen} end
local function relay(s,n,tick,memo)
  for _,v in ipairs(intel.propose(s,n,tick,rules,memo)) do if v.kind=='relay' then return v end end
end
-- The messenger leaves; returns its trip.
local function leave(f,s,v,tick)
  local u=f.entity('unit','small-biter',v.nest.position.x,v.nest.position.y,f.enemy)
  local op={id=1,nest=v.nest,base=bases.of(s,v.nest).id,spec=v,origin=v.nest.position,started=tick,cost=1,scout=u,group={valid=true},destination=v.position,deadline=tick+10000}
  local start=intel.begin(s,op,tick)
  if start then op.destination=start.position end
  return op
end
local function arrive(s,op,p,tick)
  op.scout.position,op.destination=p,p
  return intel.step(s,op,op.scout,tick,true,rules)
end

-- It hands over its report there and ends its trip at home.
local function deliver(s,op,p,tick)
  local result=arrive(s,op,p,tick)
  assert(result.position and op.field_notes.delivered,'the report did not arrive')
  return arrive(s,op,op.nest.position,tick)
end

-- The receiver counts the turrets around the building as the finder does.
do
  local f,s,nests=world{point(0),point(200)}
  local book,there=bases.book(s,nests[1]),bases.book(s,nests[2])
  book.cards={card(500,point(100,300),1000)}
  for i=1,8 do book.defenses[i]=gun(600+i,point(90+2*i,290),1000) end
  book.defenses[9]=gun(620,point(100,360),1000)
  book.defenses[10]=gun(621,point(100,285),1000)
  book.defenses[10].destroyed=1000
  there.weak_points={{id='100,280',position=point(100,280),span=30,seen=900}}
  local op=leave(f,s,relay(s,nests[1],1100),1100)
  assert(#there.defenses==0)
  assert(deliver(s,op,point(200),1300).outcome=='success')
  local finder,receiver=targets.candidates(s,1,1300,20)[1],targets.candidates(s,2,1300,20)[1]
  assert(finder.seen_turrets==8 and receiver.seen_turrets==8,'the receiver knows '..receiver.seen_turrets..' of the turrets')
  assert(not targets.outpost(there,receiver.card,1300),'a guarded building became an outpost on its way')
  assert(#there.defenses==8,'a fallen turret or one far from the building was reported')
  assert(#there.weak_points==0,'a reported turret left the gap it covers open')
  local told=there.defenses[1]
  intel.mark_gone(there,told.id,'destroyed',1300)
  assert(there.defenses[1].destroyed==1300 and not told.destroyed,'what one base saw fall is gone for the other as well')
end

-- Of many turrets the 64 nearest the building go along.
do
  local f,s,nests=world{point(0),point(200)}
  local book,there=bases.book(s,nests[1]),bases.book(s,nests[2])
  book.cards={card(500,point(100,300),1000)}
  for i=1,80 do book.defenses[i]=gun(600+i,point(100,300-i*.5),1000) end
  local op=leave(f,s,relay(s,nests[1],1100),1100)
  arrive(s,op,point(200),1300)
  assert(#there.defenses==64)
  for _,d in ipairs(there.defenses) do assert(d.id<=664,'a farther turret took the place of a nearer one') end
end

-- A base that does not take a report in, because it knows the building gone or holds twelve
-- better ones, hears it once, also when another of its nests is the nearest now. A newer
-- sighting is a new report.
for _,why in ipairs{'gone','full'} do
  local f,s,nests=world{point(204),point(200),point(0)}
  assert(bases.of(s,nests[1])==bases.of(s,nests[2]),'the receivers are two bases')
  local book,there=bases.book(s,nests[3]),bases.book(s,nests[2])
  book.cards={card(500,point(100,300),1000)}
  if why=='gone' then there.vanished={{id=500,seen=1050}}
  else
    for i=1,12 do
      there.cards[i]=card(700+i,point(200,100+i),1000)
      there.cards[i].risk=0
    end
  end
  local function send(tick)
    local v=relay(s,nests[3],tick)
    assert(v and v.payload.id==500,why..': the report is not sent')
    assert(deliver(s,leave(f,s,v,tick),v.position,tick+100).outcome=='success')
  end
  send(1100)
  for _,known in ipairs(there.cards) do assert(known.id~=500,why..': the base took the report in') end
  assert(not relay(s,nests[3],1300),why..': the same report is sent again')
  nests[2].active=false
  assert(not relay(s,nests[3],1400),why..': the same report is sent to another nest of the base')
  nests[2].active=true
  if why=='full' then there.cards={} end
  intel.file_sightings(s,nests[3],{card(500,point(100,300),1500)},{},1500)
  send(1600)
  assert(#there.cards==1 and there.cards[1].seen==1500,why..': a new report was not taken in')
  assert(there.cards[1].trail~=book.cards[1].trail,'two books share the way of a report')
end

-- The rules of the turrets changed on the way: their old reaches are not reported.
do
  local f,s,nests=world{point(0),point(200)}
  local book,there=bases.book(s,nests[1]),bases.book(s,nests[2])
  book.cards={card(500,point(100,300),1000)}
  book.defenses={gun(601,point(100,290),1000)}
  local op=leave(f,s,relay(s,nests[1],1100),1100)
  s.missions={op}
  prototypes.entity.lab={}
  storage.fed_compatibility={signature='old'}
  compat.install({signature='new'},true)
  assert(deliver(s,op,point(200),1300).outcome=='success' and #there.cards==1 and #there.defenses==0,
    'a messenger brought reaches of the old rules')
end

-- A messenger that a line of turrets stops, which leaves no way round, comes home with what it saw. The next one goes to the
-- base farther off, and to the nearer one again once the report of the failure is old.
do
  local f,s,nests=world{point(0),point(96),point(-200)}
  local book,base=bases.book(s,nests[1])
  book.cards={card(500,point(0,-300),3000)}
  local turret=f.entity('ammo-turret','gun-turret',48,0,f.player)
  turret.prototype.attack_parameters={range=18}
  book.defenses={gun(turret.unit_number,point(48),2000)}
  for y=20,200,20 do
    book.defenses[#book.defenses+1]=gun(900+y,point(48,y),2000)
    book.defenses[#book.defenses+1]=gun(1200+y,point(48,-y),2000)
  end
  local first=relay(s,nests[1],3010)
  assert(first.receiver==nests[2],'the nearest base hears first')
  local op=leave(f,s,first,3010)
  local stop=op.field_notes.standoff
  assert(stop and stop.x<48,'the turret did not stop the messenger')
  local result=arrive(s,op,stop,3100)
  assert(result.position and not result.outcome and op.field_notes.stage=='home','the messenger did not turn home')
  local second=relay(s,nests[1],3110)
  assert(second and second.receiver==nests[3],'the messenger goes to the base again that it did not reach')
  assert(arrive(s,op,point(0),3200).outcome=='failure','a messenger that turned back succeeded')
  assert(book.defenses[1].seen==3100,'the turret that stopped it did not reach the book')
  assert(#bases.book(s,nests[2]).cards==0)
  book.cards[1].seen=12000
  assert(relay(s,nests[1],12799).receiver==nests[3] and relay(s,nests[1],12800).receiver==nests[2],
    'a base out of reach was given up for ever or too soon')
  assert(not base.unheard,'an old failure stays in the save')
end

-- One that the walk itself turned round, or that was lost, counts as well.
do
  local f,s,nests=world{point(0),point(96),point(-200)}
  local book,base=bases.book(s,nests[1])
  book.cards={card(500,point(0,-300),3000)}
  local op=leave(f,s,relay(s,nests[1],3010),3010)
  op.field_notes.stage='home'
  assert(not intel.step(s,op,op.scout,3115,false,rules))
  assert(relay(s,nests[1],3120).receiver==nests[3],'a messenger on its way home left no trace')
  base.unheard=nil
  op=leave(f,s,relay(s,nests[1],3130),3130)
  intel.record_loss(s,{base=base.id,spec=op.spec,origin=op.origin,scout={valid=false},group={valid=false}},3200)
  assert(relay(s,nests[1],3210).receiver==nests[3],'a lost messenger left no trace')
end

-- What a messenger was told of the guns on its way out counts only under the rules it left by: another weapon has another
-- reach.
for _,legacy in ipairs{false,true} do
  local f,s,nests=world{point(0),point(200)}
  local book,there=bases.book(s,nests[1]),bases.book(s,nests[2])
  book.cards,book.defenses={card(500,point(100,300),1000)},{gun(600,point(100,290),1000)}
  book.reaches={['gun-turret']={factor=1.25,tick=900}}
  local op=leave(f,s,relay(s,nests[1],1100),1100)
  op.legacy_profile=legacy or nil
  assert(deliver(s,op,point(200),1300).outcome=='success' and #there.cards==1)
  assert((there.reaches~=nil)==not legacy and (there.defenses[1]~=nil)==not legacy,'the guns told, rules changed: '..tostring(legacy))
end

-- A full book holds the report of a messenger that is tied to a gap.
do
  local f,s,nests=world{point(0),point(200)}
  local book,there=bases.book(s,nests[1]),bases.book(s,nests[2])
  book.weak_points={{id='100,280',position=point(100,280),span=30,seen=1000}}
  book.cards={card(500,point(100,300),1000)}
  book.cards[1].weak_point={id='100,280',position=point(100,280),seen=1000}
  for i=1,12 do
    there.cards[i]=card(700+i,point(200,100+i),1000)
    there.cards[i].risk=0
  end
  assert(deliver(s,leave(f,s,relay(s,nests[1],1100),1100),point(200),1300).outcome=='success')
  local held=false
  for _,c in ipairs(there.cards) do held=held or c.id==500 end
  assert(held and #there.cards==12,'a full book let the target behind a gap go')
end

-- The registry forgot the receiving nest on the way: the report is not delivered.
do
  local f,s,nests=world{point(0),point(200)}
  bases.book(s,nests[1]).cards={card(500,point(100,300),1000)}
  local op=leave(f,s,relay(s,nests[1],1100),1100)
  s.index[nests[2].unit_number]=nil
  arrive(s,op,point(200),1300)
  assert(not op.field_notes.delivered,'a nest nobody knows took a report in')
end

-- The links a game of 0.33 kept do not name their nests by number; they are worked out
-- anew, as they are when a nest was forgotten and came back to another base.
do
  local _,s,nests=world{point(0),point(96)}
  local base=bases.of(s,nests[1])
  bases.book(s,nests[1]).cards={card(500,point(0,-300),3000)}
  base.links={radius=rules.relay_radius,tick=3000,list={{base=2,from=nests[1],to=nests[2],d=96*96}}}
  bases.migrate(s)
  assert(relay(s,nests[1],3010).receiver==nests[2],'an old link stopped the messengers')
  local links=bases.links(s,base,rules.relay_radius,3020)
  s.nests[2].base=base.id
  assert(bases.links(s,base,rules.relay_radius,3030)~=links,'a link to a nest of another base is kept')
end

-- Reads of nests by one draft of four nests of one base with 60 neighbours that all know
-- its reports.
do
  local places={point(0),point(5),point(10),point(15)}
  for i=1,60 do places[#places+1]=point(100+(i-1)%8*70-300,100+math.floor((i-1)/8)*70-300) end
  local reads=0
  local function draft(reports)
    local _,s,nests=world(places)
    local base=bases.of(s,nests[1])
    for _,b in pairs(s.bases) do
      for i=1,reports do b.book.cards[i]=card(500+i,point(1000,i),1000) end
    end
    bases.links(s,base,rules.relay_radius,1000)
    assert(#base.links.list>20,'the scene has too few neighbours')
    for _,e in ipairs(s.nests) do
      local n=e.nest
      local fields={}
      for k,v in pairs(n) do fields[k]=v;n[k]=nil end
      setmetatable(n,{__index=function(_,k) reads=reads+1 return fields[k] end})
    end
    local memo=intel.draft_memo()
    local function ask()
      reads=0
      for i=1,4 do assert(not relay(s,nests[i],1100,memo),'a report every neighbour has was offered') end
      return reads
    end
    return ask(),#base.links.list
  end
  local one,links=draft(1)
  local many=draft(12)
  assert(many==one,'the reads grow with the reports: '..one..' for one, '..many..' for twelve')
  assert(many<=links*8+50,'a draft reads its neighbours again and again: '..many..' reads for '..links..' links')
end

print('PASS messengers bring the turrets, are not sent to a base out of reach again, and ask the books first')
