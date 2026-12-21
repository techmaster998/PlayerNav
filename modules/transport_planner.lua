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
                local time=e.seconds or (e.kind=='walk' and e.cost/(profile.speed and profile.speed(node.zone) or 5) or e.cost)
                add(l,e,time,0,0)
            end
            local p=node.location
            if p and profile.unlocks[p.id]=='U' and not profile.disableWarps then
                for _,target in ipairs(graph.networks[p.kind] or {}) do
                    local b=target.location
                    if b and profile.unlocks[b.id]=='U' and not (profile.blocked and (profile.blocked[p.id] or profile.blocked[b.id])) then
                        local prices=M.price(p,b,profile.discount,profile.free)
                        if prices then
                            -- No hard-coded raw movement packet; same-zone HP arrivals
                            -- are allowed only when visibly distinct locations.
                            local separate=p.zone~=b.zone or (node.x-target.x)^2+(node.y-target.y)^2>100
                            if separate then for _,price in ipairs(prices) do
                                local time=p.zone==b.zone and 10 or 18
                                add(l,{from=l.id,to=target.id,kind=p.kind,gil=price.gil,tabs=price.tabs,seconds=time},time,price.gil,price.tabs)
                            end end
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
function M.legs(plan,graph)
    local result={}
    for _,e in ipairs(plan.edges) do
        if e.kind=='hp' or e.kind=='sg' then
            result[#result+1]={kind='walk',target=graph.nodes[e.from]}
            result[#result+1]={kind=e.kind,source=graph.nodes[e.from],target=graph.nodes[e.to],gil=e.gil,tabs=e.tabs}
        end
    end
    if #plan.edges>0 then result[#result+1]={kind='walk',target=graph.nodes[plan.edges[#plan.edges].to]} end
    return result
end
return M
