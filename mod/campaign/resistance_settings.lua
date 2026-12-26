-- The highest resistance of attack waves in percent, by the difficulty and by how many types of damage the defense deals
-- (one, two, three and more). Shared by the settings stage, the runtime map rules and the window.
local DEFAULTS={{'easy',{25,25,25}},{'medium',{50,50,25}},{'hard',{80,70,50}},{'nightmare',{90,80,75}}}

-- least, most: the percents a player can set.
local settings={least=0,most=95,list={}}
for _,row in ipairs(DEFAULTS) do
  local difficulty,percents=row[1],row[2]
  for types,default in ipairs(percents) do
    settings.list[#settings.list+1]={name='fed-resistance-'..difficulty..'-'..types,difficulty=difficulty,types=types,default=default}
  end
end
return settings
