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
function M.offline(records,p)
    if not records or records.invalid or not finite(p.x) or not finite(p.y) then return end
    -- Map bounds alone cannot resolve overlapping floors. Only a zone
    -- with exactly one cataloged map can be projected without the live API.
    local key,r=next(records)
    if not r or r.count~=1 or next(records,key) then return end
    local x,y=p.x*r.scale/5-r.x,-p.y*r.scale/5-r.y
    if x>=0 and x<=512 and y>=0 and y<=512 then return {map=r.map,x=x,y=y} end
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
    return function(leg,current,pause)
        local tile=leg.map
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
        else
            id,points=M.project(tile.points,function(p)return M.offline(projections[leg.zone],p)end,pause)
        end
        if not id then return end
        local f=io.open(root..('%d_%d.bgr'):format(leg.zone,id),'rb')
        if not f then return end
        local data=f:read(192*192*3+6);f:close()
        if not data or #data~=192*192*3+5 or data:sub(1,5)~='PNAT1' then return end
        return {id=id,points=points,pixels=data:sub(6),size=192}
    end
end
return M
