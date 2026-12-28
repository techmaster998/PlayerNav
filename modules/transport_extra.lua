-- Unity, Escha, Waypoint, Proto-Waypoint, Runic Portal and Abyssea warps as
-- extra planner links.
-- They are added to a private copy of the Home Point / Survival Guide graph for
-- one preview; the Manager graph file is never changed.
local M={}
local KINDS={unity='unity',escha='escha',eschan='escha',waypoint='waypoint',proto='proto', -- point kind -> setting
    runic='runic',runicback='runic',abynpc='abyssea',abygate='abyssea',conflux='abyssea'}
-- Fixed one-way gates: no unlock list, one known exit.
local GATES={escha=20,abygate=22,runicback=20}
-- Where each menu keeps its unlock bits and currency (1-based parameter byte).
local MENUS={unity={bits=192,currency='accolades',at=9},eschan={bits=32,currency='silt',at=21,zone=true},
    waypoint={bits=32,currency='kinetic units',at=3,size=2},proto={bits=0,currency='kinetic units',at=13,size=2},
    runic={bits=32,currency='imperial standing',at=13},abynpc={bits=0,currency='cruor',at=5},
    conflux={bits=128,currency='cruor',at=29,zone=true}}
M.settings={'unity','escha','waypoint','proto','runic','abyssea'}
function M.switch(name)
    for _,k in ipairs(M.settings) do if name==k or name==k..'s' then return k end end
end
local function u16(s,o) local a,b=s:byte(o,o+1);return b and a+b*256 end
local function u32(s,o) local a,b,c,d=s:byte(o,o+3);return d and a+b*256+c*65536+d*16777216 end
local function bit(s,n) local b=s:byte(math.floor(n/8)+1);return b and math.floor(b/2^(n%8))%2==1 end
local adoulin={[256]=true,[257]=true}
-- Kinetic Units, by SuperWarp's rules. Nil means there is no such route.
function M.waypoint_cost(from,to)
    if from.id==to.id or from.landed then return end
    if to.zone==245 or from.zone==245 then return (adoulin[to.zone] or adoulin[from.zone]) and 15 or nil end
    if to.landed then return adoulin[from.zone] and 150 or nil end -- Enigmatic Device
    if adoulin[from.zone] then return adoulin[to.zone] and 1 or 50 end
    if adoulin[to.zone] then return 15 end
    if from.zone==to.zone then return 2 end
