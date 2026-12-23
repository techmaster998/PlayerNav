local file=assert(arg[1])
local m={x=-16,y=0,z=0}
local t={id=23,name='Test Vendor',is_npc=true,spawn_type=2,valid_target=true,x=16,y=0,z=0}
local pc={id=44,name='Friend',is_npc=false,spawn_type=1,valid_target=true,x=16,y=0,z=0}
local ev,now,z,move,chat,commands={},0,231,nil,'',{}
local open=io.open
local snapshot
local saved=""
local native=false
local mobArray={t,pc}
io.open=function(path,mode)
    if path=="./data/crossings.tsv" then
        return {write=function(_,s) saved=saved..s;return true end,lines=function()return saved:gmatch("[^\n]+")end,close=function()return true end}
    end
    if native and path:match("^%./data/33[02]%.pnav$") then return open(file,mode) end
    if path=='./data/231.pnav' then return open(file,mode) end
    if mode=='wb' then
        return {write=function(_,s) snapshot=s;return true end,close=function() return true end}
    end
end
package.loaded.resources={zones={[231]={en="Northern San d'Oria"}}}
package.loaded.socket={gettime=function() return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f) ev[k]=f end,
 add_to_chat=function(_,s) chat=s end,send_command=function(s) commands[#commands+1]=s end,
 ffxi={get_info=function() return {zone=z} end,get_player=function() return {status=0} end,
 get_map_data=function() return 4 end,get_mob_array=function()return mobArray end,
 get_mob_by_target=function(id) return id=='me' and m or t end,
 get_mob_by_name=function()return pc end,get_mob_by_id=function(id)return id==23 and t or pc end,
 run=function(x,y) move=x and {x,y} or nil end}}
dofile('PlayerNav.lua')
local cmd=ev['addon command']
local function tick(dt) now=now+(dt or .07);ev.prerender() end
local function walk()
    tick()
    for i=1,250 do
        if not move then break end
        local d=math.sqrt(move[1]^2+move[2]^2)
        m.x=m.x+.4*move[1]/d;m.y=m.y+.4*move[2]/d;tick()
    end
    assert(not move,chat)
end
cmd('mark');cmd('snapshot')
assert(snapshot:find('Test Vendor') and not snapshot:find('Friend') and snapshot:find('mark'))
cmd('npc','Test','Vendor');walk();assert(chat:find('Reached Test Vendor'),chat)
cmd('npc','Vendor');walk();assert(chat:find('Reached Test Vendor'),chat)
local t2={id=24,name='Test Vendor II',is_npc=true,spawn_type=2,valid_target=true,x=16,y=0,z=0}
local untargetable={id=25,name='Test Vendor Hidden',is_npc=true,spawn_type=2,valid_target=false,x=16,y=0,z=0}
mobArray[#mobArray+1]=t2;mobArray[#mobArray+1]=untargetable
cmd('npc','Test');assert(chat:find('Several NPCs match') and not move,chat)
mobArray[#mobArray]=nil;mobArray[#mobArray]=nil
z=230;ev['zone change']();cmd('status');assert(chat:find('Map 4') and chat:find('231'))
cmd('return');assert(not move and #commands==0)
cmd('return','aa');assert(commands[1]:find('nav #z231'))
z=231;ev['zone change']();tick(.5);tick(6);walk();assert(chat:find('arrived'),chat)
cmd('npc');tick();assert(move);t.valid_target=false;tick(.4);assert(not move)
cmd('follow','Friend')
local old=os.time
os.time=function()return old()+4 end
tick(.4);walk();assert(chat:find('Reached Friend'),chat)
os.time=old
native=true
commands={}
local function change(n)
    z=n;m.x=-16;m.y=0;ev['zone change'](n)
end
local function teach(n)
    m.x=-16;m.y=0
    cmd('learn')
    for i=1,12 do m.x=m.x+.4;tick() end
    change(n)
    assert(chat:find('Learned'),chat)
end
local function cross(n)
    for i=1,180 do
        tick()
        if move then
            assert(move[1]>0,chat)
            m.x=m.x+.4
            if m.x>=-11 then change(n);return end
        end
    end
    error(chat)
end
m.x=-20;m.y=0
cmd('mark')
change(330)
cmd('return','travel');assert(chat:find('No walking') and not move,chat)
teach(332);teach(231)
change(330)
cmd('route');assert(chat:find('330 %-> 332 %-> 231') and not move,chat)
cmd('return');tick();cmd('stop');assert(not move)
cmd('return');cross(231);assert(chat:find('Unexpected') and not move,chat)
change(330)
cmd('return','travel');cross(332);cross(231);tick();tick(3.5);walk()
assert(chat:find('arrived') and #commands==0,chat)
cmd('learn');m.x=m.x+10;tick();assert(chat:find('Training stopped'),chat)
change(332);cmd('return');tick();tick(2);assert(not move);tick(51);assert(chat:find('timed out'),chat)
ev.logout();cmd('return');assert(chat:find('first'))
io.open=open
print('Locations OK')
