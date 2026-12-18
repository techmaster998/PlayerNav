return function(controller,gui,say)
 return function(cmd,...)
  cmd=(cmd or 'gui'):lower()
  if cmd=='gui' then gui.toggle()
  elseif cmd=='status' or cmd=='check' or cmd=='list' or cmd=='update' or cmd=='version' or cmd=='branch' or cmd=='rollback' or cmd=='verify' then
   controller.action(cmd); gui.refresh()
  else say('gui | status | check | list | update | version | branch | rollback | verify (preview)') end
 end
end
