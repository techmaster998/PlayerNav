return function(say,read_installation,worker,clock,developer)
 local state={selected=developer and 'Feature-Testing' or 'Stable',status='Ready'}
 local M={}
 local pending
 function M.state() return state end
 local function report(s)
  state.status=s
  say(s)
 end
 function M.select(channel)
  if state.busy then return report('Operation in progress.') end
  if channel~='Stable' and channel~='Feature-Testing' then return report('Choose Stable or Feature-Testing.') end
  pending=nil
  state.selected=channel
  report('Selected '..channel)
 end
 function M.refresh() state.installation=read_installation() end
 function M.summary()
  local i=state.installation
  if not i.installed then return 'Not installed' end
  if not i.ref then return 'Version unknown' end
  return i.ref..' @ '..i.commit:sub(1,7)
 end
 local function complete(ok,message,unloaded)
  state.busy=false
  M.refresh()
  if ok and message=='CURRENT' then return report('Already current: '..M.summary()..'. Rollback retained.') end
  if ok and message=='CHECKED' then return report('Backend and GitHub access OK. No installation changes.') end
  if ok then report('Installed '..M.summary()..'. Load requested. Verify with //pn status.')
  else
   report(message)
   if unloaded then say('PlayerNav may be unloaded. Inspect //pnu status before loading it.') end
  end
 end
 function M.action(name,typed)
  if name=='status' or name=='Refresh' then
   M.refresh()
   say('Installed: '..M.summary()..' | rollback: '..(state.installation.rollback and 'available' or 'unavailable')..' | '..state.status)
   return
  end
  if state.busy then return say('Operation in progress.') end
  if name=='cancel' then pending=nil; return report('Pending confirmation cleared.') end
  if name=='check' then
   pending=nil
   state.busy=true
   local ok,err=worker.start('Check',complete)
   if not ok then state.busy=false; return report(err) end
   return report('Checking backend and GitHub access...')
  end
  if name=='confirm' then
   local p=pending
   pending=nil
   if not p or clock()>p.untilTime then return report('No active request. Choose update or rollback first.') end
   state.busy=true
   local ok,err=worker.start(p.action,complete)
   if not ok then state.busy=false; return report(err) end
   return report('Starting '..p.action..'. Wait for completion.')
  end
  if name~='update' and name~='rollback' then return say('Use //pnu gui | status | check | branch | update | rollback | confirm | cancel') end
  M.refresh()
  if name=='rollback' and not state.installation.rollback then return report('No rollback available.') end
  local action=name=='rollback' and 'Rollback' or state.selected
  pending={action=action,untilTime=clock()+30}
  if typed and developer and name=='update' and action=='Feature-Testing' then return M.action('confirm') end
  report(action..': //pnu confirm within 30s or //pnu cancel')
 end
 function M.tick()
  if pending and clock()>pending.untilTime then pending=nil; report('Confirmation expired.') end
  worker.tick()
 end
 M.refresh()
 return M
end
