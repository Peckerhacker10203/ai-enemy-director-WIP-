-- A wave inside that finds nothing around it searches on instead of going home, and goes at no wall for want of a target
-- (0.40, campaign/wave_search).
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={['fed-role-units']={value='off'}}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
local registered=0
script.register_on_object_destroyed=function() registered=registered+1 return registered end
prototypes.mod_data={['fed-turret-priors']=f.priors}
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 400 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}

local wave_registry=require('campaign.wave_registry')
local wave_steps=require('campaign.wave_steps')
local waves=require('campaign.waves')
local breach=require('field.breach')
local wave_watch=require('campaign.wave_watch')
local orders=require('campaign.wave_orders')
local engagements=require('field.engagements')
local bases=require('field.bases')
local s=engagements.state()
local C,D=defines.command,defines.distraction

local home=f.entity('unit-spawner','biter-spawner',-300,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

local tick,placed=0,{}
local function building(kind,name,x,y)
  local e=f.entity(kind,name,x,y,f.player)
  prototypes.entity[name]=prototypes.entity[name] or e.prototype
  e.prototype=prototypes.entity[name]
  placed[#placed+1]=e
  return e
end
local function card(e,seen) return {id=e.unit_number,name=e.name,kind=e.type,position={x=e.position.x,y=e.position.y},seen=seen or tick,purpose_rank=3} end
local function gun(x,y)
  local e=building('ammo-turret','gun-turret',x,y)
  base.book.defenses[#base.book.defenses+1]={id=e.unit_number,name=e.name,type=e.type,position={x=x,y=y},reach=18,seen=tick}
  return e
end
local function group(n,x,y)
  local g=f.map.create_unit_group{position={x=x,y=y},force=f.enemy}
  for _=1,n do
    local u=f.entity('unit','small-biter',x,y,f.enemy)
    u.commandable={}
    u.prototype.attack_parameters={cooldown=35,damage_modifier=1,range=1,ammo_type={action={{type='direct',action_delivery={{type='instant',
      target_effects={{type='damage',damage={amount=7,type='physical'}}}}}}}}}
    g.add_member(u)
  end
  g.state=1
  return g
end
local function move(wave,x,y)
  wave.group.position={x=x,y=y}
  for _,u in ipairs(wave.group.members) do u.position={x=x,y=y} end
end
-- A wave that came in through a hole at the origin and stands 20 tiles behind it, its steps done.
local function inside(n,sent)
  wave_steps.dissolve_all('disabled')
  storage.fed_wave_log,storage.fed_breaches=nil,nil
  for _,e in ipairs(placed) do e.valid=false end
  placed={}
  tick=tick+40000
  game.tick=tick
  base.book.cards,base.book.defenses,base.book.breaches={},{},{}
  local wave=wave_registry.register(group(n or 30,20,0),base.id,tick)
  wave.phase,wave.dispatch_slots,wave.sent,wave.staging='dispatched',sent or wave.slots,true,{x=-60,y=0}
  wave.target={kind='sector',sector='s',goal={x=20,y=0}}
  wave.inside={position={x=0,y=0},tick=tick,slots=wave.slots}
  return wave
end
-- Its orders are done, one tick later: it looks around.
local function done(wave)
  tick=tick+60
  game.tick=tick
  wave.step=#wave.steps+1
  wave_steps.advance(wave,tick)
  return wave.steps[wave.step] or {}
end
local function last(wave) return wave.steps[#wave.steps].destination end

do
  local wave=inside()
  local far,farther=building('furnace','stone-furnace',140,0),building('furnace','stone-furnace',-20,120)
  base.book.cards={card(farther),card(far)}
  done(wave)
  assert(wave.phase=='dispatched' and last(wave).x==140,'it does not go for what its base knows 120 tiles off')
  assert(wave.steps[1].type=='go_to' and wave.steps[1].to.x==108 and wave.steps[1].distraction=='none' and wave.target.card.id==far.unit_number)
  -- Another wave is on its way there: what lies elsewhere goes first, and it alone is better than nothing.
  local function two()
    local a=inside()
    local other=wave_registry.register(group(30,20,30),base.id,tick)
    other.phase,other.inside,other.target='dispatched',a.inside,{goal={x=130,y=8}}
    return a
  end
  wave=two()
  far,farther=building('furnace','stone-furnace',140,0),building('furnace','stone-furnace',-20,120)
  base.book.cards={card(farther),card(far)}
  done(wave)
  assert(last(wave).y==120,'two waves go for the same place')
  wave=two()
  for _,other in pairs(wave_registry.state().records) do if other~=wave then other.phase='home' end end
  far,farther=building('furnace','stone-furnace',140,0),building('furnace','stone-furnace',-20,120)
  base.book.cards={card(farther),card(far)}
  done(wave)
  assert(last(wave).x==140,'a wave on its way home goes for something')
  wave=two()
  base.book.cards={card(building('furnace','stone-furnace',140,0))}
  done(wave)
  assert(last(wave).x==140,'what another wave goes for is left')
  -- A turret on the way, too far, seen long ago, or nothing but rails, near and far: it looks inward instead, 32 tiles, and its ears are open.
  for what,change in pairs{gun=function() base.book.cards={card(building('furnace','stone-furnace',140,0))} gun(100,0) end,
      far=function() base.book.cards={card(building('furnace','stone-furnace',185,0))} end,
      old=function() base.book.cards={card(building('furnace','stone-furnace',140,0),tick-36001)} end,
      rails=function() base.book.cards={card(building('straight-rail','straight-rail',50,0)),card(building('curved-rail-a','curved-rail-a',140,0))} end} do
    wave=inside()
    change()
    local step=done(wave)
    assert(#wave.steps==1 and step.type=='go_to' and step.to.x==52 and step.to.y==0 and step.distraction=='by_damage',what..': it does not look inward')
  end
end
-- A gun beside the way: the wave is 10 tiles wide to each side, and its edge would walk into the reach. One it stands
-- beside already holds it only where the way leads nearer to it.
do
  local function goes(x,y)
    local wave=inside(50)
    base.book.cards={card(building('furnace','stone-furnace',140,0))}
    -- It has given the gun up.
    wave.aside={{id=gun(x,y).unit_number}}
    done(wave)
    return last(wave).x==140
  end
  assert(not goes(80,18.1) and not goes(80,35.8) and goes(80,36),'a march leads its edge past a gun')
  assert(goes(-2,0) and goes(15,24) and not goes(50,26),'a gun behind the wave holds it, or one before it does not')
end
-- It stands in the fire of a gun that it has given up: it marches off, whether it could kill the gun or not.
for _,band in ipairs{'low','high'} do
  local wave=inside()
  base.book.cards={card(building('furnace','stone-furnace',140,0))}
  wave.aside={{id=gun(10,0).unit_number}}
  base.book.fire=band=='low' and {gun={rate=20000,tick=tick}} or nil
  done(wave)
  assert(wave.corridor.set[1] and wave.corridor.estimate.band==band,'the case needs a '..band..' chance, not '..wave.corridor.estimate.band)
  assert(wave.steps[1].type=='go_to' and wave.steps[1].to.x==108 and wave.steps[1].distraction=='none',band..': it does not march off')
end
base.book.fire=nil
print('PASS a wave inside goes for what its base knows, where the way there is open')

do
  -- Three looks for nothing, then home; a find in between, and it has three again.
  local wave=inside()
  for i=1,3 do
    local step=done(wave)
    assert(step.type=='go_to' and step.to.x==20+32*i and wave.phase=='dispatched' and wave.searched==i,'look '..i)
    move(wave,step.to.x,step.to.y)
  end
  done(wave)
  assert(wave.phase=='home','it searches for ever')
  wave=inside()
  done(wave)
  done(wave)
  local drill=building('mining-drill','electric-mining-drill',40,5)
  done(wave)
  assert(wave.target.card.id==drill.unit_number and not wave.searched,'it walks past a drill, or counts on')
  -- Toward the farthest belt, pipe or pole it saw. It has given them up.
  wave=inside()
  local belts={building('electric-pole','small-electric-pole',20,-12),building('electric-pole','small-electric-pole',20,25),building('transport-belt','transport-belt',8,0),building('furnace','stone-furnace',-9,0)}
  wave.aside={}
  for i,e in ipairs(belts) do wave.aside[i]={id=e.unit_number} end
  local step=done(wave)
  assert(step.to.x==20 and step.to.y==32,'it does not follow the poles: '..tostring(step.to and step.to.x)..','..tostring(step.to and step.to.y))
  -- A pole right beside it leads nowhere.
  wave=inside()
  wave.aside={{id=building('electric-pole','small-electric-pole',20,5).unit_number}}
  step=done(wave)
  assert(step.to.x==52 and step.to.y==0)
  -- A gun before it: it turns aside, and where all ways are shut it goes home.
  wave=inside()
  gun(62,0)
  step=done(wave)
  assert(step.to and math.abs(step.to.x-20)<.01 and math.abs(step.to.y-32)<.01,'it looks where a gun fires')
  wave=inside()
  for _,p in ipairs{{62,0},{45,30},{45,-30},{20,38},{20,-38}} do gun(p[1],p[2]) end
  local further=orders.further
  orders.further=function() end
  done(wave)
  orders.further=further
  assert(wave.phase=='home','it walks into a gun to look')
  -- It stands in the hole still: on along the way it came.
  wave=inside()
  move(wave,3,3)
  step=done(wave)
  assert(step.to.x==35 and step.to.y==3)
end
print('PASS a wave inside looks around three times before it goes home')

do
  local wave=inside()
  wave.inside=nil
  done(wave)
  assert(wave.phase=='home','a wave outside searches')
  -- It came round the open end of a line and razed a furnace behind it: no hole tells that it is in. The next drill stands
  -- 90 tiles on.
  local function round(guns)
    local wave=inside()
    wave.inside,wave.track=nil,{{x=20,y=0}}
    wave.corridor={kind='around',path={{x=-300,y=0},{x=-60,y=-90},{x=20,y=-90},{x=20,y=0}},set={},near={},estimate={focus={}}}
    if guns then gun(-20,0) gun(-20,20) end
    local furnace=building('furnace','stone-furnace',22,0)
    wave_watch.hit{entity=furnace,cause=wave.group.members[1],final_health=0,final_damage_amount=10,tick=tick}
    furnace.valid=false
    return wave
  end
  wave=round(true)
  base.book.cards={card(building('mining-drill','electric-mining-drill',110,0))}
  done(wave)
  assert(wave.phase=='dispatched' and last(wave).x==110,'who came round the end of a line goes home')
  wave=round(true)
  local step=done(wave)
  assert(step.type=='go_to' and step.to.x==20 and step.to.y==32 and wave.searched==1,'it does not look on along its way')
  wave=round()
  done(wave)
  assert(wave.phase=='home','after an outpost it searches')
  -- What it tore down on its way in is not behind the line.
  wave=round(true)
  wave.razed,wave.focus=nil,{dig=true}
  local panel=building('solar-panel','solar-panel',22,0)
  wave_watch.hit{entity=panel,cause=wave.group.members[1],final_health=0,final_damage_amount=10,tick=tick}
  assert(not wave.razed,'a panel in the way in is the factory')
  wave.focus=nil
  wave_watch.hit{entity=gun(-20,40),cause=wave.group.members[1],final_health=0,final_damage_amount=10,tick=tick}
  assert(not wave.razed,'a gun is the factory')
  -- It could not get to two places from here: a third far one is not tried. From elsewhere it is.
  for _,x in ipairs{20,60} do
    wave=inside()
    wave.blocked={x=x,y=0,goal={x=140,y=0},notes={},several=true}
    base.book.cards={card(building('furnace','stone-furnace',-20,120))}
    done(wave)
    assert(wave.phase==(x==20 and 'home' or 'dispatched'),'caught at '..x..' it is '..wave.phase)
  end
  wave=inside(7)
  done(wave)
  assert(wave.phase=='home','seven slots search')
  wave=inside(12,52)
  done(wave)
  assert(wave.phase=='home','less than a quarter searches')
  wave=inside(8,32)
  done(wave)
  assert(wave.phase=='dispatched','a quarter goes home')
end
print('PASS a wave outside, and what is left of a beaten one, goes home')

-- A push at nothing that is known goes in to look. Once the wave is inside it looks, and attacks no area full of walls.
do
  local wave=inside()
  wave.inside,wave.phase=nil,'breach'
  wave.breach,wave.target={point={x=0,y=0},from={x=-60,y=0},type='wall',near={},done={}},{kind='breach'}
  move(wave,-30,0)
  local order=breach.next(s,wave,tick)
  assert(order.blind and order.position.x==32)
  wave.steps,wave.step=wave_steps.breach_steps(wave,order),1
  assert(wave.steps[#wave.steps].blind)
  wave.step=#wave.steps
  wave_steps.give(wave,wave.steps[wave.step],tick)
  assert(not orders.fallen(wave,tick),'it leaves its push before it is in')
  move(wave,20,0)
  wave.inside={position={x=0,y=0},tick=tick,slots=wave.slots}
  -- Its centre is in, and more than a fifth of its front still queues before the hole: it pushes on, for 600 ticks at most.
  local members=wave.group.members
  local rest=math.floor(#members/5)
  for i=1,rest+1 do members[i].position={x=-6,y=3} end
  assert(#members>=5 and not orders.fallen(wave,tick+600),'it goes on while its front still comes through the hole')
  assert(orders.fallen(wave,tick+601),'it pushes for ever for those who do not come')
  members[1].position={x=6,y=3}
  assert(orders.fallen(wave,tick+60),'a few who are late hold the whole wave')
  move(wave,20,0)
  tick=tick+60
  game.tick=tick
  waves.poll(tick,{})
  assert(wave.group.command.type==C.go_to_location and wave.group.command.distraction==D.by_damage and wave.searched==1,'it goes on with an attack on nothing')
  wave=inside()
  wave.inside,wave.phase,wave.track=nil,'breach',{{x=20,y=0}}
  wave.steps,wave.step={{type='attack_area',destination={x=32,y=0},radius=16,strike=true,blind=true}},1
  assert(not orders.fallen(wave,tick))
  gun(-20,0)
  wave.razed={id=1,position={x=20,y=0},seen=tick}
  assert(orders.fallen(wave,tick)==2,'round the end of the line it pushes on at nothing')
  -- One that is inside as its order ends, and knows of nothing: the same.
  wave=inside()
  wave.phase='breach'
  wave.breach,wave.target={point={x=0,y=0},from={x=-60,y=0},type='wall',near={},done={}},{kind='breach'}
  local step=done(wave)
  assert(step.type=='go_to' and wave.searched==1 and not wave.breach,'it attacks an area for want of a target')
  -- What it knows it pushes at.
  wave=inside()
  wave.phase='breach'
  wave.breach,wave.target={point={x=0,y=0},from={x=-60,y=0},type='wall',near={},done={}},{kind='breach'}
  base.book.cards={card(building('furnace','stone-furnace',50,0))}
  step=done(wave)
  assert(wave.breach and step.type=='attack_area' and step.destination.x==50 and not step.blind)
  -- And the other push at a hole: a wave outside with nothing left goes in to look.
  wave=inside()
  wave.inside=nil
  move(wave,-10,0)
  base.book.breaches={{position={x=0,y=0},tick=tick,type='wall',near={}}}
  done(wave)
  assert(wave.phase=='breach' and wave.steps[#wave.steps].blind)
end
print('PASS a push at nothing ends once the wave is in')
