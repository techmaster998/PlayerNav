local M=assert(loadfile('modules/transport_automation.lua'))()
local npc={id=100,index=22,name='Home Point #2'}
local function harness()
    local s={safe=true,normal=true,npc=npc}
    local keys={}
    local io={state=function()return s end,target=function(n)keys[#keys+1]='target:'..n.name;return true end,
        enter=function()keys[#keys+1]='enter';return true end,dismount=function()keys[#keys+1]='dismount';return true end}
    return s,keys,io
end
local s,k,io=harness()
local a=M.start(npc,0)
assert(M.tick(a,.5,io) and #k==0)
assert(M.tick(a,1,io) and k[1]=='target:Home Point #2')
s.target=npc
assert(M.tick(a,2,io) and k[2]=='enter')
assert(M.tick(a,3,io) and #k==2)
assert(not M.tick(a,11,io) and #k==2)
-- An open menu, chat focus, unknown identity or wrong target is a hard stop.
for _,field in ipairs({'safe','npc','normal'}) do
    s,k,io=harness();s[field]=false
    assert(not M.tick(M.start(npc,0),1,io) and #k==0)
end
s,k,io=harness();a=M.start(npc,0);assert(M.tick(a,1,io))
s.target={id=npc.id,index=npc.index+1}
-- Two more bounded targeting attempts, then a stop without Enter.
assert(M.tick(a,2,io) and M.tick(a,3,io) and #k==3)
assert(not M.tick(a,4,io) and #k==3 and k[3]~='enter')
s,k,io=harness();a=M.start(npc,0);assert(M.tick(a,1,io));s.target=npc;s.safe=false
assert(not M.tick(a,2,io) and #k==1)
-- Mount status must actually clear before target or Enter.
s,k,io=harness();s.normal=false;s.mounted=true;a=M.start(npc,0)
assert(M.tick(a,1,io) and k[1]=='dismount')
assert(M.tick(a,2,io) and #k==1)
s.normal=true;s.mounted=false;assert(M.tick(a,3,io) and #k==2)
s.target=npc;assert(M.tick(a,4,io) and k[3]=='enter')
s,k,io=harness();s.target=npc;a=M.start(npc,0);assert(M.tick(a,1,io) and #k==0)
assert(M.tick(a,2,io) and #k==1 and k[1]=='enter')
print('Native opening: one interaction, target revalidation, focus/menu guard, dismount, timeout; no menu selection or purchase')
