-- The wave cycle and Director clutches (spec 5.2.11, 5.5.4, 5.9.7).
--
-- * The cycle. A base's wave cycle runs from one dispatched wave of the base
--   to the next. The first cycle starts when the base's first wave is
--   adopted: the base buys the clutch that serves its second wave; the first
--   wave goes with what the engine gathered. On Hard and Nightmare (rules.own_cycle) a base that
--   knows a target it may attack and never had a wave starts its first cycle itself. Every
--   later dispatch (the first leg of a trail march included) orders the next cycle's
--   clutch, unless the base's
--   clutch still waits for its wave. A base has at most one clutch at a time.
--   The clutch counts as bought in the tick the cycle ordered it, so a wave adopted while it is
--   owed still meets it.
-- * The 0.20 pause: while the budget holds to defense (rules.defense_only:
--   the grace period and the rest after a heavy attack) no clutch is bought.
--   The hits of the units the Director bought start that rest (cycle.strikes),
--   whatever wave they go with. Native units start none, else a map with many of
--   them would never leave it.
-- * The owed clutch. A base that cannot buy its clutch owes it, the last one
--   ordered and no more, and buys it as soon as it can: once the pause ends (ruling
--   N-9), the bank holds the deposit for its target size (rules.clutch_deposit), the base
--   that has waited longest first (rulings N-11 and N-12), its nests have room for half the target
--   size or all they can ever have, and its called clutch is gone (ruling T37-8).
--   Fighters that stand at their nests and leave no room are its clutch, so a
--   base whose only nest they fill attacks with them: with a native group that
--   takes them along, through an open hole, or alone at the limit of ALONE_AFTER
--   (ruling WS-6). A clutch that ends before it was sent is owed again: it died,
--   or came home because it found no way to its staging point.
-- * The clutch: the nests' own spawn, as many as the main bank pays at their fed-roles prices,
--   at most the slot gap between the base's last wave (the wave just adopted
--   in the first cycle, the wave dispatched after that) and its target size,
--   but never less than the difficulty's share of the target size (rules.clutch_share, half
--   of it on Easy and Medium, ruling N-4: a base whose groups
--   are already large still adds to them), within each nest's brood
--   room, which always leaves the next scout clutch its room (R85). It
--   hatches through brood.start_assault at the base's living member nests,
--   nearest the buying wave's staging point first (nearest the base anchor in
--   the first cycle, whose wave has no staging point yet at adoption), each
--   part no larger than can hatch within one hold window. The bank pays at
--   purchase, so the clutches of all bases share one account and no credit is
--   spent twice. Only the units hatched for the clutch belong to it, at
--   whichever nest of their base they stand: one whose nest falls walks to
--   another and stays in its clutch, which waits for it. The fighters of a save
--   from before the wave Director (brood.inherit) are their base's first
--   clutch. One that missed its clutch goes with the base's next clutch or
--   adopted wave that can take it, and so does every stocked fighter that came
--   home from a group that ended.
-- * Hatched, the clutch waits at its nests (ruling N-10: at a staging point,
--   clutches that waited for a wave were shot down), and its base's next
--   adopted wave takes it along, whatever that wave's order. A clutch that
--   hatched after that wave set out is called to the wave's staging point, when
--   it gets there before the wave leaves: its units form a group registered as a
--   wave whose clutch field holds the clutch. It serves a wave adopted in or
--   after the tick it was bought, not its buyer, nor the half the buyer split
--   off. Without its wave it returns to its nests (wave_meeting.follow) and waits on.
-- * Mass (ruling WS-1): a clutch never leaves alone. It joins the wave that waits at
--   its base, also the one that bought it, is called to one on its way, or waits on.
--   Only an open hole in reach lets it go without a wave, at once and in a pause too:
--   the base bought it before, and the hole closes sooner than a pause ends. In the pause of an admin
--   (rules.held) it stays.
--   One exception (ruling WS-6): a clutch that no native group of its base took along
--   within ALONE_AFTER ticks of its being ready goes alone, a wave like any other, once
--   the budget does not pause. Its places in the stock are free again once its units are
--   spent. On Hard and Nightmare a clutch whose base knows
--   a target it may attack waits only the ticks of the difficulty (rules.alone_ticks), so
--   that a full bank becomes an attack without any pollution. A young colony waits longer
--   (YOUNG). Of those that may go alone one leaves in an update. With fed-night-attacks none does by
--   day (rules.by_day), whatever its wait.
-- * Joint strikes (rules.joint_strikes, Nightmare): while two bases wait for a bank that can
--   hold the deposits of both it saves them and they buy together. The clutch that is ready
--   first waits for the other, then the ready clutches of all bases that know a target leave
--   together, the one with the longest walk first. The walk is the way its base knows to its first
--   target, round the guns and through the woods; one of them works it out in an update. At its
--   staging point each waits for those that are still on their way, and goes the later the shorter its
--   own way from there is (wave_meeting.awaits).
--   A clutch that is still at its nests while one of them stands there leaves at once: the walk was worked out too long.
--   So they strike at about the same time, each where its own base sends it. The hits of such a blow
--   start a longer pause (wave_budget.blow).
-- * Dark places (night.departure): a clutch that would go alone within a minute, and whose target is known to stand
--   without power at a time of day, leaves so that it comes then.
-- * While a player is away at a nest (away_strike) the bases that hear of it strike now: their ready
--   clutches leave without a wait and in the rest after an attack too (clutch.now), and one without a
--   clutch buys as soon as the bank holds a credit for each slot of the least one, out of its turn and
--   alone (row.strike). Both hold for STRIKE_TICKS, and for a clutch that hatches meanwhile from then on.
-- * Kept from the 0.20 assaults: the sector retarget (R90) and the pause.
--   Their start rule, card filter, card-window arithmetic, march estimate,
--   gathering timers and cooldown are gone.
-- The wave layer depends on the cycle one way: waves hands in the services
-- the cycle uses (cycle.bind) when it loads; every use asserts the binding.
local brood=require('campaign.brood')
local units=require('campaign.brood_units')
local budget=require('campaign.wave_budget')
local night=require('campaign.night')
local breach=require('field.breach')
local strike_plan=require('campaign.strike_plan')
local decisions=require('campaign.wave_decisions')
local targets=require('campaign.wave_targets')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local ordered=require('field.ordered')
local roster=require('campaign.wave_roster')
local funnel=require('field.funnel')
local wave_log=require('campaign.wave_log')
local deadlines=require('field.deadlines')
local woods=require('field.woods')
local work=require('campaign.work_phases')
local cycle={}

