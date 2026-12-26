-- What the animal under a player's mouse resists, as a line above it that he alone sees: the game shows no
-- resistances of an animal, nor what a mark gives it (campaign.resistance). The line belongs to the animal
-- and goes with it.
--
-- storage.fed_resistance_hints = {[player]=the line he sees}
local resistance=require('campaign.resistance')
local hint={}

local COLOR={1,0.85,0.4}

-- "resists physical 80%, laser 80%", or "resists all damage 75%". A mod need not name its type for the player.
local function words(mark)
  if mark.against=='all' then return {'fed-adapted.resists',{'fed-adapted.all',mark.step}} end
  local list={''}
  for i,row in ipairs(resistance.list(mark)) do
    list[#list+1]=i>1 and ', ' or nil
    local kind={'?',{'fed-damage-type.'..row.kind},prototypes.damage[row.kind].localised_name,row.kind}
    list[#list+1]={'fed-adapted.part',kind,row.percent}
  end
  return {'fed-adapted.resists',list}
end

function hint.forget(index)
  local hints=storage.fed_resistance_hints
  local line=hints and hints[index]
  if not line then return end
  if line.valid then line.destroy() end
  hints[index]=nil
end

function hint.selected(event)
  local index=event.player_index
  hint.forget(index)
  local animal=game.get_player(index).selected
  local mark=animal and animal.type=='unit' and resistance.of(animal)
  if not mark then return end
  storage.fed_resistance_hints=storage.fed_resistance_hints or {}
  storage.fed_resistance_hints[index]=rendering.draw_text{text=words(mark),color=COLOR,surface=animal.surface,
    players={index},target={entity=animal,offset={0,-2.5}},alignment='center',vertical_alignment='bottom',scale=1.2}
end

return hint
