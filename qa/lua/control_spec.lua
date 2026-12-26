-- Run with ordinary Lua from the repository root. Only engine services are simulated.
package.path = 'mod/?.lua;' .. package.path
local handlers, filters, nth, init, configure = {}, {}, {}, nil, nil
local rules=dofile('qa/lua/engine_rules.lua')
commands={add_command=function() end}
defines = {events=setmetatable({}, {__index=function(_, k) return k end}),
  entity_status={working=1},
  command={attack=1,go_to_location=2,wander=3},distraction={none=0},
  group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}}
script = {on_init=function(f) init=f end, on_configuration_changed=function(f) configure=f end,
  on_event=function(e,f,...)
    rules.registration(e,f,...)
    local filter=...
    for _,name in ipairs(type(e) == 'table' and e or {e}) do handlers[name],filters[name]=f,filter end
  end, on_nth_tick=function(n,f) nth[n]=f end}
local iface
remote = {add_interface=function(_,i) iface=i end,call=function(_,name) return iface[name]() end}
table_size = function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local gui=dofile('qa/lua/gui_fixture.lua')
local buttons=gui(nil,{})
package.preload['mod-gui']=function() return {get_button_flow=function() return buttons end} end
settings={global={},startup={}}
data={extend=function(_,entries) for _,v in ipairs(entries) do settings.global[v.name]={value=v.default_value} end end}
dofile('mod/settings.lua')
local enemy = {index=2,get_friend=function() return false end,get_cease_fire=function() return false end,
  get_evolution_factor=function() return 0 end}
local surface = {name='nauvis',index=1,count_tiles_filtered=function() return 0 end,count_entities_filtered=function() return 0 end,get_chunks=function() return setmetatable({valid=true},{__call=function() end}) end,get_random_chunk=function() end,find_entities_filtered=function() return {} end,peaceful_mode=false,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end,
  is_chunk_generated=function() return true end,find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}},['laserfence-beam']={collision_mask={layers={player=true}}}},
  get_entity_filtered=function() return {} end,mod_data={['fed-turret-priors']={data={fences={'laserfence-beam'}}}},
  item={['gun-turret']={place_result={name='gun-turret'}}},
  get_recipe_filtered=function() return {['gun-turret']={products={{type='item',name='gun-turret'}}}} end}
prototypes.entity['gun-turret']={type='ammo-turret'}
dofile('qa/lua/roles_fixture.lua').install(prototypes)
local player = {index=1,valid=true,admin=true,display_resolution={width=1920,height=1080},display_scale=1,force={index=1,players={},recipes={['gun-turret']={enabled=false}}},gui={screen=gui(nil,{})}}
local mp = false
game={tick=0,forces={enemy=enemy,player=player.force,neutral={is_chunk_visible=function() return false end}},surfaces={nauvis=surface},map_settings={unit_group={max_unit_group_size=200},path_finder={max_steps_worked_per_tick=1000,max_work_done_per_tick=8000,
  max_clients_to_accept_any_new_request=10,max_clients_to_accept_short_new_request=100}},is_multiplayer=function() return mp end,
  players={player},connected_players={player},get_player=function(i) return i==1 and player end}
