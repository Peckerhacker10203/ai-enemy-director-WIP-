-- The Director's window: it opens and closes it, keeps the open tab up to date and hands each
-- click to what it is for. The tabs build and update their own content (overview_tab,
-- settings_tab, resistances_tab, help_tab). Every control says by its tags what it does, which only this mod
-- can write and read.
local mod_gui = require('mod-gui')
local world = require('campaign.map_rules')
local diagnostics = require('interface.support_report')
local bridge = require('inference.map_session')
local player_notice = require('interface.player_notice')
local elements = require('interface.elements')

local ui = {}
local open_name = 'enemy_director_open'
local panel_name = 'enemy_director_panel'
-- The shape of the window. One of another shape, kept open in a save, is built anew.
local version = 4
-- The content of a tab is 512 units high, so that no tab needs a scroll bar. Where the screen
-- has no room for that it is what the frame, the title and the tabs (112 units) leave of it.
local content_height, frame_height, least_height = 512, 112, 120
-- A number that nobody types on is stored after so many ticks, with the next update of the open window.
local still_ticks = 300

local tabs = {
  {name = 'overview', content = require('interface.overview_tab')},
  {name = 'settings', content = require('interface.settings_tab')},
  {name = 'resistances', content = require('interface.resistances_tab')},
  {name = 'help', content = require('interface.help_tab')}
}

local function fits(panel) return panel.tags.fed_version == version end

-- The place of the tab each player chose last, kept by its name. Saves up to 0.40 kept its number among three tabs:
-- those players begin with the first tab.
local function chosen(index)
  local name = storage.fed_panel_tabs and storage.fed_panel_tabs[index]
  for place, tab in ipairs(tabs) do
    if tab.name == name then return place end
  end
  return 1
end

local function choose(index, place)
  storage.fed_panel_tabs = storage.fed_panel_tabs or {}
  storage.fed_panel_tabs[index] = tabs[place].name
end

function ui.forget(index)
  if storage.fed_panel_tabs then storage.fed_panel_tabs[index] = nil end
  if storage.fed_panel_typing then storage.fed_panel_typing[index] = nil end
end

local function build_titlebar(panel)
  local titlebar = elements.flow(panel, 'titlebar', 'horizontal', 8)
  titlebar.drag_target = panel
  elements.icon(titlebar, 'symbol', 'fed-symbol', 24).ignored_by_interaction = true
  titlebar.add{type = 'label', name = 'title', caption = {'fed-panel.title'}, style = 'frame_title', ignored_by_interaction = true}
  local drag_space = titlebar.add{type = 'empty-widget', name = 'drag', style = 'draggable_space_header', ignored_by_interaction = true}
  drag_space.style.horizontally_stretchable = true
  drag_space.style.height = 24
  -- The game's own question mark sprite is black, too dark for this button.
  local notice = titlebar.add{type = 'button', name = 'notice', caption = '?', style = 'frame_action_button',
    tooltip = {'enemy-director.notice-link'}, tags = {fed_action = 'notice'}}
  notice.style.font_color = {1, 1, 1}
  titlebar.add{type = 'sprite-button', name = 'close', sprite = 'utility/close', style = 'frame_action_button',
    tooltip = {'fed-panel.close'}, tags = {fed_action = 'close'}}
end

local function build(player)
  local panel = player.gui.screen.add{type = 'frame', name = panel_name, direction = 'vertical', tags = {fed_version = version}}
  build_titlebar(panel)
  local body = panel.add{type = 'frame', name = 'body', direction = 'vertical', style = 'inside_deep_frame'}
  local pane = body.add{type = 'tabbed-pane', name = 'pane', tags = {fed_tabs = true}}
  for _, tab in ipairs(tabs) do
    local head = pane.add{type = 'tab', name = tab.name .. '_tab', caption = {'fed-panel.tab-' .. tab.name}}
    local scroll = pane.add{type = 'scroll-pane', name = tab.name, style = 'naked_scroll_pane',
      horizontal_scroll_policy = 'never', vertical_scroll_policy = 'auto-and-reserve-space'}
    scroll.style.left_padding = 8
    tab.content.build(elements.flow(scroll, 'content', 'vertical', 8))
    pane.add_tab(head, scroll)
  end
  pane.selected_tab_index = chosen(player.index)
  return panel
end

-- Fits the window to the screen of the player; one that changes its size comes to the middle.
local function fit(player, panel)
  local room = math.floor(player.display_resolution.height / player.display_scale) - frame_height
  local height = math.max(least_height, math.min(content_height, room))
  local pane = panel.body.pane
  if pane[tabs[1].name].style.maximal_height == height then return end
  for _, tab in ipairs(tabs) do pane[tab.name].style.height = height end
  panel.force_auto_center()
end

-- How the mod runs: the model's state, or that there is nothing for it to do.
local function run_mode(options, status)
  if not options.enabled then return 'disabled' end
  if options.reference then return 'reference' end
  return status == 'reference' and 'waiting' or status or 'waiting'
end

