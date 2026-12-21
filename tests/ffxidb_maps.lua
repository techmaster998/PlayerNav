local f=assert(loadfile('modules/ffxidb_maps.lua'))()
local function be(n,k)local t={} for i=k,1,-1 do t[i]=string.char(n%256);n=math.floor(n/256) end return table.concat(t) end
local signature='\137PNG\r\n\26\n'
local header=signature..be(13,4)..'IHDR'..be(1024,4)..be(1024,4)
local files,read,write={},0,0
local old=io.open
io.open=function(path,mode)
    if mode=='rb' or mode=='r' then
        read=read+1
        local data=files[path]
        if data then return {read=function()return data end,close=function()return true end} end
    elseif mode=='w' or mode=='wb' then
        write=write+1
        return {write=function(_,v)files[path]=v:gsub(mode=='w' and '\n$' or 'a^','');return true end,close=function()return true end}
    end
end
local setting=f.preference('data/ffxidb-map.txt')
assert(not setting.enabled() and read==1 and write==0)
assert(setting.set(true) and f.preference('data/ffxidb-map.txt').enabled())
assert(setting.set(false) and not f.preference('data/ffxidb-map.txt').enabled())
local path='W:/Windower/plugins/FFXIDB/map/maps/231_0.png'
assert(not f.find('W:/Windower',231,0))
files[path]=header
assert(f.find('W:/Windower/',231,0)==path)
files[path]=signature..be(13,4)..'IHDR'..be(1024,4)..be(512,4)
assert(not f.find('W:/Windower',231,0),'Reject cropped images')
files[path]=header
local imported='W:/Windower/addons/PlayerNav/data/map-images/231_0.png'
local addon='W:/Windower/addons/PlayerNav/'
files[imported]=header
local found,size,source=f.find('W:/Windower',231,0,addon)
assert(found==path and source=='override','User override has priority')
files[path]=nil
found,size,source=f.find('W:/Windower',231,0,addon)
assert(found==imported and source=='game','Imported map works without override')
assert(f.find(nil,231,0,addon)==imported,'FFXIDB plugin not required')
assert(not f.find(nil,232,0,addon),'Never use another zone map')
files[path]=header
local function p(x,y,z)return{x=x,y=y,z=z}end
local zone=231
local function get(x,y,z)return z>=4 and 1 or 0,x,y end
local function current()return zone end
local points={p(32,32,0),p(96,32,0),p(128,32,5),p(300,32,5),p(352,32,0),p(448,32,0)}
local n=0
local png=assert(f.overlay(points,231,0,get,current,function()n=n+1 end))
assert(png:sub(1,8)==signature and n>10)
-- Decode the uncompressed IDAT stream to verify transparency and no
-- straight-line bridge across a different floor.
local function u32(s,i)local a,b,c,d=s:byte(i,i+3);return ((a*256+b)*256+c)*256+d end
local i,idat=9
while i+11<=#png do
    local len=u32(png,i)
    if png:sub(i+4,i+7)=='IDAT' then idat=png:sub(i+8,i+7+len);break end
    i=i+12+len
end
assert(idat)
local parts={};i=3
while i<#idat-3 do
    local final,a,b=idat:byte(i,i+2);local len=a+b*256
    parts[#parts+1]=idat:sub(i+5,i+4+len);i=i+5+len
    if final==1 then break end
end
local data=table.concat(parts)
assert(png:byte(25)==4 and #data==256*129)
local function pixel(x,y)
    local v=data:byte(y*129+math.floor(x/2)+2)
    return x%2==0 and math.floor(v/16) or v%16
end
assert(pixel(16,16)==3 and pixel(35,16)==2 and pixel(224,16)==4 and pixel(100,16)==0)
assert(pixel(1,1)==0)
zone=232;assert(not f.overlay(points,231,0,get,current,function()end))
zone=231;assert(not f.point(function()return 0,600,3 end,231,p(0,0,0)))
assert(not f.point(function()error('unavailable')end,231,p(0,0,0)))
local provider=f.open({windower_path='W:/Windower',addon_path=addon,ffxi={get_map_data=get}},'cache/',function()return true end,current)
local view={id=1,mapRevision=1,index=1,legs={{zone=231,map={points=points}}}}
local m=assert(provider(view,'ffxidb:0',function()end))
assert(m.asset==path and m.assetSource=='override' and m.mapId==0 and m.pixelSize==512 and files[m.path]:sub(1,8)==signature)
files[path]=nil
local stock=assert(provider(view,'ffxidb:0',function()end))
assert(stock.asset==imported and stock.assetSource=='game')
local arrival={id=2,mapRevision=1,index=1,player=p(100,100,0),legs={{zone=231,source='arrival',origin=p(90,90,0)}}}
assert(provider(arrival,'ffxidb:0',function()end),'Arrival-only live map should show a marker')
files[imported]=nil
local missing,reason=provider(view,'ffxidb:0',function()end)
assert(not missing and reason:find('Manager',1,true))
zone=232;assert(not provider(view,'ffxidb:0',function()end))
io.open=old
print('FFXIDB map provider: opt-in, image discovery, dimension checks, valid transparent PNG, separated floors and fallback OK')

-- Whole journey and local overlay can share a verified live projection.
zone=231
local single={p(0,0,0),p(10,10,0)}
local queries=0
local function lookup(x,y,z)queries=queries+1;return 0,x+256,y+256 end
local png,projection=f.overlay(single,231,0,lookup,current,function()end)
assert(png and projection and queries>0)
local before=queries
local reused=assert(f.overlay(single,231,0,lookup,current,function()end,projection))
assert(queries==before and reused==png,'Same map projection recalculated')
print('Shared current-map projection reused without additional game lookups')
