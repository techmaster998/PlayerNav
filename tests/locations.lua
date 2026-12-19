local file=assert(arg[1])
local m={x=-16,y=0,z=0}
local t={id=23,name='Test Vendor',is_npc=true,spawn_type=2,valid_target=true,x=16,y=0,z=0}
local pc={id=44,name='Friend',is_npc=false,spawn_type=1,valid_target=true,x=16,y=0,z=0}
local ev,now,z,move,chat,commands={},0,231,nil,'',{}
local open=io.open
local snapshot
io.open=function(path,mode)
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
 get_map_data=function() return 4 end,get_mob_array=function()return {t,pc}end,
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
z=230;ev['zone change']();cmd('status');assert(chat:find('Map 4') and chat:find('231'))
cmd('return');assert(not move and #commands==0)
cmd('return','travel');assert(commands[1]:find('nav #z231'))
z=231;ev['zone change']();tick(.5);tick(6);walk();assert(chat:find('arrived'),chat)
cmd('npc');tick();assert(move);t.valid_target=false;tick(.4);assert(not move)
cmd('follow','Friend')
local old=os.time
os.time=function()return old()+4 end
tick(.4);walk();assert(chat:find('Reached Friend'),chat)
os.time=old
ev.logout();cmd('return');assert(chat:find('first'))
io.open=open
print('Locations OK')
