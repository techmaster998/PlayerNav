-- Plan a whole journey against compact per-zone gate connectivity summaries.
-- Load only zones on candidate paths; discard future-zone geometry before
-- continuing. The live follower still validates every actual crossing.
return function(exits,nav,has,load,notice,pause)
    local graph=exits.graph()
    local incoming={}
    for _,row in pairs(graph) do
        for z,list in pairs(row) do
            incoming[z]=incoming[z] or {}
            for _,edge in ipairs(list) do incoming[z][#incoming[z]+1]=edge end
        end
    end
    local summaries={}
    local available={}
    local function installed(z)
        if available[z]==nil then available[z]=not not has(z) end
        return available[z]
    end
    local M={}
    local preferred,hashes={},{}
    local catalogHash
    local function fingerprint(data)
        local h=0
        for i=1,#data do
            h=(h*31+data:byte(i))%2147483647
            if i%2048==0 then pause() end
        end
        return h
    end
    local f=windower and io.open(windower.addon_path..'data/world-index.tsv','r')
    if f then
        if f:read('*l')=='PNWORLD2' then
            for line in f:lines() do
                local cz=line:match('^catalog%s+(%d+)('^(%d+)\t(c%d+)\t(c%d+)%s*
    local function overlap(a,b)
        for r in pairs(a or {}) do if b and b[r] then return true end end
        return false
    end
    local function regions(g,p,kind)
        if not p or type(p.z)~='number' then return {} end
        local hit=nav[kind](g,p,pause)
        return nav.region_set(g,hit,pause)
    end
    local function summary(z,start,goal,origin,dest)
        if summaries[z] then return summaries[z] end
        notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
        local g=load(z,pause)
        local s={entry={},exit={}}
        if g then
            if prefer and (not g.data or fingerprint(g.data)~=hashes[z]) then
                prefer=false
                notice('WORLD_INDEX','Mesh fingerprint mismatch; using live connectivity.')
            end
            if z==start then s.origin=regions(g,origin,'start') end
            if z==goal and dest then s.goal=regions(g,dest,'goal') end
            for _,edge in ipairs(incoming[z] or {}) do
                if installed(edge.from) then s.entry[edge.key]=regions(g,edge.arrival,'start') end
                pause()
            end
            for _,list in pairs(graph[z] or {}) do
                for _,edge in ipairs(list) do
                    if installed(edge.to) then s.exit[edge.key]=regions(g,edge.a,edge.auto and 'probe' or 'goal') end
                    pause()
                end
            end
        end
        summaries[z]=s
        return s
    end
    function M.plan(start,goal,origin,dest)
        local denied,deniedGoal={},{}
        local function allowed(prev,e)
            if denied[prev.key] and denied[prev.key][e.key] then return false end
            return not prefer or prev.key=='origin' or preferred[tostring(e.from)..':'..prev.key..':'..e.key]
        end
        local function accept(e) return not deniedGoal[e.key] end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            local from=prev.from or start
            notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach exit to %d on the baked mesh. Trying another route.'):format(e.from,from,e.to))
        end
        -- First find an installed-zone candidate. Then check from the far end
        -- back towards the player, so impossible shortcuts near the goal do
        -- not require loading all earlier meshes before being discarded.
        local initial=summary(start,start,goal,origin,dest)
        if next(initial.origin or {})==nil then
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip and prefer then
                prefer=false
                notice('WORLD_INDEX','No indexed route; falling back to live connectivity.')
                trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            end
            if not trip then return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal) end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            if dest then
                local last=trip[#trip]
                local s=summary(goal,start,goal,origin,dest)
                if next(s.goal or {})==nil then
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false
                    notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach the saved destination. Trying another route.'):format(goal,last.from))
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e=trip[i]
                    local prev=trip[i-1]
                    local s=summary(e.from,start,goal,origin,dest)
                    local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                    if not overlap(entry,s.exit[e.key]) then
                        deny(prev or {key='origin'},e);ok=false;break
                    end
                    pause()
                end
            end
            if ok then
                trip.dest=dest
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
)
                if z then preferred[z..':'..a..':'..b]=true end
            end
        end
        f:close()
    end
    local prefer=false
    if catalogHash and next(preferred) then
        local cf=io.open(windower.addon_path..'modules/zone_lines.lua','rb')
        if cf then
            local bytes=cf:read('*a');cf:close()
            prefer=fingerprint(bytes)==catalogHash
        end
    end
    local function overlap(a,b)
        for r in pairs(a or {}) do if b and b[r] then return true end end
        return false
    end
    local function regions(g,p,kind)
        if not p or type(p.z)~='number' then return {} end
        local hit=nav[kind](g,p,pause)
        return nav.region_set(g,hit,pause)
    end
    local function summary(z,start,goal,origin,dest)
        if summaries[z] then return summaries[z] end
        notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
        local g=load(z,pause)
        local s={entry={},exit={}}
        if g then
            if z==start then s.origin=regions(g,origin,'start') end
            if z==goal and dest then s.goal=regions(g,dest,'goal') end
            for _,edge in ipairs(incoming[z] or {}) do
                if installed(edge.from) then s.entry[edge.key]=regions(g,edge.arrival,'start') end
                pause()
            end
            for _,list in pairs(graph[z] or {}) do
                for _,edge in ipairs(list) do
                    if installed(edge.to) then s.exit[edge.key]=regions(g,edge.a,edge.auto and 'probe' or 'goal') end
                    pause()
                end
            end
        end
        summaries[z]=s
        return s
    end
    function M.plan(start,goal,origin,dest)
        local denied,deniedGoal={},{}
        local function allowed(prev,e)
            return not (denied[prev.key] and denied[prev.key][e.key])
        end
        local function accept(e) return not deniedGoal[e.key] end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            local from=prev.from or start
            notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach exit to %d on the baked mesh. Trying another route.'):format(e.from,from,e.to))
        end
        -- First find an installed-zone candidate. Then check from the far end
        -- back towards the player, so impossible shortcuts near the goal do
        -- not require loading all earlier meshes before being discarded.
        local initial=summary(start,start,goal,origin,dest)
        if next(initial.origin or {})==nil then
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip then return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal) end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            if dest then
                local last=trip[#trip]
                local s=summary(goal,start,goal,origin,dest)
                if next(s.goal or {})==nil then
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false
                    notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach the saved destination. Trying another route.'):format(goal,last.from))
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e=trip[i]
                    local prev=trip[i-1]
                    local s=summary(e.from,start,goal,origin,dest)
                    local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                    if not overlap(entry,s.exit[e.key]) then
                        deny(prev or {key='origin'},e);ok=false;break
                    end
                    pause()
                end
            end
            if ok then
                trip.dest=dest
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
)
                if cz then catalogHash=tonumber(cz) end
                local mz,mh=line:match('^mesh%s+(%d+)%s+(%d+)('^(%d+)\t(c%d+)\t(c%d+)%s*
    local function overlap(a,b)
        for r in pairs(a or {}) do if b and b[r] then return true end end
        return false
    end
    local function regions(g,p,kind)
        if not p or type(p.z)~='number' then return {} end
        local hit=nav[kind](g,p,pause)
        return nav.region_set(g,hit,pause)
    end
    local function summary(z,start,goal,origin,dest)
        if summaries[z] then return summaries[z] end
        notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
        local g=load(z,pause)
        local s={entry={},exit={}}
        if g then
            if z==start then s.origin=regions(g,origin,'start') end
            if z==goal and dest then s.goal=regions(g,dest,'goal') end
            for _,edge in ipairs(incoming[z] or {}) do
                if installed(edge.from) then s.entry[edge.key]=regions(g,edge.arrival,'start') end
                pause()
            end
            for _,list in pairs(graph[z] or {}) do
                for _,edge in ipairs(list) do
                    if installed(edge.to) then s.exit[edge.key]=regions(g,edge.a,edge.auto and 'probe' or 'goal') end
                    pause()
                end
            end
        end
        summaries[z]=s
        return s
    end
    function M.plan(start,goal,origin,dest)
        local denied,deniedGoal={},{}
        local function allowed(prev,e)
            if denied[prev.key] and denied[prev.key][e.key] then return false end
            return not prefer or prev.key=='origin' or preferred[tostring(e.from)..':'..prev.key..':'..e.key]
        end
        local function accept(e) return not deniedGoal[e.key] end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            local from=prev.from or start
            notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach exit to %d on the baked mesh. Trying another route.'):format(e.from,from,e.to))
        end
        -- First find an installed-zone candidate. Then check from the far end
        -- back towards the player, so impossible shortcuts near the goal do
        -- not require loading all earlier meshes before being discarded.
        local initial=summary(start,start,goal,origin,dest)
        if next(initial.origin or {})==nil then
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip and prefer then
                prefer=false
                notice('WORLD_INDEX','No indexed route; falling back to live connectivity.')
                trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            end
            if not trip then return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal) end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            if dest then
                local last=trip[#trip]
                local s=summary(goal,start,goal,origin,dest)
                if next(s.goal or {})==nil then
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false
                    notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach the saved destination. Trying another route.'):format(goal,last.from))
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e=trip[i]
                    local prev=trip[i-1]
                    local s=summary(e.from,start,goal,origin,dest)
                    local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                    if not overlap(entry,s.exit[e.key]) then
                        deny(prev or {key='origin'},e);ok=false;break
                    end
                    pause()
                end
            end
            if ok then
                trip.dest=dest
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
)
                if z then preferred[z..':'..a..':'..b]=true end
            end
        end
        f:close()
    end
    local prefer=next(preferred)~=nil
    local function overlap(a,b)
        for r in pairs(a or {}) do if b and b[r] then return true end end
        return false
    end
    local function regions(g,p,kind)
        if not p or type(p.z)~='number' then return {} end
        local hit=nav[kind](g,p,pause)
        return nav.region_set(g,hit,pause)
    end
    local function summary(z,start,goal,origin,dest)
        if summaries[z] then return summaries[z] end
        notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
        local g=load(z,pause)
        local s={entry={},exit={}}
        if g then
            if z==start then s.origin=regions(g,origin,'start') end
            if z==goal and dest then s.goal=regions(g,dest,'goal') end
            for _,edge in ipairs(incoming[z] or {}) do
                if installed(edge.from) then s.entry[edge.key]=regions(g,edge.arrival,'start') end
                pause()
            end
            for _,list in pairs(graph[z] or {}) do
                for _,edge in ipairs(list) do
                    if installed(edge.to) then s.exit[edge.key]=regions(g,edge.a,edge.auto and 'probe' or 'goal') end
                    pause()
                end
            end
        end
        summaries[z]=s
        return s
    end
    function M.plan(start,goal,origin,dest)
        local denied,deniedGoal={},{}
        local function allowed(prev,e)
            return not (denied[prev.key] and denied[prev.key][e.key])
        end
        local function accept(e) return not deniedGoal[e.key] end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            local from=prev.from or start
            notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach exit to %d on the baked mesh. Trying another route.'):format(e.from,from,e.to))
        end
        -- First find an installed-zone candidate. Then check from the far end
        -- back towards the player, so impossible shortcuts near the goal do
        -- not require loading all earlier meshes before being discarded.
        local initial=summary(start,start,goal,origin,dest)
        if next(initial.origin or {})==nil then
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip then return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal) end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            if dest then
                local last=trip[#trip]
                local s=summary(goal,start,goal,origin,dest)
                if next(s.goal or {})==nil then
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false
                    notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach the saved destination. Trying another route.'):format(goal,last.from))
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e=trip[i]
                    local prev=trip[i-1]
                    local s=summary(e.from,start,goal,origin,dest)
                    local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                    if not overlap(entry,s.exit[e.key]) then
                        deny(prev or {key='origin'},e);ok=false;break
                    end
                    pause()
                end
            end
            if ok then
                trip.dest=dest
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
)
                if mz then hashes[tonumber(mz)]=tonumber(mh) end
                local z,a,b=line:match('^(%d+)\t(c%d+)\t(c%d+)%s*
    local function overlap(a,b)
        for r in pairs(a or {}) do if b and b[r] then return true end end
        return false
    end
    local function regions(g,p,kind)
        if not p or type(p.z)~='number' then return {} end
        local hit=nav[kind](g,p,pause)
        return nav.region_set(g,hit,pause)
    end
    local function summary(z,start,goal,origin,dest)
        if summaries[z] then return summaries[z] end
        notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
        local g=load(z,pause)
        local s={entry={},exit={}}
        if g then
            if z==start then s.origin=regions(g,origin,'start') end
            if z==goal and dest then s.goal=regions(g,dest,'goal') end
            for _,edge in ipairs(incoming[z] or {}) do
                if installed(edge.from) then s.entry[edge.key]=regions(g,edge.arrival,'start') end
                pause()
            end
            for _,list in pairs(graph[z] or {}) do
                for _,edge in ipairs(list) do
                    if installed(edge.to) then s.exit[edge.key]=regions(g,edge.a,edge.auto and 'probe' or 'goal') end
                    pause()
                end
            end
        end
        summaries[z]=s
        return s
    end
    function M.plan(start,goal,origin,dest)
        local denied,deniedGoal={},{}
        local function allowed(prev,e)
            if denied[prev.key] and denied[prev.key][e.key] then return false end
            return not prefer or prev.key=='origin' or preferred[tostring(e.from)..':'..prev.key..':'..e.key]
        end
        local function accept(e) return not deniedGoal[e.key] end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            local from=prev.from or start
            notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach exit to %d on the baked mesh. Trying another route.'):format(e.from,from,e.to))
        end
        -- First find an installed-zone candidate. Then check from the far end
        -- back towards the player, so impossible shortcuts near the goal do
        -- not require loading all earlier meshes before being discarded.
        local initial=summary(start,start,goal,origin,dest)
        if next(initial.origin or {})==nil then
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip and prefer then
                prefer=false
                notice('WORLD_INDEX','No indexed route; falling back to live connectivity.')
                trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            end
            if not trip then return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal) end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            if dest then
                local last=trip[#trip]
                local s=summary(goal,start,goal,origin,dest)
                if next(s.goal or {})==nil then
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false
                    notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach the saved destination. Trying another route.'):format(goal,last.from))
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e=trip[i]
                    local prev=trip[i-1]
                    local s=summary(e.from,start,goal,origin,dest)
                    local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                    if not overlap(entry,s.exit[e.key]) then
                        deny(prev or {key='origin'},e);ok=false;break
                    end
                    pause()
                end
            end
            if ok then
                trip.dest=dest
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
)
                if z then preferred[z..':'..a..':'..b]=true end
            end
        end
        f:close()
    end
    local prefer=next(preferred)~=nil
    local function overlap(a,b)
        for r in pairs(a or {}) do if b and b[r] then return true end end
        return false
    end
    local function regions(g,p,kind)
        if not p or type(p.z)~='number' then return {} end
        local hit=nav[kind](g,p,pause)
        return nav.region_set(g,hit,pause)
    end
    local function summary(z,start,goal,origin,dest)
        if summaries[z] then return summaries[z] end
        notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
        local g=load(z,pause)
        local s={entry={},exit={}}
        if g then
            if z==start then s.origin=regions(g,origin,'start') end
            if z==goal and dest then s.goal=regions(g,dest,'goal') end
            for _,edge in ipairs(incoming[z] or {}) do
                if installed(edge.from) then s.entry[edge.key]=regions(g,edge.arrival,'start') end
                pause()
            end
            for _,list in pairs(graph[z] or {}) do
                for _,edge in ipairs(list) do
                    if installed(edge.to) then s.exit[edge.key]=regions(g,edge.a,edge.auto and 'probe' or 'goal') end
                    pause()
                end
            end
        end
        summaries[z]=s
        return s
    end
    function M.plan(start,goal,origin,dest)
        local denied,deniedGoal={},{}
        local function allowed(prev,e)
            return not (denied[prev.key] and denied[prev.key][e.key])
        end
        local function accept(e) return not deniedGoal[e.key] end
        local function describe(trip)
            local ids={tostring(start)}
            for _,e in ipairs(trip) do ids[#ids+1]=tostring(e.to) end
            return table.concat(ids,' -> ')
        end
        local function deny(prev,e)
            denied[prev.key]=denied[prev.key] or {}
            denied[prev.key][e.key]=true
            local from=prev.from or start
            notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach exit to %d on the baked mesh. Trying another route.'):format(e.from,from,e.to))
        end
        -- First find an installed-zone candidate. Then check from the far end
        -- back towards the player, so impossible shortcuts near the goal do
        -- not require loading all earlier meshes before being discarded.
        local initial=summary(start,start,goal,origin,dest)
        if next(initial.origin or {})==nil then
            return nil,'PNAV: no matching player floor. Move onto walkable mesh and retry.'
        end
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip then return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal) end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            if dest then
                local last=trip[#trip]
                local s=summary(goal,start,goal,origin,dest)
                if next(s.goal or {})==nil then
                    return nil,'PNAV: no matching floor at the saved destination. Check its coordinates and mesh.'
                end
                if not overlap(s.entry[last.key],s.goal) then
                    deniedGoal[last.key]=true;ok=false
                    notice('WORLD_REJECT',('Zone %d: arrival from %d cannot reach the saved destination. Trying another route.'):format(goal,last.from))
                end
            end
            if ok then
                for i=#trip,1,-1 do
                    local e=trip[i]
                    local prev=trip[i-1]
                    local s=summary(e.from,start,goal,origin,dest)
                    local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                    if not overlap(entry,s.exit[e.key]) then
                        deny(prev or {key='origin'},e);ok=false;break
                    end
                    pause()
                end
            end
            if ok then
                trip.dest=dest
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
