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

-- A three-zone atlas contains independent imported maps, full paths and a
-- fallback card, even when two visits share a zone ID.
local gameAtlas=assert(loadfile('modules/game_atlas.lua'))()
local projected=gameAtlas.offline({[0]={map=0,scale=5,x=-256,y=-256,count=1}},{x=20,y=40})
assert(projected.x==276 and projected.y==216)
assert(not gameAtlas.offline({[0]={map=0,scale=5,x=-256,y=-256,count=2}},{x=20,y=40}))
local pts={{x=0,y=0,z=0},{x=20,y=0,z=0},{x=20,y=20,z=0}}
local id,qs=gameAtlas.project(pts,function(q)return {map=0,x=q.x+256,y=256-q.y}end,no)
assert(id==0 and #qs==3 and qs[3].y==236)
assert(not gameAtlas.project(pts,function(q)return {map=q.x>10 and 1 or 0,x=q.x+256,y=256-q.y}end,no))
local tile={id=0,points=qs,size=192,pixels=string.rep(string.char(13,67,155),192*192)}
local game,gb=map.atlas(view,'game-atlas',name,no,function(leg,current)
    if leg.zone~=3 and (leg.completed or current) then return tile end
end)
assert(game.gameCount==2 and game.boxes[1].game and game.boxes[2].game and not game.boxes[3].game)
assert(game.boxes[2].mapId==0 and #gb==54+game.width*game.height*3)
assert(gb:find(string.char(13,67,155),55,true),'Imported BGR map background')
assert(gb:find(string.char(255,216,101),55,true),'Current route overlay')
print('Game atlas: offline projection, floor rejection, multiple imported cards and fallback passed')

local lazy=map.capture(route,p(0,0),no)
assert(lazy.lazy and lazy.points and not lazy.pixels)
local v={id=9,mapRevision=1,index=1,legs={{zone=1,source='offline',map=lazy}}}
assert(map.atlas(v,'game-atlas',name,no,function()return tile end).gameCount==1)
assert(lazy.lazy and not lazy.pixels,'Game image unnecessarily rasterized the mesh schematic')
assert(map.atlas(v,'atlas',name,no).boxes[1])
assert(not lazy.lazy and lazy.pixels,'Fallback schematic did not rasterize on demand')
print('Lazy route tile shares captured points and rasterizes only on demand')

-- Every unchanged future card in a revised atlas reuses its raster.
local visits=0
local function provider()visits=visits+1;return tile end
local oldOpen=io.open
io.open=function(path,mode)
    assert(mode=='wb')
    return {write=function(_,v)written[path]=v;return true end,close=function()return true end}
end
local render,clear=map.open('cache/',function()return true end,provider)
local v={id=10,mapRevision=1,index=1,legs={}}
for i=1,4 do v.legs[i]={zone=i,source='offline',map=map.capture(route,p(0,0),no)}end
local first=render(v,'game-atlas',name,no,1)
assert(visits==4)
v.mapRevision=2;v.index=2;v.legs[1].completed=true
local second=render(v,'game-atlas',name,no,1)
assert(visits==6,'Only old and new current cards should redraw')
local _,baseline=map.atlas(v,'game-atlas',name,no,provider)
assert(written[second.path]==baseline,'Incremental composite differs from full render')
clear();visits=0;render(v,'game-atlas',name,no,1);assert(visits==4)
io.open=oldOpen
print('Per-card cache invalidation, exact composite and explicit cache clear passed')

-- A typical seven-zone trip fills a landscape atlas, preserving full-size
-- imported tiles and the serpentine order, with no lossy CPU resampling.
local long={id=11,mapRevision=1,index=1,legs={}}
for i=1,7 do long.legs[i]={zone=i,source='offline',map=map.capture(route,p(0,0),no)} end
local wide,wb=map.atlas(long,'game-atlas',name,no,provider)
assert(wide.layoutVersion==map.layoutVersion and wide.gameCount==7)
assert(wide.width==840 and wide.height==504 and #wb==54+wide.width*wide.height*3)
for i=1,7 do assert(wide.boxes[i].w==192 and wide.boxes[i].h==192) end
assert(wide.boxes[1].x<wide.boxes[2].x and wide.boxes[4].x==wide.boxes[5].x)
assert(wide.boxes[4].y<wide.boxes[5].y and wide.boxes[5].x>wide.boxes[6].x)
-- Verify an actual base-map pixel survived the native scanline copy.
local box=wide.boxes[1]
local off=54+(wide.height-1-box.y)*wide.width*3+box.x*3
assert(wb:sub(off+1,off+3)==tile.pixels:sub(1,3))
local singleMap=map.atlas(long,'game-local',name,no,provider)
assert(singleMap.width==216 and singleMap.boxes[1].w==192)
print('Seven-zone landscape atlas and native game map pixels passed')

-- Offline affine projection has identical endpoints to dense sampling;
-- ambiguous floors, invalid points and out-of-bounds vertices stay rejected.
local records={[0]={map=0,scale=5,x=-256,y=-256,count=1}}
local routePoints={{x=-200,y=160,z=5},{x=220,y=-200,z=11},{x=240,y=0,z=4}}
local expectedId,expected=gameAtlas.project(routePoints,function(q)return gameAtlas.offline(records,q)end,no)
local fastId,fast=gameAtlas.projectOffline(records,routePoints,no)
assert(fastId==expectedId and #fast==#expected)
for i,q in ipairs(fast) do assert(q.map==expected[i].map and q.x==expected[i].x and q.y==expected[i].y) end
assert(not gameAtlas.projectOffline(records,{{x=0,y=0,z=0},{x=300,y=0,z=0}},no))
assert(not gameAtlas.projectOffline(records,{{x=0,y=0,z=0},{x=0,y=0}},no))
assert(not gameAtlas.projectOffline({[0]={map=0,scale=5,x=-256,y=-256,count=2}},routePoints,no))
print('Single-map affine projection equivalence and safety passed')

-- Arrival-only final zone: real provider with a single-map catalog and
-- imported tile; never fabricate route points or a multi-floor mapping.
local open=io.open
local rows='PMAPATLAS1\n3\t0\t5\t-256\t-256\t1\n4\t0\t5\t-256\t-256\t2\n'
io.open=function(path,mode)
    if path=='maps/projections.tsv' then
        local line=0;local lines={'PMAPATLAS1','3\t0\t5\t-256\t-256\t1','4\t0\t5\t-256\t-256\t2'}
        return {read=function()line=line+1;return lines[line]end,lines=function()return function()line=line+1;return lines[line]end end,close=function()end}
    elseif path=='maps/3_0.bgr' then return {read=function()return 'PNAT1'..tile.pixels end,close=function()end} end
end
local prov=gameAtlas.open('maps/',function() error('Future zone must not use live map API') end,function()return 2 end)
local arrival={zone=3,source='arrival',origin={x=20,y=40,z=0}}
local single=assert(prov(arrival,false,no))
assert(#single.points==1 and single.points[1].x==276)
assert(not prov({zone=4,source='arrival',origin=arrival.origin},false,no))
local av={id=8,mapRevision=2,index=1,legs={{zone=2,source='mesh',map=m},arrival}}
local am=map.atlas(av,'game-atlas',name,no,prov)
assert(am.gameCount==1 and am.boxes[2].game)
io.open=open
-- Zoomed rendering must actually crop a tile and its projected marker
-- bounds; distinct mode keys preserve the unzoomed cached image.
local zm,zb=map.atlas(view,'local@3',name,no)
assert(zm.boxes[2].crop and zm.boxes[2].crop.w==1/3 and #zb==54+zm.width*zm.height*3)
local gm=map.atlas(view,'game-local@2',name,no,function()return tile end)
assert(gm.gameCount==1 and gm.boxes[2].game and gm.boxes[2].crop.w==.5)
print('Destination arrival map projection and mesh/game zoom crop passed')
