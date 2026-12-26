local map_rules = require("campaign.map_rules")
local native_economy = require("campaign.native_economy")
local compatibility=require('compat.rules')
local weapons=require('compat.weapons')
local defences=require('compat.defences')
local priorities=require('compat.turret_priorities')
local families=require('compat.enemy_families')
local technology=require('campaign.brood_technology')
local adaptation=require('campaign.adaptation')
local resistance=require('campaign.resistance')
local resistance_settings=require('campaign.resistance_settings')
local panel = require("interface.director_panel")
local resistance_hint=require('interface.resistance_hint')
local player_notice = require("interface.player_notice")
local admin_commands = require("interface.admin_commands")
local budget = require("campaign.wave_budget")
local first_attack = require("campaign.first_attack")
local brood = require("campaign.brood")
local planner = require("campaign.operation_planner")
local nest_help = require("campaign.nest_help")
local cycle = require("campaign.wave_cycle")
local away_strike = require("campaign.away_strike")
local waves = require("campaign.waves")
local wave_hunt = require("campaign.wave_hunt")
local wave_watch = require("campaign.wave_watch")
local wave_log = require("campaign.wave_log")
local wave_notes = require("campaign.wave_notes")
local engagements = require("field.engagements")
local session = require("inference.map_session")
local intelligence = require("field.intelligence")
local bases = require("field.bases")
local contacts = require("field.contact_map")
local factory_size = require("field.factory_size")
local registry = require("field.nest_registry")
local missions = require("field.missions")
local funnel = require("field.funnel")
local colonies = require("campaign.colonies")
local won_places = require("campaign.won_places")
local recovery = require("campaign.local_recovery")
local watch = require("interface.front_watch")
local battle = require("field.battle")
local retry = require("field.command_retry")
local ordered = require("field.ordered")
local work = require("campaign.work_phases")
local decisions = require("campaign.wave_decisions")

-- With several events the engine refuses a third argument, even nil.
local function on_event(events,handler,filters)
  if filters then script.on_event(events,work.timed(handler),filters) else script.on_event(events,work.timed(handler)) end
end

local function mode(world_options)
  if not world_options.enabled then return "disabled" end
  return world_options.reference and "reference" or (storage.fed_link and storage.fed_link.status or "waiting")
end

local function sync_players()
  local status = mode(map_rules.get())
  for _, player in pairs(game.connected_players) do panel.sync(player, status) end
end

local function initialize()
  local existing=storage.fed_director~=nil
  local options=map_rules.init()
  native_economy.sync(options)
  session.init()
  -- 0.20 raids, leads, joint operations and savings retire before the
  -- escorts are indexed.
  engagements.retire(storage.fed_combat,storage.fed_director)
  session.migrate()
  funnel.migrate()
  battle.reindex_escorts(storage.fed_combat)
  missions.migrate(storage.fed_combat)
  battle.migrate(storage.fed_combat)
  engagements.migrate(storage.fed_combat)
  if not storage.fed_director then
    storage.fed_director = budget.new(game.tick,budget.rules(options))
    first_attack.begin(storage.fed_director)
  end
  budget.migrate(storage.fed_director)
  brood.migrate()
  if not storage.fed_generation then storage.fed_generation = 1 end
  technology.invalidate()
  intelligence.migrate(storage.fed_combat)
  adaptation.migrate(existing)
  -- The bases stand now, so the old brood joins theirs.
  cycle.migrate()
  waves.migrate()
  wave_log.migrate()
  watch.migrate()
  storage.fed_reference_active=nil
  local profile=compatibility.describe(settings.startup)
  profile.profiles=weapons.summary()
  if compatibility.install(profile,existing) then session.reset(false) end
  if not storage.fed_sensor_unlocked then
    for _,force in pairs(game.forces or {}) do
      local tech=force.technologies and force.technologies['circuit-network']
      if tech and tech.researched and force.recipes['fed-motion-sensor'] then force.recipes['fed-motion-sensor'].enabled=true end
    end
    storage.fed_sensor_unlocked=true
  end
  sync_players()
  for _, player in pairs(game.connected_players) do player_notice.show(player) end
end

script.on_init(initialize)
script.on_configuration_changed(initialize)
for _,event_name in ipairs{'on_research_finished','on_research_reversed','on_technology_effects_reset','on_forces_merged'} do
  local event=defines.events[event_name]
  if event then on_event(event,technology.researched) end
