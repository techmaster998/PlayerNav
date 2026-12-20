-- Exact floor lookup from only the necessary independent PNC1 blocks,
-- followed by a bounded reverse corridor from a Manager-built gate tree.
-- This is a preview certificate, never a replacement for live validation.
local M={}
local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or 'modules/'
local codec=assert(loadfile(dir..'pnav_codec.lua'))()
local detail=assert(loadfile(dir..'pnav_detail.lua'))()
local function u16(s,i) local a,b=s:byte(i,i+1);return a+b*256 end
local function u32(s,i) local a,b,c,d=s:byte(i,i+3);return a+b*256+c*65536+d*16777216 end
local function float(s,i)
    local a,b,c,d=s:byte(i,i+3)
    local e=(d%128)*2+math.floor(c/128);local m=a+b*256+(c%128)*65536
    if e==255 then error('Non-finite endpoint index') end
    local v=e==0 and m*2^-149 or (8388608+m)*2^(e-150)
    if v>200000 then error('Invalid endpoint index bounds') end
    return d>=128 and -v or v
end
-- Lua 5.1 cannot yield through pcall. Protect each decoder with a
-- nested worker and forward its cooperative yield points.
local function work(pause,fn)
    local worker=coroutine.create(fn)
    while true do
        local ok,result=coroutine.resume(worker)
        if not ok then return false end
        if coroutine.status(worker)=='dead' then return true,result end
        pause()
    end
end
local function read(f,offset,n)
    if not f.seek or not f:seek('set',offset) then return end
    local s=f:read(n);if s and #s==n then return s end
