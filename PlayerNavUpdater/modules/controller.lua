return function(say,read_installation)
 local state={selected='Stable',status='Preview only - no files changed'}
 local M={}
 function M.state() return state end
 function M.select(channel) state.selected=channel end
 function M.refresh() state.installation=read_installation() end
 function M.summary()
  local i=state.installation
  if not i.installed then return 'Not installed' end
  if not i.ref then return 'Version unknown' end
  return i.ref..' @ '..i.commit:sub(1,7)
 end
 function M.action(name)
  if name=='status' or name=='Refresh' then
   M.refresh()
   state.status='Local status refreshed'
   say('Installed: '..M.summary()..'; rollback: '..(state.installation.rollback and 'available' or 'unavailable'))
  else state.status=name..' (preview only)'; say(state.status) end
 end
 M.refresh()
 return M
end
