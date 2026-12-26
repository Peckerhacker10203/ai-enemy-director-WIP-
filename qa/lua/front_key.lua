-- The front of one target by itself (contact_map.front_in), from the turrets and walls that the observer sees: the look
-- that a scan makes for all its targets at once.
local contacts=require('field.contact_map')
local units=require('campaign.brood_units')
local weapons=require('compat.weapons')
local SIGHT,LIMIT=36,48

return function(observer,target)
  local sight=observer.type=='unit' and units.sight(observer) or SIGHT
  local p,q=observer.position,target.position
  if (p.x-q.x)^2+(p.y-q.y)^2>sight^2 then return 'unknown',0 end
  local look,shown=contacts.look_from(observer,sight),{}
  local visible=observer.surface.find_entities_filtered{position=p,radius=sight,type=weapons.defenses,limit=LIMIT}
  for _,e in ipairs(visible) do
    if contacts.in_look(look,e) then shown[#shown+1]=e end
  end
  return contacts.front_in(look,target,contacts.cover_rows(look,shown),#visible>=LIMIT)
end
