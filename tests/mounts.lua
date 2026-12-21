local M=dofile('modules/mounts.lua')
local path=os.tmpname();os.remove(path)
local now,player=100,{status=0}
local res={zones={[100]={en='West Ronfaure'},[231]={en="Northern San d'Oria"},[200]={en='Dungeon'}},
    mounts={[0]={en='Chocobo'},[1]={en='Raptor'},[2]={en='Tiger'},[3]={en='Red Crab'}},
    key_items={[3072]={en='♪Chocobo companion',category='Mounts'},[3073]={en='♪Raptor companion',category='Mounts'},
        [3075]={en='♪Red Crab companion',category='Mounts'},[9000]={en='Not a mount',category='Mission'}}}
local items={3072,3073,3075,9000}
local cmds={}
local ffxi={get_key_items=function()return items end,get_player=function()return player end}
local function open()return M.open(path,res,ffxi,function(c)cmds[#cmds+1]=c end,function()return now end)end
local api=open()
local notify=function()end
local function job(zone,enabled)return {zone=zone,autoMount=enabled,trip={{to=231}}}end
assert(api.settings().enabled and api.settings().selected=='Chocobo')
assert(#api.list()==3 and api.choose()=='Chocobo')
assert(api.step(job(231,true),player,now,notify)=='ready' and #cmds==0)
assert(api.step(job(100,false),player,now,notify)=='ready' and #cmds==0)
local j=job(100,true)
assert(api.step(j,player,now,notify)=='wait' and cmds[1]=='input /mount "Chocobo"')
assert(api.step(j,{status=4},now+1,notify)=='wait')
assert(api.step(j,{status=85},now+2,notify)=='ready')
assert(M.mobile({status=85}) and M.mobile({status=5}) and M.riding({status=0,buffs={252}}))
assert(not M.mobile({status=1,buffs={252}}))
assert(api.step(job(100,true),{status=85},now+10,notify)=='ready' and #cmds==1)
assert(api.exit(j,{status=85},now+12,notify)=='wait' and cmds[2]=='input /dismount')
assert(api.exit(j,{status=4},now+13,notify)=='wait')
assert(api.exit(j,{status=0},now+14,notify)=='ready')
assert(api.step(job(100,true),player,now+30,notify)=='ready' and #cmds==2)
now=200;assert(api.command('select','Red Crab'):find('Red Crab',1,true));api=open()
assert(api.settings().selected=='Red Crab')
j=job(100,true)
assert(api.step(j,player,now,notify)=='wait' and cmds[3]=='input /mount "Red Crab"')
assert(api.step(j,player,now+7,notify)=='ready')
assert(api.step(j,player,now+8,notify)=='ready' and #cmds==3)
api.command('off');api=open()
assert(not api.settings().enabled and api.step(job(100,true),player,now+100,notify)=='ready')
api.command('on');api.command('random')
local name=api.choose();assert(name=='Chocobo' or name=='Raptor' or name=='Red Crab')
items={};now=400;assert(not api.choose(true) and not api.expected(100))
os.remove(path)
print('Mount defaults, unlocked list, saved preference, eligibility, pending, cooldown, dismount, fallback and random OK')
