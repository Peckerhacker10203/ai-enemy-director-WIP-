-- Factorio map settings sections are live proxies, including both range bounds.
local ok, pacing = pcall(require, 'campaign.native_economy')
assert(ok, 'native difficulty pacing is missing')
local cost = 'enemy_attack_pollution_consumption_modifier'
local fields = {pollution={enabled=true,[cost]=2,ageing=4},
  enemy_expansion={enabled=true,min_expansion_cooldown=100,max_expansion_cooldown=300,settler_group_min_size=10}}
local penalty = 'general_entity_collision_penalty'
local steps,work,any,short = 'max_steps_worked_per_tick','max_work_done_per_tick','max_clients_to_accept_any_new_request',
  'max_clients_to_accept_short_new_request'
fields.path_finder={[steps]=1000,[work]=8000,[any]=10,[short]=100,[penalty]=10,short_cache_size=5}
local writes = 0
local map = setmetatable({}, {
  __index=function(_,k) return setmetatable({}, {
    __index=fields[k], __newindex=function(_,field,v)
      fields[k][field]=v
      if k=='enemy_expansion' then assert(fields[k].min_expansion_cooldown<=fields[k].max_expansion_cooldown) end
      writes=writes+1
    end}) end,
  __newindex=function() error('a live engine proxy cannot be written back as a Lua dictionary') end
})
local nauvis = {peaceful_mode=false,no_enemies_mode=false}
storage={}
game={surfaces={nauvis=nauvis},map_settings=map}
local options={enabled=true,recruitment='free-units',native_map_pacing=false,difficulty='hard'}
local function apply(difficulty)
  options.difficulty=difficulty
  pacing.sync(options)
end
local function check(c,lo,hi)
  assert(math.abs(fields.pollution[cost]-c)<1e-9)
  assert(fields.enemy_expansion.min_expansion_cooldown==lo and fields.enemy_expansion.max_expansion_cooldown==hi)
  assert(fields.pollution.ageing==4 and fields.enemy_expansion.settler_group_min_size==10)
end
apply('hard')
assert(writes==0)
options.native_map_pacing=true
apply('easy')
check(2.5,125,375)
local before=writes
apply('easy')
assert(writes==before,'reapplying compounded or rewrote preset')
apply('hard')
check(1.6,80,240)
apply('nightmare')
check(1.2,60,180)
apply('medium')
check(2,100,300)
apply('hard')
nauvis.peaceful_mode=true
apply('hard')
check(2,100,300)
nauvis.no_enemies_mode=true
nauvis.peaceful_mode=false
apply('nightmare')
check(2,100,300)
nauvis.no_enemies_mode=false
options.enabled=false
apply('nightmare')
check(2,100,300)
options.enabled=true
options.recruitment='none'
apply('nightmare')
check(2,100,300)
options.recruitment='free-units'
fields.enemy_expansion.enabled=false
apply('hard')
check(1.6,100,300)
fields.pollution.enabled=false
apply('nightmare')
check(2,100,300)
fields.enemy_expansion.enabled=true
fields.pollution.enabled=true
apply('hard')
fields.pollution[cost]=7
fields.enemy_expansion.min_expansion_cooldown=95
apply('nightmare')
-- Keep an external edit; release only the still-owned end of the timer range.
check(7,95,300)
apply('easy')
check(7,95,300)
nauvis.peaceful_mode=true
apply('hard')
nauvis.peaceful_mode=false
apply('hard')
check(7,95,300)
nauvis.no_enemies_mode=true
apply('hard')
nauvis.no_enemies_mode=false
apply('medium')
apply('nightmare')
check(7,95,300)
options.native_map_pacing=false
apply('medium')
check(7,95,300)
options.native_map_pacing=true
apply('nightmare')
check(4.2,57,180)
options.native_map_pacing=false
apply('nightmare')
check(7,95,300)
-- A conflict for only one subsystem leaves the other free to resume.
options.native_map_pacing=true
apply('hard')
fields.pollution[cost]=9
apply('medium')
check(9,95,300)
apply('hard')
check(9,76,240)
options.native_map_pacing=false
apply('hard')
check(9,95,300)
fields.pollution[cost]=7
-- A changed lower bound can exceed the original upper bound. Preserve the
-- externally chosen range when restoring its other half would invert it.
fields.enemy_expansion.min_expansion_cooldown=150
fields.enemy_expansion.max_expansion_cooldown=160
options.native_map_pacing=true
apply('easy')
fields.enemy_expansion.min_expansion_cooldown=195
options.native_map_pacing=false
apply('medium')
check(7,195,200)
-- The search of the engine for ways. The Director lends it ten times the game's own steps, work and groups it takes
-- requests from, apart from the pacing above, and nothing else of that section.
local function budget(a,b,c,d,price)
  local now=fields.path_finder
  assert(now[steps]==a and now[work]==b and now[any]==c and now[short]==d,
    ('the search budget is %s, %s, %s, %s'):format(now[steps],now[work],now[any],now[short]))
  assert(now[penalty]==(price or 10) and now.short_cache_size==5,'a field the Director does not own was written')
end
local function own() budget(1000,8000,10,100) end
local function tenfold() budget(10000,80000,100,1000) end
options.native_pathing=false
options.native_map_pacing=false
storage={}
fields.pollution[cost]=2
fields.enemy_expansion.min_expansion_cooldown,fields.enemy_expansion.max_expansion_cooldown=100,300
before=writes
apply('hard')
assert(writes==before and storage.fed_native_search==nil and not pacing.engaged(options),'the search budget was written while off')
-- The same on every difficulty, and once.
options.native_pathing=true
assert(pacing.engaged(options))
for _,difficulty in ipairs{'easy','medium','hard','nightmare'} do
  before=writes
  apply(difficulty)
  tenfold()
  assert(writes-before==(difficulty=='easy' and 4 or 0),'reapplying rewrote the search budget')
