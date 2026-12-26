-- The enemy grows with the land the players build on (field.factory_size): the count of the chunks, the factor of each
-- difficulty and what follows from it, the nests near the factory, and nothing of it with the setting off.
package.path='mod/?.lua;'..package.path
local forces={{index=1,name='player',players={}},{index=2,name='enemy',players={},get_friend=function() return false end,get_cease_fire=function() return false end},{index=3,name='neutral',players={}},
  {index=4,name='ruins',players={}}}
prototypes={get_entity_filtered=function()
  local list={}
  for _,kind in ipairs{'transport-belt','electric-pole','assembling-machine','character'} do
    list[#list+1]={type=kind,name=kind,is_building=kind~='character'}
  end
  return list
end,entity={},mod_data={}}

-- A map of so many chunks in a row. built[x] is the list of the types of the player's entities in chunk x.
local built,asked
local gone
local function world(count,hole)
  gone=0
  built,asked,storage={},0,{}
  game={tick=0,forces=setmetatable({player=forces[1],enemy=forces[2],neutral=forces[3]},{__pairs=function() return ipairs(forces) end}),
    surfaces={nauvis={name='nauvis',
    get_chunks=function()
      local x=gone-1
      return setmetatable({valid=true},{__call=function() x=x+1 if x<count then return {x=x,y=0} end end})
    end,
    is_chunk_generated=function(c) return c.x~=hole end,
    count_entities_filtered=function(q)
      asked=asked+1
      assert(q.force[1]==forces[1] and not q.force[2],'other forces than the players were counted')
      local x=q.area[1][1]/32
      assert(x~=hole,'a chunk that is not generated was read')
      local wanted
      if q.type then wanted={} for _,kind in ipairs(q.type) do wanted[kind]=true end end
      local n=0
      for _,kind in ipairs(built[x] or {}) do if not wanted or wanted[kind] then n=n+1 end end
      return math.min(n,q.limit)
    end}}}
end
local factory=require('field.factory_size')
local budget=require('campaign.wave_budget')
local on,off={factory_growth=true,difficulty='nightmare'},{factory_growth=false,difficulty='nightmare'}
local function round(n) for _=1,n do factory.update(on) end end

-- The factor: 1 up to 30 chunks, then without an end. 25 at 2,500 chunks on Nightmare is the operator's number.
do
  storage={}
  local want={easy={1,1,1.8,2.7,3,3.6,5.1},medium={1,1,2.6,5.5,6.4,8.6,15.4},hard={1,1,3.8,10.4,13,19.4,43.4},nightmare={1,1,5.3,18.9,25,41.4,113.7}}
  for level,row in pairs(want) do
    for i,chunks in ipairs{0,30,300,1700,2500,5000,20000} do
      local f=factory.factor({factory_growth=true,difficulty=level},chunks)
      assert(math.abs(f-row[i])<.06,level..' at '..chunks..' chunks: '..f)
    end
    assert(factory.factor({factory_growth=true,difficulty=level},31)<1.03,level..': the first chunks above 30 make a step')
    assert(factory.factor({factory_growth=false,difficulty=level},20000)==1,level..': the setting off')
  end
end
print('PASS the factor of each difficulty has no upper end')

-- What follows from it, with the default settings of the map: income in 30 s without maturity, bank, animals, stock,
-- clutches, fronts, scouts at once, their credits, and the bases of one strike.
do
  local economy={}
  for _,option in ipairs(require('campaign.wave_settings')) do economy[option.key]=option.default end
  local function of(level,chunks,growth)
    storage={fed_factory={count=chunks,built={},cells={}}}
    local r=budget.rules{difficulty=level,economy=economy,factory_growth=growth~=false}
    return table.concat({r.income,r.credit_cap,r.active_limit,r.brood_stock,r.brood_clutches,r.front_limit,r.recon_limit,r.recon_income,r.joint_strikes},' ')
  end
  for _,row in ipairs{{'nightmare',30,'8 360 180 180 16 3 3 1 3'},{'nightmare',300,'42 1924 962 962 85 16 16 5 5'},{'nightmare',1700,'151 6803 3401 3401 302 56 56 18 18'},
      {'nightmare',5000,'331 14921 7460 7460 663 124 124 41 41'},{'nightmare',20000,'909 40936 20468 20468 1819 341 341 113 113'},
      {'hard',5000,'58 5248 3499 2799 233 38 38 19 19'},{'medium',5000,'17 1543 1543 823 68 8 17 8 1'},{'easy',5000,'7 646 646 344 28 3 3 3 1'}} do
    local got=of(row[1],row[2])
    assert(got==row[3],row[1]..' at '..row[2]..' chunks: '..got)
  end
  -- The value a player set is the base that is multiplied, and its maximum in the settings is no end.
  economy.active_limit=720
  assert(of('nightmare',5000):find('^331 14921 29842 29842 '),of('nightmare',5000))
  economy.active_limit=180
  assert(of('nightmare',20000,false)==of('nightmare',30),'the setting off leaves something of the growth')
  -- A rest is shorter, and a heavy attack heavier.
  local function rest(chunks)
    storage={fed_factory={count=chunks}}
    local r=budget.rules{difficulty='nightmare',economy=economy,factory_growth=true}
    return r.heavy_attack..' '..r.joint_rest..' '..tostring(r.large_factory)
  end
  -- So three hits start a rest at a small factory and not at a large one, and scouts have more to live on.
  local function hits(chunks,count)
    storage={fed_factory={count=chunks}}
    local r=budget.rules{difficulty='nightmare',economy=economy,factory_growth=true,dynamic_pauses=true}
    local bank=budget.new(0,r)
    for i=1,count do budget.pressure(bank,60*i,r,1) end
    bank.recon_credits=0
    budget.advance(bank,r,1800)
    return tostring(bank.peak_tick~=nil)..' '..bank.recon_credits
  end
  assert(hits(30,3)=='true 1' and hits(2500,3)=='false 25' and hits(2500,75)=='true 25',hits(30,3)..', '..hits(2500,3)..', '..hits(2500,75))
  assert(rest(30)=='3 3600 nil' and rest(2500)=='75 143 true',rest(30)..', '..rest(2500))
end
print('PASS income, bank, animals, fronts and scouts follow the factor')

-- Nothing that makes the enemy strong falls anywhere as the factory grows, whatever way of working it has, and a joint
-- strike has the three waves of a small factory at least.
do
  local economy={}
  for _,option in ipairs(require('campaign.wave_settings')) do economy[option.key]=option.default end
  for _,level in ipairs{'easy','medium','hard','nightmare'} do
    local before={}
    for chunks=1,20000 do
      storage={fed_factory={count=chunks}}
      local r=budget.rules{difficulty=level,economy=economy,factory_growth=true}
      for _,key in ipairs{'income','pollution_income','credit_cap','active_limit','brood_stock','brood_clutches','front_limit','recon_limit',
          'recon_cap','recon_income','scouts_most','joint_strikes','heavy_attack'} do
        assert(r[key]>=(before[key] or 0),level..' at '..chunks..' chunks: '..key..' falls to '..r[key])
        before[key]=r[key]
      end
      if level=='nightmare' then assert(r.joint_strikes>=3) end
    end
  end
end
print('PASS nothing falls as the factory grows')

-- The factory is a large one from twice as strong on, and stays one down to 1.8 times.
do
  world(0)
  local got={}
  for _,chunks in ipairs{77,78,77,68,67,77} do
    storage.fed_factory={count=chunks,built={},cells={},rounds=0,large=storage.fed_factory and storage.fed_factory.large}
    factory.update(on)
    got[#got+1]=tostring(budget.rules{difficulty='nightmare',economy={},factory_growth=true}.large_factory)
  end
  assert(table.concat(got,' ')=='nil true true true nil nil',table.concat(got,' '))
end
print('PASS a chunk more or less does not change the way of working back and forth')

-- The count: a chunk with any building counts one, a character is none; a chunk that is not generated is not read; 16
-- chunks in a slot; the sum follows what is built and razed.
do
  world(40,7)
  built[0],built[1],built[2],built[33]={'assembling-machine','transport-belt'},{'transport-belt'},{'character'},{'electric-pole'}
  round(1)
  assert(factory.chunks()==2 and asked==15+3,'the first slot: '..factory.chunks()..' chunks with '..asked..' questions')
  round(2)
  assert(factory.chunks()==3 and storage.fed_factory.rounds==1,'the first round: '..factory.chunks())
  built[0]={'assembling-machine'}
  round(1)
  assert(factory.chunks()==3,'one building less in a chunk that holds others')
  built[0],built[33]=nil,nil
  round(5)
  assert(factory.chunks()==1 and storage.fed_factory.cells['0,0']==1 and not storage.fed_factory.cells['4,0'],'what is razed stays in the count')
  factory.update(off)
  assert(storage.fed_factory==nil and factory.chunks()==0,'the setting off keeps the count')
end
print('PASS the chunks are counted a few at a time')

-- Chunks that a mod takes off the map leave the count with the next whole round, and those of a round that is under way stay.
do
  world(64)
  for x=0,63 do built[x]={'assembling-machine'} end
  round(5)
  assert(factory.chunks()==64)
  gone=24
  round(2)
  assert(factory.chunks()==64)
  round(6)
  assert(factory.chunks()==40 and not storage.fed_factory.cells['0,0'] and storage.fed_factory.cells['3,0']==8,'chunks that are gone count: '..factory.chunks())
end
print('PASS a chunk that is gone leaves the count')

-- A save without the count begins at factor 1 and climbs with each slot, never by more than its 16 chunks.
do
  world(320)
  for x=0,319 do built[x]={'assembling-machine'} end
  local last=1
  assert(factory.factor(on)==1)
  for slot=1,20 do
    round(1)
    assert(factory.chunks()==16*slot,'slot '..slot)
    local f=factory.factor(on)
    assert(f>=last,'the factor fell')
    last=f
  end
  assert(math.abs(last-factory.factor(on,320))<1e-9)
end
print('PASS a save without the count climbs from factor 1')

-- Near the factory is every place within 256 tiles of a building's chunk, and without a count every place. The open
-- chunks near it are told, for the nests there.
do
  world(64)
  assert(factory.near{x=1e6,y=0},'without a count a place is far')
  built[20]={'assembling-machine'}
  round(5)
  assert(factory.near{x=20*32-256,y=0} and factory.near{x=21*32+255,y=100} and not factory.near{x=48*32,y=0} and not factory.near{x=0,y=1000})
  local open=factory.update(on)
  assert(#open==8 and open[1].x==8 and open[8].x==15,'open land near the factory: '..#open)
end
print('PASS which places are near the factory')

-- A full registry keeps the nests near the factory. A nest far away takes only the place of one of its like.
do
  world(8)
  built[0]={'assembling-machine'}
  round(1)
  table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
  require('field.contact_map').is_nest=function(n) return n and n.valid end
  local registry=require('field.nest_registry')
  local s={nests={},index={}}
  local id=0
  local function nest(x) id=id+1 return {valid=true,active=true,unit_number=id,position={x=x,y=0},surface={index=1}} end
  local near,far={},{}
  for i=1,512 do
    local list=i%2==0 and near or far
    list[#list+1]=nest(i%2==0 and 0 or 5000+100*i)
    registry.remember(s,list[#list],0)
  end
  registry.remember(s,nest(0),1)
  assert(#s.nests==512 and not s.index[far[1].unit_number] and s.index[near[1].unit_number],'the first far nest gives its place to a near one')
  for _=2,256 do registry.remember(s,nest(0),1) end
  for _,n in ipairs(far) do assert(not s.index[n.unit_number],'a far nest stays while a near one waits') end
  local stranger=nest(9000)
  registry.remember(s,stranger,2)
  assert(not s.index[stranger.unit_number],'a far nest took the place of a near one')
  local neighbour=nest(0)
  registry.remember(s,neighbour,2)
  assert(s.index[neighbour.unit_number] and not s.index[near[1].unit_number],'near ones among each other: the first goes')
  -- With the growth there is room for more, and the array never shrinks.
  registry.grow(s,2)
  registry.remember(s,stranger,100)
  assert(#s.nests==513 and s.index[stranger.unit_number] and s.queues.far.oldest==stranger.unit_number)
  registry.grow(s,1)
  local last=nest(0)
  registry.remember(s,last,200)
  assert(#s.nests==513 and s.index[last.unit_number] and not s.index[stranger.unit_number])
  -- The factory leaves: the look at an entry moves it.
  storage.fed_factory.cells={}
  registry.place(s,s.nests[1])
  assert(s.nests[1].queue=='far' and s.queues.far.newest==s.nests[1].id)
  storage.fed_factory=nil
  registry.place(s,s.nests[1])
  assert(s.nests[1].queue=='fresh','with the setting off a nest stays behind the others')
end
print('PASS the nests near the factory come first')
