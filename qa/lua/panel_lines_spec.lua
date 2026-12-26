-- The Director's window: its four tabs in every state, for admins and for others, and the
-- support report's wave, question and work counts (spec 5.2.2, 5.2.13). Only engine services
-- are simulated; the director status the report reads is stubbed.
local gui=dofile('qa/lua/gui_fixture.lua')

local snapshot={enabled=true,reference=false,difficulty='medium',exploring='scouts-and-attacks',recruitment='free-units',
  surface_scope='nauvis',dynamic_pauses=true,experience=true,native_pathing=true,native_map_pacing=false,first_attack=0,night_attacks=false,outpost_nests=true,factory_growth=true,adaptation=true,economy={},
  resistances={easy={25,25,25},medium={50,50,25},hard={80,70,50},nightmare={90,80,75}}}
local FIELDS={['fed-difficulty']='difficulty',['fed-exploring']='exploring',['fed-dynamic-pauses']='dynamic_pauses',
  ['fed-experience']='experience',['fed-native-pathing']='native_pathing',['fed-native-map-pacing']='native_map_pacing',
  ['fed-reference-mode']='reference',['fed-first-attack']='first_attack',['fed-night-attacks']='night_attacks',
  ['fed-outpost-nests']='outpost_nests',['fed-factory-growth']='factory_growth',['fed-adaptation']='adaptation'}
-- The place of a setting in the snapshot: a field of it, or one of the three values of a difficulty.
local function place(key)
  local level,types=key:match('^fed%-resistance%-(%a+)%-(%d)$')
  if level then return snapshot.resistances[level],tonumber(types) end
  return snapshot,assert(FIELDS[key],key)
end
settings={global=setmetatable({},{__index=function(_,key) local t,k=place(key) return {value=t[k]} end})}
local toolbar=gui(nil,{})
package.preload['mod-gui']=function() return {get_button_flow=function() return toolbar end,button_style='button'} end
local changes=0
package.loaded['campaign.map_rules']={get=function() return snapshot end,
  -- The game tells of a changed setting within the change, and the open window is updated at once (control.lua).
  change=function(key,value)
    local t,k=place(key)
    changes,t[k]=changes+1,value
    package.loaded['interface.director_panel'].sync(game.get_player(1),'waiting')
  end}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
defines={group_state={moving=1,attacking_distraction=2,attacking_target=3}}

local director_status
remote={call=function(name,method)
  assert(name=='factorio-enemy-director' and method=='status','the report read something else than the director status')
  return assert(director_status,'the panel asked for the whole status')
end}
script={active_mods={base='2.1.28',director='0.30.0'},mod_name='director'}

local player={index=1,valid=true,admin=true,name='Ada',display_resolution={width=1920,height=1080},display_scale=1,force={index=1},gui={screen=gui(nil,{})}}
local nauvis={peaceful_mode=false}
local shared=false
game={tick=600000,is_multiplayer=function() return shared end,get_player=function() return player end,
  connected_players={player},surfaces={nauvis=nauvis},map_settings={unit_group={max_unit_group_size=200}}}
storage={fed_link={game_port=34197,pending={},status='ready',roles={tactic='ready',operation='ready'}},
  fed_director={credits=40,booked={},recon_booked={},scent={}}}
prototypes={entity={['gun-turret']={localised_name={'entity-name.gun-turret'}}},mod_data={}}

local budget=require('campaign.wave_budget')
local waves=require('campaign.waves')
local panel_ui=require('interface.director_panel')
local report=require('interface.support_report')

-- The words of every locale file, as the engine puts them together.
local locale,used={},{}
for _,file in ipairs{'panel','enemy-director','waves','front','roles','target-families'} do
  local section
  for line in io.lines('mod/locale/en/'..file..'.cfg') do
    line=line:gsub('\r$','')
    local name=line:match('^%[(.-)%]$')
    if name then section=name
    else
      local key,text=line:match('^([^=]+)=(.*)$')
      if key then
        assert(not locale[section..'.'..key],'two texts for '..section..'.'..key)
        locale[section..'.'..key]=text
      end
    end
  end
end
locale['entity-name.gun-turret']='Gun turret'
local function render(caption)
  if type(caption)~='table' then return tostring(caption) end
  if caption[1]=='' then
    local parts={}
    for i=2,#caption do parts[i-1]=render(caption[i]) end
    return table.concat(parts)
  end
  local text=assert(locale[caption[1]],'no locale text for '..tostring(caption[1]))
  used[caption[1]]=true
  text=text:gsub('__plural_for_parameter__(%d)__{1=(.-)|rest=(.-)}__',function(n,one,rest)
    return tonumber(caption[tonumber(n)+1])==1 and one or rest
  end)
  return (text:gsub('__(%d)__',function(n) return render(assert(caption[tonumber(n)+1],'no parameter '..n..' for '..caption[1])) end))
end

local function copy(value)
  if type(value)~='table' then return value end
  local result={}
  for key,child in pairs(value) do result[key]=copy(child) end
  return result
end
local function same(a,b)
  if type(a)~='table' or type(b)~='table' then return a==b end
  for key,value in pairs(a) do if not same(value,b[key]) then return false end end
  for key in pairs(b) do if a[key]==nil then return false end end
  return true
