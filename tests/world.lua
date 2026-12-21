-- Run with the filtered Northern San d'Oria export as arg[1].
-- Southern is a synthetic rectangle over the actual catalog crossing.
local file=assert(arg[1])
local ev,now,z,move,msg={},0,231,nil,''
local m={x=52.84,y=29.61,z=-.2}
local open=io.open
local function floor()
    local bytes='PNAV'..string.char(1,0,4,0,1,0)
    for _,v in ipairs({{193,32},{65,32},{65,64},{193,64}}) do
        bytes=bytes..string.char(0,0,32,v[1],0,0,v[2]==64 and 128 or 0,66,0,0,0,192)
    end
    return bytes..string.char(4,0,0,1,0,2,0,3,0)..string.rep(string.char(255),8)
end
io.open=function(path,mode)
    if path=='./data/231.pnav' then return open(file,mode) end
    if path=='./data/230.pnav' then return {read=floor,close=function() end} end
end
package.loaded.resources={zones={[231]={en="Northern San d'Oria"},[230]={en="Southern San d'Oria"}}}
package.loaded.socket={gettime=function() return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f) ev[k]=f end,
 add_to_chat=function(_,s) msg=s end,send_command=function()error('Unexpected external command')end,
 ffxi={get_info=function()return {zone=z}end,get_player=function()return {status=0}end,
 get_mob_by_target=function()return m end,run=function(x,y)move=x and {x,y} or nil end}}
local C=dofile('modules/crossings.lua')
local nav=dofile('modules/pnav.lua')
local yes=function()return true end
local g=nav.load('./data/231.pnav',yes)
local edge=C.route(231,230,yes,m)[1]
assert(C.bind(nav,g,nav.start(g,m,yes),edge,yes))
assert(not C.bind(nav,g,{},edge,yes))
assert(#C.route(230,232,yes,m)==2)
assert(not C.route(230,232,function(id)return id==232 end,m))
dofile('PlayerNav.lua')
local cmd=ev['addon command']
local function tick()
    now=now+.06;ev.prerender()
    if move then
        local len=math.sqrt(move[1]^2+move[2]^2)
        m.x=m.x+.28*move[1]/len;m.y=m.y+.28*move[2]/len
    end
end
cmd('mark')
z=230;m={x=0,y=47,z=-2};ev['zone change'](230)
cmd('route');assert(msg:find('230 %-> 231') and not move,msg)
tick();assert(msg:find('preview only') and not move,msg)
cmd('travel','Northern','San',"d'Oria");tick();assert(move,msg)
cmd('stop');assert(not move)
cmd('return')
for i=1,100 do tick();if m.y>57 then break end end
assert(m.y>57 and math.abs(m.x)<.5,msg)
z=231;m={x=.007,y=-32.47,z=0};ev['zone change'](231)
assert(not move)
for i=1,700 do
    tick()
    local p=nav.probe(g,m,yes)
    if p.id then m.z=p.z+.1 end
    if msg:find('arrived') then break end
end
assert(msg:find('arrived') and not move,msg)
assert(math.sqrt((m.x-52.84)^2+(m.y-29.61)^2)<.75)
io.open=open
print('Catalog return OK')
