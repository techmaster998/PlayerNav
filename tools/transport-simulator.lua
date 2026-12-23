-- Offline simulator using the very same Lua planner as PlayerNav.
-- Run from addon root: lua tools/transport-simulator.lua hp:0 sg:3 5000 50 all
-- profile: all, discounted, none, or path to a PNUNLOCK1 profile.
local reg=assert(loadfile('modules/transport_registry.lua'))()
local net=assert(loadfile('modules/transport_network.lua'))()
local planner=assert(loadfile('modules/transport_planner.lua'))()
local hash=assert(loadfile('modules/gate_routes.lua'))().fingerprint
local function pause()end
local function read(path)
    local f=assert(io.open(path,'rb'));local b=f:read('*a');f:close();return b
end
local start,goal,capGil,capTabs,mode=arg[1],arg[2],tonumber(arg[3]),tonumber(arg[4]),arg[5]
if not start or not goal or not capGil or not capTabs or capGil<0 or capTabs<0 or not mode then
    error('Usage: lua tools/transport-simulator.lua START_ID GOAL_ID GIL_CAP TAB_CAP all|discounted|none|PROFILE.tsv')
end
local registry=assert(reg.read('modules/transport-locations.tsv'))
local graph=assert(net.read('data/transport-network.tsv',registry,hash,hash(read('modules/zone_lines.lua'),pause),
    hash(read('modules/zone_lines_extended.lua'),pause),pause))
local profile={settings={gil=capGil,tabs=capTabs,value=200,tabvalue=20},gil=capGil,tabs=capTabs,unlocks={},discount=mode=='discounted'}
if mode=='all' or mode=='discounted' then
    for _,p in ipairs(registry.list) do profile.unlocks[p.id]='U' end
elseif mode~='none' then
    local f=assert(io.open(mode,'r'));assert(f:read('*l')=='PNUNLOCK1','Invalid profile')
    for line in f:lines() do local id,s=line:match('^(%w+:%d+)\t([UL])$');if id and registry.byId[id] then profile.unlocks[id]=s end end
    f:close()
end
local t=os.clock()
local alternatives=planner.alternatives(graph,start,goal,profile,pause)
for _,kind in ipairs({'fastest','cheapest','balanced'}) do
    local r=alternatives[kind]
    if r.error then print(kind..': '..r.error)
    else
        print(('%s: %.1fs | %dg | %d tabs | %d labels expanded'):format(kind,r.time,r.gil,r.tabs,r.expanded))
        for _,e in ipairs(r.edges) do
            local a,b=graph.nodes[e.from],graph.nodes[e.to]
            print(('  %s: %s (zone %d) -> %s (zone %d)'):format(e.kind,a.location and a.location.name or a.id,a.zone,b.location and b.location.name or b.id,b.zone))
        end
    end
end
print(('Three route searches: %.2f ms CPU (loaded graph; excludes IO/mesh attachment)'):format((os.clock()-t)*1000))
