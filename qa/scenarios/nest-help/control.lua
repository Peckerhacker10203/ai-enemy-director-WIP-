-- What an attack on a nest calls out in the engine (update 0.33, topic E).
--   help       a car that keeps shooting at a nest without units is met by the units of
--              another base, which walk home and are free again after the fight
--   home-wave  a small wave that gathers at the nest fights the car, walks back and waits on
--   shelled    an artillery turret shells the nest from out of its sight, and the next wave
--              of the base attacks the turret
--   siege      the turret shells the nests of two bases for five minutes, and is silent then: which
--              bases have it as a target, and for how long after its last shell
--   siege-waves, siege-gone  waves against that turret, and a turret that is taken away
--   away-*     a character or a tank attacks a nest for long, while another base, too far off to help
--              and within reach of a messenger, knows a building of the factory. The bank holds less
--              than a whole wave asks for and earns nothing. More than ten seconds into the attack the other base
--              buys what the bank pays, and that leaves as soon as it has hatched. away-quiet is the same
--              without the attack: nobody buys and nobody leaves
--   day        with attacks at night only a wave large enough to leave waits at its nest by day. A character
--              comes near and shoots at nobody: the wave goes for it, waits on once it is gone, in one
--              piece, and leaves when it gets dark. The bank is empty: no bought clutch joins it meanwhile
-- The shots of car, character and tank are damage by script with them as the cause, and so are those of the
-- turret at a nest that it leaves alone. Everything the enemy does
-- is the product's and the engine's.
local engagements=require('field.engagements')
local bases=require('field.bases')
local intelligence=require('field.intelligence')
local recruitment=require('field.recruitment')
local adoption=require('campaign.wave_adoption')
local waves=require('campaign.waves')
local night=require('campaign.night')
local wave_registry=require('campaign.wave_registry')

local O={x=700,y=0}
local variants={}

local function at(x,y) return {x=O.x+x,y=O.y+y} end
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function build(name,p,force)
  return (assert(game.surfaces.nauvis.create_entity{name=name,position=p,force=force,raise_built=true},'could not place '..name))
end

local function biters(p,count)
  local list={}
  for i=1,count do
    local spot=assert(game.surfaces.nauvis.find_non_colliding_position('small-biter',{p.x+6,p.y+i%5},12,.5))
    list[i]=build('small-biter',spot,'enemy')
  end
  return list
end

-- An attack group of small biters that the product adopts as a wave of the base there.
local function send(p,units,count,tick)
  local group=game.surfaces.nauvis.create_unit_group{position=p,force='enemy'}
  for _,u in ipairs(biters(units,count)) do group.add_member(u) end
  local eligible=adoption.eligible
  adoption.eligible=function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible=eligible
  return (assert(wave_registry.state().records[group.unique_id],'the product did not adopt the group'))
end

-- The units that stand with the nest, which hatches more all the time, are gone.
local function strip(nest,kept)
  for _,u in ipairs(nest.surface.find_entities_filtered{position=nest.position,radius=30,type='unit',force='enemy'}) do
    if u.commandable.spawner==nest and not kept[u.unit_number] then u.destroy() end
  end
end

