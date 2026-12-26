-- What the engine demands of its arguments, for the services the fixtures put in its place.
-- They raise where Factorio 2.0.77, 2.1.25 and 2.1.28 raised when each case was tried in them,
-- and where the engine takes a mistake in silence: a field it does not know, a negative radius,
-- a limit that is no whole number, a search without a place.
local rules={}

local function set(text)
  local names={}
  for name in text:gmatch('%S+') do names[name]=true end
  return names
end
local function only(row,known,what)
  for key in pairs(row) do assert(known[key],what..' has no field '..tostring(key)) end
end
local function finite(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end
local function place(p,what)
  assert(type(p)=='table' and finite(p.x or p[1]) and finite(p.y or p[2]),what..' is no position')
end

-- What script.on_event takes: filters only for one event that knows them. With several events
-- even a nil third argument is refused.
local FILTERED=set('on_entity_damaged on_entity_died on_built_entity on_robot_built_entity on_entity_cloned script_raised_built script_raised_revive')
function rules.registration(event,handler,...)
  assert(event~=nil,'an event that does not exist')
  if select('#',...)==0 then return end
  local filters=...
  assert(type(event)~='table','Filters can only be used when registering single non custom-input events.')
  if filters==nil then return end
  assert(FILTERED[event],tostring(event)..' takes no filters')
  for _,row in ipairs(filters) do
    assert(row.filter=='final-damage-amount' and event==defines.events.on_entity_damaged and row.comparison and type(row.value)=='number' or
      row.filter=='type' and type(row.type)=='string' or row.filter=='name' and type(row.name)=='string' or row.filter=='turret' or row.filter=='vehicle','no such filter: '..tostring(row.filter))
  end
end

-- The fields of each command, a * marks the ones it needs.
local COMMANDS={attack='target*',go_to_location='destination destination_entity pathfind_flags radius',
  compound='structure_type* commands*',group='group* use_group_distraction',attack_area='destination* radius*',
  wander='radius wander_in_group ticks_to_wait',build_base='destination* ignore_planner',flee='from*',stop='ticks_to_wait'}
local needed,known={},{}
for name,fields in pairs(COMMANDS) do
  needed[name]={}
  for field in fields:gmatch('(%S+)%*') do needed[name][#needed[name]+1]=field end
  known[name]=set('type distraction '..fields:gsub('%*',''))
end
function rules.command(c)
  local name
  for key,value in pairs(defines.command) do if value==c.type then name=key end end
  assert(name,'no such command: '..tostring(c.type))
  only(c,known[name],'the command '..name)
  for _,field in ipairs(needed[name]) do assert(c[field]~=nil,'the command '..name..' lacks '..field) end
  if name=='go_to_location' then assert(c.destination or c.destination_entity,'a walk without a destination') end
  if c.destination then place(c.destination,'the destination of '..name) end
  if c.radius then assert(finite(c.radius) and c.radius>=0,'the radius of '..name) end
  -- A stop may last without end, a wandering not.
  if c.ticks_to_wait then
    assert(c.ticks_to_wait>=0 and (name=='stop' or c.ticks_to_wait<2^32),'the wait of '..name)
  end
  if c.distraction then
    local taken
    for _,value in pairs(defines.distraction) do taken=taken or value==c.distraction end
    assert(taken,'no such distraction: '..tostring(c.distraction))
  end
  if c.target then assert(c.target.valid,'an attack on an entity that is gone') end
  if c.group then assert(c.group.valid,'a unit sent to a group that is gone') end
  for _,part in ipairs(c.commands or {}) do rules.command(part) end
end

-- A search round a point or in an area. Without either the engine searches the whole surface, which only the take-over of
-- an old save does, once, for its turrets (turret_priorities.tidy).
local SEARCH=set('area position radius name type ghost_name ghost_type direction force quality limit invert collision_mask')
function rules.search(q)
  only(q,SEARCH,'a search')
  local kinds=q.ghost_type or q.type
  assert(q.area or q.position or type(kinds)=='table' and set(table.concat(kinds,' '))['ammo-turret'],'a search of the whole surface')
  assert(not (q.area and (q.position or q.radius)),'a search in an area and round a point')
  if q.position then place(q.position,'the middle of a search') end
  if q.radius then assert(finite(q.radius) and q.radius>=0,'the radius of a search') end
  if q.limit then assert(q.limit%1==0 and q.limit>=0,'the limit of a search: '..q.limit) end
end

-- A text: a localised string takes 20 parameters at most, each a text of its own.
function rules.text(v)
  if type(v)~='table' then return end
  if v.valid~=nil then return end
  assert(v[1]~=nil,'a localised string without its key')
  for i,part in pairs(v) do
    assert(type(i)=='number' and i<=21,'a localised string with more than 20 parameters')
    rules.text(part)
  end
end

return rules