end

local function is(v,w,label) assert(v==w,(label or '')..': expected '..tostring(w)..', got '..tostring(v)) end
local function window() return assert(player.gui.screen.enemy_director_panel,'no window') end
local TABS={overview=1,settings=2,resistances=3,help=4}
local function read(element)
  render(element.caption or '') render(element.tooltip or '')
  if element.type=='label' and element.style.maximal_width then
    assert(element.style.single_line==false and element.style.maximal_width<=384,element.name..' runs out of the window')
  end
  for _,child in ipairs(element.children) do read(child) end
end
-- The content of the tab after a click on it, with every text of it read.
local function tab(name,status)
  local pane=window().body.pane
  if pane.selected_tab_index~=TABS[name] then
    pane.selected_tab_index=TABS[name]
    panel_ui.selected_tab({player_index=1,element=pane},status)
  end
  panel_ui.sync(player,status)
  read(window())
  return pane[name].content
end
local function click(element,status) panel_ui.click({player_index=1,element=element},status) end
local function situation(status)
  local row=tab('overview',status or 'waiting').situation.row
  return render(row.texts.title.caption),render(row.texts.detail.caption),render(row.texts.mode.words.caption),
    row.texts.mode.light.sprite,row.animal.sprite
end

-- The toolbar button of 0.34 becomes the symbol, and the window opens and closes with it.
do
  toolbar.add{type='button',name='enemy_director_open',caption='AI Enemy Director (WIP)'}
  panel_ui.sync(player,'waiting')
  local button=toolbar.enemy_director_open
  assert(button.type=='sprite-button' and button.sprite=='fed-symbol' and render(button.tooltip)=='Open the AI Enemy Director')
  panel_ui.sync(player,'waiting')
  assert(toolbar.enemy_director_open==button,'the toolbar button was made anew')
  local before=copy(storage)
  click(button,'waiting')
  is(player.opened,window(),'the window ESC closes')
  assert(same(storage,before),'drawing the window changed simulation state')
  click(button,'waiting')
  assert(not player.gui.screen.enemy_director_panel,'the toolbar button did not close the window')
  click(button,'waiting')
  click(window().titlebar.close,'waiting')
  assert(not player.gui.screen.enemy_director_panel,'close did not close the window')
  click(button,'waiting')
  panel_ui.closed{player_index=1,element=window()}
  assert(not player.gui.screen.enemy_director_panel,'ESC did not close the window')
  -- An element of another player, and one of another mod, do nothing.
  button.player_index=2
  click(button,'waiting')
  assert(not player.gui.screen.enemy_director_panel,'the click of another player opened the window')
  button.player_index=1
  click(toolbar.add{type='button',name='foreign'},'waiting')
  click(button,'waiting')
end
print('PASS the symbol on the toolbar opens and closes the window')

-- Each state in its words, the more pressing one first.
do
  storage.fed_brood={stock={},stock_size=0,scout_jobs={a={remaining=1}},assault_jobs={}}
  is(situation(),'All is quiet')
  is(select(2,situation()),'1 animal is growing in the nests.')
  storage.fed_brood.assault_jobs.b={remaining=51}
  is(select(2,situation()),'52 animals are growing in the nests.')
  is(select(3,situation()),'Medium  ·  own rules, no model')
  is(select(4,situation()),'utility/status_working')
  is(select(5,situation()),'entity/medium-biter')
  local director=storage.fed_director
  director.recon_booked={[4]=1}
  is(situation(),'Scouts are out')
  director.peak_tick=game.tick
  is(situation(),'The colonies rest')
  assert(select(2,situation()):find('keep coming'),'the text says that no group comes')
  local wave={id=7,phase='defending',group={valid=true,state=defines.group_state.attacking_target}}
  storage.fed_waves={records={[7]=wave},released={}}
  is(situation(),'The nests defend themselves')
  -- So does a defence the Director sent from the nests, until its fight is over. A party that builds does not.
  storage.fed_waves=nil
  storage.fed_combat={operations={[8]={kind='defend',phase='defend'}}}
  is(situation(),'The nests defend themselves')
  storage.fed_combat.operations[8].primary_end=1
  is(situation(),'The colonies rest')
  storage.fed_combat.operations={[9]={kind='build'}}
  is(situation(),'The colonies rest')
  storage.fed_combat=nil
  storage.fed_waves={records={[7]=wave},released={}}
  for _,row in ipairs{{'adopted','A wave gathers at its nest'},{'gathering','A wave gathers at its nest'},{'holding','A wave waits near your defenses'},
      {'staging','Your factory is under attack'},{'dispatched','Your factory is under attack'},{'breach','Your factory is under attack'}} do
    wave.phase=row[1]
    is(situation(),row[2],row[1])
  end
  wave.group.state=defines.group_state.moving
  is(situation(),'A wave heads for a breach')
  wave.phase='dispatched'
  is(situation(),'A wave is on its way')
  -- So does a wave under fire that looks for a way to the turret: walking.
  for _,phase in ipairs{'dispatched','staging'} do
    wave.phase,wave.hurt=phase,game.tick-200
    is(situation(),'Your factory is under attack',phase)
    wave.hurt=game.tick-201
    is(situation(),'A wave is on its way',phase)
  end
  wave.phase='home'
  wave.hurt=game.tick
  assert(situation()~='Your factory is under attack','a wave that walks home under fire attacks')
  wave.phase,wave.hurt='dispatched',nil
  -- A fight reads otherwise for some ticks, and a support group fights for its wave.
  wave.fought=game.tick-200
  is(situation(),'Your factory is under attack')
  wave.fought=game.tick-201
  is(situation(),'A wave is on its way')
  wave.support={group={valid=true,state=defines.group_state.attacking_distraction}}
  is(situation(),'Your factory is under attack')
  wave.support=nil
  -- The most pressing of several waves speaks, whichever the first is.
  storage.fed_waves.records[3]={id=3,phase='breach',group=wave.group}
  storage.fed_waves.records[9]={id=9,phase='gathering',group=wave.group}
  storage.fed_waves.records[11]={id=11,phase='home',group=wave.group}
  is(situation(),'A wave heads for a breach')
  is(tab('overview','waiting').facts.tiles.waves.row.texts.count.caption,2,'waves out')
  storage.fed_waves.records={[11]=storage.fed_waves.records[11]}
  is(situation(),'The colonies rest','a wave that walks home is no attack')
  nauvis.peaceful_mode=true
  is(situation(),'The aliens are peaceful')
  is(select(4,situation()),'utility/status_inactive')
  snapshot.reference=true
  is(situation('reference'),'A combat test is running')
  is(select(3,situation('reference')),'Medium  ·  combat test')
  snapshot.recruitment='none'
  is(situation(),'The Director is paused')
  snapshot.enabled=false
  is(situation('disabled'),'The Director is off on this map')
  is(select(3,situation('disabled')),'Medium')
  assert(not tab('overview','disabled').facts.visible,'figures on a disabled map')
  tab('help','disabled')
  snapshot.enabled,snapshot.recruitment,snapshot.reference,nauvis.peaceful_mode=true,'free-units',false,false
  for status,words in pairs{ready='model ready',loading='model is loading',degraded='own rules, model not available',['port-conflict']='own rules, UDP ports clash'} do
    is(select(3,situation(status)),'Medium  ·  '..words)
  end
  is(select(4,situation('loading')),'utility/status_yellow')
  director.peak_tick,director.recon_booked,storage.fed_waves=nil,{},nil
