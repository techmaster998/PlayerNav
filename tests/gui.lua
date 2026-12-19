-- GUI regression without launching Windower. Text extents and click handling
-- are mocked; existing navigation modules and command handlers are real.
local all,events,now,chat={}, {},0,{}
local function on(k,f)
    local list=events[k] or {};list[#list+1]=f;events[k]=list
end
local function emit(k,...)
    for _,f in ipairs(events[k] or {}) do if f(...) then return true end end
end
package.loaded.texts={new=function(_,settings)
    local t={fontSize=settings.text.size,padding=settings.padding}
    function t:show() self.shown=true end
    function t:hide() self.shown=false end
    function t:text(s) self.label=s end
    function t:pos(x,y) self.x=x;self.y=y end
    function t:size(n) self.fontSize=n end
    function t:pad(n) self.padding=n end
    function t:extents() return #self.label*self.fontSize*.7+self.padding*2,self.fontSize*1.35+self.padding*2 end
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
local clipboard,chatOpen,focused='',false,true
local screenW,screenH=1024,768
local trace={}
package.loaded.resources={zones={[231]={en='Northern San d\'Oria'},[230]={en='Southern San d\'Oria'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=on,add_to_chat=function(_,s)chat[#chat+1]=s end,
    get_from_clipboard=function()return clipboard end,has_focus=function()return focused end,
    chat={is_open=function()return chatOpen end},
    get_windower_settings=function()return {ui_x_res=screenW,ui_y_res=screenH} end,
    send_command=function()error('GUI must not send external commands')end,
    ffxi={get_info=function()return {zone=231}end,get_player=function()return {status=0}end,
    get_mob_by_target=function()return m end,run=function(x,y)move=x and {x,y} or nil end}}
local open=io.open
local saved={}
for i=1,8 do saved[#saved+1]=('S\tDestination %02d\t231\t16\t0\t0\t1'):format(i) end
saved[#saved+1]='S\tTest Mark With Spaces\t231\t16\t0\t0\t1'
local positionFile='24\t150\n'
local actual=assert(arg[1])
io.open=function(path,mode)
    if path=='./data/destinations.tsv' and mode=='r' then
        return {lines=function()
            local i=0;return function()i=i+1;return saved[i]end
        end,close=function()end}
    end
    if path=='./data/destinations.tsv' and mode=='a' then
        return {write=function(_,v)for line in v:gmatch('[^\n]+') do saved[#saved+1]=line end;return true end,close=function()return true end}
    end
    if mode=='w' and path:match('journey%-%d+%.tsv$') then
        return {write=function(_,v)trace[#trace+1]=v;return true end,flush=function()end,close=function()return true end}
    end
    if path=='./data/231.pnav' then return open(actual,mode) end
    if path=='./data/gui-position.tsv' and mode=='r' and positionFile then
        return {read=function()return positionFile:gsub('\n$','')end,close=function()end}
    end
    if path=='./data/gui-position.tsv' and mode=='w' then
        return {write=function(_,v)positionFile=v;return true end,close=function()return true end}
    end
end
dofile('PlayerNav.lua')
local cmd=function(...)emit('addon command',...)end
check('[PN]');assert(find('[PN]').fontSize==18)
click('[PN]');check('Saved destinations (9)');check('Destination 01')
assert(not find('Destination 07'))
click('Next >');check('Destination 07');check('Test Mark With Spaces')
click('Test Mark With Spaces');check('Selected: Test Mark With Spaces');check('Zone 231')
click('Preview route');tick(12)
assert(not move and table.concat(chat,'\n'):find('preview only',1,true))
click('Visit mark');tick(12);assert(move)
click('Journey');check('Navigation active');check('Stop navigation')
-- Scaling while a journey is active must leave movement intact.
click(' + ');assert(move and find('[Minimize]').fontSize==20)
cmd('gui','size','22');assert(move and find('[Minimize]').fontSize==22)
assert(positionFile:match('\t22\n$'))
click(' - ');assert(move and find('[Minimize]').fontSize==20)
cmd('gui','size','bad');assert(find('[Minimize]').fontSize==20)
cmd('gui','size','reset');assert(move and find('[Minimize]').fontSize==18)
-- UI open/close is permitted mid-route and does not cancel it.
cmd('gui','hide');assert(not find('PlayerNav') and move)
cmd('gui','show');check('Navigation active');assert(move)
click('Marks');check('Navigation active. Stop')
click('Visit mark');assert(move)
click('New mark');assert(not find('New mark at current position') and move)
click('Journey');click('Stop navigation');assert(not move)
check('Idle')
-- Deliberately leave the corridor to verify an exact terminal log event.
click('Marks');click('Visit mark');tick(12);assert(move)
m.x=0;m.y=0;tick(10);assert(not move)
assert(table.concat(trace,'\n'):find('ROUTE_EXIT',1,true))
assert(table.concat(trace,'\n'):find('xyz=0.0000,0.0000,0.0000',1,true))
m.x=-16
-- Use the actual GUI keyboard callback and the existing destination journal.
local function pressKey(dik)
    assert(emit('keyboard',dik,true,0,false))
    assert(emit('keyboard',dik,false,0,false))
end
local function paste(text)
    clipboard=text
    assert(emit('keyboard',29,true,0,false));pressKey(47)
    assert(emit('keyboard',29,false,0,false))
end
local function stored(name)
    return dofile('modules/destinations.lua').open('./data/destinations.tsv').get(name)
end
assert(not emit('keyboard',30,true,0,false),'Idle GUI captured typing')
click('New mark');check('New mark at current position')
assert(emit('keyboard',42,true,0,false));pressKey(46);assert(emit('keyboard',42,false,0,false))
for _,k in ipairs({30,50,25,57,2}) do pressKey(k) end
check('Camp 1');pressKey(28)
check('Saved destinations (10)');check('Selected: Camp 1')
local original=assert(stored('Camp 1'))
assert(original.zone==231 and original.x==-16 and original.y==0)
click('New mark');paste('Camp 1');pressKey(28);check('Name already exists')
assert(#saved==10)
click('Cancel')
click('Rename');check('Rename saved mark')
paste('Camp North');click('Save')
check('Selected: Camp North')
assert(not stored('Camp 1') and stored('Camp North').x==original.x)
click('Delete');check('Delete saved mark?')
pressKey(1);assert(stored('Camp North'))
click('Delete');click('Confirm delete');check('Saved destinations (9)');assert(not stored('Camp North'))
-- Ordinary chat and focus loss must not be captured.
chatOpen=true;click('New mark');check('Close the game chat box')
assert(not emit('keyboard',30,true,0,false))
chatOpen=false;click('New mark');focused=false
assert(not emit('keyboard',30,true,0,false))
focused=true;assert(not find('New mark at current position'))
click('New mark');assert(not emit('mouse',1,1000,740,0,false))
assert(not emit('keyboard',30,true,0,false))
click('Settings');check('Logging is enabled.');check('GUI size: 18 pt')
click(' Larger ');check('GUI size: 20 pt');assert(find('[Minimize]').fontSize==20)
click(' Smaller ');check('GUI size: 18 pt');assert(find('[Minimize]').fontSize==18)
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
-- The full panel must fit the UI viewport at large scale or a smaller
-- window. All body rows, including actions, should remain reachable.
local function onScreen()
    for _,w in ipairs(all) do if w.shown then
        local width,height=w:extents()
        assert(w.x>=0 and w.y>=0 and w.x+width<=screenW+.01 and w.y+height<=screenH+.01,
            'GUI clipped: '..w.label)
    end end
end
cmd('gui','scale','32');assert(positionFile:match('\t32\n$'))
screenW,screenH=640,480;tick(12);onScreen()
check('[Minimize]');check('GUI size: 32 pt');assert(find('[Minimize]').fontSize<32)
screenW,screenH=1024,360;tick(12);onScreen()
local function scrollTo(label)
    for i=1,30 do
        onScreen()
        if find(label) then return end
        local down=find('Down v')
        assert(down,'No scroll control for '..label)
        click('Down v')
    end
    error('Could not reach '..label)
end
scrollTo('Hide panel')
assert(emit('mouse',10,find('[Minimize]').x+5,find('[Minimize]').y+5,120,false))
scrollTo('Hide panel')
click('Marks');scrollTo('New mark');click('New mark')
scrollTo(' Cancel ');click(' Cancel ')
cmd('gui','size','reset');onScreen();assert(find('[Minimize]').fontSize==18)
screenW,screenH=1024,768;tick(12);onScreen()
-- Reload GUI using the real factory and the mock preference file.
cmd('gui','size','24');assert(positionFile:match('\t24\n$'))
emit('unload')
local guiFactory=assert(loadfile('modules/gui.lua'))()
local reopened=guiFactory({version='test',state=function()return {} end,marks=function()return {} end},function()return now end,'./data/gui-position.tsv')
assert(find('[PN]').fontSize==24)
reopened.destroy()
for _,w in ipairs(all) do assert(w.destroyed and not w.shown) end
io.open=open
print('GUI tabs, mark editing, route/visit, exact route-exit trace, font scaling, responsive scrolling, persistence, keyboard focus, drag and unload OK')
