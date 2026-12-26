local fixture=dofile('qa/lua/front_fixture.lua')
local f=fixture()
local purpose=require('field.target_purpose')
local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
local function machine(x,product)
  local e=f.entity('assembling-machine','assembling-machine-2',x,0,f.player)
  e.status=defines.entity_status.working
  e.get_recipe=function() return {products={{name=product,type='item'}}} end
  return e
end
prototypes={item={plate={},cartridge={type='ammo'},rifle={type='gun'},sentry={place_result={type='ammo-turret'}}},
  get_entity_filtered=function(q)
    if q[1].filter~='building' then return {} end
    local function interface(name,priority,selectable)
      return {name=name,type='electric-energy-interface',is_building=true,selectable_in_game=selectable~=false,
        selection_box={left_top={x=-1,y=-1},right_bottom={x=1,y=1}},electric_energy_source_prototype={usage_priority=priority}}
    end
    return {{type='pipe',is_building=true},{type='beacon',is_building=true},interface('wind-turbine','primary-output'),
      interface('buffer-plant','tertiary'),interface('fence-post','secondary-input'),interface('lamp-post','lamp'),interface('hidden-core','tertiary',false)}
  end,entity={['small-biter']={collision_mask={layers={player=true}}}}}
local plain=machine(8,'plate')
local ammo=machine(12,'cartridge')
local gun=machine(14,'rifle')
local turret=machine(16,'sentry')
local power=f.entity('solar-panel','solar-panel',27,0,f.player)
local function rank(e) return purpose.observe(e,n) end
assert(rank(power)>rank(ammo),'energy supply should lead')
-- A fusion plant of Space Age supplies power as any other, and is a building scouts scan for.
do
  local weapons=require('compat.weapons')
  local listed={}
  for _,kind in ipairs(weapons.targets) do listed[kind]=true end
  for _,kind in ipairs{'fusion-reactor','fusion-generator'} do
    local value,evidence=rank(f.entity(kind,kind,30,0,f.player))
    assert(value==rank(power) and evidence=='power supply' and listed[kind],'a '..kind..' is no power supply')
  end
end
-- An energy interface is what it produces: a power plant, or a helper that is nothing by itself.
do
  local turbine=f.entity('electric-energy-interface','wind-turbine',32,0,f.player)
  turbine.power_production=5000
  assert(rank(turbine)==rank(power),'a wind turbine is no power supply')
  turbine.power_production=0
  assert(rank(turbine)==0,'a helper without production has rank '..rank(turbine))
end
for _,e in ipairs{ammo,gun,turret} do
  local value,evidence=rank(e)
  assert(value>rank(plain) and evidence:find(e.get_recipe().products[1].name,1,true),'observed production output missing')
end
ammo.status=17
ammo.get_recipe=function() error('reading a stopped recipe') end
assert(rank(ammo)<rank(plain),'a stopped weapon line kept its production rank')
print('PASS supply, active weapon outputs and idle alternatives')

