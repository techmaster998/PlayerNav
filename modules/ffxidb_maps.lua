-- Optional read-only imported game map / FFXIDB override provider. No plugin commands,
-- hooks, DAT modifications, image downloads or changes to navigation.
local M={}
local BASE,SIZE=512,256 -- standard map canvas, lower-resolution transparent layer
local floor,abs,min,max=math.floor,math.abs,math.min,math.max
local function finite(n) return type(n)=='number' and n==n and abs(n)<1e9 end
local function integer(n) return finite(n) and n>=0 and n%1==0 end
local function be(n,k)
    local t={}
    for i=k,1,-1 do t[i]=string.char(n%256);n=floor(n/256) end
    return table.concat(t)
end
local function le16(n)return string.char(n%256,floor(n/256)%256)end
local function number(s,i,n,little)
    if #s<i+n-1 then return end
    local v=0
    for k=0,n-1 do v=v*256+s:byte(i+(little and n-1-k or k)) end
    return v
end
-- Check dimensions before asking the renderer to load a local image. Only
-- full square map textures are supported; arbitrary crops are not aligned.
local function dimensions(s)
    if s:sub(1,8)=='\137PNG\r\n\26\n' and s:sub(13,16)=='IHDR' then
        return number(s,17,4),number(s,21,4)
    elseif s:sub(1,2)=='BM' then
        local w,h=number(s,19,4,true),number(s,23,4,true)
        if h and h>2147483647 then h=4294967296-h end
        return w,h
    elseif s:sub(1,2)=='\255\216' then
        local i=3
        while i+3<=#s do
            if s:byte(i)~=255 then return end
            while i<=#s and s:byte(i)==255 do i=i+1 end
            local marker=s:byte(i);i=i+1
            if not marker or marker==0xDA or marker==0xD9 then return end
            local len=number(s,i,2)
            if not len or len<2 or i+len-1>#s then return end
            if marker==0xC0 or marker==0xC1 or marker==0xC2 then
                return number(s,i+5,2),number(s,i+3,2)
            end
            i=i+len
        end
    end
end
local function image(path)
    local f=io.open(path,'rb')
    if f then
        local header=f:read(65536) or '';f:close()
        local w,h=dimensions(header)
        if w==h and (w==256 or w==512 or w==1024 or w==2048 or w==4096) then return w end
    end
end
function M.find(root,zone,mapId,addon)
    if not integer(zone) or not integer(mapId) then return end
    -- Respect existing FFXIDB overrides first; otherwise use the locally
    -- imported stock game map. No FFXIDB plugin is required.
    if type(root)=='string' and root~='' then
        root=root:gsub('[/\\]+$','')..'/plugins/FFXIDB/map/'
        for _,sub in ipairs({'maps/',''}) do
            for _,ext in ipairs({'png','jpg','bmp','jpeg'}) do
                local path=root..sub..('%d_%d.%s'):format(zone,mapId,ext)
                local w=image(path)
                if w then return path,w,'override' end
            end
        end
    end
    if type(addon)=='string' and addon~='' then
        local path=addon:gsub('[/\\]+$','')..('/data/map-images/%d_%d.png'):format(zone,mapId)
        local w=image(path)
        if w then return path,w,'game' end
    end
end
function M.point(get,z,p)
    if not get or not p or not finite(p.x) or not finite(p.y) or not finite(p.z) then return end
    local ok,id,x,y=pcall(get,p.x,p.y,p.z)
    if ok and integer(id) and finite(x) and finite(y) and x>=0 and x<=BASE and y>=0 and y<=BASE then
        return {zone=z,map=id,x=x,y=y}
    end
end
-- A small indexed PNG with transparent background. Stored DEFLATE blocks
-- avoid native dependencies, decoding foreign images, or per-frame textures.
local function slowXor(a,b)
    local n,m=0,1
    while a>0 or b>0 do
        if a%2~=b%2 then n=n+m end
        a,b,m=floor(a/2),floor(b/2),m*2
    end
    return n
