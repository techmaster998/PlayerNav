-- GUI regression without launching Windower. Text extents and click handling
-- are mocked; existing navigation modules and command handlers are real.
local all,events,now,chat={}, {},0,{}
local rects={}
local visibilityChanges,textureLoads=0,0
local function on(k,f)
    local list=events[k] or {};list[#list+1]=f;events[k]=list
end
local function emit(k,...)
    for _,f in ipairs(events[k] or {}) do if f(...) then return true end end
end
package.loaded.texts={new=function(_,settings)
    local t={fontSize=settings.text.size,padding=settings.padding}
    function t:show() self.shown=true;visibilityChanges=visibilityChanges+1 end
    function t:hide() self.shown=false;visibilityChanges=visibilityChanges+1 end
    function t:text(s) self.label=s end
    function t:pos(x,y) self.x=x;self.y=y end
    function t:size(n) self.fontSize=n end
    function t:pad(n) self.padding=n end
    -- Deliberately fail if the GUI consults native text extents or hover.
    -- The real client may return stale sizes during a font change.
    function t:extents() error('Layout must not use text extents') end
    function t:color(...) end
    function t:bg_color(...) end
    function t:hover() error('Input must not use text hover') end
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
local chatBuffer='previous message';local chatStatusError=false
local nativeTypes,friendFile=0,nil
local screenW,screenH=1024,768
local trace={}
package.loaded.resources={mounts={[0]={en='Chocobo'},[1]={en='Raptor'}},zones={[231]={en='Northern San d\'Oria'},[230]={en='Southern San d\'Oria'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=on,add_to_chat=function(_,s)chat[#chat+1]=s end,
    get_from_clipboard=function()return clipboard end,copy_to_clipboard=function(s)clipboard=s end,has_focus=function()return focused end,
    chat={is_open=function()if chatStatusError then error('Unavailable') end;return chatOpen end,
        get_input=function() return chatBuffer end},
    get_windower_settings=function()return {ui_x_res=screenW,ui_y_res=screenH} end,
    send_command=function(s)
        assert(s=='type "//pn editname "','Unexpected external command: '..s)
        nativeTypes=nativeTypes+1;chatOpen=true;chatBuffer='//pn editname '
    end,
    ffxi={get_info=function()return {zone=231}end,get_player=function()return {status=0,name='Tester'}end,
    get_key_items=function()return {3072,3073}end,get_mob_by_target=function()return m end,run=function(x,y)move=x and {x,y} or nil end}}
windower.prim={
    create=function(id) assert(not rects[id]);rects[id]={} end,
    delete=function(id) assert(rects[id]);rects[id]=nil end,
    set_visibility=function(id,v) rects[id].shown=v end,
    set_position=function(id,x,y) rects[id].x=x;rects[id].y=y end,
    set_size=function(id,w,h) rects[id].w=w;rects[id].h=h end,
    set_color=function(id,...) rects[id].color={...} end,
    set_texture=function(id,path)textureLoads=textureLoads+1;rects[id].texture=path end,
}
local open=io.open
local saved={}
for i=1,8 do saved[#saved+1]=('S\tDestination %02d\t231\t16\t0\t0\t1'):format(i) end
saved[#saved+1]='S\tTest Mark With Spaces\t231\t16\t0\t0\t1'
local positionFile='24\t150\n'
local mountFile
-- Self-contained U-shaped corridor; optional external fixture still works.
local actual=arg[1]
local generated=not actual
if generated then
    actual=os.tmpname()
    local function u16(n)return string.char(n%256,math.floor(n/256))end
    local f={[-20]=string.char(0,0,160,193),[-12]=string.char(0,0,64,193),
        [-4]=string.char(0,0,128,192),[0]=string.char(0,0,0,0),
        [4]=string.char(0,0,128,64),[12]=string.char(0,0,64,65),[20]=string.char(0,0,160,65)}
    local bytes='PNAV'..u16(1)..u16(12)..u16(5)
    for _,y in ipairs({-4,4,12}) do for _,x in ipairs({-20,-12,12,20}) do bytes=bytes..f[x]..f[y]..f[0] end end
    local function poly(vertices,adj)
        local s=string.char(#vertices)
        for _,v in ipairs(vertices) do s=s..u16(v) end
        for _,v in ipairs(adj) do s=s..u16(v) end
        return s
    end
    local N=65535
    bytes=bytes..poly({0,1,5,4},{N,N,1,N})..poly({4,5,9,8},{0,2,N,N})..
        poly({5,6,10,9},{N,3,N,1})..poly({6,7,11,10},{4,N,N,2})..poly({2,3,7,6},{N,N,3,N})
    local fixture=assert(open(actual,'wb'));fixture:write(bytes);fixture:close()
end
io.open=function(path,mode)
    if path=='./data/friends.tsv' then
        if mode=='r' and friendFile then
            local first=true
            return {read=function()return 'PNFR1'end,lines=function()
                local iter=friendFile:gmatch('[^\n]+');iter();return iter
            end,close=function()return true end}
        elseif mode=='w' or mode=='a' then
            if mode=='w' then friendFile='' end
            return {write=function(_,v)friendFile=friendFile..v;return true end,close=function()return true end}
        end
        return nil,'missing',2
    end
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
    if path=='./data/mounts.txt' and mode=='w' then return {write=function(_,v)mountFile=v;return true end,close=function()return true end} end
    if path=='./data/231.pnav' then return open(actual,mode) end
    if mode=='wb' and path:match('cache/journey%-atlas%-%d+%.bmp$') then
        return {write=function(_,v) assert(v:sub(1,2)=='BM');return true end,close=function()return true end}
    end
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
m.x=-15
cmd('begin');assert(not move and table.concat(chat,'\n'):find('You moved since preview',1,true))
m.x=-16
-- Use the same explicit Begin button/handler; the ready preview never moves on its own.
click('Begin journey');tick(12);assert(move)
check('Stop navigation')
-- The real movement coroutine, view model, optional worker and GUI work
-- together: map generation cannot stop movement or reload every frame.
tick(10)
local image=assert(rects.PlayerNav_gui_route_map)
assert(image.shown and image.w>300 and move and textureLoads>=1)
check('Stop navigation')
local stableLoads=textureLoads;tick(5);assert(textureLoads==stableLoads and move)
click('Hide route map');assert(not image.shown and move)
-- Reset the synthetic stationary journey's stall timer before the original tests.
click('Stop navigation');click('Marks');click('Visit mark');tick(12);click('Navigation');assert(move)
-- Scaling while a journey is active must leave movement intact.
click(' +');assert(move and find('Minimize').fontSize==20)
cmd('gui','size','22');assert(move and find('Minimize').fontSize==22)
assert(positionFile:match('\t22\n$'))
click(' -');assert(move and find('Minimize').fontSize==20)
cmd('gui','size','bad');assert(find('Minimize').fontSize==20)
cmd('gui','size','reset');assert(move and find('Minimize').fontSize==18)
-- Holding a dangerous action during a viewport change cannot activate it.
local stop=assert(find('Stop navigation'))
assert(emit('mouse',1,stop.x+3,stop.y+5,0,false))
screenW,screenH=640,480;tick(9)
emit('mouse',2,stop.x+3,stop.y+5,0,false)
assert(move,'Reflow activated Stop')
screenW,screenH=1024,768;tick(9)
-- UI open/close is permitted mid-route and does not cancel it.
cmd('gui','hide');assert(not find('PlayerNav') and move)
cmd('gui','show');check('Navigation active');assert(move)
click('Marks');check('Navigation active. Stop')
click('Visit mark');assert(move)
click('New mark');assert(not find('New mark at current position') and move)
click('Navigation');click('Stop navigation');assert(not move)
check('Idle')
-- Deliberately leave the corridor to verify an exact terminal log event.
click('Marks');click('Visit mark');tick(12);assert(move)
m.x=0;m.y=0;tick(10);assert(not move)
assert(table.concat(trace,'\n'):find('ROUTE_EXIT',1,true))
assert(table.concat(trace,'\n'):find('xyz=0.0000,0.0000,0.0000',1,true))
m.x=-16
-- Native chat owns typing: the overlay must not capture press or release.
local function stored(name)
    return dofile('modules/destinations.lua').open('./data/destinations.tsv').get(name)
end
local function submit(...)
    cmd('editname',...);chatOpen=false;tick(10)
end
assert(not emit('keyboard',30,true,0,false),'Idle GUI captured typing')
click('New mark');check('New mark at current position');assert(chatOpen and nativeTypes==1)
for _,k in ipairs({17,30,31,32,28}) do
    assert(not emit('keyboard',k,true,0,false))
    assert(not emit('keyboard',k,false,0,false))
end
m.x=-15
submit('Camp','1')
check('Saved destinations (10)');check('Selected: Camp 1')
local original=assert(stored('Camp 1'))
assert(original.zone==231 and original.x==-16 and original.y==0)
m.x=-16
click('New mark');submit('Camp','1');check('Name already exists')
assert(#saved==10)
click('Cancel')
click('Rename');check('Rename saved mark');submit('Camp','North')
check('Selected: Camp North')
assert(not stored('Camp 1') and stored('Camp North').x==original.x)
click('Copy location code')
local code=clipboard
assert(#code==20)
cmd('import',code,'Imported','Camp');assert(stored('Imported Camp').x==original.x)
cmd('unmark','Imported Camp')
click('Delete');check('Delete saved mark?')
assert(emit('keyboard',1,true,0,false));tick(10);assert(stored('Camp North'))
click('Delete');click('Confirm delete');check('Saved destinations (9)');assert(not stored('Camp North'))
-- A failed chat status read must offer manual entry without overwriting
-- unknown chat state or capturing movement keys.
chatStatusError=true;local priorTypes=nativeTypes
click('New mark');check('New mark at current position')
assert(nativeTypes==priorTypes and not emit('keyboard',30,true,0,false))
click('Cancel');chatStatusError=false
-- Ordinary chat and focus loss must not be captured.
chatOpen=true;click('New mark');check('Close the game chat box')
assert(not emit('keyboard',30,true,0,false))
chatOpen=false;click('New mark');focused=false;tick(10)
assert(not emit('keyboard',30,true,0,false))
focused=true;chatOpen=false;assert(not find('New mark at current position'))
click('New mark');chatOpen=false;assert(not emit('mouse',1,1000,740,0,false))
assert(not emit('keyboard',30,true,0,false))
-- The new friend list is reachable without widening the dashboard.
click('Friends >');check('Location sharing: Off')
click('Add friend');submit('Example');check('Example')
click('Enable sharing');check('Location sharing: On')
click('Disable sharing');check('Location sharing: Off')
click('Example');click('Remove');check('No friends saved')
click('< Marks')
click('Mounts');check('Automatic mounts: On');check('Preferred: Chocobo');check('Raptor')
click('Raptor');check('Preferred: Raptor');assert(mountFile=='on\nRaptor\n')
click('Random');check('Preferred: Random');click('Disable');check('Automatic mounts: Off')
click('Enable');click('Chocobo');check('Preferred: Chocobo');assert(mountFile=='on\nChocobo\n')
click('Settings');check('Logging is enabled.');check('GUI size: 18 pt')
click(' Larger');check('GUI size: 20 pt');assert(find('Minimize').fontSize==20)
click(' Smaller');check('GUI size: 18 pt');assert(find('Minimize').fontSize==18)
click('Disable logging');check('Logging is disabled.')
click('Enable logging');check('Logging is enabled.')
-- Dragging the header moves but does not minimize it.
-- Settings may fill the viewport; use a shorter tab to test unconstrained dragging.
click('Marks')
local header=assert(find('PlayerNav'))
local hx,hy=header.x,header.y
assert(emit('mouse',1,hx+3,hy+5,0,false))
assert(emit('mouse',0,hx+53,hy+45,0,false))
assert(emit('mouse',2,hx+53,hy+45,0,false))
assert(header.x==hx+50 and header.y==hy+40 and positionFile)
-- The explicit minimize control should be separate from the drag title.
click('PlayerNav');assert(find('Minimize'))
click('Minimize');check('[PN]');assert(not find('PlayerNav'))
click('[PN]');header=assert(find('PlayerNav'))
assert(header.x==hx+50 and header.y==hy+40)
click('Navigation');check('Current area');check('Northern San')
click('Settings');click('Hide panel');assert(not find('PlayerNav'))
cmd('gui','show');check('Journey recording')
-- The full panel must fit the UI viewport at large scale or a smaller
-- window. All body rows, including actions, should remain reachable.
local function onScreen()
    for _,w in ipairs(all) do if w.shown then
        local width,height=#w.label*w.fontSize*.7,w.fontSize*1.35
        assert(w.x>=0 and w.y>=0 and w.x+width<=screenW+.01 and w.y+height<=screenH+.01,
            'GUI clipped: '..w.label)
    end end
    -- Each row must span the same full fixed width. Check all visible
    -- rectangles, including empty parts of buttons, rather than glyphs.
    local rows={}
    for _,r in pairs(rects) do if r.shown then
        assert(r.x>=0 and r.y>=0 and r.x+r.w<=screenW and r.y+r.h<=screenH)
        local b=rows[r.y] or {left=math.huge,right=0}
        b.left=math.min(b.left,r.x);b.right=math.max(b.right,r.x+r.w)
        rows[r.y]=b
    end end
    local left,right
    for _,b in pairs(rows) do
        left=left or b.left;right=right or b.right
        assert(left==b.left and right==b.right,'Uneven row width')
    end
end
-- Rapid reflows and opening/closing must preserve the original anchor.
local savedPosition=positionFile:match('^(.-)\t%d+\n$')
for _,n in ipairs({32,12,28,18,32,18}) do
    cmd('gui','size',tostring(n));onScreen()
    click('Minimize');onScreen();click('[PN]');onScreen()
    assert(positionFile:match('^(.-)\t%d+\n$')==savedPosition)
end
-- A status refresh must not unnecessarily hide/show unchanged controls.
tick(12);local prior=visibilityChanges;tick(24);assert(visibilityChanges==prior)
-- Test clicks near the right edge of a button (outside its label).
local tab=assert(find('Navigation'))
local box
for _,r in pairs(rects) do if r.shown and tab.x>=r.x and tab.x<r.x+r.w and tab.y>=r.y and tab.y<r.y+r.h then box=r;break end end
assert(box)
assert(emit('mouse',1,box.x+box.w-2,box.y+5,0,false))
assert(emit('mouse',2,box.x+box.w-2,box.y+5,0,false))
check('Current area');click('Settings')
cmd('gui','scale','32');assert(positionFile:match('\t32\n$'))
screenW,screenH=640,480;tick(12);onScreen()
check('Minimize');check('GUI size: 32 pt');assert(find('Minimize').fontSize<32)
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
assert(emit('mouse',10,find('Minimize').x+5,find('Minimize').y+5,120,false))
scrollTo('Hide panel')
click('Marks');scrollTo('New mark');click('New mark')
scrollTo(' Cancel');click(' Cancel')
cmd('gui','size','reset');onScreen();assert(find('Minimize').fontSize==18)
screenW,screenH=1024,768;tick(12);onScreen()
-- Move to the far screen edge, zoom in and out. The temporary viewport
-- clamp must never be written into the user's drag preference.
local handle=assert(find('PlayerNav'))
assert(emit('mouse',1,handle.x+2,handle.y+2,0,false))
assert(emit('mouse',0,screenW-2,screenH-2,0,false))
assert(emit('mouse',2,screenW-2,screenH-2,0,false))
local edgeAnchor=positionFile:match('^(.-)\t%d+\n$')
onScreen()
cmd('gui','size','32');onScreen()
cmd('gui','size','18');onScreen()
assert(positionFile:match('^(.-)\t%d+\n$')==edgeAnchor)
cmd('gui','reset');assert(positionFile=='24\t150\t18\n');onScreen()
-- Reload GUI using the real factory and the mock preference file.
cmd('gui','size','24');assert(positionFile:match('\t24\n$'))
emit('unload')
local guiFactory=assert(loadfile('modules/gui.lua'))()
local reopened=guiFactory({version='test',state=function()return {} end,marks=function()return {} end},function()return now end,'./data/gui-position.tsv')
assert(find('[PN]').fontSize==24)
reopened.destroy()
for _,w in ipairs(all) do assert(w.destroyed and not w.shown) end
assert(next(rects)==nil,'Primitive leak')
io.open=open
if generated then os.remove(actual) end
print('GUI tabs, mark editing, route/visit, exact route-exit trace, font scaling, responsive scrolling, persistence, keyboard focus, drag and unload OK')
