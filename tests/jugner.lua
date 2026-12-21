-- Real catalog coordinates, synthetic floor. No installed zone files needed.
local events,now,messages={},0,{}
local m={x=584.03,y=559.42,z=-5.52}
local function byte(n) return string.char(n%256,math.floor(n/256)) end
-- IEEE 754 little endian: 580, 588, 552, 568, -6.
local function vertex(x,y) return byte(0)..byte(x)..byte(0)..byte(y)..byte(0)..byte(0xc0c0) end
local floor='PNAV'..byte(1)..byte(4)..byte(1)..
    vertex(0x4411,0x440a)..vertex(0x4413,0x440a)..vertex(0x4413,0x440e)..vertex(0x4411,0x440e)..
    string.char(4)..byte(0)..byte(1)..byte(2)..byte(3)..string.rep(string.char(255),8)
local open=io.open
io.open=function(path)
    if path=='./data/104.pnav' or path=='./data/105.pnav' then
        return {read=function() return floor end,close=function() end}
    end
end
package.loaded.resources={zones={[104]={en='Jugner Forest'},[105]={en='Batallia Downs'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f)events[k]=f end,
    add_to_chat=function(_,s)messages[#messages+1]=s end,
    ffxi={get_info=function()return {zone=104}end,get_player=function()return {status=0}end,
    get_mob_by_target=function()return m end,run=function(x)assert(not x,'Unexpected movement')end}}
dofile('PlayerNav.lua')
for _,cmd in ipairs({'route','travel'}) do
    messages={}
    events['addon command'](cmd,'105')
    for i=1,5 do now=now+.06;events.prerender() end
    local log=table.concat(messages,'\n')
    assert(log:find('No validated walking exit',1,true),log)
end
io.open=open
print('Jugner exit rejection OK')
local C=dofile('modules/crossings.lua')
local function yes() return true end
-- Detailed gate diagnostics are no longer echoed to chat. Exercise the
-- actual binder on the same fixture so the coordinates remain covered.
local actual=dofile('modules/pnav.lua')
local tmp=os.tmpname()
local out=assert(io.open(tmp,'wb'));out:write(floor);out:close()
local sample=assert(actual.load(tmp,yes));os.remove(tmp)
local accepted,why,probe=C.bind(actual,sample,actual.start(sample,m,yes),C.route(104,105,yes,m)[1],yes)
assert(not accepted and why:find('sample 8/14: no mesh coverage',1,true),why)
assert(probe:find('Probe 588.55',1,true),probe)
local function check(miss,reason)
    local edge=C.route(104,105,yes,m)[1]
    local count=0
    local nav={report=function()return 'probe' end,
        pair=function(_,a,b)return a.id==b.id end,
        probe=function()
            count=count+1
            if count==2 then return miss end
            return {nearest=1,id=1,z=-6}
        end}
    local ok,msg=C.bind(nav,{},{id=1},edge,yes)
    assert(not ok and msg:find(reason,1,true),msg)
    assert(edge.a.z==-5.976)
end
check({nearest=1,z=-3},'height mismatch')
check({nearest=2,id=2,z=-6},'separate regions')
check({nearest=1,id=1,z=-5},'step exceeds')
print('Height and region diagnostics OK')
-- Nonlinear continuous slope with >2y total height change. Runtime
-- steering must follow the same sampled surface, including switchbacks in Z.
local edge=C.route(104,105,yes,m)[1]
local count=0
local nav={report=function()return 'probe' end,
    pair=function(_,a,b)return a.id==b.id end,
    probe=function()
        count=count+1
        return {nearest=1,id=1,z=-6+math.min(count-1,7)*.5}
    end}
assert(C.bind(nav,{},{id=1},edge,yes))
assert(#edge.heights==15 and edge.b.z-edge.a.z==3.5)
local midpoint={x=(edge.a.x+edge.b.x)/2,y=(edge.a.y+edge.b.y)/2,z=edge.heights[8]}
assert(C.steer(edge,midpoint))
midpoint.z=midpoint.z+2
assert(not C.steer(edge,midpoint))
print('Continuous slope and sampled steering OK')
-- Optional regression against the user's real export. No zone data in Git.
if arg[1] then
    nav=dofile('modules/pnav.lua')
    local mesh=assert(nav.load(arg[1],yes))
    local start=nav.start(mesh,m,yes)
    -- Reuse actual catalog approach/trigger positions.
    edge=C.route(104,105,yes,m)[1]
    local ok,why=C.bind(nav,mesh,start,edge,yes)
    assert(ok,why)
    assert(math.abs(edge.b.z-edge.a.z)>2 and math.abs(edge.b.z-edge.a.z)<2.1)
    for i,h in ipairs(edge.heights) do
        local t=(i-1)/(#edge.heights-1)
        local p={x=edge.a.x+(edge.b.x-edge.a.x)*t,y=edge.a.y+(edge.b.y-edge.a.y)*t,z=h}
        assert(C.steer(edge,p),'Actual floor rejected during crossing')
    end
    local b=nav.goal(mesh,edge.a,yes)
    local first,goal=nav.pair(mesh,start,b,yes)
    local route=assert(nav.plan(mesh,first,goal,edge.a,yes))
    for _,target in ipairs({2,190,149}) do
        edge=C.route(104,target,yes,m)[1]
        ok,why=C.bind(nav,mesh,start,edge,yes)
        assert(not ok and why:find('separate regions',1,true),why)
        for _,other in ipairs(edge.alternatives or {}) do
            ok,why=C.bind(nav,mesh,start,other,yes)
            assert(not ok and why:find('separate regions',1,true),why)
        end
    end
    print('Actual Jugner mesh: Batallia path passed, disconnected exits rejected')
end
