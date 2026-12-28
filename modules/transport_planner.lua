-- Resource-constrained shortest path. Labels are Pareto-pruned by (time,gil,tabs);
-- a faster but expensive prefix cannot erase a slower affordable prefix.
local M={}
local function valid(n) return type(n)=='number' and n==n and n>=0 and n<1e9 end
function M.price(a,b,discount,free)
    if not a or not b or a.kind~=b.kind or a.id==b.id then return end
    if a.kind=='hp' then
        local gil=a.group>0 and a.group==b.group and 0 or b.gil
        return {{gil=discount and gil/5 or gil,tabs=0}}
    elseif a.kind=='sg' and a.zone~=b.zone then
        if free then return {{gil=0,tabs=0}} end
        return {{gil=discount and 200 or 1000,tabs=0},{gil=0,tabs=discount and 10 or 50}}
    end
end
local function dominates(a,b) return a.time<=b.time and a.gil<=b.gil and a.tabs<=b.tabs end
function M.plan(graph,source,goal,profile,mode,pause)
    local s=profile.settings
    if not (mode=='fastest' or mode=='cheapest' or mode=='balanced') or not graph.nodes[source] or not graph.nodes[goal] then return nil,'Invalid route request.' end
    local maxGil=math.min(s.gil,profile.gil or 0);local maxTabs=math.min(s.tabs,profile.tabs or 0)
    local value=math.max(1,s.value or 200);local tabvalue=s.tabvalue or 20
    local function score(l)
        if mode=='fastest' then return l.time,l.gil+l.tabs*tabvalue end
        if mode=='cheapest' then return l.gil+l.tabs*tabvalue,l.time end
        return l.time+(l.gil+l.tabs*tabvalue)*60/value,l.time
    end
    local function less(a,b)
        if a.score~=b.score then return a.score<b.score end
        if a.tie~=b.tie then return a.tie<b.tie end
        return a.order<b.order
    end
    local queue,labels={},{};local serial,expanded=0,0
    local function push(l)
        local row=labels[l.id] or {};labels[l.id]=row
        for _,old in ipairs(row) do if not old.dead and dominates(old,l) then return end end
        local keep={}
        for _,old in ipairs(row) do if not old.dead then
            if dominates(l,old) then old.dead=true else keep[#keep+1]=old end
        end end
        keep[#keep+1]=l;labels[l.id]=keep
        serial=serial+1;l.order=serial;l.score,l.tie=score(l)
        local i=#queue+1
        while i>1 do local p=math.floor(i/2);if not less(l,queue[p]) then break end;queue[i]=queue[p];i=p end
        queue[i]=l
    end
    local function pop()
        local q=queue[1];local last=table.remove(queue)
        if #queue>0 then
            local i=1
            while 2*i<=#queue do
                local j=2*i;if j<#queue and less(queue[j+1],queue[j]) then j=j+1 end
                if not less(queue[j],last) then break end;queue[i]=queue[j];i=j
            end
            queue[i]=last
        end
        return q
    end
    local function add(l,e,time,gil,tabs)
        if not valid(time) or not valid(gil) or not valid(tabs) then return end
        local g,t=l.gil+gil,l.tabs+tabs
        if g<=maxGil and t<=maxTabs then
            push({id=e.to,time=l.time+time,gil=g,tabs=t,previous=l,edge=e})
        end
    end
    -- A paid cross-zone warp has a destination-dependent price, not an
    -- origin-dependent price. Keep a Pareto frontier for that shared hub.
    -- For a dominated source, still expand destinations in the dominating
    -- source's zone (that source could not cross-zone warp to its own zone).
    local hubs,netZones,groups={},{hp={},sg={}},{ }
    for kind,network in pairs(graph.networks or {}) do
        for _,n in ipairs(network) do
            local p=n.location
            local row=netZones[kind][n.zone] or {};netZones[kind][n.zone]=row;row[#row+1]=n
            if kind=='hp' and p.group>0 then local g=groups[p.group] or {};groups[p.group]=g;g[#g+1]=n end
        end
    end
    local function eligible(n)
        return n.location and profile.unlocks[n.id]=='U' and not (profile.blocked and profile.blocked[n.id])
    end
    local function warp(l,node,target,time,gil,tabs)
        if not eligible(target) then return end
        add(l,{from=l.id,to=target.id,kind=node.location.kind,gil=gil,tabs=tabs,seconds=time},time,gil,tabs)
    end
    local function hub(l,node,key,targets,group)
        local pool=hubs[key] or {};hubs[key]=pool
        local old
        for _,v in ipairs(pool) do if dominates(v,l) then old=v;break end end
        if old then
            if old.zone==node.zone then return end
            targets=netZones[node.location.kind][old.zone] or {}
        else
            local row={}
            for _,v in ipairs(pool) do if not dominates(l,v) then row[#row+1]=v end end
            row[#row+1]={time=l.time,gil=l.gil,tabs=l.tabs,zone=node.zone};hubs[key]=row
        end
        for _,target in ipairs(targets or {}) do
            if target.zone~=node.zone and (not group or target.location.group==group) and eligible(target) then
                if node.kind=='hp' or node.location.kind=='hp' then
                    local price=group and 0 or target.location.gil
                    warp(l,node,target,18,profile.discount and price/5 or price,0)
                elseif profile.free then warp(l,node,target,18,0,0)
                else
                    warp(l,node,target,18,profile.discount and 200 or 1000,0)
                    warp(l,node,target,18,0,profile.discount and 10 or 50)
                end
            end
        end
    end
    push({id=source,time=0,gil=0,tabs=0})
    while #queue>0 do
        local l=pop()
        if not l.dead then
            expanded=expanded+1
            if l.id==goal then
                local result={mode=mode,time=l.time,gil=l.gil,tabs=l.tabs,edges={},expanded=expanded}
                while l.edge do result.edges[#result.edges+1]=l.edge;l=l.previous end
                local r=result.edges;for i=1,math.floor(#r/2) do r[i],r[#r-i+1]=r[#r-i+1],r[i] end
                return result
            end
            if expanded>50000 or serial>150000 then return nil,'Transportation search budget exceeded; reduce spending limits.' end
            local node=graph.nodes[l.id]
            for _,e in ipairs(graph.adj[l.id] or {}) do
                local time=e.seconds or (e.kind=='walk' and e.cost/(profile.speed and profile.speed(node.zone) or 4.5) or e.cost)
                add(l,e,time,0,0)
            end
            local p=node.location
            if p and graph.networks and graph.networks[p.kind] and eligible(node) and not profile.disableWarps then
                hub(l,node,p.kind,graph.networks[p.kind] or {})
                if p.kind=='hp' then
                    if p.group>0 then hub(l,node,'group:'..p.group,groups[p.group],p.group) end
                    for _,target in ipairs(netZones.hp[node.zone] or {}) do
                        if target.id~=node.id and (node.x-target.x)^2+(node.y-target.y)^2>100 and eligible(target) then
                            local prices=M.price(p,target.location,profile.discount)
                            for _,price in ipairs(prices or {}) do warp(l,node,target,10,price.gil,price.tabs) end
                        end
                    end
                end
            end
            if expanded%16==0 then pause() end
        end
    end
    return nil,'No route within known unlocks and spending limits.'
end
function M.alternatives(graph,source,goal,profile,pause)
    local results={}
    for _,mode in ipairs({'fastest','cheapest','balanced'}) do
        local plan,why=M.plan(graph,source,goal,profile,mode,pause)
        results[mode]=plan or {mode=mode,error=why}
    end
    return results
end
-- Compress walking graph links into live walking tasks around warp handoffs.
function M.legs(plan,graph,profile)
    local result={}
    local seconds=0
    for _,e in ipairs(plan.edges) do
        if e.kind~='walk' and e.kind~='cross' then
            result[#result+1]={kind='walk',target=graph.nodes[e.from],seconds=seconds}
            result[#result+1]={kind=e.kind,source=graph.nodes[e.from],target=graph.nodes[e.to],gil=e.gil or 0,tabs=e.tabs or 0,extra=e.extra,seconds=e.seconds or 0}
            seconds=0
        else
            seconds=seconds+(e.seconds or (e.kind=='walk' and e.cost/(profile and profile.speed and profile.speed(graph.nodes[e.from].zone) or 4.5) or e.cost or 0))
        end
    end
    -- A Unity or Escha arrival is a destination in itself; its exact landing is
    -- approximate, so do not walk to it when nothing follows.
    local last=plan.edges[#plan.edges]
    local there=last and last.extra and graph.nodes[last.to].location.landed
    if last and not there then result[#result+1]={kind='walk',target=graph.nodes[plan.edges[#plan.edges].to],seconds=seconds} end
    return result
end
return M
