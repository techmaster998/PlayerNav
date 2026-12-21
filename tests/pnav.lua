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
if arg[3] then
    active=arg[3]
    local city=assert(nav.load(active,pause))
    assert(city.count==13459)
    local function road(x,y) return nav.probe(city,{x=x,y=y,z=0},pause) end
    local here,across=road(60.734,25.630),road(55,35)
    assert(here.id==7033 and math.abs(here.z+1.2)<.01)
    assert(not road(60,20).id)
    local cancelled=coroutine.create(function()
        nav.pair(city,here,across,coroutine.yield)
    end)
    assert(coroutine.resume(cancelled) and not next(city.regions))
    assert(not nav.pair(city,here,road(65,11),pause))
    local start,goal=nav.pair(city,here,across,pause)
    assert(start==7033 and goal==6657)
    local pick={id=7616,z=0,options={[7616]=0,[7033]=.09}}
    assert(nav.pair(city,pick,across,pause)==7033)
    pick.options[7033]=.2
    assert(not nav.pair(city,pick,across,pause))
    m.x,m.y,m.z=60.734,25.630,0
    cmd('mesh');tick();assert(msg:find('13459 polygons'))
    cmd('mark')
    m.x,m.y=65,11
    cmd('return');tick();assert(not r and msg:find('separate'))
    cmd('retrace');assert(not r and msg:find('continuous'))
    -- Reproduce the reported endpoints. Simulated samples exercise the
    -- recorded walk only, without claiming a straight road exists in-game.
    m.x,m.y,m.z=101.02,-7.41,-.2
    cmd('mark')
    for i=1,90 do
        m.x,m.y,m.z=101.02-40.286*i/90,-7.41+33.04*i/90,-.2+.2*i/90
        tick()
    end
    cmd('route');tick();assert(not r and msg:find('separate'))
    cmd('retrace');tick();assert(r)
    for i=89,0,-1 do
        m.x,m.y,m.z=101.02-40.286*i/90,-7.41+33.04*i/90,-.2+.2*i/90
        tick()
    end
    assert(not r and msg:find('Reached'))
    m.x,m.y,m.z=60,20,0
    cmd('mark')
    for i=1,10 do m.y=20+i*.6;tick() end
    cmd('route');tick();assert(not r and msg:find('wrong Z'))
    cmd('retrace');tick();assert(r and r[2]<0)
    for i=1,10 do m.y=26-i*.6;tick() end
    assert(not r and msg:find('Reached'))
    m.x,m.y=60.734,25.63
    cmd('goto','55','35','0');tick()
    assert(r)
    for i=1,60 do
        if not r then break end
        local d=math.sqrt(r[1]^2+r[2]^2)
        m.x=m.x+.4*r[1]/d;m.y=m.y+.4*r[2]/d
        tick()
    end
    assert(not r and msg:find('arrived'))
end
if arg[4] then
    active=arg[4]
    local city=assert(nav.load(active,pause))
    assert(city.count==2180)
    assert(not nav.start(city,{x=60.42,y=10.896,z=3},pause).id)
    assert(not nav.start(city,{x=60.95,y=10.896,z=-.2},pause).id)
    m.x,m.y,m.z=130.64,-5.92,-.2
    cmd('mesh');tick()
    cmd('mark')
    for _,pos in ipairs({{60.42,10.896},{60.36,10.90}}) do
        for _,step in ipairs({.3,.4,.5,.6}) do
            m.x,m.y,m.z=pos[1],pos[2],-.199
            assert(not nav.probe(city,m,pause).id)
            local hit=nav.start(city,m,pause)
            assert(hit.id==1696 and hit.entry.gap<.27)
            cmd('route');tick();assert(not r and msg:find('preview only'))
            cmd('return');tick();assert(r)
            tick(1.1);assert(not r and msg:find('could not enter'))
            cmd('return');tick()
            for j=1,500 do
                if not r then break end
                local d=math.sqrt(r[1]^2+r[2]^2)
                m.x=m.x+step*r[1]/d;m.y=m.y+step*r[2]/d
                tick()
            end
            assert(not r and msg:find('arrived'))
        end
    end
    -- Both endpoints outside clearance. Keep the actual mark unchanged.
    m.x,m.y,m.z=101.90,-4.11,-.20
    cmd('mark')
    assert(not nav.probe(city,m,pause).id)
    local b=nav.goal(city,m,pause)
    assert(b.id==2010 and b.approach.gap<.35 and nav.inside(city,2010,b.approach))
    assert(not nav.goal(city,{x=101.90,y=-4.11,z=3},pause).id)
    assert(not nav.goal(city,{x=60.95,y=10.896,z=-.2},pause).id)
    for _,step in ipairs({.3,.4,.5,.6}) do
        m.x,m.y,m.z=60.45,10.79,-.20
        cmd('route');tick();assert(not r and msg:find('preview only'))
        if step==.4 then cmd('goto','101.90','-4.11','-.2') else cmd('return') end
        tick()
        for j=1,500 do
            if not r then break end
            local d=math.sqrt(r[1]^2+r[2]^2)
            m.x=m.x+step*r[1]/d;m.y=m.y+step*r[2]/d
            tick()
        end
        assert(not r and msg:find('reached edge') and nav.inside(city,2010,m))
        assert((m.x-101.9)^2+(m.y+4.11)^2<1)
    end
    m.x,m.y,m.z=109.80,-14.43,-.2
    cmd('mark')
    for _,step in ipairs({.3,.4,.5,.6}) do
        m.x,m.y,m.z=50.24,6.21,-.20
        local hit=nav.start(city,m,pause)
        assert(hit.id==1826 and hit.entry.gap>.60 and hit.entry.gap<.61)
        assert(not nav.goal(city,m,pause).id)
        cmd('return');tick()
        for j=1,500 do
            if not r then break end
            local d=math.sqrt(r[1]^2+r[2]^2)
            m.x=m.x+step*r[1]/d;m.y=m.y+step*r[2]/d
            tick()
        end
        assert(not r and msg:find('reached edge'))
    end
end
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
