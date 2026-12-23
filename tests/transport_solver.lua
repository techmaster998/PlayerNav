local P=assert(loadfile('modules/transport_planner.lua'))()
local noop=function()end
math.randomseed(91)
local function reference(g,profile,mode)
    local maxGil=math.min(profile.gil,profile.settings.gil);local maxTabs=math.min(profile.tabs,profile.settings.tabs)
    local states,queue={},{}
    local s=profile.settings
    local function objective(t,gil,tabs)
        local cost=gil+tabs*s.tabvalue
        if mode=='fastest' then return t,cost end
        if mode=='cheapest' then return cost,t end
        return t+cost*60/s.value,t
    end
    local function push(id,t,gil,tabs)
        if gil>maxGil or tabs>maxTabs then return end
        local k=id..':'..gil..':'..tabs
        if states[k] and states[k].time<=t then return end
        local l={id=id,time=t,gil=gil,tabs=tabs,key=k};l.score,l.tie=objective(t,gil,tabs)
        states[k]=l;queue[#queue+1]=l
    end
    push('origin',0,0,0)
    while #queue>0 do
        local best=1
        for i=2,#queue do local a,b=queue[i],queue[best];if a.score<b.score or (a.score==b.score and a.tie<b.tie) then best=i end end
        local l=table.remove(queue,best)
        if states[l.key]==l then
            if l.id=='goal' then return l.score,l.tie end
            local n=g.nodes[l.id]
            for _,e in ipairs(g.adj[n.id]) do push(e.to,l.time+e.seconds,l.gil,l.tabs) end
            local p=n.location
            if p and profile.unlocks[p.id]=='U' then
                for _,b in ipairs(g.networks[p.kind]) do
                    if profile.unlocks[b.id]=='U' and (p.zone~=b.zone or (n.x-b.x)^2+(n.y-b.y)^2>100) then
                        for _,price in ipairs(P.price(p,b.location,profile.discount,profile.free) or {}) do
                            push(b.id,l.time+(p.zone==b.zone and 10 or 18),l.gil+price.gil,l.tabs+price.tabs)
                        end
                    end
                end
            end
        end
    end
end
for trial=1,80 do
    local g={nodes={},adj={},networks={hp={},sg={}}};local unlocks={}
    local function add(id,zone,kind,group,x)
        local p=kind and {id=id,kind=kind,zone=zone,group=group,gil=math.random(1,2)*500}
        local n={id=id,zone=zone,x=x,y=0,z=0,location=p};g.nodes[id]=n;g.adj[id]={}
        if p then g.networks[kind][#g.networks[kind]+1]=n;unlocks[id]=math.random(1,5)==1 and '?' or 'U' end
    end
    add('origin',1,nil,0,0);add('goal',4,nil,0,0)
    for i=1,8 do add('hp'..i,math.random(1,4),'hp',math.random(0,2),math.random(0,5)*10) end
    for i=1,4 do add('sg'..i,i,'sg',0,0) end
    for a in pairs(g.nodes) do for b in pairs(g.nodes) do
        if a~=b and math.random(1,5)==1 then g.adj[a][#g.adj[a]+1]={from=a,to=b,kind='walk',seconds=math.random(1,250)} end
    end end
    local profile={settings={gil=math.random(0,4)*500,tabs=math.random(0,2)*50,value=200,tabvalue=20},gil=2000,tabs=100,unlocks=unlocks,
        discount=math.random(1,2)==1,free=math.random(1,5)==1}
    for _,mode in ipairs({'fastest','cheapest','balanced'}) do
        local r=P.plan(g,'origin','goal',profile,mode,noop)
        local score,tie=reference(g,profile,mode)
        if not score then assert(not r,'Reference unreachable trial '..trial)
        else
            assert(r,'Planner unreachable trial '..trial)
            local cost=r.gil+r.tabs*profile.settings.tabvalue
            local a,b
            if mode=='fastest' then a,b=r.time,cost elseif mode=='cheapest' then a,b=cost,r.time else a,b=r.time+cost*60/profile.settings.value,r.time end
            assert(math.abs(a-score)<1e-6 and math.abs(b-tie)<1e-6,('Objective mismatch %d %s: %s %s vs %s %s'):format(trial,mode,a,b,score,tie))
        end
    end
end
print('Transportation shared-hub optimization matches exhaustive reference on 240 randomized mode comparisons')
