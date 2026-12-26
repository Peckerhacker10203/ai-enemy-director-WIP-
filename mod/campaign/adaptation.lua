-- The enemy adapts to the damage that kills it: the animals of a wave resist a set of damage types in steps, each
-- type alone, two together, or all of them (campaign.resistance). This module says which set and step a wave gets,
-- and marks its animals: every one resists the same. Map setting fed-adaptation.
--
-- * Learning: what a type of damage killed goes into the lessons of the base (death_memory), in
--   beaten waves, as survivors tell it. Of a wave nobody came back from, the base knows how many it
--   lost and shares them out by the fire of the turrets it knows on its way there (suspects). The
--   last waves count, whatever their size and however long ago. Those of the bases that a messenger
--   reaches count as well. One base after another hears them (hear), as that takes time.
-- * Step: by beaten waves (STEPS). Each further step takes fewer of them than the one before, so that
--   a defence fails faster and faster. The highest step of Nightmare takes seven, half of it three, whatever
--   killed them. Every difficulty has every step, as the player may set any as its highest.
-- * Kinds of defence: the types that kill at the target. One counts from COUNTS of the dead on and until it
--   falls below LEAVES, so that none comes and goes with every wave. Until enough died there the lessons
--   fill in for it. How large its share is matters for nothing else.
-- * Climb: the base climbs against each kind on its own, one step at a time (CLIMB), from 25 percent when the
--   kind first counts. So a weapon that is new works in full until it counts, and who sees them resist
--   can still build something else. A base forgets a kind that killed none of its last waves.
-- * Answer: a wave resists all kinds that count, at the lowest of their steps and at most at the highest
--   step for their number, which a player can set (map_rules.resistances): guns alone are answered to
--   the full, a mixed line holds. A kind joins the others at the step JOINS, or at that highest step where
--   it is lower. Until then the wave goes as if it were not there, or two lasers would undo what was
--   learned against guns.
-- * Three kinds and more: all damage is resisted, at the step that three of the kinds have reached, so a fourth
--   one does not pull it down. It is resisted from the start, though the base never met it.
-- * Who is alive is never weakened: an animal that by what it resists already stops as much of the damage
--   there keeps it, also when the player sets a lower step.
-- * Fairness: more than FAIR percent only while every hostile force can build a turret that deals
--   another type (brood_technology). Small animals have no higher step at all (resistance).
-- * Who: all of a wave. A bought clutch hatches so already, the rest is marked as the wave sets out. In each tick
--   one wave is planned.
--
-- storage.fed_adaptation = {leaving={{tick=, wave=, sector=}}, asked={the ids of bases that want to hear their
-- neighbours}, exchanged={[set]={[step]=n}}, hatched={[set]={[step]=n}}}: how many animals of waves that set out,
-- and of clutches, came to resist a set, by its name as "physical", "laser+physical" or "all". The marks are beside
-- them (resistance).
-- base.heard = {tick=, lessons={[type]=waves}}: what its neighbours told it last.
-- book.climbed = {[type]={step=percent, tick=}}: the step the base has reached, and since when it climbs on.
-- counted = {[type]=true}: the kinds that count, in the row of book.deaths of a sector, and in the book for all
-- places where nobody died yet.
local map_rules=require('campaign.map_rules')
local budget=require('campaign.wave_budget')
local technology=require('campaign.brood_technology')
local deaths=require('campaign.death_memory')
local turret_cover=require('field.turret_cover')
local turret_fire=require('campaign.turret_fire')
local resistance=require('campaign.resistance')
local roster=require('campaign.wave_roster')
local wave_log=require('campaign.wave_log')
local priorities=require('compat.turret_priorities')
local bases=require('field.bases')
local ordered=require('field.ordered')
local adaptation={}

