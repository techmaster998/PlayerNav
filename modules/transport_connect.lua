-- Connect arbitrary marks to the precomputed endpoint graph using two live
-- mesh loads at most. Every endpoint attachment is an actual mesh corridor.
return function(graph,nav,load,zoneFile,start,goal,pause,speed)
    local function present(z) return zoneFile(z)~=nil end
    local banned={}
    for z in pairs(graph.meshes) do if not present(z) then banned[z]=true end;pause() end
    -- Filter missing meshes before search. Do not mutate a shared graph or
    -- lose cached data; the graph instance belongs to this preview.
    for id,n in pairs(graph.nodes) do
        if banned[n.zone] then graph.nodes[id]=nil;graph.adj[id]=nil end
    end
    for _,row in pairs(graph.adj) do
        for i=#row,1,-1 do if not graph.nodes[row[i].to] then table.remove(row,i) end end
    end
    for _,row in pairs(graph.networks) do
        for i=#row,1,-1 do if not graph.nodes[row[i].id] then table.remove(row,i) end end
    end
    local function copy(id,p) return {id=id,kind='point',zone=p.zone,x=p.x,y=p.y,z=p.z,name=p.name} end
    graph.nodes.origin=copy('origin',start);graph.adj.origin={}
    graph.nodes.goal=copy('goal',goal);graph.adj.goal={}
    local function connect(mesh,a,b)
        local first,last=nav.start(mesh,a,pause),nav.goal(mesh,b,pause)
        if not first or not last or not first.id or not last.id or last.approach then return end
        local x,y=nav.pair(mesh,first,last,pause)
        if not x then return end
        local r=nav.plan(mesh,x,y,b,pause)
        if not r then return end
        local total,prev=0,a
        for i=#r,1,-1 do local q=r[i];total=total+math.sqrt((q.x-prev.x)^2+(q.y-prev.y)^2);prev=q;if i%64==0 then pause() end end
        return total
    end
    local a=load(start.zone,pause)
    if not a then return nil,'Current mesh unavailable.' end
    local startHash=nav.route_hash(a,pause)
    -- Zones that only extra warps reach are not in the Manager graph.
    if graph.meshes[start.zone] and graph.meshes[start.zone]~=startHash then return nil,'Current mesh changed; rebuild transportation graph.' end
    for _,n in ipairs(graph.zones[start.zone] or {}) do
        if graph.nodes[n.id] and (n.location or n.kind=='exit') then
            local d=connect(a,start,n)
            if d then graph.adj.origin[#graph.adj.origin+1]={from='origin',to=n.id,kind='walk',cost=d} end
        end
        pause()
    end
    if start.zone==goal.zone and not goal.zoneOnly then
        local d=connect(a,start,goal)
        if d then graph.adj.origin[#graph.adj.origin+1]={from='origin',to='goal',kind='walk',cost=d} end
    end
    if goal.zoneOnly then
        for _,n in ipairs(graph.zones[goal.zone] or {}) do
            if graph.nodes[n.id] and (n.location or n.kind=='entry') then
                graph.adj[n.id][#graph.adj[n.id]+1]={from=n.id,to='goal',kind='walk',cost=0}
            end
            pause()
        end
        return graph
    end
    local b=start.zone==goal.zone and a or load(goal.zone,pause)
    if not b then return nil,'Destination mesh unavailable.' end
    if graph.meshes[goal.zone] and graph.meshes[goal.zone]~=nav.route_hash(b,pause) then return nil,'Destination mesh changed; rebuild transportation graph.' end
    for _,n in ipairs(graph.zones[goal.zone] or {}) do
        if graph.nodes[n.id] and (n.location or n.kind=='entry') then
            local d=connect(b,n,goal)
            if d then graph.adj[n.id][#graph.adj[n.id]+1]={from=n.id,to='goal',kind='walk',cost=d} end
        end
        pause()
    end
    return graph
end