-- The ticks a ready clutch waits at its nests for a native group of its base before it
-- goes alone (ruling WS-6). Its hatchlings keep their places in the brood's stock, which
-- every base shares, for as long as they wait: bases that get no native group
-- any more would hold the whole stock and the other bases could buy no clutch. A base that
-- still gets groups never meets the limit: a wave waits for size at most 10,800 ticks and
-- takes the clutch along.
local ALONE_AFTER=36000
-- At most 4 bases that owe a clutch look for it in one update, in turns. A look counts
-- the room of all their nests and the whole stock, and a large map has dozens of them:
-- 32 bases each have their turn within 480 ticks. As many with a clutch that has waited its
-- time look for a target, and as many without a cycle.
local ORDERS=4
-- With a large factory a bank this full tells that the animals the Director may lead run short before the credits do.
local RICH=1/4
-- With a large factory so many hatched or hatching clutches are looked at in an update, in turns: each look reads all
-- its animals. One whose tick to leave has come is looked at beside them (cycle.send_off).
local CLUTCHES=4
-- The fighters that came home are a clutch of their base again there, looked for in every so many updates: hundreds of
-- bases wait for minutes until one buys again, and the animals would hold their places in the stock meanwhile.
local RETURNED_TURNS=4
-- So many bases are told of a target, or asked for one, in an update: each time a book is read and a report filed.
local ASKED=4
-- So many of the bases that hold a card are asked in an update whether they know a target still.
local TRIED=8
-- In a young colony (budget.grown) the wait alone grows in a line to ALONE_AFTER at evolution
-- 0, so that the first scouts of a new map do not bring an attack every few minutes. A base
-- that never had a native group waits for none longer than 24,000 ticks: it may have seen
-- its target once, and a card is current for 36,000.
local OWN_AFTER=24000
-- A ready clutch waits so long for one that another base hatches, if that is hatched by then, and at most so long for
-- those with a longer walk.
local PARTNER_TICKS,JOINT_TICKS=3600,1800
-- With a large factory a clutch waits so long while bases around it hatch and fewer are ready than may strike together,
-- and those around one buy for so long before another quarter has its turn.
local GANG_TICKS,QUARTER_TICKS=7200,3600
-- The bank saves for two whole waves no longer than this. After it one base buys alone: a small
-- colony would save for ten minutes.
local SAVE_TICKS=5400
-- So long after a base was told to strike now the bank buys for it at once, and its clutch leaves at once.
local STRIKE_TICKS=1800
-- The most slots of an animal of the game.
local HEAVY=3

local services
-- The wave services: register(group, base, tick), start(wave, tick, rules),
-- waiting(base, party), overfull(wave, party), host(base, clutch, units, tick), call(clutch wave, wave, tick),
-- take(wave, units), stands(blow), target_slots(rules, evolution), hold_deadline(rules, tick),
-- slots_of(name).
function cycle.bind(given) services=given end

local function wave_services()
  return assert(services,'campaign.waves binds the cycle services when it loads; require it before using the cycle')
end

local function state()
  local root=storage.fed_cycle
  if not root then
    root={bases={},bought=0,alone=0,ended={},outcomes={}}
    storage.fed_cycle=root
  end
  return root
end

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end

