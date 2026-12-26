-- An object of the game with the fields. As in the engine, one that is gone (valid=false)
-- raises on every read but its validity. What a spec itself keeps on it, named in own, stays
-- readable. Every order it is given has to be one the engine takes. Its force and its surface have their numbers.
local rules=dofile((qa_dir or 'qa/lua')..'/engine_rules.lua')
local function checked(set_command)
  return function(c)
    rules.command(c)
    return set_command(c)
  end
end
return function(kind,fields,own)
  local function write(_,key,value) fields[key]=key=='set_command' and value and checked(value) or value end
  if fields.set_command then write(nil,'set_command',fields.set_command) end
  return setmetatable({},{__newindex=write,__pairs=function() return next,fields end,__index=function(_,key)
    if not fields.valid and key~='valid' and not (own and own[key]) then error(kind..' was invalid: '..tostring(key),2) end
    local whose=fields[key]==nil and (key=='force_index' and fields.force or key=='surface_index' and fields.surface)
    if whose then return whose.index end
    return fields[key]
  end})
end
