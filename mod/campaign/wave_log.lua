-- What the support report shows of the Director's waves and trail trips: for each of the 16
-- newest waves that were sent, the target it took and the candidates beside it, the corridors
-- it weighed and the plan it took (approach, staging point, way, suppression set), the events
-- of its way and how it ended; for each of the 16 newest trail trips, where it went and why
-- it turned. Everything is plain data in storage (storage.fed_wave_log, storage.fed_trail_log,
-- the oldest row first): coordinates are rounded to tiles, every list of a row is bounded, and
-- no entity, group or player name is kept. A wave's row is filed by its group's unique_id; the
-- second half of a split wave has no row of its own, and the row ends once both halves have.
--
-- The log only reads what the wave layer decided; nothing of it decides anything. A corridor
-- kind or a route field that another module adds shows as it is.
local resistance=require('campaign.resistance')
local log={waves=16,trails=16,candidates=3,corridors=7,way=8,names=8,events=8}

local WAVES,TRAILS,CANDIDATES,CORRIDORS,WAY,NAMES,EVENTS=log.waves,log.trails,log.candidates,log.corridors,log.way,log.names,log.events
-- The route fields a corridor may carry (field.route), copied when they hold a number, a
-- flag or a place.
local ROUTE={'cells','expanded','length','straight','entered'}
-- The events a row keeps as a mark of its own.
local MARKS={called='called',inside='broke_in'}

local function tile(p)
  if not (p and p.x and p.y) then return end
  return {x=math.floor(p.x+.5),y=math.floor(p.y+.5)}
end

-- A number to the whole, or to a tenth with tenths; nothing for what is no number.
local function whole(v)
  if type(v)=='number' and v==v and v~=math.huge and v~=-math.huge then return math.floor(v+.5) end
end
local function tenth(v)
  if type(v)=='number' and v==v and v~=math.huge and v~=-math.huge then return math.floor(v*10+.5)/10 end
end

local function ring(key)
  local rows=storage[key]
  if not rows then
    rows={}
    storage[key]=rows
  end
  return rows
end