end
function M.read(path)
    local loader=loadfile(path);if not loader then return nil end
    local data=loader()
    local X={list={},byId={},byZone={},walks=data.walks}
    for _,p in ipairs(data.points) do
        p.landed=p.role=='land' -- arrival point only, not something to talk to
        p.hidden=p.role=='source' or p.landed and GATES[p.kind]~=nil -- not offered in search
        if p.spot then local x,y,h=p.spot:match('^(.-),(.-),(.-)$');p.spot={x=tonumber(x),y=tonumber(y),z=tonumber(h)} end
        if p.stairs then local x,y=p.stairs:match('^(.-),(.-)$');p.stairs={x=tonumber(x),y=tonumber(y)} end
        X.list[#X.list+1]=p;X.byId[p.id]=p
        local z=X.byZone[p.zone] or {};X.byZone[p.zone]=z;z[#z+1]=p
    end
    function X.setting(p) return KINDS[p.kind] end
    function X.is(p) return p~=nil and X.byId[p.id]==p end
    -- Unity zones without an unlock flag and Escha entrances are open until
    -- the game says otherwise. Others are learned by opening that menu once.
    function X.usable(p,unlocks)
        local s=unlocks[p.id]
        if s then return s=='U' end
        return GATES[p.kind]~=nil or (p.kind=='unity' and p.offset==nil)
    end
    -- {to=point,seconds,amount,currency} for every warp offered at p.
    function X.links(p)
        local r={}
        if p.landed then return r end
        if GATES[p.kind] then r[1]={to=X.byId[p.to],seconds=GATES[p.kind],amount=0} return r end
        for _,q in ipairs(X.list) do
            if q.kind==p.kind and q.id~=p.id then
                if p.kind=='unity' then
                    if q.landed then r[#r+1]={to=q,seconds=22,amount=100,currency='accolades'} end
                elseif p.kind=='proto' then
                    if q.landed and q.zone~=p.zone then r[#r+1]={to=q,seconds=20,amount=q.cost,currency='kinetic units'} end
                elseif p.kind=='runic' then r[#r+1]={to=q,seconds=20,amount=200,currency='imperial standing'}
                elseif p.kind=='abynpc' then
                    if q.landed then r[#r+1]={to=q,seconds=22,amount=200,currency='cruor'} end
                elseif p.kind=='conflux' then
                    if q.zone==p.zone then r[#r+1]={to=q,seconds=12,amount=q.cost,currency='cruor'} end
                elseif p.kind=='eschan' then
                    if q.zone==p.zone then r[#r+1]={to=q,seconds=12,amount=50,currency='silt'} end
                else
                    local c=M.waypoint_cost(p,q)
                    if c then r[#r+1]={to=q,seconds=q.zone==p.zone and 12 or 20,amount=c,currency='kinetic units'} end
                end
            end
        end
        return r
    end
    function X.inject(graph,file,settings,unlocks,balances,pause)
        local added={}
        for _,p in ipairs(X.list) do
            if settings[KINDS[p.kind]]==1 and file(p.zone) and not graph.nodes[p.id] then
                local n={id=p.id,zone=p.zone,kind='extra',x=p.x,y=p.y,z=p.z,location=p}
                graph.nodes[p.id]=n;graph.adj[p.id]={};added[p.id]=true
                local row=graph.zones[p.zone] or {};graph.zones[p.zone]=row;row[#row+1]=n
            end
        end
        pause()
        for id in pairs(added) do
            for _,l in ipairs(X.links(X.byId[id])) do
                local have=l.currency and balances[l.currency]
                if added[l.to.id] and X.usable(l.to,unlocks) and not (have and have<l.amount) then
                    local row=graph.adj[id]
                    row[#row+1]={from=id,to=l.to.id,kind=l.to.kind,seconds=l.seconds,extra={amount=l.amount,currency=l.currency}}
                end
            end
        end
        pause()
        -- Zone lines are matched by position; graph gate IDs belong to Manager.
        for zone,text in pairs(X.walks) do
            local gates={}
            for _,n in ipairs(graph.zones[zone] or {}) do if n.kind=='entry' or n.kind=='exit' then gates[#gates+1]=n end end
            local function resolve(key)
                local k,x,y=key:match('^([ae]):(-?[%d.]+):(-?[%d.]+)$')
                if not k then return graph.nodes[key] and key end
                x,y=tonumber(x),tonumber(y)
                for _,n in ipairs(gates) do
                    if n.kind==(k=='a' and 'entry' or 'exit') and (n.x-x)^2+(n.y-y)^2<4 then return n.id end
                end
            end
            for a,b,c in text:gmatch('(%S+) (%S+) (%d+)') do
                if added[a] or added[b] then
                    local from,to=resolve(a),resolve(b)
                    if from and to then
                        local row=graph.adj[from];row[#row+1]={from=from,to=to,kind='walk',cost=tonumber(c)}
                    end
                end
            end
            pause()
        end
    end
    function X.matches(p,npc,anchor)
        anchor=p.spot or anchor or p
        return npc and npc.is_npc~=false and type(npc.name)=='string' and
            (npc.name==p.npc or (p.prefix and npc.name:sub(1,#p.npc)==p.npc)) and type(npc.x)=='number' and
            type(npc.y)=='number' and type(npc.z)=='number' and (npc.x-anchor.x)^2+(npc.y-anchor.y)^2<=8^2 and math.abs(npc.z-anchor.z)<=4
    end
    -- Menu packets: 0x034 carries parameters, 0x032 only identity.
    function X.decode(id,data)
        if type(data)~='string' then return end
        if id==0x034 and #data>=48 then
            return {id=u32(data,5),index=u16(data,41),zone=u16(data,43),menu=u16(data,45),params=data:sub(9,40)}
        elseif id==0x032 and #data>=14 then
            return {id=u32(data,5),index=u16(data,9),zone=u16(data,11),menu=u16(data,13)}
        end
    end
    -- Which warp point is this menu, and what does it unlock?
    function X.observe(packet,npc,zone)
        if not packet or packet.zone~=zone or not npc or npc.id~=packet.id then return end
        local source
        for _,p in ipairs(X.byZone[zone] or {}) do
            if p.npc and X.matches(p,npc) and (p.menu==packet.menu or p.menu2==packet.menu or
                (p.kind=='waypoint' and (packet.menu>=5000 and packet.menu<=5008 or packet.menu==10121)) or
                (p.kind=='conflux' and (packet.menu>=2132 and packet.menu<=2140 or packet.menu==123))) then
                source=p;break
            end
        end
        if not source then return end
        local o={source=source,states={},balances={},kind=source.kind}
        local s=packet.params
        local layout=MENUS[source.kind]
        if not layout then return o end
        if not s then return end
        for _,p in ipairs(X.list) do
            if p.kind==source.kind and (not layout.zone or p.zone==zone) and p.role~='source' then
                o.states[p.id]=(p.offset==nil or bit(s,layout.bits+p.offset)) and 'U' or 'L'
            end
        end
        o.balances[layout.currency]=layout.size==2 and u16(s,layout.at) or u32(s,layout.at)
        if source.kind=='waypoint' then o.current=s:byte(1) end
        -- Captains use the portals without paying.
        if source.kind=='runic' then o.free=s:byte(17)%16==1 end
        return o
    end
    return X
end
-- "100 accolades, 15 kinetic units" for one planned route.
function M.describe(plan)
    local sum,order={},{}
    for _,e in ipairs(plan and plan.edges or {}) do
        local x=e.extra
        if x and x.currency then
            if not sum[x.currency] then order[#order+1]=x.currency end
            sum[x.currency]=(sum[x.currency] or 0)+x.amount
        end
    end
    for i,c in ipairs(order) do order[i]=sum[c]..' '..c end
    return #order>0 and table.concat(order,', ') or nil
end
return M
