local director = {}

-- help: the Director defends an attacked nest, and who comes to help it (campaign.nest_help):
-- the bases whose anchors lie within radius of its base's, at most so many donor nests and
-- units per call. Without it the units at the nest fight on their own.
-- relay: how far a messenger carries a report to a nest of another base, where units defend
-- their nests (reserve). On Nightmare the bases around a factory hear of it from the first
-- one that found it. As far a base asks for a target that stands open (intel.ask).
-- mercy: the seconds without a new attack of the Director after its waves razed much of the factory in
-- one attack (director.razed). Hard and Nightmare know none.
-- roam: how many tiles a scout walks out to look for a factory whose smoke reaches no nest,
-- and from which tick of the map on. Easy colonies do not.
local difficulty = {
  easy =      {fronts=1, recon=1, recon_cap=4,  scouts=1, recovery=120, mercy=600, route=false, reserve=false},
  medium =    {fronts=1, recon=2, recon_cap=6,  scouts=2, recovery=90,  mercy=360, route=true,  reserve=false, roam={tiles=192, after=216000}, help={radius=0,   donors=2, units=8}},
  hard =      {fronts=2, recon=2, recon_cap=8,  scouts=2, recovery=60,  route=true,  reserve=true,  relay=144, roam={tiles=288, after=108000}, help={radius=96,  donors=4, units=16}},
  nightmare = {fronts=3, recon=3, recon_cap=10, scouts=3, recovery=30,  route=true,  reserve=true,  relay=320, roam={tiles=384, after=54000},  help={radius=160, donors=6, units=32}}
}

-- What the difficulty makes of the alien economy. The fed-wave-* settings of the map are the
-- base values, and income, pollution and bank are factors on them. The loss income has none:
-- who clears nests leaves a poorer colony, also because two thirds of the base income and the
-- room in the bank follow the spare units at living nests.
-- stock: the units of the Director that live or hatch at most, all bases together, never more
--   than fed-wave-active, and in how many clutches.
-- share: a clutch is at least this part of a wave's target size. One that will go alone needs
--   the mass of a whole wave.
-- deposit: the credits the bank must hold for it, for each slot of the target size. A slot
--   costs 1 credit while small biters hatch and about 1.7 from evolution 0.5 on. On the war
--   map waves of less than 40 slots destroyed little for their price and those of more than
--   100 the most, so a rich colony saves for a large one.
-- aimed: a base buys only while it knows a target. Clutches of bases that know none stand at
--   their nests and hold the stock against the base that could attack. Where such bases buy
--   too, they leave the stock room for a whole wave of another (wave_cycle).
-- alone: the ticks a ready clutch waits for a native group before it goes alone.
-- own_cycle: a base that knows a target buys its first clutch without a native group. With
--   roaming scouts this is an attack on a factory whose smoke reaches no nest.
-- joint: two bases buy and strike together, with as many others as are ready, up to
--   fed-wave-fronts. The bank saves the deposits of both: two halves destroyed half as much
--   on the war map. After such a blow the colony rests so many seconds (rest).
-- A young colony does not have all of it yet (director.grown): the least clutch grows from half
-- the target size, the wait alone falls from that of Medium, and so does the target size
-- itself (waves).
local economy = {
  easy =      {income=1,   pollution=1,   bank=1,   stock=96,  clutches=8,  share=.5,  deposit=.5,  aimed=false, alone=36000, own_cycle=false},
  medium =    {income=1,   pollution=1,   bank=1,   stock=96,  clutches=8,  share=.5,  deposit=.5,  aimed=false, alone=36000, own_cycle=false},
  hard =      {income=1.5, pollution=1.5, bank=1.5, stock=144, clutches=12, share=.75, deposit=1.25, aimed=true, alone=3600,  own_cycle=true},
  nightmare = {income=4,   pollution=3,   bank=2,   stock=720, clutches=16, share=1,   deposit=1.6,  aimed=true, alone=1200,  own_cycle=true, joint={rest=60}}
}
-- What the setting fed-exploring lets the difficulty do at most.
local exploring = {
  off =                     {roam=false, attack=false},
  scouts =                  {roam=true,  attack=false},
  ['scouts-and-attacks'] =  {roam=true,  attack=true}
}
local scaled = {income='income', pollution_income='pollution', credit_cap='bank'}

