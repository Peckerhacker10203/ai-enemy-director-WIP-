-- The Director's window in the real engine: every tab in every state, for an admin and for
-- another player, with the styles, sprites and texts the engine knows. Every text goes through
-- the engine's log, where the runner finds a key without its words.
local elements=require('interface.elements')
local panel=require('interface.director_panel')
local map_rules=require('campaign.map_rules')
local resistance_settings=require('campaign.resistance_settings')
local resistance=require('campaign.resistance')
local mod_gui=require('mod-gui')
local e=defines.events

local function raise(name,player,element)
  assert(script.get_event_handler(e[name]),'no handler for '..name){name=e[name],tick=game.tick,player_index=player.index,element=element}
end
local function window(player) return assert(player.gui.screen.enemy_director_panel,'no window') end
local function content(player,tab)
  local pane=window(player).body.pane
  for i,row in ipairs(pane.tabs) do
    if row.content.name==tab then
      pane.selected_tab_index=i
      raise('on_gui_selected_tab_changed',player,pane)
      return row.content.content
    end
  end
  error('no tab '..tab)
end

local texts={}
local function read(element,shown)
  shown=shown and element.visible
  local row={type=element.type,name=element.name,shown=shown,style=element.style.name}
  if element.type=='sprite' or element.type=='sprite-button' then
    row.sprite=element.sprite
    assert(helpers.is_valid_sprite_path(element.sprite),'no sprite '..element.sprite)
  end
  if element.type=='progressbar' then row.value=element.value end
  for _,text in ipairs{element.caption,element.tooltip} do
    if text~='' then
      local key=helpers.table_to_json{text}
      if not texts[key] then
        texts[key]=true
        log({'',element.name,' = ',text})
      end
    end
  end
  row.caption=element.caption
  -- What the picture of the window is drawn from.
  local style=element.style
  row.box={style.minimal_width or 0,style.maximal_width or 0,style.minimal_height or 0,style.maximal_height or 0}
  row.padding={style.left_padding or 0,style.top_padding or 0,style.right_padding or 0,style.bottom_padding or 0}
  row.margin={style.left_margin or 0,style.top_margin or 0}
  row.stretch=style.horizontally_stretchable
  if element.type=='flow' or element.type=='frame' then row.direction=element.direction end
  if element.type=='flow' then row.spacing=style[element.direction..'_spacing'] end
  if element.type=='table' then row.columns,row.spacing,row.row_spacing=element.column_count,style.horizontal_spacing,style.vertical_spacing end
  if element.type=='label' or element.type:find('button') then row.font=style.font end
  if element.type:find('button') then row.toggled=element.toggled end
  if element.type=='checkbox' then row.state=element.state end
  row.children={}
  for i,child in ipairs(element.children) do row.children[i]=read(child,shown) end
  return row
end
local function show(player,status) return read(window(player),true),panel.sync(player,status) end

-- Counts what elements.put writes while run works.
local function writes(run)
  local put,n=elements.put,0
  elements.put=function(element,field,value)
    return put(setmetatable({},{__index=function(_,key) return element[key] end,
      __newindex=function(_,key,v) n,element[key]=n+1,v end}),field,value)
  end
  run()
  elements.put=put
  return n
end

local function old_window(player)
  local buttons=mod_gui.get_button_flow(player)
  if buttons.enemy_director_open then buttons.enemy_director_open.destroy() end
  buttons.add{type='button',name='enemy_director_open',caption='AI Enemy Director (WIP)',style=mod_gui.button_style}
  local frame=player.gui.screen.add{type='frame',name='enemy_director_panel',direction='vertical'}
  frame.add{type='label',name='host_status',caption='old'}
  frame.location={x=40,y=50}
  panel.sync(player,'waiting')
  assert(buttons.enemy_director_open.type=='sprite-button','the old toolbar button stayed')
  local new=window(player)
  assert(not new.host_status and new.body.pane and new.location.x==40 and new.location.y==50,'the old window was not built anew in its place')
end

