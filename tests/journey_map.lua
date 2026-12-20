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
