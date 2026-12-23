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
local terrainPath=os.tmpname();os.remove(terrainPath)
local events,now,messages,log={},0,{},{}
local m={x=2,y=2,z=0}
local run,runCalls=nil,0
io.open=function(p,mode)
    if p=='./data/104.pnav' then return open(path,mode) end
    if p=='./data/terrain-avoid.tsv' then return open(terrainPath,mode) end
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
    get_mob_by_target=function()return m end,run=function(x,y)run=x and {x,y} or nil;if x then runCalls=runCalls+1 end end}}
-- Inject a late server position update exactly after A* returns.
local load,lateDrift,normalDrift=loadfile,false,false
loadfile=function(p,...)
    local f=assert(load(p,...))
    if p~='./modules/pnav.lua' then return f end
    return function()
        local api=f()
        local plan=api.plan
        api.plan=function(g,a,b,target,pause,avoid)
            local result=plan(g,a,b,target,pause,avoid)
            if lateDrift and avoid then
                lateDrift=false;m.x=4.05
            elseif normalDrift and not avoid then
                normalDrift=false;m.x=3.1
            end
            return result
        end
        return api
    end
end
dofile('PlayerNav.lua')
loadfile=load
local cmd=events['addon command']
local function tick(dt) now=now+(dt or .06);events.prerender() end
local function start()
    cmd('stop');m.x,m.y,m.z=2,2,0
    messages={};log={}
    cmd('goto','6','2','0');tick()
    assert(run and run[1]>0)
end
local function contains(s) return table.concat(log):find(s,1,true) end
local function resume_detour()
    for i=1,25 do
        tick()
        if run or contains('ROUTE_DETOUR_FAILED') then break end
    end
end
-- A true stall: no progress after two seconds. Check that the detour stops
-- walking while planning and resumes toward the alternate corridor.
start();tick(2.1)
assert(not run and contains('ROUTE_DETOUR') and contains('reason=stall'))
resume_detour()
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
resume_detour()
assert(run and run[2]>0 and contains('ROUTE_DETOUR_READY'))
-- The same rollback, but the server sends a final position just across
-- the failed boundary after run(false). Detour must start on that polygon
-- and walk back through the real reverse portal rather than stop immediately.
start()
for i=1,3 do
    m.x=4.1;tick()
    m.x=3.9;tick()
    if i==3 then tick(.31) end
end
assert(not run and contains('ROUTE_DETOUR'))
m.x=4.05;tick()
resume_detour()
assert(run and run[1]<0 and contains('actual=1 planned_from=0') and contains('ROUTE_DETOUR_READY'))
for i=1,200 do
    if not run then break end
    local len=math.sqrt(run[1]^2+run[2]^2)
    m.x=m.x+.20*run[1]/len;m.y=m.y+.20*run[2]/len
    assert(nav.locate(g,m,function()end))
    tick()
end
assert(not run and messages[#messages]:find('arrived'),table.concat(messages,'\n'))
-- Revalidate even if the change occurs after settling, while A* is
-- running. The original alternate route is reused, not rebuilt endlessly.
start()
for i=1,3 do
    m.x=4.1;tick()
    m.x=3.9;tick()
    if i==3 then tick(.31) end
end
lateDrift=true
resume_detour()
assert(run and run[1]<0 and contains('ROUTE_DETOUR_REANCHOR') and contains('actual=1 planned_from=0'))
-- Actual movement enters a real adjacent polygon outside the planned
-- route. Rejoin without inventing a blocked crossing or losing the goal.
start()
m.y=4.05;tick();tick(.31)
assert(not run and contains('reason=neighbor'))
resume_detour()
assert(run and contains('actual=2 planned_from=2') and contains('ROUTE_DETOUR_READY'))
-- Cancel during stopped replanning; do not restart movement.
start();tick(2.1);assert(not run and contains('ROUTE_DETOUR'))
cmd('stop');tick();assert(not run and not contains('ROUTE_DETOUR_READY'))
-- Failure on a different floor does not attempt a detour.
start();m.z=5;tick();tick(.31)
assert(not run and not contains('ROUTE_DETOUR'))
-- A goal on a shared boundary cannot be completed from outside its
-- corridor, even if the reported XY distance is within arrival tolerance.
cmd('stop');m.x,m.y,m.z=2,2,0;messages={}
cmd('goto','3.9','2','0');tick();assert(run)
local calls=runCalls
m.x=4.1;tick()
assert(runCalls==calls,'Off-corridor sample issued a new movement command')
assert(not table.concat(messages,'\n'):find('PNAV arrived',1,true),'False arrival from neighboring polygon')
tick(.31)
assert(not run and not table.concat(messages,'\n'):find('PNAV arrived',1,true))
-- A large final server position update during A* must not turn into
-- movement from the stale origin.
cmd('stop');m.x,m.y,m.z=2,2,0;messages={}
normalDrift=true;calls=runCalls
cmd('goto','6','2','0');tick()
assert(not run and runCalls==calls and table.concat(messages,'\n'):find('Player moved during local planning',1,true))
-- A tiny clearance miss at a unique corridor edge: immediately stop,
-- settle and replan, take only the bounded entry, then resume the route.
start()
m.y=-.075;tick()
assert(not run,'Outside the corridor must stop immediately')
tick(.31)
assert(contains('reason=boundary'),table.concat(messages,'\n'))
resume_detour()
assert(run and run[2]>0 and contains('ROUTE_DETOUR_READY'))
m.y=.2;tick()
assert(not run and contains('ROUTE_EDGE_REENTERED'))
tick();assert(run)
-- Reject a larger miss even though the ordinary manual start helper
-- accepts a wider clearance gap; never apply it automatically.
start();m.y=-.30;tick();tick(.31)
assert(not run and not contains('reason=boundary'))
-- Reject a height mismatch at the same boundary.
start();m.y=-.075;m.z=3;tick();tick(.31)
assert(not run and not contains('reason=boundary'))
-- A moving player on the planned polygon reports a modest persistent
-- height mismatch near the outgoing portal. Stop steering immediately;
-- remember the exact mesh crossing and replan only after floor recovery.
start();m.x,m.z=3.2,.3;tick()
m.x,m.z=3.6,1.7;tick()
assert(not run);local stoppedCalls=runCalls
tick(.31)
assert(not run and runCalls==stoppedCalls and contains('TERRAIN_AVOID') and contains('saved=true'))
m.z=.3;tick()
assert(not run and contains('reason=stall'))
resume_detour()
assert(run and run[2]>0 and contains('ROUTE_DETOUR_READY'))
cmd('stop')
-- Fresh journey and a fresh nav module both reject the learned crossing,
-- including a previously serialized route for the exact same mesh.
m.x,m.y,m.z=2,2,0
cmd('goto','6','2','0');tick();assert(run and run[2]>0)
cmd('stop')
io.open=open
local fresh=dofile('modules/pnav.lua')
fresh.configure_terrain(terrainPath)
local hash=fresh.route_hash(g,function()end)
assert(fresh.route_blocked(hash,direct,function()end))
assert(not fresh.route_blocked((hash+1)%2147483647,direct,function()end))
assert(not fresh.resume_cached(g,{id=0},{id=1},goal,{route=direct,hash=hash},function()end))
assert(#assert(fresh.plan(g,0,1,goal,function()end))==4)
assert(#assert(fresh.plan(g,1,0,{x=2,y=2,z=0},function()end))==2)
os.remove(terrainPath)
os.remove(path)
print('Directed exclusions, stalled movement, repeated rollback, cancellation and wrong floors: OK')
