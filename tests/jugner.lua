-- Real catalog coordinates, synthetic floor. No installed zone files needed.
local events,now,messages={},0,{}
local m={x=584.03,y=559.42,z=-5.52}
local function byte(n) return string.char(n%256,math.floor(n/256)) end
-- IEEE 754 little endian: 580, 588, 552, 568, -6.
local function vertex(x,y) return byte(0)..byte(x)..byte(0)..byte(y)..byte(0)..byte(0xc0c0) end
local floor='PNAV'..byte(1)..byte(4)..byte(1)..
    vertex(0x4411,0x440a)..vertex(0x4413,0x440a)..vertex(0x4413,0x440e)..vertex(0x4411,0x440e)..
    string.char(4)..byte(0)..byte(1)..byte(2)..byte(3)..string.rep(string.char(255),8)
local open=io.open
io.open=function(path)
    if path=='./data/104.pnav' or path=='./data/105.pnav' then
        return {read=function() return floor end,close=function() end}
    end
end
package.loaded.resources={zones={[104]={en='Jugner Forest'},[105]={en='Batallia Downs'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f)events[k]=f end,
    add_to_chat=function(_,s)messages[#messages+1]=s end,
    ffxi={get_info=function()return {zone=104}end,get_player=function()return {status=0}end,
    get_mob_by_target=function()return m end,run=function(x)assert(not x,'Unexpected movement')end}}
dofile('PlayerNav.lua')
for _,cmd in ipairs({'route','travel'}) do
    messages={}
    events['addon command'](cmd,'105')
    for i=1,5 do now=now+.06;events.prerender() end
    local log=table.concat(messages,'\n')
    assert(log:find('sample 8/14: no mesh coverage',1,true),log)
    assert(log:find('Probe 588.55',1,true) and log:find('No validated exit',1,true),log)
end
io.open=open
print('Jugner exit rejection OK')
local C=dofile('modules/crossings.lua')
local function yes() return true end
local function check(miss,reason)
    local edge=C.route(104,105,yes,m)[1]
    local count=0
    local nav={report=function()return 'probe' end,
        pair=function(_,a,b)return a.id==b.id end,
        probe=function()
            count=count+1
            if count==2 then return miss end
            return {nearest=1,id=1,z=-6}
        end}
    local ok,msg=C.bind(nav,{},{id=1},edge,yes)
    assert(not ok and msg:find(reason,1,true),msg)
    assert(edge.a.z==-5.976)
end
check({nearest=1,z=-3},'height mismatch')
check({nearest=2,id=2,z=-6},'separate regions')
check({nearest=1,id=1,z=-5},'step exceeds')
print('Height and region diagnostics OK')
