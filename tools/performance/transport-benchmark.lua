-- Deterministic synthetic network; not a measurement of retail geometry or
-- route preview load. Use matching real graph in transport-simulator.lua.
local reg=assert(loadfile('modules/transport_registry.lua'))().read('modules/transport-locations.tsv')
local plan=assert(loadfile('modules/transport_planner.lua'))()
local g={nodes={},adj={},networks={hp={},sg={}}}
local function node(id,z,x,y,loc)
    local n={id=id,zone=z,x=x,y=y,z=0,location=loc}
    g.nodes[id]=n;g.adj[id]={}
    if loc then g.networks[loc.kind][#g.networks[loc.kind]+1]=n end
end
local function edge(a,b,c)
    g.adj[a][#g.adj[a]+1]={from=a,to=b,kind='walk',seconds=c}
end
local unlocked={}
for _,p in ipairs(reg.list) do node(p.id,p.zone,p.x,p.y,p);unlocked[p.id]='U' end
for z=1,195 do
    for k=1,4 do node('g'..z..':'..k,z,k*100,k*20) end
    for k=1,4 do
        local a='g'..z..':'..k
        for j=1,4 do if j~=k then edge(a,'g'..z..':'..j,30+math.abs(k-j)*10) end end
        if z<195 then edge(a,'g'..(z+1)..':'..k,45) end
        if z>1 then edge(a,'g'..(z-1)..':'..k,45) end
    end
end
for _,p in ipairs(reg.list) do
    local z=(p.zone-1)%195+1
    edge(p.id,'g'..z..':1',20);edge('g'..z..':1',p.id,20)
end
local profile={settings={gil=5000,tabs=50,value=200,tabvalue=20},gil=5000,tabs=50,discount=true,unlocks=unlocked}
local times={};local last
for i=1,10 do
    local t=os.clock();last=plan.alternatives(g,'g1:1','g195:4',profile,function()end)
    times[i]=(os.clock()-t)*1000
end
table.sort(times)
print(('Transport synthetic: %d nodes, 219 locations, all modes median %.2f ms (min %.2f / max %.2f)'):format(999,times[5],times[1],times[10]))
for _,mode in ipairs({'fastest','cheapest','balanced'}) do local r=last[mode];assert(not r.error,r.error);print(('%s %.1fs, %dg / %dt, %d labels'):format(mode,r.time,r.gil,r.tabs,r.expanded)) end
