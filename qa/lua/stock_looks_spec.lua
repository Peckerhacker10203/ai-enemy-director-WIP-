-- One update of the wave cycle sorts the stock by bases once, however many bases look for
-- their clutch in it, and sees who waits as it is at each look. Of the clutches that may go
-- alone one leaves in an update, as each works out its target and its way in that tick.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
f.enemy.get_evolution_factor=function() return .5 end
f.map.peaceful_mode=false
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
prototypes.mod_data={['fed-turret-priors']=f.priors,['fed-roles']={data={units={['small-biter']={role='biter',tier=1,slots=1,price=1,evolution=0}}}}}
local card,hole,host
package.loaded['field.breach']={open_near=function(_,id) return hole==id end}
package.loaded['campaign.wave_targets']={known=function() return card end,
  candidates=function() return {{goal=card.position}} end}
local bases=require('field.bases')
local brood=require('campaign.brood')
local units=require('campaign.brood_units')
local cycle=require('campaign.wave_cycle')
local s=require('field.engagements').state()

local lookups=0
local of=bases.of
bases.of=function(...) lookups=lookups+1 return of(...) end

local gone,started,called
local function start(wave)
  gone[#gone+1]=wave.base
  if started then started(wave) end
end
cycle.bind{stands=function() return false end,waiting=function() end,host=function(id) return host==id or nil end,start=start,call=function(wave) called=wave end,slots_of=function() return 20 end,
  register=function(group,id) return {base=id,group=group} end}

-- Bases of one nest each that all hold a ready clutch of so many units. Returns the rows of
-- the cycle, the base ids and the stock records of each base.
local function colony(count,size)
  s.nests,s.index,s.bases,s.base_cells,s.queues={},{},nil,nil,nil
  gone,started,called,card,hole,host={},nil,nil,nil,nil,nil
  storage.fed_brood={scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots={},spent=0,failed=0,lost=0}
  storage.fed_cycle={bases={},bought=0,alone=0,ended={},outcomes={}}
  storage.fed_director={}
  local homes={}
  for i=1,count do
    local nest=f.entity('unit-spawner','biter-spawner',200*i,0,f.enemy)
    homes[i],s.nests[i],s.index[nest.unit_number]=nest,{id=nest.unit_number,nest=nest},i
  end
  bases.migrate(s)
  local ids,records={},{}
  for i,nest in ipairs(homes) do
    ids[i],records[i]=of(s,nest).id,{}
    storage.fed_cycle.bases[ids[i]]={clutch={bought=0,ready=0}}
  end
  -- The units of the bases hatched in turns, so their numbers interleave.
  for _=1,size do
    for i,nest in ipairs(homes) do
      local u=f.entity('unit','small-biter',nest.position.x+3,0,f.enemy)
      u.ai_settings={join_attacks=true}
      u.commandable={set_command=function(c) u.commandable.command=c end}
      local record={unit=u,origin=nest.unit_number,home=nest,base=ids[i],clutch=true}
      storage.fed_brood.stock[u.unit_number]=record
      units.wait_at_nest(u)
      table.insert(records[i],record)
    end
  end
  storage.fed_brood.stock_size=count*size
  return storage.fed_cycle.bases,ids,records
end
local function update(tick,alone,pause)
  game.tick,lookups=tick,0
  cycle.update(s,tick,{difficulty='nightmare',joint_strikes=3,alone_ticks=alone or 36000,defense_only=pause})
end

-- The looks of clutches that wait on cost one pass over the stock, and so do those of
-- clutches that may all leave, and that reads the base of a nest once for all its animals. They leave one in an update.
for _,case in ipairs{{4,45},{12,60}} do
  local count,size=table.unpack(case)
  local rows,ids=colony(count,size)
  update(600)
  assert(#gone==0 and rows[ids[count]].clutch.ready==0,'a clutch left before its time')
  assert(lookups==count,count..' waiting clutches read the base of a nest '..lookups..' times for '..count..' nests')
  for i=1,count do
    update(36000+60*(i-1))
    assert(#gone==i and gone[i]==ids[i],i..' updates let '..#gone..' of '..count..' clutches leave')
    assert(lookups==count,count..' leaving clutches read the base of a nest '..lookups..' times for '..count..' nests')
  end
end
-- The same holds for three clutches that agree on a joint strike, which takes an update for the way of each.
do
  colony(3,45)
  card={position={x=3000,y=0}}
  for tick=1200,1380,60 do
    assert(#gone==0,'a clutch left before all ways were known')
    update(tick,1200)
    assert(lookups==3,'a joint strike read the base of a nest '..lookups..' times for 3 nests')
  end
  assert(#gone==1 and storage.fed_director.blow==1320,'no joint strike')
end
print('PASS an update sorts the stock by bases once')

-- Each clutch leaves with its own units, by unit number, and none twice.
do
  local _,_,records=colony(3,5)
  local seen,parties={},{}
  started=function(wave) parties[#parties+1]=wave.group.members end
  for i=1,3 do update(36000+60*(i-1)) end
  for i,party in ipairs(parties) do
    assert(#party==5,'clutch '..i..' left with '..#party..' units')
    for k,u in ipairs(party) do
      assert(u==records[i][k].unit and not seen[u],'clutch '..i..' took a unit that is not its own')
      seen[u]=true
    end
  end
  assert(#parties==3)
end
print('PASS each clutch leaves with its own units')

-- Animals whose nests fell belong to the bases they had, each to its own.
do
  local _,ids,records=colony(2,3)
  for i=1,2 do records[i][1].home.valid=false end
  for i=1,2 do assert(brood.clutch(ids[i])==3,'a base without its nest counts '..brood.clutch(ids[i])..' of its 3 animals') end
end
print('PASS the animals of fallen nests stay with their bases')

-- The herds, the stock by nests, hold just the animals of the stock whatever becomes of them: one dies, a nest falls whose base has another one, and a whole base falls.
do
  local _,ids,records=colony(3,3)
  local function herds()
    local held=0
    for nest,herd in pairs(storage.fed_brood.herds) do
      for id,record in pairs(herd) do
        assert(record.origin==nest and storage.fed_brood.stock[id]==record,'a herd holds an animal that is not its own')
        held=held+1
      end
    end
    assert(held==table_size(storage.fed_brood.stock),held..' animals in the herds')
    return held
  end
  for _,rows in ipairs(records) do
    for _,record in ipairs(rows) do record.post=false end
    storage.fed_brood.local_count[rows[1].origin]=3
  end
  assert(brood.clutch(ids[1])==3 and herds()==9)
  records[1][2].unit.valid=false
  brood.update(60)
  assert(herds()==8)
  -- The second and the third nest are one base. The animals of the one that falls belong to the other from the next look on.
  local second,third=records[2][1].home,records[3][1].home
  third.position={x=second.position.x+20,y=0}
  s.nests[3].base=nil
  bases.assign(s,s.nests[3])
  assert(bases.of(s,third)==bases.of(s,second))
  second.valid=false
  brood.update(120)
  assert(records[2][1].home==third and storage.fed_brood.local_count[third.unit_number]==6 and herds()==8)
  assert(brood.clutch(bases.of(s,third).id)==6,'the base lost the animals of its nest that fell')
  records[1][1].home.valid=false
  bases.remove(s,records[1][1].origin)
  brood.update(180)
  assert(herds()==6)
end
print('PASS the herds follow the stock')

-- The animals of a wave that ended go to their posts at once where the stock is looked at in turns. Else the next update
-- does that for all.
do
  for _,turns in ipairs{false,true} do
    local _,_,records=colony(1,3)
    local list={}
    for i,record in ipairs(records[1]) do
      list[i],record.clutch,record.unit.commandable.command=record.unit,nil,nil
    end
    storage.fed_brood.stock_turn=turns and 0 or nil
    brood.disband(list,60)
    for _,record in ipairs(records[1]) do
      assert((record.inherited==true)==turns and (record.post~=nil)==turns
        and (units.standby(record.unit,record.unit.commandable.command) or false)==turns,'an animal of a wave that ended stands where it was')
    end
  end
end
print('PASS the animals of a wave that ended go to their posts')

-- An animal that the engine gave a spawner after it came home is still the stock's while it waits there. One that has
-- another order is the engine's.
do
  local _,ids,records=colony(1,1)
  local u,home=records[1][1].unit,records[1][1].home
  assert(brood.free(ids[1],true)[1]==u,'the animal is not free')
  for _,spawner in ipairs{home,f.entity('unit-spawner','biter-spawner',home.position.x+20,0,f.enemy)} do
    u.commandable.spawner=spawner
    assert(brood.free(ids[1],true)[1]==u,'an animal with a spawner never leaves again')
  end
  u.commandable.command={type=defines.command.wander,radius=10,ticks_to_wait=5}
  assert(not brood.free(ids[1],true)[1],'an animal of the engine was taken')
end
print('PASS an animal at its nest stays in the stock whatever spawner it is given')

-- A clutch that comes home while another one leaves in the same update is there for its base.
do
  local rows,ids,records=colony(2,3)
  local clutch=rows[ids[2]].clutch
  local list={}
  for i,record in ipairs(records[2]) do list[i],record.clutch=record.unit,nil end
  rows[ids[2]].clutch=nil
  started=function(wave)
    if wave.base==ids[1] then cycle.on_returned({base=ids[2],clutch=clutch},list,36000) end
  end
  update(36000)
  assert(rows[ids[2]].clutch==clutch and clutch.goes,'a clutch that came home in the update was not seen')
end
print('PASS who waits is read anew at each look')

-- The clutches of a joint strike whose walks are alike set out a second apart, as one blow. The
-- save knows of no last departure at first, as one from before this rule.
do
  local rows,ids=colony(3,2)
  for _,record in pairs(storage.fed_brood.stock) do record.unit.position={x=3,y=0} end
  card={position={x=3000,y=0}}
  for tick=1200,1320,60 do update(tick,1200) end
  for i=1,3 do
    update(1320+60*i,1200)
    assert(#gone==i,'after '..i..' updates '..#gone..' clutches of the strike are out')
  end
  assert(storage.fed_director.blow==1320 and storage.fed_cycle.alone==3 and not rows[ids[3]].clutch,'the strike is not one blow')
end
print('PASS a joint strike sets out within two seconds')

-- What comes between the decision to go and the departure.
do
  -- A pause holds back only the clutch that had not decided.
  local rows,ids=colony(3,2)
  rows[ids[3]].clutch.ready=60
  update(36000)
  for i=1,4 do update(36000+60*i,nil,true) end
  assert(table.concat(gone,' ')==ids[1]..' '..ids[2] and rows[ids[3]].clutch,'a pause let '..#gone..' clutches leave')
  update(36300)
  assert(#gone==3,'the last clutch did not leave after the pause')

  -- One whose units died and one whose base fell keep nobody waiting: the next leaves in their place.
  local records
  rows,ids,records=colony(4,2)
  update(36000)
  for _,record in ipairs(records[2]) do record.unit.valid=false end
  bases.remove(s,records[3][1].home.unit_number)
  update(36060)
  assert(table.concat(gone,' ')==ids[1]..' '..ids[4],'the clutches that left: '..table.concat(gone,' '))
  assert(not rows[ids[2]].clutch and rows[ids[2]].owed and not rows[ids[3]],'a dead clutch or base goes on')

  -- An open hole and the call of a wave take a clutch along at once, also beside one that
  -- leaves alone.
  rows,ids=colony(4,2)
  hole,host=ids[2],ids[3]
  update(36000)
  assert(table.concat(gone,' ')==ids[1]..' '..ids[2],'a clutch waited for the hole')
  assert(called and called.base==ids[3] and rows[ids[4]].clutch.goes,'a clutch waited with the call')
  update(36060)
  assert(gone[#gone]==ids[4],'the last clutch did not follow')

  -- One that decided, was called and came back decides anew.
  local list
  rows,ids,records=colony(2,2)
  update(36000)
  host=ids[2]
  update(36060)
  assert(called and called.clutch.goes,'the clutch was not called')
  called.group.destroy()
  host,list=nil,{}
  for i,record in ipairs(records[2]) do list[i]=record.unit end
  cycle.on_returned(called,list,36120)
  update(36120,nil,true)
  assert(#gone==1 and rows[ids[2]].clutch,'a clutch that came back leaves in a pause')
  update(36180)
  assert(#gone==2,'a clutch that came back does not leave after the pause')
end
print('PASS a clutch that may go leaves in its turn, whatever comes between')
