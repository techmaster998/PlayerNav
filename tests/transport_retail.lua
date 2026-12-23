-- Replay the distinct genuine 0x034 parameters from the December 21 retail
-- probe. Only NPC/packet fields are retained; no player names or timestamps.
local reglib=assert(loadfile('modules/transport_registry.lua'))()
local reg=assert(reglib.read('modules/transport-locations.tsv'))
local function hex(s) return (s:gsub('..',function(x)return string.char(tonumber(x,16))end)) end
local function le(n,k)
    local t={};for i=1,k do t[i]=string.char(n%256);n=math.floor(n/256)end;return table.concat(t)
end
local fixtures={
    {zone=243,menu=8700,index=303,id='hp:29',
        name='Home Point #1',x=-6,y=0,z=3,params='00000000ffffffffffffe0ff87ab1f71fe7fec03b43e9300ff0f00001d000200'},
    {zone=243,menu=8701,index=304,id='hp:30',
        name='Home Point #2',x=53,y=-57,z=9,params='00000000ffffffffffffe0ff87ab1f71fe7fec03b43e9300ff0f00001e000200'},
    {zone=243,menu=8500,index=313,id='sg:3',
        name='Survival Guide',x=43,y=-69,z=10,params='0000000003604108b43e9300ffbfff7f7fff1f0f00003f9603000000ff0f0000'},
}
local function pack(f)
    local id=100000+f.index -- synthetic entity ID, not present in probe
    local n={id=id,index=f.index,is_npc=true,name=f.name,x=f.x,y=f.y,z=f.z}
    local raw=string.rep('\0',4)..le(id,4)..hex(f.params)..le(f.index,2)..le(f.zone,2)..le(f.menu,2)..'\0\0'
    return assert(reglib.decode_packet(raw)),n
end
local function count(states)
    local u,l=0,0
    for _,s in pairs(states) do if s=='U' then u=u+1 elseif s=='L' then l=l+1 else error('unexpected state') end end
    return u,l
end
for _,f in ipairs(fixtures) do
    local p,n=pack(f)
    local expected=reg.byId[f.id]
    local observed=assert(reglib.observe(reg,p,n,f.zone))
    assert(observed.source.id==f.id and observed.gil==9649844)
    local u,l=count(observed.states)
    if expected.kind=='hp' then
        assert(expected.npc~=n.index and n.index-expected.npc==2)
        assert(u==98 and l==23 and observed.tabs==nil)
        assert(observed.states['hp:29']=='U' and observed.states['hp:30']=='U')
        assert(observed.states['sg:3']==nil)
    else
        assert(u==66 and l==32 and observed.tabs==2113)
        assert(observed.states['sg:0']=='U' and observed.states['sg:3']=='U')
        assert(observed.states['hp:29']==nil)
    end
    assert(reglib.matches(expected,n))
    -- Live approach rejects remote/ambiguous or incorrect geometry without
    -- treating those coordinates as necessary to learn the global unlocks.
    local oldx=n.x;n.x=n.x+100
    assert(not reglib.matches(expected,n))
    assert(reglib.observe(reg,p,n,f.zone))
    n.x=oldx
    assert(not reglib.observe(reg,p,n,f.zone+1))
    local oldid=n.id;n.id=n.id+1;assert(not reglib.observe(reg,p,n,f.zone));n.id=oldid
    local oldindex=n.index;n.index=n.index+1;assert(not reglib.observe(reg,p,n,f.zone));n.index=oldindex
    n.name='Unrelated NPC';assert(not reglib.observe(reg,p,n,f.zone))
    assert(not reglib.matches(expected,n))
    n.name=f.name
    n.is_npc=false;assert(not reglib.observe(reg,p,n,f.zone));n.is_npc=true
    if expected.kind=='hp' then
        local orig=p.params
        -- A different stable menu origin must not pass even when the
        -- catalog index or actual name look plausible.
        p.params=orig:sub(1,28)..le(expected.index==29 and 30 or 29,2)..orig:sub(31)
        assert(not reglib.observe(reg,p,n,f.zone));p.params=orig
        p.params=orig:sub(1,28)..le(67,2)..orig:sub(31)
        assert(not reglib.observe(reg,p,n,f.zone));p.params=orig
        local offset=math.floor(expected.bit/8)+1
        local byte=orig:byte(offset)-2^(expected.bit%8)
        p.params=orig:sub(1,offset-1)..string.char(byte)..orig:sub(offset+1)
        assert(not reglib.observe(reg,p,n,f.zone));p.params=orig
        -- The upper event flags can change independently of the origin.
        p.params=orig:sub(1,30)..'\255\255'
        assert(reglib.observe(reg,p,n,f.zone))
    end