end
local xor=slowXor
local xorByte=slowXor
local bitlib=type(bit)=='table' and bit.bxor and bit or nil
local bitChecked=false
local function prepareBit(pause)
    if bitChecked then return end
    bitChecked=true
    if not bitlib then local ok,v=pcall(require,'bit');if ok and type(v)=='table' and v.bxor then bitlib=v end end
    if bitlib then
        xor=function(a,b) local n=bitlib.bxor(a,b);return n<0 and n+4294967296 or n end
        xorByte=bitlib.bxor
    else
        -- A tiny nibble lookup replaces 32 individual bit operations per
        -- CRC byte on plain Lua, without a large bitwise dependency.
        local t={}
        for a=0,15 do for b=0,15 do t[a*16+b]=slowXor(a,b) end end
        xorByte=function(a,b)return t[a%16*16+b%16]+16*t[floor(a/16)*16+floor(b/16)] end
        xor=function(a,b)
            local v,m=0,1
            while a>0 or b>0 do
                v=v+t[a%16*16+b%16]*m
                a,b,m=floor(a/16),floor(b/16),m*16
            end
            return v
        end
    end
end
local crcTable
local function crc(s,pause)
    prepareBit(pause)
    if not crcTable then
        crcTable={}
        for n=0,255 do
            local c=n
            for _=1,8 do c=c%2==1 and xor(floor(c/2),3988292384) or floor(c/2) end
            crcTable[n]=c
        end
    end
    local c=4294967295
    for i=1,#s do
        c=xor(floor(c/256),crcTable[xorByte(c%256,s:byte(i))])
        if i%512==0 then pause() end
    end
    return xor(c,4294967295)