-- What a unit sees of the plants and the helpers of mods.
do
  settings={global={['fed-difficulty']={value='medium'},['fed-experience']={value=false}}}
  local intel=require('field.intelligence')
  local engagements=require('field.engagements')
  local unit=f.entity('unit','small-biter',500,0,f.enemy)
  local function building(kind,name,x,y,fields)
    local e=f.entity(kind,name,x,y,f.player)
    e.prototype.is_building=true
    for key,value in pairs(fields or {}) do e.prototype[key]=value end
    return e
  end
  -- Forty pipes come before the plant in every scan.
  for i=0,39 do building('pipe','pipe',505+i%10,2+math.floor(i/10)) end
  local turbine=building('electric-energy-interface','wind-turbine',510,10)
  turbine.power_production=5000
  local box=function(r) return {left_top={x=-r,y=-r},right_bottom={x=r,y=r}} end
  local helpers={building('beacon','hidden-beacon',495,3,{selectable_in_game=false,selection_box=box(1)}),
    building('solar-panel','hidden-panel',495,6,{selectable_in_game=true,selection_box=box(0)})}
  local plain=building('beacon','beacon',495,-3,{selectable_in_game=true,selection_box=box(1)})
  local guard=building('ammo-turret','hidden-gun',495,-6,{selectable_in_game=false,selection_box=box(0),attack_parameters={range=18}})
  local defenses,cards=intel.wave_scan({cards={},defenses={}},unit,5,{x=0,y=0})
  local seen={}
  for _,card in ipairs(cards) do seen[card.id]=card end
  assert(seen[turbine.unit_number] and seen[turbine.unit_number].purpose_rank==5,'the wind turbine drowns among pipes')
  assert(seen[plain.unit_number],'a beacon is no card')
  for _,e in ipairs(helpers) do assert(not seen[e.unit_number],'nobody can select the '..e.name..', and it is a card') end
  assert(#defenses==1 and defenses[1].id==guard.unit_number,'a gun that nobody can select is not seen')
  -- A hit tells of no helper either.
  local s=engagements.state()
  s.nests[1]={id=n.unit_number,nest=n}
  s.index[n.unit_number]=1
  local bases=require('field.bases')
  bases.migrate(s)
  intel.impact(s,n,helpers[1],6)
  assert(#bases.book(s,n).cards==0,'a hit on a hidden helper is a card')
  intel.impact(s,n,plain,6)
  assert(#bases.book(s,n).cards==1,'a hit on a beacon is no card')
end
print('PASS a plant of a mod is seen among its pipes, and what nobody can select is no target')

-- Interfaces that only use power, or that nobody can select, take no place of a factory: forty of each come before it in
-- every scan. A plant is one card, and the other buildings keep their twelve places beside it.
do
  local contacts=require('field.contact_map')
  -- The events tell of hits on the types of the other buildings (control).
  assert(table.concat(require('compat.weapons').other_building_types(),' ')=='beacon electric-energy-interface pipe')
  local unit=f.entity('unit','small-biter',2000,0,f.enemy)
  local function row(kind,name,n,x,y)
    for i=0,n-1 do f.entity(kind,name,x+i%10,y+math.floor(i/10),f.player).prototype.is_building=true end
  end
  local function count(name)
    local seen,n=contacts.scout_contacts(unit,32),0
    for _,e in ipairs(seen) do n=n+(e.name==name and 1 or 0) end
    return n,seen.saturated
  end
  row('electric-energy-interface','wind-turbine',1,2004,-4)
  row('electric-energy-interface','buffer-plant',1,2006,-4)
  row('beacon','beacon',11,2004,-8)
  assert(count('wind-turbine')==1 and count('buffer-plant')==1,'a plant is seen '..count('wind-turbine')..' and '..count('buffer-plant')..' times')
  local far={}
  for _,e in ipairs(contacts.far_buildings(unit,80)) do far[e.name]=true end
  assert(far['wind-turbine'] and far['buffer-plant'] and not far.beacon,'a look from afar does not show the plants alone')
  assert(count('beacon')==11 and not select(2,count('beacon')),'the plants take the places of other buildings')
  for _,name in ipairs{'fence-post','lamp-post','hidden-core'} do row('electric-energy-interface',name,40,2004,name=='fence-post' and 2 or name=='lamp-post' and 6 or 10) end
  row('assembling-machine','assembling-machine',36,2004,14)
  assert(count('assembling-machine')==36,'helpers push the factory out of the view: '..count('assembling-machine')..' of 36')
  -- One that the game names after all of them, and one of nobody.
  row('electric-energy-interface','wind-turbine',1,2004,-6)
  f.entity('electric-energy-interface','wind-turbine',2004,-2,game.forces.neutral)
  assert(count('wind-turbine')==2 and count('buffer-plant')==1,'the plants among helpers: '..count('wind-turbine'))
  -- A field of them has a bound of its own, and then not every building was shown.
  unit=f.entity('unit','small-biter',2500,0,f.enemy)
  row('electric-energy-interface','wind-turbine',30,2504,2)
  local n,crowded=count('wind-turbine')
  assert(n>=12 and n<30 and crowded,'of 30 plants it sees '..n)
  -- Those of a friend are none.
  f.enemy.get_friend=function() return true end
  assert(#contacts.scout_contacts(unit,32)==0,'the plants of a friend are seen')
  f.enemy.get_friend=function() return false end
end
print('PASS the plants of mods are looked for by their names, and helpers take no places')

-- The ruins of a mod stand on a force without players. Nothing of them is a target, whoever tells of it, and none hides the
-- buildings behind. A team of players counts, also with nobody online. A turret of ruins that fired stays a danger.
local survey=require('field.industry_survey')
do
  local contacts,bases=require('field.contact_map'),require('field.bases')
  local intel,engagements=require('field.intelligence'),require('field.engagements')
  local ruins,team={index=8,players={}},{index=9,players={{connected=false}}}
  game.forces.ruins,game.forces.team=ruins,team
  local function building(kind,name,x,y,force)
    local e=f.entity(kind,name,x,y,force)
    e.prototype.is_building=true
    e.status=defines.entity_status.working
    return e
  end
  local unit=f.entity('unit','small-biter',3000,0,f.enemy)
  unit.surface.daytime,unit.surface.ticks_per_day=.5,1000
  local panel,wall=building('solar-panel','solar-panel',3005,0,ruins),building('wall','stone-wall',3006,0,ruins)
  local gun=building('ammo-turret','gun-turret',3010,0,ruins)
  gun.prototype.attack_parameters={range=18}
  for i=1,12 do building('beacon','beacon',3004,3+i/2,ruins) end
  building('lab','lab',3004,4,ruins)
  building('electric-pole','small-electric-pole',3003,0,ruins)
  building('mining-drill','burner-mining-drill',3004,-1,ruins)
  building('resource','iron-ore',3004,-1,game.forces.neutral)
  local s=engagements.state()
  storage.fed_combat=s
  local function look() return intel.wave_scan({cards={},defenses={}},unit,5,{x=0,y=0}) end
  local defenses,cards=look()
  assert(#cards==0 and #defenses==0,#cards..' ruins are targets')
  assert(#contacts.far_buildings(unit,80)==0,'ruins are seen from afar')
  assert(not contacts.building_near(n,{x=3005,y=0},8),'an admin may name a ruin')
  assert(not survey.landmark(unit) and not survey.shift_note(unit,contacts.scout_contacts(unit,32),5),'ruins tell of an industry')
  bases.book(s,n).cards={}
  intel.impact(s,n,panel,6)
  assert(#bases.book(s,n).cards==0,'a hit on a ruin is a card')
  intel.shelled(s,{entity=n,cause=gun,tick=6})
  assert(#bases.book(s,n).cards==0,'the gun of a ruin that shells a nest is a target')
  assert(#contacts.line_at(unit.surface,wall.position,1,{'wall'})==1 and #contacts.hostile_forces(unit)==3,
    'the wall of a ruin does not stand in the way')
  contacts.fired(s,gun)
  defenses=look()
  assert(#defenses==1 and defenses[1].id==gun.unit_number,'the turret of a ruin that fired is no danger')
  local lab,beacon=building('lab','lab',3008,4,team),building('beacon','beacon',3009,8,team)
  defenses,cards=look()
  assert(#cards==2 and cards[1].id+cards[2].id==lab.unit_number+beacon.unit_number and contacts.far_buildings(unit,80)[1]==lab
    and contacts.building_near(n,{x=3005,y=0},8)==lab,'the buildings of a team that is away are no targets, or ruins hide them')
  local pole=building('electric-pole','small-electric-pole',3003,1,team)
  local note,site=survey.shift_note(unit,contacts.scout_contacts(unit,32),5),survey.landmark(unit)
  assert(note and note.id==lab.unit_number and site and site.pole==pole.unit_number,'nor does it tell of an industry')
  unit.surface.daytime,unit.surface.ticks_per_day=nil,nil
  game.forces.ruins,game.forces.team=nil,nil
end
print('PASS ruins of a mod are no target, but a wall in the way and a danger where they shoot')

local book={}
local phase={daytime=.5,ticks_per_day=1000}
local function visit(id,seen,daytime,state)
  phase.daytime=daytime
  local note={id=id,name='lab',position={x=id*64,y=0},force_index=1,seen=seen,
    phase=survey.phase(phase),day=phase.ticks_per_day,state=state}
  survey.deliver_shift(book,note)
end
visit(1,100,.5,'outage')
visit(1,120,.5,'outage')
visit(1,600,0,'working')
visit(2,1050,.5,'working')
assert(not survey.shift_prediction(book,phase,1080))
visit(1,1100,.5,'outage')
assert(not survey.shift_prediction(book,phase,1120),'duplicate visit in same window')
visit(2,1600,0,'working')
assert(not survey.shift_prediction(book,phase,1605),'wrong daytime')
phase.daytime=.5
local shift=assert(survey.shift_prediction(book,phase,2100))
assert(shift.id==1,'working control inherited outages')
-- When it goes dark next: about the middle of that time of day, near its place only, and after the tick asked for.
local function outage(tick,daytime,after,x)
  phase.daytime=daytime
  local from,to=survey.next_outage(book,phase,tick,after or tick,x and {x=x,y=0})
  assert(not from or to==from+125)
  return from
end
assert(outage(1900,.25)==2087.5 and outage(2100,.5)==2037.5 and outage(2100,.75)==2787.5,'the hours of the outage are wrong')
assert(outage(1900,.25,2212)==2087.5 and outage(1900,.25,2213)==3087.5,'an outage that is over by then counts')
assert(outage(1900,.25,nil,64+32) and not outage(1900,.25,nil,64+33),'an outage counts for a place farther away')
assert(not outage(4200,.25),'an outage of old counts')
-- Of two times of day the next one counts, whichever the book names last.
book.industry.shifts[1].phases[2],book.industry.shifts[1].phases[4]={seen=1100,confirmed=1100},{seen=1100,confirmed=1100}
assert(outage(1900,0)==2087.5,'the next outage is passed over')
book.industry.shifts[1].phases[2],book.industry.shifts[1].phases[4]=nil,nil
phase.freeze_daytime=true
assert(not outage(1900,.25),'the sun stands still')
phase.freeze_daytime,phase.daytime,phase.ticks_per_day=nil,.5,900
assert(not outage(1900,.25),'the day has another length')
phase.daytime,phase.ticks_per_day=.5,1000
survey.depart_shift(book,1,2100)
assert(not survey.shift_prediction(book,phase,2110),'duplicate dispatch')
visit(1,2120,.5,'working')
assert(not outage(2130,.25),'a machine that works at that hour goes dark')
phase.daytime=.5
assert(not survey.shift_prediction(book,phase,3100),'working counterexample ignored')
visit(1,1100,.5,'outage')
assert(not survey.shift_prediction(book,phase,3100),'late report revived a disproved window')
print('PASS repeat outages, independent recovery, clock phase, control site and counterexample')
