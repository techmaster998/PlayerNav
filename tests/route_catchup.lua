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