end

-- Factorio raises this synchronized event when hosting a loaded map. Client
-- joins use on_player_joined_game and never invalidate a running host session.
on_event(defines.events.on_multiplayer_init,function()
  session.init()
  session.reset(false)
end)

local function model_enabled(options)
  return options and options.enabled and not options.reference and not game.simulation
end

on_event(defines.events.on_tick,function(event)
  local options=map_rules.get()
  if not (options and options.enabled) then return end
  local before=storage.fed_link.status
  if model_enabled(options) then session.tick(event.tick) end
  adaptation.work(event.tick)
  if before~=storage.fed_link.status or event.tick%120==0 then sync_players() end
end)

local function model_input(event,from_console)
  if not model_enabled(map_rules.get()) then return end
  local before=storage.fed_link.status
  session.receive(event,from_console)
  if before~=storage.fed_link.status then sync_players() end
end

on_event(defines.events.on_udp_packet_received,function(event)
  model_input(event,false)
end)
commands.add_command("enemy-director-input",nil,function(command)
  if command.player_index~=nil or not session.console_input() then return end
  model_input({payload=command.parameter,tick=command.tick},true)
end)

admin_commands.register()

on_event("fed-expand-target-families",priorities.request)
commands.add_command("enemy-director-target-families",{"fed-target-family.command"},function(event)
  if event.player_index then priorities.request(event) end
end)

local function sync_player(event)
  local player = game.get_player(event.player_index)
  if player then panel.sync(player, mode(map_rules.get())) end
end

on_event({defines.events.on_player_created, defines.events.on_player_joined_game}, function(event)
  sync_player(event)
  player_notice.show(game.get_player(event.player_index))
  wave_hunt.appeared(event)
end)
on_event(defines.events.on_player_respawned,wave_hunt.appeared)
on_event({defines.events.on_player_promoted, defines.events.on_player_demoted,
  defines.events.on_player_display_resolution_changed, defines.events.on_player_display_scale_changed}, sync_player)

on_event(defines.events.on_gui_click, function(event) panel.click(event, mode(map_rules.get())) end)
on_event(defines.events.on_gui_closed, function(event) panel.closed(event) end)
on_event(defines.events.on_selected_entity_changed,resistance_hint.selected)
on_event(defines.events.on_player_left_game,function(event) resistance_hint.forget(event.player_index) end)
on_event(defines.events.on_player_removed, function(event)
  resistance_hint.forget(event.player_index)
  player_notice.forget(event.player_index)
  panel.forget(event.player_index)
end)
on_event(defines.events.on_gui_checked_state_changed, function(event) panel.checked(event, mode(map_rules.get())) end)
on_event(defines.events.on_gui_text_changed, function(event) panel.typed(event) end)
on_event(defines.events.on_gui_confirmed, function(event) panel.confirmed(event, mode(map_rules.get())) end)
on_event(defines.events.on_gui_selected_tab_changed, function(event) panel.selected_tab(event, mode(map_rules.get())) end)

local live_settings = {
  ["fed-native-map-pacing"] = true, ["fed-native-pathing"] = true,
  ["fed-difficulty"] = true, ["fed-dynamic-pauses"] = true, ["fed-exploring"] = true,
  ["fed-first-attack"] = true, ["fed-night-attacks"] = true, ["fed-outpost-nests"] = true,
  ["fed-factory-growth"] = true,
  ["fed-experience"] = true, ["fed-adaptation"] = true, ["fed-reference-mode"] = true,
  ["fed-host-port"]=true,["fed-game-port"]=true
}
for _,setting in ipairs(resistance_settings.list) do live_settings[setting.name] = true end
on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  if not (live_settings[event.setting] or map_rules.economy_setting[event.setting]) or not storage.fed_director then return end
  if not map_rules.accept_change(event.setting,event.player_index) then return end
  if event.setting == "fed-difficulty" or event.setting == "fed-native-map-pacing" or event.setting == "fed-native-pathing" then
    native_economy.sync(map_rules.get())
  end
  storage.fed_generation = storage.fed_generation + 1
  if event.setting == "fed-reference-mode" then
    waves.switch(map_rules.get())
    brood.suspend()
    missions.suspend(storage.fed_combat,game.tick)
    nest_help.suspend()
    colonies.suspend()
    engagements.suspend()
    budget.release_missing(storage.fed_director, {})
    session.reset(true)
  elseif event.setting=="fed-host-port" or event.setting=="fed-game-port" then
    session.reset(true)
    session.init()
  else
    if map_rules.economy_setting[event.setting] then
      budget.advance(storage.fed_director,budget.rules(map_rules.get()),game.tick,storage.fed_combat)
    end
    session.rules_changed()
  end
  sync_players()