local contacts = require("field.contact_map")
local wave_settings = require("campaign.wave_settings")
local night = require("campaign.night")
local income_period = 1800
local census_interval = 120
local census_batch = 8
local census_pass = 64
local census_lifetime = 6 * income_period
local scent_rows = 8
local min_wave_spacing = 300
local opening_size = 6
-- A colony with so many spare animals at its nests is fully grown (maturity 100): the most of
-- its bank and its base income follow them. The setting fed-wave-size only bounds a party.
local grown_strength = 60
-- So many of them stay at each nest and do not count. The difficulty changes what the colony
-- makes of its wealth, not how it is measured: else a harder one would be the poorer one.
local kept_at_nest = 2
-- The target size of a wave at evolution 0 by difficulty (5.2.4), and what it is for a young
-- colony, where that is less (director.grown).
local base_slots = {easy=8,medium=12,hard=16,nightmare=28}
local young_slots = {nightmare=20}
-- Below this evolution, at which the first medium biters hatch, a colony is young.
local young_below = .2
-- Whatever the limit of active animals, so many places stay for scouts and a small clutch.
local least_stock = 8
local blow_lifetime = 18000
-- So many machines and poles razed with no more ticks than this between two of them are a heavy loss.
local heavy_loss, loss_gap = 8, 1800
-- So long after scouts begin to roam the first attack waits for no turret any more (first_attack).
local armed_after = 216000
local recruitment=require('field.recruitment')
local open_ground=require('field.open_ground')
local factory_size=require('field.factory_size')
local bases=require('field.bases')
director.income_period=income_period
-- The trips of a round of roaming scouts, one in each direction of the compass.
director.roam_round=8

-- What the growth of the enemy with the factory (field.factory_size) multiplies: what the colony earns and
-- saves, the animals of the Director and their clutches, the fronts, and the scouts with what they are paid
-- from. growth is the factor. As many bases as it says, a whole number, strike one place together where a messenger
-- tells the others of it, and never fewer than without the growth. None of them has an upper end or falls as the factory
-- grows, and the settings of the map are the values that it multiplies. From twice as strong on the factory is a large
-- one (large_factory): then the bases pass on what they know, and what looks at each wave, animal and base does a share
-- of them in each update.
local growing={'income','pollution_income','credit_cap','active_limit','brood_stock','brood_clutches','front_limit',
  'recon_limit','recon_cap','recon_income','scouts_most'}
local function grow(rules,factor)
  rules.growth=factor
  rules.large_factory=factory_size.large(factor) or nil
  if factor==1 then return end
  for _,key in ipairs(growing) do rules[key]=math.floor(rules[key]*factor) end
  if rules.relay_radius then rules.joint_strikes=math.max(rules.joint_strikes,math.floor(factor)) end
  -- What is a heavy attack to a small factory is one of many to a large one: the rest comes later and is shorter.
  rules.heavy_attack=math.floor(rules.heavy_attack*factor)
  rules.recovery_ticks,rules.joint_rest=math.floor(rules.recovery_ticks/factor),math.floor(rules.joint_rest/factor)
end

-- Whether the Director defends attacked nests on the difficulty.
function director.defends(level) return (difficulty[level] or difficulty.medium).help~=nil end

