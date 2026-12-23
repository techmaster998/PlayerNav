-- From the PlayerNav checkout root: lua5.1 tools/performance/benchmark.lua
local nav=dofile('modules/pnav.lua')
local atlas=dofile('modules/journey_map.lua')
local projection=dofile('modules/game_atlas.lua')
local function noop()end
local function measure(name,n,fn)
    local times={}
    for i=1,n+3 do
        local t=os.clock()
        fn()
        if i>3 then times[i-3]=(os.clock()-t)*1000 end
    end
    table.sort(times)
    local function q(p)return times[math.ceil(p*n)]end
    print(('%s\t%d\t%.3f\t%.3f\t%.3f\t%.3f'):format(name,n,q(.5),q(.95),q(.99),q(1)))
end
print(_VERSION, jit and jit.version or 'interpreter')
print('case\tn\tp50_ms\tp95_ms\tp99_ms\tmax_ms')
local function u16(n)return string.char(n%256,math.floor(n/256))end
local function float(n)
    if n==0 then return string.rep('\0',4) end
    local e=0
    while n>=2 do n=n/2;e=e+1 end
    local bits=(127+e)*8388608+(n-1)*8388608
    return u16(bits%65536)..u16(math.floor(bits/65536))
end
local size=48
local function poly(x,y)
    if x<0 or y<0 or x>=size or y>=size then return 65535 end
    return y*size+x
end
local bytes={'PNAV',u16(1),u16((size+1)^2),u16(size^2)}
for y=0,size do for x=0,size do bytes[#bytes+1]=float(x)..float(y)..float(0) end end
for y=0,size-1 do for x=0,size-1 do
    local i=y*(size+1)+x
    bytes[#bytes+1]=string.char(4)..u16(i)..u16(i+1)..u16(i+size+2)..u16(i+size+1)..
        u16(poly(x,y-1))..u16(poly(x+1,y))..u16(poly(x,y+1))..u16(poly(x-1,y))
end end
local path=os.tmpname()
local f=assert(io.open(path,'wb'));assert(f:write(table.concat(bytes)));assert(f:close())
local g
measure('mesh_reindex',100,function() nav.clear_cache();g=assert(nav.load(path,noop)) end)
measure('mesh_warm_read',100,function() assert(nav.load(path,noop)==g) end)
os.remove(path)
local a,b={id=0},{id=size^2-1}
local goal={x=size-.5,y=size-.5,z=0}
local r
measure('astar',100,function() r=assert(nav.plan(g,a.id,b.id,goal,noop));assert(#r==2*size-1) end)
local saved={route=r,hash=nav.route_hash(g,noop)}
measure('validated_resume',300,function()
    local path,why=nav.resume_cached(g,a,b,goal,saved,noop)
    assert(why=='exact' and #path==#r)
end)
local view={id=1,index=1,mapRevision=1,legs={}}
local pix=string.rep(string.char(10,30,50),192*192)
local rec={[0]={map=0,scale=5,x=-256,y=-256,count=1}}
for i=1,7 do
    local points={}
    for j=1,80 do points[j]={x=-180+j*4,y=math.sin(j*.12+i)*160,z=10} end
    view.legs[i]={zone=i,source='offline',map={points=points}}
end
local function provider(leg,current,pause)
    local id,points
    if current then id,points=projection.project(leg.map.points,function(p)return projection.offline(rec,p)end,pause)
    else id,points=projection.projectOffline(rec,leg.map.points,pause) end
    return {id=id,points=points,size=192,pixels=pix}
end
measure('atlas_7_recompose',100,function()
    local result=atlas.atlas(view,'game-atlas',function(i)return 'Test zone '..i end,noop,provider)
    assert(result.gameCount==7)
end)
