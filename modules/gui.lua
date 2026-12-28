-- PlayerNav overlay: fixed pixel rectangles, a pooled text renderer and independent input state.
return function(api,clock,path)
    local texts=require('texts')
    local widgets,groups={},{}
    local prim=windower.prim
    local rectangles=prim and prim.create and prim.set_size and prim.set_color and prim.set_position and prim.set_visibility and prim.delete
    local anchorX,anchorY=24,150
    local x,y=anchorX,anchorY
    local expanded,hidden=false,false
    local tab,page,selected='Marks',1,nil
    local press,nextTick,signature=nil,0,nil
    local modal,notice=nil,nil
    local friendsOpen,friendPage,friendSelected=false,1,nil
    local transportPage,transportChoice,transportFilter=1,nil,nil
    local searchOpen,searchKind,transportPlan,tripOptions,searchWalk=false,'all',nil,false,false
    local sideGroups,sideDock,sideWidth,mainWidth={},false,0,80
    local sideCols=40
    local mapOpen,mapMode,mapFocus=false,'atlas',false
    local compact=false
    local compactPath=path..'.compact'
    do
        local f=io.open(compactPath,'r')
        if f then compact=f:read('*l')=='compact';f:close() end
    end
    local function changeCompact(value)
        compact=value
        if compact then mapOpen=true;mapFocus=true end
        local f=io.open(compactPath,'w')
        if f then
            local ok=f:write(compact and 'compact\n' or 'detailed\n')
            return f:close() and ok
        end
    end
    local historyOpen,historyPage,confirmClear=false,1,false
    local mountOpen,mountPage=true,1
    local mapData,mapBounds,mapRows,mapTexture,mapMarker,mapBackdrop,mapShadow,mapAsset
    local texturePool,activeTexture={},nil
    local mapRequestMode,assetVisible,assetFailed,lastMapLayout=nil,false,false,nil
    local mapCompanionMode
    local transportMapMode,transportOverview=nil,true
    local drawMap
    local textureAvailable=rectangles and prim.set_texture
    local mapVisible=false
    local markerVisible=false
    local width,height=80,22
    local pad,rowHeight,gridWidth,rowsAvailable=4,32,550,20
    local cols,perPage=46,6
    local defaultSize,minSize,maxSize=18,10,32
    local requestedSize,fontSize=defaultSize,defaultSize
    local scrollOffset,scrollLast,scrollCount=1,0,0
    local colors={
        title={128,212,255,17,28,43}, normal={224,233,243,22,34,48},
        muted={156,174,190,22,34,48}, action={150,219,255,27,48,67},
        selected={190,234,255,41,78,103}, good={124,245,191,29,53,61},
        stop={255,181,150,65,40,43},
    }
    local file=io.open(path,'r')
    if file then
        local line=file:read('*l') or ''
        file:close()
        local px,py,ps=line:match('^(%-?%d+)\t(%-?%d+)\t(%d+)$')
        if not px then px,py=line:match('^(%-?%d+)\t(%-?%d+)$') end
        px,py,ps=tonumber(px),tonumber(py),tonumber(ps)
        if px and py and math.abs(px)<10000 and math.abs(py)<10000 then anchorX,anchorY=px,py;x,y=px,py end
        if ps and ps>=minSize and ps<=maxSize then requestedSize=ps;fontSize=ps end
    end
    local function savePosition()
        local f=io.open(path,'w')
        if f then f:write(('%d\t%d\t%d\n'):format(math.floor(anchorX),math.floor(anchorY),requestedSize));f:close() end
    end
    local function changeSize(n)
        requestedSize=math.max(minSize,math.min(maxSize,n))
        scrollOffset=1
        savePosition()
    end
    local function clean(s) return tostring(s or ''):gsub('[%c]',' ') end
    local function fit(s,n)
        s=clean(s)
        if #s>n then s=s:sub(1,n-3)..'...' end
        return s..string.rep(' ',n-#s)
    end
    local lastSW,lastSH=1024,768
    local function screen()
        local s=windower.get_windower_settings and windower.get_windower_settings() or {}
        local sw,sh=tonumber(s.ui_x_res),tonumber(s.ui_y_res)
        -- During reloads or zoning the client can briefly report no usable
        -- UI resolution. Keep the last viewport instead of jumping to 0,0.
        if sw and sh and sw>=320 and sh>=240 then lastSW,lastSH=sw,sh end
        return lastSW,lastSH
    end
    local function metrics(sw,sh)
        -- A single grid controls text placement, rectangle bounds and mouse
        -- hit testing. Never read text extents (which can be stale just after
        -- changing the font, particularly before the next rendered frame).
        local wide=compact and expanded and tab=='Navigation' and not modal
        cols=wide and 60 or 46
        local n=requestedSize
        local wantSide=searchOpen and tab=='Navigation' and expanded and not modal
        sideDock=wantSide and sw>=(cols+sideCols)*10*.73+28 and sh>=340
        while true do
            pad=math.max(3,math.floor(n/5))
            gridWidth=math.ceil(cols*n*.73)+pad*2+8
            rowHeight=math.ceil(n*1.4)+pad*2
            sideWidth=sideDock and math.ceil(sideCols*n*.73)+pad*2+8 or 0
            if n<=8 or (gridWidth+sideWidth+(sideDock and 4 or 0)<=sw-8 and rowHeight*(sideDock and 10 or wide and 7 or 4)<=sh-8) then break end
            n=n-1
        end
        fontSize=n
        rowsAvailable=math.max(1,math.floor((sh-8)/rowHeight))
    end
    local function place(r)
        local rx,ry=x+r.dx,y+r.dy
        if r.x==rx and r.y==ry and r.textPad==pad then return end
        r.x,r.y,r.textPad=rx,ry,pad
        if r.prim then prim.set_position(r.prim,rx,ry) end
        r.t:pos(rx+pad,ry+pad)
    end
    local function position(dragX,dragY)
        local sw,sh=screen()
        x=math.max(4,math.min(dragX or anchorX,sw-width-4))
        y=math.max(4,math.min(dragY or anchorY,sh-height-4))
        -- Only a real drag updates the saved anchor; temporary clamps while
        -- opening, zooming or switching tabs do not corrupt the preference.
        if dragX then anchorX,anchorY=x,y end
        for _,r in ipairs(widgets) do if r.active then place(r) end end
        if drawMap then drawMap() end
    end
    local function allocate(i)
        if widgets[i] then return widgets[i] end
        local r={}
        widgets[i]=r
        if rectangles then
            r.prim='PlayerNav_gui_cell_'..i
            prim.create(r.prim)
            prim.set_visibility(r.prim,false)
        end
        r.t=texts.new(' ',{pos={x=0,y=0},text={font='Consolas',size=fontSize,red=224,green=233,blue=243},
            bg={visible=not rectangles,alpha=245,red=22,green=34,blue=48},flags={draggable=false},
            padding=0})
        r.t:hide()
        r.fontSize=fontSize
        return r
    end
    local function item(label,n,style,id,action)
        -- Retain internal spacing (mark columns), discard padding after the
        -- final glyph. Cell width belongs to the layout, not to the label.
        return {label=fit(label,n):gsub(' +$',''),units=n,style=style,id=id,action=action}
    end
    local function line(label,style,id,action)
        groups[#groups+1]={item(label,expanded and cols or #clean(label),style or 'normal',id,action)}
    end
    local function cells(...)
        groups[#groups+1]={...}
    end
    local function hideWidget(r)
        if r.active then
            r.active=false
            if r.prim then prim.set_visibility(r.prim,false) end
            r.t:hide()
        end
    end
    local function hit(r,mx,my)
        return r and r.active and mx>=r.x and mx<r.x+r.w and my>=r.y and my<r.y+r.h
    end
    local function map_visibility(show,marker,asset)
        if mapTexture and show~=mapVisible then
            prim.set_visibility(mapBackdrop.id,show)
            prim.set_visibility(mapTexture.id,show);mapVisible=show
        end
        local showAsset=show and not not asset
        if mapAsset and showAsset~=assetVisible then prim.set_visibility(mapAsset.id,showAsset);assetVisible=showAsset end
        if mapMarker and marker~=markerVisible then
            prim.set_visibility(mapShadow.id,marker)
            prim.set_visibility(mapMarker.id,marker);markerVisible=marker
        end
    end
    local function resetMapTextures()
        for _,pair in pairs(texturePool) do pcall(prim.delete,pair.texture.id);pcall(prim.delete,pair.asset.id) end
        texturePool={};activeTexture=nil
        for _,p in pairs({mapMarker,mapBackdrop,mapShadow}) do pcall(prim.delete,p.id) end
        mapTexture,mapMarker,mapBackdrop,mapShadow,mapAsset=nil,nil,nil,nil,nil
        mapVisible,markerVisible,assetVisible=false,false,false
    end
    local function createMapPrimitive(id,a,r,g,b)
        prim.create(id);prim.set_visibility(id,false);prim.set_color(id,a,r,g,b)
        return {id=id}
    end
    -- Keep both view textures resident. Pre-bind a finished companion while
    -- hidden so a click switches visibility rather than reading the file.
    local function prepareMap(map)
        local key=map.slot or 1
        if not mapBackdrop then
            mapBackdrop=createMapPrimitive('PlayerNav_gui_atlas_backdrop',255,15,24,36)
        end
        local pair=texturePool[key]
        if not pair then
            local suffix=key==1 and '' or '_'..key
            pair={asset=createMapPrimitive('PlayerNav_gui_ffxidb_asset'..suffix,255,255,255,255),
                  texture=createMapPrimitive('PlayerNav_gui_route_map'..suffix,255,255,255,255)}
            if prim.set_fit_to_texture then prim.set_fit_to_texture(pair.asset.id,false);prim.set_fit_to_texture(pair.texture.id,false) end
            texturePool[key]=pair
            -- Recreate marker above the newest primitives.
            for _,p in pairs({mapShadow,mapMarker}) do pcall(prim.delete,p.id) end
            mapShadow=createMapPrimitive('PlayerNav_gui_route_shadow',255,12,21,31)
            mapMarker=createMapPrimitive('PlayerNav_gui_route_marker',255,255,255,255)
            markerVisible=false
        end
        local asset,texture=pair.asset,pair.texture
        local function loadTexture(primitive,path,kind)
            local started=clock()
            local ok,value=pcall(prim.set_texture,primitive.id,path)
            if api.mapTiming then
                api.mapTiming(('mode=%s kind=%s seconds=%.3f success=%s'):format(
                    map.mode,kind,clock()-started,tostring(ok and value~=false)))
            end
            return ok,value
        end
        if map.asset and asset.path~=map.asset then
            local ok,value=loadTexture(asset,map.asset,'base')
            if not ok or value==false then return nil,'asset' end
            asset.path=map.asset
        end
        if texture.path~=map.path or texture.generation~=map.generation then
            local ok,value=loadTexture(texture,map.path,'route')
            if not ok or value==false then return nil,map.asset and 'asset' or 'texture' end
            texture.path=map.path;texture.generation=map.generation
        end
        return pair
    end
    -- A full-width atlas texture with one outlined live marker.
    drawMap=function()
        if not textureAvailable or not mapOpen or not mapData or not mapBounds then
            map_visibility(false,false);return
        end
        local map,view=mapData.atlas,mapData.view
        if not map or not map.path then map_visibility(false,false);return end
        local key=map.slot or 1
        if activeTexture~=key then map_visibility(false,false) end
        local pair,why=prepareMap(map)
        if not pair then
            if why=='asset' then assetFailed=true;mapRequestMode='local' else textureAvailable=false end
            map_visibility(false,false);return
        end
        mapTexture,mapAsset=pair.texture,pair.asset
        activeTexture=key
        local function placePrimitive(p,px,py,w,h)
            if p.x~=px or p.y~=py then prim.set_position(p.id,px,py);p.x,p.y=px,py end
            if p.w~=w or p.h~=h then prim.set_size(p.id,w,h);p.w,p.h=w,h end
        end
        local ratio=math.min((mainWidth-4)/map.width,(mapBounds.h-2)/map.height)
        local mw,mh=math.max(4,math.floor(map.width*ratio)),math.max(4,math.floor(map.height*ratio))
        local mx=x+math.floor((mainWidth-mw)/2)
        local my=y+mapBounds.dy+math.floor((mapBounds.h-mh)/2)
        placePrimitive(mapBackdrop,x,y+mapBounds.dy,mainWidth,mapBounds.h)
        placePrimitive(mapTexture,mx,my,mw,mh)
        if map.asset then placePrimitive(mapAsset,mx,my,mw,mh) end
        local p=view.player
        local box=map.boxes and map.boxes[view.index]
        local marker=false
        local u,v,bx,by,bw,bh
        if map.asset and mapData.realPoint and mapData.realPoint.map==map.mapId then
            u,v=mapData.realPoint.x/map.pixelSize,mapData.realPoint.y/map.pixelSize
            bx,by,bw,bh=0,0,map.width,map.height
        elseif box and box.game then
            if mapData.realPoint and mapData.realPoint.map==box.mapId then
                u,v=mapData.realPoint.x/512,mapData.realPoint.y/512
                bx,by,bw,bh=box.x,box.y,box.w,box.h
            end
        elseif not map.asset and p and box and view.legs[view.index] and view.legs[view.index].source=='mesh' then
            u=(p.x-box.minX)/(box.maxX-box.minX)
            v=(box.maxY-p.y)/(box.maxY-box.minY)
            bx,by,bw,bh=box.x,box.y,box.w,box.h
        end
        if u and v and map.revision==view.mapRevision and u>=0 and u<=1 and v>=0 and v<=1 then
            local d=math.max(4,math.min(8,math.floor(mw/65)))
            local px=mx+math.floor((bx+u*bw)*mw/map.width-d/2)
            local py=my+math.floor((by+v*bh)*mh/map.height-d/2)
            placePrimitive(mapShadow,px-1,py-1,d+2,d+2)
            placePrimitive(mapMarker,px,py,d,d)
            marker=true
        end
        map_visibility(true,marker,map.asset)
    end
    local function redraw()
        -- Compute the entire visible layout first, then update pooled objects
        -- in place. No show/hide/measure cycle every time a status changes.
        local fixed=expanded and (modal and 1 or tab=='Navigation' and rowsAvailable>=5 and 3 or 2) or 1
        local visible={}
        if #groups>fixed and #groups>rowsAvailable then
            for i=1,fixed do visible[#visible+1]=groups[i] end
            scrollCount=#groups-fixed
            local capacity=math.max(1,rowsAvailable-fixed-1)
            local maxOffset=math.max(1,scrollCount-capacity+1)
            scrollOffset=math.max(1,math.min(scrollOffset,maxOffset))
            scrollLast=math.min(scrollCount,scrollOffset+capacity-1)
            for i=scrollOffset,scrollLast do visible[#visible+1]=groups[fixed+i] end
            local function footerItem(label,n,id,action,enabled)
                return item(label,n,enabled and 'action' or 'muted',enabled and id or nil,enabled and action or nil)
            end
            local stride=math.max(1,capacity-1)
            visible[#visible+1]={
                footerItem(' ^ Up ',12,'scroll-up',function()scrollOffset=math.max(1,scrollOffset-stride)end,scrollOffset>1),
                item((' %d-%d / %d '):format(scrollOffset,scrollLast,scrollCount),18,'muted'),
                footerItem(' Down v ',12,'scroll-down',function()scrollOffset=math.min(maxOffset,scrollOffset+stride)end,scrollLast<scrollCount)
            }
        else
            visible=groups;scrollOffset=1;scrollLast=0;scrollCount=0
        end
        mapBounds=nil
        if #visible==0 then
            for _,r in ipairs(widgets) do hideWidget(r) end
            drawMap()
            return
        end
        local firstMap,countMap
        countMap=0
        for row,group in ipairs(visible) do
            if group[1].maprow then firstMap=firstMap or row;countMap=countMap+1 end
        end
        if mapRows and countMap==mapRows and firstMap then
            mapBounds={dy=(firstMap-1)*rowHeight,h=mapRows*rowHeight}
        end
        mainWidth=expanded and gridWidth or math.ceil(visible[1][1].units*fontSize*.73)+pad*2+8
        local dock=sideDock and #sideGroups>0
        width=mainWidth+(dock and sideWidth+4 or 0)
        height=math.max(#visible,dock and #sideGroups or 0)*rowHeight
        local layout={}
        for row,group in ipairs(visible) do layout[#layout+1]={row=row,group=group,w=mainWidth,x=0} end
        if dock then
            for row,group in ipairs(sideGroups) do layout[#layout+1]={row=row,group=group,w=sideWidth,x=mainWidth+4} end
        end
        local used=0
        for _,entry in ipairs(layout) do
            local row,group=entry.row,entry.group
            local total=0
            for _,spec in ipairs(group) do total=total+spec.units end
            local units,dx=0,0
            for i,spec in ipairs(group) do
                used=used+1
                local r=allocate(used)
                units=units+spec.units
                local right=math.floor(entry.w*units/total)
                local w=right-dx
                local h=rowHeight
                local dy=(row-1)*rowHeight
                -- A pressed control cannot become a different control during
                -- asynchronous status updates or a viewport change.
                if press and press.row==r and
                    (r.id~=spec.id or r.dx~=dx+entry.x or r.dy~=dy or r.w~=w or r.h~=h) then press.invalid=true end
                r.id,r.action,r.dx,r.dy=spec.id,spec.action,dx+entry.x,dy
                -- Reserve transparent space for the map texture. It may
                -- overlap row cells that were allocated on an earlier tab.
                local blank=spec.maprow and mapBounds~=nil
                if r.prim and r.active and r.mapBlank~=blank then
                    prim.set_visibility(r.prim,not blank)
                end
                r.mapBlank=blank
                if r.w~=w or r.h~=h then
                    if r.prim then prim.set_size(r.prim,w-(i<#group and 1 or 0),h-1) end
                    r.w,r.h=w,h
                end
                if r.fontSize~=fontSize then r.t:size(fontSize);r.fontSize=fontSize end
                if r.label~=spec.label then r.t:text(spec.label);r.label=spec.label end
                if r.style~=spec.style then
                    local c=colors[spec.style]
                    r.t:color(c[1],c[2],c[3])
                    if r.prim then prim.set_color(r.prim,245,c[4],c[5],c[6])
                    else r.t:bg_color(c[4],c[5],c[6]) end
                    r.style=spec.style
                end
                dx=right
                r.showPending=not r.active
                r.active=true
            end
        end
        for i=used+1,#widgets do
            local r=widgets[i]
            if press and press.row==r then press.invalid=true end
            hideWidget(r)
        end
        position()
        for i=1,used do
            local r=widgets[i]
            if r.showPending then
                if r.prim then prim.set_visibility(r.prim,not r.mapBlank) end
                r.t:show()
                r.showPending=false
            end
        end
    end
    local function run(cmd,arg)
        -- Invoke the existing command handler directly. Mark names never
        -- become a shell command or a new Windower command string.
        return function() api.command(cmd,arg) end
    end
    local function preview(arg)
        return function()
            api.command('route',arg)
            tab='Navigation';mapOpen=true;mapMode='atlas';mapFocus=true;scrollOffset=1;historyOpen=false
        end
    end
    local function button(label,n,id,action,enabled,style)
        return item(label,n,enabled and (style or 'action') or 'muted',enabled and id or nil,enabled and action or nil)
    end
    local function inputAvailable()
        if windower.has_focus and not windower.has_focus() then return nil,'Focus FFXI before editing.' end
        if api.chatOpen and api.chatOpen()==true then
            return nil,'Close the game chat box before editing.'
        end
        return true
    end
    local function sameMark(a,b)
        return a and b and a.name==b.name and a.zone==b.zone and
            a.x==b.x and a.y==b.y and a.z==b.z and a.mapid==b.mapid
    end
    local function startEdit(kind,mark)
        local state=api.state()
        if state.busy then notice='Stop navigation before editing marks.';return end
        if not state.zone or state.zone==0 then notice='Wait for a valid zone.';return end
        local ok,why=inputAvailable()
        if not ok then notice=why;return end
        notice=nil;scrollOffset=1
        modal={kind=kind,mark=mark,zone=state.zone}
        if kind=='create' then
            modal.position=api.captureMark and api.captureMark()
            if not modal.position then modal=nil;notice='Wait for a valid position.';return end
        end
        if kind~='delete' then api.nativeName() end
    end
    local function cancelEdit()
        modal=nil;notice=nil;scrollOffset=1
    end
    local function commitEdit(name)
        if not modal then return end
        local state=api.state()
        if state.busy or state.zone~=modal.zone then cancelEdit();notice='Edit cancelled because state changed.';return end
        local ok,why
        if windower.has_focus and not windower.has_focus() then
            cancelEdit();notice='Focus FFXI before editing.';return
        end
        if modal.mark and not sameMark(modal.mark,api.getMark(modal.mark.name)) then
            cancelEdit();notice='The mark changed. Select it again.';return
        end
        if modal.kind~='delete' then
            name=type(name)=='string' and name:match('^%s*(.-)%s*$') or ''
            if name=='' then modal.error='Enter a name in game chat.';return end
        end
        if modal.kind=='create' then ok,why=api.edit('create',name,modal.position)
        elseif modal.kind=='rename' then ok,why=api.edit('rename',modal.mark.name,name)
        elseif modal.kind=='friend' then ok,why=api.friends.add(name)
        else ok,why=api.edit('delete',modal.mark.name) end
        if not ok then modal.error=why or 'Could not change mark.';return end
        local kind=modal.kind
        cancelEdit()
        if kind=='delete' then selected=nil;notice='Mark deleted.'
        elseif kind=='friend' then friendSelected=name:lower();notice='Friend added.'
        else
            selected=name:lower()
            notice=kind=='create' and 'Mark saved.' or 'Mark renamed.'
            for i,m in ipairs(api.marks()) do
                if m.name:lower()==selected then page=math.ceil(i/perPage);break end
            end
        end
    end
    local function displayName(name)
        for i=1,#name,cols do line(name:sub(i,i+cols-1)) end
    end
    local function modalView()
        if modal.kind=='delete' then
            line('Delete saved mark?','title')
            displayName(modal.mark.name)
            line(api.zoneName(modal.mark.zone)..' | Zone '..modal.mark.zone,'muted')
            line(('X %.2f   Y %.2f   Z %.2f'):format(modal.mark.x,modal.mark.y,modal.mark.z))
            line('This removes the saved destination.','muted')
            cells(button(' Confirm delete ',22,'confirm-delete',commitEdit,true,'stop'),
                button(' Cancel ',22,'cancel-edit',cancelEdit,true))
        else
            line(modal.kind=='create' and 'New mark at current position' or
                modal.kind=='friend' and 'Add a friend' or 'Rename saved mark','title')
            if modal.kind=='rename' then line('Current name','muted');displayName(modal.mark.name) end
            if modal.kind=='create' then line('Position saved at click.','muted') end
            line('Type the name in FFXI chat and press Enter.')
            line('If the chat box did not open, type:','muted')
            line('//pn editname Your Name','action')
            line(modal.kind=='friend' and 'Use the character name.' or 'Letters, numbers, spaces, - and _','muted')
            cells(button(' Open chat input ',22,'open-name-chat',api.nativeName,true),
                button(' Cancel ',22,'cancel-edit',cancelEdit,true))
        end
        if modal.error then line(modal.error,'stop') end
    end
    local function friendView(state)
        local f=api.friends
        local list=f.list()
        local total=math.max(1,math.ceil(#list/perPage))
        friendPage=math.max(1,math.min(friendPage,total))
        local chosen
        cells(button(' < Marks ',22,'back-marks',function()friendsOpen=false;notice=nil;scrollOffset=1 end,true),
            button(' Add friend ',22,'add-friend',function()startEdit('friend')end,not state.busy,'good'))
        line(('Friends (%d)'):format(#list),'title')
        line('Location sharing: '..(f.enabled() and 'On' or 'Off'),f.enabled() and 'good' or 'muted')
        cells(button(' Enable sharing ',22,'share-on',function()api.command('friends','share','on')end,not f.enabled()),
            button(' Disable sharing ',22,'share-off',function()api.command('friends','share','off')end,f.enabled(),'stop'))
        line('Only listed friends can request your location.','muted')
        if notice then line(notice,'muted') end
        if f.pending() then
            line('Waiting for '..f.pending()..'...','selected')
            line('[ Cancel request ]','action','cancel-friend',function()api.command('friends','cancel')end)
        end
        for _,n in ipairs(list) do if n:lower()==friendSelected then chosen=n;break end end
        for i=(friendPage-1)*perPage+1,math.min(friendPage*perPage,#list) do
            local n=list[i];local key=n:lower()
            line((key==friendSelected and '> ' or '  ')..n,key==friendSelected and 'selected' or 'normal',
                'friend:'..key,function()friendSelected=key end)
        end
        if #list==0 then line('No friends saved. Add a character name.','muted') end
        if total>1 then
            cells(button(' < Previous ',14,'friend-prev',function()friendPage=friendPage-1 end,friendPage>1),
                item((' %d / %d '):format(friendPage,total),13,'muted'),
                button(' Next > ',15,'friend-next',function()friendPage=friendPage+1 end,friendPage<total))
        end
        if chosen then
            line('Selected: '..chosen,'title')
            cells(button(' Request location ',26,'friend-request',run('friend',chosen),not state.busy and not f.pending(),'good'),
                button(' Remove ',18,'friend-remove',function()
                    local ok,why=f.remove(chosen);notice=ok and 'Friend removed.' or why
                    if ok then friendSelected=nil end
                end,not state.busy,'stop'))
        end
        line('A reply saves a mark, not a live follow.','muted')
        line('No reply does not prove offline status.','muted')
    end
    local function markView(state,marks)
        local total=math.max(1,math.ceil(#marks/perPage))
        page=math.max(1,math.min(page,total))
        local chosen
        for _,m in ipairs(marks) do if m.name:lower()==selected then chosen=m;break end end
        if not chosen then selected=nil end
        line(('Saved destinations (%d)'):format(#marks),'title')
        if api.friends then
            cells(button(' New mark ',22,'new-mark',function()startEdit('create')end,not state.busy,'good'),
                button(' Friends > ',22,'friends-view',function()friendsOpen=true;notice=nil;scrollOffset=1 end,true))
        else
            line('[ New mark ]',state.busy and 'muted' or 'good',not state.busy and 'new-mark' or nil,
                not state.busy and function()startEdit('create')end or nil)
        end
        if notice then line(notice,'muted') end
        if #marks==0 then
            line('No saved marks.','muted')
            line('Choose New mark to save your location.','muted')
        else
            for i=(page-1)*perPage+1,math.min(page*perPage,#marks) do
                local m=marks[i];local key=m.name:lower()
                local label=(key==selected and '> ' or '  ')..fit(m.name,24)..' '..fit(api.zoneName(m.zone),17)
                line(label,key==selected and 'selected' or 'normal','mark:'..key,function() selected=key end)
            end
            cells(button(' < Previous ',14,'previous',function()page=page-1 end,page>1),
                item((' %d / %d '):format(page,total),13,'muted'),
                button(' Next > ',15,'next',function()page=page+1 end,page<total))
            if chosen then
                line('Selected: '..chosen.name,'title')
                line(('Zone %d | %s | Map %s'):format(chosen.zone,api.zoneName(chosen.zone),tostring(chosen.mapid or '?')))
                line(('X %.2f   Y %.2f   Z %.2f'):format(chosen.x,chosen.y,chosen.z))
                cells(button(' Preview route ',22,'preview:'..selected,preview(chosen.name),not state.busy),
                    button(' Visit mark ',22,'visit:'..selected,run('visit',chosen.name),not state.busy,'good'))
                if api.transport then
                    line('[ Preview with transportation ]',state.busy and 'muted' or 'action',not state.busy and 'transport-mark' or nil,
                        not state.busy and function() api.command('transport','preview',chosen.name);tab='Navigation';scrollOffset=1 end or nil)
                end
                cells(button(' Rename ',22,'rename:'..selected,function()startEdit('rename',chosen)end,not state.busy),
                    button(' Delete ',22,'delete:'..selected,function()startEdit('delete',chosen)end,not state.busy,'stop'))
                line('[ Copy location code ]',state.busy and 'muted' or 'action',not state.busy and 'export:'..selected or nil,
                    not state.busy and run('export',chosen.name) or nil)
            else
                line('Select a mark to preview or visit.','muted')
            end
        end
        if state.mark then
            line('Session mark: '..api.zoneName(state.mark.zone),'title')
            line(('X %.2f   Y %.2f   Z %.2f'):format(state.mark.x,state.mark.y,state.mark.z))
            cells(button(' Preview return ',22,'session-preview',preview(),not state.busy),
                button(' Return ',22,'session-return',run('return'),not state.busy,'good'))
        end
        if state.busy then line('Navigation active. Stop before changes.','muted') end
    end
    local function duration(sec)
        if not sec then return '?' end
        sec=math.max(0,math.floor(sec+.5))
        if sec>=3600 then return ('%dh %02dm'):format(math.floor(sec/3600),math.floor(sec/60)%60) end
        return ('%dm %02ds'):format(math.floor(sec/60),sec%60)
    end
    local function transportSearchView(state,t)
        local rows={}
        local function row(...) rows[#rows+1]={...} end
        local function text(label,style,id,action) row(item(label,sideCols,style or 'normal',id,action)) end
        row(item('Find destination',30,'title'),button(' Close ',10,'search-close',function()searchOpen=false;scrollOffset=1 end,true))
        local q=t.filter or ''
        if transportFilter~=q then transportFilter=q;transportPage=1 end
        row(button(' Search... ',25,'transport-search',api.transportSearch,not state.busy and api.transportSearch~=nil),
            button(' Clear ',15,'transport-clear',function()api.command('transport','filter','')end,not state.busy))
        row(item(q~='' and ('Query: '..q) or 'All destinations',24,'muted'),button(searchWalk and ' Walking only ' or ' All travel ',16,'search-walk-mode',function()searchWalk=not searchWalk end,true,searchWalk and 'selected' or 'action'))
        local categories={{'all','All'},{'zone','Zones'},{'mark','Marks'},{'hp','HP'},{'sg','SG'},{'npc','NPCs'}}
        local buttons={}
        for _,c in ipairs(categories) do
            local kind=c[1]
            buttons[#buttons+1]=item(c[2],8,searchKind==kind and 'selected' or 'action','search-kind:'..kind,
                function()searchKind=kind;transportPage=1 end)
        end
        rows[#rows+1]=buttons
        for _,group in ipairs({{{'unity','Unity'},{'escha','Escha'},{'waypoint','Waypoints'}},{{'proto','Proto'},{'runic','Runic'},{'abyssea','Abyssea'}}}) do
            local more={}
            for _,c in ipairs(group) do
                local kind=c[1]
                more[#more+1]=item(c[2],11,searchKind==kind and 'selected' or 'action','search-kind:'..kind,
                    function()searchKind=kind;transportPage=1 end)
            end
            rows[#rows+1]=more
        end
        local list=api.transport.search(q,searchKind)
        local capacity=math.max(1,math.min(8,rowsAvailable-10))
        local pages=math.max(1,math.ceil(#list/capacity));transportPage=math.min(transportPage,pages)
        text(('%d results | Select to preview'):format(#list),'title')
        local names={zone='Zone',mark='Mark',hp='HP',sg='SG',npc='NPC',unity='Unity',escha='Escha',waypoint='WP',proto='Proto',runic='Runic',abyssea='Abyssea'}
        for n=(transportPage-1)*capacity+1,math.min(#list,transportPage*capacity) do
            local p=list[n];local prefix=names[p.kind] or p.kind
            if p.unlock then prefix=prefix..' '..p.unlock end
            local label=p.name:gsub(' %- Home Point',' HP'):gsub(' %- Survival Guide',' SG')
            text(prefix..' | '..label,state.busy and 'muted' or 'action',
                not state.busy and 'destination:'..p.id or nil,not state.busy and function()
                    transportChoice=nil;searchOpen=false;scrollOffset=1;mapOpen=true;transportOverview=true
                    if searchWalk and (p.kind=='mark' or p.kind=='zone') then
                        api.command('route',p.kind=='mark' and p.name or tostring(p.zone))
                    else api.command('transport',searchWalk and 'preview-walk' or 'preview',p.query) end
                end or nil)
        end
        if #list==0 then text('No matching destinations.','muted') end
        row(button(' < Previous ',13,'search-prev',function()transportPage=transportPage-1 end,transportPage>1),
            item(('%d / %d'):format(transportPage,pages),12,'muted'),
            button(' Next > ',13,'search-next',function()transportPage=transportPage+1 end,transportPage<pages))
        text('U unlocked | L locked | ? unknown','muted')
        text('//pn transport filter <name>','muted')
        return rows
    end
    local function transportOptions(state,t)
        local cfg=t.settings
        if not cfg then return end
        local enabled=cfg.menunav==1 and cfg.nativepay==1
        cells(button(enabled and ' Auto warp: ON ' or ' Auto warp: OFF ',27,'transport-auto',function()
                api.command('transport','auto',enabled and 'off' or 'on')
            end,not state.busy,enabled and 'good' or 'action'),
            button(tripOptions and ' Hide options ' or ' Trip options ',19,'trip-options',function()tripOptions=not tripOptions end,true))
        if tripOptions then
            line(('Trip limits: %dg | %d tabs'):format(cfg.gil,cfg.tabs))
            cells(button(' Gil -500 ',11,'transport-gil-minus',function()api.command('transport','gil',tostring(math.max(0,cfg.gil-500)))end,not state.busy),
                  button(' Gil +500 ',11,'transport-gil-plus',function()api.command('transport','gil',tostring(math.min(10000000,cfg.gil+500)))end,not state.busy),
                  button(' Tabs -10 ',11,'transport-tabs-minus',function()api.command('transport','tabs',tostring(math.max(0,cfg.tabs-10)))end,not state.busy),
                  button(' Tabs +10 ',11,'transport-tabs-plus',function()api.command('transport','tabs',tostring(math.min(10000000,cfg.tabs+10)))end,not state.busy))
            cells(button(' Fastest ',15,'transport-fastest',function()api.command('transport','mode','fastest')end,not state.busy,cfg.mode=='fastest' and 'selected' or 'action'),
                  button(' Cheapest ',15,'transport-cheapest',function()api.command('transport','mode','cheapest')end,not state.busy,cfg.mode=='cheapest' and 'selected' or 'action'),
                  button(' Balanced ',15,'transport-balanced',function()api.command('transport','mode','balanced')end,not state.busy,cfg.mode=='balanced' and 'selected' or 'action'))
            for _,group in ipairs({{{'unity','Unity'},{'escha','Escha'},{'waypoint','Waypoints'}},{{'proto','Proto'},{'runic','Runic'},{'abyssea','Abyssea'}}}) do
                local others={}
                for n,c in ipairs(group) do
                    local kind,on=c[1],cfg[c[1]]==1
                    others[#others+1]=button(' '..c[2]..': '..(on and 'ON ' or 'OFF '),n==3 and 17 or 13,'transport-'..kind,function()
                        api.command('transport',kind,on and 'off' or 'on')
                    end,not state.busy,on and 'good' or 'action')
                end
                cells((table.unpack or unpack)(others))
            end
            line('Auto warp opens, chooses and pays within limits.','muted')
        end
    end
    local function transportationView(state,t)
        if t.planning then
            line('Planning transportation routes...','title')
            line('[ Cancel planning ]','stop','transport-cancel',function()api.command('transport','cancel')end)
            return
        end
        local plan=t.preview
        local a=t.active
        local graph=plan and plan.graph or a.graph
        local dest=plan and plan.dest or a.dest
        line('Destination: '..(dest.name or api.zoneName(dest.zone)),'title')
        local route=a and a.plan
        if plan then
            if transportPlan~=plan then transportPlan=plan;transportChoice=plan.mode end
            for _,mode in ipairs({'fastest','cheapest','balanced'}) do
                local r=plan.results[mode];local v=mode
                line(r.error and (mode..': unavailable') or ('%s | ~%s | %dg / %dt'):format(mode,duration(r.time),r.gil,r.tabs)..(r.extras and ' +' or ''),
                    r.error and 'muted' or transportChoice==mode and 'selected' or 'action',
                    not r.error and 'transport-choice:'..mode or nil,not r.error and function()transportChoice=v;if api.transport.select then api.transport.select(v) end end or nil)
            end
            route=plan.results[transportChoice]
            if route and route.extras then line('Also uses: '..route.extras,'muted') end
            cells(button(' Begin journey ',27,'transport-begin',function()api.command('transport','begin',transportChoice)end,route and not route.error and not state.busy,'good'),
                  button(' Cancel ',19,'transport-cancel',function()api.command('transport','cancel')end,true))
            line((t.settings.menunav==1 and t.settings.nativepay==1) and 'Automatic warps' or 'Manual warps','muted')
        else
            local count=math.max(1,#a.legs)
            local percent=math.floor(math.min(1,(a.index-1)/count)*100)
            local remaining=math.max(0,(a.remaining or route.time))
            line(('ETA ~%s | %d%% legs complete'):format(duration(remaining),percent),'good')
            line(('Est. spent %dg / %dt | planned %dg / %dt'):format(a.spentGil,a.spentTabs,route.gil,route.tabs))
            cells(button(' Stop navigation ',30,'transport-stop',run('stop'),true,'stop'),
                button(compact and ' Detailed view ' or ' Compact view ',16,'compact-mode',function()changeCompact(not compact);scrollOffset=1 end,true))
            if a.wait then
                local w=a.wait
                line((w.auto and 'Warping' or 'Use game menu')..' > '..api.zoneName(w.leg.target.zone),'good')
                if w.hint then
                    line(w.hint.area..(w.hint.point and (' | '..w.hint.point) or ''),'title')
                    line(w.menuVerified and ('Verify fee: '..w.hint.payment) or 'Waiting for provider verification','muted')
                end
            elseif a.verify then line('Checking destination mesh...','muted')
            elseif a.walking then line('Walking to '..(a.legs[a.index].target.name or api.zoneName(a.legs[a.index].target.zone)),'good') end
        end
        if api.transportMap and api.transport.atlas and route and route.edges then
            local live=a and a.walking
            if live then
                cells(item(' Entire journey ',23,transportOverview and 'selected' or 'action','transport-overview',function()transportOverview=true;scrollOffset=1 end),
                    item(' Walking segment ',23,not transportOverview and 'selected' or 'action','transport-segment',function()transportOverview=false;mapOpen=true;mapFocus=true;scrollOffset=1 end))
            end
            if not live or transportOverview then
                local view=api.transport.atlas()
                if view then
                    transportMapMode=api.ffxidbEnabled and api.ffxidbEnabled() and 'game-atlas' or 'atlas'
                    mapOpen=true
                    local atlas=api.transportMap(transportMapMode)
                    line('Whole route | dashed = planned endpoints','muted')
                    if atlas and atlas.id==view.id and atlas.path then
                        local realPoint
                        if api.ffxidbPosition and view.player and view.legs[view.index] then
                            realPoint=api.ffxidbPosition(view.legs[view.index].zone,view.player)
                        end
                        mapData={atlas=atlas,view=view,realPoint=realPoint}
                        mapRows=math.max(1,math.min(math.max(1,rowsAvailable-#groups-1),
                            math.ceil(((gridWidth-4)*atlas.height/atlas.width+2)/rowHeight)))
                        for i=1,mapRows do line(' ','normal');groups[#groups][1].maprow=true end
                        if atlas.revision~=view.mapRevision then line('Updating route map...','muted') end
                    elseif atlas and atlas.failed then line('Route overview unavailable.','muted')
                    else line('Preparing journey overview...','muted') end
                end
            end
        end
        if route and route.edges and (not compact or not api.transportMap) then
            line('Journey itinerary','title')
            local prevZone
            for _,e in ipairs(route.edges) do
                local aNode,bNode=graph.nodes[e.from],graph.nodes[e.to]
                if not prevZone then line('Start: '..api.zoneName(aNode.zone));prevZone=aNode.zone end
                if e.kind=='hp' or e.kind=='sg' then
                    line(('%s > %s | %dg/%dt'):format(e.kind:upper(),api.zoneName(bNode.zone),e.gil or 0,e.tabs or 0),'good')
                elseif bNode.zone~=prevZone then line('Walk > '..api.zoneName(bNode.zone)) end
                prevZone=bNode.zone
            end
        end
        if t.status and not compact then line(t.status,'muted') end
    end
    local function build(state,marks)
        groups={};sideGroups={};mapData=nil;mapRows=nil;mapRequestMode=nil;mapCompanionMode=nil;transportMapMode=nil
        if hidden then return end
        if not expanded then
            line(state.busy and ' [PN *] ' or ' [PN] ','title','title')
            return
        end
        cells(item('PlayerNav '..api.version,26,'title','drag'),
            button(' Minimize ',12,'minimize',function()cancelEdit();expanded=false end,true),
            button(' - ',4,'size-down',function()changeSize(requestedSize-2)end,requestedSize>minSize),
            button(' + ',4,'size-up',function()changeSize(requestedSize+2)end,requestedSize<maxSize))
        if modal then return modalView() end
        local tabs={}
        for _,name in ipairs(api.mounts and {'Marks','Navigation','Mounts','Settings'} or {'Marks','Navigation','Settings'}) do
            local value=name
            tabs[#tabs+1]=item(api.mounts and name or ' '..name..' ',name=='Navigation' and 16 or 10,tab==name and 'selected' or 'action','tab:'..name,
                function()tab=value;scrollOffset=1;if value=='Navigation' and mapOpen then mapFocus=true end end)
        end
        groups[#groups+1]=tabs
        if tab=='Marks' then
            if friendsOpen and api.friends then friendView(state) else markView(state,marks) end
        elseif tab=='Navigation' then
            local view=api.journey and api.journey()
            local t=api.transport and api.transport.view()
            if not state.busy and not (t and (t.preview or t.active or t.planning)) and not (view and view.previewReady) then
                line('Current area: '..api.zoneName(state.zone),'title')
            end
            if t and t.settings and api.transport.search then
                if searchOpen then
                    local rows=transportSearchView(state,t)
                    if sideDock then sideGroups=rows else
                        for _,r in ipairs(rows) do groups[#groups+1]=r end
                        return
                    end
                end
                if not state.busy and not t.preview then
                    line(searchOpen and '[ Hide destination search ]' or '[ Find destination > ]','action','search-toggle',
                        function()searchOpen=not searchOpen;scrollOffset=1 end)
                end
                if t.planning or t.preview or t.active then
                    transportationView(state,t)
                    if not (t.active and t.active.walking and view and view.active and (not api.transportMap or not transportOverview)) then return end
                    line('Live walking segment','title')
                elseif not (view and (view.active or view.previewReady)) and not state.busy then
                    transportOptions(state,t)
                    if t.last and t.last.success then
                        line(('Arrived: %s | %s'):format(t.last.dest.name or api.zoneName(t.last.dest.zone),duration(t.last.elapsed)),'good')
                        line(('Estimated spend: %dg / %dt'):format(t.last.gil,t.last.tabs),'muted')
                    end
                end
            end
            local transportWalking=t and t.active and t.active.walking
            local toggleView=button(compact and ' Detailed view ' or ' Compact view ',15,'compact-mode',
                function()changeCompact(not compact);scrollOffset=1 end,true)
            if transportWalking then
                -- Parent journey already owns the Stop button and total ETA.
            elseif view and view.previewReady and not state.busy then
                cells(button(' Begin journey ',15,'preview-begin',run('begin'),true,'good'),
                      button(' Cancel preview ',16,'preview-cancel',run('cancel'),true),toggleView)
            else
                cells(button(' Stop navigation ',30,'stop',run('stop'),state.busy,'stop'),toggleView)
            end
            if t and t.last and t.last.success and not state.busy and not (view and view.previewReady) then return end
            if not compact then
            line(state.busy and 'Navigation active' or 'Idle','title')
            line(state.status or (view and (view.preview and 'Route preview (no movement)' or 'Last journey') or 'No journey running.'))
            if state.stage then line('Stage: '..state.stage,'muted') end
            if api.history then
                local entries,keep=api.history()
                line(('[ %s saved routes (%d) ]'):format(historyOpen and 'Hide' or 'Show',#entries),'action','history-toggle',
                    function()historyOpen=not historyOpen;historyPage=1;scrollOffset=1 end)
                if historyOpen then
                    local pages=math.max(1,math.ceil(#entries/5));historyPage=math.min(historyPage,pages)
                    for i=(historyPage-1)*5+1,math.min(#entries,historyPage*5) do
                        local e=entries[i]
                        line(fit(e.name,27)..' '..(e.distance and ('%.0fy'):format(e.distance) or '?'),
                            state.busy and 'muted' or 'action',not state.busy and 'history:'..e.id or nil,
                            not state.busy and function()
                                api.command('history','open',e.id);historyOpen=false;mapOpen=true;mapMode='atlas';mapFocus=true
                            end or nil)
                    end
                    cells(button(' < Previous ',15,'history-prev',function()historyPage=historyPage-1 end,historyPage>1),
                          item((' %d / %d '):format(historyPage,pages),13,'muted'),
                          button(' Next > ',15,'history-next',function()historyPage=historyPage+1 end,historyPage<pages))
                    if #entries==0 then line('No saved previews.','muted') end
                end
            end
            end
            if view then
                if view.historyReview and not view.active then
                    if not compact then line('Saved preview | review only','muted') end
                    line('[ Return to latest journey ]','action','history-close',function()api.command('history','close')end)
                elseif not compact and view.preview and not view.active and not view.previewReady then line(view.reason or 'Preview cancelled','muted') end
                local function duration(sec)
                    if not sec then return '?' end
                    sec=math.max(0,math.floor(sec+.5))
                    if sec>=3600 then return ('%dh %02dm'):format(math.floor(sec/3600),math.floor(sec/60)%60) end
                    return ('%dm %02ds'):format(math.floor(sec/60),sec%60)
                end
                local function yards(n) return n and ('%.0fy'):format(n) or '?' end
                if compact then
                    local percent=view.success and '100%' or view.progress and
                        ('%d%%'):format(math.max(0,math.min(99,math.floor(view.progress*100+.5)))) or 'Pending'
                    local eta=(view.active or view.previewReady or view.historyReview) and
                        ((view.historyReview and 'Saved ETA: ' or 'ETA: ')..(view.eta and ('~'..duration(view.eta)) or 'Pending'))
                        or view.success and 'Arrived' or view.historyReview and 'Saved preview' or 'Stopped'
                    line(eta..' | '..percent..' complete',view.success and 'good' or 'title')
                    mapOpen=true
                else
                local dest=view.destination
                line('Destination: '..(dest.name or api.zoneName(dest.zone)),'title')
                if dest.name then line(api.zoneName(dest.zone),'muted') end
                if view.success then line('Arrived | '..duration(view.elapsed)..' elapsed','good')
                elseif not view.active and not view.preview then line('Stopped | '..duration(view.elapsed)..' elapsed','stop')
                else
                    local eta=view.eta and ('~'..duration(view.eta)) or 'Pending'
                    line('ETA remaining: '..eta..' | Elapsed '..duration(view.elapsed),'good')
                    line('Estimated trip duration: '..(view.totalEta and ('~'..duration(view.totalEta)) or 'Pending'),'muted')
                    if view.rough then line('* ETA uses predicted arrivals / estimates','muted') end
                end
                local progress=view.progress and (' | %d%%'):format(math.min(view.success and 100 or 99,math.floor(view.progress*100+.5))) or ''
                line('Walked '..yards(view.travelled)..' | Left '..yards(view.remaining)..progress)
                end
                if textureAvailable and api.journeyMap then
                    local toggleOffset=compact and 1 or math.max(1,#groups-(rowsAvailable>=5 and 2 or 1))
                    if not compact then line(mapOpen and '[ Hide route map ]' or '[ Show route map ]','action','journey-map',
                        function()mapOpen=not mapOpen;mapFocus=mapOpen;scrollOffset=mapOpen and toggleOffset or 1 end) end
                    if mapOpen then
                        cells(item(' Entire journey ',23,mapMode=='atlas' and 'selected' or 'action','atlas-mode',function()mapMode='atlas';mapFocus=true;scrollOffset=toggleOffset end),
                            item(' Current zone ',23,mapMode=='local' and 'selected' or 'action','local-mode',function()mapMode='local';mapFocus=true;scrollOffset=toggleOffset end))
                        local realPoint
                        mapRequestMode=mapMode
                        local enabled=api.ffxidbEnabled and api.ffxidbEnabled()
                        if enabled and mapMode=='atlas' then mapRequestMode='game-atlas' end
                        if enabled and mapMode=='local' and view.historyReview then mapRequestMode='game-local' end
                        if enabled and view.player and api.ffxidbPosition and view.legs[view.index] and (mapMode=='atlas' or not assetFailed) then
                            realPoint=api.ffxidbPosition(view.legs[view.index].zone,view.player)
                            if mapMode=='local' and realPoint then mapRequestMode='ffxidb:'..realPoint.map end
                        end
                        if mapMode=='atlas' then
                            mapCompanionMode=enabled and (view.historyReview and 'game-local' or realPoint and not assetFailed and ('ffxidb:'..realPoint.map)) or 'local'
                        else mapCompanionMode=enabled and 'game-atlas' or 'atlas' end
                        local atlas=api.journeyMap(mapRequestMode)
                        if atlas and atlas.id==view.id and atlas.mode==mapRequestMode and atlas.path then
                            local layout=atlas.mode..':'..atlas.width..':'..atlas.height
                            if mapFocus or lastMapLayout~=layout then scrollOffset=toggleOffset;mapFocus=false;lastMapLayout=layout end
                            if not compact then
                            local legend=mapMode=='atlas' and 'White: you | Cyan: current | Green: done' or 'Cyan: route | White: you | Gold: goal'
                            if atlas.asset then line((atlas.assetSource=='game' and 'Imported game map' or 'FFXIDB override')..' | Map '..atlas.mapId,'title')
                            elseif atlas.mode=='game-atlas' then line(('Game maps: %d/%d | mesh fallback'):format(atlas.gameCount or 0,#view.legs),'title')
                            elseif atlas.mode:match('^game%-local') then line((atlas.gameCount or 0)>0 and (view.historyReview and 'Saved zone map' or 'Imported zone map') or 'Game map unavailable; mesh view.','muted')
                            elseif atlas.fallback then line(atlas.fallback..' Mesh view.','muted')
                            elseif mapMode=='local' and enabled then line(assetFailed and 'FFXIDB texture failed; mesh view.' or 'No live map coordinates; mesh view.','muted') end
                            line(legend,'muted')
                            end
                            mapData={atlas=atlas,view=view,realPoint=realPoint}
                            mapRows=math.max(1,math.min(rowsAvailable-(mapMode=='local' and enabled and 8 or 7),math.ceil(((gridWidth-4)*atlas.height/atlas.width+2)/rowHeight)))
                            if compact then
                                -- Fit the whole image to the panel width first.
                                -- Only the actual viewport limits map height; the
                                -- title, controls and ETA never scroll away.
                                mapRows=math.max(1,math.min(rowsAvailable-#groups,
                                    math.ceil(((gridWidth-4)*atlas.height/atlas.width+2)/rowHeight)))
                            end
                            for i=1,mapRows do
                                line(' ','normal')
                                groups[#groups][1].maprow=true
                            end
                            if not compact and atlas.revision~=view.mapRevision then line('Updating route map...','muted') end
                        elseif atlas and atlas.id==view.id and atlas.mode==mapRequestMode and atlas.failed then line('Route map unavailable; check cache folder.','muted')
                        else line('Preparing route map...','muted') end
                    end
                elseif view.active or view.preview then line('Route map texture unavailable.','muted') end
                if not compact then
                line(('Planned route (%d/%d areas completed)'):format(view.complete,#view.legs),'title')
                for i,leg in ipairs(view.legs) do
                    local prefix=leg.completed and 'OK ' or i==view.index and '> ' or '  '
                    local time=leg.completed and duration(leg.elapsed) or (leg.eta and '~'..duration(leg.eta) or '?')
                    local d=leg.completed and leg.travelled or leg.remaining
                    local name=fit(api.zoneName(leg.zone),23)
                    local rough=(leg.source=='direct' or leg.source=='preview' or leg.source=='offline') and not leg.completed and '*' or ''
                    line(prefix..name..' '..time..rough..' '..yards(d),leg.completed and 'good' or i==view.index and 'selected' or 'normal')
                end
                local offline,deferred=0,0;for _,leg in ipairs(view.legs) do if leg.source=='offline' then offline=offline+1;if leg.deferred then deferred=deferred+1 end end end
                if offline>0 then line(('Static routes ready: %d'):format(offline),'good') end
                if deferred>0 then line(('%d corridors checked on zone arrival'):format(deferred),'muted') end
                line(('Speed %.2f y/s (%s)'):format(view.speed,view.measured and 'observed' or 'assumed'))
                line('Sampled idle '..duration(view.stationary)..' | Leg '..duration(view.legElapsed),'muted')
                line(('Reroutes %d | Recoveries %d | Catch-ups %d'):format(view.detours,view.recoveries,view.catchups),'muted')
                if view.crossings then line(('Local crossings left: %d'):format(view.crossings),'muted') end
                if view.reason and not view.active and not view.preview and not view.success then line(view.reason,'muted') end
                end
            elseif compact then line(state.status or 'No journey running.','muted')
            elseif state.remaining then line(('Remaining route points: %d'):format(state.remaining)) end
            if not compact then
            line(state.cache or 'No mesh selected.','muted')
            line(state.logging and 'Journey logging: On' or 'Journey logging: Off')
            line('[ Show latest log path ]','action','log-last',run('log','last'))
            end
        elseif tab=='Mounts' and api.mounts then
                local mounts=api.mounts()
                line(('Automatic mounts: %s'):format(mounts.enabled and 'On' or 'Off'),'title')
                line('Preferred: '..mounts.selected,'good')
                cells(button(' Enable ',22,'mount-on',run('mount','on'),not state.busy and not mounts.enabled),
                      button(' Disable ',22,'mount-off',run('mount','off'),not state.busy and mounts.enabled))
                cells(button(' Chocobo ',22,'mount-chocobo',run('mount','chocobo'),not state.busy and mounts.selected~='Chocobo'),
                      button(' Random ',22,'mount-random',run('mount','random'),not state.busy and mounts.selected~='Random'))
                line(('[ %s unlocked mounts (%d) ]'):format(mountOpen and 'Hide' or 'Show',#mounts.owned),'action','mount-list',function()mountOpen=not mountOpen;mountPage=1 end)
                if mountOpen then
                    local pages=math.max(1,math.ceil(#mounts.owned/5));mountPage=math.min(mountPage,pages)
                    for i=(mountPage-1)*5+1,math.min(#mounts.owned,mountPage*5) do
                        local name=mounts.owned[i]
                        line((name==mounts.selected and '* ' or '  ')..name,not state.busy and 'action' or 'muted',
                            not state.busy and ('mount:'..i) or nil,not state.busy and function()api.command('mount','select',name)end or nil)
                    end
                    if #mounts.owned==0 then line('No unlocked mounts detected.','muted') end
                    cells(button(' < Previous ',15,'mount-prev',function()mountPage=mountPage-1 end,mountPage>1),
                          item((' %d / %d '):format(mountPage,pages),13,'muted'),
                          button(' Next > ',15,'mount-next',function()mountPage=mountPage+1 end,mountPage<pages))
                end
                line('Outdoor walking legs only.','muted')
        else
            line(('GUI size: %d pt'):format(requestedSize),'title')
            if fontSize<requestedSize then line('Fitted to current window: '..fontSize..' pt','muted') end
            cells(button(' Smaller ',22,'settings-size-down',function()changeSize(requestedSize-2)end,requestedSize>minSize),
                button(' Larger ',22,'settings-size-up',function()changeSize(requestedSize+2)end,requestedSize<maxSize,'good'))
            if api.preload then
                local mode=api.preload()
                local labels={balanced='Balanced',low='Low impact',off='Off'}
                line('Background preload: '..(labels[mode] or mode),'title')
                cells(item(' Balanced ',15,mode=='balanced' and 'selected' or 'action','preload-balanced',run('preload','balanced')),
                      item(' Low impact ',15,mode=='low' and 'selected' or 'action','preload-low',run('preload','low')),
                      item(' Off ',15,mode=='off' and 'selected' or 'action','preload-off',run('preload','off')))
            end
            if api.ffxidbEnabled then
                local enabled=api.ffxidbEnabled()
                line('Zone map images','title')
                line(enabled and 'Game map images: On' or 'Game map images: Off')
                cells(button(' Enable game maps ',23,'ffxidb-on',function()assetFailed=false;api.command('ffxidb','on')end,not enabled),
                      button(' Disable game maps ',23,'ffxidb-off',function()assetFailed=false;api.command('ffxidb','off');resetMapTextures() end,enabled))
                line('Import Game maps in Manager; mesh fallback.','muted')
            end
            if api.history then
                local entries,keep=api.history()
                line(('Saved routes: %d | Keep last %d'):format(#entries,keep),'title')
                cells(button(' Keep fewer (-5) ',22,'history-less',function()api.command('history','keep',tostring(math.max(0,keep-5))) end,not state.busy and keep>0),
                      button(' Keep more (+5) ',22,'history-more',function()api.command('history','keep',tostring(math.min(100,keep+5))) end,not state.busy and keep<100))
                if confirmClear then
                    cells(button(' Confirm clear ',22,'history-confirm',function()confirmClear=false;api.command('history','clear','confirm')end,not state.busy,'stop'),
                          button(' Cancel ',22,'history-cancel',function()confirmClear=false end,true))
                else line('[ Clear all saved routes ]',state.busy and 'muted' or 'action',not state.busy and 'history-clear' or nil,not state.busy and function()confirmClear=true end or nil) end
            end
            line('Journey recording','title')
            line(state.logging and 'Logging is enabled.' or 'Logging is disabled.')
            cells(button(' Enable logging ',22,'log-on',run('log','on'),not state.busy and not state.logging),
                button(' Disable logging ',22,'log-off',run('log','off'),not state.busy and state.logging))
            if state.busy then line('Finish the journey before changing logging.','muted') end
            line('Drag the PlayerNav title to move the panel.','muted')
            line('[ Hide panel ]','action','hide',function()hidden=true;expanded=false end)
            line('Reopen with //pn gui','muted')
        end
    end
    local function refresh(force)
        if hidden then
            if signature~='hidden' then groups={};sideGroups={};mapData=nil;mapBounds=nil;redraw();signature='hidden' end
            return
        end
        local state=api.state()
        if mapAsset and mapAsset.path and api.ffxidbEnabled and not api.ffxidbEnabled() then resetMapTextures() end
        if modal then
            if state.busy or state.zone~=modal.zone or (windower.has_focus and not windower.has_focus()) then
                cancelEdit();notice='Edit cancelled because state changed.'
            end
        end
        local marks=expanded and tab=='Marks' and api.marks() or {}
        local sw,sh=screen()
        metrics(sw,sh)
        build(state,marks)
        local sig={tostring(expanded),tab,tostring(page),selected or '',tostring(requestedSize),tostring(scrollOffset)}
        for _,group in ipairs(groups) do
            for _,spec in ipairs(group) do
                sig[#sig+1]=spec.label;sig[#sig+1]=spec.style;sig[#sig+1]=spec.id or ''
            end
        end
        for _,group in ipairs(sideGroups) do
            for _,spec in ipairs(group) do sig[#sig+1]=spec.label;sig[#sig+1]=spec.style;sig[#sig+1]=spec.id or '' end
        end
        sig[#sig+1]=tostring(sideDock);sig[#sig+1]=sw;sig[#sig+1]=sh
        sig=table.concat(sig,'\n')
        if force or sig~=signature then signature=sig;redraw() else drawMap() end
    end
    local function open()
        hidden=false;expanded=true;press=nil;scrollOffset=1;if tab=='Navigation' and mapOpen then mapFocus=true end;refresh(true)
    end
    local function hide()
        cancelEdit();hidden=true;expanded=false;press=nil;refresh(true)
    end
    local function toggle()
        if hidden or not expanded then return open() end
        cancelEdit();expanded=false;press=nil;refresh(true)
    end
    local function mouse(kind,mx,my,delta,blocked)
        if windower.has_focus and not windower.has_focus() then
            if press and press.moved then savePosition() end
            press=nil;return
        end
        if kind==2 and press then
            local p=press;press=nil
            if p.moved then savePosition();return true end
            if p.invalid or blocked or not hit(p.row,mx,my) or p.row.id~=p.id
                or p.row.x~=p.rx or p.row.y~=p.ry then return true end
            if p.id=='title' then toggle()
            elseif p.row.action then p.row.action();refresh(true) end
            return true
        end
        if kind==0 and press and (press.id=='drag' or press.id=='title') then
            if blocked or press.invalid then press=nil;return end
            if math.abs(mx-press.mx)+math.abs(my-press.my)>4 then press.moved=true end
            if press.moved then position(mx-press.dx,my-press.dy) end
            return true
        end
        if kind==10 and not hidden and expanded and not blocked and scrollCount>0 and
            mx>=x and mx<x+mainWidth and my>=y and my<y+height then
            if delta and delta>0 then scrollOffset=math.max(1,scrollOffset-2)
            elseif delta and delta<0 and scrollLast<scrollCount then scrollOffset=math.min(scrollCount,scrollOffset+2) end
            refresh(true);return true
        end
        if kind~=1 or hidden or blocked then return end
        for _,r in ipairs(widgets) do
            if hit(r,mx,my) then
                -- Use the pixel rectangle for the entire button, including
                -- its padding and blank area. Text objects never handle input.
                press={row=r,id=r.id,mx=mx,my=my,dx=mx-x,dy=my-y,rx=r.x,ry=r.y}
                return true
            end
        end
        if modal and (not api.chatOpen or api.chatOpen()~=true) then cancelEdit();refresh(true) end
    end
    -- Native chat owns every keystroke, including movement keys and IME.
    -- Only the delete confirmation uses an overlay Escape shortcut; it
    -- never captures keys while native chat is open.
    local function keyboard(dik,pressed,flags,blocked)
        if modal and modal.kind=='delete' and dik==1 and pressed and not blocked and inputAvailable() and api.chatOpen and api.chatOpen()==false then
            cancelEdit();return true
        end
    end
    local M={mouse=mouse,keyboard=keyboard,toggle=toggle,open=open,hide=hide}
    function M.submitName(name)
        if not modal or modal.kind=='delete' then return false end
        commitEdit(name);refresh(true);return true
    end
    function M.search()
        tab='Navigation';searchOpen=true;transportPage=1;open()
    end
    function M.compact(value)
        if value=='status' then return 'Compact Navigation: '..(compact and 'On' or 'Off') end
        if value and value~='on' and value~='off' then return 'Use //pn gui compact [on|off|status].' end
        local saved=changeCompact(value=='on' or not value and not compact)
        tab='Navigation';open()
        return 'Compact Navigation: '..(compact and 'On' or 'Off')..(saved and '' or ' (session only; could not save).')
    end
    function M.size(value)
        if value then
            local n=value=='reset' and defaultSize or tonumber(value)
            if not n or n%1~=0 or n<minSize or n>maxSize then
                return 'Use //pn gui size 10-32, or //pn gui size reset.'
            end
            changeSize(n);open()
        end
        return ('PlayerNav GUI size: %d pt%s.'):format(requestedSize,
            fontSize<requestedSize and (' (fitted to '..fontSize..' pt for the window)') or '')
    end
    function M.reset()
        anchorX,anchorY=24,150
        changeSize(defaultSize)
        open()
        return 'PlayerNav GUI position and size reset.'
    end
    function M.cancelEditor()
        if modal then cancelEdit();refresh(true) end
    end
    function M.transportMapRequest()
        if not hidden and expanded and tab=='Navigation' and not modal then return transportMapMode end
    end
    function M.transportMapReady()
        if M.transportMapRequest() then refresh(false) end
    end
    function M.mapRequest()
        if not hidden and expanded and tab=='Navigation' and mapOpen and textureAvailable then return mapRequestMode,mapCompanionMode end
    end
    local function mapReady(mode)
        if hidden or not expanded or tab~='Navigation' or not mapOpen or not textureAvailable then return end
        if mode==mapRequestMode then
            refresh(false)
        elseif mode==mapCompanionMode then
            local map=api.journeyMap(mode)
            if map and map.path and map.slot and map.slot~=activeTexture then
                prepareMap(map)
                -- Creating hidden primitives also recreated the live marker.
                drawMap()
            end
        end
    end
    function M.mapReady(mode)
        local probe=package.loaded.PlayerNavFrameProbe
        if not probe then return mapReady(mode) end
        local t=clock()
        mapReady(mode)
        probe.bind=(clock()-t)*1000
    end
    function M.tick()
        local probe=package.loaded.PlayerNavFrameProbe
        local started=probe and clock()
        if press and windower.has_focus and not windower.has_focus() then
            if press.moved then savePosition() end
            press=nil
        end
        local now=clock()
        if now>=nextTick then nextTick=now+.5;refresh(false) end
        if probe then probe.gui=(clock()-started)*1000 end
    end
    function M.destroy()
        cancelEdit();press=nil;hidden=true
        for _,r in ipairs(widgets) do
            if r.prim then pcall(prim.delete,r.prim) end
            if r.t then pcall(r.t.destroy,r.t) end
        end
        widgets={}
        resetMapTextures()
    end
    local ok,err=pcall(refresh,true)
    if not ok then pcall(M.destroy);error(err,0) end
    return M
end