end
local function header(f)
    local size=f:seek('end');local s=read(f,0,8)
    if not s or s:sub(1,4)~='PNC1' then return end
    local total=u32(s,5);if total<10 or total>64000000 then return end
    local blocks,offset,remaining,h={},8,total,total
    while remaining>0 do
        local b=read(f,offset,12);if not b then return end
        local n,stored,hash=u32(b,1),u32(b,5),u32(b,9)
        local len=stored%2147483648
        if n~=math.min(65536,remaining) or len<1 or len>n or (stored>=2147483648 and len==n) or offset+12+len>size then return end
        blocks[#blocks+1]={offset+12,n,stored,hash}
        h=(((h*31+n)%2147483647*31+stored)%2147483647*31+hash)%2147483647
        offset=offset+12+len;remaining=remaining-n
    end
    if offset~=size then return end
    return blocks,size,h,total
end
local function locate(f,source,h,dest)
    local blocks,size,signature,total=header(source)
    local np,nc=u32(h,17),u32(h,21)
    if not blocks or size~=u32(h,9) or signature~=u32(h,13) or total~=u32(h,25) or np<1 or np>65535 or nc>500000 then return end
    local key=2147483648+math.floor(dest.x/32)*65536+math.floor(dest.y/32)
    local lo,hi=0,nc-1
    local offset,count
    while lo<=hi do
        local mid=math.floor((lo+hi)/2);local row=read(f,28+12*mid,12);if not row then return end
        local k=u32(row,1)
        if k==key then offset,count=u32(row,5),u32(row,9);break elseif k<key then lo=mid+1 else hi=mid-1 end
    end
    if not offset or count>np or offset<28+12*nc then return end
    local records=read(f,offset,22*count);if not records then return end
    return {np=np,blocks=blocks,total=total,records=records,count=count}
end
-- Open/read in short operations; no handles retained after a lookup.
-- Invalid, stale, outside-edge or ambiguous certificates use normal PNAV.
function M.open(prefix,path,hash,dest,pause)
    local f=io.open(prefix..'.pne','rb');if not f then return end
    local h=read(f,0,28)
    if not h or h:sub(1,4)~='PNE1' or u32(h,5)~=hash then f:close();return end
    local src=io.open(path,'rb');if not src then f:close();return end
    local ok,index=pcall(locate,f,src,h,dest);f:close();src:close()
    if not ok or not index then return end
    pause()
    local cache,queue={},{}
    local function payload(offset,n)
        if offset<10 or n<1 or offset+n>index.total then return end
        local chunks={}
        while n>0 do
            local k=math.floor(offset/65536)+1
            local b=index.blocks[k];if not b then return end
            local raw=cache[k]
            if not raw then
                src=io.open(path,'rb');if not src then return end
                local data=read(src,b[1],b[3]%2147483648);src:close()
                if not data then return end
                local success,result=work(pause,function()
                    return codec.block(data,b[2],b[3],b[4],coroutine.yield)
                end)
                if not success then return end
                raw=result;cache[k]=raw;queue[#queue+1]=k
                if #queue>32 then cache[table.remove(queue,1)]=nil end
                pause()
            end
            local pos=offset%65536+1
            local take=math.min(n,#raw-pos+1);if take<=0 then return end
            chunks[#chunks+1]=raw:sub(pos,pos+take-1);offset=offset+take;n=n-take
        end
        return table.concat(chunks)
    end
    local best,bestZ,bestDelta
    local candidates={}
    for i=0,index.count-1 do
        local r=22*i+1;local s=index.records
        local valid,l,rr,b,t=pcall(function()return float(s,r+2),float(s,r+6),float(s,r+10),float(s,r+14) end)
        if not valid then return end
        if dest.x>=l and dest.x<=rr and dest.y>=b and dest.y<=t then
            local id,off=u16(s,r),u32(s,r+18)
            if id>=index.np then return end
            local d=payload(off,4);if not d then return end
            local nv,nt=u16(d,1),u16(d,3)
            if nv<3 or nv>256 or nt<1 or nt>512 then return end
            d=payload(off,4+12*nv+3*nt);if not d then return end
            local valid,z=pcall(detail.height,{data=d,detail={[id]=1}},id,dest.x,dest.y,float)
            if not valid then return end
            if z and math.abs(z-dest.z)<1.25 then
                local delta=math.abs(z-dest.z)
                candidates[#candidates+1]={id=id,z=z}
                if not bestDelta or delta<bestDelta or (delta==bestDelta and id<best) then best,bestZ,bestDelta=id,z,delta end
            end
        end
        if i%32==0 then pause() end
    end
    if best==nil then return end
    -- Shared edges / coincident components require full pair resolution.
    for _,candidate in ipairs(candidates) do if candidate.id~=best and math.abs(candidate.z-bestZ)<=.10001 then return end end
    return {prefix=prefix,hash=hash,np=index.np,poly=best,target=dest}
end
function M.path(index,key,origin,pause)
    local id=tonumber(key:match('^c(%d+)$'));if not id or not origin or type(origin.z)~='number' then return end
    local f=io.open(index.prefix..'-'..key..'.pnt','rb');if not f then return end
    -- 14 bytes per polygon; read once instead of hundreds of tiny seeks.
    local h=read(f,0,28);local n=index.np
    if not h or h:sub(1,4)~='PNT1' or u32(h,5)~=index.hash or u32(h,9)~=id or u32(h,13)~=n or f:seek('end')~=28+14*n then f:close();return end
    local raw=read(f,28,14*n);f:close();if not raw then return end
    local ok,result=work(pause,function()
        local x,y,z=float(h,17),float(h,21),float(h,25)
        if (origin.x-x)^2+(origin.y-y)^2>.000225 or math.abs(origin.z-z)>=1.25 then return end
        local dest=index.target
        local route={{x=dest.x,y=dest.y,z=dest.z,poly=index.poly}}
        local current=index.poly;local seen={[current]=true}
        while #route<=8192 do
            local p=14*current+1;local parent=u16(raw,p)
            if parent==65535 then return false end
            if parent==current then
                local cost,prev=0,origin
                for i=#route,1,-1 do local q=route[i];cost=cost+math.sqrt((prev.x-q.x)^2+(prev.y-q.y)^2);prev=q;if i%64==0 then coroutine.yield() end end
                return {hash=index.hash,route=route,origin=origin,distance=cost,deferred=true}
            end
            if parent>=n or seen[parent] then return end
            seen[parent]=true
            route[#route+1]={poly=parent,x=float(raw,p+2),y=float(raw,p+6),z=float(raw,p+10)}
            current=parent
            if #route%64==0 then coroutine.yield() end
        end
    end)
    pause()
    if ok then return result end
end
return M
