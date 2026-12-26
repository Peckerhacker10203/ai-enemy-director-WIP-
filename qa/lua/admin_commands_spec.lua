-- The orders of admins and other mods (interface/admin_commands, campaign/admin_orders): who is heard, what bad input
-- gets, and what each order changes. That a strike, a hunt and a look really come is played in qa/scenarios/admin-commands.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
f.map.get_pollution=function() return 0 end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
  entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
storage.fed_compatibility=require('compat.rules').describe({})

local handler,console,logged
commands={add_command=function(name,_,run) if name=='enemy-director' then handler=run end end}
local function flat(text)
  if type(text)~='table' then return tostring(text) end
  local parts={}
  for i,part in ipairs(text) do parts[i]=flat(part) end
  return table.concat(parts,'|')
end
localised_print=function(text) console[#console+1]=flat(text) end
rcon={print=function() end}
log=function(text) logged[#logged+1]=flat(text) end

local admin_commands=require('interface.admin_commands')
local budget=require('campaign.wave_budget')
local map_rules=require('campaign.map_rules')
local cycle=require('campaign.wave_cycle')
local targets=require('campaign.wave_targets')
local planner=require('campaign.operation_planner')
local wave_hunt=require('campaign.wave_hunt')
local wave_registry=require('campaign.wave_registry')
local deaths=require('campaign.death_memory')
local engagements=require('field.engagements')
local bases=require('field.bases')
local prey=require('field.prey')
admin_commands.register()
local remote_calls=admin_commands.interface{status=function() return 'table' end}

local s=engagements.state()
local function nest_at(x,y)
  local nest=f.entity('unit-spawner','biter-spawner',x,y,f.enemy)
  s.nests[#s.nests+1]={id=nest.unit_number,nest=nest}
  s.index[nest.unit_number]=#s.nests
  return nest
end
local near,middle,far=nest_at(0,0),nest_at(-300,0),nest_at(-600,0)
bases.migrate(s)
near,middle,far=bases.of(s,near),bases.of(s,middle),bases.of(s,far)
local function building(kind,name,x,y)
  local e=f.entity(kind,name,x,y,f.player)
  e.prototype.is_building,e.localised_name=true,name
  prototypes.entity[name]=prototypes.entity[name] or e.prototype
  return e
end
local lab=building('lab','lab',200,0)
building('electric-pole','small-electric-pole',204,2)
local pole=building('electric-pole','small-electric-pole',300,60)
building('ammo-turret','gun-turret',205,4)

local people
local function person(index,name,admin,x,y,surface)
  local player={index=index,connected=true,name=name,admin=admin,heard={},position={x=x or 0,y=y or 0},surface=surface or f.map}
  player.print=function(text) player.heard[#player.heard+1]=flat(text) end
  people[index]=player
  return player
end
game.get_player=function(who)
  for _,player in ipairs(people) do if who==player.index or who==player.name then return player end end
end
prey.players=function() return people end
local tick=1000
local anna,ben,carl
local function reset(level)
  people,console,logged={},{},{}
  anna,ben,carl=person(1,'Anna',true,201,0),person(2,'Ben',false,0,0),person(3,'Carl',true,0,0,{name='vulcanus'})
  game.connected_players=people
  tick=tick+60
  game.tick=tick
  map_rules.change('fed-difficulty',level or 'hard')
  storage.fed_director=budget.new(0,budget.rules(map_rules.get()))
  storage.fed_director.grace_until,storage.fed_director.income_tick=0,tick
  storage.fed_director.maturity,storage.fed_director.credits=100,0
  storage.fed_cycle,storage.fed_waves,s.scout_order=nil,nil,nil
  for _,base in ipairs{near,middle,far} do
    base.book.cards,base.book.ordered,base.book.unreachable={},nil,nil
    deaths.forget(base.book)
  end
end
local function says(player,words)
  handler{name='enemy-director',player_index=player and player.index,parameter=words,tick=tick}
  local heard=player and player.heard or console
  return heard[#heard]
end
local function has(text,want,label) assert(text and text:find(want,1,true),(label or want)..': '..tostring(text)) end

-- Who is heard.
do
  reset()
  has(says(ben,'credits 50'),'fed-admin.denied')
  assert(storage.fed_director.credits==0 and #anna.heard==0 and #logged==0,'who is no admin gives orders')
  has(says(anna,'credits 50'),'fed-admin.told|fed-admin.admin|fed-admin.credits|50')
  assert(#anna.heard==1 and #carl.heard==1 and #ben.heard==1 and #logged==1,'not every admin reads an order once')
  has(says(nil,'credits 50'),'fed-admin.credits|100')
  has(anna.heard[2],'fed-admin.console')
  has(says(anna,'status'),'fed-admin.status')
  assert(#carl.heard==2,'a question is told to everybody')
end
print('PASS only admins and the server give orders, and every admin reads them')

-- Before the Director has set itself up nobody gets an error: another mod may call in its on_init, which can come first. And who
-- cannot be found is no console.
do
  reset()
  local words={status='',credits=50,attack='200 0',hunt='Ben',scout='200 0',pause=5,resume='',calm=''}
  for _,part in ipairs{'fed_director','enemy_director'} do
    local kept=storage[part]
    storage[part]=nil
    for name,value in pairs(words) do
      has(says(nil,name..' '..value),'fed-admin.not-ready',name)
      if name~='status' then
        local done,text=remote_calls[name](value)
        assert(done==false and flat(text)=='fed-admin.not-ready',name..' of a mod')
      end
    end
    storage[part]=kept
  end
  handler{name='enemy-director',player_index=99,parameter='credits 50',tick=tick}
  has(console[#console],'fed-admin.denied')
  assert(#logged==0 and storage.fed_director.credits==0,'a call that came too early did something')
end
print('PASS a call before the first tick gets one line')

-- Bad input changes nothing and gets one line, which nobody else reads.
do
  reset()
  has(says(anna,nil),'fed-admin.help')
  has(says(anna,'explode'),'fed-admin.help')
  for _,words in ipairs{'credits','credits 0','credits 1.5','credits many','credits 1e9','pause','pause 0','pause 2.5','pause 1441','pause -5',
      'hunt','attack here','attack 5','attack [gps=1,2,vulcanus]','attack [gps=1]','attack 1e9 0','scout 1 2 3','resume now','calm all','status 5'} do
    local name=words:match('%S+')
    has(says(anna,words),'fed-admin.usage-'..name,words)
  end
  has(says(carl,'attack'),'fed-admin.usage-attack','a place on another planet')
  has(says(nil,'scout'),'fed-admin.usage-scout','the server has no place of its own')
  for _,value in ipairs{0/0,math.huge,{},true,'x'} do
    local done,text=remote_calls.credits(value)
    assert(done==false and flat(text)=='fed-admin.usage-credits','a mod gives '..tostring(value))
  end
  assert(remote_calls.attack{x='a',y=1}==false and remote_calls.attack()==false and remote_calls.hunt(7)==false)
  assert(#logged==0 and storage.fed_director.credits==0 and storage.fed_director.grace_until==0 and not s.scout_order,'bad input did something')
end
print('PASS bad input gets one line and changes nothing')

-- The bank, the pause.
do
  reset()
  local cap=budget.cap(storage.fed_director,budget.rules(map_rules.get()))
  says(anna,'credits 1000000')
  assert(storage.fed_director.credits==cap,'the bank holds more than its room')
  says(anna,'credits -1000000')
  assert(storage.fed_director.credits==0,'the bank owes credits')
  has(says(anna,'resume'),'fed-admin.not-held')
  says(anna,'pause 5')
  local rules=budget.rules(map_rules.get())
  assert(budget.defense_only(storage.fed_director,rules,tick+17999) and not budget.defense_only(storage.fed_director,rules,tick+18000),'a pause of 5 minutes')
  for _,words in ipairs{'attack 200 0','scout 200 0'} do has(says(anna,words),'fed-admin.held|5',words) end
  assert(not near.book.ordered and not s.scout_order,'an order in a pause is kept')
  has(says(anna,'status'),'fed-admin.held|5')
  says(anna,'resume')
  assert(not budget.defense_only(storage.fed_director,rules,tick),'the pause goes on')
end
print('PASS the bank stays within its room and a pause holds what the budget holds')

-- A strike: the machine nearest to the place, for as many of the nearest bases as may run fronts.
do
  for _,words in ipairs{'attack [gps=205,3]','attack [gps=205,3,nauvis]','attack 205 3','attack'} do
    reset()
    storage.fed_director.credits=200
    has(says(anna,words),'fed-admin.attack|2|',words)
    for _,base in ipairs{near,middle} do
      assert(targets.candidates(s,base.id,tick,20)[1].card.id==lab.unit_number,words..' names another building')
      assert(storage.fed_cycle.bases[base.id].strike==tick,'a base is not told to strike')
    end
    assert(#far.book.cards==0,'a third base goes on Hard')
  end
  reset()
  -- The bank holds one price: two bases are told, one can strike.
  storage.fed_director.credits=cycle.strike_price(budget.rules(map_rules.get()))
  has(says(anna,'attack 205 3'),'fed-admin.attack|1|')
  assert(storage.fed_cycle.bases[near.id].strike and storage.fed_cycle.bases[middle.id].strike,'only one base is told')
  -- One of them has a clutch, which costs nothing any more.
  storage.fed_cycle.bases[near.id].clutch={}
  has(says(anna,'attack 205 3'),'fed-admin.attack|2|')
  -- Both clutches were called to waves: the bank could pay, but no base owes a clutch.
  for _,base in ipairs{near,middle} do storage.fed_cycle.bases[base.id]={} end
  has(says(anna,'attack 205 3'),'fed-admin.attack-next|')
  reset()
  local later=says(anna,'attack 205 3')
  has(later,'fed-admin.attack-later')
  assert(not later:find('credits-alone',1,true),'on Hard a base buys by itself')
  assert(near.book.ordered==lab.unit_number and not storage.fed_cycle.bases[near.id].strike,'a strike without credits')
  has(says(anna,'attack 400 0'),'fed-admin.no-building')
  says(anna,'attack 301 60')
  assert(near.book.ordered==pole.unit_number,'a pole that stands alone is no goal')
  says(anna,'attack 205 3')
  -- It goes before a target that is weaker or nearer, until a wave of the base left for it.
  near.book.cards[#near.book.cards+1]={id=9001,name='lab',kind='lab',position={x=60,y=0},seen=tick,purpose_rank=5}
  near.book.defenses={{id=9002,name='gun-turret',type='ammo-turret',position={x=190,y=0},reach=18,seen=tick}}
  assert(targets.candidates(s,near.id,tick,20)[1].card.id==lab.unit_number,'another target goes first')
  local list=targets.candidates(s,near.id,tick,20)
  -- Its next clutch hatches already, so it buys none here.
  storage.fed_cycle.bases[near.id].clutch={}
  cycle.on_dispatch(s,{id=1,base=near.id,target=list[2],slots=1},tick,budget.rules(map_rules.get()))
  assert(near.book.ordered,'a wave for another target takes the order')
  cycle.on_dispatch(s,{id=1,base=near.id,target=list[1],slots=1},tick,budget.rules(map_rules.get()))
  assert(not near.book.ordered and targets.candidates(s,near.id,tick,20)[1].card.id==9001,'every wave goes there from now on')
  near.book.defenses={}
  -- A full book keeps it, whatever better cards a wave brings home.
  says(anna,'attack 301 60')
  local better={}
  for i=1,14 do
    better[i]={id=9100+i,name='lab',kind='lab',position={x=40+i,y=0},seen=tick,purpose_rank=5,risk=0,hops=0,trail={}}
  end
  require('field.intelligence').file_sightings(s,s.nests[1].nest,better,{},tick)
  assert(#near.book.cards<=13 and targets.candidates(s,near.id,tick,20)[1].card.id==pole.unit_number,'the named building leaves a full book')
  -- A sector noted as out of reach is tried anew once.
  bases.note_unreachable(near.book,'nauvis/6,0',tick)
  says(anna,'attack 205 3')
  assert(not (near.book.unreachable and near.book.unreachable['nauvis/6,0']),'the order does not count')
end
print('PASS a strike goes at the building beside the place first, once')

-- On Easy a base has no cycle of its own: it begins one for the order, and it ends with that.
do
  reset('easy')
  storage.fed_director.credits=200
  has(says(anna,'attack 205 3'),'fed-admin.attack|1|')
  local rules=budget.wave_rules(storage.fed_director,budget.rules(map_rules.get()),tick)
  local row=storage.fed_cycle.bases[near.id]
  assert(row.own and row.strike==tick and not rules.own_cycle)
  row.owed=nil
  cycle.update(s,tick+1800,rules)
  assert(not row.closed,'the order ends early')
  cycle.update(s,tick+1860,rules)
  assert(row.closed,'the base goes on by itself on Easy')
  -- Told to strike by no admin, as when the map was on Hard a moment ago, it does not go on.
  reset('easy')
  storage.fed_director.credits=200
  says(anna,'attack 205 3')
  row,near.book.ordered=storage.fed_cycle.bases[near.id],nil
  row.owed=nil
  cycle.update(s,tick+60,rules)
  assert(row.closed,'a strike that no admin ordered goes on on Easy')
  -- Without credits the answer does not promise that credits alone help.
  reset('easy')
  has(says(anna,'attack 205 3'),'fed-admin.attack-later')
  has(anna.heard[1],'fed-admin.credits-alone')
end
print('PASS on Easy an order starts no attacks of its own beyond it')

-- A hunt.
do
  reset()
  has(says(anna,'hunt Dora'),'fed-admin.no-player|Dora')
  has(says(anna,'hunt Ben'),'fed-admin.not-on-foot|Ben')
  ben.connected=false
  has(says(anna,'hunt Ben'),'fed-admin.no-player|Ben','who left the game')
  ben.connected=true
  ben.character=f.entity('character','character',201,0,f.player)
  has(says(anna,'hunt Ben'),'fed-admin.hunt|Ben')
  assert(wave_registry.state().wanted.player==2 and near.book.ordered==lab.unit_number,'the bases do not strike where he stands')
  reset('easy')
  ben.character=f.entity('character','character',201,0,f.player)
  has(says(anna,'hunt Ben'),'fed-admin.no-hunt')
end
print('PASS a hunt names a player on foot, not on Easy')

-- A look: the planner tries it first, from the nearest base that can send somebody.
do
  reset()
  says(anna,'scout [gps=300.4,-20]')
  local rules=budget.rules(map_rules.get())
  rules.model_missions=true
  assert(not require('field.intelligence').ordered_scout(s,tick,rules),'nobody goes from an empty nest')
  for _=1,6 do f.guard(near and s.nests[2].nest,'small-biter') end
  local missions=require('field.missions')
  local launch,first=missions.launch,nil
  missions.launch=function(_,v) first=first or v end
  local account=storage.fed_director
  account.recon_credits,account.credits=4,40
  local offer=assert(budget.offer(account,rules,tick,0,false,0))
  planner.launch(offer,tick)
  assert(first and first.ordered and first.position.x==300.4 and bases.of(s,first.nest)==middle,'the look does not go first')
  assert(require('field.intelligence').eligible(s,first,tick,rules),'the trip may not leave')
  assert(s.scout_order,'an order that did not leave is forgotten')
  missions.launch=function() return 77,1 end
  planner.launch(offer,tick)
  assert(not s.scout_order,'it goes twice')
  missions.launch=launch
  says(anna,'scout 300 -20')
  assert(require('field.intelligence').ordered_scout(s,tick+17999,rules) and not require('field.intelligence').ordered_scout(s,tick+18000,rules)
    and not s.scout_order,'it waits another time than 18,000 ticks')
end
print('PASS a look goes first and is given up after five minutes')

-- Calm.
do
  reset()
  storage.fed_director.credits=200
  says(anna,'attack 205 3')
  says(anna,'scout 300 0')
  wave_hunt.want(2,tick)
  deaths.record(s,near.id,'nauvis/6,0','physical',9,tick)
  deaths.record_help(s,near.id,'nauvis/6,0',9,tick)
  deaths.learn(s,near.id,{physical=9},0)
  near.shelled={id=1,tick=tick}
  near.heard={tick=tick,lessons={physical=8}}
  storage.fed_adaptation={leaving={{tick=tick,wave={members={}}}},asked={near.id},exchanged={physical={[90]=4}},hatched={},
    marks={[7]={against='physical',step=90}},numbers={7},swept=0}
  assert(remote_calls.calm()==true,'a mod may not ask for calm')
  has(anna.heard[#anna.heard],'fed-admin.mod')
  assert(storage.fed_director.credits==0 and not s.scout_order and not wave_registry.state().wanted,'credits, look or hunt stay')
  for _,base in ipairs{near,middle} do
    assert(not targets.known(s,base.id,tick) and not base.book.ordered and not storage.fed_cycle.bases[base.id].strike,'a base still strikes')
  end
  assert(deaths.count(s,near.id,'nauvis/6,0',tick)==0 and deaths.count_help(s,near.id,'nauvis/6,0',tick)==0 and not near.shelled,'the dead are remembered')
  local kept=storage.fed_adaptation
  assert(next(deaths.lessons(near.book))==nil and not near.heard,'the base still adapts to what killed it')
  assert(not (kept.leaving[1] or kept.asked[1]) and kept.exchanged.physical[90]==4 and kept.marks[7],'waves still wait for their plan, or an animal lost what it resists')
  storage.fed_adaptation=nil
end
print('PASS calm forgets targets, dead, credits and orders')

-- A clutch that waits at its nest stays there in a pause, also when a hole opens in reach or its turn to go had come, and after calm,
-- also when its hour was set.
do
  local brood=require('campaign.brood')
  local real={brood.assault_eggs,brood.clutch,brood.free,brood.take}
  local unit=f.entity('unit','small-biter',5,5,f.enemy)
  brood.assault_eggs=function() return 0 end
  brood.clutch=function() return 1,false end
  brood.free=function(id) return id==near.id and {unit} or {} end
  brood.take=brood.free
  local function clutch_after(words,fields,hole)
    reset()
    says(anna,'attack 205 3')
    local clutch={ready=tick-100,bought=tick-900}
    for key,value in pairs(fields) do clutch[key]=value end
    storage.fed_cycle.bases[near.id]={clutch=clutch}
    storage.fed_breaches=hole and {queue={{id=1,position={x=60,y=0},tick=tick,type='ammo-turret',turrets={},near={},assigned={}}},called={},next_id=1} or nil
    if words then says(anna,words) end
    local left=not pcall(cycle.update,s,tick+60,budget.wave_rules(storage.fed_director,budget.rules(map_rules.get()),tick+60))
      or storage.fed_cycle.bases[near.id].clutch~=clutch
    storage.fed_breaches=nil
    return left,clutch
  end
  assert(clutch_after(nil,{},true) and clutch_after(nil,{goes=true}) and clutch_after(nil,{leaves=tick}),'the clutch does not leave at all')
  assert(not clutch_after('pause 30',{},true),'it leaves for a hole in a pause')
  local left,clutch=clutch_after('pause 30',{goes=true})
  assert(not left and not clutch.goes,'its turn to go stands in a pause')
  local set={leaves=tick,goes=true,blow={id=1,ends=tick+9000},walk=100,dark=tick,now=tick}
  left,clutch=clutch_after('calm',set)
  assert(not left,'it leaves after calm')
  for field in pairs(set) do assert(clutch[field]==nil,'calm leaves '..field) end
  brood.assault_eggs,brood.clutch,brood.free,brood.take=table.unpack(real)
end
print('PASS a clutch stays at its nest in a pause and after calm')

-- Where the Director commands nothing it says why.
do
  reset()
  f.map.peaceful_mode=true
  has(says(anna,'attack 205 3'),'fed-admin.off|fed-panel.state-peaceful')
  f.map.peaceful_mode=false
  storage.fed_director.unarmed=true
  has(says(anna,'attack 205 3'),'fed-admin.early')
  has(says(anna,'status'),'fed-admin.early')
  assert(remote_calls.status()=='table','the table of the interface is gone')
end
print('PASS an order that cannot be followed says why')
