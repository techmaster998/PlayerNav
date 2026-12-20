-- A straight corridor with deliberately alternating portal midpoints.
-- Lookahead must cross actual edges, not follow the zigzag midpoints.
local nav=dofile('modules/pnav.lua')
local follow=dofile('modules/route_follow.lua')
local no=function()end
local function u16(n)return string.char(n%256,math.floor(n/256))end
local f={[-2]=string.char(0,0,0,192),[0]=string.char(0,0,0,0),
    [2]=string.char(0,0,0,64),[4]=string.char(0,0,128,64),
    [6]=string.char(0,0,192,64),[8]=string.char(0,0,0,65),
    [10]=string.char(0,0,32,65),[12]=string.char(0,0,64,65),[14]=string.char(0,0,96,65),[16]=string.char(0,0,128,65),[18]=string.char(0,0,144,65)}
local function fixture(count)
local bytes='PNAV'..u16(1)..u16((count+1)*2)..u16(count)
for i=0,count do
    local low=i%2==0 and -2 or 0
    bytes=bytes..f[2*i]..f[low]..f[0]..f[2*i]..f[low+4]..f[0]
end
for i=0,count-1 do
    bytes=bytes..string.char(4)..u16(2*i)..u16(2*i+2)..u16(2*i+3)..u16(2*i+1)..
        u16(65535)..u16(i<count-1 and i+1 or 65535)..u16(65535)..u16(i>0 and i-1 or 65535)
end
local path=os.tmpname()
local file=assert(io.open(path,'wb'));file:write(bytes);file:close()
local g=assert(nav.load(path,no));os.remove(path);return g
end
local g=fixture(6)
local origin={x=.5,y=1,z=0}
local goal={x=11.5,y=1,z=0}
local r=assert(nav.plan(g,0,5,goal,no))
assert(#r==6)
local job={route=r}
local v=follow.target(job,nav,g,origin)
assert(v.x==goal.x and v.y==goal.y and job.lookahead.index==1,'Expected a straight shot through five portals')
-- If collision blocks a long shortcut, retry one real edge rather than
-- skip polygons or blacklist a valid crossing immediately.
local retry={route=assert(nav.plan(g,0,5,goal,no))}
follow.target(retry,nav,g,origin)
assert(follow.retry_crossing(retry,nav,g,origin,nav.probe(g,origin,no)))
local short=follow.target(retry,nav,g,origin)
assert(retry.lookahead.index==#retry.route-1 and nav.inside(g,1,short))
assert(not follow.retry_crossing(retry,nav,g,origin,nav.probe(g,origin,no)))
-- The same target is retained even after traversing several polygons.
local p={x=7,y=1,z=0}
local n,on=follow.advance(job,nav,g,p)
assert(n==3 and on and job.route[n].poly==3,'Did not advance through certified corridor')
v=follow.target(job,nav,g,p)
assert(v.x==goal.x and v.y==goal.y)
-- Wrong floor must not certify the path, nor permit a skip.
local wrong={x=7,y=1,z=5}
assert(not nav.smooth(g,wrong,job.route,job.lookahead))
n,on=follow.advance(job,nav,g,wrong)
assert(not on and n==3)
-- Without a certified lookahead, a distant polygon cannot advance cursor.
job={route=assert(nav.plan(g,0,5,goal,no))}
n,on=follow.advance(job,nav,g,{x=7,y=1,z=0})
assert(not on and n==6)
-- Rejoin only a real adjacent floor near its shared portal.
local m={x=2.1,y=1,z=0}
assert(nav.neighbor(g,0,1,m) and not nav.neighbor(g,0,2,m))
assert(not nav.neighbor(g,0,1,{x=3.9,y=1,z=0}))
assert(not nav.neighbor(g,0,1,{x=2.1,y=1,z=4}))
local hit=nav.probe(g,m,no)
assert(follow.rejoin(job,nav,g,m,hit))
assert(not follow.rejoin(job,nav,g,m,hit),'Repeated rejoining must be bounded')
print('Five-portal straight steering, stable target, verified cursor and adjacent rejoining OK')

local long=fixture(9)
local far={x=17.5,y=1,z=0}
local longJob={route=assert(nav.plan(long,0,8,far,no))}
local aim=follow.target(longJob,nav,long,origin)
assert(aim.x==far.x and aim.y==far.y and longJob.lookahead.index==1,'Eight portal direct route should be safely recognized')
assert(not nav.smooth(long,{x=.5,y=1,z=4},longJob.route,longJob.lookahead))
print('Extended verified lookahead rejects wrong floor and cuts eight portal zigzag')
