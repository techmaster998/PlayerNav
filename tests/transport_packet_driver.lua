local M=assert(loadfile('modules/transport_packet_driver.lua'))()
local calls,allowed={},true
local io={safe=function()return allowed end,packet=function(kind,menu,index,automated)
    calls[#calls+1]={kind=kind,index=index,automated=automated};return true
end,payment=function()return true end}
local menu={id=123,index=89,zone=244,menu=8702}
local target={kind='hp',zone=230,index=17}
local d=M.start(menu,target,true,0)
assert(d and M.status(d)=='chapter')
assert(M.chapter(d,0,io));assert(calls[1].kind=='update' and #calls==1)
assert(M.tick(d,.19,io) and #calls==1)
assert(M.tick(d,.21,io));assert(calls[2].kind=='chapter' and calls[3].kind=='map')
assert(M.reply(d,2)=='map' and M.status(d)=='select_due')
assert(M.tick(d,2.21,io))
assert(calls[3].kind=='select' and calls[3].index==17 and calls[3].automated==true)
assert(#calls==3 and M.status(d)=='confirm_due' and not d.committed)
assert(M.tick(d,2.39,io) and #calls==3)
assert(M.tick(d,2.42,io))
assert(calls[4].kind=='select' and calls[4].index==17 and calls[4].automated==false)
assert(M.status(d)=='warp_reply' and not d.committed)
assert(M.reply(d,3)=='warp' and M.status(d)=='done' and d.committed)
calls={};d=M.start(menu,target,false,0);assert(M.chapter(d,0,io));assert(M.tick(d,.21,io));assert(M.reply(d,1)=='map');assert(M.tick(d,1.21,io))
assert(M.status(d)=='manual' and #calls==3 and calls[3].automated==true)
calls={};d=M.start(menu,target,true,0);assert(M.chapter(d,0,io));assert(M.tick(d,.21,io));assert(M.reply(d,1)=='map')
local denied={safe=io.safe,packet=io.packet,payment=function()return false end}
local ok=M.tick(d,1.21,denied);assert(not ok and M.status(d)=='stopped' and #calls==2)
calls={};d=M.start(menu,target,true,0);assert(M.chapter(d,0,io));assert(M.reply(d,1)=='map');allowed=false
ok=M.tick(d,1.21,io);assert(not ok and M.status(d)=='stopped' and #calls==2)
print('Packet HP driver: update/map/reply/select/final-confirm/reply, manual-pay opt-out and fail-closed authorization passed')
