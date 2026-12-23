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
    assert(not result and why:find('No region%-connected') and count==1)
    assert(loads[2]==1 and loads[104]==1 and not loads[231])
    print("Actual Jugner/Carpenters' Landing: disconnected entrances excluded before movement; inspected each mesh once")
end

-- Exercise the actual parser, fingerprint, lazy correction and fallback.
do
    local original=io.open
    -- Binary data, tails of 1-3 bytes, and multiple hash chunks.
    local bytes=string.rep(string.char(0,255,19,80,254,100,65),5000).."xyz"
    local function hash(data)
        local h=0
        for i=1,#data do h=(h*31+data:byte(i))%2147483647 end
        return h
    end
    local fingerprint=hash(bytes)
    local function fixture(g,opts)
        opts=opts or {}
        local rows={"PNWORLD2","catalog\t"..(opts.catalog or fingerprint)}
        if opts.extended then rows[#rows+1]="extended\t"..opts.extended end
        for z,h in pairs(opts.hashes or {}) do rows[#rows+1]="mesh\t"..z.."\t"..h end
        for _,v in ipairs(opts.rows or {}) do rows[#rows+1]=v end
        local loads,reads,events={},{},{}
        io.open=function(path)
            if path:find('gate-routes/',1,true) and opts.routeRows then
                local routeRows=opts.routeRows;local n=1
                return {read=function()return routeRows[1]end,lines=function()
                    return function()n=n+1;return routeRows[n]end
                end,close=no}
            end
            local n=1
            local z=tonumber(path)
            if z then reads[z]=(reads[z] or 0)+1 end
            return {read=function(_,mode)
                if mode=="*l" then n=2;return rows[1] end
                return (z and opts.meshbytes and opts.meshbytes[z]) or bytes
            end,lines=function() return function() local v=rows[n];n=n+1;return v end end,close=no}
        end
        local api={graph=function()return g end,route=C.route,bind=opts.bind,cost_route=opts.weighted and C.cost_route}
        local function hit(_,m)return {id=m.z}end
        local mock={start=hit,probe=hit,goal=hit,region_set=function(_,h)return {[h.id]=true}end}
        if opts.compressed then mock.read_payload=nav.read_payload end
        if opts.defer then mock.is_compressed=function(path)return path=='2'end end
        local plans={}
        if opts.lazy then
            mock.pair=function(_,a,b)if a and b and a.id==b.id then return a.id,b.id end end
            mock.plan=function(_,a,b,t)plans[#plans+1]=t.x;return{{x=t.x,y=t.y,z=t.z,poly=b}}end
        end
        local planner=world(api,mock,function()return true end,function(z)
            loads[z]=(loads[z] or 0)+1
            return {data=(opts.meshbytes and opts.meshbytes[z]) or bytes}
        end,function(k,msg) events[#events+1]={k,msg} end,no,function(z)return tostring(z)end)
        return planner,loads,reads,events,plans
    end
    local function run()
        -- Persisted costs choose a longer itinerary, while existing
        -- floor/crossing validation continues to govern every candidate.
        local g=graph(edge("c1",1,2,1,1,0,1),edge("c2",2,4,1,1,0,1),
            edge("c3",1,3,1,1,0,1),edge("c4",3,5,1,1,0,1),edge("c5",5,4,1,1,0,1))
        local planner,loads=fixture(g,{weighted=true,hashes={[1]=fingerprint,[2]=fingerprint,[3]=fingerprint,[5]=fingerprint},
            rows={"2\tc1\tc2","3\tc3\tc4","5\tc4\tc5",
                "route\t2\tc1\tc2\t900","route\t3\tc3\tc4\t5","route\t5\tc4\tc5\t5"}})
        local weightedTrip=assert(planner.plan(1,4,p(0,1)))
        assert(#weightedTrip==3 and weightedTrip[1].key=='c3' and not loads[3] and not loads[5])
        -- Weighted preview with an exact Manager corridor skips the
        -- compressed intermediate payload entirely. Missing route files
        -- still fall back to the original strict audit verification.
        local chain=graph(edge('c1',1,2,1,1,0,1),edge('c2',2,3,5,1,0,1))
        local opts={weighted=true,defer=true,lazy=true,hashes={[1]=fingerprint,[2]=fingerprint,[3]=fingerprint},
            rows={'2\tc1\tc2','route\t2\tc1\tc2\t5'},
            routeRows={('PNROUTE1\t2\t%d\t%d\t0'):format(fingerprint,fingerprint),'c1\tc2\t5\t0,0,1\t1,5,0,1'}}
        local planner,loads,reads,events,plans=fixture(chain,opts)
        local preview=assert(planner.plan(1,3,p(0,1),p(2,1)))
        assert(preview[2].cached and preview[2].cached.deferred,'Expected a provisional audited corridor')
        assert(not reads[2] and not loads[2],'Do not inflate the compressed intermediate mesh')
        assert(#plans==2,'Only selected departure and destination paths computed')
        opts.routeRows[2]='invalid corridor'
        planner,loads,reads=fixture(chain,opts)
        assert(planner.plan(1,3,p(0,1),p(2,1)) and reads[2]==1,'Missing corridor must verify live')
        -- Lazy verification must deliver corrected intermediate entry/exit
        -- heights (not just corrections made before C.route clones gates).
        local g=graph(edge("c1",1,2,1,3,0,3),edge("c2",2,3,1,3,0,3),edge("c3",3,4,1,3,0,3))
        local planner,loads,reads,events=fixture(g,{
            hashes={[1]=fingerprint,[2]=fingerprint,[3]=fingerprint,[4]=fingerprint},
            rows={"height\t1\tc1\texit\t1","height\t2\tc1\tentry\t1",
                  "height\t2\tc2\texit\t1","height\t3\tc2\tentry\t1",
                  "height\t3\tc3\texit\t1","height\t4\tc3\tentry\t1",
                  "2\tc1\tc2","3\tc2\tc3"}})
        local trip=assert(planner.plan(1,4,p(0,1),p(0,1)))
        for _,e in ipairs(trip) do assert(e.a.z==1 and e.b.z==1 and e.arrival.z==1,"Lost verified correction") end
        assert(not loads[2] and not loads[3] and loads[1]==1 and loads[4]==1)
        assert(reads[2]==1 and reads[3]==1 and not reads[1] and not reads[4],"Redundant mesh reads")
        assert(g[1][2][1].a.z==3 and g[2][3][1].a.z==3,"Mutated catalog")
        assert(events[#events][1]=='WORLD_STATS')
        assert(not planner.plan(1,4,p(0,2),p(0,1)),"Previous origin reused")
        -- A valid negative pair rejects the shortcut without loading its
        -- geometry. A local detour, not present in the audit, stays usable.
        local localGate=edge("l1",1,5,10,1,0,1);localGate.auto=nil
        g=graph(edge("c1",1,2,1,1,0,1),edge("c2",2,3,1,1,0,1),
            localGate,edge("c3",5,2,1,1,0,1))
        planner,loads,reads=fixture(g,{hashes={[1]=fingerprint,[2]=fingerprint,[5]=fingerprint},
            rows={"2\tc3\tc2"}})
        trip=assert(planner.plan(1,3,p(0,1)))
        assert(#trip==3 and trip[1].key=="l1" and loads[5]==1 and not loads[2])
        -- No audited route: validate the negative fingerprint once and stop,
        -- never silently replace the Manager's rejected crossing with a
        -- less-strict live region-only result.
        g=graph(edge("c1",1,2,1,1,0,1),edge("c2",2,3,1,1,0,1))
        planner,loads,reads=fixture(g,{hashes={[1]=fingerprint,[2]=fingerprint}})
        local failed,reason=planner.plan(1,3,p(0,1))
        assert(not failed and reason:find('Zone 2',1,true))
        assert(reads[2]==1 and not loads[2],"Recomputed a verified negative")
        -- Either a stale positive or stale negative uses the actual mesh.
        for _,positive in ipairs({false,true}) do
            local rows=positive and {"2\tc1\tc2"} or {}
            planner,loads,reads=fixture(g,{hashes={[1]=fingerprint,[2]=0},rows=rows})
            assert(planner.plan(1,3,p(0,1)))
            assert(loads[2]==1 and reads[2]==1,"Stale index did not use live mesh exactly once")
        end
        -- One stale zone should not force valid indexed zones to recompute.
        local chain=graph(edge("c1",1,2,1,1,0,1),edge("c2",2,3,1,1,0,1),edge("c3",3,4,1,1,0,1))
        planner,loads,reads=fixture(chain,{hashes={[1]=fingerprint,[2]=0,[3]=fingerprint},
            rows={"2\tc1\tc2","3\tc2\tc3","height\t2\tc2\texit\t2"}})
        trip=assert(planner.plan(1,4,p(0,1)))
        assert(trip[2].a.z==1 and loads[2]==1 and not loads[3] and reads[3]==1)
        -- Existing PNWorld2 indexes do not certify supplemental gates, but
        -- remain authoritative for the unchanged legacy-only gate pairs.
        local extra=edge("c3",2,3,1,1,0,1);extra.extended=true
        g=graph(edge("c1",1,2,1,1,0,1),extra)
        planner,loads=fixture(g,{hashes={[1]=fingerprint,[2]=fingerprint}})
        trip=assert(planner.plan(1,3,p(0,1)))
        assert(loads[2]==1 and trip[2].extended,"Old index suppressed new gate")
        planner,loads=fixture(g,{hashes={[1]=fingerprint,[2]=fingerprint},extended=fingerprint,
            rows={"2\tc1\tc3"}})
        trip=assert(planner.plan(1,3,p(0,1)))
        assert(not loads[2] and trip[2].extended,"Supplemental audit not used")
        planner,loads=fixture(g,{hashes={[1]=fingerprint,[2]=fingerprint},extended=0})
        assert(planner.plan(1,3,p(0,1)) and loads[2]==1,"Stale supplemental catalog blocked a live check")
        planner,loads=fixture(g,{hashes={[1]=fingerprint,[2]=fingerprint},extended=fingerprint})
        assert(not planner.plan(1,3,p(0,1)) and not loads[2],"Matching supplemental audit rejection ignored")
        g=graph(edge("c1",1,2,1,1,0,1),edge("c2",2,3,1,1,0,1))
        -- Invalid catalog disables the index, including its height data.
        planner,loads,reads=fixture(g,{catalog=0,hashes={[1]=fingerprint,[2]=fingerprint}})
        assert(planner.plan(1,3,p(0,1)) and loads[2]==1 and not reads[2])
        -- Exit trajectory failure must not be treated as a connected gate
        -- merely because the approach floor belongs to the same region.
        planner=fixture(g,{bind=function(_,_,_,e)return e.key~="c2" end})
        assert(not planner.plan(1,3,p(0,1)))
        -- Never apply an implausibly large correction from an index.
        planner=fixture(g,{hashes={[1]=fingerprint},rows={"height\t1\tc1\texit\t9"}})
        trip=assert(planner.plan(1,3,p(0,1)))
        assert(trip[1].a.z==1)
        -- Test chunk/tail sizes independently using actual hash acceptance.
        for n=16380,16388 do
            local mesh=bytes:sub(1,n)
            planner,loads,reads=fixture(g,{hashes={[1]=fingerprint,[2]=hash(mesh)},
                meshbytes={[2]=mesh},rows={"2\tc1\tc2"}})
            assert(planner.plan(1,3,p(0,1)) and not loads[2],"Fingerprint tail failure "..n)
        end
        -- PNC1 stores a different on-disk representation, but the index is
        -- still a certificate of the original PNAV byte sequence.
        local function hex(s)return (s:gsub('..',function(h)return string.char(tonumber(h,16))end))end
        local raw=hex('504e415602000300010000000000000000000000000000000041000000000000000000000000000000410000000003000001000200ffffffffffff04000300000000000000000000000000000000410000000000000000000000000000004100000000000000400000004000000040000103010203020003')
        local compressed=hex('504e433178000000780000003400008016094f5fab504e415602000300010001001f411000018103000001000200ff01003f04000335001100010015400400800103010203020003')
        planner,loads,reads=fixture(g,{compressed=true,hashes={[1]=fingerprint,[2]=hash(raw)},
            meshbytes={[2]=compressed},rows={"2\tc1\tc2"}})
        assert(planner.plan(1,3,p(0,1)) and not loads[2] and reads[2]==1,"Compressed mesh failed legacy fingerprint")
        print("Verified positive/negative index, stale fallback, lazy height corrections, local gates, crossing safety and fingerprint chunks OK")
    end
    local ok,err=pcall(run)
    io.open=original
    assert(ok,err)
end

-- Regression for the actual catalog omission: the ordinary Jeuno-San
-- d'Oria route requires the reciprocal Jugner/La Theine zone line.
do
    local all=C.graph()
    local base=dofile('modules/zone_lines.lua')
    local ext=dofile('modules/zone_lines_extended.lua')
    assert(#ext==28)
    local seen={}
    for i,row in ipairs(base) do
        for _,e in ipairs(all[row[1]][row[2]]) do
            if e.key=='c'..i then seen[i]=true;assert(not e.extended) end
        end
        assert(seen[i],'Base catalog key changed: '..i)
    end
    for i,row in ipairs(ext) do
        local added
        for _,e in ipairs(all[row[1]][row[2]]) do
            if e.key=='c'..(#base+i) then added=e;break end
        end
        assert(added and added.extended and type(added.arrival.z)=='number',"Supplemental reciprocal gate missing")
        assert(C.walk_time(added)>=6 and C.walk_time(added)<=14)
    end
    local installed={[243]=true,[244]=true,[105]=true,[104]=true,[102]=true,[100]=true,[230]=true,[231]=true}
    local route=assert(C.route(243,231,function(z)return installed[z]end,{x=44,y=-69,z=10}))
    assert(#route==6 and route[4].from==104 and route[4].to==102 and route[4].extended)
    assert(C.walk_time(route[4])>6)
    print("Legacy IDs preserved; supplemental reciprocal Jugner-La Theine route restored")
end
