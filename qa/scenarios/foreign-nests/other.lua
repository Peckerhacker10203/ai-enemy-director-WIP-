-- The script of that mod: it puts its own nests in the place of those of the game, as they are built and as it joins a save, without
-- a death, and it lets an animal that hurt another one wander without an end.
local INTO={['biter-spawner']='qa-hive',['spitter-spawner']='qa-spire'}

local function exchange(nest)
  local name,surface,position,force=INTO[nest.name],nest.surface,nest.position,nest.force
  nest.destroy()
  surface.create_entity{name=name,position=position,force=force,raise_built=true}
end

local function built(event)
  local e=event.entity
  if e.valid and INTO[e.name] and e.surface.name=='nauvis' then exchange(e) end
end
script.on_event({defines.events.on_biter_base_built,defines.events.script_raised_built},built)

script.on_init(function()
  local nauvis=game.surfaces.nauvis
  for _,nest in ipairs(nauvis and nauvis.find_entities_filtered{name={'biter-spawner','spitter-spawner'}} or {}) do exchange(nest) end
end)

script.on_event(defines.events.on_entity_damaged,function(event)
  local cause=event.cause
  if cause and cause.valid and cause.type=='unit' and cause.commandable and cause.force==event.entity.force then
    cause.commandable.set_command{type=defines.command.wander}
  end
end,{{filter='type',type='unit'}})
