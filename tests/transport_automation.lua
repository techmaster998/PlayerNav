-- All actions are recorded in memory; no Windower API or game connection.
local auto=assert(loadfile('modules/transport_automation.lua'))()
local catalog=assert(loadfile('modules/transport_registry.lua'))()
local reg=assert(catalog.read('modules/transport-locations.tsv'))
local same=assert(loadfile('modules/transport_samezone.lua'))()
local function test(kind,source,target,gil,tabs,landing)
    local now=0;local sent={};local allow=true
    local a=auto.start({id=123,index=20},now)
    local leg={kind=kind,source={zone=source.zone,location=source},target={zone=target.zone,location=target},gil=gil,tabs=tabs}
    local io={
        send=function(id,fields)sent[#sent+1]={id=id,f=fields};return true end,
        approach=function()return true end,
        authorize=function()return allow,'budget changed' end,
        same=landing,
    }
    local function tick(t)
        now=t;return auto.tick(a,leg,now,io)
    end
    assert(tick(.99) and #sent==0)
    assert(tick(1) and sent[1].id==0x01A and a.stage=='opening')
    local menu={id=123,index=20,zone=source.zone,menu=kind=='hp' and 8700 or 8500}
    assert(not auto.opened(a,{id=124,index=20},1.1))
    assert(auto.opened(a,menu,1.1))
    assert(tick(2.09) and #sent==1)
    assert(tick(2.2) and sent[2].id==0x05B and sent[2].f['Option Index']==(kind=='hp' and 8 or 7))
    assert(sent[2].f['Automated Message']==true and sent[2].f.Target==123 and sent[2].f['Menu ID']==menu.menu)
    assert(tick(3) and #sent==2)
    assert(auto.reply(a,3.1))
    assert(tick(4.2) and sent[3].id==0x114)
    assert(not auto.reply(a,4.3)) -- unrelated/late acknowledgement ignored
    assert(tick(5.3) and sent[4].id==0x05B and sent[4].f['_unknown1']==(kind=='hp' and target.index or 0))
    assert(auto.reply(a,5.5))
    return a,leg,io,tick,sent,function()allow=false end
end
local hp0,hp1,hp3,hp40=reg.byId['hp:0'],reg.byId['hp:1'],reg.byId['hp:3'],reg.byId['hp:40']
local sg0,sg16=reg.byId['sg:0'],reg.byId['sg:16']
for _,case in ipairs({
    {'hp',hp3,hp40,100,0,2,40},
    {'sg',sg0,sg16,200,0,1,16},
    {'sg',sg0,sg16,0,10,257,16},
    {'sg',sg0,sg16,0,0,1,16},
}) do
    local a,leg,io,tick,sent=test(case[1],case[2],case[3],case[4],case[5])
    assert(tick(6.74) and #sent==4)
    assert(tick(6.8) and #sent==5 and a.committed and a.stage=='committed')
    assert(sent[5].f['Option Index']==case[6] and sent[5].f['_unknown1']==case[7] and sent[5].f['Automated Message']==false)
    assert(tick(7) and tick(30) and #sent==5)
    auto.abort(a,io.send,case[2].zone);assert(#sent==5,'No retry/cancel after confirmation')
end
do
    local a,leg,io,tick,sent=test('hp',hp0,hp1,0,0,same[1])
    assert(tick(6.8) and a.stage=='move_reply' and sent[5].id==0x05C and sent[5].f.X==same[1].x and sent[5].f.Rotation==same[1].h)
    assert(tick(7.9) and #sent==5)
    assert(auto.reply(a,8))
    assert(tick(9.3) and a.stage=='committed' and sent[6].f['Option Index']==3)
    assert(tick(100) and #sent==6)
end
do
    local a,leg,io,tick,sent,deny=test('hp',hp3,hp40,100,0)
    deny();assert(not tick(6.8) and #sent==4 and not a.committed)
    auto.abort(a,io.send,hp3.zone)
    assert(#sent==5 and sent[5].f['_unknown1']==16384 and sent[5].f['Option Index']==0)
    auto.abort(a,io.send,hp3.zone);assert(#sent==5)
end
do
    local a,leg,io,tick,sent=test('hp',hp3,hp40,100,0)
    assert(not tick(30) and #sent==4,'Timeout must not pay')
    auto.abort(a,io.send,hp40.zone);assert(#sent==4,'No closing another zone menu')
end
-- Verify retail opening captures the live 80% discount flag, independent
-- of stable origin identity. Actual retail payload from the manual test.
local function hex(s)return (s:gsub('..',function(x)return string.char(tonumber(x,16))end))end
local packet={id=1,index=112,zone=231,menu=8700,params=hex('00000000ffffffffffffe0ff87ab1f71fe7fec03ec3d9300ff0f000003000200')}
local npc={id=1,index=112,is_npc=true,name='Home Point #1'}
local obs=assert(catalog.observe(reg,packet,npc,231))
assert(obs.discount==true and obs.states['hp:40']=='U')
packet.params=packet.params:sub(1,30)..'\0'..packet.params:sub(32)
assert(catalog.observe(reg,packet,npc,231).discount==false)
print('Automatic transport: HP cross-zone and same-zone, SG gil/tabs/free, paced acknowledgements, cancel, timeout, discount and duplicate-payment guards passed')