end
options.native_pathing=false
assert(pacing.engaged(options),'a lent search budget is no longer watched')
apply('nightmare')
own()
assert(storage.fed_native_search==nil and not pacing.engaged(options),'the state outlived the setting')
options.native_pathing=true
-- Every condition that ends the lending gives the saved values back.
for _,row in ipairs{{options,'enabled',false,true},{options,'recruitment','none','free-units'},{nauvis,'peaceful_mode',true,false},
    {nauvis,'no_enemies_mode',true,false},{game,'simulation',{},nil}} do
  apply('hard')
  tenfold()
  row[1][row[2]]=row[3]
  apply('hard')
  own()
  row[1][row[2]]=row[4]
end
-- A map with values of its own gets the same, but keeps what it has higher, and gets its own back.
fields.path_finder[steps],fields.path_finder[work],fields.path_finder[any]=300,500000,0
apply('hard')
budget(10000,500000,100,1000)
options.native_pathing=false
apply('hard')
budget(300,500000,0,100)
fields.path_finder[work]=8000
fields.path_finder[steps],fields.path_finder[any]=1000,10
-- Another mod writes one of them: that stays, the others go back, and the Director yields until the setting is switched off
-- and on.
options.native_pathing=true
apply('hard')
fields.path_finder[work]=20000
apply('hard')
budget(1000,20000,10,100)
apply('nightmare')
budget(1000,20000,10,100)
options.native_pathing=false
assert(pacing.engaged(options),'a yielded search budget is no longer watched')
apply('hard')
budget(1000,20000,10,100)
assert(storage.fed_native_search==nil and not pacing.engaged(options))
options.native_pathing=true
apply('hard')
budget(10000,80000,100,1000)
options.native_pathing=false
apply('hard')
budget(1000,20000,10,100)
fields.path_finder[work]=8000
-- Pacing and the search own different things. Switching one never moves what the other lent.
options.native_pathing=true
options.native_map_pacing=true
apply('hard')
tenfold()
check(1.6,80,240)
options.native_map_pacing=false
apply('hard')
tenfold()
check(2,100,300)
options.native_map_pacing=true
apply('hard')
options.native_pathing=false
apply('hard')
own()
check(1.6,80,240)
options.native_pathing=true
apply('hard')
-- Pacing yields to a foreign write, the search goes on; and the other way round.
fields.pollution[cost]=9
apply('nightmare')
tenfold()
check(9,60,180)
options.native_map_pacing=false
apply('nightmare')
fields.path_finder[short]=77
options.native_map_pacing=true
apply('hard')
budget(1000,8000,10,77)
check(7.2,80,240)
options.native_pathing=false
options.native_map_pacing=false
apply('hard')
budget(1000,8000,10,77)
check(9,100,300)
fields.path_finder[short]=100
fields.pollution[cost]=2
assert(storage.fed_native_search==nil and storage.fed_native_map_pacing==nil)
print('PASS the search budget is lent and given back, yields, and is independent of pacing')

-- A save of 0.41 holds a raised price of a way through an entity, or, while a party of it set out through woods, the own one
-- of the map with that party. The map gets its price back, with the setting on or off, and the search its budget. A price
-- that somebody else changed since stays, also where 0.41 had yielded to that already.
for _,on in ipairs{true,false} do
  for _,row in ipairs{{300,300,10},{10,10,10},{300,55,55},{nil,55,55}} do
    local applied,now,after=table.unpack(row,1,3)
    options.native_pathing=on
    storage={fed_native_pathing={path_finder=applied and {base={[penalty]=10},applied={[penalty]=applied}} or false},
      fed_native_walks={parties={},used=0}}
    fields.path_finder[penalty]=now
    assert(pacing.engaged(options),'the price of 0.41 is no longer watched')
    apply('nightmare')
    if on then budget(10000,80000,100,1000,after) else budget(1000,8000,10,100,after) end
    assert(not storage.fed_native_pathing and not storage.fed_native_walks,'something of 0.41 is left')
    -- From now on the price is no matter of the Director.
    fields.path_finder[penalty]=300
    apply('nightmare')
    assert(fields.path_finder[penalty]==300,'it writes the price again')
    fields.path_finder[penalty]=10
    options.native_pathing=false
    apply('nightmare')
    own()
  end
end
print('PASS a save of 0.41 gets its price back')
-- The startup setting changes the nests the Director leads. Real engine
-- timings and independent startup/runtime switches are covered by the probe.
local spawners={['biter-spawner']={spawning_cooldown={360,120}},['spitter-spawner']={spawning_cooldown={480,100}},
  ['unrelated-spawner']={spawning_cooldown={600,100}}}
local led={{spawner=spawners['biter-spawner']},{spawner=spawners['spitter-spawner']}}
pacing.hatching(led,'map-default')
assert(spawners['biter-spawner'].spawning_cooldown[1]==360)
pacing.hatching(led,'nightmare')
assert(spawners['biter-spawner'].spawning_cooldown[1]==216 and spawners['biter-spawner'].spawning_cooldown[2]==72)
assert(spawners['spitter-spawner'].spawning_cooldown[1]==288 and spawners['spitter-spawner'].spawning_cooldown[2]==60)
assert(spawners['unrelated-spawner'].spawning_cooldown[1]==600)
print('PASS native settings preserve save baselines, external edits and prototype scope')
