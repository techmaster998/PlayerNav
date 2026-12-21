-- Imported atlas tiles and offline projections are display-only. The live
-- Windower API remains authoritative for the current zone; never guess floors.
local M={}
local function finite(n)return type(n)=='number' and n==n and math.abs(n)<1e9 end
function M.read(path)
    local f=io.open(path,'r')
    if not f then return {} end
    local out={}
    if f:read('*l')=='PMAPATLAS1' then
        local n=0
        for line in f:lines() do
            n=n+1;if n>4096 then out={};break end
            local z,m,s,x,y,c=line:match('^(%d+)\t(%d+)\t(%d+)\t(-?%d+)\t(-?%d+)\t(%d+)\r?$')
            z,m,s,x,y,c=tonumber(z),tonumber(m),tonumber(s),tonumber(x),tonumber(y),tonumber(c)
            if z and z<=65535 and m<=255 and s>=1 and s<=128 and c>=1 and c<=256 and math.abs(x)<=32768 and math.abs(y)<=32768 then
                out[z]=out[z] or {}
                if out[z][m] then out[z].invalid=true end
                out[z][m]={map=m,scale=s,x=x,y=y,count=c}
            end
        end
    end
    f:close();return out
end
local function single(records)
    if not records or records.invalid then return end
    -- Map bounds alone cannot resolve overlapping floors. Only a zone
    -- with exactly one cataloged map can be projected without the live API.
    local key,r=next(records)
    if r and r.count==1 and not next(records,key) then return r end
end
local function projected(r,p)
    if not finite(p.x) or not finite(p.y) then return end
    local x,y=p.x*r.scale/5-r.x,-p.y*r.scale/5-r.y
    if x>=0 and x<=512 and y>=0 and y<=512 then return {map=r.map,x=x,y=y} end
end
function M.offline(records,p)
    local r=single(records)
    if r then return projected(r,p) end
end
function M.projectOffline(records,points,pause)
    local r=single(records)
    if not r or not points or #points<2 or #points>8192 then return end
    -- A certified single-map projection is affine and its square bounds
    -- are convex: inside endpoints guarantee the complete segment is inside.
    -- Unlike the live floor lookup, no 8-yalm samples are necessary.
    local out={}
    for i,p in ipairs(points) do
        if not finite(p.z) then return end
        local q=projected(r,p)
        if not q then return end
        out[i]=q
        if i%32==0 then pause() end
    end
    return r.map,out
end
function M.project(points,get,pause)
    if not points or #points<2 then return end
    local out,id={},nil
    local n=0
    local function add(p,keep)
        n=n+1;if n>8192 then return false end
        local q=get(p)
        if not q or not finite(q.x) or not finite(q.y) or q.x<0 or q.x>512 or q.y<0 or q.y>512 or (id and id~=q.map) then return false end
        id=q.map
        if keep then out[#out+1]=q end
        if n%16==0 then pause() end
        return true
    end
    if not add(points[1],true) then return end
    for i=2,#points do
        local a,b=points[i-1],points[i]
        if not finite(a.x) or not finite(a.y) or not finite(a.z) or not finite(b.x) or not finite(b.y) or not finite(b.z) then return end
        local dx,dy,dz=b.x-a.x,b.y-a.y,b.z-a.z
        local steps=math.max(1,math.ceil(math.sqrt(dx*dx+dy*dy+dz*dz)/8))
        if steps>512 then return end
        for j=1,steps-1 do
            local t=j/steps
            if not add({x=a.x+dx*t,y=a.y+dy*t,z=a.z+dz*t},false) then return end
        end
        if not add(b,true) then return end
    end
    return id,out
end
function M.open(root,live,zone)
    local projections
    -- Keep the most recently used imported base tiles (24 * 108 KiB).
    -- Never retain full zone collision meshes or a copy of every game map.
    local images,serial={},0
    local function image(z,id)
        serial=serial+1
        local key=z..':'..id
        local e=images[key]
        if e then e.age=serial;return e.pixels end
        local f=io.open(root..('%d_%d.bgr'):format(z,id),'rb')
        if not f then return end
        local data=f:read(192*192*3+6);f:close()
        if not data or #data~=192*192*3+5 or data:sub(1,5)~='PNAT1' then return end
        local n,oldest,age=0,nil,nil
        for k,v in pairs(images) do
            n=n+1;if not age or v.age<age then oldest,age=k,v.age end
        end
        if n>=24 then images[oldest]=nil end
        local pixels=data:sub(6)
        images[key]={pixels=pixels,age=serial}
        return pixels
    end
    return function(leg,current,pause,player)
        local tile=leg.map or (leg.estimate and leg.points and #leg.points>1 and {points=leg.points})
        -- A zone-only trip ends at the arrival point. Project that one
        -- marker without inventing a route or requiring a cached corridor.
        if leg.source=='arrival' and not tile then
            if not projections then projections=M.read(root..'projections.tsv') end
            local p=current and zone()==leg.zone and player or leg.origin
            if not p then return end
            local q
            if current and zone()==leg.zone then q=live(leg.zone,p)
            else q=M.offline(projections[leg.zone],p) end
            if not q or not finite(q.x) or not finite(q.y) or q.x<0 or q.x>512 or q.y<0 or q.y>512 then return end
            local pixels=image(leg.zone,q.map)
            if pixels then return {id=q.map,points={q},pixels=pixels,size=192,focus=q} end
            return
        end
        if not tile or not tile.points then return end
        if not projections then projections=M.read(root..'projections.tsv') end
        local id,points
        if current and zone()==leg.zone and not tile.liveAtlas then
            -- Never apply an offline floor guess over a conflicting live result.
            id,points=M.project(tile.points,function(p)
                if zone()==leg.zone then return live(leg.zone,p) end
            end,pause)
            if id and zone()==leg.zone then tile.liveAtlas={id=id,points=points}
            else tile.liveAtlas=nil;return end
        elseif tile.liveAtlas then
            id,points=tile.liveAtlas.id,tile.liveAtlas.points
        elseif tile.offlineAtlas then
            id,points=tile.offlineAtlas.id,tile.offlineAtlas.points
        else
            id,points=M.projectOffline(projections[leg.zone],tile.points,pause)
            if id then tile.offlineAtlas={id=id,points=points} end
        end
        if not id then return end
        local pixels=image(leg.zone,id)
        if pixels then
            local focus
            if player and current and zone()==leg.zone then
                local q=live(leg.zone,player)
                if q and q.map==id then focus=q end
            end
            return {id=id,points=points,pixels=pixels,size=192,focus=focus}
        end
    end
end
return M