function director.rules(options)
  local tier = difficulty[options.difficulty] or difficulty.medium
  local wealth = economy[options.difficulty] or economy.medium
  local explore = exploring[options.exploring or 'scouts-and-attacks']
  local rules = {
    difficulty = options.difficulty,
    experience = options.experience,
    front_limit = tier.fronts,
    recon_limit = tier.recon,
    recon_cap = tier.recon_cap,
    scout_minimum = tier.scouts,
    scouts_most = 6,
    recon_income = 1,
    heavy_attack = 3,
    recovery_ticks = tier.recovery * 60,
    mercy_ticks = tier.mercy and tier.mercy * 60,
    alternate_route = tier.route,
    reserve = tier.reserve,
    relay_radius = tier.relay,
    roam = explore.roam and tier.roam or nil,
    help = tier.help,
    dynamic_pauses = options.dynamic_pauses,
    armed_by = (tier.roam or difficulty.medium.roam).after + armed_after,
    first_attack = (options.first_attack or 0) * 3600,
    night_attacks = options.night_attacks,
    brood_stock = wealth.stock,
    brood_clutches = wealth.clutches,
    clutch_share = wealth.share,
    clutch_deposit = wealth.deposit,
    aimed = wealth.aimed,
    alone_ticks = explore.attack and wealth.alone or economy.medium.alone,
    own_cycle = wealth.own_cycle and explore.attack
  }
  for _,option in ipairs(wave_settings) do
    local value=options.economy[option.key] or option.default
    rules[option.key]=math.min(option.max,math.max(option.min,math.floor(value)))
  end
  for key,factor in pairs(scaled) do rules[key]=math.floor(rules[key]*wealth[factor]) end
  rules.brood_stock=math.max(least_stock,math.min(rules.brood_stock,rules.active_limit))
  rules.front_limit=options.difficulty=='nightmare' and rules.max_fronts or math.min(tier.fronts,rules.max_fronts)
  rules.joint_strikes=wealth.joint and rules.max_fronts or 1
  rules.joint_rest=wealth.joint and wealth.joint.rest*60 or rules.recovery_ticks
  grow(rules,factory_size.factor(options))
  return rules
end

-- How much of its difficulty a colony has at the evolution: nothing at 0, all of it once the
-- first medium biters hatch, so that the first hour is not flooded.
function director.grown(evolution) return math.min(1,evolution/young_below) end

-- Target size (5.2.4): min(max_unit_group_size, round(B x (1 + 3 x evolution))).
function director.target_slots(rules,evolution)
  local full=base_slots[rules.difficulty]
  local young=young_slots[rules.difficulty] or full
  local size=math.floor((young+(full-young)*director.grown(evolution))*(1+3*evolution)+0.5)
  return math.min(game.map_settings.unit_group.max_unit_group_size,size)
end

-- Whether a wave of the slots is only a few animals: less than a quarter of the target size.
function director.few(slots,rules,evolution) return slots<director.target_slots(rules,evolution)/4 end

function director.new(tick,rules)
  return {
    credits = rules and math.min(rules.start_credits,rules.credit_cap) or 12,
    income_tick = tick, grace_until = tick + 600,
    next_wave = tick, booked = {}, pressure_count = 0, operations = 0, spent = 0,
    recon_credits = 0, recon_booked = {}, scent = {}, scent_cursor = 1
  }
end

-- Saves from before the reconnaissance ledger start it empty. Their in-flight
-- reconnaissance moves over at the next reconciliation (release_missing).
-- The census fills an empty scent list within one pass over the registry.
function director.migrate(state)
  state.recon_credits=state.recon_credits or 0
  state.recon_booked=state.recon_booked or {}
  state.scent=state.scent or {}
  state.scent_cursor=state.scent_cursor or 1
end

local function ramp(first,last,progress)
  first=math.min(first,last)
  return first+math.floor((last-first)*progress/100)
end

-- The room grows with the maturity. While a nest lives it holds the deposit of a clutch
-- (state.wave_deposit), so that a small colony too can save for a wave of the target size.
function director.cap(state,rules)
  -- Even a zero-balance opening must have storage for its first replenishment.
  local room=ramp(math.max(rules.start_credits,opening_size),rules.credit_cap,state.maturity or 0)
  return math.max(room,math.min(rules.credit_cap,state.wave_deposit or 0))
end

local function ledger(state)
  local fronts,units=0,0
  for _,count in pairs(state.booked) do
    fronts=fronts+1
    -- Pre-upgrade booleans are reconciled against the actual groups before launch.
    units=units+(type(count)=='number' and count or opening_size)
  end
  return fronts,units
end

function director.active_units(state)
  local _,units=ledger(state)
  return units
end

function director.recon_parties(state)
  local parties=0
  for _ in pairs(state.recon_booked) do parties=parties+1 end
  return parties
end

local function usable(n)
  return contacts.is_nest(n) and n.active and not n.surface.peaceful_mode and not n.surface.no_enemies_mode
end

-- A census reading counts while it is no older than the census lifetime.
local function current(stamp,tick)
  return stamp.tick<=tick and tick-stamp.tick<census_lifetime
end

