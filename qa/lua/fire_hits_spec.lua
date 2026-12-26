-- The ammunition a turret fires is observed by its hits (update 0.34): the notes of a wave count
-- them beside the damage, the base files the mean hit with the rate, and the estimate lets the
-- resistances of the units take their part of hits of that size.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
f.enemy.get_evolution_factor=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={['fed-turret-priors']=f.priors}
dofile('qa/lua/roles_fixture.lua').install(prototypes)

local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 400 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}

require('campaign.waves')
local order=require('campaign.target_order')
local notes=require('campaign.wave_notes')
local engagements=require('field.engagements')
local bases=require('field.bases')
local s=engagements.state()
local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)
local book=base.book

local function gun(id,x,y) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0} end
-- The biters of the base game: health, damage of a bite, and what they take off each hit.
local KINDS={['medium-biter']={75,15,4},['big-biter']={375,30,8}}
local function wave_of(name,count)
  local kind,members,tracked=KINDS[name],{},{}
  for i=1,count do
    local u=f.entity('unit',name,60,0,f.enemy)
    u.health,u.prototype.speed=kind[1],.24
    u.prototype.attack_parameters={cooldown=35,damage_modifier=1,range=1,ammo_type={action=damage(kind[2],'physical')}}
    u.prototype.resistances={physical={decrease=kind[3],percent=.1}}
    members[i],tracked[u.unit_number]=u,true
  end
  return {id=900,base=base.id,group={valid=true,members=members,position={x=60,y=0},surface=f.map},members=tracked,slots=count,
    phase='dispatched'}
end

-- Eight guns with 240 observed damage a second each.
local line,corridor={},{path={{x=0,y=0},{x=110,y=0},{x=170,y=0}}}
for i=1,8 do line[i]=gun(100+i,150,4*i-18) end
book.defenses,book.cards=line,{}
local function win(name,row)
  book.fire=row and {gun=row}
  return order.estimate(s,wave_of(name,20),corridor,order.suppression_set(line,corridor),0).win
end
do
  local magazine=win('big-biter',{rate=240,tick=0})
  assert(magazine==1,'a row without a mean hit does not count as the first magazine: '..magazine)
  local uranium=win('big-biter',{rate=240,hit=24,tick=0})
  assert(uranium<.3,'20 big biters expect to win against uranium rounds: '..uranium)
  assert(win('big-biter',{rate=240,hit=8,tick=0})==1,'big biters take damage from hits below their resistance')
  -- The same rate in smaller hits does less to them.
  assert(win('medium-biter',{rate=30,hit=24,tick=0})<win('medium-biter',{rate=30,hit=8,tick=0}),
    'the size of the hits does not count for medium biters')
  -- A mean hit as large as the first magazine's changes nothing, nor does an old one.
  assert(win('medium-biter',{rate=30,hit=5,tick=0})==win('medium-biter',{rate=30,tick=0}),'the prior is not the mean hit it has')
  assert(win('big-biter',{rate=240,hit=24,tick=-36001})==win('big-biter'),'an expired mean hit counts')
end
-- Animals of one kind that resist different things count apart (campaign/resistance).
do
  local resistance=require('campaign.resistance')
  prototypes.entity['big-biter']={resistances={physical={decrease=8,percent=.1}}}
  local function win_with(marks)
    book.fire={gun={rate=240,hit=24,tick=0}}
    local wave=wave_of('big-biter',20)
    for i=1,marks do resistance.mark(wave.group.members[i],'physical',90) end
    return order.estimate(s,wave,corridor,order.suppression_set(line,corridor),0).win
  end
  local none,half,all=win_with(0),win_with(10),win_with(20)
  assert(none<half and half<all,'what the animals resist does not count: '..none..' '..half..' '..all)
end
-- A turret with two types of damage keeps their shares, and each of its hits has the mean.
do
  local proto=prototypes.entity['gun-turret']
  prototypes.entity['twin-turret']={name='twin-turret',type='ammo-turret',get_max_health=proto.get_max_health,
    attack_parameters={cooldown=6,damage_modifier=1,range=18}}
  f.priors.data.turrets['twin-turret']={hits={{amount=6,type='physical'},{amount=2,type='fire'}},cooldown=6}
  local twin=gun(200,150,0)
  twin.name='twin-turret'
  book.defenses={twin}
  local function share(hit)
    book.fire={['twin-turret']={rate=100,hit=hit,tick=0}}
    return order.estimate(s,wave_of('medium-biter',20),corridor,{twin},0).win
  end
  -- 6 and 2 are 4 on the mean: the same as without a row for the hits.
  assert(share(4)==share(nil),'the mean of two hits is taken for their sum')
end
print('PASS the estimate weighs the mean hit a base observed')

-- What the notes count, file and join.
do
  local wave=wave_of('medium-biter',1)
  wave.group.unique_id,wave.notes=900,nil
  storage.fed_waves={records={[900]=wave},groups={[900]=900}}
  local unit=wave.group.members[1]
  unit.commandable={parent_group=wave.group}
  local turret=f.entity('ammo-turret','gun-turret',70,0,f.player)
  turret.prototype=prototypes.entity['gun-turret']
  local function hits(from,count,amount)
    for i=0,count-1 do
      notes.hit({entity=unit,cause=turret,tick=from+6*i,original_damage_amount=amount,final_damage_amount=1},wave.group)
    end
  end
  hits(600,51,24)
  local fire=notes.of(wave).fire.gun
  assert(fire.damage==1200 and fire.hits==50 and fire.ticks==300,'the hits of the damage: '..tostring(fire.hits))
  wave.group.position={x=0,y=0}
  book.fire=nil
  assert(notes.deliver(s,wave,1000),'the wave did not deliver')
  assert(book.fire.gun.hit==24 and book.fire.gun.rate==240,'the filed mean hit is '..tostring(book.fire.gun.hit))
  -- Two waves that merge: both count. Notes of a 0.33 save hold no hits, and no mean is
  -- filed for what they are part of.
  local function merged(a,b)
    local into,from=wave_of('medium-biter',1),wave_of('medium-biter',1)
    into.group.position={x=0,y=0}
    notes.of(into).fire={gun={damage=1000,ticks=200,hits=a,tick=1100}}
    notes.of(from).fire={gun={damage=200,ticks=200,hits=b,tick=1100}}
    notes.absorb(s,into,from)
    assert(notes.deliver(s,into,1100),'the merged wave did not deliver')
    assert(book.fire.gun.rate==180,'the merged rate is '..book.fire.gun.rate)
    return book.fire.gun.hit
  end
  assert(merged(100,20)==10,'the hits of a merged wave are lost')
  assert(merged(100,nil)==nil and merged(nil,20)==nil,'a mean hit was filed for damage without a count of its hits')
  notes.of(wave).fire={gun={damage=100,ticks=299,tick=1190}}
  hits(1200,2,24)
  assert(notes.of(wave).fire.gun.hits==nil and notes.of(wave).fire.gun.damage==124,'a note of a 0.33 save does not go on')
end
print('PASS the notes count the hits of the damage and the base files their mean')
