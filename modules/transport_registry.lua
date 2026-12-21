-- Stable location registry and read-only menu observations.
local M={}
local function integer(s,lo,hi)
    local n=tonumber(s)
    if n and n%1==0 and n>=lo and n<=hi then return n end
end
local function coord(s)
    local n=tonumber(s);if n and math.abs(n)<100000 then return n end
end
function M.fields(s)
    local a={};for v in (s..'\t'):gmatch('(.-)\t') do a[#a+1]=v end;return a
end
function M.read(path)
    local f=io.open(path,'rb');if not f then return nil,'Transportation catalog missing.' end
    local bytes=f:read(1048577);f:close()
    if not bytes or #bytes>1048576 then return nil,'Invalid transportation catalog.' end
    local result={list={},byId={},byZone={},bytes=bytes}
    local bits={};local first=true
    for line in bytes:gmatch('[^\r\n]+') do
        if first then if line~='PNLOC1' then return nil,'Invalid catalog version.' end;first=false
        else
            local a=M.fields(line)
            local p={id=a[1],kind=a[2],index=integer(a[3],0,127),bit=integer(a[4],0,255),
                zone=integer(a[5],1,999),number=integer(a[6],1,9),npc=integer(a[7],-1,4095),
                expansion=integer(a[8],-1,31),group=integer(a[9],0,99),gil=integer(a[10],500,1000),
                x=coord(a[11]),y=coord(a[12]),z=coord(a[13]),source=a[14],name=a[15]}
            if #a~=15 or #result.list>=2048 or not p.index or not p.zone or not p.bit or not p.number or not p.npc or
                not p.expansion or not p.group or (p.gil~=500 and p.gil~=1000) or not p.x or not p.y or not p.z or
                (p.kind~='hp' and p.kind~='sg') or p.id~=p.kind..':'..p.index or
                (p.kind=='hp' and p.bit~=32+p.index) or (p.kind=='sg' and (p.bit<96 or p.bit>=224)) or
                (p.source~='superwarp' and p.source~='lsb-candidate' and p.source~='topaz-candidate') or
                p.name=='' or #p.name>128 or p.name:find('[%c]') or result.byId[p.id] or bits[p.kind..':'..p.bit] then
                return nil,'Invalid or duplicate transportation location.'
            end
            bits[p.kind..':'..p.bit]=true;result.list[#result.list+1]=p;result.byId[p.id]=p
            local z=result.byZone[p.zone] or {};result.byZone[p.zone]=z;z[#z+1]=p
        end
    end
    if #result.list==0 then return nil,'Empty transportation catalog.' end
    function result.search(query)
        local q=(query or ''):lower();local list={}
        for _,p in ipairs(result.list) do if p.id==q or p.name:lower():find(q,1,true) then list[#list+1]=p end end
        return list
    end
    return result
end
function M.bit(bytes,n)
    if type(bytes)~='string' or n<0 or n>=#bytes*8 then return nil end
    return math.floor(bytes:byte(math.floor(n/8)+1)/2^(n%8))%2==1
end
local function uint(bytes,offset,size)
    if #bytes<offset+size-1 then return end
    local v=0;for k=size-1,0,-1 do v=v*256+bytes:byte(offset+k) end;return v
end
function M.provider(menu)
    if menu>=8700 and menu<=8704 then return 'hp' end
    if menu==8500 or menu==8501 then return 'sg' end
end
-- Only the genuine NPC menu opening packet is needed. Never inject or block.
function M.decode_packet(data)
    if type(data)~='string' or #data<48 then return end
    local menu=uint(data,45,2);if not M.provider(menu) then return end
    return {id=uint(data,5,4),index=uint(data,41,2),zone=uint(data,43,2),menu=menu,params=data:sub(9,40)}
end
function M.matches(p,npc)
    if not p or not npc or not npc.is_npc or type(npc.name)~='string' then return false end
    if p.kind=='sg' then return npc.name=='Survival Guide' end
    if p.npc>=0 and npc.index~=p.npc then return false end
    local number=tonumber(npc.name:match('^Home Point%s*#?%s*(%d+)$'))
    return (number==p.number or (p.number==1 and npc.name=='Home Point'))
end
function M.observe(reg,packet,npc,z)
    if not packet or packet.zone~=z or not npc or npc.id~=packet.id or npc.index~=packet.index or
       type(packet.params)~='string' or #packet.params~=32 then return end
    local kind=M.provider(packet.menu);if not kind then return end
    local source
    for _,p in ipairs(reg.byZone[z] or {}) do
        if p.kind==kind and M.matches(p,npc) then
            if source then return end;source=p
        end
    end
    -- A menu with no source unlock bit may be stale or a different event.
    if not source or not M.bit(packet.params,source.bit) then return end
    local states={}
    for _,p in ipairs(reg.list) do
        if p.kind==kind then
            local unlocked=M.bit(packet.params,p.bit)
            -- HP expansion flags are separate from the visit bits.
            if unlocked and kind=='hp' and p.expansion>=0 and not M.bit(packet.params,192+p.expansion) then unlocked=false end
            -- Origin visit is positively established by opening the real menu.
            if p.id==source.id then unlocked=true end
            states[p.id]=unlocked and 'U' or 'L'
        end
    end
    return {kind=kind,source=source,states=states,menu=packet.menu,
        gil=uint(packet.params,kind=='hp' and 21 or 9,4),
        tabs=kind=='sg' and uint(packet.params,7,2) or nil,free=packet.menu==8501}
end
return M
