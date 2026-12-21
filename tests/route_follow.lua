-- Pure corridor regression, with optional real incident mesh for reproduction.
local follow=dofile('modules/route_follow.lua')
local function point(id,x,y,z) return {poly=id,x=x,y=y,z=z or 0} end
local function route() return {point(4,4,0),point(3,3,0),point(2,2,0),point(1,1,0)} end
local api={
    inside=function(_,id,m)return m.inside[id] and true or false end,
    probe=function(_,m)return {id=m.id,delta=m.delta or .2}end,
}
local function pos(id,other,delta)
    local m={x=id,y=0,z=0,id=id,inside={[id]=true},delta=delta}
    if other then m.inside[other]=true end
    return m
end
local j={route=route()}
assert(follow.advance(j,api,{},pos(1,2))==4,'Advanced on a shared portal boundary')
assert(follow.advance(j,api,{},pos(2))==3,'Failed to advance into next polygon')
local r=assert(follow.recover(j,api,{},pos(1)))
assert(r.expected==2 and r.actual==1 and r.restored==1 and #j.route==4)
assert(follow.advance(j,api,{},pos(2))==3)
assert(follow.recover(j,api,{},pos(1)))
assert(follow.advance(j,api,{},pos(2))==3)
assert(not follow.recover(j,api,{},pos(1)),'Repeated rollback became unbounded')
assert(not follow.recover(j,api,{},pos(99)),'Recovered onto unrelated mesh')
j={route=route()}
follow.advance(j,api,{},pos(2))
assert(not follow.recover(j,api,{},pos(1,nil,1.25)),'Wrong-floor rollback')
local overlap=pos(99,1)
assert(not follow.recover(j,api,{},overlap),'Overlapping wrong polygon rollback')
follow.advance(j,api,{},pos(3))
r=assert(follow.recover(j,api,{},pos(1)))
assert(r.restored==2 and #j.route==4 and j.route[4].poly==1 and j.route[3].poly==2)
j={route=route(),recoveries=8}
follow.advance(j,api,{},pos(2))
assert(not follow.recover(j,api,{},pos(1)),'Leg retry cap not applied')
-- Three local retries do not exhaust recovery for an entire long zone.
local detourJob={route=route()}
local function block(from,to,x)
    detourJob.route={point(to,to,0),point(from,from,0)}
    return follow.detour(detourJob,{id=from,delta=.2},true,{x=x,y=0})
end
assert(block(10,11,0));assert(block(10,12,1));assert(block(11,12,2))
assert(not block(12,13,3),'Local retry budget must remain bounded')
assert(block(20,21,45),'Independent distant obstruction must get a retry')
assert(not block(10,11,90),'Failed edge must stay excluded')
detourJob.detours=12;assert(not block(30,31,135),'Hard per-leg cap must remain bounded')
print('Corridor boundary, rollback order, exact floor, unrelated polygon and retry limits OK')

-- Synthetic three-polygon corridor: a narrow triangular turn with shared
-- edges. Check the actual PNAV intersection implementation in CI.
do
    local nav=dofile('modules/pnav.lua')
    local no=function()end
    local f={[0]=string.char(0,0,0,0),[4]=string.char(0,0,128,64),
        [4.5]=string.char(0,0,144,64),[-4]=string.char(0,0,128,192)}
    local function u16(n)return string.char(n%256,math.floor(n/256))end
    local vertices={{0,0},{4,0},{4,4},{0,4},{4.5,0},{4,-4},{4.5,-4}}
    local bytes='PNAV'..u16(1)..u16(#vertices)..u16(3)
    for _,v in ipairs(vertices) do bytes=bytes..f[v[1]]..f[v[2]]..f[0] end
    local function poly(ids,links)
        local s=string.char(#ids)
        for _,k in ipairs(ids) do s=s..u16(k) end
        for _,k in ipairs(links) do s=s..u16(k) end
        return s
    end
    bytes=bytes..poly({0,1,2,3},{65535,1,65535,65535})..
        poly({2,1,4},{0,2,65535})..poly({4,1,5,6},{1,65535,65535,65535})
    local path=os.tmpname()
    local file=assert(io.open(path,'wb'));file:write(bytes);file:close()
    local mesh=assert(nav.load(path,no));os.remove(path)
    local m={x=3.95,y=.4,z=.1}
    local pnav=assert(nav.plan(mesh,0,2,{x=4.25,y=-2,z=0},no))
    local target=assert(nav.shortcut(mesh,m,0,1,2,pnav[2]),'Validated narrow turn rejected')
    assert(nav.inside(mesh,2,target))
    assert(not nav.shortcut(mesh,{x=m.x,y=m.y,z=4},0,1,2,pnav[2]),'Wrong floor shortcut')
    assert(not nav.shortcut(mesh,m,0,2,1,pnav[2]),'Non-adjacent shortcut')
    j={route=pnav}
    local v=follow.target(j,nav,mesh,m)
    assert(j.lookahead and nav.inside(mesh,2,v),'Smoothed target must enter verified third polygon')
    assert(follow.advance(j,nav,mesh,target)==1,'Verified two-portal advance failed')
end
print('Real PNAV narrow-turn lookahead and rejection checks passed')

-- Synthetic version-2 fixture: coarse polygons share x=4, but detailed
-- surface on the second polygon recedes from the edge above y=1.
-- A player already on its true floor can be recognized only if a
-- nearby part of that same reciprocal edge is actually walkable.
do
    local nav=dofile('modules/pnav.lua')
    local function u16(n)return string.char(n%256,math.floor(n/256))end
    local f={[0]=string.char(0,0,0,0),[1]=string.char(0,0,128,63),
        [4]=string.char(0,0,128,64),[4.5]=string.char(0,0,144,64),[8]=string.char(0,0,0,65)}
    local function v(x,y)return f[x]..f[y]..f[0]end
    local function poly(ids,links)
        local s=string.char(#ids)
        for _,k in ipairs(ids) do s=s..u16(k) end
        for _,k in ipairs(links) do s=s..u16(k) end
        return s
    end
    local h=65535
    local bytes='PNAV'..u16(2)..u16(6)..u16(2)..v(0,0)..v(4,0)..v(8,0)..v(0,4)..v(4,4)..v(8,4)..
        poly({0,1,4,3},{h,1,h,h})..poly({1,2,5,4},{h,h,h,0})
    bytes=bytes..u16(4)..u16(2)..v(0,0)..v(4,0)..v(4,4)..v(0,4)..string.char(0,1,2,0,2,3)..
        u16(8)..u16(4)..v(4,0)..v(8,0)..v(8,1)..v(4,1)..v(4.5,1)..v(8,1)..v(8,4)..v(4.5,4)..
        string.char(0,1,2,0,2,3,4,5,6,4,6,7)
    local path=os.tmpname();local file=assert(io.open(path,'wb'));file:write(bytes);file:close()
    local mesh=assert(nav.load(path,function()end));os.remove(path)
    local m={x=5,y=2,z=0}
    assert(nav.probe(mesh,m,function()end).id==1)
    assert(nav.near_portal(mesh,0,1,m,1.5),'Valid nearby detail edge missed')
    assert(not nav.near_portal(mesh,0,1,m,1.1),'No detail crossing within radius')
    assert(not nav.near_portal(mesh,0,1,{x=5,y=2,z=3},1.5),'Wrong level accepted')
end
print('Synthetic detailed portal hole and floor rejection passed')

if arg[1] then
    local nav=dofile('modules/pnav.lua')
    local no=function()end
    local mesh=assert(nav.load(arg[1],no))
    -- Earlier test.4 trace: exact player polygon was two portals ahead.
    -- Nearest edge projection lands in a detail hole; a neighboring
    -- sampled point on the same reciprocal portal is valid.
    local logged={x=-449.2953,y=-407.2064,z=-.3280}
    local hit=nav.probe(mesh,logged,no)
    assert(hit.id==18624 and hit.delta<.2)
    local catchRoute=assert(nav.plan(mesh,18908,18624,logged,no))
    assert(#catchRoute==3 and catchRoute[2].poly==18910)
    local n,on,catch=follow.advance({route=catchRoute},nav,mesh,logged)
    assert(n==1 and on and catch and catch.crossings==2)
    print('Exact Jugner detail-gap catch-up reproduced and fixed')
    -- Most recent reverse-direction trip stopped after three unrelated
    -- detours, while steering a multi-portal shortcut from polygon 17619.
    local stalled={x=-409.467,y=-355.296,z=-.196}
    local final={x=-583.857,y=-441.110,z=-6.844}
    local startId,goalId=nav.pair(mesh,nav.start(mesh,stalled,no),nav.goal(mesh,final,no),no)
    assert(startId==17619)
    local shortJob={route=assert(nav.plan(mesh,startId,goalId,final,no))}
    follow.target(shortJob,nav,mesh,stalled)
    assert(shortJob.lookahead and shortJob.lookahead.index<#shortJob.route-1)
    assert(follow.retry_crossing(shortJob,nav,mesh,stalled,nav.probe(mesh,stalled,no)))
    local shortTarget=follow.target(shortJob,nav,mesh,stalled)
    assert(shortJob.lookahead.index==#shortJob.route-1 and nav.inside(mesh,17620,shortTarget))
    print('Latest Jugner stall: verified shorter alternative steering target')
    local failure={x=224.6333,y=392.7881,z=.7793}
    local dest={x=-583.857,y=-441.110,z=-6.844}
    local a,b=nav.pair(mesh,nav.start(mesh,failure,no),nav.goal(mesh,dest,no),no)
    assert(a==3659 and b==19410)
    local route=assert(nav.plan(mesh,a,b,dest,no))
    local size=#route
    assert(route[size].poly==3659 and route[size-1].poly==3658 and route[size-2].poly==3855)
    j={route=route}
    local onTriangle={x=mesh.cx[3658],y=mesh.cy[3658],z=mesh.cz[3658]}
    assert(follow.advance(j,nav,mesh,onTriangle)==size-1)
    r=assert(follow.recover(j,nav,mesh,failure))
    assert(r.expected==3658 and r.actual==3659 and r.restored==1)
    assert(#j.route==size)
    -- Walk the actual local narrow passage in the motion model. This
    -- checks geometry/cursor handling, not the game's physics or collision.
    for _,step in ipairs({.20,.27,.35,.45,.60}) do
        local m={x=failure.x,y=failure.y,z=failure.z}
        local pnav=assert(nav.plan(mesh,a,b,dest,no))
        j={route=pnav}
        for k=1,80 do
            local n=follow.advance(j,nav,mesh,m)
            if n<=size-2 then break end
            local v=j.route[n]
            if not nav.inside(mesh,v.poly,m) then assert(follow.recover(j,nav,mesh,m),'Left the corridor');v=j.route[#j.route] end
            local d
            v,d=follow.target(j,nav,mesh,m)
            local dx,dy=v.x-m.x,v.y-m.y
            assert(d>.0001)
            m.x=m.x+step*dx/d;m.y=m.y+step*dy/d
            local hit=nav.probe(mesh,m,no)
            assert(hit.id,'Motion model left mesh')
            m.z=hit.z+.56
        end
        assert(#j.route<=size-2,'Failed to traverse narrow Jugner triangle')
    end
    print('Actual Jugner incident: exact logged point restored; narrow triangle crossed at five simulated step sizes')
    -- Reproduce the second live failure: two successful rollbacks, then a
    -- third return to 3659 despite the narrow-turn lookahead.
    local retry={x=224.5208,y=392.7846,z=.7881}
    j={route=assert(nav.plan(mesh,a,b,dest,no))}
    for k=1,2 do
        follow.advance(j,nav,mesh,onTriangle)
        assert(follow.recover(j,nav,mesh,retry))
    end
    follow.advance(j,nav,mesh,onTriangle)
    assert(not follow.recover(j,nav,mesh,retry))
    local detour=assert(follow.detour(j,nav.probe(mesh,retry,no),false))
    assert(detour.from==3659 and detour.to==3658)
    local alternative=assert(nav.plan(mesh,detour.from,detour.target.poly,detour.target,no,j.avoid))
    assert(alternative[#alternative].poly==3659 and alternative[#alternative-1].poly~=3658)
    local function length(points)
        local total,prev=0,retry
        for i=#points,1,-1 do
            local p=points[i];total=total+math.sqrt((p.x-prev.x)^2+(p.y-prev.y)^2);prev=p
        end
        return total
    end
    -- The next live trace reported a 0.09-yalm position update after
    -- stopping. Ensure that the real reverse portal is present and that
    -- the recovery route can start from the actual triangle.
    local drift={x=224.5180,y=392.7838,z=.7883}
    local actual=nav.probe(mesh,drift,no)
    assert(actual.id==3658)
    assert(not nav.inside(mesh,3659,drift))
    local back=assert(nav.plan(mesh,actual.id,3659,alternative[#alternative],no,j.avoid))
    assert(#back==2 and back[2].poly==3658)
    alternative[#alternative+1]=back[2]
    local reversed={route=alternative}
    local pos={x=drift.x,y=drift.y,z=drift.z}
    local initial=#alternative
    for i=1,50 do
        if follow.advance(reversed,nav,mesh,pos)<initial then break end
        local v,d=follow.target(reversed,nav,mesh,pos)
        assert(d>.0001)
        pos.x=pos.x+.20*(v.x-pos.x)/d;pos.y=pos.y+.20*(v.y-pos.y)/d
        local h=nav.probe(mesh,pos,no)
        assert(h.id,'Reverse portal model left mesh')
        pos.z=h.z+.56
    end
    assert(#alternative<initial,'Reverse portal model did not enter original polygon')
    -- Rebuild for distance summary; the follower consumes waypoints.
    alternative=assert(nav.plan(mesh,detour.from,detour.target.poly,detour.target,no,j.avoid))
    print('Actual Jugner post-stop drift: verified reverse portal from 3658 to 3659')
    local slipped={x=124.2513,y=172.4258,z=2.9767}
    local actual=nav.probe(mesh,slipped,no)
    assert(actual.id==7720 and nav.neighbor(mesh,7724,7720,slipped))
    local intended=assert(nav.plan(mesh,7724,b,dest,no))
    local j2={route=intended}
    local rejoin=assert(follow.rejoin(j2,nav,mesh,slipped,actual))
    assert(rejoin.from==7720 and rejoin.to==7724 and rejoin.target.poly==b)
    assert(nav.plan(mesh,rejoin.from,rejoin.target.poly,rejoin.target,no))
    print('Actual Jugner second slope: same-floor adjacent rejoin to original destination passed')
    print(('Actual Jugner detour: %d crossings, %.1f yalms; first crossing %d -> %d (original %.1f yalms)'):format(
        #alternative-1,length(alternative),3659,alternative[#alternative-1].poly,length(route)))
end

if arg[1] then
    local nav=dofile('modules/pnav.lua')
    local mesh=assert(nav.load(arg[1],function()end))
    local m={x=368.5984,y=417.3170,z=-.8818}
    local hit=nav.probe(mesh,m,function()end)
    assert(hit.id==nil and hit.nearest==nil)
    local goal={x=584.034,y=558.296,z=-5.697,poly=1112}
    local route=assert(nav.plan(mesh,3407,1112,goal,function()end))
    -- Use incident's exact current and next polygons, independent of A*
    -- tie-breaking, with the incident's actual ultimate goal.
    local job={route={goal,{x=367.855,y=414.985,z=-.885,poly=3414},
        {x=367.855,y=414.985,z=-.885,poly=3407}}}
    local plan=assert(follow.edge_rejoin(job,nav,mesh,m,hit))
    assert(plan.from==3493)
    assert(nav.plan(mesh,plan.from,goal.poly,goal,function()end))
    print('Real Jugner release-test boundary, verified entry and downstream route passed')
end
