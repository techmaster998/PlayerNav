-- Consolidated tab, docked search and narrow viewport regression.
local texts,rects={},{}
local now,sw,sh=0,1600,1000
package.loaded.texts={new=function()
    local t={}
    for _,k in ipairs({'size','color','bg_color'}) do t[k]=function()end end
    function t:text(v)self.label=v end
    function t:pos(x,y)self.x=x;self.y=y end
    function t:show()self.shown=true end
    function t:hide()self.shown=false end
    function t:destroy()self.shown=false end
    texts[#texts+1]=t;return t
end}
windower={get_windower_settings=function()return{ui_x_res=sw,ui_y_res=sh}end,
    prim={create=function(id)rects[id]={}end,delete=function(id)rects[id]=nil end,
    set_visibility=function(id,v)rects[id].shown=v end,
    set_position=function(id,x,y)rects[id].x=x;rects[id].y=y end,
    set_size=function(id,w,h)rects[id].w=w;rects[id].h=h end,
    set_color=function()end,set_texture=function()end}}
local cfg={mode='balanced',gil=5000,tabs=50,auto=0,openmenu=0,menunav=0,nativepay=0}
local t={settings=cfg,filter='Jugner',list={},unlocks={}}
local results={{id='zone:104',query='zone:104',kind='zone',zone=104,name='Jugner Forest'},
    {id='sg:16',query='sg:16',kind='sg',zone=104,name='Jugner Forest - Survival Guide',unlock='U'},\n    {id='npc:10:100',query='npc:10:100',kind='npc',zone=231,name='Curilla'}}
local graph={nodes={origin={zone=231},goal={zone=104}}}
local route={time=90,gil=100,tabs=0,mode='balanced',edges={{from='origin',to='goal',kind='hp',gil=100,tabs=0}}}
local atlasView={id=-1,mapRevision=1,index=1,legs={{zone=231},{zone=104}}}
local atlas={id=-1,revision=1,mode='atlas',width=512,height=220,path='test-atlas.bmp',slot=21,boxes={}}
local cmd,category,choice
local api={version='test',state=function()return{zone=231,busy=false}end,marks=function()return{}end,
    zoneName=function(z)return z==231 and 'Northern San' or 'Jugner Forest'end,
    transport={view=function()return t end,search=function(q,k)
        category=k;assert(q==t.filter)
        local found={};for _,r in ipairs(results) do if k=='all' or k==r.kind then found[#found+1]=r end end
        return found
    end,select=function(mode)choice=mode end,atlas=function()return t.preview and atlasView end},
    transportSearch=function()cmd={'search'}end,transportMap=function()return atlas end,
    command=function(...)
        cmd={...}
        if cmd[2]=='openmenu' then cfg.openmenu=cmd[3]=='on' and 1 or 0
        elseif cmd[2]=='menunav' or cmd[2]=='nativepay' then cfg[cmd[2]]=cmd[3]=='on' and 1 or 0
        elseif cmd[2]=='preview' then t.preview={mode='balanced',dest={zone=104,name='Jugner Forest'},graph=graph,results={fastest=route,balanced=route,cheapest=route}}
        elseif cmd[2]=='cancel' then t.preview=nil end
    end}
local path=os.tmpname()
local gui=assert(loadfile('modules/gui.lua'))()(api,function()return now end,path)
local function find(s)
    for _,x in ipairs(texts) do if x.shown and x.label and x.label:find(s,1,true) then return x end end
end
local function click(s)
    local x=assert(find(s),'Missing '..s)
    assert(gui.mouse(1,x.x+2,x.y+3,0,false));assert(gui.mouse(2,x.x+2,x.y+3,0,false))
end
local function tick()now=now+1;gui.tick()end
local function inside()
    for _,r in pairs(rects) do if r.shown then assert(r.x>=0 and r.y>=0 and r.x+r.w<=sw and r.y+r.h<=sh) end end
end
gui.open();click('Navigation')
for _,w in ipairs(texts) do
    if w.shown then assert(w.label~='Travel' and w.label~='Journey') end
end
assert(find('Find destination >'))
click('Auto open: OFF');assert(cfg.openmenu==1)
click('Trip options');click('Auto menus: OFF');assert(cfg.menunav==1)
click('Auto pay: OFF');assert(cfg.nativepay==1)
click('Auto menus: ON');click('Auto pay: ON');assert(cfg.menunav==0 and cfg.nativepay==0)
click('Hide options')
click('Find destination >')
local title=assert(find('Find destination'))
local result=assert(find('Zone | Jugner Forest'))
assert(result.x>assert(find('PlayerNav')).x,'Search is docked beside primary panel')
inside()
click('SG');assert(category=='sg' and not find('Zone | Jugner Forest'))
click('SG U | Jugner Forest');assert(cmd[2]=='preview' and cmd[3]=='sg:16')
assert(find('Begin journey') and find('Auto opens menus | Manual payment') and gui.transportMapRequest()=='atlas')
assert(rects.PlayerNav_gui_route_map_21.shown)
click('fastest');assert(choice=='fastest')
click('Begin journey');assert(cmd[2]=='begin' and cmd[3]=='fastest')
click('Cancel');assert(not t.preview)
click('Find destination >');click('NPCs');assert(category=='npc' and find('NPC | Curilla'))
click('NPC | Curilla');assert(cmd[2]=='preview' and cmd[3]=='npc:10:100')
click('Cancel');assert(not t.preview)
click('Find destination >');sw,sh=540,480;tick();inside()
assert(find('Find destination') and find('Close'))
click('Close');assert(find('Find destination >'));inside()
gui.destroy();assert(next(rects)==nil);os.remove(path);os.remove(path..'.compact')
print('Navigation GUI: merged tabs, native menu opt-in, docked search, filters, preview selection, overview texture and narrow viewport passed')
