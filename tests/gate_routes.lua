local nav=dofile('modules/pnav.lua')
local cache=dofile('modules/gate_routes.lua')
local no=function()end
local function p(x,y,z,poly)return {x=x,y=y,z=z,poly=poly}end
local function u16(n)return string.char(n%256,math.floor(n/256))end
local f={[0]='\0\0\0\0',[8]='\0\0\0\65'}
local function v(x,y,z)return f[x]..f[y]..f[z] end
-- Two reciprocal triangles, diagonal portal at (4,4).
local bytes='PNAV'..u16(1)..u16(4)..u16(2)..v(0,0,0)..v(8,0,0)..v(0,8,0)..v(8,8,0)..
    string.char(3)..u16(0)..u16(1)..u16(2)..u16(65535)..u16(1)..u16(65535)..
    string.char(3)..u16(2)..u16(1)..u16(3)..u16(0)..u16(65535)..u16(65535)
local file=os.tmpname()
local w=assert(io.open(file,'wb'));w:write(bytes);w:close()
local g=nav.load(file,no);os.remove(file)
local target=p(7,7,0,1)
local stored={hash=cache.fingerprint(bytes,no),route={target,p(999,999,0,0)}}
local route=assert(nav.cached_plan(g,0,1,target,stored,no))
assert(#route==2 and route[2].x==4 and route[2].y==4,'Reconstruct actual mesh portal, never serialized XY')
assert(not nav.cached_plan(g,0,1,target,stored,no,{[0]={[1]=true}}),'Avoided live edge reused')
assert(not nav.cached_plan(g,1,1,target,stored,no),'Wrong arrival polygon reused')
assert(not nav.cached_plan(g,0,1,p(6,7,0),stored,no),'Different goal reused')
stored.hash=stored.hash+1
assert(not nav.cached_plan(g,0,1,target,stored,no),'Stale mesh reused')
stored.hash=cache.fingerprint(bytes,no)
local resumed,how=nav.resume_cached(g,{id=0},{id=1},target,stored,no)
assert(how=='exact' and #resumed==2 and resumed[2].x==4)
resumed,how=nav.resume_cached(g,{id=1},{id=1},target,stored,no)
assert(how=='suffix' and #resumed==1)
local short={hash=stored.hash,route={target}}
resumed,how=nav.resume_cached(g,{id=0},{id=1},target,short,no)
assert(how=='adjacent' and #resumed==2 and resumed[2].poly==0 and resumed[2].x==4)
assert(not nav.resume_cached(g,{id=0},{id=1},target,short,no,{[0]={[1]=true}}))
assert(not nav.resume_cached(g,{id=0},{id=1},target,stored,no,{[0]={[1]=true}}))
assert(not nav.resume_cached(g,{id=nil},{id=1},target,stored,no))
assert(not nav.resume_cached(g,{id=0},{id=0},target,stored,no))
assert(not nav.resume_cached(g,{id=0},{id=1},p(6,7,0),stored,no))
stored.hash=stored.hash+1
assert(not nav.resume_cached(g,{id=0},{id=1},target,stored,no))
stored.hash=stored.hash-1
assert(nav.near_connected(g,0,1,no) and not g.regions)
print('Cached arrival exact/suffix/neighbor, floor, fingerprint and avoid checks passed')


local old=io.open
local rows={'PNROUTE1\t2\t12\t34\t56','c1\tc2\t5\t0,0,0\t1,3,4,0'}
io.open=function(path,mode)
    assert(path=='data/gate-routes/2-12-34-56.tsv')
    return {read=function()return rows[1]end,lines=function()
        local i=1;return function()i=i+1;return rows[i]end end,close=no}
end
local c=assert(cache.load('data/',2,12,34,56,'c1','c2',5,p(0,0,0),p(3,4,0),no))
assert(c.distance==5 and c.route[1].poly==1)
local corrected=p(0,0,.3)
local height=assert(cache.load('data/',2,12,34,56,'c1','c2',5,corrected,p(3,4,0),no))
assert(cache.same_origin(height.origin,corrected) and height.certificateOrigin.z==0)
assert(not cache.load('data/',2,12,34,56,'c1','c2',5,p(0,0,2),p(3,4,0),no),'Wrong floor')
assert(not cache.load('data/',2,12,34,56,'c1','c2',5,p(0,0,0),p(4,4,0),no),'Wrong endpoint')
rows[2]='c1\tc2\t5\t0,0,0\t1,3,4,0\t0,100,100,0'
assert(not cache.load('data/',2,12,34,56,'c1','c2',5,p(0,0,0),p(3,4,0),no),'Forged distance')
io.open=old

windower={addon_path='./'}
local crossings=dofile('modules/crossings.lua')
-- A verified cached corridor proves the exit approach without flooding the
-- region. Trigger samples still use the live mesh and reject wrong floors.
local gate={from=1,to=2,a=p(7,7,0),b=p(7,6,0)}
local hit=nav.start(g,p(1,1,0),no)
local approach=nav.probe(g,gate.a,no)
local prepared=assert(nav.resume_cached(g,hit,approach,gate.a,stored,no))
assert(crossings.bind(nav,g,hit,gate,no,prepared,approach))
assert(not g.regions,'Valid cached exit must not label the entire region')
gate.b=p(20,20,0)
assert(not crossings.bind(nav,g,hit,gate,no,prepared,approach),'Cached path must not bypass crossing validation')

local function e(key,from,to)return{key=key,from=from,to=to,a=p(0,0,0),b=p(1,0,0),arrival=p(0,0,0),auto=true}end
local a,b,c,d,f=e('c1',1,2),e('c2',2,3),e('c3',1,4),e('c4',4,5),e('c5',5,3)
local graph={[1]={[2]={a},[4]={c}},[2]={[3]={b}},[4]={[5]={d}},[5]={[3]={f}}}
local costs={c1=5,c2=500,c3=5,c4=8,c5=5}
local function cost(_,edge)return costs[edge.key]end
local trip=assert(crossings.cost_route(1,3,function()return true end,p(0,0,0),nil,nil,nil,graph,no,cost))
assert(#trip==3 and trip[1].key=='c3','Longer zone sequence must win for lower walking cost')
costs.c2=1
trip=assert(crossings.cost_route(1,3,function()return true end,p(0,0,0),nil,nil,nil,graph,no,cost))
assert(#trip==2 and trip[1].key=='c1','Live cost change not reflected')
trip=assert(crossings.cost_route(1,3,function()return true end,p(0,0,0),nil,function(_,edge)return edge.key~='c2'end,nil,graph,no,cost))
assert(#trip==3,'Live gate rejection not respected')
trip=assert(crossings.cost_route(1,3,function()return true end,p(0,0,0),nil,nil,nil,graph,no,cost,function(e)return e.key=='c2' and 1000 or 0 end))
assert(#trip==3,'Live final endpoint cost not respected')
print('Offline route format, fingerprint, reciprocal corridor, arrival, dynamic avoid and live weighted selection OK')
