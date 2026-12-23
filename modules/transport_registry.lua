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
    if type(menu)~='number' then return end
    if menu>=8700 and menu<=8704 then return 'hp' end
    if menu==8500 or menu==8501 then return 'sg' end
end
-- Only the genuine NPC menu opening packet is needed. Never inject or block.
function M.decode_packet(data)
    if type(data)~='string' or #data<48 then return end
    local menu=uint(data,45,2);if not M.provider(menu) then return end
    return {id=uint(data,5,4),index=uint(data,41,2),zone=uint(data,43,2),menu=menu,params=data:sub(9,40)}
end
-- Read-only evidence for an actual same-zone Home Point handoff. Checked
-- against two retail exchanges; no outgoing packet is generated/modified.
function M.home_point_action(id,data,menu)
    if not menu or M.provider(menu.menu)~='hp' or type(data)~='string' then return end
    if id==0x05B and #data>=20 and uint(data,5,4)==menu.id and uint(data,13,2)==menu.index and
        uint(data,17,2)==menu.zone and uint(data,19,2)==menu.menu then
        local option,value=uint(data,9,2),uint(data,11,2)
        if option==2 then return 'select',value end
        if option==0 and value==16384 then return 'cancel' end
        if option==3 and value==0 and uint(data,15,1)==0 then return 'complete' end
    elseif id==0x05C and #data>=32 and uint(data,17,4)==menu.id and uint(data,29,2)==menu.index and
        uint(data,25,2)==menu.zone and uint(data,27,2)==menu.menu then
        return 'request'
    end
end
-- Read-only cross-zone confirmation. The native option is matched to the
-- opening event, destination index and currency; no protocol is emitted.
function M.travel_action(id,data,menu)
    if id~=0x05B or not menu or type(data)~='string' or #data<20 or
        uint(data,5,4)~=menu.id or uint(data,13,2)~=menu.index or
        uint(data,17,2)~=menu.zone or uint(data,19,2)~=menu.menu then return end
    local kind=M.provider(menu.menu)
    if not kind then return end
    local option,value,automatic=uint(data,9,2),uint(data,11,2),uint(data,15,1)
    if option==0 and value==16384 then return 'cancel' end
    if automatic==1 and value==0 and ((kind=='hp' and option==8) or (kind=='sg' and option==7)) then return 'chapter' end
    if kind=='hp' and option==2 then
        if automatic==1 then return 'select',value end
        if automatic==0 then return 'confirm',value,'gil' end
    elseif kind=='sg' and (option==1 or option==257) then
        if automatic==1 and option==1 then return 'select',value end
        if automatic==0 then return 'confirm',value,option==257 and 'tabs' or 'gil' end
    end
end

function M.native_option(id,data,menu)
    if id~=0x05B or not menu or type(data)~='string' or #data<20 or
        uint(data,5,4)~=menu.id or uint(data,13,2)~=menu.index or
        uint(data,17,2)~=menu.zone or uint(data,19,2)~=menu.menu then return end
    local action,index,currency=M.travel_action(id,data,menu)
    if action then return action,index,currency end
    if M.home_point_action(id,data,menu)=='complete' then return 'same_complete' end
    return 'other'
end
-- Retail 0x05C replies are 32 bytes and do not repeat the NPC/menu identity
-- at the opening-packet offsets. Correlate them by the single active, verified
-- menu transaction and expected packet ID in transport_service, as AutoAttack
-- does; only reject truncated packets here.
function M.reply_matches(data,menu)
    return type(data)=='string' and #data>=32 and menu~=nil
end
function M.sg_reply_tabs(data)
    if type(data)=='string' and #data>=36 then return uint(data,5,4) end
end
-- Stable name/zone and actual menu source are separate from DAT entity
-- indexes: the latter can shift when unrelated NPCs are added to a zone.
local function name_matches(p,npc)
    if not p or not npc or not npc.is_npc or type(npc.name)~='string' then return false end
    if p.kind=='sg' then return npc.name=='Survival Guide' end
    if p.kind~='hp' then return false end
    local number=tonumber(npc.name:match('^Home Point%s*#?%s*(%d+)$'))
    return (number==p.number or (p.number==1 and npc.name=='Home Point'))
end
-- Only for live approach. Use the validated Manager graph landing, not a
-- raw server candidate or an obsolete NPC index. Caller checks current zone,
-- uniqueness and actual distance from the player independently.
function M.matches(p,npc,anchor)
    if not name_matches(p,npc) then return false end
    anchor=anchor or p
    if anchor.zone~=p.zone or not coord(npc.x) or not coord(npc.y) or not coord(npc.z) or
        not coord(anchor.x) or not coord(anchor.y) or not coord(anchor.z) then return false end
    return (npc.x-anchor.x)^2+(npc.y-anchor.y)^2<=8^2 and math.abs(npc.z-anchor.z)<=2.5
end
function M.observe(reg,packet,npc,z)
    if not packet or packet.zone~=z or not npc or npc.id~=packet.id or npc.index~=packet.index or
       type(packet.params)~='string' or #packet.params~=32 then return nil,'packet/NPC identity mismatch' end
    local kind=M.provider(packet.menu);if not kind then return nil,'unknown provider' end
    local source
    -- Retail captures of HP #1 and #2 identify the *stable* origin in the
    -- low 16 bits of event parameter 8 (bytes 29–30). This is orthogonal to
    -- menu flags in the upper 16 bits and to the live NPC entity index.
    -- Validate that origin against the actual NPC name and current zone.
    if kind=='hp' then
        source=reg.byId['hp:'..uint(packet.params,29,2)]
        if not source or source.zone~=z or not name_matches(source,npc) then
            return nil,'Home Point menu origin does not match live zone/name'
        end
    else
        for _,p in ipairs(reg.byZone[z] or {}) do
            if p.kind==kind and name_matches(p,npc) then
                if source then return nil,'ambiguous Survival Guide';end
                source=p
            end
        end
    end
    -- Global unlock data does not require a mesh attachment or known
    -- landing coordinate. Never infer unlocks from an unverified event.
    if not source or not M.bit(packet.params,source.bit) then return nil,'source unlock bit not set' end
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
    local discount
    if kind=='hp' then discount=M.bit(packet.params,241) end
    return {kind=kind,source=source,states=states,menu=packet.menu,discount=discount,
        gil=uint(packet.params,kind=='hp' and 21 or 9,4),
        tabs=kind=='sg' and uint(packet.params,7,2) or nil,free=packet.menu==8501}
end
return M
