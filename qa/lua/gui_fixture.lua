-- Model only the element ownership and named-child operations used by the Lua fixtures.
-- An element raises as the engine does for a second child of one name and for a text it cannot take.
local rules = dofile('qa/lua/engine_rules.lua')
-- The engine reads element.value and the like as the attribute, never as a child of that name.
local attributes = {}
for name in ('add add_tab anchor auto_center badge_text caption children clear column_count destroy direction draw_vertical_lines '
    .. 'elem_type enabled entity focus force gui icon_selector index items location locked name number numeric opacity parent '
    .. 'player_index position quality read_only resize_to_sprite selectable selected_index selected_tab_index sprite state style '
    .. 'surface_index switch_state tabs tags text toggled tooltip type valid value visible zoom'):gmatch('%S+') do
  attributes[name] = true
end
-- Setting the height of a style sets its least and its greatest height, as in the engine.
local function style()
  return setmetatable({}, {__newindex=function(self, key, value)
    if key == 'height' then self.minimal_height, self.maximal_height = value, value else rawset(self, key, value) end
  end})
end
local function gui(parent, spec, index)
  if parent and spec.name then
    assert(not attributes[spec.name], 'a child with the name of an attribute: ' .. spec.name)
    assert(not (parent[spec.name] and parent[spec.name].valid), 'a second child ' .. spec.name)
  end
  rules.text(spec.caption)
  rules.text(spec.tooltip)
  local element = {name=spec.name or '', type=spec.type, parent=parent, style=style(), children={}, valid=true,
    caption=spec.caption, items=spec.items, selected_index=spec.selected_index or spec.items and 0, enabled=true, visible=true,
    player_index=parent and parent.player_index or index or 1, tags=spec.tags or {}, tooltip=spec.tooltip or '',
    sprite=spec.sprite, text=spec.type == 'textfield' and (spec.text or '') or nil, column_count=spec.column_count, state=spec.state, value=spec.value, toggled=spec.toggled or false}
  element.add = function(child) return gui(element, child) end
  element.clear = function()
    for _, child in ipairs(element.children) do
      if child.name ~= '' then element[child.name] = nil end
      child.valid = false
    end
    element.children = {}
  end
  element.destroy = function()
    element.valid = false
    if parent and element.name ~= '' then parent[element.name] = nil end
  end
  element.force_auto_center = function() end
  if spec.type == 'tabbed-pane' then
    element.tabs = {}
    element.add_tab = function(tab, content) element.tabs[#element.tabs+1] = {tab=tab, content=content} end
  end
  if parent then
    parent.children[#parent.children+1] = element
    if element.name ~= '' then parent[element.name] = element end
  end
  return element
end

return gui