end
-- A corrected Manager graph point must be used for the live approach in
-- Northern San d'Oria: the server-candidate input has the opposite height.
local sg=reg.byId['sg:0']
local npc={id=1,index=42,is_npc=true,name='Survival Guide',x=sg.x,y=sg.y,z=-sg.z}
assert(not reglib.matches(sg,npc))
assert(reglib.matches(sg,npc,{zone=sg.zone,x=sg.x,y=sg.y,z=3.8}))
assert(not reglib.matches(sg,npc,{zone=sg.zone+1,x=sg.x,y=sg.y,z=3.8}))
print('Retail replay: 98 HP unlocked / 23 locked, 66 SG unlocked / 32 locked; live identity and corrected graph anchor checks passed')

-- The native same-zone request must match every identity field in the
-- original verified menu; these envelopes use synthetic entity IDs.
local p=pack(fixtures[1])
local function option(index,value,automated)
    return string.rep('\0',4)..le(p.id,4)..le(index,2)..le(value,2)..le(p.index,2)..le(automated,1)..'\0'..le(p.zone,2)..le(p.menu,2)
end
local request=string.rep('\0',16)..le(p.id,4)..string.rep('\0',4)..le(p.zone,2)..le(p.menu,2)..le(p.index,2)..'\0\0'
local action,target=reglib.home_point_action(0x05B,option(2,30,1),p)
assert(action=='select' and target==30)
assert(reglib.home_point_action(0x05C,request,p)=='request')
assert(reglib.home_point_action(0x05B,option(3,0,0),p)=='complete')
assert(reglib.home_point_action(0x05B,option(0,16384,0),p)=='cancel')
assert(not reglib.home_point_action(0x05B,option(3,0,1),p))
assert(not reglib.home_point_action(0x05B,option(3,0,0):sub(1,19),p))
assert(not reglib.home_point_action(0x05C,request:sub(1,26)..le(p.menu+1,2)..request:sub(29),p))
assert(not reglib.home_point_action(0x05C,request:sub(1,28)..le(p.index+1,2)..request:sub(31),p))
assert(not reglib.home_point_action(0x05B,option(2,30,1):sub(1,16)..le(p.zone+1,2)..le(p.menu,2),p))
print('Native same-zone exchange identity and cancellation checks passed')

-- Cross-zone manual confirmation evidence is exact-identity and currency scoped.
assert(reglib.travel_action(0x05B,option(2,30,1),p)=='select')
local action,target,currency=reglib.travel_action(0x05B,option(2,30,0),p)
assert(action=='confirm' and target==30 and currency=='gil')
assert(not reglib.travel_action(0x05B,option(2,30,0):sub(1,19),p))
assert(not reglib.travel_action(0x05B,option(2,30,0):sub(1,16)..le(p.zone+1,2)..le(p.menu,2),p))
p=pack(fixtures[3])
assert(reglib.travel_action(0x05B,option(1,0,1),p)=='select')
action,target,currency=reglib.travel_action(0x05B,option(1,0,0),p)
assert(action=='confirm' and target==0 and currency=='gil')
action,target,currency=reglib.travel_action(0x05B,option(257,0,0),p)
assert(action=='confirm' and target==0 and currency=='tabs')
assert(reglib.travel_action(0x05B,option(0,16384,0),p)=='cancel')
print('Cross-zone native confirmation checks passed')