end
local function chunk(k,v,pause)
    local s=k..v
    return be(#v,4)..s..be(crc(s,pause),4)
end
local function deflate(s,pause)
    local out={'\120\001'};local a,b=1,0
    for i=1,#s,65535 do
        local n=min(65535,#s-i+1)
        out[#out+1]=string.char(i+n>#s and 1 or 0)..le16(n)..le16(65535-n)..s:sub(i,i+n-1)
    end
    for i=1,#s do
        a=(a+s:byte(i))%65521;b=(b+a)%65521
        if i%1024==0 then pause() end
    end
    out[#out+1]=be(b*65536+a,4)
    return table.concat(out)
end
-- Query only the current zone, keep separate runs on different maps/floors,
-- and never join across an unresolved point. Geometry is display-only.
function M.overlay(points,z,mapId,get,currentZone,pause,shared)
    if not points or #points==0 or currentZone()~=z then return end
    local projected,count={},0
    local certified,complete={},true
    local function add(p,keep,alreadyProjected)
        if currentZone()~=z then return false end
        local q=alreadyProjected and p or M.point(get,z,p)
        projected[#projected+1]=q and q.map==mapId and
            {x=min(SIZE-1,q.x*SIZE/BASE),y=min(SIZE-1,q.y*SIZE/BASE)} or false
        if projected[#projected] then
            count=count+1
            if keep then certified[#certified+1]=q end
        else complete=false end
        if #projected%16==0 then pause() end
        return true
    end
    if shared and shared.id==mapId and shared.points and #shared.points>=2 then
        -- The atlas provider already validated every sampled point against
        -- the current zone API. Reuse that live (never offline) projection.
        for _,p in ipairs(shared.points) do
            if not add({x=p.x,y=p.y,map=mapId},true,true) then return end
        end
    else
        if not add(points[1],true) then return end
        for i=2,#points do
            local a,b=points[i-1],points[i]
            if finite(a.x) and finite(a.y) and finite(a.z) and finite(b.x) and finite(b.y) and finite(b.z) then
                local dx,dy,dz=b.x-a.x,b.y-a.y,b.z-a.z
                local n=max(1,math.ceil(math.sqrt(dx*dx+dy*dy+dz*dz)/8))
                if n>128 then projected[#projected+1]=false;complete=false
                else
                    for j=1,n-1 do
                        local t=j/n
                        if not add({x=a.x+dx*t,y=a.y+dy*t,z=a.z+dz*t}) then return end
                    end
                end
            else complete=false end
            if not add(b,true) or #projected>8192 then return end
        end
    end
    if count==0 then return end
    local pixels,usedRows={},{}
    local function set(x,y,c)
        x,y=floor(x+.5),floor(y+.5)
        if x>=0 and x<SIZE and y>=0 and y<SIZE then pixels[y*SIZE+x]=c;usedRows[y]=true end
    end
    local function line(a,b,c,r)
        local n=max(1,math.ceil(max(abs(b.x-a.x),abs(b.y-a.y))))
        for i=0,n do
            local x,y=a.x+(b.x-a.x)*i/n,a.y+(b.y-a.y)*i/n
            for dx=-r,r do for dy=-r,r do set(x+dx,y+dy,c) end end
            if i%64==0 then pause() end
        end
    end
    for _,style in ipairs({{1,1},{2,0}}) do
        for i=2,#projected do
            if projected[i-1] and projected[i] then line(projected[i-1],projected[i],style[1],style[2]) end
            if i%16==0 then pause() end
        end
    end
    local function dot(p,c)
        if p then
            for x=-4,4 do for y=-4,4 do
                local d=x*x+y*y
                if d<=16 then set(p.x+x,p.y+y,d<=4 and c or 1) end
            end end
        end
    end
    dot(projected[1],3);dot(projected[#projected],4)
    -- A single isolated point on another floor must not be passed off as a route.
    local segment=false
    for i=2,#projected do if projected[i-1] and projected[i] then segment=true;break end end
    if not segment and #projected>1 then return end
    -- Five palette entries fit into four bits. PNG permits indexed
    -- four-bit scanlines; transparent rows can be emitted as one string.
    local rows,chars={},{}
    for a=0,4 do for b=0,4 do chars[a*16+b]=string.char(a*16+b) end end
    local empty=string.rep('\0',1+SIZE/2)
    for y=0,SIZE-1 do
        if usedRows[y] then
            local t={'\0'}
            for x=0,SIZE-1,2 do
                t[#t+1]=chars[(pixels[y*SIZE+x] or 0)*16+(pixels[y*SIZE+x+1] or 0)]
            end
            rows[#rows+1]=table.concat(t)
        else rows[#rows+1]=empty end
        if y%4==0 then pause() end
    end
    local data=table.concat(rows)
    local png='\137PNG\r\n\26\n'..chunk('IHDR',be(SIZE,4)..be(SIZE,4)..string.char(4,3,0,0,0),pause)..
        chunk('PLTE',string.char(0,0,0,10,24,37,86,220,255,109,239,168,255,184,73),pause)..
        chunk('tRNS',string.char(0,255,255,255,255),pause)..
        chunk('IDAT',deflate(data,pause),pause)..chunk('IEND','',pause)
    return png,complete and #certified>=2 and {id=mapId,points=certified} or nil
end
function M.preference(path)
    local f=io.open(path,'r')
    local enabled=false
    if f then enabled=f:read('*l')=='enabled';f:close() end
    return {
        enabled=function()return enabled end,
        set=function(v)
            local f=io.open(path,'w')
            if not f then return nil,'Cannot save FFXIDB map preference.' end
            local ok=f:write(v and 'enabled\n' or 'disabled\n');local closed=f:close()
            if not ok or not closed then return nil,'Cannot save FFXIDB map preference.' end
            enabled=not not v;return true
        end
    }
end
function M.open(w,dir,ensure,zone)
    local generation=0
    return function(view,mode,pause,slot)
        local mapId=tonumber(mode:match('^ffxidb:(%d+)$'))
        local leg=view.legs[view.index]
        if not mapId or not leg or zone()~=leg.zone then
            return nil,'Local route not available on this map.'
        end
        local asset,_,source=M.find(w.windower_path,leg.zone,mapId,w.addon_path)
        if not asset then return nil,'Map image missing; import Game maps in Manager.' end
        local tile=leg.map
        local points=tile and tile.points or leg.source=='arrival' and {view.player or leg.origin}
        if not points then return nil,'Local route not available on this map.' end
        local png,projection=M.overlay(points,leg.zone,mapId,w.ffxi.get_map_data,zone,pause,tile and tile.liveAtlas)
        if not png or zone()~=leg.zone then return nil,'No route on this map floor.' end
        if projection and tile then tile.liveAtlas=projection end
        if not ensure(dir) then return nil,'Cannot create PlayerNav cache.' end
        generation=generation+1
        local path=dir..('ffxidb-route-%d.png'):format(slot or (generation-1)%4+1)
        local f=io.open(path,'wb')
        if not f then return nil,'Cannot save route overlay.' end
        local ok=f:write(png);local closed=f:close()
        if not ok or not closed then return nil,'Cannot save route overlay.' end
        return {asset=asset,assetSource=source,path=path,generation=generation,id=view.id,revision=view.mapRevision,mode=mode,
            width=SIZE,height=SIZE,pixelSize=BASE,zone=leg.zone,mapId=mapId}
    end
end
return M
