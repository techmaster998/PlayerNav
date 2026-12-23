return function(controller,gui,say)
 return function(cmd,arg,extra)
  cmd=(cmd or 'gui'):lower()
  if extra or (arg and cmd~='branch') then return say('Unexpected arguments.') end
  if cmd=='gui' then return gui.toggle() end
  if cmd=='hide' then return gui.hide() end
  if cmd=='branch' then
   local channel=({stable='Stable',['feature-testing']='Feature-Testing'})[(arg or ''):lower()]
   if not channel then return say('Use //pnu branch Stable or //pnu branch Feature-Testing') end
   controller.select(channel)
  else controller.action(cmd,true) end
  gui.refresh()
 end
end