local function every_state(player)
  local tick,group=game.tick,game.surfaces.nauvis.create_unit_group{position={0,0},force='enemy'}
  local director,waves=storage.fed_director,storage.fed_waves
  local log_rows=storage.fed_wave_log
  storage.fed_waves={records={},groups={},cursor=0,registrations={},marked={},released={}}
  content(player,'overview')
  local function state(name)
    panel.sync(player,'waiting')
    local texts_of=window(player).body.pane.overview.content.situation.row.texts
    assert(texts_of.title.caption[1]=='fed-panel.state-'..name,name..' reads '..serpent.line(texts_of.title.caption))
    show(player,'waiting')
  end
  state('quiet')
  storage.fed_wave_log={}
  local rows={
    {id=1,tick=tick-200000,units={['small-biter']=22},target={kind='sector',goal={x=1,y=1},card_kind='mining-drill'},outcome={what='done'}},
    {id=2,tick=tick-90000,animals=36,target={kind='sector',goal={x=1,y=1},card_kind='ammo-turret',card_name='gun-turret'},outcome={what='destroyed'}},
    {id=3,tick=tick-30000,animals=41,target={kind='sector',goal={x=1,y=1},card_kind='solar-panel',card_name='solar-panel'},broke_in=true},
    {id=4,tick=tick,animals=58,target={kind='sector',goal={x=1,y=1},card_kind='mining-drill',card_name='electric-mining-drill'}}}
  for i,row in ipairs(rows) do storage.fed_wave_log[i]=row end
  local wave={id=4,group=group,phase='dispatched'}
  storage.fed_waves.records[4]=wave
  state('coming')
  wave.fought=tick
  state('fight')
  storage.qa_tree=read(window(player),true)
  wave.fought,wave.phase=nil,'breach'
  state('breach')
  for _,phase in ipairs{'holding','gathering','defending'} do
    wave.phase=phase
    state(phase)
  end
  for _,target in ipairs{{kind='breach'},{kind='trail'},{kind='trail',goal={x=1,y=1}}} do
    rows[4].target=target
    rows[4].outcome={what='dissolved'}
    show(player,'waiting')
    panel.sync(player,'waiting')
  end
  storage.fed_waves.records[4]=nil
  director.peak_tick=tick
  state('resting')
  director.peak_tick=nil
  director.recon_booked[99]=1
  state('scouting')
  director.recon_booked[99]=nil
  game.surfaces.nauvis.peaceful_mode=true
  state('peaceful')
  game.surfaces.nauvis.peaceful_mode=false
  storage.enemy_director.recruitment='none'
  map_rules.init()
  state('recruitment')
  storage.enemy_director.recruitment,storage.enemy_director.enabled='free-units',false
  map_rules.init()
  state('disabled')
  content(player,'help')
  show(player,'disabled')
  panel.sync(player,'disabled')
  show(player,'disabled')
  storage.enemy_director.enabled=true
  map_rules.init()
  storage.fed_waves,storage.fed_wave_log=waves,log_rows
  group.destroy()
end

local function model_states(player)
  local help=content(player,'help')
  for _,status in ipairs{'waiting','loading','ready','degraded','port-conflict'} do
    panel.sync(player,status)
    assert(help.model.row.title.caption[1]=='fed-panel.model-'..status)
    content(player,'overview')
    panel.sync(player,status)
    show(player,status)
    content(player,'help')
    panel.sync(player,status)
    show(player,status)
  end
end