local function living(s,base)
  local list={}
  for _,e in ipairs(bases.members(s,base)) do
    if e.nest.valid and e.nest.active then list[#list+1]=e.nest end
  end
  return list
end

-- The most and the least slots of a unit the nest can hatch for the base now, 0 where it can hatch none.
local function weights(nest,base_id)
  local most,least=0,math.huge
  for _,name in ipairs(brood.assault_spawn(nest,base_id)) do
    local slots=wave_services().slots_of(name)
    most,least=math.max(most,slots),math.min(least,slots)
  end
  return most,most>0 and least or 0
end
local function heaviest(nest,base_id) return (weights(nest,base_id)) end

-- The units as a party that may join a wave (wave_meeting.overfull).
local function party_of(units,rules)
  local party={slots=0,members=units,by_day=rules.by_day}
  for _,unit in ipairs(units) do party.slots=party.slots+wave_services().slots_of(unit.name) end
  return party
end

local function evolution() return game.forces.enemy.get_evolution_factor(game.surfaces.nauvis) end
local function target_slots(rules) return wave_services().target_slots(rules,evolution()) end
-- The least slots of a clutch: half the target size, and as the colony grows up to the share
-- of its difficulty.
local function least_slots(rules,target)
  return math.ceil(target*(.5+(rules.clutch_share-.5)*budget.grown(evolution())))
end

-- What the bank must hold for a clutch (rulings N-11 and N-12): the deposit for each slot of
-- the target size.
local function deposit(rules) return math.ceil(target_slots(rules)*rules.clutch_deposit) end

-- No other base has waited longer for the bank (ties to the lowest id). row.waits is
-- the tick since when a base with room waits for it, whatever it orders meanwhile.
local function in_turn(base_id,row)
  for id,other in pairs(state().bases) do
    if id~=base_id and other.owed and other.waits
        and (other.waits<row.waits or (other.waits==row.waits and id<base_id)) then return false end
  end
  return true
end

-- The other base with room that has waited longest for the bank (ties to the lowest id), where
-- bases strike together.
local function partner(base_id,rules)
  if rules.joint_strikes<2 or rules.large_factory then return end
  local best
  local rows=state().bases
  for _,id in ipairs(ordered.keys(rows)) do
    local row=rows[id]
    if id~=base_id and row.owed and row.waits and not cycle.called(id) and (not best or row.waits<rows[best].waits) then best=id end
  end
  return best
end

-- Whether the base may buy now, after so many ticks in the line, and whether it shares the bank
-- with the other base that waits. A bank that has no room for the deposits of both saves for one
-- whole wave, not for two halves, and one that has no room for that either is enough when full.
local function ripe(director,rules,other,waited)
  local one,room=deposit(rules),budget.cap(director,rules)
  if other and 2*one<=room then
    if director.credits>=2*one then return true,true end
    if waited<SAVE_TICKS then return false end
  end
  return director.credits>=math.min(one,room),false
end

-- The base buys at its nests, nearest the buying wave's staging point first,
-- for at most the given slots and credits, with dear the dearest animals each nest has. Whether any of it hatches.
-- The animals of the game are few enough slots apart to count each as the heaviest one. A mod may have some of 10 beside
-- others of 1: there the clutch itself is measured, and one animal comes though it is larger than the gap.
local function buy(base_id,nests,gap,nursery,by,tick,rules,credits,dear)
  local hatching=false
  for _,n in ipairs(nests) do
    local each,least=weights(n,base_id)
    local want=each>0 and math.floor(gap/each) or 0
    if each>HEAVY and gap>0 then want=math.max(1,math.floor(gap/least)) end
    if want>=1 then
      local started,_,list,cost=brood.start_assault(n,want,tick,rules,base_id,nursery,by,credits,dear,gap)
      if started>0 then
        hatching,credits=true,credits-cost
        for _,name in ipairs(list) do gap=gap-wave_services().slots_of(name) end
      end
    end
  end
  return hatching
end

-- The base was told lately to strike now, and nothing keeps the first attack back.
local function hurries(row,tick,rules)
  return row.strike~=nil and tick-row.strike<=STRIKE_TICKS and not rules.early
end

-- The clutch of the purchase the base's cycle ordered ({buyer, from, last, tick}), or the purchase stays owed (row.owed) until its next turn: in a
-- pause; on Hard and Nightmare while the base knows no
-- target; while its nests have no room; while the
-- bank holds too little or another base has waited longer for it. The room and the
-- fighters that stand at the nests must come to half the target size, or to all the
-- nests can have while nobody of the base is out. Where those fighters leave no room
-- they are the clutch. A base of Easy or Medium that knows no target leaves the stock room for
-- a whole wave of one that does, and buys nothing while the rest is less than its least
-- clutch. A clutch is the slot gap between the last wave's slots and
-- the target size, at least the share of it the rules ask for, as far as the bank pays. Where
-- none of it can hatch, as where the whole bank is less than the price of a unit, the order
-- stays owed without a place in the line. Where
-- another base waits for the bank too and bases strike together, the bank saves for both:
-- each spends half of it. One that strikes now (hurries) waits for no pause, no partner and no turn.
-- paid tells the second of them that its half is there. sorted is the
-- stock by bases that the looks of one update share (brood.free).
local function proceed(s,base_id,row,purchase,tick,rules,sorted,paid)
  row.owed=purchase
  local now=hurries(row,tick,rules)
  if rules.defense_only and not now then return end
  if rules.aimed and not targets.known(s,base_id,tick) then
    row.waits=nil
    return
  end
  local services=wave_services()
  local director=storage.fed_director
  local target=target_slots(rules)
  local half=math.ceil(target/2)
  local from=purchase.from
  -- A nest that hatches nothing a clutch may hold, as giants of a mod alone, offers no room.
  local nests={}
  for _,n in ipairs(living(s,bases.get(s,base_id))) do
    if heaviest(n,base_id)>0 then nests[#nests+1]=n end
  end
  table.sort(nests,function(a,b)
    local da,db=dist2(a.position,from),dist2(b.position,from)
    return da<db or (da==db and a.unit_number<b.unit_number)
  end)
  local nursery=budget.scout_nursery(director,s,tick,rules)
  local by=services.hold_deadline(rules,tick)
  local room,most=brood.places(nests,nursery,by-tick,rules)
  local free,places,slots=0,0,0
  for i,n in ipairs(nests) do
    free=free+room[i]
    slots=slots+room[i]*heaviest(n,base_id)
  end
  for _,unit in ipairs((brood.free(base_id,true,sorted))) do
    places=places+1
    slots=slots+services.slots_of(unit.name)
  end
  if places+free==0 or (slots<half and places+free<most) then
    row.waits=nil
    return
  end
  if free==0 then
    brood.enlist(base_id,sorted)
    row.clutch={bought=purchase.tick,buyer=purchase.buyer,now=now and row.strike or nil}
    row.owed,row.waits,row.strike=nil,nil,nil
    return
  end
  local least=least_slots(rules,target)
  -- A unit takes a slot or more, so a wave never needs more places than slots.
  local most_slots=targets.known(s,base_id,tick) and target or brood.vacant(rules)-target
  if most_slots<least then
    row.waits=nil
    return
  end
  row.waits=row.waits or tick
  -- Another base that could buy with it may not have had its look yet.
  if rules.joint_strikes>1 and not rules.large_factory and row.waits==tick and not paid then return end
  local other=not (paid or now) and partner(base_id,rules)
  if now then
    if director.credits<least then return end
  elseif not paid then
    local buys,shares=ripe(director,rules,other,tick-row.waits)
    if not buys or not (state().buyer==base_id or in_turn(base_id,row)) then return end
    other=shares and other
  end
  row.waits=nil
  local gap=math.min(most_slots,math.max(target-purchase.last,least))
  local credits=other and math.floor(director.credits/2) or director.credits
  -- Where the places run short before the credits do, each of them goes to the strongest animal.
  local rich=rules.large_factory and director.credits>=budget.cap(director,rules)*RICH
  if buy(base_id,nests,gap,nursery,by,tick,rules,credits,rich) then
    row.clutch={bought=purchase.tick,buyer=purchase.buyer,now=now and row.strike or nil}
    row.owed,row.strike=nil,nil
    state().bought=state().bought+1
    funnel.count('clutches_bought',1)
  end
  if other then
    local partner_row=state().bases[other]
    proceed(s,other,partner_row,partner_row.owed,tick,rules,sorted,true)
  end
end

-- The wave's base orders the next cycle's clutch; while its clutch is called the
-- order is owed. A wave whose base left the registry starts no cycle; on a map
-- without a bank the base buys none.
local function order(s,wave,tick,rules,last)
  local base=bases.get(s,wave.base)
  if not base then return end
  local root=state()
  local row=root.bases[wave.base] or {}
  root.bases[wave.base]=row
  if not storage.fed_director then return end
  local purchase={buyer=wave.id,from=point(wave.staging or base.anchor),last=last,tick=tick}
  -- With a large factory a hundred bases stand in the line, and the update looks at it (next_buyer).
  if cycle.called(wave.base) or rules.large_factory then row.owed=purchase
  else proceed(s,wave.base,row,purchase,tick,rules) end
end

-- A base that never had a wave orders its first clutch itself once it knows a target. The
-- wait of that clutch gives a native group its time. The cycle is the base's own (row.own)
-- until it has a native group.
local function open_cycle(s,base_id,tick)
  if not targets.known(s,base_id,tick) then return end
  state().bases[base_id]={own=true,owed={from=point(bases.get(s,base_id).anchor),last=0,tick=tick}}
end

-- The tick at which bases were last told to strike now.
function cycle.last_strike() return storage.fed_cycle and storage.fed_cycle.struck or -math.huge end

-- What the bank must hold at least for a base to buy a clutch that strikes now.
function cycle.strike_price(rules) return least_slots(rules,target_slots(rules)) end

-- Those of the bases that have a clutch strike now, and those that owe one while the bank can pay one. How many can at most: those
-- with a clutch, and as many others as the bank holds prices for.
local function hurry(ids,tick,rules)
  local rows,able,owing=state().bases,0,0
  local paid=math.floor(storage.fed_director.credits/cycle.strike_price(rules))
  for _,id in ipairs(ids) do
    local row=rows[id]
    if row and row.clutch then row.clutch.now,able=tick,able+1
    elseif row and paid>0 and row.owed then row.strike,owing=tick,owing+1 end
  end
  return able+math.min(owing,paid)
end

-- The clutch stays at its nests: when, with whom and for what it was to leave is forgotten.
local function stay(clutch)
  clutch.leaves,clutch.goes,clutch.blow,clutch.walk,clutch.dark=nil,nil,nil,nil,nil
  clutch.target,clutch.view,clutch.asked=nil,nil,nil
end

-- An admin orders the bases, which know a target, to strike (campaign.admin_orders), on every difficulty: one without a cycle begins its
-- own, and a clutch that was to strike another place with other bases goes for the named one. How many of them can at most.
function cycle.order_strike(s,ids,tick,rules)
  local rows=state().bases
  for _,id in ipairs(ids) do
    if not rows[id] or rows[id].closed then open_cycle(s,id,tick) end
    local clutch=rows[id] and rows[id].clutch
    if clutch and clutch.blow and clutch.blow.shared then stay(clutch) end
  end
  return hurry(ids,tick,rules)
end

-- No base is told to strike now any more, and no clutch is about to leave.
function cycle.calm()
  for _,row in pairs(state().bases) do
    row.strike=nil
    if row.clutch then
      row.clutch.now=nil
      stay(row.clutch)
    end
  end
end

-- The bases, which know a target, strike now as well as they can. False when none of them has a clutch
-- and the bank cannot pay one: nobody is told then.
function cycle.strike_now(ids,tick,rules)
  if hurry(ids,tick,rules)==0 then return false end
  state().struck=tick
  funnel.count('away_strikes')
  return true
end

-- The rules no longer let a base attack without a native group: its own cycle ends, and what
-- it bought stays at its nests and goes with the next native wave, or with the next clutch
-- once the rules allow it again.
local function close_cycle(row)
  row.closed,row.owed,row.waits,row.clutch=true,nil,nil,nil
end

-- A clutch, or a wave that may have taken one along, ended before it was sent, with
-- so many slots left: the base owes a clutch, unless it has one or ordered one since, or
-- its own cycle has ended.
-- A clutch that died at its nests is owed for the wave that ordered it.
local function owe(base_id,last,tick,buyer)
  local row,base=state().bases[base_id],bases.get(storage.fed_combat,base_id)
  if row and base and storage.fed_director and not (row.closed or row.clutch or row.owed) then
    row.owed={buyer=buyer,from=point(base.anchor),last=last,tick=tick}
  end
end

-- The base's clutch has hatched: no egg is left, and none of its hatchlings is on
-- the way to a nest. One of which nobody lives is none any more, also when it never
-- hatched because its nests fell, and its order is owed again.
local function ready(row,base_id,tick,sorted)
  local clutch=row.clutch
  if not clutch or brood.assault_eggs(base_id)>0 then return false end
  local living,away=brood.clutch(base_id,sorted)
  if living==0 then
    row.clutch=nil
    owe(base_id,0,clutch.bought,clutch.buyer)
  end
  if living==0 or away then return false end
  clutch.ready=clutch.ready or tick
  return true
end

-- A base's first adopted wave starts the
-- base's first cycle: the clutch it buys serves the base's second wave. A
-- ready clutch joins the adopted wave.
-- The base's inherited fighters join any adopted wave, and so do hatchlings whose
-- clutch is none any more. By day only those come for whom one wave has room. Called before the wave's first order.
function cycle.on_adopted(s,wave,tick,rules)
  if not wave.base then return end
  local row=state().bases[wave.base]
  if not row or row.closed then
    state().bases[wave.base]=nil
    return order(s,wave,tick,rules,wave.slots)
  end
  row.own=nil
  local sorted={}
  local joins=ready(row,wave.base,tick,sorted)
  local all=joins or not row.clutch
  if wave_services().overfull(wave,party_of(brood.free(wave.base,all,sorted),rules)) then return end
  local list=brood.take(wave.base,all,sorted)
  if #list==0 then return end
  if joins then row.clutch=nil end
  wave_services().take(wave,list)
end

-- The base's clutch that a wave called, on its way there or back: its wave
-- record, nil when there is none.
function cycle.called(base)
  local row=storage.fed_cycle and storage.fed_cycle.bases[base]
  local wave=row and row.wave and storage.fed_waves and storage.fed_waves.records[row.wave]
  return wave and wave.clutch and wave or nil
end

-- A wave of the base goes (a dispatch, or the first leg of a trail march):
-- the base orders the next cycle's clutch, unless its clutch still hatches
-- or waits for its wave.
-- The building an admin named has had its wave then. A base that may not attack by itself orders none after it.
function cycle.on_dispatch(s,wave,tick,rules)
  if not wave.base then return end
  local row,base=state().bases[wave.base],bases.get(s,wave.base)
  for _,target in ipairs{wave.target or {},wave.aim} do
    if base and target.card and target.card.id==base.book.ordered then base.book.ordered=nil end
  end
  if row and (row.clutch or row.closed or row.own and not rules.own_cycle) then return end
  order(s,wave,tick,rules,wave.dispatch_slots or wave.slots)
end

-- The called clutch is back at its nests and waits there again. It is the clutch of
-- an order owed meanwhile.
function cycle.on_returned(wave,list,tick)
  brood.wait(list,tick)
  local row=state().bases[wave.base]
  if row and not row.closed then
    wave.clutch.now=nil
    stay(wave.clutch)
    row.clutch,row.owed=wave.clutch,nil
  end
end

-- The ticks a ready clutch whose base knows a target waits for a native group.
local function patience(row,rules)
  local ticks=rules.alone_ticks+math.floor((ALONE_AFTER-rules.alone_ticks)*(1-budget.grown(evolution())))
  return row.own and math.min(ticks,OWN_AFTER) or ticks
end

-- The ticks the units take to the target, by the way their base knows there.
local function walk_to(target,units) return woods.length(target.way or {units[1].position,target.goal})/deadlines.pace(units) end

-- The ticks the units of the base take to the first target of its order, and its goal.
local function walk_of(s,base_id,units,tick,rules)
  local target=targets.candidates(s,base_id,tick,party_of(units,rules).slots)[1]
  return walk_to(target,units),target.goal
end

-- The clutch of the base, not ready yet, has hatched by the given tick. One that is hatched and has a member on the way
-- home is there soon.
local function hatched(base_id,tick,till) return (brood.hatched_by(base_id) or tick)<=till end

-- Whether the base has weighed its targets lately for its clutch, the given units (clutch.view, the party of
-- targets.inquire). Else it takes one more turn at that.
local function has_weighed(s,base_id,clutch,units,tick,rules)
  local view=clutch.view or {base=base_id}
  clutch.view,view.slots=view,party_of(units,rules).slots
  if not view.asks and targets.kept(view,tick) then return true end
  targets.inquire(s,view,tick)
  return false
end

-- The bases that go for the leader's target with it (rules.joint_strikes, a large factory): those with a ready clutch
-- whose anchors lie nearest to its own and that a messenger of theirs would reach. While fewer are ready than may strike
-- and others around it hatch a clutch in time they wait, up to GANG_TICKS. Then the leader weighs its targets as a wave
-- does (has_weighed), and who does not hold that card is told of it, ASKED bases in an update (clutch.asked: who of them comes along).
-- One whose animals are in a fight or that does not take the card stays at home. The rows of the party, the leader
-- first, or nil while it waits, or while its target is not worked out or not everybody was asked: then the leader has the
-- next look as well (root.leader). The walk of the others is the straight one from their anchors at its pace: they set
-- out over the same ground.
local function gang(s,leader,tick,rules,sorted)
  local root=state()
  local rows=root.bases
  local clutch=rows[leader].clutch
  local around,hatches,till={},false,clutch.ready+GANG_TICKS
  for _,base in ipairs(bases.near(s,bases.get(s,leader),rules.relay_radius or 0)) do
    local other=base.id~=leader and rows[base.id] and rows[base.id].clutch
    if other and other.ready and not (other.leaves or other.goes) then around[#around+1]=base end
    -- One that knows no target yet will be told of one.
    hatches=hatches or other and not other.ready and hatched(base.id,tick,till)
  end
  if hatches and #around+1<rules.joint_strikes and tick<till then return end
  root.leader=leader
  local list=brood.free(leader,true,sorted)
  if not clutch.target then
    if not work.claim(tick,true) then return end
    if not has_weighed(s,leader,clutch,list,tick,rules) then return end
    clutch.target,clutch.asked=clutch.view.weighed.list[1],{}
    -- It weighed when it knew no target yet.
    if not clutch.target then
      clutch.view=nil
      return
    end
    clutch.walk=walk_to(clutch.target,list)
  end
  local party,left,pace={{id=leader,clutch=clutch}},ASKED,deadlines.pace(list)
  for _,base in ipairs(around) do
    if #party==rules.joint_strikes then break end
    local comes=clutch.asked[base.id]
    if comes==nil then
      if left==0 then return end
      left=left-1
      comes=brood.free(base.id,true,sorted)[1]~=nil and targets.takes(s,base.id,leader,clutch.target.card,tick)
      clutch.asked[base.id]=comes
    end
    if comes then
      local other=rows[base.id].clutch
      other.walk=woods.length{base.anchor,clutch.target.goal}/pace
      party[#party+1]={id=base.id,clutch=other}
    end
  end
  root.leader=nil
  return party
end

-- The clutches of the party that have none get the ticks they walk (clutch.walk). That takes as much Lua as
-- a clutch that leaves alone: in an update one of either. Whether all have them.
local function walks_known(s,party,tick,rules)
  for _,row in ipairs(party) do
    if not row.clutch.walk then
      if state().left~=tick then row.clutch.walk,state().left=walk_of(s,row.id,row.units,tick,rules),tick end
      return false
    end
  end
  return true
end

-- The clutch of the base, not ready yet, will strike with those that wait until the given tick.
local function comes_along(s,base_id,tick,till)
  return hatched(base_id,tick,till) and targets.known(s,base_id,tick)~=nil
end

-- The base knows a target: its ready clutch gets the tick it leaves (clutch.leaves), and with
-- it those of other bases that know one, at most rules.joint_strikes in all, those that have
-- waited longest (ties to the lowest base id). One that cannot go takes no place from them.
-- The one with the longest walk leaves now, and nobody waits for it longer than JOINT_TICKS after
-- it should be there (clutch.blow={id, ends, shared=true where all strike
-- one place by one plan, campaign.strike_plan}). While another base hatches a clutch that can come along
-- (comes_along) they wait for it. Together they are weighed as one wave: fewer than a quarter of the target size open no
-- joint strike, and the one that has waited longest leaves by itself.
local function strike_together(s,base_id,tick,rules,sorted)
  if not targets.known(s,base_id,tick) then return end
  local party,longest,slots={},0,0
  if rules.large_factory then
    -- One place for all of them. The bases too far away for it strike another, once the first of those has its look.
    party=gang(s,base_id,tick,rules,sorted)
    if not party then return end
  else
    local rows,ids=state().bases,{}
    local till=rows[base_id].clutch.ready+PARTNER_TICKS
    local waits=rules.joint_strikes>1 and tick<till
    for _,id in ipairs(ordered.keys(rows)) do
      local clutch=rows[id].clutch
      if waits and clutch and not clutch.ready and comes_along(s,id,tick,till) then return end
      if id~=base_id and clutch and clutch.ready and not clutch.leaves then ids[#ids+1]=id end
    end
    table.sort(ids,function(a,b)
      local x,y=rows[a].clutch.ready,rows[b].clutch.ready
      return x<y or (x==y and a<b)
    end)
    table.insert(ids,1,base_id)
    for _,id in ipairs(ids) do
      if #party==rules.joint_strikes then break end
      local list=brood.free(id,true,sorted)
      if #list>0 and targets.known(s,id,tick) then party[#party+1]={id=id,clutch=rows[id].clutch,units=list} end
    end
  end
  for _,row in ipairs(party) do
    if not budget.few(slots,rules,evolution()) then break end
    slots=slots+party_of(row.units or brood.free(row.id,true,sorted),rules).slots
  end
  if not party[2] or budget.few(slots,rules,evolution()) then
    party[1].clutch.leaves=tick
    return
  end
  if not walks_known(s,party,tick,rules) then return end
  local root=state()
  root.blows=(root.blows or 0)+1
  for _,row in ipairs(party) do longest=math.max(longest,row.clutch.walk) end
  for _,row in ipairs(party) do
    row.clutch.leaves=tick+math.min(JOINT_TICKS,math.floor(longest-row.clutch.walk))
    row.clutch.blow={id=root.blows,ends=tick+math.ceil(longest)+JOINT_TICKS,shared=rules.large_factory}
  end
  if rules.large_factory then strike_plan.open(root.blows,party[1].clutch.target,party[1].clutch.blow.ends,tick) end
  budget.blow(storage.fed_director,tick)
end

-- Whether a clutch of the joint strike has not left its nests yet.
function cycle.gathers_for(blow)
  for _,row in pairs(state().bases) do
    if row.clutch and row.clutch.blow and row.clutch.blow.id==blow then return true end
  end
  return false
end

-- The clutch was told lately to strike now, or as it hatched.
local function hastens(clutch,tick)
  return clutch.now~=nil and tick-math.max(clutch.now,clutch.ready or tick)<=STRIKE_TICKS
end

-- The tick at which the clutch leaves for a target that goes dark (clutch.dark, else false), worked out once, as it is
-- due within a minute: true while it waits for its turn to do that (walks_known).
local function dark_departure(s,base_id,clutch,tick,rules,units)
  if clutch.dark~=nil then return clutch.dark end
  local due=math.max(tick,clutch.ready+patience(state().bases[base_id],rules))
  local book,surface=bases.get(s,base_id).book,game.surfaces.nauvis
  if due>tick+night.strike_wait or not (night.knows_dark(book,surface,tick,rules) and targets.known(s,base_id,tick)) then return false end
  if state().left==tick then return true end
  local goal
  clutch.walk,goal=walk_of(s,base_id,units,tick,rules)
  state().left=tick
  clutch.dark=night.departure(book,surface,goal,clutch.walk,due,tick) or false
  return clutch.dark
end

-- Whether the ready clutch goes alone now. looks tells that it has waited for a native group
-- and that its base has its turn to look for a target.
local function departs(s,base_id,clutch,tick,rules,looks,sorted,units)
  if hastens(clutch,tick) and not (rules.early or rules.by_day) and targets.known(s,base_id,tick) then return true end
  if rules.defense_only then
    stay(clutch)
    return false
  end
  -- A joint strike that began in the dark goes on.
  if rules.by_day and not clutch.leaves then
    clutch.walk=nil
    return false
  end
  if tick-clutch.ready>=ALONE_AFTER then return true end
  if not clutch.leaves then
    local dark=dark_departure(s,base_id,clutch,tick,rules,units)
    if dark==true or dark and tick<dark then return false end
    if dark or looks then strike_together(s,base_id,tick,rules,sorted) end
  end
  return clutch.leaves~=nil and (tick>=clutch.leaves or clutch.blow~=nil and wave_services().stands(clutch.blow.id))
end

-- The ready clutch leaves its nests with the wave that waits at its base, for an open
-- hole in reach, when a wave on its way can take it, or alone when the budget does not
-- pause (departs). While an admin holds the Director only the first of these is left. Alone it
-- goes by the default order (waves start): a breach, a current card, else the pollution trail. A card is current for no longer than
-- ALONE_AFTER, so after that wait one seen before the clutch was ready never is (ruling R3). Without
-- a waiting wave its free units form a group where the first of them stands.
local function send(s,base_id,row,tick,rules,looks,sorted)
  local services,clutch=wave_services(),row.clutch
  local list=brood.free(base_id,true,sorted)
  if #list==0 then
    -- In a fight as its strike leaves: the others do not wait for it before the line.
    if clutch.blow and clutch.blow.shared and tick>=clutch.leaves then stay(clutch) end
    return
  end
  local waiting=services.waiting(base_id,party_of(list,rules))
  if waiting then
    row.clutch=nil
    return services.take(waiting,brood.take(base_id,true,sorted))
  end
  if rules.held then return stay(clutch) end
  local hole=breach.open_near(s,base_id,list[1].position,tick,rules)
  local host=not hole and services.host(base_id,clutch,list,tick)
  local lone=not (hole or host) and (clutch.goes or departs(s,base_id,clutch,tick,rules,looks,sorted,list))
  -- One that leaves alone works out its target and its way at once, up to 23 ms of Lua: one in an update, and none
  -- beside the way of a joint strike (walks_known). The others that may go now (clutch.goes) follow in the next ones,
  -- also when a pause has begun meanwhile, else the wave is lost.
  -- With a large factory the choice of the target has turns of its own before that, unless its strike has one.
  if lone and (state().left==tick or not work.claim(tick,true)
      or rules.large_factory and not (clutch.blow and clutch.blow.shared) and not has_weighed(s,base_id,clutch,list,tick,rules)) then
    clutch.goes=true
    return
  end
  if not (hole or host or lone) then return end
  row.clutch=nil
  brood.take(base_id,true,sorted)
  local first=list[1]
  local group=first.surface.create_unit_group{position=first.position,force=first.force}
  for _,unit in ipairs(list) do group.add_member(unit) end
  local wave=services.register(group,base_id,tick)
  funnel.count('clutch_waves',1)
  if host then
    wave.clutch,row.wave=clutch,wave.id
    return services.call(wave,host,tick)
  end
  local root=state()
  root.alone,root.left=root.alone+1,tick
  wave.alone,wave.weighed=true,clutch.view and clutch.view.weighed
  if clutch.blow then
    wave.blow=clutch.blow
    wave_log.event(wave,'blow',first.position,wave.blow.id,tick)
  end
  services.start(wave,tick,rules)
end

-- Whether the hit is a Director attack on a player's building, by a unit that the Director bought and that
-- goes with a wave, and whether it is an attack of a wave at all. One that just defends a nest attacks
-- none: else turrets set down at a nest would start the pause.
function cycle.strikes(unit,target)
  local wave=roster.of(unit)
  local raids=wave~=nil and wave.phase~='defending' and contacts.strikes(unit,target) and contacts.of_players(target.force)
  return raids and units.origin(unit)~=nil,raids
end

-- An admin told the base to strike, and its wave has not left yet.
local function commanded(s,base_id,row,tick,rules)
  local base=bases.get(s,base_id)
  return base and base.book.ordered and (hurries(row,tick,rules) or row.clutch and hastens(row.clutch,tick))
end

-- A base that knows no target hears of one from the nearest that does, in the reach of a messenger: ASKED of those that
-- hold a card are asked in an update, the next ones in the next (root.hears).
local function hear_word(s,base_id,tick,rules)
  local root,tellers=state(),{}
  for _,base in ipairs(bases.near(s,bases.get(s,base_id),rules.relay_radius or 0)) do
    if base.id~=base_id and next(base.book.cards)~=nil then tellers[#tellers+1]=base end
  end
  local from=root.hears or 0
  root.hears=from+ASKED<#tellers and from+ASKED or 0
  for i=from+1,math.min(from+ASKED,#tellers) do
    local card=targets.known(s,tellers[i].id,tick)
    if card and targets.takes(s,base_id,tellers[i].id,card,tick) then
      root.hears=0
      return
    end
  end
end

-- The fighters that came home are the clutch of their base, which costs nothing and waits for nobody. Fewer than leave
-- by themselves (wave_budget.few) stay for the clutch that the base owes.
local function enlist_returned(owing,tick,rules,sorted)
  local lists,rows=brood.returned(sorted),state().bases
  local function enough(list) return not budget.few(party_of(list,rules).slots,rules,evolution()) end
  for _,id in ipairs(owing) do
    -- Whether each of them is free is asked only where they would do.
    if lists[id] and enough(lists[id]) and enough(brood.free(id,true,sorted)) then
      local row=rows[id]
      brood.enlist(id,sorted)
      row.clutch={bought=tick,buyer=row.owed.buyer}
      row.owed,row.waits,row.strike=nil,nil,nil
    end
  end
end

-- With a large factory (rules.large_factory) the colonies earn more than the few bases can spend whose scouts came home.
-- So one base after another that knows a target tells the nearest one that knows none, in the reach of a messenger:
-- one in an update. The ids are those of the bases that hold a card.
local function spread_word(s,ids,tick,rules)
  local root=state()
  local share,teller,card
  share,root.word=work.share(ids,TRIED,root.word or 0)
  for _,id in ipairs(share) do
    card=targets.known(s,id,tick)
    if card then
      teller,root.word=id,id
      break
    end
  end
  if not teller then return end
  -- First those without any card. Of those whose cards may all be old ASKED are looked at, in turns.
  local left,others=ASKED,{}
  for _,base in ipairs(bases.near(s,bases.get(s,teller),rules.relay_radius or 0)) do
    if next(base.book.cards)~=nil then others[#others+1]=base.id
    elseif left>0 and not targets.refuses(s,base.id,card,tick) then
      if targets.takes(s,base.id,teller,card,tick) then return end
      left=left-1
    end
  end
  table.sort(others)
  share,root.doubt=work.share(others,ASKED,root.doubt or 0)
  for _,id in ipairs(share) do
    if not targets.known(s,id,tick) and targets.takes(s,id,teller,card,tick) then return end
  end
end

-- Whether the bank holds what the least clutch of a base that strikes now costs, and the stock has room for a good part of one.
local function pays(rules)
  local least=least_slots(rules,target_slots(rules))
  return storage.fed_director~=nil and storage.fed_director.credits>=least and brood.vacant(rules)>=least/4
end

-- Who may buy now with a large factory, or nil: of the bases that owe a clutch and hold a card the one that waits for
-- the bank already, then the one whose last look is the oldest (ties to the lowest id). One begins a quarter, and those
-- around it that a messenger of its reaches come first after it, until as many as strike together have bought: their
-- clutches hatch at the same time, near enough to each other for one strike. Where a base buys without a target too
-- (rules.aimed) those that know none come after all others.
local function next_buyer(s,owing,tick,rules)
  local root=state()
  local rows=root.bases
  local function first(ids,blind)
    local list={}
    for _,id in ipairs(ids) do
      local base=bases.get(s,id)
      if base and (blind or next(base.book.cards)) then list[#list+1]=id end
    end
    table.sort(list,function(a,b)
      local x,y=rows[a],rows[b]
      if (x.waits~=nil)~=(y.waits~=nil) then return x.waits~=nil end
      if (x.looked or 0)~=(y.looked or 0) then return (x.looked or 0)<(y.looked or 0) end
      return a<b
    end)
    if blind then return list[1] end
    -- Many hold nothing but old cards. A few of them are asked in an update, and have had their look.
    for i=1,math.min(TRIED,#list) do
      if targets.known(s,list[i],tick) then return list[i] end
      rows[list[i]].looked=tick
    end
  end
  local function looked(id)
    if id then rows[id].looked=tick end
    return id
  end
  -- Those told to strike now have one look each before all others, and only they buy in a pause (proceed).
  local told={}
  for _,id in ipairs(owing) do
    local row=rows[id]
    if hurries(row,tick,rules) and (row.looked or -1)<row.strike then told[#told+1]=id end
  end
  local buyer=first(told)
  if buyer or rules.defense_only then return looked(buyer) end
  local quarter=root.quarter
  local centre=quarter and root.bought<quarter.till and tick-quarter.tick<QUARTER_TICKS and bases.get(s,quarter.id)
  if centre then
    local owes,around={},{}
    for _,id in ipairs(owing) do owes[id]=true end
    for _,base in ipairs(bases.near(s,centre,rules.relay_radius or 0)) do
      if owes[base.id] then around[#around+1]=base.id end
    end
    buyer=first(around)
  end
  if not buyer then
    buyer=first(owing)
    if buyer then root.quarter={id=buyer,till=root.bought+rules.joint_strikes,tick=tick} end
  end
  return looked(buyer or not rules.aimed and first(owing,true) or nil)
end

-- Every 60 ticks, after the brood hatched: a base that owes a clutch buys it when it
-- can, a ready clutch leaves with a wave, for a hole or alone, and a base without a cycle
-- may start its own, which ends when the rules change. A base that left the registry ends
-- its cycle; its stocked units stay at their nests.
function cycle.update(s,tick,rules)
  local root=rules.own_cycle and state() or storage.fed_cycle
  if not root then return end
  local ids,owing,looking,idle=ordered.keys(root.bases),{},{},{}
  for _,id in ipairs(ids) do
    local row=root.bases[id]
    if row.own and not (row.closed or rules.own_cycle or commanded(s,id,row,tick,rules)) then close_cycle(row) end
    if row.owed and not cycle.called(id) then owing[#owing+1]=id end
    if row.clutch and row.clutch.ready and tick-row.clutch.ready>=patience(row,rules) then looking[#looking+1]=id end
  end
  local due,looks,share={},{},{}
  root.buyer=nil
  if not rules.large_factory then
    share,root.turn=work.share(owing,ORDERS,root.turn or 0)
    for _,id in ipairs(share) do due[id]=true end
  elseif pays(rules) and work.claim(tick,true) then
    -- With hundreds of bases in the line the one that may buy is looked at, and none while the bank could not pay it.
    root.buyer=next_buyer(s,owing,tick,rules)
    if root.buyer then due[root.buyer]=true end
  end
  if not rules.large_factory then
    share,root.look=work.share(looking,ORDERS,root.look or 0)
    for _,id in ipairs(share) do looks[id]=true end
  end
  if rules.own_cycle and not rules.defense_only and storage.fed_director then
    local informed={}
    for _,id in ipairs(ordered.keys(s.bases or {})) do
      local knows=next(s.bases[id].book.cards)~=nil
      if knows then informed[#informed+1]=id end
      -- Of hundreds of bases only those that hold a card take turns.
      if (knows or not rules.large_factory) and (not root.bases[id] or root.bases[id].closed) then idle[#idle+1]=id end
    end
    if rules.large_factory then spread_word(s,informed,tick,rules) end
    share,root.idle=work.share(idle,ORDERS,root.idle or 0)
    for _,id in ipairs(share) do open_cycle(s,id,tick) end
  end
  local sorted={free=rules.large_factory and {} or nil}
  if rules.large_factory and math.floor(tick/60)%RETURNED_TURNS==0 then enlist_returned(owing,tick,rules,sorted) end
  for _,id in ipairs(ids) do
    local row=root.bases[id]
    if not bases.get(s,id) then root.bases[id]=nil
    elseif row.owed then
      if due[id] then proceed(s,id,row,row.owed,tick,rules,sorted) end
    elseif not rules.large_factory and ready(row,id,tick,sorted) then send(s,id,row,tick,rules,looks[id],sorted) end
  end
end

-- With a large factory the clutches leave in a slot of their own: what a base buys and the way of a wave each take
-- milliseconds. Of the clutches so many are looked at, in turns, beside those whose tick to leave has come.
function cycle.send_off(s,tick,rules)
  local root=storage.fed_cycle
  if not (root and rules.large_factory) then return end
  local clutches,looking,leaving,visits,looks,stood={},{},{},{},{},{}
  -- Whether a wave of the joint strike stands at its staging point: a clutch that is left leaves at once then (departs).
  local function stands(blow)
    if stood[blow.id]==nil then stood[blow.id]=wave_services().stands(blow.id) end
    return stood[blow.id]
  end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    local clutch=row.clutch
    if clutch and not row.owed and bases.get(s,id) then
      local now=clutch.goes or clutch.ready and hastens(clutch,tick)
      if now or clutch.leaves then
        if now or tick>=clutch.leaves or clutch.blow and stands(clutch.blow) then leaving[#leaving+1]=id end
      else
        clutches[#clutches+1]=id
        if clutch.ready and tick-clutch.ready>=patience(row,rules) then looking[#looking+1]=id end
      end
    end
  end
  local share
  share,root.visit=work.share(clutches,CLUTCHES,root.visit or 0)
  for _,id in ipairs(share) do visits[id]=true end
  share,root.look=work.share(looking,1,root.look or 0)
  -- A leader that gathers its party goes on with it, for as long as each of its looks says so again (gang).
  local leader,leads=root.leader,false
  root.leader=nil
  for _,id in ipairs(looking) do leads=leads or id==leader end
  if leads then looks[leader]=true elseif share[1] then looks[share[1]]=true end
  local sorted,asked={free={}},false
  -- One of those whose tick to leave has come sets out, in turns, before anybody chooses a target: that takes the turn of
  -- the tick as well. The others are not looked at before.
  share,root.leaver=work.share(leaving,1,root.leaver or 0)
  if share[1] then
    table.insert(clutches,1,share[1])
    visits[share[1]]=true
  end
  for _,id in ipairs(clutches) do
    local row=root.bases[id]
    local clutch=row.clutch
    -- One base in an update asks: it looks at the books of all those around it.
    if visits[id] and not asked and clutch.ready and not targets.known(s,id,tick) then
      asked=true
      hear_word(s,id,tick,rules)
    end
    if (visits[id] or looks[id]) and ready(row,id,tick,sorted) then send(s,id,row,tick,rules,looks[id],sorted) end
  end
  -- The base that has just worked out its target leaves in its next turn, and has it at once: after a round of many
  -- others the choice would be too old, would be made again, and nobody would ever leave.
  local leaver=share[1]
  local clutch=leaver and root.bases[leaver].clutch
  if clutch and clutch.view and clutch.view.weighed and clutch.view.weighed.tick==tick then root.leaver=leaver-1 end
end

-- A wave the operation model turned to another target (wave_decisions)
-- turns there ('turned'). R90: a wave aims at its sector, not at one card.
-- While its base's book holds its card the wave keeps it ('kept', with the
-- book's current copy); when the card left the book (the target was found
-- missing) the wave turns to the freshest current card of the same sector that
-- is no lured one, else to its base's first candidate for the wave's slots,
-- which may be an outpost ('turned'). Nil when neither exists. Only targets
-- taken from the book are checked: a card the wave found on its own trail is
-- its own witness.
function cycle.retarget(s,wave,tick)
  local turn=decisions.turn(wave)
  if turn then
    wave.target=turn
    return 'turned'
  end
  local target=wave.target
  local base=target and target.kind=='sector' and bases.get(s,wave.base)
  if not base then return 'kept' end
  local fresh
  local lured=targets.lured(base.book,tick)
  for _,card in ipairs(base.book.cards or {}) do
    if card.id==target.card.id then
      target.card=card
      return 'kept'
    end
    if not lured[card.id] and contacts.sector(card.position)==target.sector and card.seen<=tick and tick-card.seen<=targets.card_ticks
        and (not fresh or card.seen>fresh.seen or (card.seen==fresh.seen and card.id<fresh.id)) then
      fresh=card
    end
  end
  if fresh then
    wave.target={kind='sector',card=fresh,sector=target.sector,goal=point(fresh.position)}
    decisions.again(wave,tick)
  else
    decisions.leave(wave)
    wave.target=targets.weigh(s,wave,tick)[1]
    if not wave.target then return end
  end
  return 'turned'
end

-- A wave's outcome ('destroyed', 'done' or 'dissolved') is counted.
-- One that was never sent has ordered no clutch for the next cycle.
function cycle.on_outcome(wave,outcome,tick)
  wave_log.ended(wave,outcome,tick)
  local outcomes=state().outcomes
  outcomes[outcome]=(outcomes[outcome] or 0)+1
  if not wave.sent then owe(wave.base,wave.slots,tick) end
end

-- Saves from before the wave Director have no cycle yet: every in-flight 0.20
-- assault ends with reason migrated and the card windows they held open close.
-- An assault booked no credit of its own, so nothing is refunded or left
-- booked. The fighters a base inherits and its queued eggs are its first
-- clutch, which no wave bought: it joins the base's next wave.
function cycle.migrate()
  if storage.fed_cycle then return end
  local root,s=state(),storage.fed_combat
  for _ in pairs(storage.fed_assaults and storage.fed_assaults.bases or {}) do
    root.ended.migrated=(root.ended.migrated or 0)+1
  end
  storage.fed_assaults=nil
  for _,book in ipairs(bases.books(s)) do
    for _,card in ipairs(book.cards or {}) do card.assault_until=nil end
  end
  for _,id in ipairs(brood.inherit(game.tick)) do
    root.bases[id]={clutch={bought=game.tick}}
  end
end

function cycle.status()
  local root=storage.fed_cycle
  local status={hatching=0,waiting=0,bought=0,alone=0,ended={},outcomes={}}
  if not root then return status end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    if row.clutch and not row.clutch.ready then status.hatching=status.hatching+1
    elseif row.clutch or cycle.called(id) then status.waiting=status.waiting+1 end
  end
  status.bought,status.alone=root.bought,root.alone
  for reason,n in pairs(root.ended) do status.ended[reason]=n end
  for outcome,n in pairs(root.outcomes) do status.outcomes[outcome]=n end
  return status
end

return cycle
