local M=assert(loadfile('modules/transport_packet_driver.lua'))()
local calls,allowed={},true
local io={safe=function()return allowed end,packet=function(kind,menu,index,automated)
    calls[#calls+1]={kind=kind,index=index,automated=automated};return true
end,payment=function()return true end}
local menu={id=123,index=89,zone=244,menu=8702}
local target={kind='hp',zone=230,index=17}
local function begin(pay)
    calls={}
    local d=M.start(menu,target,pay,0)
    assert(d and M.status(d)=='update_due')
    assert(M.tick(d,0,io) and calls[1].kind=='update' and #calls==1)
    assert(M.tick(d,.19,io) and #calls==1)
    assert(M.tick(d,.21,io) and calls[2].kind=='chapter')
    assert(calls[2].automated==true and #calls==2 and M.status(d)=='chapter_reply')
    assert(M.tick(d,.4,io) and #calls==2)
    assert(M.reply(d,.41)=='chapter' and M.status(d)=='map_due')
    assert(M.tick(d,.6,io) and #calls==2)
    assert(M.tick(d,.62,io) and calls[3].kind=='map')
    assert(M.status(d)=='select_due' and #calls==3)
    return d
end

-- The open packet can precede Windower's menu_open state. Wait safely,
-- without sending anything, then begin once the client state catches up.
calls={}
allowed=false
local delayed=M.start(menu,target,true,0)
assert(M.tick(delayed,0,io) and #calls==0 and M.status(delayed)=='update_due')
assert(M.tick(delayed,1,io) and #calls==0 and M.status(delayed)=='update_due')
allowed=true
assert(M.tick(delayed,1.1,io) and calls[1].kind=='update' and #calls==1)
allowed=false
calls={}
local neverReady=M.start(menu,target,true,0)
assert(M.tick(neverReady,0,io) and #calls==0)
local ok,why=M.tick(neverReady,3.01,io)
assert(not ok and M.status(neverReady)=='stopped' and #calls==0 and why:find('safety check failed',1,true))
allowed=true

-- A safety state can change between adjacent reads. The tick-level check
-- gates the action; the host adapter performs the final injection-time guard.
local checks=0
local singleCheck={safe=function() checks=checks+1;return checks==1 end,
    packet=function(kind,menu,index,automated) calls[#calls+1]={kind=kind,index=index,automated=automated};return true end,
    payment=function()return true end}
calls={}
local oneRead=M.start(menu,target,true,0)
assert(M.tick(oneRead,0,singleCheck) and checks==1 and calls[1].kind=='update')

local d=begin(true)
assert(M.tick(d,.81,io) and #calls==3)
assert(M.tick(d,.83,io))
assert(calls[4].kind=='select' and calls[4].index==17 and calls[4].automated==true)
assert(#calls==4 and M.status(d)=='select_reply' and not d.committed)
assert(M.tick(d,1.02,io) and #calls==4)
assert(M.reply(d,1.03)=='select' and M.status(d)=='confirm_due')
assert(M.tick(d,1.22,io) and #calls==4)
assert(M.tick(d,1.24,io))
assert(calls[5].kind=='select' and calls[5].index==17 and calls[5].automated==false)
assert(M.status(d)=='warp_reply' and not d.committed)
assert(M.reply(d,2)=='warp' and M.status(d)=='done' and d.committed)
d=begin(false)
assert(M.reply(d,.41)=='chapter' and M.tick(d,.62,io) and M.tick(d,.84,io))
assert(M.status(d)=='manual' and #calls==4 and calls[4].automated==true)
d=begin(true);assert(M.reply(d,.41)=='chapter');allowed=false
local ok=M.tick(d,.62,io)
assert(not ok and M.status(d)=='stopped' and #calls==2)
d=begin(true);assert(M.reply(d,.41)=='chapter')
local denied={safe=io.safe,packet=io.packet,payment=function()return false end}
ok=M.tick(d,.84,denied)
assert(not ok and M.status(d)=='stopped' and #calls==3)
d=begin(true);assert(M.reply(d,.41)=='chapter')
assert(M.tick(d,.62,io) and M.tick(d,.84,io))
assert(M.reply(d,1)=='select')
local deniedConfirm={safe=io.safe,packet=io.packet,payment=function()return false end}
ok=M.tick(d,1.22,deniedConfirm)
assert(not ok and M.status(d)=='stopped' and #calls==4)
print('Packet HP driver: automatic update/chapter start, chapter reply, map delay, destination reply gate, final confirmation, manual opt-out and fail-closed authorization passed')
