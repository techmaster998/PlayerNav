local texts,rects={},{}
local now,loads=0,0
local screenW,screenH=1440,1200
package.loaded.texts={new=function(_,settings)
    local t={}
    function t:show()self.shown=true end
    function t:hide()self.shown=false end
    function t:text(s)self.label=s end
    function t:pos(x,y)self.x=x;self.y=y end
    function t:size()end
    function t:pad()end
    function t:color()end
    function t:bg_color()end
    function t:destroy()self.shown=false end
    texts[#texts+1]=t;return t
end}
windower={addon_path='./',get_windower_settings=function()return{ui_x_res=screenW,ui_y_res=screenH}end,
    prim={
        create=function(id)assert(not rects[id]);rects[id]={} end,
        delete=function(id)assert(rects[id]);rects[id]=nil end,
        set_visibility=function(id,v)rects[id].shown=v end,
        set_position=function(id,x,y)rects[id].x=x;rects[id].y=y end,
        set_size=function(id,w,h)rects[id].w=w;rects[id].h=h end,
        set_color=function()end,
        set_texture=function(id,path)loads=loads+1;rects[id].texture=path end,
    }}
local view={id=1,mapRevision=1,destination={name='Church',zone=3},active=true,elapsed=12,eta=60,totalEta=72,travelled=40,remaining=150,
    progress=.21,speed=4.5,stationary=3,legElapsed=12,detours=1,recoveries=2,catchups=3,crossings=8,
    rough=true,complete=0,index=1,player={x=0,y=0},
    legs={{zone=1,eta=20,remaining=60,source='mesh'},{zone=2,eta=30,remaining=80,source='direct'},
          {zone=3,eta=10,remaining=10,source='direct'}}}
local atlas={id=1,revision=1,mode='atlas',width=512,height=196,path='cache/route.bmp',generation=1,
    boxes={[1]={x=10,y=30,w=220,h=130,minX=-10,maxX=30,minY=-10,maxY=10}}}
local companion
local busy=true
local enabled=false
local floor=0
local realX=100
local path=os.tmpname()
local preload='balanced'
local factory=assert(loadfile('modules/gui.lua'))()
local api={
    version='test',state=function()return {zone=1,busy=busy,logging=true,status=busy and 'Walking' or nil}end,
    marks=function()return{}end,zoneName=function(z)return({'Port','Forest','Church city'})[z]end,
    journey=function()return view end,journeyMap=function(mode)return companion and companion.mode==mode and companion or atlas end,ffxidbEnabled=function()return enabled end,
    ffxidbPosition=function(z,p)return{zone=z,map=floor,x=realX,y=128}end,
    preload=function()return preload end,
    command=function(cmd,arg)if cmd=='stop' then busy=false;view.active=false elseif cmd=='ffxidb' then enabled=arg=='on' elseif cmd=='preload' then preload=arg elseif cmd=='begin' then busy=true;view.active=true;view.previewReady=false elseif cmd=='cancel' then view.previewReady=false end end,
}
local gui=factory(api,function()return now end,path)
local function find(s)
    for _,t in ipairs(texts)do if t.shown and t.label:find(s,1,true) then return t end end
end
local function check(s)return assert(find(s),'Missing '..s)end
local function click(s)
    local t=check(s)
    assert(gui.mouse(1,t.x+3,t.y+4,0,false));assert(gui.mouse(2,t.x+3,t.y+4,0,false))
end
local function tick()now=now+1;gui.tick()end
gui.open();click('Journey');check('Destination: Church');check('ETA remaining');check('Estimated trip duration')
assert(check('> Port').y<check('Forest').y and check('Forest').y<check('  Church city').y)
check('ETA uses predicted')
click('Show route map')
local image=assert(rects.PlayerNav_gui_route_map);local marker=assert(rects.PlayerNav_gui_route_marker)
assert(image.shown and marker.shown and loads==1 and image.w>400 and gui.mapRequest()=='atlas')
local prior=marker.x;view.player.x=12;tick();assert(marker.x>prior and loads==1)
atlas.generation=2;tick();assert(loads==2)
companion={id=1,revision=1,mode='local',width=512,height=196,path='cache/local.bmp',generation=3,slot=2,boxes=atlas.boxes}
gui.mapReady('local')
assert(loads==3 and image.shown and not rects.PlayerNav_gui_route_map_2.shown)
click('Current zone');assert(gui.mapRequest()=='local' and not image.shown and loads==3)
atlas=companion;companion=nil;tick()
local localImage=assert(rects.PlayerNav_gui_route_map_2)
assert(localImage.shown and not image.shown and loads==3)
click('Entire journey');assert(gui.mapRequest()=='atlas' and not localImage.shown)
atlas.mode='atlas';atlas.path='cache/route.bmp';atlas.generation=2;atlas.slot=1;tick()
marker=assert(rects.PlayerNav_gui_route_marker)
assert(image.shown and not localImage.shown and loads==3,'Previously uploaded atlas texture must be retained')
click('Current zone');atlas.mode='local';atlas.path='cache/local.bmp';atlas.slot=2;atlas.generation=3;tick();assert(localImage.shown and loads==3)
click('Entire journey');atlas.mode='atlas';atlas.path='cache/route.bmp';atlas.slot=1;atlas.generation=2;tick();assert(image.shown and loads==3)
click('Marks');assert(not image.shown and not marker.shown and not gui.mapRequest())
click('Journey');assert(image.shown and loads==3)
click('Hide route map');assert(not image.shown)
click('Show route map');assert(image.shown)
click('Settings');check('Game map images: Off');click('Enable game maps');check('Game map images: On')
click('Journey');assert(gui.mapRequest()=='game-atlas')
atlas.mode='game-atlas';atlas.gameCount=1;atlas.generation=5
atlas.boxes[1]={game=true,mapId=0,x=20,y=20,w=100,h=100}
tick();check('Game maps: 1/3');assert(image.shown and marker.shown)
local before=marker.x;realX=180;tick();assert(marker.x>before)
floor=1;tick();assert(not marker.shown,'Do not mark a different floor')
floor=0;realX=128
click('Current zone')
assert(gui.mapRequest()=='ffxidb:0')
atlas.mode='ffxidb:0';atlas.generation=6;atlas.width=256;atlas.height=256
atlas.asset='W:/Windower/addons/PlayerNav/data/map-images/1_0.png';atlas.assetSource='game';atlas.mapId=0;atlas.pixelSize=512;tick();check('Imported game map')
local asset=assert(rects.PlayerNav_gui_ffxidb_asset)
assert(asset.shown and image.shown and marker.shown and asset.w==image.w and asset.h==image.h)
local prior=marker.x
realX=260;tick();assert(marker.x>prior)
-- Wheel over a visible current-zone image changes render mode even
-- when there are no scrollable statistics. Zoomed marker uses crop.
local original=atlas
assert(gui.mouse(10,image.x+image.w/2,image.y+image.h/2,120,false))
assert(gui.mapRequest()=='game-local@2')
atlas={id=1,revision=1,mode='game-local@2',width=208,height=248,path='cache/zoom.bmp',generation=21,slot=3,
    boxes={[1]={game=true,mapId=0,x=8,y=24,w=192,h=192,crop={x=.25,y=0,w=.5,h=.5}}},gameCount=1}
tick()
local zoomImage=assert(rects.PlayerNav_gui_route_map_3)
marker=assert(rects.PlayerNav_gui_route_marker)
assert(zoomImage.shown and marker.shown)
realX=500;tick();assert(not marker.shown,'Marker outside cropped viewport was drawn')
realX=260;tick();assert(marker.shown)
assert(gui.mouse(10,zoomImage.x+zoomImage.w/2,zoomImage.y+zoomImage.h/2,-120,false))
assert(gui.mapRequest()=='ffxidb:0')
atlas=original;tick();marker=assert(rects.PlayerNav_gui_route_marker)
assert(image.shown and not zoomImage.shown)
floor=1;tick();assert(gui.mapRequest()=='ffxidb:1' and not image.shown and not asset.shown)
atlas.asset=nil;atlas.mode='ffxidb:1';atlas.fallback='No compatible FFXIDB map image.';atlas.width=512;atlas.height=278;atlas.generation=7;tick()
assert(image.shown and not asset.shown);check('No compatible FFXIDB')
click('Settings');click('Disable game maps');check('Game map images: Off')
click('Journey');assert(gui.mapRequest()=='local')
atlas.mode='local';atlas.fallback=nil;atlas.generation=8;tick();image=assert(rects.PlayerNav_gui_route_map);marker=assert(rects.PlayerNav_gui_route_marker);asset=assert(rects.PlayerNav_gui_ffxidb_asset);assert(image.shown and not asset.shown)
local detailedWidth=rects.PlayerNav_gui_cell_1.w
local textureLoads=loads
click('Compact view')
check('ETA: ~1m 00s | 21% complete')
assert(find('Detailed view') and not find('Planned route') and not find('Speed ') and not find('Sampled idle'))
assert(image.shown and loads==textureLoads,'Compact layout must preserve texture')
assert(rects.PlayerNav_gui_cell_1.w>detailedWidth,'Compact layout should be wider')
click('Settings');click('Low impact');check('Background preload: Low impact');assert(preload=='low')
click('Journey');check('Detailed view');assert(image.shown and loads==textureLoads)
-- Seven areas used to be squeezed into nine text rows, leaving giant
-- blank gutters. Assert a landscape atlas uses the full panel width.
atlas.mode='atlas';atlas.width=840;atlas.height=504;atlas.generation=9
click('Entire journey')
screenW,screenH=1440,900;tick()
local backdrop=assert(rects.PlayerNav_gui_atlas_backdrop)
assert(image.shown and image.w>=backdrop.w-6,'Compact atlas must reach both panel edges when it fits')
assert(image.h>300 and not find('Down v') and not find('^ Up'))
screenW,screenH=640,480;tick()
assert(image.shown and not find('Down v') and not find('^ Up'),'Compact journey must fit the viewport')
assert(image.y+image.h<=screenH and image.x+image.w<=screenW)

-- Changing tabs and minimizing must hide map even when scrolled.
click('Minimize');assert(not image.shown and not marker.shown)
gui.open();click('Stop navigation');assert(not busy)
check('Stopped | 21% complete')
busy=false;view.active=false;view.preview=true;view.previewReady=true;tick()
check('Cancel preview');check('Begin journey');click('Begin journey');assert(busy and view.active)
gui.destroy();assert(next(rects)==nil)
gui=factory(api,function()return now end,path);gui.open();click('Journey')
check('Detailed view');check('ETA:');assert(not find('Down v'))
click('Detailed view');check('Compact view')
gui.destroy();assert(next(rects)==nil);os.remove(path);os.remove(path..'.compact')
print('Journey GUI: ordered areas, ETAs, stable texture and moving marker, tabs, viewport, stop and cleanup OK')
