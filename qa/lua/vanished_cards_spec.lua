-- A card whose building a unit saw missing from its spot leaves the notebook. A
-- scout looks at the spot itself, as a wave does, and an older sighting that
-- comes in later does not bring the card back.
local intel=require("field.intelligence")
local bases=require("field.bases")
local notes=require("campaign.wave_notes")
local work=require("campaign.work_phases")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

local units
local enemy={index=2,get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
local surface={name="nauvis",index=1,is_chunk_generated=function() return true end,count_tiles_filtered=function() return 0 end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end,get_pollution=function() return 10 end,
  entity_prototype_collides=function() return false end}
-- A query stops at its limit, the first built first, as a crowded view does.
surface.find_entities_filtered=function(q)
  local kinds={}
  for _,k in ipairs(type(q.type)=="table" and q.type or {q.type}) do kinds[k]=true end
  local result={}
  for _,e in ipairs(units) do
    if q.limit and #result>=q.limit then break end
    local inside=q.area and e.position.x>=q.area[1][1] and e.position.x<=q.area[2][1]
      and e.position.y>=q.area[1][2] and e.position.y<=q.area[2][2] or not q.area and dist(e.position,q.position)<=q.radius^2
    if e.valid and (not q.type or kinds[e.type]) and inside then result[#result+1]=e end
  end
  return result
end
local n={name="biter-spawner",type="unit-spawner",unit_number=40,surface=surface,valid=true,active=true,
  force=enemy,position=point(0),prototype={vision_distance=36}}
local next_id=100
local function plant(x,y)
  next_id=next_id+1
  local e={type="assembling-machine",name="assembling-machine-1",surface=surface,force=player,unit_number=next_id,position=point(x,y),
    valid=true,active=true,destructible=true,health=300,max_health=300,prototype={is_building=true}}
  units[#units+1]=e
  return e
end
local function card_of(id,x,seen)
  return {id=id,kind="assembling-machine",name="assembling-machine-1",position=point(x),seen=seen,hops=0,trail={},origin=40,
    guns=0,risk=0,purpose_rank=2,health=300}
end
local s
local function scene()
  game={forces={enemy=enemy,player=player,neutral={}},tick=0}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  settings={global={['fed-difficulty']={value='medium'},['fed-experience']={value=false}}}
  storage={}
  units={}
  s={nests={{id=40,nest=n}},index={[40]=1}}
  bases.migrate(s)
  return bases.book(s,n)
end
local function has(book,id)
  for _,c in ipairs(book.cards) do if c.id==id then return c end end
end
-- A scout searches the card's spot at tick 100 from the given place and is back
-- with its report at the given tick.
local function search(card,at,build,change,kind)
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local op={id=1,nest=n,origin=n.position,started=0,cost=1,scout=u,destination=n.position,group={valid=true,members={u}},
    spec={source="intel",kind=kind or "search",nest=n,position=point(card.position.x),id="search:40:test",contact_id=card.id,seen=card.seen}}
  intel.begin(s,op,50)
  local rules={difficulty='medium',alternate_route=true,experience=false}
  u.position=point(at)
  if build then build() end
  op.field_notes.stop=point(at)
  intel.step(s,op,u,100,true,rules)
  equal(op.field_notes.stage,'home',"stage after the search")
  if change then change(op) end
  return op,function(tick)
    u.position=point(0)
    return intel.step(s,op,u,tick,true,rules)
  end
end
local function wave_with(cards)
  local u={type='unit',name='small-biter',surface=surface,force=enemy,unit_number=70,position=point(20),valid=true,active=true,
    prototype={vision_distance=30,speed=.2},health=15}
  local wave={base=bases.of(s,n).id,phase='home',group={position=u.position,members={u}},members={[70]=true}}
  notes.of(wave).cards=cards or {}
  return wave,u
end

-- A building that stands is not missing because the view is too full to show it.
do
  local book=scene()
  local goal
  local function crowd()
    for i=1,300 do plant(70+i%10,-10+i/30) end
    goal=plant(80,0)
  end
  crowd()
  local card=card_of(goal.unit_number,80,10)
  book.cards={card}
  local op,back=search(card,76)
  assert(not op.field_notes.missing,"A crowded scan made a standing building missing")
  back(200)
  units={}
  -- The same spot without it, in view but for the last tile of the scout's
  -- sight.
  book=scene()
  for _,row in ipairs{{41,true},{40.5,false}} do
    local x,missing=row[1],row[2]
    book=scene()
    card=card_of(7,80,10)
    book.cards={card}
    local trip,home=search(card,x)
    equal(trip.field_notes.missing and trip.field_notes.missing[7],missing and 100 or nil,"the card missing from "..x)
    home(200)
    equal(has(book,7)==nil,missing,"the card gone from the notebook")
  end
end
-- So does a probe after a lost wave.
do
  local book=scene()
  book.cards={card_of(7,80,10)}
  local trip,home=search(book.cards[1],60,nil,nil,'probe')
  equal(trip.field_notes.missing[7],100,"the card a probe found missing")
  home(200)
  assert(not has(book,7),"A probe kept the card of a building that is gone")
end
print("PASS a scout looks at the spot of its goal before it takes the building for gone")

-- What was seen before the spot was empty does not bring the card back, whoever
-- brings it; what was seen after it does.
do
  local function gone_by(who)
    local book=scene()
    local card=card_of(7,80,10)
    book.cards={card}
    if who=='scout' then
      local _,back=search(card,60)
      back(150)
    else
      local wave,u=wave_with()
      u.position=point(70)
      notes.observe(s,wave,100)
      wave.group.position=point(20)
      assert(notes.deliver(s,wave,150))
    end
    assert(not has(book,7),"The card stayed after a "..who.." saw its spot empty")
    return book
  end
  for _,who in ipairs{'scout','wave'} do
    for _,row in ipairs{{60,false},{100,false},{101,true}} do
      local book=gone_by(who)
      notes.deliver(s,wave_with{card_of(7,80,row[1])},200)
      equal(has(book,7)~=nil,row[2],"after a "..who..": a card seen at "..row[1])
    end
    local book=gone_by(who)
    local other=bases.of(s,n)
    intel.impact(s,n,{type='assembling-machine',name='assembling-machine-1',unit_number=7,position=point(80),health=5,force=player},140)
    assert(has(book,7) and other,"A hit after the spot was empty filed no card")
  end
  -- The same trip saw the building on its way, before it was gone.
  local book=scene()
  local card=card_of(7,80,10)
  book.cards={card}
  local _,back=search(card,60,nil,function(op) table.insert(op.field_notes.cards,card_of(7,80,70)) end)
  back(150)
  assert(not has(book,7),"The trip brought back the card it saw gone")
  -- One of a 0.33 save that was on its way home noted the one card by its id, and one of
  -- 0.20 knows no tick.
  for _,row in ipairs{{10,nil,false},{11,nil,true},{99,100,false},{101,100,true}} do
    local seen,noted=row[1],row[2]
    book=scene()
    book.cards={card_of(7,80,seen)}
    local _,old=search(card_of(7,80,10),60,nil,function(op)
      op.field_notes.missing,op.field_notes.missing_seen=7,noted
      s.missions={op}
      intel.migrate(s)
      intel.migrate(s)
      s.missions={}
    end)
    old(150)
    equal(has(book,7)~=nil,row[3],"a card seen at "..seen.." after a saved trip")
  end
end
-- Every full look of a trip tells of the known buildings that are gone, not only that at
-- its goal: a survey at its waypoint and on its way, and a trail. A building that stands
-- stays, though the scan was too full to show it.
do
  local rules={difficulty='medium',alternate_route=true,experience=false}
  local function survey(kind,at,arrived,tick)
    local book=scene()
    for i=1,300 do plant(70+i%10,-10+i/30) end
    local standing=plant(82,0)
    book.cards={card_of(7,80,10),card_of(standing.unit_number,82,10),card_of(8,300,10)}
    local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(0),
      valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
    local op={id=1,nest=n,origin=n.position,started=0,deadline=100000,cost=1,scout=u,destination=point(at),recruits={},
      group={valid=true,members={u},position=point(at)},
      spec={source="intel",kind=kind,nest=n,position=point(kind=='trail' and 0 or 60),id=kind..":40:test"}}
    u.commandable={parent_group=op.group}
    intel.begin(s,op,50)
    op.field_notes.cards={card_of(9,84,60)}
    u.position=point(at)
    intel.step(s,op,u,tick,arrived,rules)
    for _,card in ipairs(op.field_notes.cards) do assert(card.id~=9,"the "..kind.." carries a building home that is gone") end
    equal(op.field_notes.missing and op.field_notes.missing[7],tick,"the "..kind.." at "..at)
    assert(not op.field_notes.missing[standing.unit_number] and not op.field_notes.missing[8],"a building the "..kind.." did not see gone")
    equal(op.field_notes.bearer,60,"who carries the news of the "..kind)
    op.field_notes.stage='home'
    op.field_notes.cards={}
    u.position,op.destination=point(0),point(0)
    equal(intel.step(s,op,u,400,true,rules).outcome,'success',"the "..kind)
    assert(not has(book,7) and has(book,standing.unit_number) and has(book,8),"the book after the "..kind)
  end
  local pace
  for tick=100,159 do if work.phase(tick)==2 then pace=tick end end
  -- With nothing else in view the news still belongs to the scout that saw it.
  do
    local book=scene()
    book.cards={card_of(7,80,10)}
    local op=search(card_of(8,60,10),60,nil,nil,'scout')
    equal(op.field_notes.missing[7],100,"an empty place")
    local walk={field_notes={cards={},defenses={},visits={},stage='out'},nest=n,group={valid=true},spec={kind='scout',position=point(90)},origin=point(0)}
    local u=op.scout
    intel.step(s,walk,u,pace,false,rules)
    equal(walk.field_notes.missing[7],pace,"an empty place on the way")
    equal(walk.field_notes.bearer,60,"who carries it")
  end
  -- The base let go of the card while its search was out: an older sighting stays out.
  do
    local book=scene()
    local _,back=search(card_of(7,80,10),60)
    back(150)
    notes.deliver(s,wave_with{card_of(7,80,60)},200)
    assert(not has(book,7),"an older sighting came back after a search of a card the book had lost")
  end
  survey('scout',60,true,100)
  survey('scout',55,false,pace)
  survey('trail',60,false,pace)
end
print("PASS every full look of a trip tells of the buildings that are gone")
print("PASS an older sighting does not bring back a card seen gone")

-- The notebook remembers the 32 seen gone last, whatever the order they come in.
do
  local book=scene()
  for _,i in ipairs{5,3,4} do intel.forget_cards(book,{[i]=i}) end
  for i=40,6,-1 do intel.forget_cards(book,{[i]=i}) end
  intel.forget_cards(book,{[12]=3})
  intel.forget_cards(book,{[40]=41})
  equal(#book.vanished,32,"cards remembered as gone")
  notes.deliver(s,wave_with{card_of(9,80,9),card_of(8,80,8),card_of(12,80,12)},200)
  assert(has(book,8) and not has(book,9) and not has(book,12),"The notebook did not keep the newest")
end
print("PASS the notebook remembers the 32 cards seen gone last")
