-- Manager's compact static corridor cache. The caller verifies mesh/catalog
-- fingerprints and selects the route live; these files never issue movement.
local M={}
function M.fingerprint(data,pause)
    local h,i,n=0,1,#data
    while i+3<=n do
        local last=math.min(n-3,i+16383)
        for j=i,last,4 do
            local a,b,c,d=data:byte(j,j+3)
            h=(h*923521+a*29791+b*961+c*31+d)%2147483647
        end
        i=i+4*math.floor((last-i)/4+1);pause()
    end
    while i<=n do h=(h*31+data:byte(i))%2147483647;i=i+1 end
    return h
end
local function number(s)
    local n=tonumber(s)
    if n and n==n and math.abs(n)<=200000 then return n end
end
local function point(s,poly)
    local id,x,y,z
    if poly then id,x,y,z=s:match('^(%d+),([^,]+),([^,]+),([^,]+)$') else x,y,z=s:match('^([^,]+),([^,]+),([^,]+)$') end
    x,y,z=number(x),number(y),number(z);id=tonumber(id)
    if x and y and z and (not poly or (id and id>=0 and id<65535)) then return {x=x,y=y,z=z,poly=id} end
end
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function close(a,b)
    return a and b and type(a.z)=='number' and type(b.z)=='number' and distance(a,b)<=.015 and math.abs(a.z-b.z)<1.25
end
-- The static route's arrival is serialized at finite precision. Ignore
-- only sub-cell rounding; meaningful height changes need a fresh preview.
function M.same_origin(a,b)
    return close(a,b) and math.abs(a.z-b.z)<=.05
end
function M.load(root,zone,hash,catalog,extended,entry,exit,expected,origin,goal,pause)
    if not (hash and catalog and entry and exit and expected and origin and goal) then return end
    local f=io.open(root..('gate-routes/%d-%d-%d-%d.tsv'):format(zone,hash,catalog,extended or 0),'r')
    if not f then return end
    local header=f:read('*l')
    if header~= ('PNROUTE1\t%d\t%d\t%d\t%d'):format(zone,hash,catalog,extended or 0) then f:close();return end
    for line in f:lines() do
        local a,b,c,p,tail=line:match('^(c%d+)\t(c%d+)\t([^\t]+)\t([^\t]+)\t(.+)$')
        if a==entry and b==exit then
            f:close()
            local d=tonumber(c);local start=point(p)
            if not d or d~=d or d<0 or math.abs(d-expected)>.01 or not close(start,origin) or #tail>1000000 then return end
            local route={}
            for v in tail:gmatch('[^\t]+') do
                local q=point(v,true)
                if not q or #route>=8192 then return end
                route[#route+1]=q
                if #route%64==0 then pause() end
            end
            if #route==0 or not close(route[1],goal) then return end
            local prev=start;local total=0
            for i=#route,1,-1 do total=total+distance(prev,route[i]);prev=route[i];if i%64==0 then pause() end end
            if math.abs(total-d)>math.max(.02,d*.00001) then return end
            -- The certificate already verified the catalog arrival. Preserve the baked
            -- origin separately, but tag the preview with the requested arrival.
            local rebased=d+distance(origin,route[#route])-distance(start,route[#route])
            return {hash=hash,route=route,origin=origin,certificateOrigin=start,distance=math.max(0,rebased),entry=entry,exit=exit}
        end
        pause()
    end
    f:close()
end
return M