local function prepare()
  local s=game.surfaces.nauvis
  for x=-64,320,64 do s.request_to_generate_chunks(at(x,0),3) end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={at(-96,-72),at(352,72)}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do if e.valid then e.destroy() end end
  local tiles={}
  for x=-96,351 do for y=-72,71 do tiles[#tiles+1]={name='grass-1',position=at(x,y)} end end
  s.set_tiles(tiles)
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  -- The Director's first attack waits for nobody to learn how turrets are made.
  game.forces.player.recipes['gun-turret'].enabled=true
end

-- The attacker, a car where nothing else is said, stands 34 tiles from the nest, where the nest
-- still sees it, and shoots at it once a second. The units at the nest do not see it.
local function shoot(q,tick)
  if not q.car or q.calm or (tick-q.first)%60~=0 then return end
  q.nest.health=q.nest.max_health
  q.nest.damage(5,game.forces.player,'physical',q.car)
end

local function begin_fight(q,tick,attacker)
  q.car,q.first=build(attacker or 'car',at(0,34),'player'),tick
end

-- help ----------------------------------------------------------------------
local help={}
variants.help=help

function help.setup(q)
  q.nest=build('biter-spawner',at(0,0),'enemy')
  q.donors,q.team={},{}
  for i,p in ipairs{{44,0},{52,18},{60,-12},{70,6}} do q.donors[i]=build('biter-spawner',at(p[1],p[2]),'enemy') end
end

function help.update(q,tick)
  strip(q.nest,{})
  local s=engagements.state()
  -- The nests hatch their own units first.
  if tick==q.start+1800 then begin_fight(q,tick) end
  for id,party in pairs(s.helpers or {}) do
    q.parties=q.parties or {}
    q.parties[id]=true
    q.sent=q.sent or {tick=tick-q.first,units=0}
    if not q.known or not q.known[id] then
      q.known=q.known or {}
      q.known[id]=true
      q.sent.units=q.sent.units+#party.group.members
      for _,u in ipairs(party.group.members) do q.team[#q.team+1]={unit=u,nest=party.nest} end
      assert(party.group.command and party.group.command.type==defines.command.attack_area,'the helpers got no attack')
    end
  end
  if q.car and q.hitter and not q.met then
    q.met=tick-q.first
    assert(q.met<=600,'the car was met after '..q.met..' ticks')
  end
  -- The fight goes on for ten seconds after the helpers came, then the car is gone.
  if q.met and q.car and tick>=q.first+q.met+600 then
    assert(next(s.helpers),'the helpers left in the middle of the fight')
    q.car.destroy()
    q.car,q.over=nil,tick
  end
  if not q.over then return end
  if next(s.helpers) then return end
  q.home=q.home or tick-q.over
  -- All parties ended: the units that live are no party's and in no group, stand at their
  -- nest before long, and none was left with an order to stand. A nest can call those that
  -- are bound to it again, and the engine binds each to one of the donors, which stand close together; it takes the others
  -- for its groups. One that a new party took meanwhile, as a scouting
  -- trip, serves that.
  local lives,free,called=0,0,0
  for _,row in ipairs(q.team) do
    local u=row.unit
    local party=u.valid and recruitment.pledged(u.unit_number)
    if party then
      assert(party.started>=q.over and party.group.valid and u.commandable.parent_group==party.group,'a unit is pledged to a party that ended')
    elseif u.valid then
      local command=u.commandable.command
      assert(not (command and command.type==defines.command.stop),'a helper was left standing')
      lives=lives+1
      if distance(u.position,row.nest.position)<=24 and not u.commandable.parent_group then free=free+1 end
      for _,nest in ipairs(q.donors) do
        if recruitment.eligible(u,nest) then called=called+1 break end
      end
    end
  end
  if free<lives or 2*called<lives then return end
  local director,counts=storage.fed_director,storage.fed_funnel
  assert(director.spent==0 and not next(director.booked),'the help was booked')
  assert(counts.help_calls>=1 and counts.help_donors>=2 and counts.help_donors<=4 and counts.helpers_sent==q.sent.units
    and q.sent.units>=6 and q.sent.units<=16,'the counts of the help')
  return {first_sent=q.sent.tick,units=q.sent.units,donors=counts.help_donors,met=q.met,home=q.home,free=free,callable=called,calls=counts.help_calls}
end

-- home-wave -----------------------------------------------------------------
local home={}
variants['home-wave']=home

function home.setup(q)
  q.nest=build('biter-spawner',at(0,0),'enemy')
  q.lab,q.orders=build('lab',at(300,0),'player'),0
end

function home.completed(q,event)
  if q.wave and event.unit_number==q.wave.id then q.orders=q.orders+1 end
end

function home.update(q,tick)
  strip(q.nest,q.wave and q.wave.members or {})
  if tick==q.start+120 then
    q.wave=send(at(6,-6),at(0,-6),6,tick)
    assert(q.wave.phase=='gathering','a small wave does not wait')
    intelligence.impact(engagements.state(),q.nest,q.lab,tick)
    q.gathers=q.wave.gathers
  end
  if tick==q.start+240 then begin_fight(q,tick) end
  local wave=q.wave
  if not wave then return end
  assert(wave.group.valid and wave_registry.state().records[wave.id],'the wave is gone: '..wave.phase..' '..serpent.line(storage.fed_waves.released))
  -- On its rounds between the nests the wave may see the car and bite before the base calls it, which takes two seconds.
  if q.car and q.hitter and not q.met and (wave.phase=='defending' or tick-q.first>600) then
    q.met=tick-q.first
    assert(wave.phase=='defending' and q.met<=600,'the car was met after '..q.met..' ticks in phase '..wave.phase)
    q.met_orders=q.orders
  end
  if q.met and q.car and tick>=q.first+q.met+600 then
    assert(wave.phase=='defending','the wave left in the middle of the fight')
    q.car.destroy()
    q.car,q.over,q.before=nil,tick,q.orders
  end
  if not q.over then return end
  if wave.phase=='defending' then
    if not wave.defense.base then q.back=q.back or tick-q.over end
    return
  end
  if not q.waits then
    q.waits,q.idle=tick-q.over,q.orders-q.before
    assert(wave.phase=='gathering' and wave.gathers==q.gathers,'the wave does not wait on: '..wave.phase)
    assert(distance(wave.group.position,wave.defense.post)<=20,'the wave waits elsewhere')
    -- Its wait is over: it is sent as if nothing had been.
    wave.gathers=tick-3*3600
    return
  end
  if wave.phase=='gathering' then return end
  local event=wave.early and wave.early[1] or storage.fed_wave_log[1].events[1]
  assert(event.what=='defend' and event.tick>=q.first,'the log lacks the call')
  assert(storage.fed_funnel.help_waves==1 and storage.fed_director.spent==0)
  return {met=q.met,orders_to_fight=q.met_orders,orders_in_fight=q.before-q.met_orders,orders_after=q.idle,back=q.back,waits=q.waits,
    phase=wave.phase}
end

-- shelled -------------------------------------------------------------------
local shelled={}
variants.shelled=shelled

local function artillery(q)
  q.nest=build('biter-spawner',at(0,0),'enemy')
  q.gun=build('artillery-turret',at(150,0),'player')
  assert(q.gun.insert{name='artillery-shell',count=10}>0)
  -- A shell of full force destroys the nest.
  game.forces.player.set_ammo_damage_modifier('artillery-shell',-.95)
  game.forces.player.chart(q.nest.surface,{at(-64,-72),at(224,72)})
end

function shelled.setup(q) artillery(q) end

function shelled.update(q,tick)
  strip(q.nest,{})
  local base=bases.of(engagements.state(),q.nest)
  local book=base and base.book
  if q.shot and not q.card then
    assert(book and #book.cards==1,'a shell filed '..(book and #book.cards or 'no')..' cards')
    local card=book.cards[1]
    assert(card.id==q.gun.unit_number and card.kind=='artillery-turret' and distance(card.position,q.gun.position)<.1 and card.purpose_rank==5,
      'the card is not the gun')
    q.card=tick-q.start
    q.gun.get_inventory(defines.inventory.artillery_turret_ammo).clear()
  end
  if not q.card then return end
  if not q.wave then
    -- A wave of full size is sent at once.
    q.wave=send(at(-20,-6),at(-26,-6),14,tick)
    assert(q.wave.target and q.wave.target.card and q.wave.target.card.id==q.gun.unit_number,'the next wave has another target')
  end
  if not q.hitter then return end
  return {shot=q.shot,card=q.card,gun_attacked=tick-q.start}
end

-- siege ---------------------------------------------------------------------
-- KEPT is the time the bases go by a gun that fell silent (field/intelligence.lua); the last shell
-- they noted may be 600 ticks older than the last one.
local SHELLED,KEPT,NOTED=18000,36000,600
local siege={limit=60000}
variants.siege=siege

local function besiege(q)
  artillery(q)
  -- A base of its own: farther than 32 tiles from the first one.
  q.second=build('biter-spawner',at(0,60),'enemy')
  for _,y in ipairs{-6,6} do assert(build('gun-turret',at(140,y),'player').insert{name='firearm-magazine',count=50}>0) end
  q.gun_id=q.gun.unit_number
  q.shells,q.hits,q.most={},{},0
end

function siege.setup(q) besiege(q) end

local function besieged(q,nest,tick)
  nest.health=nest.max_health
  q.shot,q.last=q.shot or tick,tick
  q.hits[nest.unit_number]=tick
  local row=bases.of(engagements.state(),nest)
  if row then q.shells[tostring(row.id)]=(q.shells[tostring(row.id)] or 0)+1 end
end

-- The gun chooses its target itself and may keep to one nest, which every hit restores. A nest without
-- a shell for so long is hit by script with the gun as the cause, as car, character and tank hit theirs.
local function shell_both(q,tick)
  q.gun.insert{name='artillery-shell',count=1}
  if not q.shot then return end
  for _,nest in ipairs{q.nest,q.second} do
    if tick-(q.hits[nest.unit_number] or q.shot)>=NOTED then nest.damage(5,game.forces.player,'physical',q.gun) end
  end
end

-- True when the base holds a card of the gun that shells its nest.
local function holds(q,base)
  for _,card in ipairs(base.book.cards) do
    if card.shelled and card.id==q.gun_id then return true end
  end
  return false
end

local function holders(q)
  local n=0
  for _,base in pairs(engagements.state().bases or {}) do
    if holds(q,base) then n=n+1 end
  end
  return n
end

function siege.update(q,tick)
  strip(q.nest,{})
  strip(q.second,{})
  assert(q.gun.valid and q.nest.valid and q.second.valid,'the gun or a nest is gone')
  if tick%60~=0 then return end
  local n=holders(q)
  q.most=math.max(q.most,n)
  if n>0 then q.card=q.card or tick-q.shot end
  if not q.shot then return end
  if tick-q.shot<SHELLED then
    shell_both(q,tick)
    assert(n>0 or not q.card,'the gun is no target any more while it fires')
    return
  end
  q.gun.get_inventory(defines.inventory.artillery_turret_ammo).clear()
  assert(table_size(q.shells)==2,'the gun shelled '..table_size(q.shells)..' of two bases')
  if n>0 then return end
  assert(q.card,'no base learned of the gun that shells it')
  local kept=tick-q.last
  assert(kept>=KEPT-NOTED,'the gun was forgotten '..kept..' ticks after its last shell')
  return {first=q.shot-q.start,shells=q.shells,card=q.card,holders=q.most,kept=kept}
end

-- siege-waves: one base at a time goes for the gun. While a wave of the first base is on its way to
-- it, one of the second base leaves for something else. When the first base has no wave any more, the
-- next one of the second base takes the gun.
local queued={limit=9000}
variants['siege-waves']=queued

local function at_gun(q,wave) return wave.target~=nil and wave.target.card~=nil and wave.target.card.id==q.gun_id end
local function sent_from(nest,tick)
  local p=nest.position
  return send({x=p.x-20,y=p.y-6},{x=p.x-26,y=p.y-6},14,tick)
end
local function killed(wave)
  for _,u in pairs(wave.members) do if u~=true and u.valid then u.destroy() end end
end
local function on_the_way(wave) return wave_registry.state().records[wave.id]==wave end

function queued.setup(q) besiege(q) end

function queued.update(q,tick)
  strip(q.nest,{})
  strip(q.second,{})
  assert(q.gun.valid and q.nest.valid and q.second.valid,'the gun or a nest is gone')
  if tick%60~=0 then return end
  if not q.over then shell_both(q,tick) end
  if table_size(q.shells)<2 then return end
  if not q.wave then
    q.wave,q.sent=sent_from(q.nest,tick),tick
    assert(at_gun(q,q.wave),'the wave of the shelled base does not go for the gun')
  elseif not q.other then
    q.other=sent_from(q.second,tick)
    assert(on_the_way(q.wave) and at_gun(q,q.wave),'the first wave has turned away from the gun')
    assert(not at_gun(q,q.other),'both bases go for the gun at a time')
    killed(q.wave)
    killed(q.other)
    q.over=tick
  elseif not (on_the_way(q.wave) or on_the_way(q.other)) then
    local last=sent_from(q.second,tick)
    assert(at_gun(q,last),'the first base has no wave, and its neighbour does not take the gun')
    return {shells=q.shells,first=q.sent-q.start,next=tick-q.over}
  end
end

-- siege-gone: the gun is taken away and nobody of the enemy sees it. It stays a target for longer than the
-- 3,600 ticks of before, until a wave comes to its place and finds nothing: then its base forgets it at once.
local QUIET,SEEN=7200,7200
local gone={limit=9000+QUIET+SEEN}
variants['siege-gone']=gone

function gone.setup(q) besiege(q) end

function gone.update(q,tick)
  strip(q.nest,{})
  strip(q.second,{})
  assert(q.nest.valid and q.second.valid,'a nest is gone')
  if tick%60~=0 then return end
  if not q.away then
    shell_both(q,tick)
    if table_size(q.shells)<2 then return end
    assert(holders(q)>0,'no base learned of the gun that shells it')
    q.gun.destroy()
    for _,turret in ipairs(q.nest.surface.find_entities_filtered{type='ammo-turret',force='player'}) do turret.destroy() end
    q.away=tick
  elseif not q.wave then
    assert(holders(q)>0,'the gun was forgotten '..tick-q.away..' ticks after it was taken away, and nobody saw it')
    if tick-q.away<QUIET then return end
    q.wave,q.sent=sent_from(q.nest,tick),tick
    assert(at_gun(q,q.wave),'the wave does not go for the gun that nobody saw gone')
  elseif not holds(q,assert(bases.of(engagements.state(),q.nest))) then
    assert(tick-q.sent>=600,'the gun was forgotten before a wave could be there')
    return {shells=q.shells,quiet=q.sent-q.away,seen=tick-q.sent}
  else
    assert(tick-q.sent<SEEN,'the gun is a target yet, though a wave had the time to see it gone')
  end
end

-- away ----------------------------------------------------------------------
-- On Hard helpers come from up to 96 tiles and messengers go up to 144: the other base lies between.
-- At evolution 0.5 a wave of Hard has 40 slots: the bank must hold 50 credits for it, and 30 for the least clutch
-- while a player is away.
local LEFT_WITHIN,QUIET_FOR,BANK=14400,7200,40
local function away(attacker)
  local variant={limit=LEFT_WITHIN+1800}

  function variant.setup(q)
    q.nest=build('biter-spawner',at(0,0),'enemy')
    q.other=build('biter-spawner',at(124,0),'enemy')
    for _,y in ipairs{-12,12} do build('biter-spawner',at(124,y),'enemy') end
    q.lab=build('lab',at(320,0),'player')
    game.map_settings.pollution.enabled=false
    game.forces.enemy.set_evolution_factor(.5,q.nest.surface)
  end

  function variant.update(q,tick)
    strip(q.nest,{})
    -- The nests hatch their own units first.
    if tick==q.start+1200 then
      local state=storage.fed_director
      intelligence.impact(engagements.state(),q.other,q.lab,tick)
      state.maturity=100
      state.credits=BANK
      q.full=tick
      if attacker then begin_fight(q,tick,attacker) end
    end
    if not q.full or tick%60~=0 then return end
    local own=bases.of(engagements.state(),q.nest)
    local other=assert(bases.of(engagements.state(),q.other),'the other base is not registered')
    assert(own~=other,'both nests are one base')
    assert(not next(engagements.state().helpers or {}),'the other base helps, it lies too near')
    local cycle=storage.fed_cycle or {bases={}}
    local row=cycle.bases[other.id]
    if row and row.clutch then
      q.bought=q.bought or tick
      if row.clutch.ready then q.ready=q.ready or tick end
    end
    for _,wave in pairs(wave_registry.state().records) do
      -- One that gathers or waits at the base has a record too.
      if wave.base==other.id and wave.phase~='gathering' then
        assert(attacker,'a wave left the other base though nobody was away')
        assert(q.car.valid,'the attacker is gone')
        assert(cycle.struck and cycle.struck-q.first>600 and cycle.struck-q.first<=900,'the bases were not told to strike in time')
        assert(q.bought and q.bought-cycle.struck<=300,'the bank did not buy at once')
        assert(not q.ready or tick-q.ready<=180,'the clutch waited at its nests')
        return {attacker=attacker,struck=cycle.struck-q.first,bought=q.bought-q.first,left=tick-q.first,slots=wave.slots,
          credits=storage.fed_director.credits,alarms=engagements.state().alarms}
      end
    end
    if attacker then assert(tick-q.full<LEFT_WITHIN,'no wave left the other base')
    elseif tick-q.full>=QUIET_FOR then
      assert(not q.bought and not cycle.struck and storage.fed_director.credits==BANK,'the other base bought though nobody was away')
      return {attacker='nobody',credits=BANK,owes=row~=nil and row.owed~=nil}
    end
  end

  return variant
end
variants['away-character'],variants['away-tank'],variants['away-quiet']=away('character'),away('tank'),away()

-- day -----------------------------------------------------------------------
-- The scene begins 5,000 ticks before the dark, which begins at 0.35 of a day.
local BEFORE_DARK,SIZE=5000,30
local day={}
variants.day=day

function day.setup(q)
  local s=game.surfaces.nauvis
  s.always_day,s.freeze_daytime=false,false
  s.daytime=(s.dusk+s.evening)/2-BEFORE_DARK/s.ticks_per_day
  assert(night.awaited(s),'it is not day')
  q.nest=build('biter-spawner',at(0,0),'enemy')
  q.lab=build('lab',at(300,0),'player')
  q.calm=true
end

local function living(wave)
  local n,far=0,0
  for _,u in pairs(wave.members) do
    if u.valid then n,far=n+1,math.max(far,distance(u.position,wave.group.position)) end
  end
  return n,far
end

function day.update(q,tick)
  strip(q.nest,q.wave and q.wave.members or {})
  if tick==q.start+120 then
    q.wave=send(at(6,-6),at(0,-6),SIZE,tick)
    intelligence.impact(engagements.state(),q.nest,q.lab,tick)
  end
  local wave=q.wave
  if not wave then return end
  assert(wave.group.valid and wave_registry.state().records[wave.id],'the wave is gone: '..wave.phase..' '..serpent.line(storage.fed_waves.released))
  -- Nobody is near for ten seconds, then the character stands where the wave sees it.
  if tick==q.start+720 then q.car,q.first=build('character',at(0,-22),'player'),tick end
  if q.car and q.hitter and not q.met then q.met=tick-q.first end
  if q.met and q.car and tick>=q.first+q.met+600 then
    q.car.destroy()
    q.car,q.over=nil,tick
  end
  if tick%60~=0 then return end
  if night.awaited(game.surfaces.nauvis) then
    assert(wave.phase=='gathering','the wave is '..wave.phase..' by day')
    if q.car then assert(tick-q.first<1800,'the wave lets a character stand beside it') end
    return
  end
  q.dark=q.dark or tick
  assert(q.over,'nobody went for the character by day')
  if wave.phase=='gathering' then
    assert(tick-q.dark<=300,'the wave waits on in the dark')
    return
  end
  local n,far=living(wave)
  assert(n==SIZE and #wave.group.members==SIZE,'of '..SIZE..' units '..#wave.group.members..' leave, '..n..' live')
  return {met=q.met,waited=q.dark-wave.gathers,left=tick-q.dark,units=n,spread=far,phase=wave.phase}
end

script.on_event(defines.events.on_tick,(function(native)
  return function(event)
    if native then native(event) end
    if not script.test_arg or not game.get_player(1) or event.tick<60 then return end
    local variant=assert(variants[script.test_arg])
    local q=storage.qa_help
    if not q then
      prepare()
      q={start=event.tick}
      storage.qa_help=q
      variant.setup(q)
    end
    if q.done then return end
    if q.car then shoot(q,event.tick) end
    local result=variant.update(q,event.tick)
    if result then
      q.done=true
      log('NEST-HELP '..script.test_arg..' '..helpers.table_to_json(result))
      log('ENEMY-DIRECTOR-PASS nest-help')
      script.finish_test(true)
    end
    assert(event.tick-q.start<(variant.limit or 9000),'nest-help '..script.test_arg..' timed out')
  end
end)(script.get_event_handler(defines.events.on_tick)))

-- The attacker takes no harm and remembers who hit it first; the shells that hit a nest.
script.on_event(defines.events.on_entity_damaged,(function(native)
  return function(event)
    native(event)
    local q=storage.qa_help
    if not q then return end
    local cause=event.cause
    if q.car and event.entity==q.car then
      q.car.health=q.car.max_health
      local group=cause and cause.valid and cause.type=='unit' and cause.commandable.parent_group
      local party=group and (engagements.state().helpers or {})[group.unique_id]
      if party or q.wave and group and group.unique_id==q.wave.id then q.hitter=cause.unit_number end
    elseif q.second and cause==q.gun and (event.entity==q.nest or event.entity==q.second) then besieged(q,event.entity,event.tick)
    elseif q.gun and event.entity==q.nest and cause==q.gun then q.shot=q.shot or event.tick-q.start
    elseif q.gun and event.entity==q.gun and q.wave and q.wave.members[cause.unit_number] then q.hitter=cause.unit_number end
  end
end)(script.get_event_handler(defines.events.on_entity_damaged)))

script.on_event(defines.events.on_ai_command_completed,(function(native)
  return function(event)
    native(event)
    local q=storage.qa_help
    if q and variants[script.test_arg].completed then variants[script.test_arg].completed(q,event) end
  end
end)(script.get_event_handler(defines.events.on_ai_command_completed)))
