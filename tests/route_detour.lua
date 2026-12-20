-- End-to-end Windower harness: four convex polygons with a short direct
-- crossing and a second corridor. No live files or installed game required.
local nav=dofile('modules/pnav.lua')
local function u16(n)return string.char(n%256,math.floor(n/256))end
local f={[0]=string.char(0,0,0,0),[4]=string.char(0,0,128,64),[8]=string.char(0,0,0,65)}
local bytes='PNAV'..u16(1)..u16(9)..u16(4)
for y=0,8,4 do for x=0,8,4 do bytes=bytes..f[x]..f[y]..f[0] end end
local function poly(ids,links)
    local s=string.char(#ids)
    for _,k in ipairs(ids) do s=s..u16(k) end
    for _,k in ipairs(links) do s=s..u16(k) end
    return s
end
local no=65535
bytes=bytes..poly({0,1,4,3},{no,1,2,no})..poly({1,2,5,4},{no,no,3,0})..
    poly({3,4,7,6},{0,3,no,no})..poly({4,5,8,7},{1,no,no,2})
local open=io.open
local path=os.tmpname()
local file=assert(open(path,'wb'));file:write(bytes);file:close()
local g=assert(nav.load(path,function()end))
local goal={x=6,y=2,z=0}
local direct=assert(nav.plan(g,0,1,goal,function()end))
assert(#direct==2)
local alternate=assert(nav.plan(g,0,1,goal,function()end,{[0]={[1]=true}}))
assert(#alternate==4 and alternate[3].poly==2 and alternate[2].poly==3)
assert(#assert(nav.plan(g,1,0,{x=2,y=2,z=0},function()end,{[0]={[1]=true}}))==2,'Exclusion must be directional')
assert(not nav.plan(g,0,1,goal,function()end,{[0]={[1]=true,[2]=true}}),'No path should not be fabricated')
local events,now,messages,log={},0,{},{}
local m={x=2,y=2,z=0}
local run
io.open=function(p,mode)
    if p=='./data/104.pnav' then return open(path,mode) end
    if p:find('^%./diagnostics/') and mode=='w' then
        return {write=function(_,t)log[#log+1]=tostring(t);return true end,flush=function()end,close=function()end}
    end
end
package.loaded.resources={zones={[104]={en='Jugner Forest'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f)events[k]=f end,
    add_to_chat=function(_,s)messages[#messages+1]=s end,
    ffxi={get_info=function()return {zone=104}end,get_player=function()return {status=0}end,
    get_mob_by_target=function()return m end,run=function(x,y)run=x and {x,y} or nil end}}
dofile('PlayerNav.lua')
local cmd=events['addon command']
local function tick(dt) now=now+(dt or .06);events.prerender() end
local function start()
    cmd('stop');m.x,m.y,m.z=2,2,0
    messages={};log={}
    cmd('goto','6','2','0');tick()
    assert(run and run[1]>0)
end
local function contains(s) return table.concat(log):find(s,1,true) end
-- A true stall: no progress after two seconds. Check that the detour stops
-- walking while planning and resumes toward the alternate corridor.
start();tick(2.1)
assert(not run and contains('ROUTE_DETOUR') and contains('reason=stall'))
tick()
assert(run and run[2]>0 and contains('ROUTE_DETOUR_READY'))
for i=1,200 do
    if not run then break end
    local len=math.sqrt(run[1]^2+run[2]^2)
    m.x=m.x+.20*run[1]/len;m.y=m.y+.20*run[2]/len
    assert(nav.locate(g,m,function()end))
    tick()
end
assert(not run and messages[#messages]:find('arrived'),table.concat(messages,'\n'))
-- Simulate two brief crossings followed by collision rollback. The third
-- confirmed rollback excludes the failed portal and starts the same detour.
start()
for i=1,3 do
    m.x=4.1;tick()
    m.x=3.9;tick()
    if i==3 then tick(.31) end
end
assert(not run and contains('ROUTE_RECOVER') and contains('reason=rollback'))
tick()
assert(run and run[2]>0 and contains('ROUTE_DETOUR_READY'))
-- Cancel during stopped replanning; do not restart movement.
start();tick(2.1);assert(not run and contains('ROUTE_DETOUR'))
cmd('stop');tick();assert(not run and not contains('ROUTE_DETOUR_READY'))
-- Failure on a different floor does not attempt a detour.
start();m.z=5;tick();tick(.31)
assert(not run and not contains('ROUTE_DETOUR'))
io.open=open;os.remove(path)
print('Directed exclusions, stalled movement, repeated rollback, cancellation and wrong floors: OK')
