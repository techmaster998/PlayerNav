-- Run from the repository root with a Manager practice-room export as arg[1].
-- Optional arg[2] is a default King Ranperre's Tomb export. Never write live data.
local demo=assert(arg[1],'Supply the Manager practice-room .pnav')
local nav=dofile('modules/pnav.lua')
local function pause() end
local g=assert(nav.load(demo,pause))
assert(g.count==23)
local function find(x,y,z) return nav.locate(g,{x=x,y=y,z=z},pause) end
assert(not find(16,0,7))
assert(not nav.plan(g,find(-16,0,0),find(0,0,0),{x=0,y=0,z=0},pause))
local active=demo
local open=io.open
io.open=function(path,mode)
    if path=='./data/231.pnav' then return open(active,mode) end
    if path=='./data/last_player.txt' or path=='./data/tomb_entry.txt' then return nil end
    return open(path,mode)
end
local ev,now,msg,r,z={},0,'',false,231
local m={x=16,y=0,z=0}
package.loaded.resources={}
package.loaded.socket={gettime=function() return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f) ev[k]=f end,
 add_to_chat=function(_,s) msg=s;print(s) end,
 ffxi={get_info=function() return {zone=z} end,get_player=function() return {status=0} end,
 get_mob_by_target=function() return m end,run=function(x,y) r=x and {x,y} or false end}}
dofile('PlayerNav.lua')
local cmd=ev['addon command']
local function tick(dt) now=now+(dt or .0667);ev.prerender() end
cmd('mesh');tick();assert(msg:find('23 polygons'))
cmd('mark');m.x=-16
cmd('route');tick();assert(not r and msg:find('preview only'))
cmd('return');tick()
for i=1,250 do
    if not r then break end
    local len=math.sqrt(r[1]^2+r[2]^2)
    m.x=m.x+.4*r[1]/len;m.y=m.y+.4*r[2]/len
    assert(find(m.x,m.y,m.z),'Left walkable area')
    tick()
end
assert(not r and msg:find('arrived'))
cmd('goto','-16','0','0');tick();assert(r);cmd('stop');assert(not r)
cmd('goto','-16','0','0');tick();tick(2.1);assert(not r and msg:find('blocked'))
cmd('goto','-16','0','0');tick();ev['zone change']();assert(not r)
active='PlayerNav.lua';cmd('mesh');tick();assert(not r and msg:find('Invalid PNAV'))
io.open=open
if arg[2] then
    local mesh=assert(nav.load(arg[2],pause))
    assert(mesh.count==4467)
    local function center(i) return {x=mesh.cx[i],y=mesh.cy[i],z=mesh.cz[i]} end
    local best=0
    for i=0,mesh.count-1,300 do
        local a=center(i)
        local start=assert(nav.locate(mesh,a,pause))
        local dest=assert(nav.locate(mesh,{x=-129,y=-176,z=7.5},pause))
        local route=nav.plan(mesh,start,dest,center(dest),pause)
        if route then best=math.max(best,#route-1) end
    end
    assert(best>20);print('Tomb crossings tested:',best)
end
print('PNAV OK')
