return function(controller)
local texts = require('texts')
local x,y = 200,150
local visible = false
local dragging = false
local dx,dy = 0,0
local rows = {}
local function make(label, offset, color)
 local t = texts.new(label, {pos={x=x,y=y+offset},text={font='Consolas',size=12,red=color[1],green=color[2],blue=color[3]},bg={visible=true,alpha=230,red=20,green=27,blue=39},flags={draggable=false},padding=5})
 rows[#rows+1]={t=t,offset=offset}
 t:hide()
 return t
end
local header=make(' PlayerNav Updater                 [X] ',0,{150,200,255})
local info=make(' Installed: not verified               ',25,{230,230,230})
local stable=make(' [ ] Stable releases                   ',50,{180,230,190})
local experimental=make(' [ ] Feature-Testing                   ',75,{240,200,130})
local actions=make(' [Install]     [Rollback]    [Refresh] ',100,{150,200,255})
local footer=make(' Preview only - no files changed       ',125,{230,230,230})
local function refresh()
 local i=controller.state().installation
 info:text(' Installed: '..controller.summary():sub(1,48)..' ')
 stable:text((controller.state().selected=='Stable' and ' [*]' or ' [ ]')..' Stable release v0.7.6             ')
 experimental:text((controller.state().selected=='Feature-Testing' and ' [*]' or ' [ ]')..' Feature-Testing                   ')
 footer:text(' '..controller.state().status..' | Rollback: '..(i.rollback and 'yes' or 'no')..' ')
end
local function toggle()
 visible=not visible
 controller.refresh()
 dragging=false
 refresh()
 for _,r in ipairs(rows) do if visible then r.t:show() else r.t:hide() end end
end
local function mouse(kind,mx,my,delta,blocked)
 if not visible then return end
 if kind==2 and dragging then dragging=false; return true end
 if kind==0 and dragging then
  x,y=mx-dx,my-dy
  for _,r in ipairs(rows) do r.t:pos(x,y+r.offset) end
  return true
 end
 if blocked or kind~=1 then return end
 if header:hover(mx,my) then
  if mx-x>300 then toggle() else dragging=true; dx,dy=mx-x,my-y end
  return true
 elseif stable:hover(mx,my) then controller.select('Stable'); refresh(); return true
 elseif experimental:hover(mx,my) then controller.select('Feature-Testing'); refresh(); return true
 elseif actions:hover(mx,my) then
  local rel=mx-x
  if rel<125 then controller.action('Install '..controller.state().selected) elseif rel<255 then controller.action('Rollback') else controller.action('Refresh') end
  refresh()
  return true
 end
end
return {toggle=toggle,refresh=refresh,mouse=mouse,destroy=function() for _,r in ipairs(rows) do r.t:destroy() end end}
end
