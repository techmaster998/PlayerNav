-- Original, low-resolution route schematic from the user's baked mesh.
-- One BMP texture per plan; no external map images or native libraries.
local M={}
local W,H=160,80
local function pack(n,count)
    local s={}
    for i=1,count do s[i]=string.char(n%256);n=math.floor(n/256) end
    return table.concat(s)
end
local colors={
    [0]=string.char(43,29,19), -- BGR background
    [1]=string.char(73,57,40), -- mesh
    [2]=string.char(255,209,103), -- route
    [3]=string.char(156,225,111), -- start
    [4]=string.char(85,181,255), -- destination
}
function M.project(map,p)
    if not p or not p.x or not p.y then return end
    local x=(p.x-map.minX)/(map.maxX-map.minX)
    local y=(map.maxY-p.y)/(map.maxY-map.minY)
    if x<0 or x>1 or y<0 or y>1 then return end
    return x,y
end
function M.build(nav,mesh,route,origin,pause)
    if not origin or not route or #route==0 then return end
    local minX,maxX,minY,maxY=origin.x,origin.x,origin.y,origin.y
    for _,p in ipairs(route) do
        minX,maxX=math.min(minX,p.x),math.max(maxX,p.x)
        minY,maxY=math.min(minY,p.y),math.max(maxY,p.y)
    end
    local scale=math.min((W-12)/math.max(1,maxX-minX),(H-12)/math.max(1,maxY-minY),4)
    local cx,cy=(minX+maxX)*.5,(minY+maxY)*.5
    local map={width=W,height=H,minX=cx-W/(2*scale),maxX=cx+W/(2*scale),
        minY=cy-H/(2*scale),maxY=cy+H/(2*scale)}
    local pixels={}
    local function xy(p) return (p.x-map.minX)*scale,(map.maxY-p.y)*scale end
    local function set(x,y,c)
        if x>=0 and x<W and y>=0 and y<H then pixels[y*W+x]=c end
    end
    -- Scan-convert convex coarse polygons onto the tiny raster. The
    -- projection is a schematic, not a game-map asset or a floor detector.
    local function polygon(vertices)
        local points={}
        local top,bottom=math.huge,-math.huge
        for i,v in ipairs(vertices) do
            local x,y=xy(v);points[i]={x=x,y=y}
            top=math.min(top,y);bottom=math.max(bottom,y)
        end
        local low,high=math.max(0,math.floor(top)),math.min(H-1,math.floor(bottom))
        for y=low,high do
            local left,right=math.huge,-math.huge
            local py=y+.5
            for i,a in ipairs(points) do
                local b=points[i%#points+1]
                if (a.y<=py and b.y>py) or (b.y<=py and a.y>py) then
                    local x=a.x+(b.x-a.x)*(py-a.y)/(b.y-a.y)
                    left=math.min(left,x);right=math.max(right,x)
                end
            end
            if left<=right then
                for x=math.max(0,math.floor(left)),math.min(W-1,math.floor(right)) do set(x,y,1) end
            end
        end
    end
    nav.map_polygons(mesh,map,route,polygon,pause)
    local function line(a,b)
        local ax,ay=xy(a);local bx,by=xy(b)
        local n=math.max(1,math.ceil(math.max(math.abs(bx-ax),math.abs(by-ay))))
        for i=0,n do
            local x=math.floor(ax+(bx-ax)*i/n+.5)
            local y=math.floor(ay+(by-ay)*i/n+.5)
            set(x,y,2);set(x+1,y,2);set(x,y+1,2)
        end
    end
    local prev=origin
    for i=#route,1,-1 do
        line(prev,route[i]);prev=route[i]
        if i%32==0 then pause() end
    end
    local function dot(p,c)
        local x,y=xy(p);x,y=math.floor(x+.5),math.floor(y+.5)
        for dy=-2,2 do for dx=-2,2 do if dx*dx+dy*dy<=5 then set(x+dx,y+dy,c) end end end
    end
    dot(origin,3);dot(route[1],4)
    -- 24-bit BI_RGB BMP: width is a multiple of four, rows bottom-up.
    local size=W*H*3
    local header='BM'..pack(size+54,4)..pack(0,4)..pack(54,4)..pack(40,4)..
        pack(W,4)..pack(H,4)..pack(1,2)..pack(24,2)..pack(0,4)..pack(size,4)..
        pack(0,4)..pack(0,4)..pack(0,4)..pack(0,4)
    local rows={header}
    for y=H-1,0,-1 do
        local row={}
        for x=0,W-1 do row[#row+1]=colors[pixels[y*W+x] or 0] end
        rows[#rows+1]=table.concat(row)
        if y%16==0 then pause() end
    end
    return map,table.concat(rows)
end
function M.open(dir,ensure)
    local generation=0
    return function(nav,mesh,route,origin,pause)
        if not ensure(dir) then return end
        local map,data=M.build(nav,mesh,route,origin,pause)
        if not map then return end
        -- Bounded cache; changing names avoids stale texture reuse.
        generation=generation+1
        local slot=(generation-1)%8+1
        local path=dir..('journey-map-%d.bmp'):format(slot)
        local f=io.open(path,'wb')
        if not f then return end
        local ok=f:write(data);local closed=f:close()
        if not ok or not closed then return end
        map.path=path;map.generation=generation
        return map
    end
end
return M
