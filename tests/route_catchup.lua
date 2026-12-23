-- Thin polygons, e.g. stairs or a narrow turn: a delayed game sample
-- can land three portals ahead of the steering point. Exercise the actual
-- PNAV reciprocal portal checks, not a pre-certified shortcut.
local nav=dofile('modules/pnav.lua')
local follow=dofile('modules/route_follow.lua')
local no=function()end
local function u16(n)return string.char(n%256,math.floor(n/256))end
local f={[0]=string.char(0,0,0,0),[.5]=string.char(0,0,0,63),
    [1]=string.char(0,0,128,63),[1.5]=string.char(0,0,192,63),
    [2]=string.char(0,0,0,64),[2.5]=string.char(0,0,32,64),[3]=string.char(0,0,64,64)}
local bytes='PNAV'..u16(1)..u16(14)..u16(6)
for i=0,6 do bytes=bytes..f[i*.5]..f[0]..f[0]..f[i*.5]..f[2]..f[0] end
for i=0,5 do
    bytes=bytes..string.char(4)..u16(2*i)..u16(2*i+2)..u16(2*i+3)..u16(2*i+1)..
        u16(65535)..u16(i<5 and i+1 or 65535)..u16(65535)..u16(i>0 and i-1 or 65535)
end
local path=os.tmpname()
local file=assert(io.open(path,'wb'));file:write(bytes);file:close()
local g=assert(nav.load(path,no));os.remove(path)
local goal={x=2.8,y=1,z=0}
local function job() return {route=assert(nav.plan(g,0,5,goal,no))} end
local m={x=1.75,y=1,z=.2}
local j=job()
local n,on,catch=follow.advance(j,nav,g,m)
assert(on and n==3 and catch.crossings==3 and catch.actual==3 and catch.expected==0)
assert(j.route[3].poly==3 and j.route[1].poly==5 and #j.recentRoute==2 and j.recentRoute[2].poly==2)
assert(not j.lookahead,'Old steering certificate must be discarded')
-- A loose inside() match alone is insufficient. Prove the exact nearest
-- floor and matching route ID before changing the cursor.
j=job()
n,on=follow.advance(j,nav,g,{x=m.x,y=m.y,z=1.3})
assert(n==6 and not on,'Wrong-floor catch-up')
local probe=nav.probe
nav.probe=function()return {id=99,delta=.2}end
j=job();n,on=follow.advance(j,nav,g,m)
assert(n==6 and not on,'Unrelated floor catch-up')
nav.probe=probe
-- An intervening nonreciprocal/missing edge cannot be skipped.
local near=nav.near_portal
nav.near_portal=function(mesh,a,b,p,r)
    return not (a==1 and b==2) and near(mesh,a,b,p,r)
end
j=job();n,on=follow.advance(j,nav,g,m)
assert(n==6 and not on,'Skipped a missing portal')
nav.near_portal=near
print('Observed three-portal catch-up, correct floor, and missing-edge rejection OK')

-- Optional reproduction with the exact Northern San d'Oria PNAV.
if arg[1] then
    local g=assert(nav.load(arg[1],no))
    assert(g.count==2180 and #g.data==240853)
    local dest={x=134.925,y=127.636,z=0}
    local goal=assert(nav.goal(g,dest,no).id)
    assert(goal==684)
    for _,step in ipairs({.20,.27,.35,.45,.60}) do
        local m={x=112.6308,y=103.1059,z=0}
        local j={route=assert(nav.plan(g,1107,goal,dest,no))}
        assert(#j.route==17)
        local n,on,catch=follow.advance(j,nav,g,m)
        assert(n==14 and on and catch.expected==1107 and catch.actual==1101 and catch.crossings==3)
        local arrived=false
        for k=1,500 do
            local n,on=follow.advance(j,nav,g,m)
            assert(on,'Left planned corridor in motion model')
            local v,d=follow.target(j,nav,g,m)
            if n==1 and d<=.7 then arrived=true;break end
            local s=math.min(step,d)
            m.x=m.x+s*(v.x-m.x)/d;m.y=m.y+s*(v.y-m.y)/d
            local hit=nav.probe(g,m,no)
            assert(hit.id,'Left mesh in motion model')
            m.z=hit.z+.20
        end
        assert(arrived,'Did not reach church after catch-up')
    end
    print('Exact city incident: caught up by 3 polygons and reached church at five simulated movement step sizes')
end

-- A confirmed upcoming polygon can re-anchor while STOPPED even if an
-- earlier portal fails the old radius/height check. Do not authorize
-- movement through that earlier edge; the caller must run full A* again.
local slipped={x=1.25,y=1,z=.2}
local rejoinJob=job()
local exact=assert(nav.probe(g,slipped,no))
assert(exact.id==2)
local origNear=nav.near_portal
nav.near_portal=function(mesh,a,b,p,r)
    if a==0 and b==1 then return false end
    return origNear(mesh,a,b,p,r)
end
local _,inside=follow.advance(rejoinJob,nav,g,slipped)
assert(not inside)
local rejoin=assert(follow.rejoin(rejoinJob,nav,g,slipped,exact))
assert(rejoin.from==2 and rejoin.to==0 and rejoin.rejoin and not rejoinJob.avoid)
assert(nav.plan(g,rejoin.from,rejoin.target.poly,rejoin.target,no))
assert(not follow.rejoin(rejoinJob,nav,g,slipped,exact))
local reciprocal=nav.reciprocal
nav.reciprocal=function(mesh,a,b)return not (a==0 and b==1) and reciprocal(mesh,a,b)end
assert(not follow.rejoin(job(),nav,g,slipped,exact),'Missing reciprocal edge re-anchor')
nav.reciprocal=reciprocal
assert(not follow.rejoin(job(),nav,g,{x=slipped.x,y=slipped.y,z=4},{id=2,delta=4}),'Wrong floor')
nav.near_portal=origNear
print('Stopped re-anchor to exact upcoming corridor polygon; no missing links or wrong floors')

-- Optional exact logged Jugner incident (second argument for compatibility
-- with the existing optional Northern San d’Oria fixture).
if arg[2] then
    local mesh=assert(nav.load(arg[2],no))
    local dest={x=584.034,y=558.296,z=-5.697}
    local start={x=-583.857,y=-445.610,z=-5.945}
    local route=assert(nav.plan(mesh,assert(nav.start(mesh,start,no).id),assert(nav.goal(mesh,dest,no).id),dest,no))
    assert(#route==319 and route[#route].poly==19736)
    route[#route]=nil
    local m={x=-572.012,y=-443.8787,z=-2.0691}
    local hit=nav.probe(mesh,m,no)
    assert(hit.id==19572 and route[#route].poly==19731)
    local j={route=route}
    local _,on=follow.advance(j,nav,mesh,m)
    assert(not on,'Reproduce original rejected catch-up')
    local r=assert(follow.rejoin(j,nav,mesh,m,hit))
    assert(r.from==19572 and r.to==19731 and r.rejoin)
    local new=assert(nav.plan(mesh,r.from,r.target.poly,r.target,no))
    assert(new[#new].poly==19572 and new[1].poly==1112)
    print('Exact latest Jugner route exit: successful stopped re-anchor and alternate route to destination')
end
