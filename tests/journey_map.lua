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
assert(m.width==224 and m.height==128 and #m.pixels==224*128 and #bytes==54+224*128*3 and bytes:sub(1,2)=='BM' and yields>0)
assert(bytes:sub(55):find(string.char(255,216,101),1,true),'Missing route color')
assert(bytes:sub(55):find(string.char(172,232,123),1,true),'Missing start color')
assert(bytes:sub(55):find(string.char(91,189,255),1,true),'Missing goal color')
local x,y=map.project(m,p(0,0));assert(x>0 and x<1 and y>0 and y<1)
assert(not map.project(m,p(1000,1000)))
local no=function()end
local view={id=4,mapRevision=10,index=2,legs={{zone=1,source='mesh',completed=true,map=m},
    {zone=2,source='mesh',map=m},{zone=1,source='preview',map=m},{zone=3,source='direct'}}}
local function name(z)return 'Area '..z end
local a,ab=map.atlas(view,'atlas',name,no)
assert(a.width==512 and #ab==54+a.width*a.height*3 and a.id==4 and a.revision==10 and a.mode=='atlas')
assert(a.boxes[1].x<a.boxes[2].x and a.boxes[3].y>a.boxes[2].y and not a.boxes[4])
assert(a.boxes[3].x==a.boxes[2].x,'Repeated zone must have its own separate map panel')
assert(ab:find(string.char(175,193,113),55,true),'Missing completed path')
assert(ab:find(string.char(191,179,169),55,true),'Missing future preview path')
local localMap=map.atlas(view,'local',name,no)
assert(localMap.boxes[2] and not localMap.boxes[1] and not localMap.boxes[3])
local old=io.open
local written={}
io.open=function(path,mode)
    assert(mode=='wb')
    return {write=function(_,data)written[path]=data;return true end,close=function()return true end}
end
local render=map.open('cache/',function(d)assert(d=='cache/');return true end)
for i=1,6 do
    local r=render(view,'atlas',name,no)
    assert(r.generation==i and r.path==('cache/journey-atlas-%d.bmp'):format((i-1)%4+1))
end
io.open=old
local n=0;for _,v in pairs(written) do n=n+1;assert(#v==#ab) end
assert(n==4)
print('Journey atlas: valid BMP, colors, repeat-zone cards, full and local views, bounded texture cache OK')
