local M=dofile('modules/friends.lua')
local C=dofile('modules/mark_code.lua')
local example=[=[
error("never execute this file")
-- local party = {friends={{name='NotReal'}}}
local other = "local party = {friends={{name='Fake'}}}"
--[==[ local party={friends={{name='Ignore'}}} ]==]
local settings = {friends={{name='WrongTable'}}}
local party = {enabled = true,
    friends = {
        {name = 'Alice', nick = 'A'},
        {nick = 'B', name = "Bob"},
        {name = 'aLiCe', nick = 'duplicate'},
        -- {name='NotActive'},
        {name='Bad;Command'},
        {name='Esc\\aped'},
    },
    another = {name='NotFriend'},
}
]=]
local list=assert(M.parse_autoattack(example))
assert(#list==2 and list[1]=='Alice' and list[2]=='Bob')
assert(not M.parse_autoattack('local party={friends={{name="Alice"}'))
assert(#assert(M.parse_autoattack('local party={friends={}}'))==0)
assert(not M.parse_autoattack('local something={friends={{name="Alice"}}}'))
local function write(path,txt)
    local f=assert(io.open(path,'wb'));assert(f:write(txt));assert(f:close())
end
local source,pathA,pathB=os.tmpname(),os.tmpname(),os.tmpname()
os.remove(pathA);os.remove(pathB);write(source,example)
local now=100
local sent,notice,saved={}, {}, {}
local posA={zone=231,x=-16.15,y=2.01,z=-1.3,mapid=0}
local posB={zone=104,x=123.4,y=567.8,z=9.12,mapid=3}
local function opts(path,self,pos)
    return {
        path=path,sources={source},codec=C,clock=function()return now end,
        selfName=function()return self end,position=function()return pos end,
        validZone=function(z)return z==231 or z==104 end,
        notice=function(s)notice[#notice+1]=s end,
        send=function(to,msg)sent[#sent+1]={from=self,to=to,msg=msg}end,
        save=function(name,p)saved[#saved+1]={name=name,p=p};return true,name..' snapshot' end,
    }
end
local aOpts,bOpts=opts(pathA,'Alice',posA),opts(pathB,'Bob',posB)
local a,b=M.open(aOpts),M.open(bOpts)
assert(#a.list()==1 and a.list()[1]=='Bob')
assert(#b.list()==1 and b.list()[1]=='Alice')
assert(not a.enabled() and not b.enabled())
assert(not a.add('Alice') and not a.add('bOB') and not a.add('Bad;name'))
assert(a.request('bob'))
local query=sent[1].msg
assert(sent[1].to=='Bob')
b.receive(query,'Alice',3);assert(#sent==1,'Sharing default must be off')
assert(b.share('on'));assert(b.enabled())
-- Account switch must not inherit consent.
assert(not M.open(opts(pathB,'Other',posB)).enabled())
b.receive(query,'Stranger',3);b.receive(query,'Alice',4);assert(#sent==1)
b.receive(query,'Alice',3);assert(#sent==2)
local reply=sent[2].msg
assert(sent[2].to=='Alice')
b.receive(query,'Alice',3);assert(#sent==2,'rate limit')
a.receive(reply,'Stranger',3);a.receive(reply,'Bob',4);assert(#saved==0)
a.receive(reply:gsub('%d+ ', '999999 '),'Bob',3);assert(#saved==0)
a.receive(reply:sub(1,-2)..'!', 'Bob',3);assert(#saved==0)
assert(a.pending()=='Bob')
a.receive(reply,'Bob',3);assert(#saved==1 and not a.pending())
assert(saved[1].name=='Bob' and saved[1].p.zone==104 and saved[1].p.x==posB.x and saved[1].p.mapid==3)
a.receive(reply,'Bob',3);assert(#saved==1,'replay accepted')
assert(not a.request('Bob'),'request rate limit')
now=now+16;assert(a.request('Bob'));assert(not a.request('Bob'))
now=now+16;a.tick();assert(not a.pending() and notice[#notice]:find('No location reply'))
a.receive(reply,'Bob',3);assert(#saved==1)
assert(a.request('Bob'));assert(a.remove('Bob'));assert(not a.pending())
assert(#M.open(aOpts).list()==0,'Removed friend unexpectedly reimported')
assert(M.open(bOpts).enabled(),'Consent did not persist')
assert(b.share('off'));assert(not M.open(bOpts).enabled())
write(pathA,'');a=M.open(aOpts);assert(#a.list()==0 and not a.enabled() and not a.add('Bob'))
os.remove(source);os.remove(pathA);os.remove(pathB)
print('Friends: inert import, first run only, per-character consent, two-client snapshot, spoof/replay/expiry/rate limits OK')