-- Percent, and the beaten waves from which on it is reached.
local PERCENT={25,50,70,75,80,90}
local HEAVY={1.6,3,4.2,5.1,5.9,6.5}
local STEPS={easy={5.5,6.4,7,7.4,7.7,7.9},medium={2.8,5.5,6.5,7.1,7.5,7.8},hard=HEAVY,nightmare=HEAVY}
-- The ticks a base stays on the step before it climbs to that of the percent: ever fewer. On Nightmare
-- about a third of them.
local CLIMB={[25]=0,[50]=14400,[70]=10800,[75]=5400,[80]=4800,[90]=4200}
local HASTE={nightmare=.35}
adaptation.climb=CLIMB
local COUNTS,LEAVES,JOINS,FAIR=0.15,0.10,50,50
-- The lessons weigh as much in the mix at a target as the deaths of this part of a wave.
local PRIOR=0.25
-- The turrets so near to its target count for the end of a wave.
local SUSPECT_TILES=96
-- One base hears its neighbours every so many ticks, and again after so long. A wave that leaves waits
-- so long for the first time its base hears them.
local HEAR_EVERY,HEARD_TICKS,HEAR_WAIT=6,1800,120

local state=resistance.state

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- The standing turrets of the book whose ground the way to the place enters. Where it knows none there, or
-- no way, those around the place.
local function in_the_way(book,path,place)
  local standing,near={},{}
  for _,d in ipairs(book.defenses) do
    if bases.standing(d) then standing[#standing+1]=d end
  end
  local met=path and turret_cover.near_walk(standing,path,0) or {}
  if met[1] then return met end
  for _,d in ipairs(standing) do
    if distance(d.position,place)<=SUSPECT_TILES^2 then near[#near+1]=d end
  end
  return near
end

-- The shares of the damage types that the turrets fire which the base knows on the way to the place, or none
-- where it knows no turret.
function adaptation.suspects(book,path,place,tick)
  local shots,sums,total={},{},0
  for _,d in ipairs(place and in_the_way(book,path,place) or {}) do
    local proto=prototypes.entity[d.name]
    if proto then
      local shot=shots[d.name] or turret_fire.of(book,d.name,proto,tick)
      shots[d.name]=shot
      for _,hit in ipairs(shot.raw>0 and shot.hits or {}) do
        local dealt=shot.per_second*hit.amount/shot.raw
        sums[hit.type],total=(sums[hit.type] or 0)+dealt,total+dealt
      end
    end
  end
  for kind,dealt in pairs(sums) do sums[kind]=total>0 and dealt/total or nil end
  return sums
end

local function add(sums,more)
  for kind,waves in pairs(more) do sums[kind]=(sums[kind] or 0)+waves end
end

-- The base will need the lessons of those that a messenger of it reaches: it hears them soon, unless it
-- did a short while ago. Asked when it buys a clutch, when a wave gathers and when one leaves.
function adaptation.ask(base,tick)
  local options=map_rules.get()
  if not (base and options and options.adaptation and budget.rules(options).relay_radius) then return end
  if base.heard and tick-base.heard.tick<HEARD_TICKS then return end
  local asked=state().asked
  for _,id in ipairs(asked) do
    if id==base.id then return end
  end
  asked[#asked+1]=base.id
end

-- The next base that asked hears its neighbours. On a large map finding them takes some milliseconds.
local function hear(asked,radius,tick)
  if tick%HEAR_EVERY~=0 or not asked[1] then return end
  local s=storage.fed_combat
  local base=bases.get(s,table.remove(asked,1))
  if not (base and radius) then return end
  local sums={}
  for _,link in ipairs(bases.links(s,base,radius,tick)) do add(sums,deaths.lessons(bases.get(s,link.base).book)) end
  base.heard={tick=tick,lessons=sums}
end

-- How many beaten waves of the base, and of those it heard, each type killed.
local function lessons(base,rules)
  local sums=deaths.lessons(base.book)
  if rules.relay_radius and base.heard then add(sums,base.heard.lessons) end
  return sums
end

local function sum(list)
  local total=0
  for _,kind in ipairs(ordered.keys(list)) do total=total+list[kind] end
  return total
end

-- The highest step of the beaten waves; 0 below the first.
local function step_of(steps,waves)
  local percent=0
  for i,from in ipairs(steps) do
    if waves>=from then percent=PERCENT[i] end
  end
  return percent
end

-- The step the base has reached against the type, on its way to the given one. It climbs one at a time, however
-- long nobody asked.
local function climb(book,kind,step,rules,tick)
  local at=book.climbed[kind] or {step=0,tick=tick}
  if step<at.step then at={step=step} end
  for _,percent in ipairs(PERCENT) do
    if percent>at.step and percent<=step then
      if tick-at.tick<math.floor(CLIMB[percent]*(HASTE[rules.difficulty] or 1)+.5) then break end
      at={step=percent,tick=tick}
    end
  end
  -- Its time runs only while there is a higher step to climb to.
  if at.step==step then at.tick=tick end
  book.climbed[kind]=at
  return at.step
end

-- The defence at the target's sector, or that of all the base fought without one:
-- {kind=, share= of the damage there, step=the percent the base has reached against it} for each kind that
-- counts, the highest step first, then the largest share. Nil while it learned nothing.
local function defence(s,base,sector,rules,tick)
  local book=base.book
  local learned=lessons(base,rules)
  local known=sum(learned)
  book.climbed=book.climbed or {}
  for _,kind in ipairs(ordered.keys(book.climbed)) do
    if not learned[kind] then book.climbed[kind]=nil end
  end
  if known<=0 then return end
  local wave=budget.target_slots(rules,game.forces.enemy.get_evolution_factor(game.surfaces.nauvis))
  local here=sector and deaths.by_type(s,base.id,sector,tick) or {}
  local prior=PRIOR*wave/known
  local dead=sum(here)+PRIOR*wave
  local reach=step_of(STEPS[rules.difficulty],known)
  local place=book.deaths and book.deaths[sector] or book
  local before,found=place.counted or {},{}
  place.counted={}
  for _,kind in ipairs(ordered.keys(learned)) do
    local share=((here[kind] or 0)+prior*learned[kind])/dead
    if share>=(before[kind] and LEAVES or COUNTS) then
      place.counted[kind]=true
      local most=reach>FAIR and not technology.has_answer(kind) and FAIR or reach
      found[#found+1]={kind=kind,share=share,step=climb(book,kind,most,rules,tick)}
    end
  end
  table.sort(found,function(a,b)
    if a.step~=b.step then return a.step>b.step end
    if a.share~=b.share then return a.share>b.share end
    return a.kind<b.kind
  end)
  return found
end

-- The highest percent a player lets so many kinds have.
local function cap(highest,kinds) return highest[math.min(3,math.max(1,kinds))] end

-- The percent of the step under the highest one a player lets it have. The top step goes as far as he lets it.
local function capped(step,most) return step==PERCENT[#PERCENT] and most or math.min(step,most) end

-- Those of the kinds that the wave answers: the ones that joined, or all while none has.
local function joined(kinds,highest)
  local list={}
  for _,row in ipairs(kinds) do
    if row.step>=math.min(JOINS,cap(highest,#list+1)) then list[#list+1]=row end
  end
  return list[1] and list or kinds
end

-- How much of the damage there the set stops at the step: the shares of its kinds times the percent.
local function stopped(set,step,kinds)
  local sum=0
  for _,row in ipairs(kinds) do
    if resistance.holds(set,row.kind) then sum=sum+row.share*step end
  end
  return sum
end

-- What every animal resists in a wave of the base for the sector, or for no place it knows:
-- {against=the set of damage types, step=percent, kinds=the defence there}. Step 0 is plain animals. Nil
-- where the base has nothing to say.
function adaptation.plan(s,base,sector,tick)
  local options=map_rules.get()
  if not (base and options and options.adaptation) then return end
  local rules=budget.rules(options)
  local highest=options.resistances[rules.difficulty]
  local kinds=defence(s,base,sector,rules,tick)
  if not kinds then return end
  local answered,held=joined(kinds,highest),{}
  for _,row in ipairs(answered) do
    if resistance.holds('all',row.kind) then held[#held+1]=row end
  end
  -- What no turret and no ammunition deals counts as a kind, but nobody resists it.
  local step=held[1] and capped(held[math.min(3,#held)].step,cap(highest,#answered)) or 0
  if step==0 then return {step=0,kinds=kinds} end
  local set=held[3] and 'all' or resistance.set_of{held[1].kind,held[2] and held[2].kind}
  return {against=set,step=step,kinds=kinds}
end

-- The animal resists what the answer says, unless it stops as much of the damage there already. count is the part of
-- the state that counts it. Returns whether it changed.
local function answers(unit,answer,count)
  if answer.step==0 then return false end
  local name,set=unit.name,answer.against
  local step,mark=resistance.step(name,answer.step),resistance.of(unit)
  local before=mark and stopped(mark.against,mark.step,answer.kinds) or 0
  if stopped(set,step,answer.kinds)<=before or not resistance.helps(name,set,step) then return false end
  resistance.mark(unit,set,step)
  local steps=count[set] or {}
  count[set]=steps
  steps[step]=(steps[step] or 0)+1
  return true
end

-- An animal hatched from the clutch of a base with the answer.
function adaptation.hatched(unit,answer) answers(unit,answer,state().hatched) end

-- The wave sets out for the sector, or for no place it knows, and is planned in one of the next ticks.
function adaptation.leaves(wave,sector,tick)
  local options=map_rules.get()
  if not (options and options.adaptation) then return end
  adaptation.ask(bases.get(storage.fed_combat,wave.base),tick)
  table.insert(state().leaving,{tick=tick,wave=wave,sector=sector})
end

-- Plans the first wave that left and need not wait for what its base hears, and marks its animals. One the base has
-- no lesson for goes as it is.
local function plan_next(q,radius,tick)
  local s=storage.fed_combat
  for i,row in ipairs(q.leaving) do
    local wave,base=row.wave,bases.get(s,row.wave.base)
    if not (base and radius) or base.heard or tick-row.tick>=HEAR_WAIT then
      table.remove(q.leaving,i)
      local answer=wave.group.valid and adaptation.plan(s,base,row.sector,tick)
      if not answer then return end
      local changed=false
      for _,unit in ipairs(roster.units(wave)) do changed=answers(unit,answer,q.exchanged) or changed end
      if changed then wave_log.adapted(wave) end
      return
    end
  end
end

-- No wave waits for its plan any more, and no base for its neighbours.
function adaptation.stop()
  local q=storage.fed_adaptation
  if q then q.leaving,q.asked={},{} end
end

-- Up to 0.41 an adapted animal was a kind of its own. The migration of the names made it the plain one, so the waves
-- that are out are planned anew, and the lists of the turrets that named several kinds of an animal hold it once.
local function take_over(s,tick)
  s.queue=nil
  s.leaving,s.asked,s.marks,s.numbers,s.swept={},{},{},{},0
  local waves=storage.fed_waves and storage.fed_waves.records
  for _,id in ipairs(ordered.keys(waves)) do
    local wave=waves[id]
    local target=wave.aim or wave.target
    if wave.phase~='adopted' then adaptation.leaves(wave,target and target.sector,tick) end
  end
  priorities.tidy()
end

-- A mod may have gone, and its type of damage with it: the engine knows neither. existing: whether the Director played
-- on this map before. An older version may have done so without any state here, before its first wave left.
function adaptation.migrate(existing)
  local s=storage.fed_adaptation
  if existing and not (s and s.marks) then take_over(state(),game.tick) end
  resistance.migrate()
  local known=storage.fed_combat and storage.fed_combat.bases
  for _,id in ipairs(ordered.keys(known)) do
    local base=known[id]
    base.heard=nil
    deaths.drop_unknown_types(base.book)
  end
end

-- Every tick: one base hears its neighbours, and one wave that left is planned. With the setting off nobody is any more.
function adaptation.work(tick)
  local q=storage.fed_adaptation
  if not q then return end
  resistance.sweep()
  if not (q.leaving[1] or q.asked[1]) then return end
  local options=map_rules.get()
  if not (options and options.adaptation) then return adaptation.stop() end
  local radius=budget.rules(options).relay_radius
  hear(q.asked,radius,tick)
  plan_next(q,radius,tick)
end

-- How many animals came to resist each set of types at each step as their wave set out and as they hatched, and how
-- many wait for the plan of their wave.
function adaptation.status()
  local s=state()
  local waiting=0
  for _,row in ipairs(s.leaving) do waiting=waiting+table_size(row.wave.members) end
  return {exchanged=s.exchanged,hatched=s.hatched,waiting=waiting}
end

return adaptation
