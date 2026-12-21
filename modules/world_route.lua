-- Plan a journey using the Manager's audited gate connectivity. The live
-- follower still binds every actual crossing to the current walkable mesh.
return function(exits,nav,has,load,notice,pause,meshfile,mountPolicy)
    local preferred,hashes,heights={},{},{}
    local catalogHash,extendedHash
    local routeCosts={}
    local moduleDir=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or 'modules/'
    local gateRoutes=assert(loadfile(moduleDir..'gate_routes.lua'))()
    local endpoints=assert(loadfile(moduleDir..'endpoint_routes.lua'))()
    local function fingerprint(data) return gateRoutes.fingerprint(data,pause) end
    local f=windower and io.open(windower.addon_path..'data/world-index.tsv','r')
    if f then
        if (f:read('*l') or ''):match('^PNWORLD2%s*$') then
            for line in f:lines() do
                local hz,he,hk,hv=line:match('^height%s+(%d+)%s+(c%d+)%s+(%a+)%s+(%S+)%s*$')
                local h=tonumber(hv)
                if hz and h and math.abs(h)<100000 and (hk=='entry' or hk=='exit') then
                    hz=tonumber(hz)
                    heights[hz]=heights[hz] or {}
                    heights[hz][he..':'..hk]=h
                end
                local cz=line:match('^catalog%s+(%d+)%s*$')
                if cz then catalogHash=tonumber(cz) end
                local ex=line:match('^extended%s+(%d+)%s*$')
                if ex then extendedHash=tonumber(ex) end
                local mz,mh=line:match('^mesh%s+(%d+)%s+(%d+)%s*$')
                if mz then hashes[tonumber(mz)]=tonumber(mh) end
                local rz,ra,rb,rc=line:match('^route%s+(%d+)%s+(c%d+)%s+(c%d+)%s+(%S+)%s*$')
                local cost=tonumber(rc)
                if rz and cost and cost>=0 and cost<10000000 then routeCosts[rz..':'..ra..':'..rb]=cost end
                local z,a,b=line:match('^(%d+)%s+(c%d+)%s+(c%d+)%s*$')
                if z then preferred[z..':'..a..':'..b]=true end
            end
        end
        f:close()
    end
    local catalogValid=false
    if catalogHash and next(hashes) then
        local cf=io.open(windower.addon_path..'modules/zone_lines.lua','rb')
        if cf then
            local bytes=cf:read('*a');cf:close()
            catalogValid=bytes and fingerprint(bytes)==catalogHash
        end
    end
    local extendedValid=false
    if catalogValid and extendedHash then
        local ef=io.open(windower.addon_path..'modules/zone_lines_extended.lua','rb')
        if ef then
            local bytes=ef:read('*a');ef:close()
            extendedValid=bytes and fingerprint(bytes)==extendedHash
        end
    end
    local M={}
    function M.plan(start,goal,origin,dest)
        -- Coordinates, available files, and certificates belong to this
        -- journey, never to a previous plan or a mutable catalog.
        local graph=exits.graph()
        local incoming,summaries,available,checked={},{},{},{}
        local deferred,prepared={},{}
        local denied,deniedGoal={},{}
        local checks,live,accepted,rejected,stale=0,0,0,0,0
        local lastBlock
        local prefer=catalogValid
        local weighted=catalogValid and next(routeCosts)~=nil and exits.cost_route~=nil
        for _,row in pairs(graph) do
            for z,list in pairs(row) do
                incoming[z]=incoming[z] or {}
                for _,edge in ipairs(list) do incoming[z][#incoming[z]+1]=edge end
            end
        end
        local function installed(z)
            if available[z]==nil then available[z]=not not has(z) end
            return available[z]
        end
        local function verify(z,data,knownHash)
            if not catalogValid or not hashes[z] then return false end
            -- Loaded geometry can be checked directly; never read it twice
            -- just to correct its gates. Recheck if it was verified from disk.
            if checked[z]==false or (checked[z]~=nil and data==nil) then return checked[z] end
            notice('WORLD_INDEX',('Verifying mesh for zone %d.'):format(z))
            if not data and meshfile then
                local path=meshfile(z)
                if path and nav.read_payload then
                    -- Keep pause/yield outside pcall on Lua 5.1. Invalid
                    -- compressed geometry is rejected by the normal loader.
                    data=nav.read_payload(path,pause)
                else
                    local file=path and io.open(path,'rb')
                    if file then data=file:read(64000001);file:close() end
                end
            end
            local valid=data and #data<=64000000 and (knownHash or fingerprint(data))==hashes[z] or false
            checks=checks+1
            if not valid and checked[z]~=false then stale=stale+1 end
            checked[z]=valid;deferred[z]=nil
            notice('WORLD_INDEX',('Zone %d fingerprint %s (%d bytes).'):format(z,valid and 'matched' or 'mismatch; using live connectivity',data and #data or 0))
            return valid
        end
        local function correction(z,e,kind,p)
            if not p or not e.auto or (e.extended and not extendedValid) or not (checked[z] or deferred[z]) or not heights[z] then return p end
            local h=heights[z][e.key..':'..kind]
            if not h or type(p.z)~='number' or math.abs(h-p.z)>3.0001 then return p end
            return {x=p.x,y=p.y,z=h}
        end
        local function corrected(e)
            local a=correction(e.from,e,'exit',e.a)
            local b=correction(e.from,e,'exit',e.b)
            local arrival=correction(e.to,e,'entry',e.arrival)
            -- Independent points: binding/steering may modify a returned edge.
            local function copy(p) return p and {x=p.x,y=p.y,z=p.z} end
            return {from=e.from,to=e.to,key=e.key,auto=e.auto,extended=e.extended,a=copy(a),b=copy(b),arrival=copy(arrival)}
        end
        local function audited(prev,e)
            local edge=prev and (prev.edge or prev)
            return catalogValid and hashes[e.from] and edge and edge.auto and e.auto
                and (extendedValid or (not edge.extended and not e.extended))
        end
        local function indexed(prev,e)
            return preferred[e.from..':'..prev.key..':'..e.key]
        end
        local function routeCost(prev,e)
            if audited(prev,e) and checked[e.from]~=false and indexed(prev,e) then
                return routeCosts[e.from..':'..prev.key..':'..e.key]
            end
        end
        local function d(a,b)
            return a and b and math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) or 0
        end
        local factors={}
        local function zoneFactor(z)
            if not factors[z] then factors[z]=mountPolicy and mountPolicy(z) and (1/1.8) or 1 end
            return factors[z]
        end
        local function liveCost(prev,e)
            -- Scale a zone load/settle allowance into walking yalms.
            -- Unknown legs use straight-line estimates until live validation.
            return ((prev.key=='origin' and summaries[start] and summaries[start].startCosts[e.key] or routeCost(prev,e) or d(prev.arrival,e.a))+d(e.a,e.b))*zoneFactor(e.from)+60
        end
        local function overlap(a,b)
            for r in pairs(a or {}) do if b and b[r] then return true end end
            return false
        end
        local function regions(g,p,kind)
            if not p or type(p.z)~='number' then return {} end
            local hit=nav[kind](g,p,pause)
            return nav.region_set(g,hit,pause),hit
        end
        -- A published exact corridor has the Manager's source fingerprint,
        -- catalog and endpoints. For compressed future zones, use it as a
        -- provisional plan instead of inflating the whole mesh just to hash
        -- it. The live follower validates the hash, polygons and exit on entry.
        local function staticFuture(prev,e)
            if not weighted or not nav.is_compressed or not meshfile or checked[e.from]~=nil or summaries[e.from] then return end
            local cost=routeCost(prev,e)
            if not cost then return end
            local key=e.from..':'..prev.key..':'..e.key
            if prepared[key]~=nil then return prepared[key] or nil end
            local path=meshfile(e.from)
            if not path or not nav.is_compressed(path) then prepared[key]=false;return end
            local was=deferred[e.from];deferred[e.from]=true
            local origin=correction(e.from,prev,'entry',prev.arrival)
            local goal=correction(e.from,e,'exit',e.a)
            local cached=gateRoutes.load(windower.addon_path..'data/',e.from,hashes[e.from],
                catalogHash,extendedHash,prev.key,e.key,cost,origin,goal,pause)
            if not cached or (nav.route_blocked and nav.route_blocked(cached.hash,cached.route,pause)) then
                deferred[e.from]=was;prepared[key]=false;return
            end
            cached.deferred=true;prepared[key]=cached
            return cached
        end
        local function endpointPath(g,a,b,origin,target,budget)
            if not weighted or not nav.pair or not nav.plan or not a or not b or not origin or not target then return end
            local first,last=nav.pair(g,a,b,pause)
            if not first then return end
            local route=nav.plan(g,first,last,b.approach or target,pause)
            if not route then return end
            local prev=origin;local cost=0
            for i=#route,1,-1 do cost=cost+d(prev,route[i]);prev=route[i];if i%64==0 then pause() end end
            local saved
            if #route<=8191 and #route<=budget.left and g.data then
                budget.left=budget.left-#route
                if not g.routeFingerprint then g.routeFingerprint=fingerprint(g.data) end
                saved={route=route,origin=origin,distance=cost,hash=g.routeFingerprint,live=true}
            end
            return cost,saved
        end
        local function summary(z,full)
            if summaries[z] and (not full or not summaries[z].fast) then return summaries[z] end
            if z==goal and z~=start and dest and weighted and meshfile and not full and catalogValid and hashes[z] then
                local file=meshfile(z)
                local prefix=windower.addon_path..('data/endpoint-routes/%d-%d-%d-%d'):format(z,hashes[z],catalogHash,extendedHash or 0)
                local index=file and endpoints.open(prefix,file,hashes[z],dest,pause)
                if index then
                    deferred[z]=true
                    local s={fast=true,goal={[1]=true},entry={},exit={},goalCosts={},goalPaths={},unknown={}}
                    for _,edge in ipairs(incoming[z] or {}) do
                        if installed(edge.from) then
                            local arrival=correction(z,edge,'entry',edge.arrival)
                            local cached
                            if edge.auto and (not edge.extended or extendedValid) then cached=endpoints.path(index,edge.key,arrival,pause) end
                            if cached and nav.route_blocked and nav.route_blocked(cached.hash,cached.route,pause) then cached=nil end
                            if cached then
                                s.entry[edge.key]={[1]=true};s.goalCosts[edge.key]=cached.distance;s.goalPaths[edge.key]=cached
                            elseif cached==nil then
                                -- Missing/corrupt/unaudited gate: keep optimistic until selected.
                                s.entry[edge.key]={[1]=true};s.unknown[edge.key]=true
                            else s.entry[edge.key]={}
                            end
                        end
                    end
                    summaries[z]=s
                    notice('WORLD_INDEX',('Fast endpoint index zone %d; exact destination floor and gate corridors, live validation deferred.'):format(z))
                    return s
                end
            end
            if full then deferred[z]=nil end
            notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
            local g=load(z,pause)
            live=live+1
            local s={entry={},exit={},startCosts={},goalCosts={},startPaths={},goalPaths={},
                startHits={},goalHits={},startTargets={},goalOrigins={},startDone={},goalDone={},budget={left=20000}}
            if g then
                if catalogValid and hashes[z] then
                    local known=nav.route_hash and g.data and nav.route_hash(g,pause)
                    verify(z,g.data,known)
                end
                local originHit,goalHit
                if z==start then s.origin,originHit=regions(g,origin,'start') end
                if z==goal and dest then s.goal,goalHit=regions(g,dest,'goal') end
                if weighted and nav.plan and nav.pair and (originHit or goalHit) then
                    s.mesh=g;s.originHit=originHit;s.goalHit=goalHit
                end
                for _,edge in ipairs(incoming[z] or {}) do
                    if installed(edge.from) then
                        local arrival=correction(z,edge,'entry',edge.arrival)
                        local rs,hit=regions(g,arrival,'start')
                        s.entry[edge.key]=rs
                        if weighted and goalHit and overlap(rs,s.goal) then
                            s.goalHits[edge.key]=hit;s.goalOrigins[edge.key]=arrival
                        end
                    end
                    pause()
                end
                for _,list in pairs(graph[z] or {}) do
                    for _,edge in ipairs(list) do
                        if installed(edge.to) then
                            local candidate=corrected(edge)
                            local rs,hit=regions(g,candidate.a,edge.auto and 'probe' or 'goal')
                            -- A matching approach is not enough when the
                            -- straight crossing itself leaves the mesh.
                            if edge.auto and exits.bind and hit and next(rs) then
                                local ok,why=exits.bind(nav,g,hit,candidate,pause)
                                if not ok then
                                    rs={}
                                    notice('WORLD_GATE',why or ('Gate '..edge.key..' crossing failed.'))
                                end
                            end
                            s.exit[edge.key]=rs
                            if weighted and originHit and overlap(s.origin,rs) then
                                s.startHits[edge.key]=hit;s.startTargets[edge.key]=candidate.a
                            end
                        end
                        pause()
                    end
                end
            end
            summaries[z]=s
            return s
        end
        local function allowed(prev,e)
            if denied[prev.key] and denied[prev.key][e.key] then return false end
            local s=summaries[e.from]
            if s and not s.fast and not overlap(prev.key=='origin' and s.origin or s.entry[prev.key],s.exit[e.key]) then return false end
            -- An unaudited or locally learned gate cannot be rejected by
            -- absence from the catalog index. Stale zones use live summaries.
            if audited(prev,e) and checked[e.from]~=false and (prefer or checked[e.from]) then
                return not not indexed(prev,e)
            end
            return true
        end
        local function accept(e)
            if deniedGoal[e.key] then return false end
            local s=summaries[goal]
            return not dest or not s or overlap(s.entry[e.key],s.goal)
        end
        local function search()
            if weighted then return exits.cost_route(start,goal,installed,origin,dest,allowed,accept,graph,pause,liveCost,function(e)
                local cost=summaries[goal] and summaries[goal].goalCosts[e.key]
                return (cost or d(e.arrival,dest))*zoneFactor(goal)
            end) end
            return exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
        end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e,reason,source)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            rejected=rejected+1
            lastBlock=('Zone %d: arrival from %d cannot reach exit to %d (%s)'):format(e.from,prev.from or start,e.to,reason)
            notice('WORLD_REJECT',lastBlock..'. Trying another route.')
            if source then notice('WORLD_INDEX',source) end
        end
        local function done()
            notice('WORLD_STATS',('fingerprints=%d live_zones=%d indexed_pairs=%d rejected_pairs=%d stale_zones=%d'):format(checks,live,accepted,rejected,stale))
        end
        notice('WORLD_INDEX',catalogValid and 'Catalog index accepted; verifying candidate zones on demand.' or 'No matching catalog index; using live connectivity.')
        if catalogValid and not extendedValid then
            notice('WORLD_INDEX','Supplemental gates are not in the matching audit; checking them live only when selected.')
        end
        local initial=summary(start)
        if next(initial.origin or {})==nil then
            done()
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        local canLeave=false
        for _,rs in pairs(initial.exit) do
            if overlap(initial.origin,rs) then canLeave=true;break end
        end
        if not canLeave then
            done()
            return nil,('No validated walking exit from the player\'s current mesh region in zone %d.'):format(start)
        end
        if weighted and dest then
            local final=summary(goal)
            if next(final.goal or {})==nil then
                done();return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
            end
        end
        -- Prefer audited connections, then search optimistically through
        -- unknown/stale zones. A verified negative is a real rejection,
        -- not an invitation to reload the mesh and repeat the Manager audit.
        while true do
            local trip=search()
            if not trip and summaries[goal] and summaries[goal].fast then
                summary(goal,true);trip=search()
            end
            if not trip and prefer then
                prefer=false
                notice('WORLD_INDEX','No wholly indexed candidate; checking whether stale or unaudited zones allow a route.')
                trip=search()
            end
            if not trip then
                done()
                return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal)..
                    (lastBlock and (' Last blocker: '..lastBlock..'.') or '')
            end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            -- Only calculate endpoint A* for actual candidate gates. Unknown
            -- gates keep their straight-line estimate; once the true cost is
            -- available, search again so a cheaper candidate can still win.
            if weighted and initial.mesh then
                local k=trip[1].key
                if not initial.startDone[k] then
                    initial.startDone[k]=true
                    initial.startCosts[k],initial.startPaths[k]=endpointPath(initial.mesh,initial.originHit,
                        initial.startHits[k],origin,initial.startTargets[k],initial.budget)
                    if not initial.startCosts[k] then initial.exit[k]={} end
                    ok=false
                end
            end
            if ok and weighted and dest then
                local s=summaries[goal];local k=trip[#trip].key
                if s and s.fast and s.unknown[k] then
                    summary(goal,true);ok=false
                    notice('WORLD_INDEX','Selected destination entrance needs full live inspection.')
                elseif s and s.mesh and not s.goalDone[k] then
                    s.goalDone[k]=true
                    s.goalCosts[k],s.goalPaths[k]=endpointPath(s.mesh,s.goalHits[k],s.goalHit,
                        s.goalOrigins[k],dest,s.budget)
                    if not s.goalCosts[k] then s.entry[k]={} end
                    ok=false
                end
            end
            local estimated={}
            if weighted then
                for i=2,#trip do if routeCost(trip[i-1],trip[i]) then estimated[trip[i].from]=true end end
            end
            -- Check likely blockers before hashing positive connections or
            -- loading the destination. One confirmed negative excludes all
            -- missing catalog pairs in that zone on later searches.
            for i=#trip,2,-1 do
                if not ok then break end
                local e,prev=trip[i],trip[i-1]
                if audited(prev,e) and not indexed(prev,e) and verify(e.from) then
                    deny(prev,e,'offline audit found no validated gate connection','Using verified negative connectivity in zone '..e.from..'.')
                    ok=false;break
                end
                pause()
            end
            if ok and dest then
                local last=trip[#trip]
                local s=summary(goal)
                if next(s.goal or {})==nil then
                    done()
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false;rejected=rejected+1
                    lastBlock=('Zone %d: arrival from %d cannot reach the saved destination'):format(goal,last.from)
                    notice('WORLD_REJECT',lastBlock..'. Trying another route.')
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e,prev=trip[i],trip[i-1]
                    if prev and staticFuture(prev,e) then
                        accepted=accepted+1
                        notice('WORLD_INDEX',('Using cached corridor in zone %d; live mesh validation deferred until arrival.'):format(e.from))
                    elseif audited(prev,e) and indexed(prev,e) and verify(e.from) and not summaries[e.from] then
                        accepted=accepted+1
                        notice('WORLD_INDEX',('Using indexed connectivity in zone %d.'):format(e.from))
                    else
                        local s=summary(e.from,true)
                        local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                        if not overlap(entry,s.exit[e.key]) then
                            deny(prev or {key='origin'},e,'separate mesh regions or unvalidated crossing');ok=false;break
                        end
                    end
                    pause()
                end
            end
            if ok and weighted then
                for z in pairs(estimated) do
                    if checked[z]==false then
                        notice('WORLD_INDEX','Stale route costs excluded; selecting again.')
                        ok=false;break
                    end
                end
            end
            if ok then
                -- C.route returns clones before fingerprints are checked.
                -- Apply verified corrections to the actual result, including
                -- intermediate exits and arrivals in the destination zone.
                for i,e in ipairs(trip) do trip[i]=corrected(e) end
                trip.dest=dest
                local cached=0
                if weighted then
                    for i=2,#trip do
                        local e,prev=trip[i],trip[i-1]
                        local cost=checked[e.from] and routeCost(prev,e)
                        local key=e.from..':'..prev.key..':'..e.key
                        if checked[e.from]==nil and deferred[e.from] then e.cached=prepared[key] or nil
                        elseif cost then
                            e.cached=gateRoutes.load(windower.addon_path..'data/',e.from,hashes[e.from],
                                catalogHash,extendedHash,prev.key,e.key,cost,prev.arrival,e.a,pause)
                        end
                        if e.cached and nav.route_blocked and nav.route_blocked(e.cached.hash,e.cached.route,pause) then e.cached=nil end
                        if e.cached then cached=cached+1 end
                    end
                    trip[1].cached=initial.startPaths[trip[1].key]
                    trip.finalCached=summaries[goal] and summaries[goal].goalPaths[trip[#trip].key]
                    notice('WORLD_INDEX',('Live cost-based selection; %d/%d intermediate cached corridors.'):format(cached,math.max(0,#trip-1)))
                end
                done()
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
