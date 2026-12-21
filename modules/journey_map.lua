-- Original schematic tiles and journey atlas. Every zone has its own local
-- coordinate system: the atlas connects cards in travel order, not geography.
-- Tile pixels are compact strings, so completed legs retain no mesh objects.
local M={layoutVersion=3}
local W,H=224,128
local floor,ceil,min,max=math.floor,math.ceil,math.min,math.max
local rgb={
    [0]={15,24,36}, [1]={42,65,80}, [2]={101,216,255}, [3]={123,232,172},
    [4]={255,189,91}, [5]={22,35,50}, [6]={30,48,65}, [7]={69,98,117},
    [8]={226,239,248}, [9]={145,169,186}, [10]={50,92,83},
    [11]={113,193,175}, [12]={169,179,191}, [13]={245,198,112},
    [14]={28,63,83}, [15]={29,40,52}, [16]={50,77,92},
}
local bgr,packed={},{}
for k,c in pairs(rgb) do
    packed[k]=string.char(k);bgr[packed[k]]=string.char(c[3],c[2],c[1])
end
local function pack(n,count)
    local s={}
    for i=1,count do s[i]=string.char(n%256);n=floor(n/256) end
    return table.concat(s)
end
-- Compact scanlines rather than a large Lua table entry for every pixel.
-- Preserve line ordering via sparse per-row edits and bulk-copy solid spans.
-- This also lets the atlas copy cached cards without decoding their pixels.
local function canvas(w,h,pause,game)
    local unit=game and 3 or 1
    local colors={}
    for k,v in pairs(packed) do colors[k]=game and bgr[v] or v end
    local blank=string.rep(colors[0],w)
    local rows,edits={},{}
    local C={}
    local function flush(y)
        local row=rows[y] or blank
        local e=edits[y]
        if e then
            local keys={}
            for x in pairs(e) do keys[#keys+1]=x end
            table.sort(keys)
            local parts,pos={},1
            for _,x in ipairs(keys) do
                local i=x*unit+1
                if i>pos then parts[#parts+1]=row:sub(pos,i-1) end
                parts[#parts+1]=e[x];pos=i+unit
            end
            parts[#parts+1]=row:sub(pos)
            row=table.concat(parts);rows[y]=row;edits[y]=nil
        end
        return row
    end
    local function span(y,x,n,data)
        if n<=0 then return end
        local row=flush(y)
        rows[y]=row:sub(1,x*unit)..data..row:sub((x+n)*unit+1)
    end
    function C.set(x,y,c)
        x,y=floor(x+.5),floor(y+.5)
        if x>=0 and x<w and y>=0 and y<h then
            local e=edits[y]
            if not e then e={};edits[y]=e end
            e[x]=colors[c]
        end
    end
    function C.rect(x,y,ww,hh,c)
        local l,r=max(0,floor(x)),min(w-1,floor(x+ww-1))
        if l>r then return end
        local n=r-l+1
        local data=string.rep(colors[c],n)
        for yy=max(0,floor(y)),min(h-1,floor(y+hh-1)) do
            span(yy,l,n,data)
            if yy%16==0 then pause() end
        end
    end
    function C.line(ax,ay,bx,by,c,r,dash)
        local n=max(1,ceil(max(math.abs(bx-ax),math.abs(by-ay))))
        for i=0,n do
            if not dash or floor(i/5)%2==0 then
                local x,y=ax+(bx-ax)*i/n,ay+(by-ay)*i/n
                for dy=-r,r do for dx=-r,r do C.set(x+dx,y+dy,c) end end
            end
            if i%64==0 then pause() end
        end
    end
    function C.dot(x,y,r,c)
        for dy=-r,r do for dx=-r,r do
            if dx*dx+dy*dy<=r*r then C.set(x+dx,y+dy,c) end
        end end
    end
    function C.bytes()
        local out={}
        for y=0,h-1 do out[y+1]=flush(y);if y%8==0 then pause() end end
        return table.concat(out)
    end
    function C.blit(tile,x,y,ww,hh,recolor,crop)
        crop=crop or {x=0,y=0,w=1,h=1}
        local offsets={}
        for dx=0,ww-1 do offsets[dx+1]=min(tile.width-1,floor((crop.x+dx*crop.w/ww)*tile.width))+1 end
        local prev,data=-1
        for dy=0,hh-1 do
            local src=min(tile.height-1,floor((crop.y+dy*crop.h/hh)*tile.height))*tile.width
            if src~=prev then
                local parts={}
                for dx=1,ww do
                    local c=tile.pixels:byte(src+offsets[dx])
                    parts[dx]=colors[recolor and recolor[c] or c]
                end
                data=table.concat(parts);prev=src
            end
            span(y+dy,x,ww,data)
            if dy%8==0 then pause() end
        end
    end
    function C.blitGame(tile,x,y,size,crop)
        -- Imported atlas tiles already contain 192x192 BGR scanlines.
        -- Keep their native resolution and copy rows, not individual pixels.
        if size==tile.size and game and not crop then
            return C.copy(tile.pixels,x,y,size,size)
        end
        local offsets={}
        crop=crop or {x=0,y=0,w=1,h=1}
        for dx=0,size-1 do offsets[dx+1]=min(tile.size-1,floor((crop.x+dx*crop.w/size)*tile.size))*3+1 end
        local prev,data=-1
        for dy=0,size-1 do
            local src=min(tile.size-1,floor((crop.y+dy*crop.h/size)*tile.size))*tile.size*3
            if src~=prev then
                local parts={}
                for dx=1,size do local i=src+offsets[dx];parts[dx]=tile.pixels:sub(i,i+2) end
                data=table.concat(parts);prev=src
            end
            span(y+dy,x,size,data)
            if dy%8==0 then pause() end
        end
    end
    function C.copy(data,x,y,ww,hh)
        local stride=ww*unit
        for dy=0,hh-1 do
            span(y+dy,x,ww,data:sub(dy*stride+1,(dy+1)*stride))
            if dy%16==0 then pause() end
        end
    end
    function C.bgrRows()
        local out={}
        local pad=string.rep('\0',ceil(w*3/4)*4-w*3)
        for y=h-1,0,-1 do
            local row=flush(y)
            out[#out+1]=(game and row or row:gsub('.',bgr))..pad
            if y%8==0 then pause() end
        end
        return table.concat(out)
    end
    return C
end
local function bmp(map,pause,canvasBgr)
    local w,h=map.width,map.height
    local stride=ceil(w*3/4)*4
    local size=stride*h
    local header='BM'..pack(size+54,4)..pack(0,4)..pack(54,4)..pack(40,4)..
        pack(w,4)..pack(h,4)..pack(1,2)..pack(24,2)..pack(0,4)..pack(size,4)..string.rep('\0',16)
    if canvasBgr then return header..canvasBgr end
    local rows={header}
    for y=h-1,0,-1 do
        local row=map.pixels:sub(y*w+1,(y+1)*w):gsub('.',bgr)
        rows[#rows+1]=row..string.rep('\0',stride-w*3)
        if y%8==0 then pause() end
    end
    return table.concat(rows)
end
function M.project(map,p)
    if not p or not p.x or not p.y then return end
    local x=(p.x-map.minX)/(map.maxX-map.minX)
    local y=(map.maxY-p.y)/(map.maxY-map.minY)
    if x<0 or x>1 or y<0 or y>1 then return end
    return x,y
end
-- Preserve the immutable route points immediately. Build the schematic
-- raster only when a renderer actually needs it (game maps use the points).
function M.capture(route,origin,pause)
    if not origin or not route or #route==0 or #route>8191 then return end
    local points={{x=origin.x,y=origin.y,z=origin.z}}
    for i=#route,1,-1 do
        local v=route[i];points[#points+1]={x=v.x,y=v.y,z=v.z}
        if i%64==0 then pause() end
    end
    return {points=points,lazy=true}
end
function M.tile(nav,mesh,route,origin,pause,capture)
    if not origin or not route or #route==0 then return end
    local minX,maxX,minY,maxY=origin.x,origin.x,origin.y,origin.y
    for _,p in ipairs(route) do
        minX,maxX=min(minX,p.x),max(maxX,p.x);minY,maxY=min(minY,p.y),max(maxY,p.y)
    end
    local scale=min((W-24)/max(1,maxX-minX),(H-24)/max(1,maxY-minY),6)
    local cx,cy=(minX+maxX)/2,(minY+maxY)/2
    local map={width=W,height=H,minX=cx-W/(2*scale),maxX=cx+W/(2*scale),
        minY=cy-H/(2*scale),maxY=cy+H/(2*scale)}
    local C=canvas(W,H,pause)
    for x=12,W-1,20 do C.line(x,0,x,H-1,5,0) end
    for y=12,H-1,20 do C.line(0,y,W-1,y,5,0) end
    local function xy(p)return (p.x-map.minX)*scale,(map.maxY-p.y)*scale end
    local function polygon(vertices)
        local points={};local top,bottom=math.huge,-math.huge
        for i,v in ipairs(vertices) do
            local x,y=xy(v);points[i]={x=x,y=y};top=min(top,y);bottom=max(bottom,y)
        end
        for y=max(0,floor(top)),min(H-1,floor(bottom)) do
            local left,right=math.huge,-math.huge;local py=y+.5
            for i,a in ipairs(points) do
                local b=points[i%#points+1]
                if (a.y<=py and b.y>py) or (b.y<=py and a.y>py) then
                    local x=a.x+(b.x-a.x)*(py-a.y)/(b.y-a.y)
                    left,right=min(left,x),max(right,x)
                end
            end
            if left<=right then
                for x=max(0,floor(left)),min(W-1,floor(right)) do C.set(x,y,1) end
            end
        end
    end
    if nav and mesh then nav.map_polygons(mesh,map,route,polygon,pause) end
    -- A dark outline keeps the route readable over the mesh and grid.
    for _,style in ipairs({{14,2},{2,1}}) do
        local prev=origin
        for i=#route,1,-1 do
            local ax,ay=xy(prev);local bx,by=xy(route[i])
            C.line(ax,ay,bx,by,style[1],style[2]);prev=route[i]
            if i%32==0 then pause() end
        end
    end
    local x,y=xy(origin);C.dot(x,y,5,0);C.dot(x,y,3,3)
    x,y=xy(route[1]);C.dot(x,y,5,0);C.dot(x,y,3,4)
    map.pixels=C.bytes()
    if capture and #route<=8191 then
        local points={{x=origin.x,y=origin.y,z=origin.z}}
        for i=#route,1,-1 do
            local v=route[i];points[#points+1]={x=v.x,y=v.y,z=v.z}
            if i%64==0 then pause() end
        end
        map.points=points
    end
    return map
end
function M.build(nav,mesh,route,origin,pause)
    local tile=M.tile(nav,mesh,route,origin,pause)
    if tile then return tile,bmp(tile,pause) end
end

-- Compact, crisp block font for numbered zone cards; full zone names remain
-- in the accessible GUI route list. Each glyph is a 5x7 bitmap.
local glyph={
 A={'01110','10001','10001','11111','10001','10001','10001'},B={'11110','10001','10001','11110','10001','10001','11110'},
 C={'01111','10000','10000','10000','10000','10000','01111'},D={'11110','10001','10001','10001','10001','10001','11110'},
 E={'11111','10000','10000','11110','10000','10000','11111'},F={'11111','10000','10000','11110','10000','10000','10000'},
 G={'01111','10000','10000','10111','10001','10001','01111'},H={'10001','10001','10001','11111','10001','10001','10001'},
 I={'11111','00100','00100','00100','00100','00100','11111'},J={'00111','00010','00010','00010','10010','10010','01100'},
 K={'10001','10010','10100','11000','10100','10010','10001'},L={'10000','10000','10000','10000','10000','10000','11111'},
 M={'10001','11011','10101','10101','10001','10001','10001'},N={'10001','11001','10101','10011','10001','10001','10001'},
 O={'01110','10001','10001','10001','10001','10001','01110'},P={'11110','10001','10001','11110','10000','10000','10000'},
 Q={'01110','10001','10001','10001','10101','10010','01101'},R={'11110','10001','10001','11110','10100','10010','10001'},
 S={'01111','10000','10000','01110','00001','00001','11110'},T={'11111','00100','00100','00100','00100','00100','00100'},
 U={'10001','10001','10001','10001','10001','10001','01110'},V={'10001','10001','10001','10001','10001','01010','00100'},
 W={'10001','10001','10001','10101','10101','11011','10001'},X={'10001','10001','01010','00100','01010','10001','10001'},
 Y={'10001','10001','01010','00100','00100','00100','00100'},Z={'11111','00001','00010','00100','01000','10000','11111'},
 ['0']={'01110','10001','10011','10101','11001','10001','01110'},['1']={'00100','01100','00100','00100','00100','00100','01110'},
 ['2']={'01110','10001','00001','00010','00100','01000','11111'},['3']={'11110','00001','00001','01110','00001','00001','11110'},
 ['4']={'00010','00110','01010','10010','11111','00010','00010'},['5']={'11111','10000','10000','11110','00001','00001','11110'},
 ['6']={'01110','10000','10000','11110','10001','10001','01110'},['7']={'11111','00001','00010','00100','01000','01000','01000'},
 ['8']={'01110','10001','10001','01110','10001','10001','01110'},['9']={'01110','10001','10001','01111','00001','00001','01110'},
 ["'"]={'00100','00100','01000','00000','00000','00000','00000'},
 ['-']={'00000','00000','00000','11111','00000','00000','00000'},
 ['.']={'00000','00000','00000','00000','00000','00100','00100'},
}
local function label(C,x,y,s,scale,col,limit)
    s=tostring(s):upper()
    if #s>limit then s=s:sub(1,max(1,limit-2))..'..' end
    for i=1,#s do
        local g=glyph[s:sub(i,i)]
        if g then
            for row=1,7 do for k=1,5 do
                if g[row]:sub(k,k)=='1' then
                    for dy=0,scale-1 do for dx=0,scale-1 do
                        C.set(x+(i-1)*6*scale+(k-1)*scale+dx,y+(row-1)*scale+dy,col)
                    end end
                end
            end end
        end
    end
end
local function short(name)
    return tostring(name):gsub('Northern ','N. '):gsub('Southern ','S. '):gsub('Eastern ','E. '):gsub('Western ','W. '):gsub('The ','')
end
-- Serpentine cards keep consecutive zones adjacent even when coordinates
-- differ, a route re-enters the same zone, or the route wraps onto a new row.
function M.atlas(view,mode,name,pause,provider,cardCache)
    local legs=view.legs
    local n=#legs
    if n==0 then return end
    local base,level=mode:match('^([%a%-]+)@([234])$')
    local zoom=tonumber(level) or 1
    base=base or mode
    local localMode=base=='local' or base=='game-local'
    local gameMode=(base=='game-atlas' or base=='game-local') and provider
    if not localMode then zoom=1 end
    local function cropAt(u,v)
        if zoom==1 then return end
        local span=1/zoom
        return {x=max(0,min(1-span,(u or .5)-span/2)),y=max(0,min(1-span,(v or .5)-span/2)),w=span,h=span}
    end
    local count=localMode and 1 or n
    -- Prefer a landscape grid so maps fill the wider Journey panel. Keep
    -- every leg visible and preserve the serpentine links between rows.
    local cols=count==1 and 1 or count==3 and 3 or count<=4 and 2 or count<=6 and 3
        or min(6,ceil(math.sqrt(count*1.7)))
    local rows=ceil(count/cols)
    local width,gap=512,12
    local cardW=floor((width-gap*(cols+1))/cols)
    local cardH=count==1 and 254 or max(74,min(172,floor(cardW*.72)))
    if gameMode then
        if count<=18 then
            -- Native tiles remove software resampling and give the GPU a
            -- sharp source image at any UI scale. Bound memory on long trips.
            cardW,cardH,gap=200,240,8
            width=cols*(cardW+gap)+gap
        else
            cardH=min(cardW-8,240)+(cardW>=190 and 44 or 30)+4
        end
    end
    local height=rows*(cardH+gap)+gap
    local C=canvas(width,height,pause,gameMode)
    local map={width=width,height=height,id=view.id,revision=view.mapRevision,mode=mode,boxes={},gameCount=0,
        layoutVersion=M.layoutVersion}
    local positions={}
    for k=1,count do
        local i=localMode and view.index or k
        local row=floor((k-1)/cols);local col=(k-1)%cols
        if row%2==1 then col=cols-1-col end
        local x,y=gap+col*(cardW+gap),gap+row*(cardH+gap)
        positions[k]={x=x,y=y,i=i}
    end
    for k=1,#positions-1 do
        local a,b=positions[k],positions[k+1]
        local color=legs[a.i].completed and 3 or a.i==view.index and 2 or 7
        if a.y==b.y then
            local y=a.y+floor(cardH/2);local dir=b.x>a.x and 1 or -1
            local x=dir==1 and a.x+cardW or a.x-1
            C.line(x,y,x+dir*(gap-1),y,color,1)
            C.line(x+dir*(gap-6),y-3,x+dir*(gap-2),y,color,0)
            C.line(x+dir*(gap-6),y+3,x+dir*(gap-2),y,color,0)
        else
            local x=a.x+floor(cardW/2);local y=a.y+cardH
            C.line(x,y,x,y+gap-1,color,1)
            C.line(x-3,y+gap-6,x,y+gap-2,color,0);C.line(x+3,y+gap-6,x,y+gap-2,color,0)
        end
    end
    local function drawCard(i)
        local C=canvas(cardW,cardH,pause,gameMode)
        local x,y=0,0
        local box,isGame
        local leg=legs[i]
        local current=i==view.index and not leg.completed
        local border=leg.completed and 11 or current and 2 or 7
        C.rect(x,y,cardW,cardH,border);C.rect(x+2,y+2,cardW-4,cardH-4,15)
        local scale=cardW>=190 and 2 or 1
        local titleH=scale*7+8
        local footH=scale*7+8
        local tile=leg.map
        local contentX,contentY=x+4,y+titleH+2
        local contentW,contentH=cardW-8,cardH-titleH-footH-4
        C.rect(x+2,y+2,cardW-4,titleH,current and 14 or leg.completed and 10 or 6)
        label(C,x+7,y+5,('%02d %s'):format(i,short(name(leg.zone))),scale,8,floor((cardW-14)/(scale*6)))
        local game=gameMode and provider(leg,current,pause,i==view.index and view.player or nil)
        if not game and tile and tile.lazy then
            local route={}
            for j=#tile.points,2,-1 do
                route[#route+1]=tile.points[j]
                if j%64==0 then pause() end
            end
            local raster=M.tile(nil,nil,route,tile.points[1],pause)
            if raster then
                for k,v in pairs(raster) do tile[k]=v end
                tile.lazy=nil
            end
        end
        if game then
            local size=min(contentW,contentH)
            local tx=contentX+floor((contentW-size)/2);local ty=contentY+floor((contentH-size)/2)
            local focus=game.focus or game.points[1]
            local crop=cropAt(focus and focus.x/512,focus and focus.y/512)
            -- Composite the route into a native square before cropping;
            -- this clips route strokes and endpoints to the map viewport.
            local layer=crop and canvas(size,size,pause,true) or C
            local lx,ly=crop and 0 or tx,crop and 0 or ty
            layer.blitGame(game,lx,ly,size)
            local function xy(q)return lx+q.x*(size-1)/512,ly+q.y*(size-1)/512 end
            for _,style in ipairs({{0,2},{leg.completed and 3 or 2,1}}) do
                for j=2,#game.points do
                    local ax,ay=xy(game.points[j-1]);local bx,by=xy(game.points[j])
                    layer.line(ax,ay,bx,by,style[1],style[2])
                    if j%32==0 then pause() end
                end
            end
            local ax,ay=xy(game.points[1]);local bx,by=xy(game.points[#game.points])
            layer.dot(ax,ay,4,0);layer.dot(ax,ay,2,3);layer.dot(bx,by,4,0);layer.dot(bx,by,2,4)
            if crop then C.blitGame({pixels=layer.bytes(),size=size},tx,ty,size,crop) end
            box={x=tx,y=ty,w=size,h=size,game=true,mapId=game.id,crop=crop}
            isGame=true
        elseif tile and tile.pixels then
            local ratio=min(contentW/tile.width,contentH/tile.height)
            local tw,th=max(1,floor(tile.width*ratio)),max(1,floor(tile.height*ratio))
            local tx=contentX+floor((contentW-tw)/2);local ty=contentY+floor((contentH-th)/2)
            local colors=leg.completed and {[2]=11,[3]=11,[4]=11,[14]=10} or
                not current and {[2]=12,[3]=11,[4]=13,[14]=6} or nil
            local focus=(i==view.index and view.player) or leg.origin
            local u,v=M.project(tile,focus)
            local crop=cropAt(u,v)
            C.blit(tile,tx,ty,tw,th,colors,crop)
            box={x=tx,y=ty,w=tw,h=th,minX=tile.minX,maxX=tile.maxX,minY=tile.minY,maxY=tile.maxY,crop=crop}
        else
            local cx,cy=contentX+contentW/2,contentY+contentH/2
            if leg.source=='arrival' then
                C.dot(cx,cy,8,10);C.dot(cx,cy,5,leg.completed and 3 or 4)
            elseif leg.origin and leg.goal then
                -- Approximate future route uses only known endpoints in
                -- that zone. Never draw a fictitious winding corridor.
                local dx,dy=leg.goal.x-leg.origin.x,leg.origin.y-leg.goal.y
                local scale=min((contentW-20)/max(1,math.abs(dx)),(contentH-20)/max(1,math.abs(dy)))
                local ax,ay,bx,by=cx-dx*scale/2,cy-dy*scale/2,cx+dx*scale/2,cy+dy*scale/2
                C.line(ax,ay,bx,by,13,1,true)
                C.dot(ax,ay,3,3);C.dot(bx,by,3,4)
            else
                C.dot(cx,cy,5,7)
                label(C,cx-12,cy-4,'...',1,9,3)
            end
        end
        local status=leg.completed and 'COMPLETE' or leg.source=='arrival' and 'ARRIVAL' or
            current and leg.source=='mesh' and 'CURRENT LEG' or leg.source=='offline' and 'CACHED ROUTE' or leg.source=='preview' and 'MESH PREVIEW' or
            leg.previewFailed and (leg.origin and leg.goal and 'ESTIMATE ONLY' or 'PATH UNKNOWN') or 'AWAITING PATH'
        if gameMode then status=game and (leg.completed and "MAP - COMPLETE" or current and "MAP - CURRENT" or "MAP - PLANNED") or ("MESH - "..status) end
        label(C,x+7,y+cardH-footH+4,status,scale,leg.completed and 3 or current and 2 or 9,floor((cardW-14)/(scale*6)))
        return {pixels=C.bytes(),box=box,game=isGame}
    end
    for _,p in ipairs(positions) do
        local i,x,y=p.i,p.x,p.y
        local leg=legs[i]
        -- An unchanged future card remains valid across revisions. Current
        -- and completed cards have distinct styles; a new tile is a new key.
        local key=table.concat({mode,cardW,cardH,i,leg.zone,tostring(leg.map),
            tostring(leg.source),tostring(leg.completed),tostring(i==view.index),
            tostring(leg.previewFailed),tostring(leg.origin and leg.origin.x),tostring(leg.origin and leg.origin.y),
            tostring(leg.goal and leg.goal.x),tostring(leg.goal and leg.goal.y)},':')
        local card=cardCache and cardCache.get(key,view.id,leg.map)
        if not card then
            card=drawCard(i)
            if cardCache then cardCache.put(key,view.id,leg.map,card) end
        end
        C.copy(card.pixels,x,y,cardW,cardH)
        if card.box then
            local box={}
            for k,v in pairs(card.box) do box[k]=v end
            box.x=box.x+x;box.y=box.y+y
            map.boxes[i]=box
        end
        if card.game then map.gameCount=map.gameCount+1 end
        pause()
    end
    local data=bmp(map,pause,C.bgrRows())
    map.pixels=nil
    return map,data
end
function M.open(dir,ensure,provider)
    local generation=0
    -- Bounded LRU of completed cards. Strong tile references avoid reuse
    -- if Lua recycles the address; no mesh references are retained.
    local cards,bytes,serial,journeyId={},0,0,nil
    local cardCache={}
    local function selectJourney(id)
        if journeyId~=id then cards={};bytes=0;journeyId=id end
    end
    function cardCache.get(key,id,tile)
        selectJourney(id)
        local e=cards[key]
        if e and e.tile==tile then serial=serial+1;e.age=serial;return e.card end
    end
    function cardCache.put(key,id,tile,card)
        selectJourney(id)
        local size=#card.pixels
        if size>4*1024*1024 then return end
        if cards[key] then bytes=bytes-#cards[key].card.pixels;cards[key]=nil end
        while bytes+size>4*1024*1024 do
            local oldest,age
            for k,e in pairs(cards) do if not age or e.age<age then oldest,age=k,e.age end end
            if not oldest then break end
            bytes=bytes-#cards[oldest].card.pixels;cards[oldest]=nil
        end
        serial=serial+1;cards[key]={card=card,tile=tile,age=serial};bytes=bytes+size
    end
    local function render(view,mode,name,pause,slot,pathOverride)
        if not ensure(dir) then return end
        local map,data=M.atlas(view,mode,name,pause,provider,cardCache)
        if not map then return end
        generation=generation+1
        local path=pathOverride or (dir..('journey-atlas-%d.bmp'):format(slot or (generation-1)%4+1))
        local f=io.open(path,'wb');if not f then return end
        local ok=f:write(data);local closed=f:close()
        if not ok or not closed then return end
        map.path=path;map.generation=generation
        return map
    end
    return render,function()cards={};bytes=0;journeyId=nil end
end
return M
