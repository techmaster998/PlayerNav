-- GUI regression without launching Windower. Text extents and click handling
-- are mocked; existing navigation modules and command handlers are real.
local all,events,now,chat={}, {},0,{}
local function on(k,f)
    local list=events[k] or {};list[#list+1]=f;events[k]=list
end
local function emit(k,...)
    for _,f in ipairs(events[k] or {}) do if f(...) then return true end end
end
package.loaded.texts={new=function()
    local t={}
    function t:show() self.shown=true end
    function t:hide() self.shown=false end
    function t:text(s) self.label=s end
    function t:pos(x,y) self.x=x;self.y=y end
    function t:extents() return #self.label*8+6,22 end
    function t:color(...) end
    function t:bg_color(...) end
    function t:hover(x,y)
        local w,h=self:extents()
        return self.shown and x>=self.x and x<self.x+w and y>=self.y and y<self.y+h
    end
    function t:destroy() self.destroyed=true;self.shown=false end
    all[#all+1]=t;return t
end}
local function find(s)
    for _,w in ipairs(all) do if w.shown and w.label:find(s,1,true) then return w end end
end
local function click(s)
    local w=assert(find(s),'Missing GUI control '..s)
    assert(emit('mouse',1,w.x+3,w.y+5,0,false))
    assert(emit('mouse',2,w.x+3,w.y+5,0,false))
end
local function tick(n)
    for i=1,n do now=now+.06;emit('prerender') end
end
local function check(s) assert(find(s),'Missing label '..s) end
local m={x=-16,y=0,z=0}
local move
package.loaded.resources={zones={[231]={en='Northern San d\'Oria'},[230]={en='Southern San d\'Oria'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=on,add_to_chat=function(_,s)chat[#chat+1]=s end,
    get_windower_settings=function()return {ui_x_res=1024,ui_y_res=768} end,
    send_command=function()error('GUI must not send external commands')end,
    ffxi={get_info=function()return {zone=231}end,get_player=function()return {status=0}end,
    get_mob_by_target=function()return m end,run=function(x,y)move=x and {x,y} or nil end}}
local open=io.open
local saved={}
for i=1,8 do saved[#saved+1]=('S\tDestination %02d\t231\t16\t0\t0\t1'):format(i) end
saved[#saved+1]='S\tTest Mark With Spaces\t231\t16\t0\t0\t1'
local positionFile
local actual=assert(arg[1])
io.open=function(path,mode)
    if path=='./data/destinations.tsv' and mode=='r' then
        return {lines=function()
            local i=0;return function()i=i+1;return saved[i]end
        end,close=function()end}
    end
    if path=='./data/231.pnav' then return open(actual,mode) end
    if path=='./data/gui-position.tsv' and mode=='w' then
        return {write=function(_,v)positionFile=v;return true end,close=function()return true end}
    end
end
dofile('PlayerNav.lua')
local cmd=function(...)emit('addon command',...)end
check('[PN]')
click('[PN]');check('Saved destinations (9)');check('Destination 01')
assert(not find('Destination 07'))
click('Next >');check('Destination 07');check('Test Mark With Spaces')
click('Test Mark With Spaces');check('Selected: Test Mark With Spaces');check('Zone 231')
click('Preview route');tick(12)
assert(not move and table.concat(chat,'\n'):find('preview only',1,true))
click('Visit mark');tick(12);assert(move)
click('Journey');check('Navigation active');check('Stop navigation')
-- UI open/close is permitted mid-route and does not cancel it.
cmd('gui','hide');assert(not find('PlayerNav') and move)
cmd('gui','show');check('Navigation active');assert(move)
click('Marks');check('Navigation active. Stop')
click('Visit mark');assert(move)
click('Journey');click('Stop navigation');assert(not move)
check('Idle')
click('Settings');check('Logging is enabled.')
click('Disable logging');check('Logging is disabled.')
click('Enable logging');check('Logging is enabled.')
-- Dragging the header moves but does not minimize it.
local header=assert(find('[Minimize]'))
local hx,hy=header.x,header.y
assert(emit('mouse',1,hx+3,hy+5,0,false))
assert(emit('mouse',0,hx+53,hy+45,0,false))
assert(emit('mouse',2,hx+53,hy+45,0,false))
assert(header.x==hx+50 and header.y==hy+40 and positionFile)
click('Travel');check('Current area');check('Northern San')
click('Settings');click('Hide panel');assert(not find('PlayerNav'))
cmd('gui','show');check('Journey recording')
emit('unload')
for _,w in ipairs(all) do assert(w.destroyed and not w.shown) end
io.open=open
print('GUI tabs, paging, named route/visit, active route, stop, settings, drag, hide and unload OK')
