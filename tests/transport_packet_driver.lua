local M=assert(loadfile('modules/transport_packet_driver.lua'))()
local calls,allowed,paid={},true,true
local io={safe=function()return allowed,'test' end,packet=function(kind,menu,index,automated)
    calls[#calls+1]={kind=kind,index=index,automated=automated};return true
end,payment=function()return paid end}
local menu={id=123,index=89,zone=244,menu=8702}
local target={kind='hp',zone=230,index=17}
-- Drive to the destination selection, the stage that stalled in test.15.
local function begin()
    calls={};allowed=true;paid=true
    local d=assert(M.start(menu,target,true,0))
    assert(M.running(d) and M.tick(d,0,io) and calls[1].kind=='update' and #calls==1)
    assert(M.tick(d,.19,io) and #calls==1)
    assert(M.tick(d,.21,io) and calls[2].kind=='chapter' and calls[2].automated==true)
    assert(M.tick(d,.4,io) and #calls==2 and M.status(d)=='chapter_reply')
    assert(M.reply(d,.41)=='chapter')
    assert(M.tick(d,.6,io) and #calls==2)
    assert(M.tick(d,.62,io) and calls[3].kind=='map' and #calls==3)
    assert(not M.reply(d,.7)) -- a stray reply cannot skip the selection
    assert(M.tick(d,.81,io) and #calls==3 and M.status(d)=='select_due')
    return d
end
local d=begin()
assert(M.tick(d,.83,io) and #calls==4)
assert(calls[4].kind=='select' and calls[4].index==17 and calls[4].automated==true)
assert(M.status(d)=='select_reply' and d.selected and not d.committed)
assert(M.tick(d,1.02,io) and #calls==4)
assert(M.reply(d,1.03)=='select')
assert(M.tick(d,1.22,io) and #calls==4)
assert(M.tick(d,1.24,io) and #calls==5)
assert(calls[5].kind=='select' and calls[5].index==17 and calls[5].automated==false)
-- The final packet is acknowledged by the zone change, not another 0x05C,
-- and player data may be missing while the client loads the new zone.
assert(M.status(d)=='zoning' and d.committed and M.running(d))
allowed=false
assert(M.tick(d,5,io) and not M.reply(d,5) and #calls==5)
assert(M.zoned(d) and M.status(d)=='done' and not M.running(d) and M.tick(d,99,io))
-- Accepted, but no zone change.
d=begin();M.tick(d,.83,io);M.reply(d,1);M.tick(d,1.24,io)
local ok,why=M.tick(d,21.3,io)
assert(not ok and why:find('no zone change',1,true) and not M.zoned(d) and #calls==5)
-- No selection reply: stop, never send the paying packet.
d=begin();M.tick(d,.83,io);ok,why=M.tick(d,8.9,io)
assert(not ok and why:find('select_reply',1,true) and #calls==4 and not M.running(d))
-- Lost event identity and revoked payment fail closed at each stage.
d=begin();allowed=false;ok=M.tick(d,.83,io);assert(not ok and #calls==3)
d=begin();paid=false;ok=M.tick(d,.83,io);assert(not ok and #calls==3)
d=begin();M.tick(d,.83,io);M.reply(d,1);paid=false
ok=M.tick(d,1.22,io);assert(not ok and M.status(d)=='stopped' and #calls==4)
-- Manual payment and same-zone travel belong to the visible menu.
assert(not M.start(menu,target,false,0))
assert(not M.start(menu,{kind='hp',zone=244,index=3},true,0))
assert(not M.running(nil) and not M.zoned(nil) and not M.reply(nil,0))
print('Packet HP driver: sequence, reply gates, zone-change completion, timeouts and fail-closed authorization passed')
