local map=assert(loadfile('modules/journey_map.lua'))()
local function p(x,y)return{x=x,y=y}end
local nav={map_polygons=function(mesh,bounds,route,visit,pause)
    assert(mesh=='mesh');assert(bounds.minX<0 and bounds.maxX>20)
    visit({p(0,-2),p(10,-2),p(10,8),p(0,8)})
    pause()
end}
local yields=0
local route={p(20,4),p(10,4),p(10,0)}
local m,bytes=map.build(nav,'mesh',route,p(0,0),function()yields=yields+1 end)
assert(m.width==160 and m.height==80 and #bytes==38454 and bytes:sub(1,2)=='BM' and yields>0)
assert(bytes:sub(55):find(string.char(255,209,103),1,true),'Missing route color')
assert(bytes:sub(55):find(string.char(156,225,111),1,true),'Missing start color')
assert(bytes:sub(55):find(string.char(85,181,255),1,true),'Missing goal color')
local x,y=map.project(m,p(0,0));assert(x>0 and x<1 and y>0 and y<1)
assert(not map.project(m,p(1000,1000)))
local tmp=os.tmpname()
os.remove(tmp)
-- Test bounded cache rotation without depending on a host directory.
local old=io.open
local written={}
io.open=function(path,mode)
    assert(mode=='wb')
    return {write=function(_,data)written[path]=data;return true end,close=function()return true end}
end
local render=map.open('cache/',function(d)assert(d=='cache/');return true end)
for i=1,10 do
    local r=render(nav,'mesh',route,p(0,0),function()end)
    assert(r.generation==i and r.path==('cache/journey-map-%d.bmp'):format((i-1)%8+1))
end
io.open=old
local n=0;for _,v in pairs(written) do n=n+1;assert(#v==38454) end
assert(n==8)
print('Journey map: valid BMP, route/start/goal colors, projection, cooperative pauses and bounded cache OK')