end)

local function registration(event)
  local o=map_rules.get()
  watch.built(event.destination or event.entity)
  if o and o.enabled and o.recruitment=="free-units" and not game.simulation then
    engagements.on_spawned(event)
    if event.name==defines.events.on_biter_base_built and not o.reference then colonies.on_built(event) end
  end
end
on_event({defines.events.on_entity_spawned,defines.events.on_biter_base_built,defines.events.script_raised_built,
  defines.events.script_raised_revive},registration)
on_event({defines.events.on_built_entity,defines.events.on_robot_built_entity,defines.events.on_entity_cloned},
  function(e)
    watch.built(e.destination or e.entity)
    wave_hunt.built(e)
  end)
on_event(defines.events.on_build_base_arrived,function(e)
  local o=map_rules.get()
  if o and o.enabled and not o.reference and o.recruitment=="free-units" and not game.simulation then colonies.on_build_arrived(e) end
end)

local damage_filters={{filter='type',type='unit-spawner'},{filter='type',type='radar'},{filter='vehicle'},
  {filter='turret'},{filter='type',type='character'},{filter='type',type='combat-robot'},
  {filter='type',type='wall'},{filter='type',type='gate'},{filter='type',type='unit'},{filter='type',type='inserter'}}
for _,kind in ipairs(weapons.facilities) do damage_filters[#damage_filters+1]={filter='type',type=kind} end
for _,kind in ipairs(weapons.other_building_types()) do damage_filters[#damage_filters+1]={filter='type',type=kind} end
-- A hit that takes nothing is not told of: a line of flame turrets bathes its own walls in fire, dozens of such hits in
-- each tick, and for every one the game makes five objects that Lua clears away later, thousands of them at once.
for i=#damage_filters,1,-1 do
  table.insert(damage_filters,i+1,{filter='final-damage-amount',comparison='>',value=0,mode='and'})
end
-- Nothing records a hit on a unit without a group, in no party and no wave, unless another
-- unit or a worm dealt it. Fire on a crowd raises such a hit for every unit in every tick.
local function unnoticed(group,cause)
  if group then return false end
  local kind=cause and cause.valid and cause.type
  return kind~="unit" and kind~="turret"
end
-- The index of Nauvis, the same on every map.
local NAUVIS=1
on_event(defines.events.on_entity_damaged, function(event)
  if not event.entity.valid then return end
  -- What an adapted animal resists goes off first, so that all that follows sees the damage and the health that are left.
  resistance.hit(event)
  if event.final_damage_amount<=0 then return end
  local o=map_rules.get()
  if not o or not o.enabled or o.recruitment~="free-units" or game.simulation then return end
  local victim=event.entity
  if victim.surface_index~=NAUVIS then return end
  -- The group of the unit is read once for all who ask for it: this runs for every shot of a battle.
  local ai=victim.type=="unit" and victim.commandable
  local group=ai and ai.parent_group
  if victim.type=="unit" and unnoticed(group,event.cause) then return end
  local s=storage.fed_combat
  if not o.reference then
    engagements.battle_damage(event,group)
    colonies.on_damage(event)
  end
  if event.entity.type == "unit-spawner" then
    if engagements.on_damage(event) then
      if not o.reference then
        intelligence.alarm(engagements.state(),event.entity,event.tick,o)
        away_strike.note(engagements.state(),event.entity,event.cause,event.tick)
      end
    elseif not o.reference and budget.defends(o.difficulty) then intelligence.shelled(engagements.state(),event) end
  else
    if event.entity.type=='unit' then
      contacts.fired(s,event.cause)
      missions.wounded(s,event,group)
      wave_notes.hit(event,group)
      wave_hunt.shot(event.cause)
    else wave_watch.hit(event) end
    local trip=missions.attacker(s,event.cause)
    if not trip then
      if not o.reference then engagements.report_contact(event) end
      engagements.hit(event.cause,event.entity,event.final_damage_amount,event.final_health)
    end
    -- The Director's own attacks bring the rest after a heavy attack, what any wave razes a longer one.
    local bought,raids=cycle.strikes(event.cause,event.entity)
    if bought then
      budget.pressure(storage.fed_director,event.tick,budget.rules(o),
        recovery.impact(event.entity,event.final_damage_amount,event.final_health))
    end
    if raids and event.final_health<=0 and recovery.facility(event.entity) then
      budget.razed(storage.fed_director,event.tick,budget.rules(o))
      won_places.razed(event)
    end
  end
end, damage_filters)

local death_filters={{filter="type",type="unit"},{filter="type",type="unit-spawner"},{filter="type",type="turret"},
  {filter="type",type="ammo-turret"},{filter="type",type="electric-turret"},{filter="type",type="fluid-turret"},
  {filter="type",type="wall"},{filter="type",type="gate"}}
-- What gives or carries power: guns may fall silent.
for _,kind in ipairs(weapons.facilities) do
  if weapons.facility_roles[kind]=='power' then death_filters[#death_filters+1]={filter="type",type=kind} end
end
-- The walls that a mod built of other parts.
for _,name in ipairs(defences.fences()) do death_filters[#death_filters+1]={filter="name",name=name} end
on_event(defines.events.on_entity_died,function(event)
  -- A mod that heard of the death first may have taken the dying entity away.
  if not event.entity.valid then return end
  missions.defense_died(storage.fed_combat,event)
  if event.entity.type=="unit-spawner" then
    bases.remove(storage.fed_combat,event.entity.unit_number)
    local o=map_rules.get()
    if o and o.enabled and o.recruitment=="free-units" and not game.simulation then
      budget.nest_lost(storage.fed_director,storage.fed_combat,event.entity,event.tick,budget.rules(o))
      colonies.on_nest_died(event)
    end
  else
    -- A unit may be a wave member; a turret, wall or gate may be a breach, and without power guns fall silent.
    waves.entity_died(event)
    if event.entity.type=="unit" then
      engagements.death(event.entity)
      brood.died(event.entity.unit_number)
      resistance.forget(event.entity.unit_number)
    end
  end
end,death_filters)

on_event(defines.events.on_ai_command_completed,function(event)
  if waves.on_command_completed(event) then return end
  retry.on_completed(event)
  brood.command_completed(event)
end)
on_event(defines.events.on_unit_group_finished_gathering,waves.on_gathered)
on_event(defines.events.on_object_destroyed,waves.on_destroyed)
on_event(defines.events.on_unit_added_to_group,waves.unit_added)
on_event(defines.events.on_unit_removed_from_group,waves.unit_removed)

local function paid_party_size(job,roster)
  local count=0
  if job.group.valid then
    for _,u in ipairs(job.group.members) do
      if u.valid and (not roster or roster[u.unit_number]) and u.commandable and u.commandable.parent_group==job.group then
        count=count+1
      end
    end
  end
  return count
end

-- At most 32 watched fronts are looked at per cycle, as many as quiet nests;
-- with more the fronts take turns. Up to 320 fronts each have their turn
-- within the 600 ticks a front stays watched without a confirming look.
local FRONT_LOOKS = 32

-- One 15-tick slot: the polls of every slot, and the 60-tick work of its
-- phase (campaign.work_phases). With a large factory that work follows the polls of the waves after 5 ticks, and the
-- trips after 10, so that no tick bears more than one of them, and the ticks between have the turns of single waves and
-- trips (between).
local function update(event)
  local part=event.tick%15/5
  local crowded=work.crowded()
  -- Whether the work that belongs to that part of a slot is done now.
  local function due(place) return part==(crowded and place or 0) end
  local options = map_rules.get()
  local phase = work.phase(event.tick)
  -- Factorio exposes no event for admin edits to peaceful mode or map settings.
  if options and phase==0 and part==0 and native_economy.engaged(options) then
    native_economy.sync(options)
  end
  -- Switching the map off, reference mode or peaceful mode dissolves every wave in place.
  local commanding=waves.switch(options)
  if not options or not options.enabled or options.recruitment~="free-units" or game.simulation then return end
  local state = storage.fed_director
  if phase==1 and part==0 then watch.tick(event.tick,not options.reference) end
  local rules = budget.rules(options)
  rules.model_missions=not options.reference
  if due(1) then
    local open=factory_size.update(options)
    if rules.large_factory then engagements.survey(open,event.tick) end
  end
  -- The bank earns whether or not a host is there to ask for an offer.
  if phase==0 and part==0 then
    registry.grow(engagements.state(),rules.growth)
    budget.advance(state,rules,event.tick,storage.fed_combat)
    first_attack.update(state,storage.fed_combat,event.tick,rules)
  end
  -- The wave layer decides under the budget's pause (defense_only).
  local wave_rules=commanding and budget.wave_rules(state,rules,event.tick)
  if commanding and part==0 then
    local polled,followed=waves.poll(event.tick,wave_rules)
    work.count('waves_polled',polled)
    work.count('follow_steps',followed)
    if phase==3 then
      local done=waves.field(event.tick,wave_rules)
      work.count('breach_entries',done.breach)
      work.count('follow_steps',done.follow)
    else waves.call(event.tick,wave_rules) end
  end
  if commanding and phase==2 and due(1) then waves.decide(event.tick,wave_rules,crowded and 1 or nil) end
  if phase==0 and due(1) and (rules.model_missions or storage.fed_brood) then
    brood.update(event.tick,rules,planner.scout_nursery(event.tick,rules))
  end
  -- Ready Director clutches leave their nests after the brood's work. With a large factory they have a slot of their own
  -- (send_off), and what the bases buy has another one: the brood alone fills its tick.
  if commanding and phase==(crowded and 3 or 0) and due(1) then
    away_strike.update(engagements.state(),event.tick,wave_rules)
    cycle.update(engagements.state(),event.tick,wave_rules)
  end
  if commanding and phase==1 and due(1) then cycle.send_off(engagements.state(),event.tick,wave_rules) end
  -- The trips, the nests and what the planner starts.
  if not due(2) then return end
  work.crowd(rules.large_factory)
  local live,live_recon = engagements.update(event.tick, rules),{}
  nest_help.tend(event.tick)
  if rules.model_missions then
    local s=engagements.state()
    for id in pairs(missions.update(s,event.tick,rules)) do
      local trip=s.missions[id]
      live_recon[id]=paid_party_size(trip,trip.recruits)
    end
    for id in pairs(colonies.update(event.tick,rules)) do
      local job=storage.fed_colonies.missions[id]
      live[id]=paid_party_size(job,job.members)
    end
    if #s.nests>0 then
      s.watch_nests=s.watch_nests or {}
      local looks=0
      local function see(nest)
        if nest and nest.valid and nest.active and not nest.surface.peaceful_mode and not nest.surface.no_enemies_mode then
          looks=looks+1
          intelligence.observe(s,nest,event.tick)
          colonies.sample(nest,event.tick)
          local slot=s.index[nest.unit_number]
          local own=slot and s.nests[slot].readings
          if own and own.last_alarm and event.tick-own.last_alarm<=900 then
            s.watch_nests[nest.unit_number]=event.tick
          end
        end
      end
      -- Prioritize the few currently observed fronts. Even with the registry's
      -- 512 nests the background cursor revisits a nest within 960 ticks.
      -- Nests are looked at by unit number, in the same order on every peer.
      if phase==1 then
        for _,id in ipairs(ordered.keys(s.operations)) do see(s.operations[id].nest) end
        local fronts={}
        for _,id in ipairs(ordered.keys(s.watch_nests)) do
          if event.tick-s.watch_nests[id]>600 or not s.index[id] then s.watch_nests[id]=nil
          else fronts[#fronts+1]=id end
        end
        local share
        share,s.front_cursor=work.share(fronts,FRONT_LOOKS,s.front_cursor or 0)
        for _,id in ipairs(share) do see(s.nests[s.index[id]].nest) end
      end
      for _=1,math.min(8,#s.nests) do
        local i=math.min(s.ecology_cursor or 1,#s.nests)
        s.ecology_cursor=i%#s.nests+1
        registry.place(s,s.nests[i])
        see(s.nests[i].nest)
      end
      work.count('nests_observed',looks)
    end
  end
  budget.release_missing(state, live, live_recon)
  if phase~=2 then return end
  nest_help.update(event.tick,rules,commanding)
  local offer, gate = budget.offer(state, rules, event.tick, table_size(live), engagements.has_alarm(event.tick),
    table_size(live_recon), brood.scout_reserve(rules,planner.scout_nursery(event.tick,rules)))
  local id,count,class
  if options.reference then
    -- Reference play has no reconnaissance. It only defends its nests.
    if offer and offer.defense then id,count=planner.try_operation(offer.defense,event.tick) class="defense" end
  else
    if work.claim(event.tick,true) then id,count,class=planner.launch(offer,event.tick,gate) end
  end
  if not id then return end
  local booked
  if class=="recon" then
    -- The scout pays from recon credits; the rest of the party are escorts paid from the bank.
    booked=budget.book_recon(state,id,1,offer,count-1)
    if booked then missions.booked(engagements.state(),id) else missions.refused(engagements.state(),id,event.tick) end
  else
    -- A front the ledger refuses after launch keeps running; the refusal is counted.
    -- The defense of a nest is free of credits.
    if class=="defense" then booked=budget.book_defense(state,id,count,event.tick,offer.defense)
    else booked=budget.book(state,id,count,event.tick,offer) end
    if not booked then funnel.count("bookings_refused",1,"front") end
  end
  if booked and not options.reference then session.booked(id,count,event.tick) end
end
-- With a large factory: what waves and trips have to do in the ticks between the parts of a slot (update).
local function between(event)
  local options=map_rules.get()
  if not options or not options.enabled or options.recruitment~="free-units" or game.simulation then return end
  local step,decides=work.wave_step(event.tick),work.decide_step(event.tick)
  if step then work.count('follow_steps',waves.turn(event.tick,step)) end
  local trips=work.trip_step(event.tick)
  if options.reference or not (decides or trips) then return end
  local rules=budget.rules(options)
  rules.model_missions=true
  if decides then waves.decide(event.tick,budget.wave_rules(storage.fed_director,rules,event.tick),decides)
  else missions.update(engagements.state(),event.tick,rules) end
end

script.on_nth_tick(15, function(event) work.run(update,event) end)
script.on_nth_tick(5, function(event)
  if event.tick%15>0 and work.crowded() then work.run(update,event) end
end)
script.on_nth_tick(1, function(event)
  if event.tick%5>0 and work.crowded() then work.run(between,event) end
end)

remote.add_interface("factorio-enemy-director", admin_commands.interface{
  status = function()
    local options = map_rules.get()
    local state = storage.fed_director
    if not options or not state then return {status="initializing",active_fronts=0} end
    local rules = budget.rules(options)
    local result = {}
    for key, value in pairs(options) do result[key] = value end
    result.status = mode(options)
    result.generation = storage.fed_generation
    result.active_fronts = table_size(state.booked)
    result.operation_count = state.operations
    result.units_committed = state.spent
    result.active_units = budget.active_units(state)
    result.credit_cap = budget.cap(state,rules)
    result.last_income = state.last_income
    result.local_pollution = state.local_pollution
    result.recent_nest_losses = state.recent_losses
    result.factory_chunks = factory_size.chunks()
    result.factory_factor = rules.growth
    result.known_nests = #engagements.state().nests
    result.brood_spent = state.brood_spent or 0
    result.credits = state.credits
    -- Reconnaissance waits for its own credits and slots.
    result.recon_credits = state.recon_credits
    result.recon_cap = rules.recon_cap
    result.recon_limit = rules.recon_limit
    result.active_recon = table_size(state.recon_booked)
    result.scent_origins = #state.scent
    result.pacing = budget.phase(state, rules, game.tick)
    result.combat = engagements.status()
    result.colonies=colonies.status()
    result.brood=brood.status()
    result.adaptation=adaptation.status()
    result.waves=waves.status()
    result.wave_log=wave_log.rows()
    result.questions=decisions.status()
    result.work=work.status()
    local profile=storage.fed_compatibility
    if profile then
      result.compatibility={signature=profile.signature,profiles=profile.profiles}
    end
    result.foreign_enemies=families.foreign()
    result.recent_decisions=storage.fed_recent_decisions
    result.raid_reviews=storage.fed_combat and storage.fed_combat.raid_reviews
    result.recruitment_flow=storage.fed_combat and storage.fed_combat.recruitment_flow
    result.decision_counts=storage.fed_decision_counts
    result.funnel=funnel.status()
    local link=storage.fed_link
    if link and link.roles then
      result.host={roles=link.roles,last_reply=link.last_reply,pending=table_size(link.pending)}
    end
    return result
  end,
  -- For performance runs: the script time of each slot goes to the log while
  -- enabled. Nothing reads it.
  profile_phases = function(enabled) work.profile(enabled) end
})