local wire, packets, received = {}, {}, {}
helpers={table_to_json=function(m) packets[#packets+1]=m return tostring(#packets) end,
  json_to_table=function(k) return packets[tonumber(k)] end,
  send_udp=function(p,data,index) assert(p==61344) wire[#wire+1]={packets[tonumber(data)],index} end,
  recv_udp=function(i) received[#received+1]=i end}
local function latest(kind,role)
  for i=#wire,1,-1 do local m=wire[i][1]
    if m.kind==kind and (not role or m.role==role) then return m,wire[i][2] end
  end
end
local function last_outcome()
  local rows=storage.fed_recent_decisions or {}
  for i=#rows,1,-1 do if rows[i].event=='outcome' then return rows[i] end end
end
local function step(t)
  for i=game.tick+1,t do game.tick=i
    if handlers.on_tick then handlers.on_tick{tick=i} end
    for n,f in pairs(nth) do if i%n==0 then f{tick=i} end end
  end
end
local function deliver(m,origin,port)
  handlers.on_udp_packet_received{tick=game.tick,payload=helpers.table_to_json(m),
    player_index=origin or 1,source_port=port or 61344}
end
local function ready(h)
  return {v=1,kind='ready',status='ready',world=h.world,worldId='world-abc',boot=h.boot,session='session-A',
    challenge=h.challenge,roles={tactic='ready',operation='ready'}}
end
local nonce_seq=0
local function prove(h)
  nonce_seq=nonce_seq+1
  local challenge=string.format('%032x',nonce_seq)
  deliver{v=1,kind='challenge',world=h.world,boot=h.boot,challenge=challenge}
  local echo=latest('hello')
  assert(echo.challenge==challenge and echo.open,'runtime did not confirm host nonce')
  return echo
end
local function load_control()
  for _,name in ipairs{
    'campaign.map_rules', 'campaign.wave_budget', 'campaign.operation_planner',
    'inference.map_session', 'field.contact_map', 'field.recruitment', 'field.squad_orders',
    'field.engagements', 'interface.director_panel', 'interface.support_report'
  } do
    package.loaded[name]=nil
  end
  dofile('mod/control.lua')
end
local function setup()
  storage={}
  game.tick=0
  wire={}
  load_control()
  init()
end
setup()
-- The first initialization of a map lends the engine the budget for its search for ways.
assert(game.map_settings.path_finder.max_steps_worked_per_tick==5000,'a new map did not get the search budget')
local notice=assert(player.gui.screen.enemy_director_notice,'first initialization did not show the player notice')
assert(player.opened~=notice, 'automatic notice took keyboard focus')
handlers.on_player_joined_game{player_index=1}
assert(player.gui.screen.enemy_director_notice==notice, 'join duplicated the notice')
local function click(index,element) handlers.on_gui_click{player_index=index,element=element} end
click(1,notice.actions.later)
assert(not player.gui.screen.enemy_director_notice,'player could not defer reading')
handlers.on_player_joined_game{player_index=1}
notice=assert(player.gui.screen.enemy_director_notice,'deferring was recorded as acknowledgment')
click(1,notice.actions.read)
assert(not player.gui.screen.enemy_director_notice,'acknowledgment left the notice open')
-- A map that is new to the mod waits with the first attack; a save from before 0.40, which does not
-- know the wait, goes on as it was.
assert(storage.fed_director.unarmed==true,'a new map waits for no turret')
storage.fed_director.unarmed=nil
-- A save of 0.41 has no marks yet (campaign/adaptation).
storage.fed_adaptation={leaving={},queue={{tick=0,rows={}}},asked={},exchanged={},hatched={}}
configure()
assert(storage.fed_adaptation.marks and not storage.fed_adaptation.queue,'the state of 0.41 was not taken over')
handlers.on_player_joined_game{player_index=1}
assert(not player.gui.screen.enemy_director_notice,'acknowledged notice reappeared after configuration or rejoin')
assert(storage.fed_director.unarmed==nil,'an old save waits with its next attack')
click(1,buttons.enemy_director_open)
click(1,assert(player.gui.screen.enemy_director_panel.titlebar.notice, 'notice link missing from title bar'))
notice=assert(player.gui.screen.enemy_director_notice,'first player could not reopen notice')
click(1,notice.actions.read)
local guest={index=2,valid=true,admin=false,force=player.force,force_index=1,gui={screen=gui(nil,{},2)}}
local original=game.get_player
game.get_player=function(i) return i==2 and guest or original(i) end
handlers.on_player_joined_game{player_index=2}
local guest_notice=assert(guest.gui.screen.enemy_director_notice,'guest failed to receive own notice')
click(1,guest_notice.actions.read)
assert(guest.gui.screen.enemy_director_notice,'host acknowledged notice for guest')
click(2,guest_notice.actions.read)
handlers.on_player_joined_game{player_index=2}
assert(not guest.gui.screen.enemy_director_notice,'acknowledged guest asked again')
do
  -- A player who leaves takes the line at the animal under his mouse with him.
  local line={valid=true}
  line.destroy=function() line.valid=false end
  storage.fed_resistance_hints={line}
  handlers.on_player_left_game{player_index=1}
  assert(not line.valid and not storage.fed_resistance_hints[1],'the line of a player who left stays')
end
handlers.on_player_removed{player_index=2,name=defines.events.on_player_removed}
handlers.on_player_joined_game{player_index=2}
assert(guest.gui.screen.enemy_director_notice,'reused player index inherited old acknowledgment')
game.get_player=original
assert(#wire==0,'models contacted before gameplay')
step(1)
local h, index = latest('hello')
assert(h and index==1,'missing first simulation tick singleplayer handshake')
assert(h.open and h.world=='new')
deliver(ready(h),0)
assert(iface.status().status=='waiting','accepted UDP input from wrong instance')
deliver(ready(h),1,61346)
assert(iface.status().status=='waiting','accepted wrong service port')
deliver(ready(h))
assert(iface.status().status=='waiting','unproven host handshake activated map')
h=prove(h)
deliver(ready(h))
assert(iface.status().status=='ready','live role readiness unavailable')
assert(storage.fed_wave_log and storage.fed_trail_log,'a new world has no wave or trail log')
assert(#iface.status().wave_log.waves==0 and #iface.status().wave_log.trails==0,'the status lacks the wave and trail log')
handlers.on_gui_click{player_index=1,element=buttons.enemy_director_open}
local panel=assert(player.gui.screen.enemy_director_panel)
-- The chosen tab through the real wiring.
local function tab(name)
  local pane=player.gui.screen.enemy_director_panel.body.pane
  pane.selected_tab_index=({overview=1,settings=2,resistances=3,help=4})[name]
  handlers.on_gui_selected_tab_changed{player_index=1,element=pane}
  return pane[name].content
end
local toggle=tab('settings').behaviour['fed-native-map-pacing'].box
assert(toggle.enabled and not toggle.state)
toggle.state=true
handlers.on_gui_checked_state_changed{player_index=1,element=toggle}
assert(iface.status().native_map_pacing,'admin could not enable native map pacing')
player.admin=false
handlers.on_player_demoted{player_index=1}
assert(not toggle.enabled and toggle.tooltip)
toggle.state=false
handlers.on_gui_checked_state_changed{player_index=1,element=toggle}
assert(toggle.state and iface.status().native_map_pacing,'non-admin changed native map pacing')
player.admin=true
-- A window of another shape, open in an older save, is built anew as the save loads.
panel.tags={}
configure()
assert(not panel.valid,'the old window stayed')
panel=assert(player.gui.screen.enemy_director_panel)
toggle=tab('settings').behaviour['fed-native-map-pacing'].box
assert(toggle.enabled and toggle.state,'the new window lost the current map pacing')
toggle.state=false
handlers.on_gui_checked_state_changed{player_index=1,element=toggle}
do
  local rows=tab('resistances').rows
  rows.easy_1.text='40'
  handlers.on_gui_text_changed{player_index=1,element=rows.easy_1,text='40',tick=game.tick}
  assert(iface.status().resistances.easy[1]==25,'a number was stored while it is typed')
  handlers.on_gui_confirmed{player_index=1,element=rows.easy_1,tick=game.tick}
  assert(iface.status().resistances.easy[1]==40,'the field set nothing')
  -- A change in the game's own menu shows in the open window.
  settings.global['fed-resistance-easy-1'].value=25
  handlers.on_runtime_mod_setting_changed{setting='fed-resistance-easy-1',player_index=1}
  assert(rows.easy_1.text=='25','the window missed the change in the menu')
end
do
  local help=tab('help')
  assert(help.model.row.title.caption[1]=='fed-panel.model-ready','the window does not show the state of the model')
  local before=#wire
  handlers.on_gui_click{player_index=1,element=help.check}
  assert(#wire==before+1 and wire[#wire][1].kind=='hello','the connection check did not ask the host for its state')
  assert(storage.fed_panel_tabs[1]=='help')
  handlers.on_player_removed{player_index=1,name=defines.events.on_player_removed}
  assert(storage.fed_panel_tabs[1]==nil,'a removed player left the chosen tab to the next one')
end
local live=dofile('qa/lua/live_object.lua')
local nest=live('LuaEntity',{unit_number=1,valid=true,name='biter-spawner',type='unit-spawner',active=true,prototype={},
  surface=surface,surface_index=1,position={x=0,y=0},force=enemy})
local function radar(id,x)
  return live('LuaEntity',{unit_number=id,valid=true,type='radar',name='radar',health=250,destructible=true,
    position={x=x,y=0},surface=surface,surface_index=1,force={index=3,players={{}}}})
end
local targets={radar(101,21),radar(102,29)}
local units={}
for i=1,12 do units[i]=live('LuaEntity',{valid=true,type='unit',name='small-biter',unit_number=i+10,force=enemy,active=true,
  commandable={spawner=nest,set_command=function() end},ai_settings={join_attacks=true},surface=surface,surface_index=1,position={x=2,y=0},
  prototype={speed=0.2,vision_distance=30,attack_parameters={range=1,cooldown=0},collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}}}) end
local cars={}
surface.find_entities_filtered=function(q)
  if q.type=='radar' then return targets elseif q.type=='unit' then return units elseif q.type=='car' then return cars end
  return {}
end
local group
local formed=16
surface.create_unit_group=function(q)
  formed=formed+1
  group=live('LuaCommandable',{unique_id=formed,valid=true,is_script_driven=true,members={},surface=surface,surface_index=1,force=enemy,position=q.position},
    {unique_id=true})
  local made=group
  made.add_member=function(u) u.commandable.parent_group=made made.members[#made.members+1]=u end
  made.set_command=function(c) made.command=c end
  made.destroy=function() made.valid=false end
  group.start_moving=function() end
  return group
end
handlers.on_entity_spawned{tick=1,spawner=nest}
-- Every attack is a commanded wave; an attack on a nest is answered by code at once
-- (spec 5.9.3). A character standing at the nest hits it twice.
local attacker=radar(102,12)
attacker.type,attacker.name='character','character'
local function strike(tick,hp)
  game.tick=tick
  handlers.on_entity_damaged{tick=tick,entity=nest,cause=attacker,final_damage_amount=9,final_health=hp}
end
nest.health=200
settings.global['fed-difficulty'].value='hard'
handlers.on_runtime_mod_setting_changed{setting='fed-difficulty',player_index=1}
step(600)
local credits=iface.status().credits
strike(601,191) strike(610,182)
step(615)
assert(not group,'a defense was decided outside its phase')
step(630)
assert(group and group.command.target==attacker and #group.members==6 and iface.status().credits==credits
  and iface.status().active_fronts==1,'the nest was not defended at once, or the defense was not booked, or it was paid')
assert(iface.status().operation_count==1 and not latest('observe','operation'),'a model was asked about the attack')
require('campaign.resistance').mark(units[2],'laser',50)
handlers.on_entity_died{tick=game.tick,entity=units[2]}
assert(not storage.fed_adaptation.marks[units[2].unit_number],'the mark of a dead animal stays')
-- Every player defense that dies reaches the reconnaissance parties.
do
  local missions=require('field.missions')
  local defense_died,seen=missions.defense_died,{}
  missions.defense_died=function(s,event)
    assert(s==storage.fed_combat)
    seen[event.entity.type]=true
  end
  -- One that a mod took away before the Director heard of its death asks nobody anything.
  handlers.on_entity_died{tick=game.tick,entity=setmetatable({valid=false},{__index=function(_,key) error('a dead entity was asked for '..key) end})}
  assert(next(seen)==nil)
  local passes={}
  for _,row in ipairs(filters.on_entity_died) do passes[row.type or row.name]=row.filter=='type' end
  for _,kind in ipairs{'turret','ammo-turret','electric-turret','fluid-turret','wall','gate'} do
    assert(passes[kind],kind..' deaths are filtered out')
    handlers.on_entity_died{tick=game.tick,entity={type=kind,valid=true,force=player.force,force_index=1,surface=surface,surface_index=1,position={x=900,y=900}}}
    assert(seen[kind],'the death of a '..kind..' did not reach the parties')
  end
  missions.defense_died=defense_died
end
-- Every hit on a unit reaches the waves' notes.
do
  local wave_notes=require('campaign.wave_notes')
  local hit,seen=wave_notes.hit,nil
  wave_notes.hit=function(event) seen=event end
  local event={tick=game.tick,entity=units[1],final_damage_amount=1,original_damage_amount=2,final_health=9}
  handlers.on_entity_damaged(event)
  assert(seen==event,'a hit on a unit did not reach the waves')
  -- An adapted animal gets back what it resists before anybody else hears of the hit, and whatever the rules are now.
  local resistance=require('campaign.resistance')
  local u=units[1]
  local name,health,most=u.name,u.health,u.max_health
  u.name,u.health,u.max_health='big-biter',100,100
  resistance.mark(u,'laser',90)
  local function laser(damage)
    u.health=math.max(0,u.health-damage)
    seen=nil
    handlers.on_entity_damaged{tick=game.tick,entity=u,damage_type={name='laser'},final_damage_amount=damage,original_damage_amount=damage,final_health=u.health}
  end
  laser(500)
  assert(math.abs(seen.final_damage_amount-50)<1e-6 and math.abs(seen.final_health-50)<1e-6 and math.abs(u.health-50)<1e-6,
    'the waves hear of a deadly hit, or the animal died of it')
  local map=storage.enemy_director
  map.enabled=false
  require('campaign.map_rules').init()
  laser(100)
  assert(not seen and math.abs(u.health-40)<1e-6,'an adapted animal is a plain one with the map switched off')
  map.enabled=true
  require('campaign.map_rules').init()
  -- Another mod took the entity away in the same event.
  handlers.on_entity_damaged{tick=game.tick,entity={valid=false},damage_type={name='laser'},final_damage_amount=1,original_damage_amount=1,final_health=1}
  u.name,u.health,u.max_health=name,health,most
  wave_notes.hit=hit
end
-- A native patrol under turret fire keeps its order, and no model is asked
-- (spec 5.9.3).
do
  local gun={unit_number=301,valid=true,type='ammo-turret',name='gun-turret',surface=surface,surface_index=1,force=player.force,force_index=1,health=400,
    destructible=true,position={x=14,y=0},prototype={name='gun-turret',type='ammo-turret',attack_parameters={range=18}}}
  local patrol=units[12]
  local before,own=#wire,patrol.commandable.parent_group
  patrol.commandable.parent_group,patrol.health=nil,9
  surface.entity_prototype_collides=function() return false end
  handlers.on_entity_damaged{tick=game.tick,entity=patrol,cause=gun,final_damage_amount=5,final_health=4}
  step(game.tick+30)
  for i=before+1,#wire do assert(wire[i][1].role~='tactic','a native patrol under fire asked a model') end
  patrol.commandable.parent_group,patrol.health=own,nil
  surface.entity_prototype_collides=nil
end
-- Every hit on anything else reaches the waves' focus watch.
do
  local wave_watch=require('campaign.wave_watch')
  local hit,seen=wave_watch.hit,nil
  wave_watch.hit=function(event) seen=event end
  local event={tick=game.tick,cause=units[1],entity=attacker,final_damage_amount=7,final_health=243}
  handlers.on_entity_damaged(event)
  assert(seen==event,'a hit on a player entity did not reach the focus watch')
  wave_watch.hit=hit
end
assert(iface.status().combat.paid_objective_hits==1,'confirmed paid hit missing from campaign ledger')
assert(iface.status().funnel.paid_objective_hits==1,'confirmed paid hit missing from the funnel')
assert(iface.status().funnel.by_kind.paid_objective_hits.defend==1,'a defense hit did not count as defend')
attacker.valid=false
step(780)
local mission=assert(storage.fed_campaign_orders[1])
assert(mission.selected=='defend:1:102' and mission.group==tostring(group.unique_id))
local ended=assert(last_outcome(),'missing observed group outcome')
assert(ended.outcome=='success' and ended.mission=='defend' and ended.summary:find('7.0 damage',1,true))
assert(mission.recruits>0 and mission.finished==ended.tick and mission.outcome=='success' and mission.mission=='defend')
assert(ended.summary:find('1 observed recruit deaths') and ended.summary:find('no confirmed kill'),'unsupported combat outcome')
assert(ended.summary:find('character'),'missing defended attacker evidence')
settings.global['fed-game-port'].value=61347
handlers.on_runtime_mod_setting_changed{setting='fed-game-port'}
step(781)
local reopened=latest('hello')
assert(reopened.boot~=h.boot and reopened.replyPort==61347)
deliver(ready(h))
assert(iface.status().status=='waiting','stale handshake survived settings change')
local second=ready(prove(reopened))
second.session='session-B'
deliver(second)
assert(iface.status().status=='ready')
-- Existing group orders survive a save reload. Old
-- choices and role confirmations cannot reactivate the previous session.
load_control()
step(782)
local reloaded=latest('hello')
assert(reloaded.open and reloaded.boot~=reopened.boot)
deliver(second)
assert(iface.status().status=='waiting')
game.simulation={}
local prior=#wire
step(1035)
assert(#wire==prior,'menu simulation contacted service')
game.simulation=nil
mp=true
setup()
step(1)
local mh,mi=latest('hello')
assert(mh and mi==0,'multiplayer did not address server exclusively')
settings.global['fed-reference-mode'].value=true
setup()
step(90)
assert(not latest('hello') and iface.status().status=='reference')
settings.global['fed-map-enabled'].value=false
setup()
step(90)
assert(not latest('hello') and iface.status().status=='disabled')

mp=false
settings.global['fed-map-enabled'].value=true
settings.global['fed-reference-mode'].value=false
for _,u in ipairs(units) do u.commandable.parent_group=nil end
group=nil
print('PASS normal mod lifecycle, operational defense and host addressing')

-- Follow a scout through the actual callbacks, including the combat damage callback.
for _,u in ipairs(units) do u.commandable.parent_group=nil end
group=nil
setup()
step(1)
deliver(ready(prove(latest('hello'))))
handlers.on_entity_spawned{tick=1,spawner=nest}
-- The empty scout stock keeps the clutch price in reserve (ruling R64); the scout pays the credit above it.
storage.fed_director.recon_credits=3
step(630)
assert(storage.fed_campaign_orders[1].selected:find('^scout:') and not latest('observe','operation'),
  'no scout left on its own, or a model was asked for it')
local trip=assert(storage.fed_combat.missions[group.unique_id])
local field=trip.destination
local miner=radar(401,field.x)
miner.name,miner.type,miner.position='electric-mining-drill','mining-drill',{x=field.x,y=field.y}
miner.status=defines.entity_status.working
local scan=surface.find_entities_filtered
surface.find_entities_filtered=function(q)
  if type(q.type)=='table' and q.position and q.position.x==field.x and q.position.y==field.y then
    for _,kind in ipairs(q.type) do if kind=='mining-drill' then return {miner} end end
  end
  return scan(q)
end
trip.scout.position={x=field.x,y=field.y}
handlers.on_entity_damaged{cause=trip.scout,entity=miner,tick=645,final_damage_amount=2,final_health=248}
step(660)
local book=require('field.bases').book(storage.fed_combat,storage.fed_combat.nests[1].nest)
assert(#book.cards==0 and not storage.fed_combat.nests[1].contacts,'scout report delivered without returning')
trip.scout.position={x=0,y=0}
step(675)
assert(#book.cards==1 and book.cards[1].id==401)
assert(iface.status().active_fronts==0 and iface.status().units_committed==0,'a scout was booked as a front')
assert(storage.fed_director.recon_credits==2 and iface.status().funnel.recon_launched==1,'the scout did not pay a recon credit')
local status=iface.status()
assert(status.recon_credits==2 and status.recon_cap>0 and status.recon_limit>0 and status.active_recon==0
  and type(status.scent_origins)=='number','the status lacks the reconnaissance ledger')
assert(last_outcome().outcome=='success')
assert(iface.status().recent_decisions and #iface.status().recent_decisions>0,'no action history for support')
print('PASS paid scout through the normal planner, physical homecoming and support history')

-- Without a host the colonies do the same (spec 5.9.3): a scout leaves and an attack on a
-- nest is answered.
do
  local saved=settings.global['fed-difficulty'].value
  settings.global['fed-difficulty'].value='hard'
  for _,u in ipairs(units) do u.commandable.parent_group=nil end
  group=nil
  setup()
  step(1)
  handlers.on_entity_spawned{tick=1,spawner=nest}
  storage.fed_director.recon_credits=3
  step(630)
  assert(iface.status().status=='waiting','the scene has a host')
  assert(group and storage.fed_combat.missions[group.unique_id].spec.kind=='scout' and iface.status().active_recon==1,
    'no scout left without a host')
  local scout=group
  attacker.valid=true
  strike(631,191) strike(640,182)
  step(690)
  assert(group~=scout and group.command.target==attacker and iface.status().operation_count==1,
    'no defense left without a host')
  attacker.valid=false
  settings.global['fed-difficulty'].value=saved
end
print('PASS without a host a scout leaves and an attacked nest is defended')

-- A front the ledger refuses to book after its launch keeps running: the
-- refusal is counted by the front's class, and a booked front is not.
do
  local planner,budget,session=require('campaign.operation_planner'),require('campaign.wave_budget'),require('inference.map_session')
  local launch,book,booked=planner.launch,budget.book,session.booked
  local accept=false
  planner.launch=function() return 'front:refused',3,'front' end
  budget.book=function() return accept end
  session.booked=function() end
  step(game.tick+60)
  local funnel=iface.status().funnel
  assert(funnel.bookings_refused==1 and funnel.by_kind.bookings_refused.front==1,'a refused front booking was not counted')
  accept=true
  step(game.tick+60)
  assert(iface.status().funnel.bookings_refused==1,'a booked front was counted as refused')
  planner.launch,budget.book,session.booked=launch,book,booked
end
print('PASS a front booking refused after launch is counted by its class')

-- A base id is never issued twice, also when reference mode began a new registry:
-- other stores keep the ids.
do
  setup()
  handlers.on_entity_spawned{tick=1,spawner=nest}
  local bases=require('field.bases')
  local first=bases.of(storage.fed_combat,nest).id
  for _,on in ipairs{true,false} do
    settings.global['fed-reference-mode'].value=on
    handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  end
  handlers.on_entity_spawned{tick=1,spawner=nest}
  assert(bases.of(storage.fed_combat,nest).id>first,'the id of a base was issued again')
end
print('PASS a base id is issued once')

-- Commanded waves through the real event wiring: the wave layer answers a
-- wave's completion before the party retry, and reference mode (in the
-- setting event) or peaceful mode (at the next 15-tick slot) dissolves every
-- wave in place.
do
  local waves=require('campaign.waves')
  local wave_registry=require('campaign.wave_registry')
  local wave_steps=require('campaign.wave_steps')
  prototypes.mod_data={}
  script.register_on_object_destroyed=function(object) return object.unique_id end
  defines.behavior_result={fail=1,success=2,deleted=3}
  setup()
  local function wave(id)
    local g={unique_id=id,valid=true,members={units[1]},position={x=0,y=0}}
    g.set_command=function(c) g.command=c end
    g.destroy=function() g.valid,g.command=false,nil end
    local w=wave_registry.register(g,nil,game.tick)
    w.steps={{type='go_to',destination={x=-40,y=0},radius=8,distraction='none'},
      {type='go_to',destination={x=-90,y=0},radius=8,distraction='none'}}
    wave_steps.advance(w,game.tick)
    return w,g
  end
  local w,g=wave(901)
  g.command=nil
  handlers.on_ai_command_completed{unit_number=901,result=defines.behavior_result.success,tick=game.tick,was_distracted=false}
  assert(w.step==2 and g.command.destination.x==-90,'a wave completion was not answered in its event')
  assert(iface.status().waves.commanded==1,'the status lacks the commanded waves')
  settings.global['fed-reference-mode'].value=true
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  assert(not g.valid and iface.status().waves.released.reference==1,'reference mode left a wave commanded')
  settings.global['fed-reference-mode'].value=false
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  w,g=wave(902)
  surface.peaceful_mode=true
  step(game.tick+15-game.tick%15)
  assert(not g.valid and iface.status().waves.released.peaceful==1,'peaceful mode left a wave commanded')
  surface.peaceful_mode=false
end
print('PASS commanded waves are answered in their completion event and dissolved by reference or peaceful mode')

-- The budget's pause reaches the Director clutches through the real 15-tick
-- wiring: in every phase 0 the cycle knows whether the budget holds to defense
-- (the grace period), and whether the first attack waits for a turret. Under peaceful mode it is not updated at all, so no clutch goes
-- alone then (ruling WS-6).
do
  setup()
  local cycle=require('campaign.wave_cycle')
  local update,paused=cycle.update,{}
  cycle.update=function(s,tick,rules)
    paused[#paused+1]=tick..' '..tostring(rules.defense_only)
    return update(s,tick,rules)
  end
  assert(storage.fed_director.grace_until>120)
  step(75)
  step(120)
  storage.fed_director.grace_until=game.tick
  step(180)
  local turret=player.force.recipes['gun-turret']
  turret.enabled=true
  step(240)
  turret.enabled=false
  surface.peaceful_mode=true
  step(300)
  surface.peaceful_mode=false
  step(360)
  cycle.update=update
  local got=table.concat(paused,', ')
  assert(got=='60 true, 120 true, 180 true, 240 false, 360 false','the cycle ran at '..got)
end
print('PASS the budget pause reaches the clutches through the real wiring')

-- The bank earns the same with the host on, off, or with a base waiting for it
-- (ruling T37-8), here at a nest in the factory's pollution.
do
  local ground=require('field.open_ground')
  local pollution,leaves=surface.get_pollution,ground.leaves
  surface.get_pollution,ground.leaves=function() return 100 end,function() return true end
  local function earned(case)
    setup()
    require('campaign.wave_budget').cap=function() return 100000 end
    local director=storage.fed_director
    director.credits,director.grace_until=0,100000
    handlers.on_entity_spawned{tick=0,spawner=nest}
    step(1)
    local host=case=='host' and ready(prove(latest('hello')))
    if case=='waiting' then
      local base=require('field.bases').of(storage.fed_combat,nest)
      storage.fed_cycle={bases={[base.id]={waits=0,owed={buyer=1,from={x=0,y=0},last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    end
    for tick=300,18300,300 do
      if host then
        deliver(host)
        host.world=host.worldId
      end
      step(tick)
    end
    assert((storage.fed_link.roles~=nil)==(case=='host'),'the host is not as the case wants it')
    return director.credits
  end
  local off=earned('off')
  assert(off>0,'the bank earned nothing without a host')
  for _,case in ipairs{'host','waiting'} do
    local got=earned(case)
    assert(got==off,string.format('%s: the bank earned %d instead of %d',case,got,off))
  end
  surface.get_pollution,ground.leaves=pollution,leaves
end
print('PASS the bank earns the same with the host on, off and with a base waiting')

-- The pause after a heavy attack (5.2.11) through the real damage event: the
-- buildings hit by the units of a wave that the Director bought, its support
-- group included, hold the budget to defense until the rest is over. A native
-- unit starts no pause, however hard it hits, with bought units in its wave or
-- without, and neither do hits that are no attack: a defender on the attacker at
-- its nest, and a wave on a unit, a character or its own side.
do
  local wave_registry=require('campaign.wave_registry')
  local wave_steps=require('campaign.wave_steps')
  local budget=require('campaign.wave_budget')
  local map_rules=require('campaign.map_rules')
  map_rules.change('fed-difficulty','medium')
  setup()
  storage.fed_director.grace_until=0
  local function group_of(id,unit)
    local g={unique_id=id,valid=true,members={unit},position={x=20,y=0},surface=surface,surface_index=1,force=enemy,state=3}
    g.set_command=function(c) g.command=c end
    g.destroy=function() g.valid,g.command=false,nil end
    unit.commandable.parent_group=g
    return g
  end
  local w=wave_registry.register(group_of(905,units[1]),nil,0)
  storage.fed_waves.groups[906]=w.id
  group_of(906,units[2])
  w.members[units[2].unit_number]=true
  local function paused(tick) return budget.defense_only(storage.fed_director,budget.rules(map_rules.get()),tick) end
  local function building(kind,force)
    return {unit_number=991,valid=true,type=kind,name=kind,health=0,max_health=300,destructible=true,position={x=22,y=0},
      surface=surface,surface_index=1,force=force or player.force,force_index=(force or player.force).index}
  end
  -- Three hits more than a second apart, the last one lethal.
  local function strikes(cause,target,from)
    for i=0,2 do
      handlers.on_entity_damaged{tick=from+100*i,entity=target,cause=cause,final_damage_amount=5,
        original_damage_amount=5,final_health=i==2 and 0 or 250}
    end
    return paused(from+201)
  end
  assert(not strikes(units[1],building('wall'),1000),'a wave of native units started the pause')
  -- The Director bought all but one unit of the wave, and the defenders.
  local native={unit_number=992,valid=true,type='unit',name='small-biter',position={x=20,y=0},surface=surface,surface_index=1,force=enemy,
    commandable={parent_group=w.group}}
  w.members[992]=true
  w.group.members[2]=native
  local brood=storage.fed_brood
  storage.fed_brood={stock={}}
  for i=1,4 do storage.fed_brood.stock[units[i].unit_number]={unit=units[i],origin=nest.unit_number} end
  assert(not strikes(native,building('wall'),1500),'a native unit beside bought ones started the pause')
  assert(not strikes(units[1],building('character'),2000),'a wave started the pause on a character')
  assert(not strikes(units[1],building('turret',enemy),3000),'a wave started the pause on its own side')
  assert(not strikes(units[3],building('wall'),4000),'a unit of no wave started the pause')
  assert(not strikes(units[1],building('mining-drill',{index=8,players={}}),4500),'a wave started the pause on a ruin')
  assert(not strikes(nil,building('wall'),5000),'a hit without a cause started the pause')
  assert(not storage.fed_director.lost,'walls, ruins and what no wave razed count as a loss')
  assert(not strikes(native,building('radar'),5000),'a radar that a native unit razed started the pause')
  assert(storage.fed_director.lost.count==1 and storage.fed_director.lost.tick==5200,'a radar that a wave razed is no loss, or its hits are')
  assert(not w.ruins,'a radar or the ruin of a mod is an outpost')
  assert(strikes(units[1],building('wall'),6000),'a bought unit of a wave started no pause')
  local rest=180+budget.rules(map_rules.get()).recovery_ticks
  assert(storage.fed_director.peak_tick==6200 and paused(6200+rest-1) and not paused(6200+rest),'the pause did not end with its rest')
  assert(strikes(units[2],building('mining-drill'),20000),'a bought unit of a support group started no pause')
  assert(#w.ruins==1 and w.ruins[1].tick==20200 and w.ruins[1].p.x==22,'the wave does not know that it razed a drill')
  -- A defender hits the attacker at its nest it was sent at.
  local s,attacker=storage.fed_combat or require('field.engagements').state(),building('character')
  local guard=units[4]
  local g=group_of(907,guard)
  g.is_script_driven=true
  s.operations[907]={id=907,group=g,kind='defend',nest=nest,target_id=attacker.unit_number,objective_id=attacker.unit_number,
    recruits={[guard.unit_number]=true},hits=0,damage=0,model=true}
  g.command={type=defines.command.attack,target=attacker}
  assert(not strikes(guard,attacker,40000) and s.operations[907].hits==3,'a nest defense started the pause')
  s.operations[907]=nil
  storage.fed_brood=brood
  for i=1,4 do units[i].commandable.parent_group=nil end
  wave_steps.dissolve_all('disabled')
  map_rules.change('fed-difficulty','hard')
end
-- The game tells of a hit on every type that a scan looks for.
do
  local told={turret=true}
  for _,row in ipairs(filters.on_entity_damaged) do
    if row.type then told[row.type]=true end
    if row.filter=='turret' then for _,kind in ipairs(require('compat.weapons').turrets) do told[kind]=true end end
  end
  for _,kind in ipairs(require('compat.weapons').targets) do assert(told[kind],'no event tells of a hit on a '..kind) end
  -- But of none that takes nothing, as the fire of its own turrets on a wall: every row has that condition beside it.
  local rows=filters.on_entity_damaged
  for i=1,#rows,2 do
    local harm=rows[i+1]
    assert(rows[i].mode~='and' and harm and harm.filter=='final-damage-amount' and harm.mode=='and' and harm.comparison=='>' and harm.value==0,
      'a hit without damage is told of for row '..i)
  end
end
print('PASS hits of bought units in a wave pause the budget, those of native units and nest defenders do not')

-- The front watch serves the motion sensors alone, once every 60 ticks, and stands still in the
-- combat test. A save of 0.34 loses its radar contacts as it loads.
do
  local watch=require('interface.front_watch')
  setup()
  storage.fed_watch={feeds={},radar_search={},sensors={},sensor_ids={},cursor=1}
  configure()
  assert(storage.fed_watch.feeds==nil and storage.fed_watch.radar_search==nil,'the contacts stayed in the save')
  local look,calls=watch.tick,{}
  watch.tick=function(tick,enabled) calls[#calls+1]=tick..' '..tostring(enabled) end
  step(120)
  settings.global['fed-reference-mode'].value=true
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  step(180)
  assert(table.concat(calls,', ')=='15 true, 75 true, 135 false','the sensors were read at '..table.concat(calls,', '))
  settings.global['fed-reference-mode'].value=false
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  watch.tick=look
end
print('PASS the motion sensors are read every 60 ticks, outside the combat test')

-- A breach reaches the wave layer through the real wiring (5.2.6): the death
-- event takes player turrets, walls and gates, a turret a wave member kills
-- is queued, and the field work of the next phase 3 gives the witness its move.
do
  local wave_registry=require('campaign.wave_registry')
  local wave_steps=require('campaign.wave_steps')
  defines.command.attack_area=5
  setup()
  local types={}
  for _,row in ipairs(filters.on_entity_died) do types[row.type or row.name]=true end
  for _,kind in ipairs{'unit','unit-spawner','turret','ammo-turret','electric-turret','fluid-turret','wall','gate','electric-pole','generator','solar-panel'} do
    assert(types[kind],'the death event does not take '..kind)
  end
  local g={unique_id=904,valid=true,members={units[1]},position={x=2,y=0},surface=surface,surface_index=1,force=enemy,state=1}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid,g.command=false,nil end
  units[1].commandable.parent_group=g
  local w=wave_registry.register(g,nil,0)
  w.phase,w.sent,w.dispatch_slots='dispatched',true,1
  w.steps={{type='attack_area',destination={x=20,y=0},radius=16,distraction='by_enemy'}}
  wave_steps.advance(w,0)
  handlers.on_entity_died{tick=game.tick,entity={unit_number=989,valid=true,type='electric-pole',name='big-electric-pole',position={x=20,y=0},surface=surface,surface_index=1,force=player.force,force_index=1},cause=units[1]}
  assert(w.cut==game.tick,'the wave does not learn that it felled a pole')
  local gun={unit_number=990,valid=true,type='ammo-turret',name='gun-turret',position={x=20,y=0},surface=surface,surface_index=1,force=player.force,force_index=1}
  handlers.on_entity_died{tick=game.tick,entity=gun,cause=units[1]}
  step(44)
  assert(w.phase=='dispatched','the breach was called outside phase 3')
  step(45)
  -- It forms up 8 tiles before the hole, goes through it, then pushes 32 tiles behind it.
  -- Each leg goes 9.4 tiles past its place (8 and the spread of one unit), so that the
  -- group's centre comes to it.
  local function near(a,b) return math.abs(a-b)<1e-9 end
  assert(w.phase=='breach' and g.command.type==defines.command.go_to_location and near(g.command.destination.x,21.4)
    and near(w.steps[#w.steps-1].destination.x,29.4) and w.steps[#w.steps].type=='attack_area' and w.steps[#w.steps].destination.x==52,
    'the witness did not take its breach move through the real wiring')
  units[1].commandable.parent_group=nil
  wave_steps.dissolve_all('disabled')
end
print('PASS a breach reaches the wave layer through the real wiring')

-- A configuration change retires 0.20 raids, savings and lead counts through
-- the real wiring, before anything else reads them.
do
  setup()
  local raid={unique_id=950,valid=true,is_script_driven=true,members={}}
  raid.destroy=function() raid.valid=false end
  local s=require('field.engagements').state()
  s.operations[950]={id=950,group=raid,kind='objective',recruits={}}
  storage.fed_director.booked[950]=6
  storage.fed_link.savings={points=9}
  storage.fed_funnel={leads_offered=2}
  configure()
  assert(not raid.valid and not s.operations[950] and not storage.fed_director.booked[950]
    and storage.fed_link.savings==nil and storage.fed_funnel.leads_offered==nil,'the configuration change kept a 0.20 raid')
end
print('PASS the configuration change retires 0.20 raids, savings and lead counts')

-- A lasting attack on a nest through the real wiring (update 0.33, topic E): the nests of the
-- base and the wave that gathers there answer, nothing is paid and no front is taken; a
-- configuration change keeps them, reference mode ends them. A shot from out of sight is a card.
do
  local wave_registry=require('campaign.wave_registry')
  local wave_steps=require('campaign.wave_steps')
  local engagements=require('field.engagements')
  local saved=settings.global['fed-difficulty'].value
  settings.global['fed-difficulty'].value='medium'
  defines.command.attack_area,defines.command.stop=5,8
  defines.distraction={none=0,by_enemy=1,by_damage=4}
  enemy.get_evolution_factor=function() return 0 end
  setup()
  local second={unit_number=2,valid=true,name='biter-spawner',type='unit-spawner',active=true,surface=surface,surface_index=1,position={x=20,y=0},force=enemy,force_index=2,
    health=350}
  for i,u in ipairs(units) do
    u.valid=true
    u.commandable.parent_group,u.commandable.command,u.commandable.distraction_command=nil,nil,nil
    u.commandable.spawner=i<=9 and second or nil
    u.position={x=i<=9 and 20 or 2,y=1}
  end
  step(1)
  handlers.on_entity_spawned{tick=1,spawner=nest}
  handlers.on_entity_spawned{tick=1,spawner=second}
  step(600)
  local home=surface.create_unit_group{position={x=2,y=0},force=enemy}
  for i=10,12 do home.add_member(units[i]) end
  home.position,home.state=units[10].position,1
  local base=engagements.state().nests[1].base
  local wave=wave_registry.register(home,base,game.tick)
  wave.phase,wave.gathers,wave.steps='gathering',game.tick,{{type='stop',ticks=600,distraction='by_enemy'}}
  wave_steps.advance(wave,game.tick)
  attacker.valid,attacker.position=true,{x=12,y=0}
  nest.health=300
  local credits=storage.fed_director.credits
  for tick=601,721,30 do
    step(tick)
    strike(tick,200)
  end
  step(750)
  local s=engagements.state()
  local id,party=next(s.helpers or {})
  assert(id and party.nest==second and party.phase=='help' and #party.group.members==7,'the other nest of the base did not help')
  assert(wave.phase=='defending' and home.command.type==defines.command.attack_area,'the wave at home did not answer')
  local status=iface.status()
  assert(storage.fed_director.credits==credits and status.active_fronts==0 and not next(s.operations),'the help was booked')
  assert(status.funnel.help_calls==1 and status.funnel.help_donors==1 and status.funnel.helpers_sent==7 and status.funnel.help_waves==1,
    'the help is not counted')
  configure()
  assert(s.helpers[id] and party.group.valid,'a configuration change dissolved the helpers')
  -- Once they were there they go home 600 ticks after the last hit.
  step(1335)
  assert(party.phase=='help','the helpers turned round on their way')
  party.group.command=nil
  handlers.on_ai_command_completed{unit_number=id,result=defines.behavior_result.success,tick=game.tick}
  step(1350)
  assert(party.phase=='home' and party.group.command.type==defines.command.go_to_location,'the helpers stayed after the fight')

  local gun={unit_number=700,valid=true,type='artillery-turret',name='artillery-turret',health=2000,destructible=true,position={x=0,y=200},
    surface=surface,surface_index=1,force=player.force,force_index=1}
  handlers.on_entity_damaged{tick=game.tick,entity=nest,cause=gun,final_damage_amount=40,final_health=160}
  assert(#s.bases[base].book.cards==1 and s.bases[base].book.cards[1].id==700,'the base did not learn where the shell came from')
  handlers.on_entity_damaged{tick=game.tick,entity=nest,final_damage_amount=40,final_health=120}
  local rules=require('campaign.map_rules')
  rules.change('fed-difficulty','easy')
  s.bases[base].book.cards,s.bases[base].shelled={},nil
  handlers.on_entity_damaged{tick=game.tick,entity=nest,cause=gun,final_damage_amount=40,final_health=80}
  assert(#s.bases[base].book.cards==0,'a shell told a base on Easy')
  rules.change('fed-difficulty','medium')

  assert(party.group.valid and s.helpers[id]==party,'the scene has no helpers any more')
  settings.global['fed-reference-mode'].value=true
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  assert(not party.group.valid and not engagements.state().helpers,'reference mode kept the helpers')
  settings.global['fed-reference-mode'].value=false
  settings.global['fed-difficulty'].value=saved
  attacker.valid=false
end
print('PASS nests and the wave at home help through the real wiring')

-- What the script does most often reads no setting: they are read once, and again after a
-- change. A hit that nobody records ends before any module sees it.
do
  setup()
  local raw,reads=settings.global,0
  settings.global=setmetatable({},{__index=function(_,key) reads=reads+1 return raw[key] end,__newindex=raw})
  step(120)
  handlers.on_entity_spawned{tick=game.tick,spawner=nest}
  local seen={}
  local undo={}
  for _,watched in ipairs{{'field.engagements','battle_damage'},{'field.missions','wounded'},{'campaign.wave_notes','hit'},
      {'campaign.wave_watch','hit'},{'campaign.colonies','on_damage'},{'field.missions','attacker'}} do
    local module,name=require(watched[1]),watched[2]
    local original=module[name]
    undo[#undo+1]=function() module[name]=original end
    module[name]=function(...) seen[#seen+1]=name return original(...) end
  end
  local function unit(id,group)
    return {unit_number=id,name='small-biter',type='unit',valid=true,force=enemy,surface=surface,surface_index=1,position={x=0,y=0},health=5,max_health=15,
      prototype={vision_distance=30,speed=.2},commandable={valid=true,parent_group=group},ai_settings={}}
  end
  local function thing(id,kind,force)
    return {unit_number=id,name=kind,type=kind,valid=true,force=force or player.force,force_index=(force or player.force).index,surface=surface,surface_index=1,position={x=1,y=0},health=5,
      max_health=350,destructible=true,prototype={name=kind,type=kind,is_building=true}}
  end
  local function hit(entity,cause,damage)
    reads,seen=0,{}
    handlers.on_entity_damaged{tick=game.tick,entity=entity,cause=cause,final_damage_amount=damage or 1,original_damage_amount=1,
      final_health=4,damage_type={name='fire'}}
    assert(reads==0,'a hit on a '..entity.type..' read '..reads..' settings')
    return #seen
  end
  local group={unique_id=77,valid=true,members={}}
  assert(hit(unit(5))==0 and hit(unit(5),thing(6,'fluid-turret'))==0,'fire on a unit in no group kept the modules busy')
  assert(hit(unit(5,group))>0,'a hit on a unit in a group was left out')
  -- Whoever asks for the group of the unit that was hit: the engine makes it once.
  local victim,asked=unit(5,group),0
  local ai=victim.commandable
  victim.commandable=nil
  setmetatable(victim,{__index=function(_,key) if key=='commandable' then asked=asked+1 return ai end end})
  hit(victim,thing(6,'fluid-turret'))
  assert(asked==1,'the group of a unit is read '..asked..' times for one hit')
  assert(hit(unit(5),unit(7))>0 and hit(unit(5),thing(8,'turret',enemy))>0,'a hit by a unit or a worm was left out')
  assert(hit(thing(900,'wall'),unit(7))>0,'a hit on a wall was left out')
  assert(hit(thing(900,'wall'),unit(7),0)==0,'a hit without damage kept the modules busy')
  local far=thing(901,'wall')
  far.surface,far.surface_index={name='gleba',index=2},2
  assert(hit(far,unit(7))==0,'a hit on another planet kept the modules busy')
  reads=0
  handlers.on_entity_spawned{tick=game.tick,entity=unit(9),spawner=nest}
  handlers.on_unit_added_to_group{tick=game.tick,unit=unit(10),group=group}
  handlers.on_tick{tick=game.tick+1}
  assert(reads==0,'a birth, a group join and a tick read '..reads..' settings')
  -- A quiet nest searches the map for nothing (INTEL-10).
  local find,searches=surface.find_entities_filtered,0
  surface.find_entities_filtered=function(q)
    if q.type=='radar' then searches=searches+1 end
    return find(q)
  end
  step(240)
  surface.find_entities_filtered=find
  assert(searches==0,'the nests were searched for radars '..searches..' times')
  -- Every setting the rules hold is taken up with its event.
  local rules,economy=require('campaign.map_rules'),require('campaign.native_economy')
  local sync=economy.sync
  economy.sync=function() end
  for name,row in pairs{['fed-difficulty']={'difficulty','hard'},['fed-native-map-pacing']={'native_map_pacing',true},
      ['fed-native-pathing']={'native_pathing',false},['fed-exploring']={'exploring','off'},['fed-first-attack']={'first_attack',30},['fed-night-attacks']={'night_attacks',true},['fed-outpost-nests']={'outpost_nests',false},['fed-factory-growth']={'factory_growth',false},['fed-dynamic-pauses']={'dynamic_pauses',false},
      ['fed-experience']={'experience',false},['fed-reference-mode']={'reference',true}} do
    local before=raw[name].value
    for _,value in ipairs{row[2],before} do
      raw[name].value=value
      handlers.on_runtime_mod_setting_changed{setting=name,player_index=1}
      assert(rules.get()[row[1]]==value,'a change of '..name..' was not taken up')
    end
  end
  for _,level in ipairs{'easy','medium','hard','nightmare'} do
    for types=1,3 do
      local name='fed-resistance-'..level..'-'..types
      local before=raw[name].value
      assert(rules.get().resistances[level][types]==before,name..' reads another value')
      raw[name].value=0
      handlers.on_runtime_mod_setting_changed{setting=name,player_index=1}
      assert(rules.get().resistances[level][types]==0,'a change of '..name..' was not taken up')
      -- A game that does not know the setting yet plays by its default.
      raw[name]=nil
      rules.init()
      assert(rules.get().resistances[level][types]==before,'without '..name..' its default is lost')
      raw[name]={value=before}
      rules.init()
    end
  end
  local r=rules.get().resistances
  assert(table.concat(r.easy,' ')=='25 25 25' and table.concat(r.medium,' ')=='50 50 25' and table.concat(r.hard,' ')=='80 70 50'
    and table.concat(r.nightmare,' ')=='90 80 75','the defaults of the resistances')
  raw['fed-wave-bank'].value=300
  handlers.on_runtime_mod_setting_changed{setting='fed-wave-bank',player_index=1}
  assert(rules.get().economy.credit_cap==300,'a change of the economy was not taken up')
  raw['fed-wave-bank'].value=180
  -- The status is a copy: what it adds stays out of the rules.
  assert(iface.status().credits and rules.get().credits==nil and rules.get().status==nil,'the status wrote into the rules')
  settings.global,economy.sync=raw,sync
  for _,restore in ipairs(undo) do restore() end
end
print('PASS hits, births, group joins and ticks read no setting, and a hit nobody records ends at once')

-- A player's change of a port in a multiplayer game is taken back, and the player is told.
do
  setup()
  local said={}
  player.print=function(text) said[#said+1]=text end
  local name='fed-host-port'
  local function change(index)
    settings.global[name]={value=61999}
    handlers.on_runtime_mod_setting_changed{setting=name,player_index=index}
    return settings.global[name].value
  end
  mp=true
  assert(change(1)==61344 and #said==1 and said[1][1]=='enemy-director.port-kept' and said[1][2]==61344,'the port jumped back without a word')
  handlers.on_runtime_mod_setting_changed{setting=name,player_index=1}
  assert(#said==1,'taking the change back was told as well')
  mp=false
  assert(change(1)==61999 and #said==1,'a change in single player was refused')
  settings.global[name]={value=61344}
  player.print=nil
end
print('PASS a refused change of a port is told to the player')

-- A new resolution or scale of the player's screen fits the open window at once.
do
  setup()
  if not player.gui.screen.enemy_director_panel then handlers.on_gui_click{player_index=1,element=buttons.enemy_director_open} end
  local style=player.gui.screen.enemy_director_panel.body.pane.overview.style
  player.display_scale=2
  handlers.on_player_display_scale_changed{player_index=1,old_scale=1}
  assert(style.maximal_height==428,'a new scale left the window too high')
  player.display_scale,player.display_resolution=1,{width=1280,height=600}
  handlers.on_player_display_resolution_changed{player_index=1,old_resolution={width=1920,height=1080}}
  assert(style.maximal_height==488,'a new resolution left the window too high')
  player.display_resolution={width=1920,height=1080}
end
print('PASS a change of the screen fits the open window')

-- The panel goes on in the combat test without models.
do
  setup()
  settings.global['fed-reference-mode'].value=true
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  if not player.gui.screen.enemy_director_panel then handlers.on_gui_click{player_index=1,element=buttons.enemy_director_open} end
  local facts=tab('overview').facts
  storage.fed_director.credits=5
  local before=#wire
  step(game.tick+240)
  local row=facts.strength.amount.caption
  assert(row[2]==storage.fed_director.credits and row[2]<12,'the panel stands still in the combat test: '..row[2])
  assert(#wire==before,'the combat test asked the host')
  settings.global['fed-reference-mode'].value=false
end
print('PASS the open panel keeps its numbers up to date in the combat test')

-- A scout leaves on its own once the map runs for ten minutes. Returns its trip, nil where
-- it ended as it left. prepare may change the modules of the new game first.
local function scouting(prepare)
  for _,u in ipairs(units) do
    u.valid,u.position=true,{x=2,y=0}
    u.commandable.parent_group,u.commandable.command,u.commandable.spawner=nil,nil,nest
  end
  group=nil
  setup()
  if prepare then prepare() end
  step(1)
  handlers.on_entity_spawned{tick=1,spawner=nest}
  storage.fed_director.recon_credits=3
  step(630)
  assert(group,'no scout left')
  return storage.fed_combat.missions[group.unique_id]
end

-- The ledger of a trip: the scout pays from the scouting credits and each escort one credit
-- of the bank, and a trip that the ledger refuses ends in the same slot.
do
  local bank,scouts
  local trip=scouting(function()
    local planner=require('campaign.operation_planner')
    local launch=planner.launch
    planner.launch=function(...)
      local id,count,class=launch(...)
      if class=='recon' then
        bank,scouts=storage.fed_director.credits,storage.fed_director.recon_credits
        count=count+2
      end
      return id,count,class
    end
  end)
  assert(trip and bank-storage.fed_director.credits==2 and scouts-storage.fed_director.recon_credits==1,
    'two escorts were not paid from the bank')
  local refused
  trip=scouting(function()
    require('campaign.wave_budget').book_recon=function(_,id) refused=id return false end
  end)
  assert(refused and not trip and not group.valid,'a trip that nobody paid for goes on')
  local counts=iface.status().funnel
  assert(counts.recon_launched==1 and counts.recon_failed==1,'a refused trip is not counted as launched and failed')
end
print('PASS a trip pays for its escorts, and one the ledger refuses ends at once')

-- Everything that runs ends as reference mode comes on, in the event itself.
do
  local trip=scouting()
  local brood,combat=storage.fed_brood,storage.fed_combat
  brood.scout_jobs[nest.unit_number]={nest=nest,branch='scout',remaining=1,due=9000,expires=9999}
  storage.fed_colonies=storage.fed_colonies or {sites={},missions={},claims={}}
  local settlers=surface.create_unit_group{position={x=0,y=0}}
  storage.fed_colonies.missions[settlers.unique_id]={id=settlers.unique_id,group=settlers,origin=1,spec={other=2}}
  storage.fed_director.booked[4711]=6
  settings.global['fed-reference-mode'].value=true
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  assert(not next(brood.scout_jobs),'eggs still ripen in reference mode')
  assert(not next(combat.missions) and not trip.group.valid,'a scout is still out in reference mode')
  assert(not next(storage.fed_colonies.missions) and not settlers.valid,'settlers still walk in reference mode')
  assert(not next(storage.fed_director.booked),'a front is still booked in reference mode')
  settings.global['fed-reference-mode'].value=false
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
end
print('PASS reference mode ends eggs, trips, settlers and booked fronts at once')

-- Another difficulty counts from its event on: the pacing of the map is that of the difficulty, and
-- the host keeps its session, only the open questions are dropped.
do
  local saved=settings.global['fed-difficulty'].value
  settings.global['fed-difficulty'].value='medium'
  settings.global['fed-native-map-pacing'].value=true
  game.map_settings.pollution={enabled=true,enemy_attack_pollution_consumption_modifier=1}
  game.map_settings.enemy_expansion={enabled=true,min_expansion_cooldown=100,max_expansion_cooldown=300}
  setup()
  step(1)
  deliver(ready(prove(latest('hello'))))
  assert(game.map_settings.enemy_expansion.max_expansion_cooldown==300)
  local link=storage.fed_link
  link.pending['operation:wave:1']={request='r',generation=1,tick=1,expires=300,options={}}
  settings.global['fed-difficulty'].value='hard'
  handlers.on_runtime_mod_setting_changed{setting='fed-difficulty',player_index=1}
  assert(game.map_settings.enemy_expansion.max_expansion_cooldown==240,'the pacing did not change with the difficulty')
  assert(link.session=='session-A' and iface.status().status=='ready','another difficulty ended the session of the host')
  assert(not next(link.pending),'a question of the old rules is still open')
  settings.global['fed-difficulty'].value,settings.global['fed-native-map-pacing'].value=saved,false
  handlers.on_runtime_mod_setting_changed{setting='fed-difficulty',player_index=1}
end
print('PASS another difficulty sets the pacing at once and keeps the host')

-- What happens on the map reaches what keeps the books, through the filters of the event.
do
  local function passes(name,entity)
    for _,row in ipairs(filters[name]) do
      if row.filter=='type' and row.type==entity.type or row.filter=='turret' and entity.type:find('turret',1,true)
          or row.filter=='vehicle' and entity.type=='car' then return true end
    end
  end
  local function hit(entity,cause,health)
    assert(passes('on_entity_damaged',entity),'a hit on a '..entity.type..' is filtered out')
    handlers.on_entity_damaged{tick=game.tick,entity=entity,cause=cause,final_damage_amount=5,original_damage_amount=5,final_health=health or 5}
  end
  local function building(id,kind,x)
    local e=radar(id,x)
    e.type,e.name,e.force,e.max_health=kind,kind,player.force,300
    return e
  end
  -- A trip hears that its scout was hit.
  local trip=scouting()
  assert(not trip.field_notes.hit)
  hit(trip.scout,building(801,'ammo-turret',20))
  assert(trip.field_notes.hit,'a trip does not know that its scout was hit')
  -- A turret of a force without players counts for the scans from its first hit on.
  local hidden=building(802,'turret',20)
  hidden.force,hidden.force_index={index=9,players={}},9
  hit(trip.scout,hidden)
  assert(storage.fed_combat.fought[9],'the force of a turret that hit a unit is still taken for a part of a machine')
  -- The part of a fence that falls is known by its name (compat/defences).
  local named={}
  for _,row in ipairs(filters.on_entity_died) do if row.filter=='name' then named[#named+1]=row.name end end
  assert(#named==1 and named[1]=='laserfence-beam','the death of a fence raises no event')
  -- The siege clock and the attack that starts a pause hear of walls and gates, turrets,
  -- machines and vehicles.
  local watch=require('campaign.wave_watch')
  local original,seen=watch.hit,{}
  watch.hit=function(event) seen[event.entity.type]=true end
  for i,kind in ipairs{'wall','gate','turret','ammo-turret','electric-turret','fluid-turret','artillery-turret','radar','car','character',
      'combat-robot','inserter','assembling-machine','mining-drill','furnace','lab','generator','boiler','solar-panel','rocket-silo'} do
    hit(building(820+i,kind,20),units[1])
    assert(seen[kind],'a hit on a '..kind..' did not reach the waves')
  end
  watch.hit=original
  -- What a unit in no group bites is on the card of its nest.
  local biter=units[9]
  biter.commandable.parent_group=nil
  local drill=building(850,'mining-drill',60)
  biter.position={x=59,y=0}
  hit(drill,biter)
  local book=require('field.bases').book(storage.fed_combat,nest)
  local known
  for _,card in ipairs(book.cards) do known=known or card.id==850 end
  assert(known,'a nest does not learn what its unit bites')
  biter.position={x=2,y=0}
  -- A settler party that arrived tells its job.
  local colonies=require('campaign.colonies')
  local arrived=colonies.on_build_arrived
  local told
  colonies.on_build_arrived=function(event) told=event end
  local event={tick=game.tick,group=group}
  handlers.on_build_base_arrived(event)
  assert(told==event,'the arrival of settlers reached no job')
  colonies.on_build_arrived=arrived
  -- A new nest belongs to a base before the colonies hear of it: it is there that a daughter is told of targets, and the
  -- nest is a new origin all the same.
  local built,known=colonies.on_built,nil
  colonies.on_built=function(e) known=require('field.bases').of(storage.fed_combat,e.entity)~=nil end
  storage.fed_combat.new_origin=nil
  local young=setmetatable({unit_number=4711,position={x=500,y=0}},{__index=nest})
  handlers.on_biter_base_built{name=defines.events.on_biter_base_built,tick=game.tick,entity=young}
  assert(known and storage.fed_combat.new_origin==4711,'a new nest reached the colonies before it had a base')
  colonies.on_built=built
  require('field.bases').remove(storage.fed_combat,4711)
  -- A nest that died is out of its base with its event.
  local bases=require('field.bases')
  assert(bases.of(storage.fed_combat,nest))
  assert(passes('on_entity_died',nest),'the death of a nest is filtered out')
  local cannon={valid=true,type='artillery-turret',name='artillery-turret'}
  handlers.on_entity_died{tick=game.tick,entity=nest,cause=cannon}
  assert(not next(storage.fed_combat.bases),'a dead nest still belongs to its base')
  assert(storage.fed_colonies.fallen[1].tick==game.tick,'the place of a nest that fell to artillery does not rest')
end
print('PASS hits, arrivals and deaths on the map reach what keeps the books')
