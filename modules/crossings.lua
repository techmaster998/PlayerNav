-- Directed walking exits. Only explicit training can add an edge.
local C={}
local path=windower.addon_path..'data/crossings.tsv'
local function copy(m) return {x=m.x,y=m.y,z=m.z} end
local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function valid(e)
    local d=dist(e.a,e.b)
    return e.from>0 and e.to>0 and e.to~=e.from and e.from%1==0 and e.to%1==0
        and d>=1.5 and d<=14 and math.abs(e.a.z-e.b.z)<=2
end
function C.new(z,m,now)
    return {zone=z,phase='learn',name='Walking exit',points={copy(m)},untilTime=now+60}
end
function C.sample(s,m,now)
    local pts=s.points
    local p=pts[#pts]
    local d=dist(m,p)
    if d>3 or math.abs(m.z-p.z)>1.2 or #pts>100 or dist(pts[1],m)>14 then
        return 'Training stopped. Start 4-8 yalms before the exit and walk straight through.'
    end
    if d>=.2 then pts[#pts+1]=copy(m);s.moved=now end
end
function C.save(s,z,now)
    local pts=s.points
    local a,b=pts[1],pts[#pts]
    local e={from=s.zone,to=z,a=a,b=b}
    if not z or not valid(e) or not s.moved or now-s.moved>45 or now>s.untilTime then
        return 'No walking exit recorded. Try again closer to the crossing.'
    end
    local d=dist(a,b)
    local prev=0
    for _,p in ipairs(pts) do
        local x,y=p.x-a.x,p.y-a.y
        local along=(x*(b.x-a.x)+y*(b.y-a.y))/d
        if along<prev-.35 or math.abs(x*(b.y-a.y)-y*(b.x-a.x))/d>.65 then
            return 'Exit too curved. Retry with a straight walk.'
        end
        prev=math.max(prev,along)
    end
    local f=io.open(path,'a')
    if not f then return 'Cannot write data/crossings.tsv.' end
    local ok=f:write(('%d\t%d\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\n'):format(s.zone,z,a.x,a.y,a.z,b.x,b.y,b.z))
    if not f:close() or not ok then return 'Exit save failed.' end
    return ('Learned walking exit %d -> %d (%.1f yalms).'):format(s.zone,z,d)
end
-- Local training overrides a catalog pair. Keep parallel catalog exits separate.
local catalog,extended
function C.graph()
    if not catalog then
        catalog=assert(loadfile(windower.addon_path..'modules/zone_lines.lua'))()
        local loader=loadfile(windower.addon_path..'modules/zone_lines_extended.lua')
        extended=loader and loader() or {}
    end
    local edges,landing={},{}
    local function key(from,to,x,y)
        return ('%d:%d:%.3f:%.3f'):format(from,to,x,y)
    end
    for _,v in ipairs(catalog) do landing[key(v[1],v[2],v[3],v[4])]=v[5] end
    for _,v in ipairs(extended) do landing[key(v[1],v[2],v[3],v[4])]=v[5] end
    local function add(i,v,isExtended)
        local row=edges[v[1]] or {}
        edges[v[1]]=row
        local list=row[v[2]] or {}
        row[v[2]]=list
        list[#list+1]={from=v[1],to=v[2],key='c'..i,auto=true,extended=isExtended,a={x=v[3],y=v[4],z=v[5]},
            b={x=v[6],y=v[7],z=v[5]},arrival={x=v[8],y=v[9],z=landing[key(v[2],v[1],v[8],v[9])]}}
    end
    for i,v in ipairs(catalog) do add(i,v) end
    for i,v in ipairs(extended) do add(#catalog+i,v,true) end
    local original={}
    for from,row in pairs(edges) do
        original[from]={}
        for to,list in pairs(row) do original[from][to]=list end
    end
    local f=io.open(path,'r')
    if f then
        local lineNumber=0
        for line in f:lines() do
            lineNumber=lineNumber+1
            local v={}
            for word in line:gmatch('%S+') do
                local n=tonumber(word)
                if not n or not (math.abs(n)<100000) then v={};break end
                v[#v+1]=n
            end
            if #v==8 then
                local e={from=v[1],to=v[2],key='l'..lineNumber,a={x=v[3],y=v[4],z=v[5]},b={x=v[6],y=v[7],z=v[8]}}
                if valid(e) then
                    edges[e.from]=edges[e.from] or {}
                    -- Recover the catalog landing only for a uniquely nearby
                    -- catalog gate. Never guess a landing for a novel exit.
                    local match
                    for _,old in ipairs(original[e.from] and original[e.from][e.to] or {}) do
                        if old.arrival and dist(old.a,e.a)<=14 and dist(old.b,e.b)<=14 then
                            if match then match=false;break end
                            match=old.arrival
                        end
                    end
                    if match then e.arrival=copy(match) end
                    edges[e.from][e.to]={e}
                end
            end
        end
        f:close()
    end
    return edges
end

local function clone(e)
    return {from=e.from,to=e.to,key=e.key,auto=e.auto,extended=e.extended,a=copy(e.a),b=copy(e.b),
        arrival=e.arrival and copy(e.arrival)}
end

-- Dijkstra over incoming gates, not zones. A stored corridor cost is a
-- static estimate; the caller supplies live endpoint/transition costs.
function C.cost_route(start,goal,has,origin,target,allowed,accept,graph,pause,cost,finishCost)
    local edges=graph or C.graph()
    local frontier={{key='origin',to=start,arrival=origin,cost=0}}
    local nodes={origin=frontier[1]}
    local closed,available={},{}
    local best,bestScore
    local function push(node)
        local i=#frontier+1
        while i>1 do
            local p=math.floor(i/2)
            if frontier[p].cost<=node.cost then break end
            frontier[i]=frontier[p];i=p
        end
        frontier[i]=node
    end
    local function pop()
        local node=frontier[1];local last=table.remove(frontier)
        if #frontier>0 then
            local i=1
            while i*2<=#frontier do
                local j=i*2
                if j<#frontier and frontier[j+1].cost<frontier[j].cost then j=j+1 end
                if last.cost<=frontier[j].cost then break end
                frontier[i]=frontier[j];i=j
            end
            frontier[i]=last
        end
        return node
    end
    while #frontier>0 do
        local prev=pop()
        if bestScore and prev.cost>=bestScore then break end
        if nodes[prev.key]==prev and not closed[prev.key] then
            closed[prev.key]=true
            if prev.edge and prev.to==goal and (not accept or accept(prev.edge)) then
                local score=prev.cost+(finishCost and finishCost(prev.edge) or (target and prev.arrival and dist(prev.arrival,target) or 0))
                if not bestScore or score<bestScore then best,bestScore=prev,score end
            end
            for z,list in pairs(edges[prev.to] or {}) do
                if available[z]==nil then available[z]=not not has(z) end
                if available[z] then
                    for _,e in ipairs(list) do
                        if not closed[e.key] and (not allowed or allowed(prev,e)) then
                            local increment=cost(prev,e)
                            if increment and increment>=0 and increment<math.huge then
                                local total=prev.cost+increment
                                if not nodes[e.key] or total<nodes[e.key].cost then
                                    local node={edge=e,key=e.key,to=z,arrival=e.arrival,cost=total,prev=prev}
                                    nodes[e.key]=node;push(node)
                                end
                            end
                        end
                    end
                end
            end
            if pause then pause() end
        end
    end
    if not best then return end
    local trip={}
    while best.edge do table.insert(trip,1,clone(best.edge));best=best.prev end
    return trip
end

-- Search by incoming gate rather than by zone. Re-entering a zone on a
-- different side can be essential when the zone has disconnected regions.
-- The optional predicates reject only specific arrival/departure pairs and
-- goal arrivals, preserving valid paths via other gates or regions.
function C.route(start,goal,has,origin,target,allowed,accept,graph,pause)
    local edges=graph or C.graph()
    local levels,available={},{}
    local front={{to=start,arrival=origin,cost=0,key='origin'}}
    local depth=0
    while #front>0 do
        depth=depth+1
        local nexts,best,layer={},nil,{}
        local bestScore
        for _,prev in ipairs(front) do
            for z,list in pairs(edges[prev.to] or {}) do
                if available[z]==nil then available[z]=not not has(z) end
                if available[z] then
                    for _,e in ipairs(list) do
                        if (not levels[e.key] or levels[e.key]==depth) and (not allowed or allowed(prev,e)) then
                            levels[e.key]=depth
                            local cost=prev.cost+(prev.arrival and dist(prev.arrival,e.a) or 0)
                            local node=layer[e.key]
                            if not node then
                                node={edge=e,key=e.key,to=z,arrival=e.arrival,cost=cost,prev=prev}
                                layer[e.key]=node;nexts[#nexts+1]=node
                            elseif cost<node.cost then node.cost=cost;node.prev=prev end
                            if z==goal and (not accept or accept(e)) then
                                local score=node.cost+(target and e.arrival and dist(e.arrival,target) or 0)
                                if not bestScore or score<bestScore or (score==bestScore and node.key<best.key) then
                                    best,bestScore=node,score
                                end
                            end
                        end
                    end
                end
            end
            if pause then pause() end
        end
        if best then
            local trip={}
            while best.edge do
                local e=best.edge
                local edge=clone(e)
                if not allowed then
                    local list=edges[e.from][e.to]
                    if #list>1 then
                        edge.alternatives={}
                        for _,other in ipairs(list) do
                            if other~=e then edge.alternatives[#edge.alternatives+1]=clone(other) end
                        end
                    end
                end
                table.insert(trip,1,edge)
                best=best.prev
            end
            return trip
        end
        front=nexts
    end
end

-- Trigger centers are above the ground. Estimate the floor from the paired
-- landing box, then sample actual PNAV heights out to the crossing.
function C.bind(nav,g,start,e,pause,corridor,approach)
    local a=approach or nav.probe(g,e.a,pause)
    local function reject(stage,p,hit,reason)
        reason=reason or (not hit.nearest and 'no mesh coverage' or
            not hit.id and 'height mismatch' or 'separate regions')
        return false,('Exit %d -> %d %s: %s'):format(e.from,e.to,stage,reason),
            nav.report(g,'Probe',p,hit,pause)
    end
    if not start.id then return false,'No matching player floor.' end
    -- The caller has rebuilt every portal of this corridor on the current
    -- mesh. It is already a positive proof of start-to-approach connectivity.
    local certified=a.id and corridor and #corridor>0 and
        corridor[#corridor].poly==start.id and corridor[1].poly==a.id
    if not certified and not nav.pair(g,start,a,pause) then return reject('approach',e.a,a) end
    local n=math.ceil(dist(e.a,e.b)/.6)
    local h=a.z
    local heights={h}
    for i=1,n do
        local t=i/n
        local p={x=e.a.x+(e.b.x-e.a.x)*t,y=e.a.y+(e.b.y-e.a.y)*t,z=h}
        local hit=nav.probe(g,p,pause)
        if not (certified and nav.near_connected and nav.near_connected(g,a.id,hit.id,pause))
            and not nav.pair(g,a,hit,pause) then
            return reject(('sample %d/%d'):format(i,n),p,hit)
        end
        if math.abs(hit.z-h)>.75 then
            return reject(('sample %d/%d'):format(i,n),p,hit,'step exceeds 0.75y')
        end
        -- The baked walkable surface and local height steps constrain
        -- the traversal. A long continuous incline may change more than 2y.
        h=hit.z
        heights[i+1]=h
    end
    e.a.z=a.z;e.b.z=h;e.heights=heights
    return true
end
-- Longer catalog gates still use bounded, progress-checked crossing mode.
-- The training limit remains unchanged for recorded local gates.
function C.walk_time(e)
    if not e.extended then return 6 end
    return math.min(14,math.max(6,dist(e.a,e.b)/3+2))
end
function C.steer(e,m)
    local a,b=e.a,e.b
    local d=dist(a,b)
    local dx,dy=(b.x-a.x)/d,(b.y-a.y)/d
    local x,y=m.x-a.x,m.y-a.y
    local along=x*dx+y*dy
    local lateral=x*dy-y*dx
    local t=math.max(0,math.min(1,along/d))
    local expected=a.z+(b.z-a.z)*t
    if e.heights then
        local pos=t*(#e.heights-1)
        local i=math.min(#e.heights-1,math.floor(pos)+1)
        expected=e.heights[i]+(e.heights[i+1]-e.heights[i])*(pos-(i-1))
    end
    if math.abs(lateral)>1.1 or along< -1 or along>d+1.6 or
        math.abs(m.z-expected)>1.25 then return end
    return dx*math.max(1,d-along)-lateral*dy,dy*math.max(1,d-along)+lateral*dx,along
end
return C
