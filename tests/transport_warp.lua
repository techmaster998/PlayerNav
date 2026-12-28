local M=assert(loadfile('modules/transport_warp.lua'))()
local function le(n,k) local t={};for i=1,k do t[i]=string.char(n%256);n=math.floor(n/256) end;return table.concat(t) end
local npc={id=17719305,index=303,name='Survival Guide'}
local function menu(id,number) return string.rep('\0',4)..le(id,4)..string.rep('\0',32)..le(npc.index,2)..le(231,2)..le(number,2)..'\0\0' end
local now,timers,sent,released,zone,player,out,dismounts,verify,authorize
local function harness(kind,target,opts)
    now,timers,sent,released,zone=0,{},{},{},231
    player={index=9,status=0,mounted=false};out={};dismounts=0
    verify,authorize=true,true
    local W=M.new({send=function(id,f)sent[#sent+1]={id=id,f=f,at=now};return true end,target=function()end,
        release=function(_,_,m)released[#released+1]=m end,schedule=function(fn,s)timers[#timers+1]={at=now+s,fn=fn} end,
        player=function()return player end,zone=function()return zone end,mob=function()return npc end,
        dismount=function()dismounts=dismounts+1 end,stop=function()end,clock=function()return now end,log=function()end})
    local job={kind=kind,npc=npc,target=target,verify=function()return verify,'nope' end,authorize=function()return authorize,'broke' end,
        committed=function()out.committed=true end,landed=function()out.landed=true end,notice=function()end,
        failed=function(why,d)out.why=why;out.diag=d end}
    for k,v in pairs(opts or {}) do job[k]=v end
    assert(W.start(job) and not W.start(job))
    return W
end
local function run(s)
    local stop=now+s
    while now<stop-1e-9 do
        now=now+.05;local due={}
        for i=#timers,1,-1 do if timers[i].at<=now+1e-9 then table.insert(due,1,table.remove(timers,i)) end end
        for _,t in ipairs(due) do t.fn() end
    end
end
local reply=string.rep('\0',32)
local function open(W,number) run(.3);assert(sent[1].id==0x01A);assert(W.incoming(0x034,menu(npc.id,number))==true);run(.1) end
-- Survival Guide by gil: chapter 7, blank select, final index; gated twice.
local W=harness('sg',{index=16})
open(W,8500);assert(#sent==3 and sent[2].id==0x016 and sent[3].f['Option Index']==7)
assert(W.incoming(0x05C,reply)==nil);run(.5)
assert(#sent==5 and sent[4].id==0x114 and sent[5].f['Option Index']==1 and sent[5].f['_unknown1']==0)
W.incoming(0x05C,reply);run(.1)
assert(#sent==6 and sent[6].f['Option Index']==1 and sent[6].f['_unknown1']==16 and sent[6].f['Automated Message']==false)
assert(out.committed and W.phase()=='zoning');W.zoned();run(30);assert(not W.active() and not out.why and #released==0)
-- Tabs use option 257.
W=harness('sg',{index=16},{tabs=true});open(W,8500);W.incoming(0x05C,reply);run(.5);W.incoming(0x05C,reply);run(.1)
assert(sent[6].f['Option Index']==257)
-- After payment: no retry, one release if the zone never changes.
run(25);assert(#sent==6 and out.why:find('no zone change',1,true) and #released==1)
-- Silent NPC: three talks, nothing to release.
W=harness('hp',{index=3});run(8);local n=0;for _,q in ipairs(sent) do assert(q.id==0x01A);n=n+1 end
assert(n==3 and out.why:find('did not answer',1,true) and #released==0)
-- Refused plan and refused fare never pay.
W=harness('hp',{index=3});verify=false;open(W,8700);run(1);assert(#sent==1 and out.why=='nope' and #released==1)
W=harness('hp',{index=3});open(W,8700);W.incoming(0x05C,reply);run(.5);authorize=false;W.incoming(0x05C,reply);run(.1)
assert(out.why=='broke' and #sent==5 and not out.committed and #released==1)
-- Server event skip: one retry; the repeated menu stays hidden.
W=harness('hp',{index=3});open(W,8700);assert(W.incoming(0x034,menu(npc.id,8700))==true)
W.incoming(0x052,string.char(0,0,0,0,1,0,0,0));run(.1);assert(#released==0)
W.incoming(0x052,string.char(0,0,0,0,2,0,0,0));run(2.5);assert(#released==1 and sent[#sent].id==0x01A and W.active())
-- Another NPC's menu is left visible and stops the warp.
W=harness('hp',{index=3});run(.3);assert(W.incoming(0x034,menu(1,8700))==nil and out.why and #released==0)
-- Mounted: dismount first. Stop releases once and silences timers.
W=harness('hp',{index=3});player.mounted=true;W.stop();timers={}
W.start({kind='hp',npc=npc,target={index=3},failed=function()end,notice=function()end,verify=function()return true end,authorize=function()return true end,committed=function()end,landed=function()end})
assert(dismounts==1 and #sent==0);player.mounted=false;run(1.2);assert(sent[1].id==0x01A)
W.incoming(0x034,menu(npc.id,8700));run(.1);W.stop();n=#sent;run(10);assert(#released==1 and #sent==n and not W.active())
print('Warp runner: HP/SG, tabs, reply gates, single retry, payment safety, release and dismount passed')
