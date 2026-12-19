-- Cross-zone regression: region-aware search across parallel gates and
-- revisiting a zone. Real Carpenters' Landing and Jugner meshes are optional
-- inputs for the reported live incident.
windower={addon_path='./'}
local C=dofile('modules/crossings.lua')
local nav=dofile('modules/pnav.lua')
local world=dofile('modules/world_route.lua')
local no=function()end
local function p(x,r) return {x=x,y=0,z=r} end
local function edge(key,a,b,x,ar,y,br)
    return {key=key,from=a,to=b,auto=true,a=p(x,ar),b=p(x+2,ar),arrival=p(y,br)}
end
local function graph(...)
    local g={}
    for _,e in ipairs({...}) do
        g[e.from]=g[e.from] or {};g[e.from][e.to]=g[e.from][e.to] or {}
        table.insert(g[e.from][e.to],e)
    end
    return g
end
local function mockPlan(g,start,goal,origin,dest)
    local api={graph=function()return g end,route=C.route}
    local function hit(_,m)return {id=m.z} end
    local mock={start=hit,probe=hit,goal=hit,region_set=function(_,h)return {[h.id]=true}end}
    local loads,denied={},0
    local planner=world(api,mock,function()return true end,function(z)
        loads[z]=(loads[z] or 0)+1;return {}
    end,function(k)if k=='WORLD_REJECT' then denied=denied+1 end end,no)
    local trip,why=planner.plan(start,goal,origin,dest)
    for z,n in pairs(loads) do assert(n==1,'Reloaded zone '..z) end
    return trip,why,denied
end
local g=graph(edge('bad',1,2,1,1,1,1),edge('good',1,2,100,1,2,2),edge('exit',2,3,3,2,0,1))
local trip,_,denied=mockPlan(g,1,3,p(0,1))
assert(trip and #trip==2 and trip[1].key=='good' and denied==1)
assert(not trip[1].alternatives,'Unverified parallel gate fallback')
g=graph(edge('direct',1,3,5,2,0,1),edge('out',1,2,10,1,0,1),edge('back',2,1,1,1,0,2))
trip=mockPlan(g,1,3,p(0,1))
assert(trip and #trip==3 and trip[1].key=='out' and trip[2].key=='back' and trip[3].key=='direct')
g=graph(edge('wrong floor',1,3,1,1,0,1),edge('detour',1,2,10,1,0,1),edge('right floor',2,3,1,1,0,2))
trip=mockPlan(g,1,3,p(0,1),p(0,2))
assert(trip and #trip==2 and trip[2].key=='right floor')
local unknown=edge('unknown',1,2,1,1,0,1)
unknown.arrival=nil
g=graph(unknown,edge('exit',2,3,1,1,0,1))
assert(not mockPlan(g,1,3,p(0,1)))
assert(mockPlan(g,1,2,p(0,1)),'Direct learned exit should remain usable')
print('Parallel gate rejection, zone re-entry, destination floor, learned exit and summary reuse OK')

if arg[1] and arg[2] then
    local files={[104]=arg[1],[2]=arg[2],[231]=arg[3] or 'unused'}
    local count,loads=0,{}
    local planner=world(C,nav,function(z)return files[z]~=nil end,function(z)
        loads[z]=(loads[z] or 0)+1
        return nav.load(files[z],no)
    end,function(k,msg)
        if k=='WORLD_REJECT' and msg:find('Zone 2: arrival from 104 cannot reach exit to 231',1,true) then count=count+1 end
    end,no)
    local origin={x=581.57,y=558.84,z=-4.92}
    local result,why=planner.plan(104,231,origin,nil)
    assert(not result and why:find('No region%-connected') and count==2)
    assert(loads[2]==1 and loads[104]==1 and not loads[231])
    print("Actual Jugner/Carpenters' Landing: both disconnected entrances rejected before movement; inspected each mesh once")
end

-- Index fixture: exercise actual parser, fingerprint and correction paths.
do
    local original=io.open
    local bytes="fixture"
    local hash=0
    for i=1,#bytes do hash=(hash*31+bytes:byte(i))%2147483647 end
    local function run(stale)
        local rows={"PNWORLD2","catalog\t"..hash,"mesh\t1\t"..hash,"mesh\t2\t"..(stale and 0 or hash),"height\t1\tc1\texit\t1","2\tc1\tc2"}
        io.open=function(path)
            local n=1
            return {read=function(_,mode) if mode=="*l" then n=2;return rows[1] end return bytes end,
                lines=function() return function() local v=rows[n];n=n+1;return v end end,close=no}
        end
        local g=graph(edge("c1",1,2,1,9,0,1),edge("c2",2,3,1,1,0,1))
        local api={graph=function()return g end,route=C.route}
        local function hit(_,m)return {id=m.z}end
        local mock={start=hit,probe=hit,goal=hit,region_set=function(_,h)return {[h.id]=true}end}
        local loads={}
        local planner=world(api,mock,function()return true end,function(z)loads[z]=true;return {data=bytes}end,no,no,function()return "fixture"end)
        local trip=planner.plan(1,3,p(0,1))
        assert(trip and trip[1].a.z==1)
        assert((not not loads[2])==stale,"Incorrect index fallback")
    end
    local ok,err=pcall(function()run(false);run(true)end)
    io.open=original
    assert(ok,err)
end
