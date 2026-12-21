-- Maintain a tiny history of the verified route corridor. Never jump to an
-- arbitrary polygon or ignore a floor mismatch.
local M={}
local function distance(a,b)
    return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
end
local function discard(j,matched)
    local route=j.route
    local history=j.recentRoute or {}
    j.recentRoute=history
    for i=#route,matched+1,-1 do
        history[#history+1]=route[i]
        if #history>2 then table.remove(history,1) end
        route[i]=nil
    end
    j.best=nil;j.off=nil
end
function M.advance(j,nav,g,m)
    local route=j.route
    local n=#route
    local p=route[n]
    -- Both polygons can contain an exact portal boundary. Stay with
    -- the current polygon until the player actually leaves it.
    if nav.inside(g,p.poly,m) then return n,true end
    if n==1 then return n,false end
    local ahead=j.lookahead
    local limit=n-1
    -- A previous certified straight segment may span several thin
    -- polygons between movement samples. Only advance through that
    -- exact corridor; retain the conservative single/two-edge fallback.
    if ahead and ahead.index and ahead.start>=n and ahead.index<n and
       route[ahead.index].poly==ahead.to then
        limit=ahead.index
    elseif n>2 and ((ahead and ahead.from==p.poly and ahead.via==route[n-1].poly and
            ahead.to==route[n-2].poly) or distance(p,m)<.75) then
        limit=n-2
    end
    for i=n-1,limit,-1 do
        if nav.inside(g,route[i].poly,m) then
            discard(j,i)
            return i,true
        end
    end
    -- A delayed game position sample can land several very small polygons
    -- ahead even without a long lookahead command. Recognize observed
    -- progress, not an assumed shortcut: every intervening reciprocal
    -- portal must be within 2.5 yalms and on the local floor, and the
    -- full-mesh floor probe must identify the exact upcoming route polygon.
    -- This never authorizes new movement across a missing portal or wall.
    if nav.near_portal and nav.probe then
        local hit
        for i=n-1,math.max(1,n-6),-1 do
            if not nav.near_portal(g,route[i+1].poly,route[i].poly,m,2.5) then break end
            if i<limit and nav.inside(g,route[i].poly,m) then
                hit=hit or nav.probe(g,m,function()end)
                if hit.id==route[i].poly and hit.delta and hit.delta<1.25 then
                    local observed={expected=p.poly,actual=hit.id,crossings=n-i,delta=hit.delta}
                    discard(j,i)
                    j.lookahead=nil;j.nearAt=nil
                    return i,true,observed
                end
            end
        end
    end
    return n,false
end
function M.recover(j,nav,g,m)
    local history=j.recentRoute
    local route=j.route
    if not history or #history==0 or (j.recoveries or 0)>=8 then return end
    local expected=route[#route].poly
    if nav.inside(g,expected,m) then return end
    -- Probe the full mesh only if the player is on a recently traversed
    -- polygon. This rules out an overlapping floor or an unrelated island.
    local candidate=false
    for _,p in ipairs(history) do
        if nav.inside(g,p.poly,m) then candidate=true;break end
    end
    if not candidate then return end
    local hit=nav.probe(g,m,function()end)
    if hit.id==nil or not hit.delta or hit.delta>=1.25 then return end
    for i=#history,1,-1 do
        local p=history[i]
        if p.poly==hit.id and nav.inside(g,p.poly,m) then
            local key=expected..':'..hit.id
            j.recoveryCount=j.recoveryCount or {}
            local count=j.recoveryCount[key] or 0
            if count>=2 then return end
            j.recoveryCount[key]=count+1
            j.recoveries=(j.recoveries or 0)+1
            local restored=#history-i+1
            -- Route is a reversed stack. Restore in reverse traversal order.
            for k=#history,i,-1 do
                route[#route+1]=history[k];history[k]=nil
            end
            j.best=nil;j.off=nil;j.nearAt=nil;j.lookahead=nil
            return {expected=expected,actual=hit.id,restored=restored,count=j.recoveries,delta=hit.delta}
        end
    end
end
-- A confirmed stall on the current polygon or exhausted rollback to a
-- recently traversed polygon can identify a failing *directed* portal.
-- Blacklist only that edge, only for this leg. Never replan from an
-- unrelated polygon, a wrong floor, or an unresolved final approach.
-- Diagnose a modest height disagreement at the next reciprocal portal,
-- based on the immediately preceding verified movement sample. This never
-- grants movement permission; the caller stops until the floor is verified.
function M.terrain_miss(j,nav,g,m,hit,now)
    local n=#j.route
    local prev=j.lastVerified
    if n<2 or not prev or now-prev.at>1 or not hit or hit.id~=nil or
        hit.nearest~=j.route[n].poly or not hit.delta or hit.delta<1.5 or hit.delta>2.25 or
        prev.poly~=hit.nearest or distance(prev,m)>2 or math.abs(prev.z-m.z)>1.5 or
        not nav.portal_distance then return end
    local from,to=hit.nearest,j.route[n-1].poly
    local gap=nav.portal_distance(g,from,to,m)
    if not gap or gap>1.5 then return end
    local old=nav.probe(g,prev,function()end)
    if old.id~=from or not old.delta or old.delta>=1.25 then return end
    return from,to
end
function M.detour(j,hit,stalled,m)
    if (j.detours or 0)>=12 or not hit or hit.id==nil or
       not hit.delta or not (hit.delta<1.25) then return end
    local route=j.route
    local n=#route
    local from,to=hit.id
    if stalled and n>1 and from==route[n].poly then
        to=route[n-1].poly
    elseif not stalled and from~=route[n].poly then
        local history=j.recentRoute or {}
        local count=j.recoveryCount and j.recoveryCount[route[n].poly..':'..from] or 0
        if count<2 and (j.recoveries or 0)<8 then return end
        for i=#history,1,-1 do
            if history[i].poly==from then
                to=(history[i+1] or route[n]).poly
                break
            end
        end
    end
    if not to or from==to then return end
    -- A new obstruction far beyond the prior recovery is not the same
    -- failed crossing. Limit each local cluster to three attempts and
    -- retain a hard ceiling and all exclusions for the entire leg.
    local window=j.detourWindow or (j.detours or 0)
    if m and j.detourAnchor and distance(m,j.detourAnchor)>=40 then window=0 end
    if window>=3 then return end
    j.avoid=j.avoid or {}
    j.avoid[from]=j.avoid[from] or {}
    if j.avoid[from][to] then return end
    j.avoid[from][to]=true
    j.detours=(j.detours or 0)+1
    j.detourWindow=window+1
    if m and (window==0 or not j.detourAnchor) then j.detourAnchor={x=m.x,y=m.y} end
    return {from=from,to=to,target=route[1],attempt=j.detours,window=j.detourWindow}
end
-- Recover only a tiny clearance-erosion miss next to the verified corridor.
-- Require a unique start boundary and reciprocal local topology. A miss
-- on another floor, a disconnected island or a large gap remains fatal.
function M.edge_rejoin(j,nav,g,m,hit)
    if (j.edgeRejoins or 0)>=2 or not hit or hit.nearest~=nil or
       not nav.start or not nav.reciprocal then return end
    local at=nav.start(g,m,function()end)
    if not at.entry or at.entry.gap>.15 or not at.delta or at.delta>.45 then return end
    local route=j.route
    local n=#route
    local adjacent
    for i=n,math.max(1,n-3),-1 do
        if i<n and not nav.reciprocal(g,route[i+1].poly,route[i].poly) then break end
        if at.id==route[i].poly or nav.reciprocal(g,route[i].poly,at.id) then adjacent=true;break end
    end
    if not adjacent then return end
    j.edgeRejoins=(j.edgeRejoins or 0)+1
    return {from=at.id,to=at.id,target=route[1],attempt=j.edgeRejoins,edge=true}
end
-- A same-floor unexpected polygon directly adjacent to the current route
-- can safely become a new A* start. Do not blacklist an edge just because
-- the game steered onto its neighbor. Bound independent rejoin attempts.
function M.rejoin(j,nav,g,m,hit)
    if (j.rejoins or 0)>=3 or not hit or hit.id==nil or
       not hit.delta or not (hit.delta<1.25) or not nav.neighbor then return end
    local route=j.route
    local expected=route[#route].poly
    if expected==hit.id or not nav.inside(g,hit.id,m) then return end
    local adjacent=nav.neighbor(g,expected,hit.id,m)
    -- Observed progress on a steep or thin sequence of polygons may fail
    -- the older proximity check against an earlier portal. Stop and replan
    -- from the exact upcoming polygon, never issue a shortcut across that
    -- unverified earlier portal. Require reciprocal topology and proximity
    -- to the *last* portal; unrelated polygons still require direct adjacency.
    if not adjacent and nav.reciprocal then
        local n=#route
        for i=n-1,math.max(1,n-3),-1 do
            if not nav.reciprocal(g,route[i+1].poly,route[i].poly) then break end
            if route[i].poly==hit.id and nav.near_portal(g,route[i+1].poly,hit.id,m,2.5) then
                adjacent=true;break
            end
        end
    end
    if not adjacent then return end
    for _,p in ipairs(j.recentRoute or {}) do
        if p.poly==hit.id then return end -- exhausted rollback is a detour, not a rejoin
    end
    local key=expected..':'..hit.id
    j.rejoinCount=j.rejoinCount or {}
    if j.rejoinCount[key] then return end
    j.rejoinCount[key]=true
    j.rejoins=(j.rejoins or 0)+1
    return {from=hit.id,to=expected,target=route[1],attempt=j.rejoins,rejoin=true}
end
-- Do not immediately blacklist the first gate when a long, certified
-- shortcut is obstructed. Attempt a shorter single-portal movement once
-- per directed crossing; ordinary stall handling resumes if it fails.
function M.retry_crossing(j,nav,g,m,hit)
    local n=#j.route
    local ahead=j.lookahead
    if n<3 or not ahead or not ahead.index or ahead.index>=n-1 or
       not hit or hit.id~=j.route[n].poly or not hit.delta or hit.delta>=1.25 or
       not nav.single_crossing then return end
    local a,b=j.route[n].poly,j.route[n-1].poly
    local key=a..':'..b
    j.shortRetries=j.shortRetries or {}
    if j.shortRetries[key] then return end
    local p=nav.single_crossing(g,m,j.route)
    if not p then return end
    j.shortRetries[key]=true
    j.safeRetry={from=a,to=b,point=p}
    j.lookahead=nil;j.best=nil
    return true
end
-- Use a geometrically certified lookahead near a pair of portals. A
-- successful command can legally land two polygons ahead on the next tick.
function M.target(j,nav,g,m)
    local n=#j.route
    local v=j.route[n]
    local d=distance(v,m)
    local lookahead
    local retry=j.safeRetry
    if retry then
        if n>1 and retry.from==v.poly and retry.to==j.route[n-1].poly and nav.certify_crossing then
            local z=nav.certify_crossing(g,m,j.route,retry.point)
            if z then
                v={x=retry.point.x,y=retry.point.y,z=z,poly=v.poly}
                d=distance(v,m)
                lookahead={from=retry.from,to=retry.to,start=n,index=n-1,point=v}
            end
        end
        if not lookahead then j.safeRetry=nil end
    end
    if not lookahead and n>1 and nav.smooth then
        local p,k=nav.smooth(g,m,j.route,j.lookahead)
        if p then
            lookahead={from=v.poly,to=j.route[k].poly,start=n,index=k,point=p}
            v=p;d=distance(v,m)
        end
    end
    if not lookahead and n>2 and nav.shortcut and distance(j.route[n-1],m)<=3 then
        local via,to=j.route[n-1],j.route[n-2]
        local p=nav.shortcut(g,m,v.poly,via.poly,to.poly,via)
        if p then
            lookahead={from=v.poly,via=via.poly,to=to.poly}
            v=p;d=distance(v,m)
        end
    end
    local old=j.lookahead
    if (not not lookahead)~=(not not old) or
        (lookahead and old and (lookahead.to~=old.to or lookahead.index~=old.index)) then j.best=nil end
    j.lookahead=lookahead
    if not lookahead and n>1 and d<.48 and math.abs(m.z-v.z)<1.2 then
        local to=j.route[n-1].poly
        local dx,dy=g.cx[to]-v.x,g.cy[to]-v.y
        local scale=math.min(1,.35/math.max(.001,math.sqrt(dx*dx+dy*dy)))
        v={x=v.x+scale*dx,y=v.y+scale*dy,z=v.z,poly=v.poly}
        d=distance(v,m)
    end
    return v,d
end
return M
