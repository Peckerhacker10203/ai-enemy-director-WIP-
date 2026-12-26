-- A mod nobody made: a damage type of its own, and a gun turret with a magazine that deals it and one of acid.
local function copy(kind,from,name,fields)
  local p=table.deepcopy(data.raw[kind][from])
  p.name=name
  for key,value in pairs(fields) do p[key]=value end
  data:extend{p}
end
data:extend{{type='damage-type',name='qa-plasma'},{type='ammo-category',name='qa-cell',icon='__base__/graphics/icons/firearm-magazine.png'}}
copy('ammo','firearm-magazine','qa-cell',{ammo_category='qa-cell',ammo_type={action={type='direct',action_delivery={type='instant',
  target_effects={{type='damage',damage={amount=12,type='qa-plasma'}}}}}}})
copy('ammo','firearm-magazine','qa-acid',{ammo_category='qa-cell',ammo_type={action={type='direct',action_delivery={type='instant',
  target_effects={{type='damage',damage={amount=12,type='acid'}}}}}}})
copy('item','gun-turret','qa-plasma-turret',{place_result='qa-plasma-turret'})
copy('ammo-turret','gun-turret','qa-plasma-turret',{minable={mining_time=0.5,result='qa-plasma-turret'}})
local attack=data.raw['ammo-turret']['qa-plasma-turret'].attack_parameters
attack.ammo_category,attack.ammo_categories='qa-cell',nil
for name,parts in pairs{['qa-plasma-turret']='gun-turret',['qa-cell']='iron-plate',['qa-acid']='copper-plate'} do
  data:extend{{type='recipe',name=name,ingredients={{type='item',name=parts,amount=1}},results={{type='item',name=name,amount=1}}}}
end
-- Animals that resist by their prototype what the marked ones resist by script: the resistances that the kinds of 0.41 had:
-- {animal, set, step, decrease/percent against bullets, lasers, fire and blasts}.
local TWINS={
  {'behemoth-biter','all',50,'12.9/50,2.2/50,0/50,12/50'},
  {'behemoth-biter','all',75,'12/75,0/75,0/75,12/75'},
  {'behemoth-biter','laser+physical',70,'13.2/70,3.1/70,0/0,12/10'},
  {'behemoth-biter','laser',80,'12/10,3.6/80,0/0,12/10'},
  {'behemoth-biter','physical',80,'13.4/80,0/0,0/0,12/10'},
  {'behemoth-spitter','all',50,'0.9/50,2.2/50,0/50,0/50'},
  {'behemoth-spitter','all',75,'0/75,0/75,0/75,0/75'},
  {'behemoth-spitter','laser+physical',70,'1.2/70,3.1/70,0/0,0/30'},
  {'behemoth-spitter','laser',80,'0/0,3.6/80,0/0,0/30'},
  {'behemoth-spitter','physical',80,'1.4/80,0/0,0/0,0/30'},
  {'big-biter','all',50,'8.7/50,1.7/50,0/50,0/50'},
  {'big-biter','all',75,'8/75,0/75,0/75,0/75'},
  {'big-biter','laser+physical',70,'8.9/70,2.3/70,0/0,0/10'},
  {'big-biter','laser',80,'8/10,2.7/80,0/0,0/10'},
  {'big-biter','physical',80,'9.1/80,0/0,0/0,0/10'},
  {'fed-biter-5','all',50,'13.1/50,2.8/50,0/50,12/50'},
  {'fed-biter-5','all',75,'12/75,0/75,0/75,12/75'},
  {'fed-biter-5','laser+physical',70,'13.6/70,3.9/70,0/0,12/20'},
  {'fed-biter-5','laser',80,'12/20,4.4/80,0/0,12/20'},
  {'fed-biter-5','physical',80,'13.8/80,0/0,0/0,12/20'},
  {'medium-biter','all',50,'4.4/50,1.1/50,0/50,0/50'},
  {'medium-biter','all',75,'4/75,0/75,0/75,0/75'},
  {'medium-biter','laser+physical',70,'4.6/70,1.6/70,0/0,0/10'},
  {'medium-biter','laser',80,'4/10,1.8/80,0/0,0/10'},
  {'medium-biter','physical',80,'4.7/80,0/0,0/0,0/10'},
  {'small-biter','all',50,'0/50,0/50,0/50,0/50'},
  {'small-biter','laser',50,'0/0,0/50,0/0,0/0'},
  {'small-biter','physical',50,'0/50,0/0,0/0,0/0'}
}
-- Where the Director loads after this mod, as with Space Age, its Nightmare biter is not there yet.
local rows={}
for _,row in ipairs(TWINS) do
  if data.raw.unit[row[1]] then rows[#rows+1]=row end
end
data:extend{{type='mod-data',name='qa-twins',data={rows=rows}}}
for _,row in ipairs(rows) do
  local list={}
  for decrease,percent in row[4]:gmatch('([%d.]+)/(%d+)') do
    list[#list+1]={type=({'physical','laser','fire','explosion'})[#list+1],decrease=tonumber(decrease),percent=tonumber(percent)}
  end
  copy('unit',row[1],('qa-twin-'..row[1]..'-'..row[2]..'-'..row[3]):gsub('%+','-'),{resistances=list})
end