-- The field with a number the player has typed and not stored yet, and when he typed last:
-- storage.fed_panel_typing[player] = {field=, tick=}.
local function typing(index)
  local entry = storage.fed_panel_typing and storage.fed_panel_typing[index]
  return entry and entry.field, entry and entry.tick
end

local function change(player, tags, value)
  if player.admin and value ~= settings.global[tags.fed_setting].value then world.change(tags.fed_setting, value) end
end

-- The number typed is stored, the nearest one that the field takes. An empty field changes nothing. entry: what the
-- player types on now, if he does. It is noted first, as the change updates the window at once.
local function store_typed(player, entry)
  local field = typing(player.index)
  if entry or field then
    storage.fed_panel_typing = storage.fed_panel_typing or {}
    storage.fed_panel_typing[player.index] = entry
  end
  local value = field and field.valid and tonumber(field.text)
  if value and not (entry and entry.field == field) then
    change(player, field.tags, math.max(field.tags.fed_least, math.min(field.tags.fed_most, value)))
  end
end

-- Only the tab the player sees is updated; the others are when they are chosen.
local function update(player, panel, status)
  local options = world.get()
  local pane = panel.body.pane
  local tab = tabs[pane.selected_tab_index]
  tab.content.update(pane[tab.name].content, {options = options, admin = player.admin, status = run_mode(options, status),
    shared = game.is_multiplayer(), game_port = storage.fed_link.game_port, typing = typing(player.index)})
end

local function toolbar(player)
  local buttons = mod_gui.get_button_flow(player)
  local button = buttons[open_name]
  -- Up to 0.34 it was a button with the mod's name on it.
  if button and button.type ~= 'sprite-button' then
    button.destroy()
    button = nil
  end
  if not button then
    buttons.add{type = 'sprite-button', name = open_name, sprite = 'fed-symbol', style = mod_gui.button_style,
      tooltip = {'fed-panel.open'}, tags = {fed_action = 'open'}}
  end
end

function ui.sync(player, status)
  if not player or not player.valid then return end
  toolbar(player)
  local panel = player.gui.screen[panel_name]
  if not panel or not world.get() then return end
  if not fits(panel) then return ui.open(player, status) end
  local _, typed = typing(player.index)
  if typed and game.tick - typed >= still_ticks then store_typed(player) end
  fit(player, panel)
  update(player, panel, status)
end

function ui.open(player, status)
  if not world.get() then return end
  local panel = player.gui.screen[panel_name]
  local place
  if panel and not fits(panel) then
    place = panel.location
    panel.destroy()
    panel = nil
  end
  if not panel then
    panel = build(player)
    fit(player, panel)
    if place then panel.location = place end
  end
  update(player, panel, status)
  player.opened = panel
end

local actions = {}
function actions.open(player, panel, status)
  if panel then panel.destroy() else ui.open(player, status) end
end
function actions.close(_, panel) panel.destroy() end
function actions.notice(player, panel)
  panel.destroy()
  player_notice.show(player, true)
end
function actions.export(player) diagnostics.export(player) end
function actions.check(player)
  local options = world.get()
  if player.admin and options.enabled and not options.reference and not game.simulation then bridge.probe() end
end

-- The player and the element of an event on an element of their own.
local function own(event)
  local player, element = game.get_player(event.player_index), event.element
  if player and element and element.valid and element.player_index == player.index then return player, element end
end

-- The same. The game tells of no field that is left, so what was typed is stored as the player does something elsewhere.
local function source(event)
  local player, element = own(event)
  if player and element ~= typing(player.index) then store_typed(player) end
  return player, element
end

function ui.click(event, status)
  local player, element = source(event)
  if not player or player_notice.click(player, element) then return end
  local panel, tags = player.gui.screen[panel_name], element.tags
  -- The buttons of an older window meant something else.
  if panel and not fits(panel) then return ui.open(player, status) end
  if tags.fed_action and (panel or tags.fed_action == 'open') then
    actions[tags.fed_action](player, panel, status)
  elseif panel and tags.fed_value then
    change(player, tags, tags.fed_value)
    update(player, panel, status)
  end
end

function ui.checked(event, status)
  local player, element = source(event)
  if not player or not element.tags.fed_setting then return end
  change(player, element.tags, element.state)
  update(player, player.gui.screen[panel_name], status)
end

-- A field for a number holds the least and the most it takes in its tags.
function ui.typed(event)
  local player, element = own(event)
  if not player or not element.tags.fed_most then return end
  store_typed(player, {field = element, tick = event.tick})
end

function ui.confirmed(event, status)
  local player, element = source(event)
  if not player or not element.tags.fed_most then return end
  store_typed(player)
  update(player, player.gui.screen[panel_name], status)
end

function ui.selected_tab(event, status)
  local player, element = source(event)
  if not player or not element.tags.fed_tabs then return end
  choose(player.index, element.selected_tab_index)
  update(player, player.gui.screen[panel_name], status)
end

function ui.closed(event)
  local player, element = source(event)
  if player and (element == player.gui.screen[panel_name] or element == player.gui.screen.enemy_director_notice) then
    element.destroy()
  end
end

return ui
