-- Run from the repo root. Simulate Windower and the external worker in memory.
local now,ev,msg,launch,commands,files=10,{},'',0,{},{}
local root='PlayerNavUpdater/'
local open=io.open
io.open=function(path,mode)
 if mode=='wb' then
  return {write=function(_,v) files[path]=v; return true end,close=function() return true end}
 end
 if files[path] then return {read=function() return files[path] end,close=function() end} end
end
package.loaded.socket={gettime=function() return now end}
local widgets={}
package.loaded.texts={new=function()
 local t={}
 function t:show() self.shown=true end
 function t:hide() self.shown=false end
 function t:text(s) self.label=s end
 function t:pos(x,y) self.x=x;self.y=y end
 function t:hover(x,y) return self.shown and x>=self.x and x<self.x+#self.label*8 and y>=self.y and y<self.y+20 end
 function t:destroy() self.shown=false end
 widgets[#widgets+1]=t
 return t
end}
local function click(label)
 for _,w in ipairs(widgets) do
  if w.shown and w.label:find(label,1,true) then
   assert(ev.mouse(1,w.x+3,w.y+4,0,false))
   assert(ev.mouse(2,w.x+3,w.y+4,0,false))
   return
  end
 end
 error('Missing button '..label)
end
_addon={}
windower={addon_path=root,register_event=function(k,f) ev[k]=f end,
 add_to_chat=function(_,s) msg=s;print(s) end,
 execute=function(path) assert(path==root..'Start-Update.cmd');launch=launch+1 end,
 send_command=function(s) table.insert(commands,s) end}
local pn=root..'../PlayerNav'
files[pn..'/PlayerNav.lua']='old'
dofile(root..'PlayerNavUpdater.lua')
local cmd=ev['addon command']
local function tick(n) now=now+(n or .3);ev.prerender() end
local function job(action)
 local id,a=files[root..'request.txt']:match('^(%d+) (.+)$')
 assert(a==action)
 return root..'job-'..id
end
cmd('rollback');cmd('confirm');assert(launch==0)
cmd('branch','bad');cmd('update');cmd('cancel');cmd('confirm');assert(launch==0)
cmd('update');tick(31);cmd('confirm');assert(launch==0)
cmd('branch','Feature-Testing');cmd('update');assert(launch==0);cmd('confirm')
local base=job('Feature-Testing')
cmd('confirm');assert(launch==1 and #commands==0)
files[base..'.ready']='READY';tick();assert(commands[1]=='lua unload PlayerNav')
assert(not files[base..'.go']);tick(2.1);assert(files[base..'.go']=='GO')
files[pn..'/.playernav-version.json']='{"ref":"Feature-Testing","commit":"'..string.rep('a',40)..'"}'
files[pn..'.rollback/PlayerNav.lua']='old'
files[base..'.result']='OK';tick();assert(commands[2]=='lua load PlayerNav' and msg:find('aaaaaaa'))
cmd('rollback');cmd('confirm');base=job('Rollback')
files[base..'.ready']='READY';tick();tick(2.1);files[base..'.result']='OK';tick()
assert(commands[3]=='lua unload PlayerNav' and commands[4]=='lua load PlayerNav')
cmd('branch','Stable');cmd('update');cmd('confirm');base=job('Stable')
files[base..'.result']='ERROR unavailable';tick();assert(#commands==4)
cmd('update');cmd('confirm');tick(31);assert(#commands==4)
cmd('check');base=job('Check');files[base..'.result']='CHECKED';tick()
assert(msg:find('GitHub access OK') and #commands==4)
-- Opt-in developer profile. A typed update needs no branch selection or confirmation.
files[root..'developer.txt']='Feature-Testing'
dofile(root..'PlayerNavUpdater.lua')
cmd=ev['addon command']
local count=launch
cmd('update');assert(launch==count+1)
base=job('Feature-Testing')
files[base..'.result']='CURRENT';tick();assert(#commands==4 and msg:find('Rollback retained'))
cmd('update');base=job('Feature-Testing')
files[base..'.ready']='READY';tick();tick(2.1)
assert(commands[5]=='lua unload PlayerNav' and files[base..'.go']=='GO')
files[base..'.result']='UPDATED';tick()
assert(commands[6]=='lua load PlayerNav' and commands[7]=='lua reload PlayerNavUpdater')
count=launch
cmd('rollback');assert(launch==count)
cmd('cancel');cmd('branch','Stable');cmd('update');assert(launch==count)
cmd('confirm');base=job('Stable');assert(launch==count+1)
ev.unload()
dofile(root..'PlayerNavUpdater.lua')
count=launch
click('[PNU]')
click('Update now');assert(launch==count+1)
base=job('Feature-Testing')
files[base..'.result']='CURRENT';tick()
click('Rollback...');click('Cancel');assert(launch==count+1)
click('Stable');click('Update...');click('Confirm Stable')
base=job('Stable');assert(launch==count+2)
files[base..'.result']='ERROR unavailable';tick()
click('Minimize')
ev['addon command']('hide')
assert(not ev.mouse(1,203,154,0,false))
ev['addon command']('gui')
click('Check connection');base=job('Check')
files[base..'.result']='CHECKED';tick()
ev.unload()
files[root..'developer.txt']=nil
dofile(root..'PlayerNavUpdater.lua')
count=launch
click('[PNU]');click('( ) Feature-Testing');click('Update...')
assert(launch==count);tick(31);assert(msg:find('expired'))
click('Update...');click('Confirm Feature-Testing');assert(launch==count+1)
ev.unload()
io.open=open
print('Updater OK')
