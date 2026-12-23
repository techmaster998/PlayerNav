local M=assert(loadfile('modules/transport_packet_driver.lua'))()
local calls,allowed={},true
local io={safe=function()return allowed end,packet=function(kind,menu,index,automated)
    calls[#calls+1]={kind=kind,index=index,automated=automated};return true
end,payment=function()return true end}
local menu={id=123,index=89,zone=244,menu=8702}
local target={kind='hp',zone=230,index=17}
local function open_map(pay)
    calls={}
    local d=M.start(menu,target,pay,0)
    assert(d and M.status(d)=='chapter')
    assert(M.chapter(d,0,io));assert(calls[1].kind=='update' and #calls==1)
    assert(M.tick(d,.19,io) and #calls==1)
    assert(M.tick(d,.21,io))
    assert(calls[2].kind=='chapter' and calls[2].automated==true)
    assert(#calls==2 and M.status(d)=='chapter_reply')
    assert(M.tick(d,.42,io) and #calls==2)
    assert(M.reply(d,.43)=='chapter' and M.status(d)=='map_due')
    assert(M.tick(d,.62,io) and #calls==2)
    assert(M.tick(d,.64,io) and calls[3].kind=='map')
    assert(M.status(d)=='select_due')
    return d
end
local d=open_map(true)
assert(M.tick(d,.83,io) and #calls==3)
assert(M.tick(d,.85,io) and M.status(d)=='confirm_due' or M.status(d)=='confirm_due')
assert(M.tick(d,.84,io) and #calls==3)
assert(M.tick(d,.86,io))
assert(calls[4].kind=='select' and calls[4].index==17 and calls[4].automated==true)
assert(#calls==4 and M.status(d)=='confirm_due' and not d.committed)
assert(M.tick(d,1.05,io) and #calls==4)
assert(M.tick(d,1.07,io))
assert(calls[5].kind=='select' and calls[5].index==17 and calls[5].automated==false)
assert(M.status(d)=='warp_reply' and not d.committed)
assert(M.reply(d,2)=='warp' and M.status(d)=='done' and d.committed)
d=open_map(false)
assert(M.reply(d,.43)=='chapter' and M.tick(d,.64,io) and M.tick(d,.86,io))
assert(M.status(d)=='manual' and #calls==4 and calls[4].automated==true)
d=open_map(true);assert(M.reply(d,.43)=='chapter' and M.tick(d,.64,io))
local denied={safe=io.safe,packet=io.packet,payment=function()return false end}
local ok=M.tick(d,1.21,denied)
assert(not ok and M.status(d)=='stopped' and #calls==3)
d=open_map(true);allowed=false
ok=M.reply(d,1)=='map' and M.tick(d,1.21,io)
assert(not ok and M.status(d)=='stopped' and #calls==3)
print('Packet HP driver: AutoAttack chapter reply, map delay, selection delay, final confirmation delay, manual opt-out and fail-closed authorization passed')