local function controls(player)
  local tab=content(player,'settings')
  for _,level in ipairs{'easy','medium','hard','nightmare'} do
    raise('on_gui_click',player,tab.difficulty[level].button)
    assert(settings.global['fed-difficulty'].value==level and tab.difficulty[level].button.toggled,'the button for '..level..' set nothing')
    show(player,'waiting')
    content(player,'overview')
    show(player,'waiting')
    content(player,'settings')
  end
  for _,value in ipairs{'off','scouts','scouts-and-attacks'} do
    raise('on_gui_click',player,tab.exploring[value])
    assert(settings.global['fed-exploring'].value==value and tab.exploring[value].toggled,'the button for '..value..' set nothing')
    show(player,'waiting')
  end
  for _,minute in ipairs{30,60,120,0} do
    local button=tab.first_attack['m'..minute]
    raise('on_gui_click',player,button)
    assert(settings.global['fed-first-attack'].value==minute and button.toggled,'the button for minute '..minute..' set nothing')
    show(player,'waiting')
  end
  for _,setting in ipairs{'fed-dynamic-pauses','fed-night-attacks','fed-outpost-nests','fed-factory-growth','fed-experience','fed-native-pathing','fed-native-map-pacing'} do
    local box=tab.behaviour[setting].box
    local before=settings.global[setting].value
    for _,value in ipairs{not before,before} do
      box.state=value
      raise('on_gui_checked_state_changed',player,box)
      assert(settings.global[setting].value==value,setting..' did not change')
    end
  end
  tab=content(player,'resistances')
  local box=tab['fed-adaptation'].box
  for _,on in ipairs{false,true} do
    box.state=on
    raise('on_gui_checked_state_changed',player,box)
    assert(settings.global['fed-adaptation'].value==on and tab.rows.hard_1.enabled==on and tab.rows.hard.word.enabled==on,'the tick set nothing')
    show(player,'waiting')
  end
  for _,setting in ipairs(resistance_settings.list) do
    local field=tab.rows[setting.difficulty..'_'..setting.types]
    assert(field.text==tostring(setting.default),'the field of '..setting.name..' shows '..field.text)
    -- The words of the setting in the game's own menu.
    local menu=prototypes.mod_setting[setting.name]
    log({'',setting.name,' = ',menu.localised_name,' = ',menu.localised_description})
  end
  local field=tab.rows.hard_1
  local function type_in(text)
    field.text=text
    raise('on_gui_text_changed',player,field)
  end
  type_in('0')
  raise('on_gui_confirmed',player,field)
  assert(settings.global['fed-resistance-hard-1'].value==0 and map_rules.get().resistances.hard[1]==0,'the field set nothing')
  show(player,'waiting')
  type_in('400')
  show(player,'waiting')
  assert(field.text=='400' and settings.global['fed-resistance-hard-1'].value==0,'an update stored or changed what he types')
  raise('on_gui_click',player,tab.rows.hard.word)
  assert(field.text=='95' and settings.global['fed-resistance-hard-1'].value==95,'a click elsewhere stored '..settings.global['fed-resistance-hard-1'].value)
  -- A change from outside shows in the open window.
  settings.global['fed-resistance-hard-1']={value=80}
  assert(field.text=='80','the open window missed a change of the setting')
  assert(not pcall(function() settings.global['fed-resistance-hard-1']={value=96} end),'the menu takes more than the window')
  tab=content(player,'help')
  box=tab.test['fed-reference-mode'].box
  box.state=true
  raise('on_gui_checked_state_changed',player,box)
  assert(settings.global['fed-reference-mode'].value and tab.model.row.title.caption[1]=='fed-panel.model-reference')
  show(player,'reference')
  content(player,'overview')
  show(player,'reference')
  content(player,'help')
  box.state=false
  raise('on_gui_checked_state_changed',player,box)
  raise('on_gui_click',player,tab.check)
end

local function other_player(player)
  player.admin=false
  raise('on_player_demoted',player)
  local overview=content(player,'overview')
  assert(overview.situation.row.texts.title.caption[1]=='fed-panel.state-active' and not overview.facts.visible,'another player reads about the enemy')
  show(player,'waiting')
  local tab=content(player,'settings')
  assert(not tab.difficulty.easy.button.enabled and tab.difficulty.easy.button.tooltip[1]=='fed-panel.admin-required')
  local before=settings.global['fed-difficulty'].value
  raise('on_gui_click',player,tab.difficulty.easy.button)
  assert(settings.global['fed-difficulty'].value==before,'another player changed the difficulty')
  local box=tab.behaviour['fed-experience'].box
  box.state=not box.state
  raise('on_gui_checked_state_changed',player,box)
  assert(box.state==settings.global['fed-experience'].value,'the box kept what another player clicked')
  show(player,'waiting')
  local rows=content(player,'resistances').rows
  assert(not rows.easy_1.enabled and rows.easy.word.enabled,'another player can change the table, or it looks switched off')
  rows.easy_1.text='5'
  raise('on_gui_text_changed',player,rows.easy_1)
  raise('on_gui_confirmed',player,rows.easy_1)
  assert(settings.global['fed-resistance-easy-1'].value==25 and rows.easy_1.text=='25','another player changed a resistance')
  show(player,'waiting')
  local help=content(player,'help')
  assert(not help.check.enabled and help.export.enabled)
  show(player,'waiting')
  player.admin=true
  raise('on_player_promoted',player)