end
print('PASS the state of the colonies in words, the most pressing first')

-- The strength and the tiles, with the right number of each word.
do
  local rules=budget.rules(snapshot)
  local facts=tab('overview','waiting').facts
  local cap=budget.cap(storage.fed_director,rules)
  is(render(facts.strength.amount.caption),'40 of '..cap)
  is(facts.bar.value,math.min(1,40/cap))
  storage.fed_director.credits=0
  is(tab('overview','waiting').facts.bar.value,0)
  storage.fed_director.credits=6
  local function tile(name)
    local texts=tab('overview','waiting').facts.tiles[name].row.texts
    return texts.count.caption..' '..render(texts.word.caption)
  end
  is(facts.bar.value*budget.cap(storage.fed_director,rules)<=6,true)
  is(tile('waves'),'0 waves out') is(tile('scouts'),'0 scouts out') is(tile('growing'),'52 growing')
  storage.fed_director.recon_booked={[4]=3}
  storage.fed_waves={records={[1]={id=1,phase='holding',group={valid=true}}},released={}}
  is(tile('waves'),'1 wave out') is(tile('scouts'),'1 scout out')
  storage.fed_director.recon_booked={[4]=1,[9]=2}
  is(tile('scouts'),'2 scouts out')
  storage.fed_brood,storage.fed_waves,storage.fed_director.recon_booked=nil,nil,{}
  is(tile('growing'),'0 growing')
  is(select(2,situation()),'No animals are growing in the nests.')
end
print('PASS the strength and the three tiles')

