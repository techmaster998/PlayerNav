-- Plan a journey using the Manager's audited gate connectivity. The live
-- follower still binds every actual crossing to the current walkable mesh.
return function(exits,nav,has,load,notice,pause,meshfile)
    local preferred,hashes,heights={},{},{}
    local catalogHash,extendedHash
    -- Four base-31 digits at once. All intermediate integers fit exactly in
    -- a Lua double (31^4 * (2^31-2) < 2^53). Same PNWorld2 fingerprint.
    local function fingerprint(data)
        local h,i,n=0,1,#data
        local byte=string.byte
        while i+3<=n do
            local last=math.min(n-3,i+16383)
            for j=i,last,4 do
                local a,b,c,d=byte(data,j,j+3)
                h=(h*923521+a*29791+b*961+c*31+d)%2147483647
            end
            i=i+4*math.floor((last-i)/4+1)
            pause()
        end
        while i<=n do h=(h*31+byte(data,i))%2147483647;i=i+1 end
        return h
    end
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
        local denied,deniedGoal={},{}
        local checks,live,accepted,rejected,stale=0,0,0,0,0
        local lastBlock
        local prefer=catalogValid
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
        local function verify(z,data)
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
            local valid=data and #data<=64000000 and fingerprint(data)==hashes[z] or false
            checks=checks+1
            if not valid and checked[z]~=false then stale=stale+1 end
            checked[z]=valid
            notice('WORLD_INDEX',('Zone %d fingerprint %s (%d bytes).'):format(z,valid and 'matched' or 'mismatch; using live connectivity',data and #data or 0))
            return valid
        end
        local function correction(z,e,kind,p)
            if not p or not e.auto or (e.extended and not extendedValid) or not checked[z] or not heights[z] then return p end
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
        local function overlap(a,b)
            for r in pairs(a or {}) do if b and b[r] then return true end end
            return false
        end
        local function regions(g,p,kind)
            if not p or type(p.z)~='number' then return {} end
            local hit=nav[kind](g,p,pause)
            return nav.region_set(g,hit,pause),hit
        end
        local function summary(z)
            if summaries[z] then return summaries[z] end
            notice('WORLD_CHECK',('Checking gate connectivity in zone %d.'):format(z))
            local g=load(z,pause)
            live=live+1
            local s={entry={},exit={}}
            if g then
                if catalogValid and hashes[z] then verify(z,g.data) end
                if z==start then s.origin=regions(g,origin,'start') end
                if z==goal and dest then s.goal=regions(g,dest,'goal') end
                for _,edge in ipairs(incoming[z] or {}) do
                    if installed(edge.from) then
                        s.entry[edge.key]=regions(g,correction(z,edge,'entry',edge.arrival),'start')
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
            if s and not overlap(prev.key=='origin' and s.origin or s.entry[prev.key],s.exit[e.key]) then return false end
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
        -- Prefer audited connections, then search optimistically through
        -- unknown/stale zones. A verified negative is a real rejection,
        -- not an invitation to reload the mesh and repeat the Manager audit.
        while true do
            local trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            if not trip and prefer then
                prefer=false
                notice('WORLD_INDEX','No wholly indexed candidate; checking whether stale or unaudited zones allow a route.')
                trip=exits.route(start,goal,installed,origin,dest,allowed,accept,graph,pause)
            end
            if not trip then
                done()
                return nil,('No region-connected walking route with installed meshes from %d to %d.'):format(start,goal)..
                    (lastBlock and (' Last blocker: '..lastBlock..'.') or '')
            end
            notice('WORLD_CANDIDATE','Checking walking route: '..describe(trip))
            local ok=true
            -- Check likely blockers before hashing positive connections or
            -- loading the destination. One confirmed negative excludes all
            -- missing catalog pairs in that zone on later searches.
            for i=#trip,2,-1 do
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
                    if audited(prev,e) and indexed(prev,e) and verify(e.from) and not summaries[e.from] then
                        accepted=accepted+1
                        notice('WORLD_INDEX',('Using indexed connectivity in zone %d.'):format(e.from))
                    else
                        local s=summary(e.from)
                        local entry=prev and s.entry[prev.key] or (not prev and s.origin)
                        if not overlap(entry,s.exit[e.key]) then
                            deny(prev or {key='origin'},e,'separate mesh regions or unvalidated crossing');ok=false;break
                        end
                    end
                    pause()
                end
            end
            if ok then
                -- C.route returns clones before fingerprints are checked.
                -- Apply verified corrections to the actual result, including
                -- intermediate exits and arrivals in the destination zone.
                for i,e in ipairs(trip) do trip[i]=corrected(e) end
                trip.dest=dest
                done()
                return trip,describe(trip)
            end
            pause()
        end
    end
    return M
end