end

local function open_and_close(player)
  content(player,'settings')
  raise('on_gui_click',player,window(player).titlebar.close)
  assert(not player.gui.screen.enemy_director_panel,'close left the window open')
  local button=mod_gui.get_button_flow(player).enemy_director_open
  raise('on_gui_click',player,button)
  assert(window(player).body.pane.selected_tab_index==2,'the chosen tab was forgotten')
  assert(player.opened==window(player),'ESC would not close the window')
  local kept=window(player).body.pane.settings.content.difficulty.easy.button
  for _,tab in ipairs{'overview','settings','resistances','help'} do
    content(player,tab)
    local n=writes(function() panel.sync(player,'waiting') end)
    assert(n==0,'an update of '..tab..' without news wrote '..n..' times')
  end
  assert(kept.valid,'an update made a button anew')
  raise('on_gui_closed',player,window(player))
  assert(not player.gui.screen.enemy_director_panel,'ESC left the window open')
  raise('on_gui_click',player,button)
  raise('on_gui_click',player,window(player).titlebar.notice)
  assert(player.gui.screen.enemy_director_notice and not player.gui.screen.enemy_director_panel)
end

-- What an adapted animal resists stands above it while the player's mouse is on it. The game itself tells of the
-- animal under the mouse.
local function hover(player)
  local s,at=player.surface,player.position
  local rows={{'laser+physical',80},{'all',75}}
  local function lines()
    local list={}
    for _,line in ipairs(rendering.get_all_objects(script.mod_name)) do
      if line.type=='text' then list[#list+1]=line end
    end
    return list
  end
  for i,row in ipairs(rows) do
    local place=assert(s.find_non_colliding_position('big-biter',{at.x+4*i,at.y},4,.5))
    local animal=s.create_entity{name='big-biter',position=place,force='enemy'}
    resistance.mark(animal,row[1],row[2])
    player.update_selected_entity(animal.position)
    assert(player.selected==animal,'the player does not look at the animal')
    local shown=lines()
    assert(#shown==1 and shown[1].target.entity==animal and #shown[1].players==1 and shown[1].players[1]==player,'the line of '..row[1])
    log({'',row[1],' = ',shown[1].text})
    if i==1 then
      player.clear_selected_entity()
      assert(#lines()==0,'the line stays')
    else
      animal.die()
      assert(#lines()==0,'the line of a dead animal stays')
    end
  end
end

local production=script.get_event_handler(e.on_tick)
script.on_event(e.on_tick,function(event)
  if production then production(event) end
  local player=game.get_player(1)
  if not player or not script.test_arg or storage.qa_done then return end
  storage.qa_done=true
  -- Nobody holds a window open in the opening scene of a new map.
  if player.controller_type==defines.controllers.cutscene then player.exit_cutscene() end
  player.admin=true
  old_window(player)
  every_state(player)
  model_states(player)
  controls(player)
  other_player(player)
  storage.qa_tree_settings=content(player,'settings') and read(window(player),true)
  storage.qa_tree_resistances=content(player,'resistances') and read(window(player),true)
  storage.qa_tree_help=content(player,'help') and read(window(player),true)
  helpers.write_file('panel-tree.json',helpers.table_to_json{overview=storage.qa_tree,settings=storage.qa_tree_settings,resistances=storage.qa_tree_resistances,help=storage.qa_tree_help})
  open_and_close(player)
  hover(player)
  log('ENEMY-DIRECTOR-PASS director-panel')
  script.finish_test(true)
end)