-- The last four attacks, newest first.
do
  local function rows()
    local card,result=tab('overview','waiting').facts.attacks,{}
    assert(card.none.visible~=card.rows.visible,'the line for no attack stands beside attacks')
    for i=1,4 do
      if card.rows['age_'..i].visible and card.rows.visible then
        result[i]=table.concat({render(card.rows['age_'..i].caption),card.rows['count_'..i].caption,render(card.rows['target_'..i].caption),
          render(card.rows['result_'..i].caption),card.rows['light_'..i].sprite:match('status_(.*)')},'/')
      end
    end
    return result
  end
  storage.fed_wave_log=nil
  is(#rows(),0,'a world without a log')
  local tick=game.tick
  storage.fed_wave_log={
    {id=1,tick=0,animals=5,target={kind='sector',card_kind='radar'},outcome={what='done'}},
    {id=2,tick=tick-3600*62,units={['small-biter']=20,['medium-biter']=2},target={kind='sector',goal={x=1,y=1},card_kind='mining-drill'},outcome={what='done'}}}
  local got=rows()
  is(#got,2)
  is(got[1],'1 h/22/Building/went home/inactive')
  is(got[2],'2 h/5/Building/went home/inactive')
  local log=storage.fed_wave_log
  log[3]={id=3,tick=tick-3600*31,animals=36,target={kind='sector',goal={x=1,y=1},card_kind='ammo-turret',card_name='gun-turret'},outcome={what='destroyed'}}
  log[4]={id=4,tick=tick-3600*14,animals=41,target={kind='trail'},broke_in=true,outcome={what='destroyed'}}
  log[5]={id=5,tick=tick-3599,animals=58,called=true,target={kind='sector',card_kind='radar'}}
  storage.fed_waves={records={[5]={id=5,phase='dispatched',group={valid=true,state=defines.group_state.attacking_target}}},released={}}
  got=rows()
  is(got[1],'now/58/Breach/in the fight/yellow')
  is(got[2],'14 min/41/Pollution trail/broke in/not_working')
  is(got[3],'31 min/36/Gun turret/beaten/working')
  is(got[4],'1 h/22/Building/went home/inactive')
  -- The rows are written in place.
  local row=window().body.pane.overview.content.facts.attacks.rows.age_1
  storage.fed_waves.records[5].group.state=defines.group_state.moving
  is(rows()[1],'now/58/Breach/on its way/blue')
  storage.fed_waves.records[5].phase='home'
  is(rows()[1],'now/58/Breach/went home/inactive')
  -- The other half of a split wave speaks for the wave, the more pressing of the two first.
  storage.fed_waves.records={[5]={id=5,phase='home',group={valid=true}},[6]={id=6,half_of=5,phase='dispatched',group={valid=true}}}
  is(rows()[1],'now/58/Breach/on its way/blue')
  storage.fed_waves.records[6].fought=game.tick
  is(rows()[1],'now/58/Breach/in the fight/yellow')
  storage.fed_waves.records[5]=nil
  is(rows()[1],'now/58/Breach/in the fight/yellow')
  storage.fed_waves=nil
  is(rows()[1],'14 min/41/Pollution trail/broke in/not_working','a wave that is gone without an end')
  is(#rows(),4,'a row that is not shown leaves its place to an older one')
  log[5].outcome={what='dissolved'}
  is(rows()[1],'now/58/Breach/called off/inactive')
  assert(window().body.pane.overview.content.facts.attacks.rows.age_1==row,'an update made a row anew')
  -- Rows of 0.34: the events tell of the breach and the way in, and a building of a mod that is gone keeps its kind.
  log[5]={id=5,tick=tick,units={['small-biter']=3},target={kind='trail',goal={x=1,y=1}},events={{what='replan'},{what='inside'}},outcome={what='destroyed'}}
  is(rows()[1],'now/3/Turret/broke in/not_working')
  log[5]={id=5,tick=tick,animals=3,target={kind='sector',card_kind='electric-turret',card_name='gone'},events={{what='called'}},outcome={what='dissolved'}}
  is(rows()[1],'now/3/Breach/called off/inactive')
  log[5].events=nil
  is(rows()[1],'now/3/Turret/called off/inactive')
  log[5].target=nil
  is(rows()[1],'now/3/Breach/called off/inactive')
  log[5].target={kind='breach',goal={x=1,y=1}}
  is(rows()[1],'now/3/Breach/called off/inactive')
  storage.fed_wave_log=nil
end
print('PASS the last attacks: how long ago, how many, where and how they went')

-- The settings: every control shows its setting and changes it.
do
  local content=tab('settings','waiting')
  for level,words in pairs{easy='Attacks follow your pollution. Nests do not help each other. Scouts stay on your pollution.',
      medium='Attacks follow your pollution. The nests of one base help each other with up to 8 units. Scouts roam from minute 60.',
      hard='Attacks without your pollution. Nests within 96 tiles help each other with up to 16 units. Scouts roam from minute 30.',
      nightmare='Attacks without your pollution. Nests within 160 tiles help each other with up to 32 units. Scouts roam from minute 15.'} do
    click(content.difficulty[level].button,'waiting')
    is(snapshot.difficulty,level)
    for _,other in ipairs{'easy','medium','hard','nightmare'} do is(content.difficulty[other].button.toggled,other==level,other) end
    is(render(content.effect.words.caption),words)
    read(content)
  end
  snapshot.difficulty='nightmare'
  for _,value in ipairs{'off','scouts','scouts-and-attacks'} do
    click(content.exploring[value],'waiting')
    is(snapshot.exploring,value)
    for _,other in ipairs{'off','scouts','scouts-and-attacks'} do is(content.exploring[other].toggled,other==value,other) end
    is(render(content.effect.words.caption):find('without your pollution',1,true)~=nil,value=='scouts-and-attacks','what exploring lets the difficulty do')
  end
  assert(not content.behaviour['fed-adaptation'],'the tick for the adapted enemies stands in two tabs')
  local before=changes
  click(content.exploring['scouts-and-attacks'],'waiting')
  is(changes,before,'a click on the chosen button changed the setting')
  for _,minute in ipairs{120,60,30,0} do
    click(content.first_attack['m'..minute],'waiting')
    is(snapshot.first_attack,minute)
    for _,other in ipairs{0,30,60,120} do is(content.first_attack['m'..other].toggled,other==minute,other) end
  end
  is(content.behaviour.type..content.behaviour.column_count,'table2','the boxes stand in two columns')
  for setting,field in pairs{['fed-dynamic-pauses']='dynamic_pauses',['fed-experience']='experience',['fed-native-pathing']='native_pathing',
      ['fed-native-map-pacing']='native_map_pacing',['fed-night-attacks']='night_attacks',['fed-outpost-nests']='outpost_nests',
      ['fed-factory-growth']='factory_growth'} do
    local box=content.behaviour[setting].box
    is(box.state,snapshot[field],setting)
    -- One thing has one name, but for the one that is too long for a column.
    is(render(box.caption),setting=='fed-native-map-pacing' and 'Speed up native attacks' or locale['mod-setting-name.'..setting])
    is(#content.behaviour[setting].children,1,'a box without a line below it')
    is(render(box.tooltip),({['fed-dynamic-pauses']='New attacks of the Director pause for a while.',
      ['fed-outpost-nests']='On Hard and Nightmare, with enemy expansion.',
      ['fed-factory-growth']='The more land you build on, the more attacks, without an end.',['fed-native-map-pacing']='Pollution cost and expansion, all planets.'})[setting] or '')
    box.state=not box.state
    panel_ui.checked({player_index=1,element=box},'waiting')
    is(snapshot[field],box.state,setting)
  end
  snapshot.dynamic_pauses,snapshot.experience,snapshot.native_pathing,snapshot.native_map_pacing,snapshot.night_attacks,snapshot.outpost_nests,snapshot.factory_growth=true,true,true,false,false,true,true
  tab('settings','waiting')
end
print('PASS every setting has its control, and the difficulty tells its effect from the rules')

-- The resistances: the tick, a field for each setting with its value and its default, and the row of the difficulty in use.
do
  local DEFAULTS={easy={25,25,25},medium={50,50,25},hard={80,70,50},nightmare={90,80,75}}
  local function type_in(field,text)
    field.text=text
    panel_ui.typed{player_index=1,element=field,tick=game.tick}
  end
  local content=tab('resistances','waiting')
  local rows,box=content.rows,content['fed-adaptation'].box
  is(render(box.caption),locale['mod-setting-name.fed-adaptation'])
  is(render(rows.types_1.caption)..'/'..render(rows.types_2.caption)..'/'..render(rows.types_3.caption),'1 damage type/2 damage types/3 or more')
  is(#rows.children,rows.column_count*5,'a head and four rows')
  for level,defaults in pairs(DEFAULTS) do
    is(render(rows[level].word.caption),locale['string-mod-setting.fed-difficulty-'..level])
    for types,default in ipairs(defaults) do
      local field=rows[level..'_'..types]
      is(field.text,tostring(default),level..types)
      is(render(field.tooltip),'0 to 95. Default: '..default)
      for typed,percent in pairs{['0']=0,['7']=7,['63']=63,['95']=95,['96']=95,['1000']=95,['']=default} do
        snapshot.resistances[level][types]=default
        type_in(field,typed)
        is(snapshot.resistances[level][types],default,'stored before Enter')
        panel_ui.confirmed({player_index=1,element=field},'waiting')
        is(snapshot.resistances[level][types]..' '..field.text,percent..' '..percent,level..types..' with '..typed)
      end
      -- A change in the game's own menu shows in the open window, and the default stays what it was.
      for _,percent in ipairs{0,default} do
        snapshot.resistances[level][types]=percent
        tab('resistances','waiting')
        is(field.text,tostring(percent),'a change from outside')
        is(render(field.tooltip),'0 to 95. Default: '..default)
      end
    end
  end
  -- Leaving the field stores as well: a click elsewhere, another field, another tab, the window closed, or nothing
  -- typed any more. Until then an update of the window leaves the field alone.
  local field,other=rows.hard_1,rows.hard_2
  local ways={
    click=function() panel_ui.click({player_index=1,element=rows.hard.word},'waiting') end,
    field=function() type_in(other,'70') panel_ui.confirmed({player_index=1,element=other},'waiting') end,
    tab=function() tab('settings','waiting') content=tab('resistances','waiting') end,
    pause=function() game.tick=game.tick+300 panel_ui.sync(player,'waiting') end}
  for name,leave in pairs(ways) do
    type_in(field,'4')
    panel_ui.sync(player,'waiting')
    is(field.text..' '..snapshot.resistances.hard[1],'4 80',name..': an update while he types')
    type_in(field,'41')
    is(snapshot.resistances.hard[1],80,name..': stored with the second key')
    leave()
    is(field.text..' '..snapshot.resistances.hard[1],'41 41',name)
    snapshot.resistances.hard[1]=80
    tab('resistances','waiting')
  end
  -- From one field to the next by the keyboard, without a click.
  type_in(field,'41')
  type_in(other,'6')
  is(field.text..' '..snapshot.resistances.hard[1]..' '..other.text,'41 41 6','the first key in the next field')
  type_in(other,'65')
  panel_ui.confirmed({player_index=1,element=other},'waiting')
  is(snapshot.resistances.hard[1]..' '..snapshot.resistances.hard[2]..' '..other.text,'41 65 65','two fields one after another')
  snapshot.resistances.hard={80,70,50}
  tab('resistances','waiting')
  type_in(field,'42')
  panel_ui.closed{player_index=1,element=window()}
  is(snapshot.resistances.hard[1],42,'the window closed')
  panel_ui.open(player,'waiting')
  snapshot.resistances.hard[1]=80
  content=tab('resistances','waiting')
  rows,box=content.rows,content['fed-adaptation'].box
  for level in pairs(DEFAULTS) do
    snapshot.difficulty=level
    tab('resistances','waiting')
    for other in pairs(DEFAULTS) do
      is(rows[other].light.sprite,'utility/status_'..(other==level and 'working' or 'inactive'),other)
      is(render(rows[other].light.tooltip),other==level and 'The difficulty in use' or '')
    end
  end
  snapshot.difficulty='nightmare'
  -- With the tick off the whole table is grey.
  for _,on in ipairs{false,true} do
    box.state=on
    panel_ui.checked({player_index=1,element=box},'waiting')
    is(snapshot.adaptation,on)
    for _,element in ipairs{rows.types_1,rows.types_3,rows.easy.word,rows.nightmare.word,rows.easy_1,rows.nightmare_3} do is(element.enabled,on,element.name) end
  end
  -- Another player reads the table and changes nothing.
  player.admin=false
  tab('resistances','waiting')
  local before=changes
  local field=rows.hard_1
  assert(not field.enabled and not box.enabled and rows.hard.word.enabled,'another player can change the table, or it looks switched off')
  is(render(field.tooltip),'0 to 95. Default: 80\nOnly admins can change this.')
  type_in(field,'5')
  panel_ui.confirmed({player_index=1,element=field},'waiting')
  is(changes,before,'another player changed a resistance')
  is(field.text,'80','the field of another player keeps a wrong value')
  player.admin=true
  tab('resistances','waiting')
end
print('PASS the resistances: a tick, twelve fields and the difficulty in use')

-- The model and help: a sentence for every state.
do
  local probed,saved=0,0
  local bridge,support=require('inference.map_session'),require('interface.support_report')
  local probe,export=bridge.probe,support.export
  bridge.probe,support.export=function() probed=probed+1 end,function(p) is(p,player) saved=saved+1 end
  local steps={waiting=true,degraded=true,['port-conflict']=true}
  for status,light in pairs{waiting='inactive',loading='yellow',ready='working',degraded='not_working',['port-conflict']='not_working'} do
    local content=tab('help',status)
    is(content.model.row.light.sprite,'utility/status_'..light,status)
    is(content.model.row.title.caption[1],'fed-panel.model-'..status)
    is(content.model.words.caption[1],'fed-panel.model-'..status..'-text')
    is(content.steps.visible,steps[status]==true,'steps in '..status)
    assert(content.check.visible and content.check.enabled)
    shared=true
    content=tab('help',status)
    is(content.model.words.caption[1],'fed-panel.model-'..(({waiting='shared',['port-conflict']='port-conflict-shared'})[status] or status)..'-text')
    is(content.steps.visible,false,'steps for one who joins')
    shared=false
  end
  is(render(tab('help','port-conflict').model.words.caption):match('port (%d+)'),'34197')
  shared=true
  local clash=render(tab('help','port-conflict').model.words.caption)
  assert(clash:find('port 34197',1,true) and clash:find('single player',1,true),'the host does not read what to do: '..clash)
  shared=false
  local content=tab('help','waiting')
  is(render(content.steps.port.caption),'Factorio listens on UDP port 34197.')
  click(content.check,'waiting')
  click(content.export,'waiting')
  is(probed,1) is(saved,1)
  local box=content.test['fed-reference-mode'].box
  box.state=true
  panel_ui.checked({player_index=1,element=box},'waiting')
  is(snapshot.reference,true)
  read(content)
  is(render(content.model.row.title.caption),'The combat test is on')
  assert(not content.check.visible)
  click(content.check,'reference')
  is(probed,1,'the combat test asked the host')
  snapshot.reference=false
  -- Another player saves a report of their own but asks no host.
  player.admin=false
  content=tab('help','waiting')
  assert(not content.check.enabled and render(content.check.tooltip)=='Only admins can change this.' and content.export.enabled~=false)
  click(content.check,'waiting')
  click(content.export,'waiting')
  is(probed,1) is(saved,2)
  player.admin=true
  bridge.probe,support.export=probe,export
end
print('PASS the model in every state, the steps to it and the support report')

-- Another player reads no more than whether the Director is on, and changes nothing.
do
  player.admin=false
  storage.fed_waves={records={[1]={id=1,phase='dispatched',group={valid=true}}},released={}}
  local title,detail,mode=situation()
  is(title,'The Director is on') is(detail,'Only admins see what the colonies are doing.') is(mode,'Nightmare  ·  own rules, no model')
  assert(not tab('overview','waiting').facts.visible,'another player sees the figures')
  local content=tab('settings','waiting')
  local before=changes
  for _,button in ipairs{content.difficulty.easy.button,content.exploring.off,content.first_attack.m30} do
    assert(not button.enabled and render(button.tooltip)=='Only admins can change this.')
    click(button,'waiting')
  end
  local box=content.behaviour['fed-experience'].box
  assert(not box.enabled and render(box.tooltip)=='Only admins can change this.')
  is(render(content.behaviour['fed-outpost-nests'].box.tooltip),'On Hard and Nightmare, with enemy expansion.\nOnly admins can change this.')
  box.state=false
  panel_ui.checked({player_index=1,element=box},'waiting')
  is(box.state,true,'the box of another player keeps a wrong state')
  is(changes,before,'another player changed a setting')
  snapshot.enabled=false
  is(situation('disabled'),'The Director is off on this map')
  snapshot.enabled,storage.fed_waves=true,nil
  player.admin=true
  assert(tab('settings','waiting').difficulty.easy.button.enabled,'a promoted player cannot change the settings')
end
print('PASS another player sees the state alone and grey settings')

-- The chosen tab stays, per player, and an update without news writes and makes nothing.
do
  tab('settings','waiting')
  local button=window().body.pane.settings.content.difficulty.easy.button
  local elements=require('interface.elements')
  local put,writes=elements.put,0
  elements.put=function(element,field,value)
    -- The engine gives an empty tooltip back as nil.
    local function read(_,key) return (key~='tooltip' or element[key]~='') and element[key] or nil end
    put(setmetatable({},{__index=read,__newindex=function(_,key,v) writes,element[key]=writes+1,v end}),field,value)
  end
  for name in pairs(TABS) do
    tab(name,'waiting')
    writes=0
    panel_ui.sync(player,'waiting')
    is(writes,0,'an update of '..name..' without news')
  end
  elements.put=put
  local longer={caption={'key'}}
  put(longer,'caption',{'key',7})
  local noted={tooltip={'key'}}
  put(noted,'tooltip','')
  is(noted.tooltip,'','a tooltip that is taken away')
  is(#longer.caption,2,'a text that got a parameter')
  tab('settings','waiting')
  is(window().body.pane.settings.content.difficulty.easy.button,button,'the button after updates')
  click(window().titlebar.close,'waiting')
  click(toolbar.enemy_director_open,'waiting')
  is(window().body.pane.selected_tab_index,2,'the chosen tab')
  assert(window().body.pane.settings.content.difficulty.nightmare.button.toggled,'the tab it opens on is not up to date')
  player.index=2
  -- Up to 0.40 the number of the tab was kept, when there were three.
  for tab_kept,index in pairs{help=4,[3]=1} do
    storage.fed_panel_tabs[2]=tab_kept
    player.gui.screen.enemy_director_panel.destroy()
    panel_ui.open(player,'waiting')
    is(window().body.pane.selected_tab_index,index,'the tab of the other player')
  end
  panel_ui.forget(2)
  is(storage.fed_panel_tabs[2],nil) is(storage.fed_panel_tabs[1],'settings')
  player.index=1
end
print('PASS the chosen tab stays and an update writes only what differs')

-- A window of 0.34 that stood open in the save is built anew where it stood.
do
  window().destroy()
  local old=player.gui.screen.add{type='frame',name='enemy_director_panel'}
  old.add{type='label',name='host_status'}
  old.location={x=40,y=50}
  panel_ui.sync(player,'waiting')
  assert(not old.valid and window().body,'the old window stayed')
  is(window().location,old.location,'the place of the window')
  is(player.opened,window())
  -- So is one of three tabs, which 0.35 to 0.40 built.
  local three=window()
  three.tags={fed_version=2}
  panel_ui.sync(player,'waiting')
  assert(not three.valid and window().body.pane.resistances,'the window of three tabs stayed')
  click(window().titlebar.notice,'waiting')
  assert(player.gui.screen.enemy_director_notice and not player.gui.screen.enemy_director_panel,'the question mark shows no notice')
end
print('PASS a window of an older save is built anew')

-- A click in a window of 0.34 before the first update builds the new one and does nothing else.
do
  if player.gui.screen.enemy_director_panel then window().destroy() end
  local old=player.gui.screen.add{type='frame',name='enemy_director_panel'}
  local take=old.add{type='button',name='contact',tags={fed_echo=7,fed_action='take'}}
  click(take,'waiting')
  assert(not old.valid and window().body,'the old window stayed after a click')
end
print('PASS a click in a window of an older save builds the new one')

-- The window fits the screen: 512 units of content where there is room, less at a large scale.
do
  local function height(width,high,scale)
    player.display_resolution,player.display_scale={width=width,height=high},scale
    panel_ui.sync(player,'waiting')
    local pane,result=window().body.pane,nil
    for name in pairs(TABS) do
      local style=pane[name].style
      is(style.minimal_height,style.maximal_height,name)
      is(style.maximal_height,result or style.maximal_height,'the tabs differ')
      result=style.maximal_height
    end
    return result
  end
  is(height(1920,1080,1),512) is(height(1280,720,1),512) is(height(1920,1080,1.5),512)
  is(height(1920,1080,2),428) is(height(1366,768,1.25),502) is(height(1280,720,1.25),464)
  is(height(640,480,4),120,'a tab never vanishes')
  local centred=0
  window().force_auto_center=function() centred=centred+1 end
  height(640,480,4)
  is(centred,0,'an update moved the window')
  height(1920,1080,2)
  is(centred,1,'a window that changed its size stays off the screen')
  window().destroy()
  panel_ui.open(player,'waiting')
  is(window().body.pane.overview.style.maximal_height,428,'the height at opening')
end
print('PASS the window fits the screen at every scale')

-- Every text of the window is shown somewhere.
for key in pairs(locale) do
  assert(not key:find('^fed%-panel%.') or used[key],'a dead text: '..key)
end
print('PASS the window has no dead text')

-- The support report copies the waves, the questions and the work for admins only.
local exported
helpers={table_to_json=function(value) exported=value return '{}' end,write_file=function() end}
director_status={status='ready',difficulty='medium',
  waves={commanded=7,holding=2,engaged=3,breaches=1,released={small=2},cycle={}},
  questions={asked={wave=10},answered={wave=7},late={wave=1},defaulted={wave=4},
    latency={operation={p50=900,p95=2400},tactic={p50=700,p95=1500}}},
  work={nests_observed=12,waves_polled=30,breach_entries=2,follow_steps=5},
  funnel={recon_launched=9,raids_launched=14,raids_ended=13,
    by_kind={raids_launched={defend=3,front=11},raids_ended={defend=3,front=10},recon_launched={scout=9}}}}
local viewer={index=1,admin=false,print=function() end}
report.export(viewer)
assert(exported.waves==nil and exported.questions==nil and exported.work==nil,'a non-admin report carries wave, question or work counts')
viewer.admin=true
report.export(viewer)
assert(same(exported.waves,director_status.waves),'the report lost the wave counts')
assert(same(exported.work,director_status.work),'the report lost the work counts')
local questions=assert(exported.questions,'the report lost the question counts')
for _,field in ipairs{'asked','answered','late','defaulted','latency'} do
  assert(same(questions[field],director_status.questions[field]),'the question counts lost '..field)
end
assert(questions.model_decided_share==7/(7+4),'the model-decided share is not answered over answered and defaulted: '
  ..tostring(questions.model_decided_share))
-- The same from the status the question layer gives.
do
  local session=require('inference.map_session')
  for field,n in pairs{asked=4,answered=3,late=2,defaulted=1} do
    for _=1,n do session.tally('wave',field) end
  end
  storage.fed_decision_counts.operation={round_trip_ticks={60,120}}
  director_status.questions=require('campaign.wave_decisions').status()
  report.export(viewer)
  local q=exported.questions
  assert(q.asked.wave==4 and q.answered.wave==3 and q.late.wave==2 and q.defaulted.wave==1,
    'the report does not read the counts of the question layer')
  assert(q.latency.operation.p50==1000 and q.latency.operation.p95==2000 and q.model_decided_share==.75,
    'the report does not read the latency and the share of the question layer')
  storage.fed_decision_counts=nil
end
director_status.questions={asked={},answered={},late={},defaulted={},latency={}}
report.export(viewer)
assert(exported.questions.model_decided_share==nil,'a share was reported with no decision made')
director_status.questions=nil
director_status.work=nil
director_status.waves=nil
report.export(viewer)
assert(exported.questions==nil and exported.work==nil and exported.waves==nil,'absent counts were invented')
print('PASS the support report copies waves, questions with the model-decided share, and work for admins only')

-- Retired names and stages: the funnel shows the live stages only, and the planner window is named for what it is.
director_status.funnel={recon_launched=9,raids_launched=14,raids_ended=13,
  by_kind={raids_launched={defend=3,front=11},raids_ended={defend=3,front=10},recon_launched={scout=9}}}
director_status.raid_reviews={{start_tick=1,scans=2}}
report.export(viewer)
local funnel=exported.funnel
assert(funnel.raids_launched==nil and funnel.raids_ended==nil and funnel.by_kind.raids_launched==nil
  and funnel.by_kind.raids_ended==nil,'the report keeps the retired raid totals')
assert(funnel.defenses_launched==3 and funnel.defenses_ended==3,'the report lost the live defense stages')
assert(funnel.recon_launched==9 and funnel.by_kind.recon_launched.scout==9,'the report lost the other stages')
assert(exported.raid_reviews==nil and same(exported.planner_reviews,director_status.raid_reviews),
  'the planner window keeps its raid name')
director_status.funnel={recon_launched=9,raids_launched=2,raids_ended=1,by_kind={}}
report.export(viewer)
assert(exported.funnel.defenses_launched==0 and exported.funnel.defenses_ended==0,'a world without defenses reports some')
assert(exported.schema_version==4,'the report changed its shape without a new schema version')
print('PASS the report shows the live funnel stages under their own names')

-- The wave and trail log: admins read both lists, others neither, and a status without them invents none.
director_status.wave_log={waves={{id=7,base=1,tick=900,target={kind='sector'}}},trails={{base=1,tick=800,['end']='budget'}}}
viewer.admin=false
report.export(viewer)
assert(exported.wave_log==nil and exported.trail_log==nil,'a non-admin report carries the wave or trail log')
viewer.admin=true
report.export(viewer)
assert(same(exported.wave_log,director_status.wave_log.waves),'the report lost the wave log')
assert(same(exported.trail_log,director_status.wave_log.trails),'the report lost the trail log')
director_status.wave_log=nil
report.export(viewer)
assert(exported.wave_log==nil and exported.trail_log==nil,'an absent log was invented')
print('PASS the report shows the wave and trail log to admins only')
