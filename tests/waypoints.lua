-- Use a synthetic floor with one wall and a gap, never the live data.
local open=io.open
io.open=function(path,mode)
 if path=='./data/last_player.txt' then
  assert(mode=='r')
  return {read=function() return 'Shadowhammer' end,close=function() end}
 end
 if path~='./data/geometry190.txt' then return open(path,mode) end
 local n=-1
 return {read=function() return '0 0 1' end,close=function() end,lines=function()
  return function()
   repeat n=n+1 until math.floor(n/14)~=5 or n%14>=8
   if n<196 then return math.floor(n/14)..' '..(n%14)..' 0' end
  end
 end}
end
package.loaded.resources={}; local now,ev,m,z,status,r,msg=10,{},{x=0,y=0,z=0},231,0,false
package.loaded.socket={gettime=function() return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f) ev[k]=f end,
add_to_chat=function(_,s) msg=s;print(s) end,
ffxi={get_info=function() return {zone=z} end,get_player=function() return {status=status} end,
get_mob_by_target=function() return m end,run=function(x,y) r=x and {x,y} or false end}}
dofile('./PlayerNav.lua')
local cmd=ev['addon command']
local function tick(n) now=now+(n or .25);ev.prerender() end
cmd('return');assert(msg:find('first'))
local function walk(x,y,z)
    m.x,m.y,m.z=x,y,z
    tick(.075)
end
local function replay(check,step)
    cmd('return');tick(.075)
    for i=1,300 do
        if not r then break end
        local d=math.sqrt(r[1]^2+r[2]^2)
        assert(d>0)
        local x,y=m.x+r[1]/d*step,m.y+r[2]/d*step
        walk(x,y,check(x,y))
    end
    assert(not r and msg:find('Reached'),msg)
end
local function flat() return 0 end
cmd('mark')
for i=1,25 do walk(i*.6,0,0) end
replay(flat,.48)
for i=1,20 do walk(0,i*.6,0) end
cmd('return');tick();assert(r[2]<0);cmd('stop');assert(not r)
cmd('return');tick();tick(2.1);assert(not r and msg:find('progress'))
replay(flat,.48)
walk(0,0,0);cmd('mark')
-- A ramp rising four yalms, turning at a wall, then turning back.
-- The destination is close in XY, but a straight return crosses the wall.
for i=1,20 do walk(i*.6,0,i*.2) end
for i=1,10 do walk(12,i*.6,4) end
for i=1,20 do walk(12-i*.6,6,4) end
replay(function(x,y)
    assert(y<.6 or y>5.4 or x>=11.4,'cut across wall')
    return y<.6 and x/3 or 4
end,.48)
walk(0,0,0);cmd('mark')
walk(12,0,0);cmd('return');assert(not r and msg:find('continuous'))
cmd('mark');m.x=43;cmd('return');assert(not r and msg:find('30 yalms'))
m.x=12;cmd('mark');walk(13,0,0);cmd('return');tick();status=1;tick();assert(not r);status=0
cmd('return');tick();ev['zone change']();assert(not r);cmd('status');assert(msg:find('Saved player: Shadowhammer'))
z=190;m.z=0;m.x=10;m.y=5;cmd('mark');m.x=1;cmd('return')
for i=1,40 do
 tick()
 if not r then break end
 local d=math.sqrt(r[1]^2+r[2]^2)
 m.x=m.x+r[1]/d*.5;m.y=m.y+r[2]/d*.5
end
assert(not r and msg:find('Reached'))
m.x=1;cmd('return');tick();assert(r);ev.unload();assert(not r)
io.open=open;print('Waypoints OK')
