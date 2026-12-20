-- Maintain a tiny history of the verified route corridor. Never jump to an
-- arbitrary polygon or ignore a floor mismatch.
local M={}
local function distance(a,b)
    return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
end
function M.advance(j,nav,g,m)
    local route=j.route
    local n=#route
    while n>1 do
        local p=route[n]
        -- Both polygons can contain an exact portal boundary. Stay with
        -- the current polygon until the player actually leaves it.
        if nav.inside(g,p.poly,m) then break end
        local ahead=j.lookahead
        local verified=ahead and ahead.from==p.poly and n>2 and
            ahead.via==route[n-1].poly and ahead.to==route[n-2].poly
        if not nav.inside(g,route[n-1].poly,m) and
           not (n>2 and (verified or distance(p,m)<.75) and nav.inside(g,route[n-2].poly,m)) then break end
        local history=j.recentRoute or {}
        j.recentRoute=history
        history[#history+1]=p
        if #history>2 then table.remove(history,1) end
        route[n]=nil;n=n-1;j.best=nil;j.off=nil
    end
    return n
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
function M.detour(j,hit,stalled)
    if (j.detours or 0)>=3 or not hit or hit.id==nil or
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
    j.avoid=j.avoid or {}
    j.avoid[from]=j.avoid[from] or {}
    if j.avoid[from][to] then return end
    j.avoid[from][to]=true
    j.detours=(j.detours or 0)+1
    return {from=from,to=to,target=route[1],attempt=j.detours}
end
-- Use a geometrically certified lookahead near a pair of portals. A
-- successful command can legally land two polygons ahead on the next tick.
function M.target(j,nav,g,m)
    local n=#j.route
    local v=j.route[n]
    local d=distance(v,m)
    local lookahead
    if n>2 and nav.shortcut and distance(j.route[n-1],m)<=3 then
        local via,to=j.route[n-1],j.route[n-2]
        local p=nav.shortcut(g,m,v.poly,via.poly,to.poly,via)
        if p then
            lookahead={from=v.poly,via=via.poly,to=to.poly}
            v=p;d=distance(v,m)
        end
    end
    if (not not lookahead)~=(not not j.lookahead) then j.best=nil end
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
