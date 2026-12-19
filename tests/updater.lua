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
package.loaded.texts={new=function() return setmetatable({},{__index=function() return function() end end}) end}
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
io.open=open
print('Updater OK')
