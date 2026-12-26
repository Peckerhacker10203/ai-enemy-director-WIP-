-- How much attack waves may resist: the tick that turns the adapted enemies on and off, and the highest resistance of
-- each difficulty by the number of damage types of the defense.
local elements=require('interface.elements')
local resistances=require('campaign.resistance_settings')
local resistances_tab={}

-- The names of the difficulties take what the three columns of fields leave of the width.
local SPACING,FIELD=4,96

local function field_name(setting) return setting.difficulty..'_'..setting.types end

function resistances_tab.build(content)
  elements.checkbox(content,'fed-adaptation')
  elements.text(content,'words',{'fed-panel.resistances-text'},elements.width)
  local rows=content.add{type='table',name='rows',column_count=4}
  rows.style.horizontal_spacing=SPACING
  rows.style.vertical_spacing=8
  rows.style.top_margin=6
  rows.add{type='empty-widget',name='corner'}
  for types=1,3 do elements.text(rows,'types_'..types,{'fed-panel.resistance-types-'..types},FIELD) end
  for _,setting in ipairs(resistances.list) do
    if setting.types==1 then
      local head=elements.flow(rows,setting.difficulty,'horizontal',SPACING)
      head.style.width=elements.width-3*(FIELD+SPACING)
      elements.dot(head,'light')
      head.add{type='label',name='word',caption={'string-mod-setting.fed-difficulty-'..setting.difficulty}}
    end
    local field=rows.add{type='textfield',name=field_name(setting),numeric=true,allow_decimal=false,allow_negative=false,
      lose_focus_on_confirm=true,tags={fed_setting=setting.name,fed_least=resistances.least,fed_most=resistances.most}}
    field.style.width=FIELD
    field.style.horizontal_align='right'
  end
end

function resistances_tab.update(content,view)
  local options,rows=view.options,content.rows
  local on=options.adaptation
  elements.update_checkbox(content,'fed-adaptation',on,view.admin)
  for types=1,3 do elements.put(rows['types_'..types],'enabled',on) end
  for _,setting in ipairs(resistances.list) do
    if setting.types==1 then
      local head,used=rows[setting.difficulty],options.difficulty==setting.difficulty
      elements.put(head.light,'sprite',elements.light(used and 'working' or 'inactive'))
      elements.put(head.light,'tooltip',used and {'fed-panel.resistance-in-use'} or '')
      elements.put(head.word,'enabled',on)
    end
    local field=rows[field_name(setting)]
    local percent=options.resistances[setting.difficulty][setting.types]
    if field~=view.typing then elements.put(field,'text',tostring(percent)) end
    elements.put(field,'enabled',on and view.admin)
    elements.put(field,'tooltip',elements.hint(view.admin,
      {'fed-panel.resistance-default',resistances.least,resistances.most,setting.default}))
  end
end

return resistances_tab