-- A scent row stands while its nest is live in the registry and its reading
-- is as current as the income census requires.
local function scent_entry(registry,row,tick)
  local slot=registry.index[row.id]
  local entry=slot and registry.nests[slot]
  if entry and current(row,tick) and usable(entry.nest) then return entry end
end

-- A scout can walk away from the nest over its ground. Ground does not close
-- once open; closed ground is read again with the census lifetime, so
-- landfill can open an island. known holds the islands this census has read: the
-- nests on one island read its tiles once between them.
local function leaves(entry,tick,known)
  local ground=entry.ground
  if not (ground and (ground.open or current(ground,tick))) then
    ground={tick=tick,open=open_ground.leaves(entry.nest,known)}
    entry.ground=ground
  end
  return ground.open
end

-- The most polluted nests a scout can walk away from, best first, ties by
-- unit number: a trail from an island or a closed shore never reaches the
-- factory. The rows of the nests a batch sampled are replaced by its
-- readings; other rows stay while they stand. The nursery stays while its
-- nest keeps a row; else the first row's nest becomes it (ruling R11).
local function rank_scent(state,registry,sampled,rows,tick)
  for _,row in ipairs(state.scent) do
    if not sampled[row.id] and scent_entry(registry,row,tick) then rows[#rows+1]=row end
  end
  table.sort(rows,function(a,b)
    if a.value~=b.value then return a.value>b.value end
    return a.id<b.id
  end)
  local kept,known={},{}
  for _,row in ipairs(rows) do
    if #kept==scent_rows then break end
    if leaves(scent_entry(registry,row,tick),tick,known) then kept[#kept+1]=row end
  end
  state.scent=kept
  local nursery=kept[1] and kept[1].id
  for _,row in ipairs(kept) do
    if row.id==state.nursery then nursery=row.id end
  end
  state.nursery=nursery
end

-- Remember local sightings across batches. With 512 registered nests the
-- running map revisits every location within 7,680 ticks. A stopped director
-- cannot use old sightings to collect income when it resumes. A nest that went
-- without its death event leaves its base here.
local function observe_nests(state,registry,tick,payday)
  local nests=registry and registry.nests
  if not nests or #nests==0 then return 0 end
  if not payday and tick-(state.census_tick or state.income_tick)<census_interval then return 0 end
  local slot=math.min(state.census_next or 1,#nests)
  local sampled,scent={},{}
  -- A pass takes no longer with more nests than 512: the air at them is read in larger batches, the animals of no more.
  for i=1,math.min(math.max(census_batch,math.ceil(#nests/census_pass)),#nests) do
    local entry=nests[slot]
    local n=entry.nest
    entry.air=nil
    if i<=census_batch then entry.census=nil end
    if not n.valid then bases.remove(registry,entry.id) end
    if usable(n) then
      sampled[n.unit_number]=true
      local raw=contacts.air(n)
      if raw then
        -- Income reads the capped value; the scent list ranks the raw reading.
        entry.air={tick=tick,value=math.min(100,raw)}
        if raw>0 then scent[#scent+1]={id=n.unit_number,value=raw,tick=tick} end
      end
      local units=i<=census_batch and recruitment.free_units(n,nil,48)
      if units and #units>0 then entry.census={tick=tick,units=units} end
    end
    slot=slot%#nests+1
  end
  state.census_next,state.census_tick=slot,tick
  rank_scent(state,registry,sampled,scent,tick)
  if not payday then return 0 end
  local pollution=0
  for _,entry in ipairs(nests) do
    local air=entry.air
    if air and air.value>pollution and current(air,tick) and usable(entry.nest) then
      pollution=air.value
    end
  end
  return math.floor(pollution)
end

-- A mobile unit can occur in two nests' sightings or already belong to a
-- paid wave. Recheck eligibility and current proximity before counting it.
local function observed_surplus(registry,tick)
  local seen,strength={},0
  for _,entry in ipairs(registry and registry.nests or {}) do
    local sample,n=entry.census,entry.nest
    if sample and (not current(sample,tick) or not usable(n)) then
      entry.census=nil
    elseif sample then
      local surplus=-kept_at_nest
      local p=n.position
      for _,u in ipairs(sample.units) do
        if u.valid and u.surface==n.surface and not seen[u.unit_number] and recruitment.eligible(u,n) then
          local q=u.position
          if (p.x-q.x)^2+(p.y-q.y)^2<=20^2 then
            seen[u.unit_number]=true
            surplus=surplus+1
          end
        end
      end
      strength=strength+math.max(0,surplus)
      if strength>=grown_strength then break end
    end
  end
  return strength
end

-- The credits for a clutch of the target size at the evolution, none without a living nest.
local function deposit_of(registry,rules)
  for _,entry in ipairs(registry and registry.nests or {}) do
    local n=entry.nest
    if usable(n) then
      return math.ceil(director.target_slots(rules,n.force.get_evolution_factor(n.surface))*rules.clutch_deposit)
    end
  end
  return 0
end

local function approach(current,target,step)
  return math.min(current+step,math.max(current-step,target))
end

function director.advance(state,rules,tick,registry)
  local periods=math.floor((tick-state.income_tick)/income_period)
  local maturity=state.maturity or 0
  local pollution=state.local_pollution or 0
  local losses=state.recent_losses or 0
  local reading=observe_nests(state,registry,tick,periods>0)
  if periods>0 then
    -- When the simulation resumes after an idle gap there is no observation
    -- for the missed periods. Only the base income can accrue for them.
    local skipped=periods-1
    if skipped>0 then
      maturity=math.max(0,maturity-5*skipped)
      pollution=math.max(0,pollution-25*skipped)
      losses=math.max(0,losses-skipped)
      state.credits=math.min(director.cap(state,rules),state.credits+rules.income*skipped)
    end
    state.income_tick=state.income_tick+periods*income_period
    local strength=observed_surplus(registry,tick)+director.active_units(state)
    local target=math.min(100,math.max(0,math.floor(100*(strength-opening_size)/(grown_strength-opening_size))))
    maturity=approach(maturity,target,5)
    pollution=approach(pollution,reading,25)
    state.maturity=maturity
    state.local_pollution=pollution
    state.wave_deposit=deposit_of(registry,rules)
    local income=rules.income+math.floor(2*rules.income*maturity/100)
      +math.floor(rules.pollution_income*pollution/100)+math.floor(rules.loss_income*losses/4)
    state.last_income=income
    state.credits=state.credits+income
    state.recent_losses=math.max(0,losses-1)
    -- Reconnaissance has its own trickle. It is not a share of the main income.
    state.recon_credits=state.recon_credits+periods*rules.recon_income
  end
  state.credits=math.min(director.cap(state,rules),state.credits)
  state.recon_credits=math.min(rules.recon_cap,state.recon_credits)
end

-- Long scouting starts where the factory's pollution reaches the colony: the
-- registry entries of the standing scent rows, best first.
function director.scent_origins(state,registry,tick)
  local origins={}
  for _,row in ipairs(state.scent) do
    local entry=scent_entry(registry,row,tick)
    if entry then origins[#origins+1]=entry end
  end
  return origins
end

-- Whether the base holds a card a wave may still go for.
local function holds_card(book,tick)
  for _,card in ipairs(book.cards or {}) do
    if card.seen<=tick and tick-card.seen<=bases.memory_ticks then return true end
  end
  return false
end

-- The nest from which scouts roam (rules.roam) while no smoke reaches any nest: of the bases
-- that know no target the one with the fewest full rounds of trips, one in each of the eight
-- directions (ties: the lower id), and of its nests the first a scout can walk away from. A
-- round stays at one base, so that not every base hatches scouts of its own for one trip.
-- At most one nest's ground is read anew in a tick, however often it is asked.
function director.roam_nursery(state,registry,tick,rules)
  if not rules.roam or tick<rules.roam.after or #director.scent_origins(state,registry,tick)>0 then return end
  local rows={}
  for id,base in pairs(registry.bases or {}) do
    if not holds_card(base.book,tick) then rows[#rows+1]={id=id,base=base,rounds=math.floor((base.book.roams or 0)/director.roam_round)} end
  end
  table.sort(rows,function(a,b) return a.rounds<b.rounds or (a.rounds==b.rounds and a.id<b.id) end)
  for _,row in ipairs(rows) do
    for _,entry in ipairs(bases.members(registry,row.base)) do
      if usable(entry.nest) then
        local read=entry.ground and (entry.ground.open or current(entry.ground,tick))
        if not read then
          if state.roam_read==tick then return end
          state.roam_read=tick
        end
        if leaves(entry,tick,{}) then return entry.nest end
        if not read then return end
      end
    end
  end
end

-- Scouts hatch where long scouting starts: at the nursery the census keeps, a
-- nest among the scent rows, else at the most polluted nest. Without a scent
-- row they hatch where they roam from, if they do: no trail would take them.
function director.scout_nursery(state,registry,tick,rules)
  local origins=director.scent_origins(state,registry,tick)
  for _,e in ipairs(origins) do
    if e.id==state.nursery then return e.nest end
  end
  return origins[1] and origins[1].nest or director.roam_nursery(state,registry,tick,rules)
end

-- The dying nest must be registered. A second living observer in sight, or
-- its own recent close-range alarm, is evidence that the loss was observed.
function director.nest_lost(state,registry,n,tick,rules)
  if not state or not registry or not usable(n) then return false end
  local slot=registry.index[n.unit_number]
  local entry=slot and registry.nests[slot]
  if not entry or entry.nest~=n or entry.loss_recorded then return false end
  local alarm=registry.alarm
  local witnessed=alarm and alarm.nest==n and tick>=alarm.tick and tick-alarm.tick<=360
  if not witnessed then
    for _,other in ipairs(registry.nests) do
      local observer=other.nest
      if observer~=n and not other.loss_recorded and usable(observer) and observer.surface==n.surface then
        local dx,dy=n.position.x-observer.position.x,n.position.y-observer.position.y
        if dx*dx+dy*dy<=36^2 then witnessed=true break end
      end
    end
  end
  if not witnessed then return false end
  director.advance(state,rules,tick,registry)
  entry.loss_recorded=true
  state.recent_losses=math.min(4,(state.recent_losses or 0)+1)
  return true
end

-- Charge a whole amount to one account of the ledger after its income is due.
local function spend(state,account,amount,tick,rules)
  if not state or type(amount)~='number' or amount<1 or amount%1~=0 then return false end
  director.advance(state,rules,tick,storage and storage.fed_combat)
  if amount>state[account] then return false end
  state[account]=state[account]-amount
  return true
end

function director.spend_brood(state,amount,tick,rules)
  if not spend(state,'credits',amount,tick,rules) then return false end
  state.brood_spent=(state.brood_spent or 0)+amount
  return true
end

-- What was paid for eggs that can never hatch, as their animal went with its mod, is given back.
function director.refund_brood(state,amount)
  state.credits,state.brood_spent=state.credits+amount,(state.brood_spent or 0)-amount
end

-- Scout clutches are paid from recon credits, like the missions that use them.
function director.spend_recon(state,amount,tick,rules)
  return spend(state,'recon_credits',amount,tick,rules)
end

-- An admin gives the colonies credits, or takes some away. The bank holds no more than its room and never less than none.
function director.grant(state,rules,tick,amount)
  director.advance(state,rules,tick,storage.fed_combat)
  state.credits=math.max(0,math.min(director.cap(state,rules),state.credits+amount))
end

-- An admin holds the Director to the defense of its nests until the tick, or ends that with the present one.
function director.hold(state,tick) state.grace_until=tick end
function director.held(state,tick) return tick<state.grace_until end

function director.phase(state, rules, tick)
  if not rules.dynamic_pauses then return "build" end
  local age = state.peak_tick and tick - state.peak_tick or math.huge
  if age < 60 then return "peak" end
  if age < 180 then return "fade" end
  if age < 180 + (state.after_blow and rules.joint_rest or rules.recovery_ticks) then return "rest" end
  if rules.mercy_ticks and state.spared_until and tick < state.spared_until then return "rest" end
  return "build"
end

-- The budget holds to defense in the grace period and outside the build
-- phase (the peak, fade and rest after a heavy attack of the Director, or a heavy loss).
function director.defense_only(state,rules,tick)
  return director.held(state,tick) or director.phase(state,rules,tick)~="build"
end

-- The rules the wave layer decides under: the map's rules with the budget's
-- pause (defense_only), which pauses Director clutches as it paused the 0.20
-- assaults, and as long as the first attack waits (first_attack). early tells that no attack may leave
-- yet, whatever happens, and held that an admin holds them all at their nests. Without a
-- bank nothing pauses. by_day tells that waves wait for the dark (night).
function director.wave_rules(state,rules,tick)
  local paced={}
  for key,value in pairs(rules) do paced[key]=value end
  paced.held=state~=nil and director.held(state,tick)
  paced.early=state~=nil and (paced.held or state.unarmed==true or tick<rules.first_attack)
  paced.by_day=rules.night_attacks and night.awaited(game.surfaces.nauvis) or false
  paced.defense_only=state~=nil and (paced.early or director.defense_only(state,rules,tick))
  return paced
end

-- Clutches of several bases left together: the pause that their hits start is a longer one, in
-- which the player rebuilds and the bank saves for the next blow. One that has not hit by
-- blow_lifetime is over, and what hits later is another attack.
function director.blow(state,tick) state.blow=tick end

-- A hit of a Director attack counts by its impact, within a second only the
-- heaviest one. Impacts of three in all (rules.heavy_attack, more with a large factory), with no gap above 600 ticks, start the
-- pause.
function director.pressure(state, tick, rules, impact)
  impact=impact or 1
  if rules and director.phase(state,rules,tick)~="build" then return end
  local previous=0
  if state.last_pressure and tick-state.last_pressure<60 then
    previous=state.pressure_weight or 1
    if previous>=impact then return end
  else
    if not state.last_pressure or tick-state.last_pressure>600 then state.pressure_count=0 end
    state.last_pressure=tick
  end
  state.pressure_weight=impact
  state.pressure_count=state.pressure_count+impact-previous
  if state.pressure_count >= (rules and rules.heavy_attack or 3) then
    state.peak_tick = tick
    state.after_blow,state.blow = state.blow~=nil and tick-state.blow<=blow_lifetime,nil
    state.pressure_count = 0
  end
end

-- A wave razed a machine or a pole of a player. After a heavy loss the rest lasts longer, counted from the last
-- one that fell: until then a beginner meets only the groups of the game itself.
function director.razed(state,tick,rules)
  if not rules.mercy_ticks then return end
  local lost=state.lost
  if not lost or tick-lost.tick>loss_gap then
    lost={count=0}
    state.lost=lost
  end
  lost.tick,lost.count=tick,lost.count+1
  if lost.count>=heavy_loss then state.spared_until=tick+rules.mercy_ticks end
end

-- What a nest may send against an attacker (offer.defense): the rules with the number of
-- units that may leave now, or nil. A defense is free of credits, so that nobody empties the
-- bank by poking nests (H4); the fronts, their pace and the unit limit bound it, and while it
-- runs it is a front like any other.
local function defense_offer(state,rules,tick,fronts,units,size)
  if not rules.help or fronts>=rules.front_limit or units>=rules.active_limit or tick<state.next_wave then return end
  local defense={}
  for key,value in pairs(rules) do defense[key]=value end
  defense.recruit_limit=math.min(size,rules.active_limit-units)
  return defense
end

-- Fronts and reconnaissance are offered separately. The front ledger books
-- defense and colony jobs; Director clutches pay the main bank when they are
-- bought (spend_brood); every attack is a commanded wave. A gated front keeps
-- the offer alive while a recon slot and a recon credit above the reserve are
-- free; the gate is returned with it. Front pacing, the unit limit and the
-- main bank never gate reconnaissance. With an alarm the offer also stands while a
-- nest may be defended. The recon reserve holds credits that
-- only a scout clutch may spend (brood.scout_reserve). Building is open while a
-- colony job would leave one more front free: where units defend their nests (reserve)
-- the last front is theirs, so there no colony builds with one front in all.
function director.offer(state, rules, tick, active_count, alarm, recon_active, recon_reserve)
  director.advance(state,rules,tick,storage and storage.fed_combat)
  local booked,units=ledger(state)
  local defense_only = director.defense_only(state, rules, tick)
  local logistics = tick>=state.grace_until and rules.model_missions
  local front_gate
  local fronts=math.max(active_count,booked)
  if fronts>=rules.front_limit then front_gate="all_fronts_committed"
  elseif units>=rules.active_limit then front_gate="animal_limit"
  elseif state.credits==0 then front_gate="no_credits"
  elseif tick<state.next_wave then front_gate="wave_cooldown"
  elseif defense_only and not logistics then front_gate="recovery_or_grace" end
  local free_recon=math.max(0,rules.recon_limit-math.max(recon_active or 0,director.recon_parties(state)))
  local reserve=recon_reserve or 0
  local recon_open=free_recon>0 and state.recon_credits>reserve
  local size=ramp(opening_size,rules.recruit_max,state.maturity or 0)
  local defense=defense_offer(state,rules,tick,fronts,units,size)
  if front_gate and not recon_open and not (alarm and defense) then return nil,front_gate end
  local offer = {}
  for key, value in pairs(rules) do offer[key] = value end
  offer.defense_only = defense_only
  offer.model_missions = logistics
  -- A party spends only the existing balance, within the bank's room and
  -- the unit limit. Recruitment must still verify the physical surplus.
  local room=math.max(0,math.min(director.cap(state,rules),rules.active_limit-units))
  offer.front_gate=front_gate
  offer.defense=defense
  offer.building_open=not front_gate and (not rules.reserve or fronts+1<rules.front_limit)
  offer.free_recon=free_recon
  offer.recon_open=recon_open
  offer.recon_reserve=reserve
  offer.recruit_limit = math.min(size,room,state.credits)
  return offer,front_gate
end

-- The ledger can take a party of that size as a front now, on the offer it left on.
local function bookable(state,id,count,tick,offer)
  return offer and id and not state.booked[id] and not state.recon_booked[id] and type(count)=='number'
    and count>=1 and count%1==0 and tick>=state.next_wave and count<=offer.recruit_limit
end

-- It is a front from now on, and the next one waits its time.
local function commit(state,id,count,tick)
  state.booked[id] = count
  state.operations = state.operations + 1
  state.spent = state.spent + count
  state.next_wave = tick + min_wave_spacing
  return true
end

-- The game thread creates the group and books its actual members in the same update.
function director.book(state, id, count, tick, offer)
  if not bookable(state,id,count,tick,offer) or offer.front_gate or count>state.credits then return false end
  local fronts,units=ledger(state)
  if fronts>=offer.front_limit or units+count>offer.active_limit then return false end
  state.credits = state.credits - count
  return commit(state,id,count,tick)
end

-- A defense that left on offer.defense. It costs no credit.
function director.book_defense(state, id, count, tick, defense)
  return bookable(state,id,count,tick,defense) and commit(state,id,count,tick) or false
end

-- Scouts are paid from recon credits above the offer's reserve, escorts from
-- the main bank. A recon booking does not pace fronts and is not an operation.
-- The offer's recon_open counts live reconnaissance; the ledger count covers
-- bookings since the offer.
function director.book_recon(state, id, scouts, offer, escorts)
  escorts=escorts or 0
  if not offer or not offer.recon_open or not id or state.booked[id] or state.recon_booked[id] or type(scouts)~='number'
     or scouts<1 or scouts%1~=0 or type(escorts)~='number' or escorts<0 or escorts%1~=0 then return false end
  if director.recon_parties(state)>=offer.recon_limit or scouts>state.recon_credits-offer.recon_reserve
     or escorts>state.credits then return false end
  state.recon_credits = state.recon_credits - scouts
  state.credits = state.credits - escorts
  state.recon_booked[id] = scouts + escorts
  return true
end

-- A party that the engine re-forms under a new group keeps its booking.
function director.rebook(state, old, new)
  for _,bookings in ipairs{state.booked,state.recon_booked} do
    if bookings[old] then bookings[new],bookings[old]=bookings[old],nil end
  end
end

-- A booking follows its party: it stays in the ledger of the class in which
-- the party is live and is released once the party is gone. Front bookings
-- of reconnaissance launched before the ledger split move to the recon ledger.
function director.release_missing(state, live, live_recon)
  for _,bookings in ipairs{state.booked,state.recon_booked} do
    for id,paid in pairs(bookings) do
      local home,count=state.booked,live[id]
      if not count and live_recon then home,count=state.recon_booked,live_recon[id] end
      if not count or home~=bookings then bookings[id]=nil end
      -- Pre-upgrade booleans are kept until the group reports its paid size.
      if count then home[id]=type(count)=='number' and count or paid end
    end
  end
end

return director