local function push(rows,row,limit)
  rows[#rows+1]=row
  while #rows>limit do table.remove(rows,1) end
end

-- The row of the wave, newest first.
local function find(id)
  local rows=storage.fed_wave_log or {}
  for i=#rows,1,-1 do
    if rows[i].id==id then return rows[i] end
  end
end

-- The names with their counts, the most frequent first (then by name), at most NAMES of
-- them: the same names on every peer whatever the order the table was filled in.
local function counted(names)
  local list={}
  for name,count in pairs(names) do list[#list+1]={name=name,count=count} end
  table.sort(list,function(a,b)
    if a.count~=b.count then return a.count>b.count end
    return a.name<b.name
  end)
  local result={}
  for i=1,math.min(NAMES,#list) do result[list[i].name]=list[i].count end
  return next(result) and result or nil
end

-- The units of the wave by name, as many names as a row holds, and how many units there are.
local function units_of(wave)
  local names,count={},0
  for _,unit in pairs(wave.members) do
    if unit.valid then
      local name=unit.name
      names[name],count=(names[name] or 0)+1,count+1
    end
  end
  return counted(names),count
end

-- The adapted units of the wave by what they resist, as "physical 90", "laser+physical 80" or "all 75".
local function adapted_of(wave)
  local list
  for _,unit in pairs(wave.members) do
    local mark=unit.valid and resistance.of(unit)
    if mark then
      local key=mark.against..' '..mark.step
      list=list or {}
      list[key]=(list[key] or 0)+1
    end
  end
  return list
end

-- The units of a row of 0.34 and older are counted from its names.
local function sent_animals(row)
  if row.animals then return row.animals end
  local count=0
  for _,n in pairs(row.units or {}) do count=count+n end
  return count
end

local function target_row(target)
  if not target then return end
  local card=target.card
  return {kind=target.kind,sector=target.sector,goal=tile(target.goal),card_kind=card and card.kind,card_name=card and card.name,
    purpose_rank=card and card.purpose_rank,score=tenth(target.score),seen_turrets=target.seen_turrets,
    loss=tenth(target.loss),last=target.last}
end

-- The base's candidates for the wave, the one it took marked.
local function candidate_rows(candidates,target)
  local rows={}
  for i=1,math.min(CANDIDATES,#candidates) do
    local c=candidates[i]
    rows[i]={sector=c.sector,score=tenth(c.score),seen_turrets=c.seen_turrets,loss=tenth(c.loss),last=c.last,
      chosen=target~=nil and c.sector==target.sector or nil}
  end
  return rows[1] and rows or nil
end

local function corridor_rows(corridors)
  local rows={}
  for i=1,math.min(CORRIDORS,#corridors) do
    local c=corridors[i]
    local estimate=c.estimate or {}
    rows[i]={kind=c.kind,exposure=whole(c.exposure),set=c.set and #c.set,cost=whole(c.cost),killable=estimate.killable,
      band=estimate.band}
  end
  return rows[1] and rows or nil
end

-- The way as its points: a long one keeps its first points and its goal.
local function way_rows(path)
  local rows={}
  local count=#path
  for i=1,math.min(WAY,count) do rows[i]=tile(path[i]) end
  if count>WAY then rows[WAY]=tile(path[count]) end
  return rows
end

local function plan_row(wave,option)
  local c=option.corridor or {}
  local names={}
  for _,turret in ipairs(c.set or {}) do names[turret.name]=(names[turret.name] or 0)+1 end
  return {option=option.kind,corridor=c.kind,staging=tile(wave.staging or c.staging),restaged=wave.restaged,
    way=c.path and way_rows(c.path),set=counted(names)}
end

local function route_row(route)
  if type(route)~='table' then return end
  local row
  for _,field in ipairs(ROUTE) do
    local v=route[field]
    if type(v)=='table' then v=tile(v)
    elseif type(v)=='number' then v=whole(v) end
    if v~=nil then
      row=row or {}
      row[field]=v
    end
  end
  return row
end

-- A wave that leaves its base: its target (none for a wave a breach called before it chose
-- one), the candidates its base held, the corridors it weighed (the cache of the plan, in the
-- order of the plan), the plan option it took ({kind=, corridor=}, none for a breach or a
-- trail) and its staging point, with the times it moved to another. A wave is logged once,
-- and what it kept for its row (wave.early, wave.weighed) goes.
function log.sent(wave,target,candidates,corridors,option,tick)
  local corridor=option and option.corridor
  local names,animals=units_of(wave)
  local row=find(wave.id)
  if row then
    -- It gathered again and leaves once more: those that joined it go as well.
    row.animals=math.max(row.animals or 0,animals)
    return
  end
  push(ring('fed_wave_log'),{id=wave.id,base=wave.base,tick=tick,slots=wave.slots,animals=animals,units=names,adapted=adapted_of(wave),
    target=target_row(target),candidates=candidate_rows(candidates or {},target),corridors=corridor_rows(corridors or {}),
    plan=option and (option.kind or corridor) and plan_row(wave,option) or nil,route=route_row(corridor and corridor.route),
    events=wave.early},WAVES)
  wave.early,wave.weighed=nil,nil
end

-- The animals of the wave resist something else now. A wave that has not been sent counts as it goes.
function log.adapted(wave)
  local row=find(wave.id)
  if row then row.adapted=adapted_of(wave) end
end

-- The row an attack is filed under: the second half of a split wave counts for the first.
local function attack_of(wave) return wave.half_of and find(wave.half_of) and wave.half_of or wave.id end

-- The rows of the waves that joined the attack.
local function joined(id)
  local rows={}
  for _,row in ipairs(storage.fed_wave_log or {}) do
    if row.outcome and row.outcome.into==id then rows[#rows+1]=row end
  end
  return rows
end

-- A turn of the wave's way: what it was and where, with a number the caller wants shown. A
-- wave that has not been sent has no row yet: it carries its events (wave.early) until then.
-- That a wave was called to a breach or came inside stays in its row (called, broke_in) when
-- the event leaves the list. The second half of a split wave breaks in for the whole wave, and
-- a wave for those that joined it.
function log.event(wave,what,at,n,tick)
  local row=find(wave.id)
  if row and MARKS[what] then row[MARKS[what]]=true end
  if what=='inside' then
    local id=attack_of(wave)
    local whole_wave=find(id)
    if whole_wave then whole_wave.broke_in=true end
    for _,other in ipairs(joined(id)) do other.broke_in=true end
  end
  local event={tick=tick,what=what,at=tile(at),n=whole(n)}
  if row then
    row.events=row.events or {}
    push(row.events,event,EVENTS)
  elseif not wave.sent then
    wave.early=wave.early or {}
    push(wave.early,event,EVENTS)
  end
end

-- Where the wave is, else where its last order sent it.
local function whereabouts(wave)
  local group=wave.group
  return group and group.valid and group.position or wave.command_point
end

-- The ends of the two halves of a split wave, the better one last.
local RANKS={destroyed=1,dissolved=2,done=3,joined=4}
local function better(a,b) return a and RANKS[a.what]>RANKS[b.what] and a or b end

-- Whether the other half of the split wave lives on.
local function halved(wave,id)
  for _,other in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    if other.id~=wave.id and (other.id==id or other.half_of==id) then return true end
  end
  return false
end

-- The wave ends. Its first end stands, that of a split wave once both halves have theirs. What
-- becomes of it is the fate of those that joined it; when it joins another itself, they follow.
local function close(wave,outcome)
  local id=attack_of(wave)
  local row=find(id)
  -- The halves of a split wave met again: the attack goes on.
  if outcome.into==id then return end
  if halved(wave,id) then
    if row then row.half_outcome=better(row.half_outcome,outcome) end
    return
  end
  if row and not row.outcome then
    outcome=better(row.half_outcome,outcome)
    row.outcome,row.half_outcome=outcome,nil
  end
  for _,other in ipairs(joined(id)) do
    if outcome.into then other.outcome.into=outcome.into else other.outcome.fate=outcome.what end
  end
end

-- A wave took another's units: the row of the other ends as joined, and an attack that was sent
-- twice counts the animals of both. The events of the two are one list, by tick, in the row of
-- the wave when it was sent before.
function log.join(wave,other,tick)
  local host,donor=find(attack_of(wave)),find(other.id)
  if host and donor and host~=donor then host.animals=sent_animals(host)+sent_animals(donor) end
  close(other,{what='joined',into=attack_of(wave),tick=tick,at=tile(whereabouts(wave))})
  if not other.early then return end
  local row,events=find(wave.id),{}
  for _,list in ipairs{row and row.events or wave.early or {},other.early} do
    for _,event in ipairs(list) do
      local at=#events+1
      while at>1 and events[at-1].tick>event.tick do at=at-1 end
      table.insert(events,at,event)
    end
  end
  while #events>EVENTS do table.remove(events,1) end
  if row then row.events=events else wave.early=events end
  other.early=nil
end

-- How the wave ended.
function log.ended(wave,outcome,tick)
  close(wave,{what=outcome,tick=tick,slots_left=wave.slots,at=tile(whereabouts(wave))})
end

-- The steps a probe took along each side of the line: the side it started on counts the
-- stations it filed (once it switched) or its steps so far, the other side the steps since.
-- A side is -1 or 1, as the probe turns.
local function sides(probe)
  if not probe then return end
  local first=probe.switched and (probe.start_side or -probe.side) or probe.side
  local early,late=probe.steps,0
  if probe.switched then early,late=math.max(0,#probe.path-1),probe.steps end
  if first==-1 then return {left=early,right=late} end
  return {left=late,right=early}
end

-- The sides of the line the probe saw out.
local function out_of(probe)
  if not probe then return end
  local seen=probe.seen_out or {}
  return {left=seen.left==true,right=seen.right==true}
end

-- A trail trip that ends (way_home.finish): the nest it left, the legs it walked and where it
-- turned, with the reason, and what its probe found. A trip that went round the end of a
-- line shows the probe that led it there, unless it probes another line.
function log.trail(op,reason,tick)
  local notes=op.field_notes
  local t=notes.trail
  local probe=t.perimeter or t.rounded
  local nest=op.nest and op.nest.valid and op.nest.position
  push(ring('fed_trail_log'),{base=op.base,nest=tile(nest),tick=tick,legs=#t.legs,['end']=reason,at=tile(t.legs[#t.legs]),
    steps=sides(probe),seen_out=out_of(probe),weak_points=#(notes.weak_points or {}),line_ends=#(notes.line_ends or {}),
    cards=#(notes.cards or {})},TRAILS)
end

local function happened(row,what)
  if row[MARKS[what]] then return true end
  -- A row of 0.34 and older has only its list of events.
  for _,event in ipairs(row.events or {}) do
    if event.what==what then return true end
  end
  return false
end

-- What a wave went for: the breach it was called to, the pollution trail, or a building with
-- its name. A row of 0.34 and older knows only the building's type.
local function aim(row)
  local target=row.target
  if happened(row,'called') or not target or target.kind=='breach' then return {kind='breach'} end
  if target.card_kind then return {kind=target.card_kind:find('turret',1,true) and 'turret' or 'building',name=target.card_name} end
  -- A march without a building ends at the turret it found (wave_trail).
  return {kind=target.goal and 'turret' or 'trail'}
end

local ENDS={destroyed='beaten',done='home',dissolved='ended'}

-- What became of the attack: a wave that came inside broke in, whatever followed. One that
-- joined another shares its fate. now_of(id) says how one without an end stands.
local function result_of(row,now_of)
  if happened(row,'inside') then return 'broke_in' end
  local outcome=row.outcome
  if not outcome then return now_of(row.id) end
  if outcome.what=='joined' then return ENDS[outcome.fate] or now_of(outcome.into) end
  return ENDS[outcome.what]
end

-- The newest attacks, at most so many, newest first, for the player to read:
-- {tick=, animals=, target={kind=, name=}, result=}. A wave that joined one with a row of its own
-- is read there. So is one of 0.34 that is gone without an end: it joined another.
function log.recent(limit,now_of)
  local rows,recent=storage.fed_wave_log or {},{}
  for i=#rows,1,-1 do
    if #recent==limit then break end
    local row=rows[i]
    local host=row.outcome and row.outcome.into
    local result=not (host and find(host)) and result_of(row,now_of)
    if result then recent[#recent+1]={tick=row.tick,animals=sent_animals(row),target=aim(row),result=result} end
  end
  return recent
end

-- The rows for the report: the waves and the trails, oldest first. Reading creates nothing.
function log.rows()
  return {waves=storage.fed_wave_log or {},trails=storage.fed_trail_log or {}}
end

-- A save from before the log starts it empty.
function log.migrate()
  ring('fed_wave_log')
  ring('fed_trail_log')
end

return log
