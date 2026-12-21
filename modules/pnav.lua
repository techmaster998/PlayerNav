-- PlayerNavManager PNAV v1/v2. Keep topology packed and index only the current zone.
-- Pure Lua 5.1: no native modules or string.unpack required.
local M={}
local byte,abs,sqrt=string.byte,math.abs,math.sqrt
local function u16(s,i)
    local a,b=byte(s,i,i+1)
    return a+b*256
end
local function float(s,i)
    local a,b,c,d=byte(s,i,i+3)
    local e=(d%128)*2+math.floor(c/128)
    local m=a+b*256+(c%128)*65536
    if e==255 then error('Non-finite vertex.',0) end
    local v=e==0 and m*2^-149 or (8388608+m)*2^(e-150)
    if v>200000 then error('Invalid vertex bounds.',0) end
    return d>=128 and -v or v
end
local function check(ok)
    if not ok then error('Invalid PNAV data. Re-export the zone.',0) end
end
local moduleDir=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or 'modules/'
local detail=assert(loadfile(moduleDir..'pnav_detail.lua'))()
local codec=assert(loadfile(moduleDir..'pnav_codec.lua'))()
local gateRoutes=assert(loadfile(moduleDir..'gate_routes.lua'))()
local terrainFactory=assert(loadfile(moduleDir..'terrain_avoid.lua'))()
local terrain=terrainFactory.open()
function M.configure_terrain(path) terrain=terrainFactory.open(path) end
function M.route_blocked(hash,route,pause) return terrain.blocked(hash,route,pause) end
local function terrain_avoid(g,pause,avoid)
    if terrain.has_size(#g.data) then return terrain.edges(#g.data,M.route_hash(g,pause),avoid) end
    return avoid
end
M.read_payload=codec.read
M.is_compressed=codec.compressed
local recent,age={},0
function M.clear_cache() recent={};age=0;codec.clear_cache() end
local function corner(g,i,k) return u16(g.data,g.offset[i]+1+2*k) end
local function link(g,i,k)
    local p=g.offset[i]
    return u16(g.data,p+1+2*(byte(g.data,p)+k))
end
function M.load(path,pause,preloaded,stage)
    local s=codec.read(path,pause,stage)
    if not s then return nil end
    age=age+1
    if preloaded and preloaded.data==s then return preloaded end
    local saved=recent[path]
    if saved and saved.mesh.data==s then saved.age=age;return saved.mesh end
    recent[path]=nil
    check(s and #s>=10 and #s<=64000000 and s:sub(1,4)=='PNAV')
    local version=u16(s,5)
    check(version==2 or (version==1 and #s<=2000000))
    local nv,np=u16(s,7),u16(s,9)
    check(nv>=3 and np>0 and #s>=10+12*nv+13*np)
    local x,y,z,ox,oy,oz,offset={},{},{},{},{},{},{}
    local g={data=s,x=x,y=y,z=z,cx=ox,cy=oy,cz=oz,offset=offset,count=np,version=version}
    local xmin,xmax,ymin,ymax={},{},{},{}
    g.xmin,g.xmax,g.ymin,g.ymax=xmin,xmax,ymin,ymax
    -- Small spatial buckets make gate sampling and floor probes local.
    -- Oversized polygons stay in a separate list; cap total references.
    local grid,large,refs={}, {},0
    local p=11
    if stage then stage("vertices") end
    for i=0,nv-1 do
        x[i],y[i],z[i]=float(s,p),float(s,p+4),float(s,p+8)
        p=p+12
        if i%32==0 then pause() end
    end
    if stage then stage("polygons") end
    for i=0,np-1 do
        offset[i]=p
        local n=byte(s,p)
        check(n and n>=3 and n<=6 and p+4*n<=#s)
        local a,b,c=0,0,0
        local left,right,bottom,top=math.huge,-math.huge,math.huge,-math.huge
        for k=0,n-1 do
            local j=corner(g,i,k)
            local adj=link(g,i,k)
            check(j<nv and (adj==65535 or (adj<np and adj~=i)))
            if x[j]<left then left=x[j] end
            if x[j]>right then right=x[j] end
            if y[j]<bottom then bottom=y[j] end
            if y[j]>top then top=y[j] end
            a,b,c=a+x[j],b+y[j],c+z[j]
        end
        xmin[i],xmax[i],ymin[i],ymax[i]=left-.001,right+.001,bottom-.001,top+.001
        if grid then
            local a,b,c,d=math.floor(xmin[i]/32),math.floor(xmax[i]/32),math.floor(ymin[i]/32),math.floor(ymax[i]/32)
            local n=(b-a+1)*(d-c+1)
            if n>64 then large[#large+1]=i
            elseif refs+n>250000 then grid=nil;large=nil
            else
                refs=refs+n
                for u=a,b do for v=c,d do
                    local key=u*65536+v
                    local cell=grid[key]
                    if not cell then cell={};grid[key]=cell end
                    cell[#cell+1]=i
                end end
            end
        end
        ox[i],oy[i],oz[i]=a/n,b/n,c/n
        p=p+4*n+1
        if i%32==0 then pause() end
    end
    if version==2 then
        if stage then stage("detail") end
        p=detail.load(g,p,u16,float,check,pause)
    end
    check(p==#s+1)
    g.grid,g.large=grid,large
    if stage then stage("cache") end
    -- Keep only two fully indexed meshes under explicit byte/polygon caps.
    -- The active zone's owner may still hold its mesh independently.
    if #s<=8000000 and np<=40000 then
        local bytes,polys,n=0,0,0
        for _,e in pairs(recent) do bytes=bytes+#e.mesh.data;polys=polys+e.mesh.count;n=n+1 end
        while bytes+#s>8000000 or polys+np>40000 or n>=2 do
            local key,oldest
            for k,e in pairs(recent) do if not oldest or e.age<oldest then key,oldest=k,e.age end end
            if not key then break end
            bytes=bytes-#recent[key].mesh.data;polys=polys-recent[key].mesh.count;n=n-1;recent[key]=nil
        end
        recent[path]={mesh=g,age=age}
    end
    return g
end

-- Barycentric height lookup distinguishes overlapping floors. A point outside
-- the baked surface is rejected instead of snapping through a wall.
local function height(g,i,x,y,cached)
    if g.detail then
        if cached then return detail.cached_height(g,i,x,y,float) end
        return detail.height(g,i,x,y,float)
    end
    local a=corner(g,i,0)
    local dx,dy=x-g.x[a],y-g.y[a]
    for k=2,byte(g.data,g.offset[i])-1 do
        local b,c=corner(g,i,k-1),corner(g,i,k)
        local ux,uy=g.x[b]-g.x[a],g.y[b]-g.y[a]
        local vx,vy=g.x[c]-g.x[a],g.y[c]-g.y[a]
        local det=ux*vy-uy*vx
        if abs(det)>1e-7 then
            local t,r=(dx*vy-dy*vx)/det,(ux*dy-uy*dx)/det
            if t>=-.00001 and r>=-.00001 and t+r<=1.00001 then
                return g.z[a]+t*(g.z[b]-g.z[a])+r*(g.z[c]-g.z[a])
            end
        end
    end
end
-- Iteration preserves lowest polygon ID on equal-height ties. The
-- boundary query covers every intersecting cell, including off-edge starts.
local function candidates(g,x,y,r)
    if not g.grid then
        local i=-1
        return function() i=i+1;if i<g.count then return i end end
    end
    local a,b,c,d=math.floor((x-r)/32),math.floor((x+r)/32),math.floor((y-r)/32),math.floor((y+r)/32)
    if a==b and c==d then
        local cell,large=g.grid[a*65536+c] or {},g.large
        local i,j=1,1
        return function()
            local p,q=cell[i],large[j]
            if p and (not q or p<q) then i=i+1;return p end
            if q then j=j+1;return q end
        end
    end
    local seen,list={},{}
    for u=a,b do for v=c,d do
        for _,i in ipairs(g.grid[u*65536+v] or {}) do
            if not seen[i] then seen[i]=true;list[#list+1]=i end
        end
    end end
    for _,i in ipairs(g.large) do list[#list+1]=i end
    table.sort(list)
    local i=0;return function()i=i+1;return list[i]end
end
-- Keep the closest height even on a miss for in-game diagnostics.
function M.probe(g,m,pause)
    local hit={delta=math.huge,options={}}
    local x,y=m.x,m.y
    for i in candidates(g,x,y,0) do
        if x>=g.xmin[i] and x<=g.xmax[i] and y>=g.ymin[i] and y<=g.ymax[i] then
            local h=height(g,i,x,y)
            if h then
                local d=abs(h-m.z)
                if d<hit.delta then hit.delta,hit.z,hit.nearest=d,h,i end
                if d<1.25 then hit.options[i]=h end
            end
        end
        if i%256==0 then pause() end
    end
    if hit.delta<1.25 then hit.id=hit.nearest end
    return hit
end
-- Clearance erosion can leave a standing player just outside a
-- corner. Require a unique nearby boundary and a small vertical difference.
local function boundary(g,m,pause,goal)
    local hit=M.probe(g,m,pause)
    if hit.nearest then return hit end
    local limit=goal and .55 or .70
    local best=limit*limit
    local id,x,y,z
    for i in candidates(g,m.x,m.y,limit) do
        if m.x>=g.xmin[i]-limit and m.x<=g.xmax[i]+limit and
           m.y>=g.ymin[i]-limit and m.y<=g.ymax[i]+limit then
            local n=byte(g.data,g.offset[i])
            for k=0,n-1 do
                if link(g,i,k)==65535 then
                    local a,b=corner(g,i,k),corner(g,i,(k+1)%n)
                    local u,v=g.x[b]-g.x[a],g.y[b]-g.y[a]
                    local len=u*u+v*v
                    if len>1e-8 then
                        local t=math.max(0,math.min(1,((m.x-g.x[a])*u+(m.y-g.y[a])*v)/len))
                        local px,py,pz=g.x[a]+t*u,g.y[a]+t*v,g.z[a]+t*(g.z[b]-g.z[a])
                        if g.detail then pz=height(g,i,px,py) end
                        local d=(px-m.x)^2+(py-m.y)^2
                        if pz and d<=limit*limit and abs(pz-m.z)<=.45 then
                            if id and id~=i then return hit end
                            if d<=best then best,id,x,y,z=d,i,px,py,pz end
                        end
                    end
                end
            end
        end
        if i%256==0 then pause() end
    end
    if not id then return hit end
    local dx,dy=g.cx[id]-x,g.cy[id]-y
    local t=math.min(1,(goal and .025 or (best>.3025 and 1.1 or .5))/math.max(.001,sqrt(dx*dx+dy*dy)))
    local ex,ey=x+t*dx,y+t*dy
    local h=height(g,id,ex,ey)
    if not h or abs(h-m.z)>.6 then return hit end
    if goal then
        return {id=id,nearest=id,z=h,delta=abs(h-m.z),options={[id]=h},
            approach={x=ex,y=ey,z=h,gap=sqrt(best)}}
    end
    return {id=id,nearest=id,z=z,delta=abs(z-m.z),options={[id]=z},
        entry={x=ex,y=ey,poly=id,gap=sqrt(best),origin=m}}
end
function M.start(g,m,pause) return boundary(g,m,pause,false) end
function M.goal(g,m,pause) return boundary(g,m,pause,true) end
function M.locate(g,m,pause)
    return M.probe(g,m,pause).id
end

-- Lazily label islands only when a route needs them. Never add new links.
local function island(g,id,pause)
    g.regions=g.regions or {}
    g.sizes=g.sizes or {}
    local regions=g.regions
    if regions[id] then return regions[id] end
    local q={id}
    local seen={[id]=true}
    local n,root=1,id
    while n<=#q do
        local i=q[n]
        if i<root then root=i end
        for k=0,byte(g.data,g.offset[i])-1 do
            local j=link(g,i,k)
            if j~=65535 and not seen[j] then
                seen[j]=true
                q[#q+1]=j
            end
        end
        if n%128==0 then pause() end
        n=n+1
    end
    -- Publish only completed searches. A cancelled coroutine must not
    -- leave a partial region cached for the next route.
    for _,i in ipairs(q) do regions[i]=root end
    g.sizes[root]=#q
    return root
end
function M.report(g,label,m,hit,pause)
    local pos=('%s %.2f %.2f %.2f | '):format(label,m.x,m.y,m.z)
    if not hit.nearest then return pos..'no coverage at XY' end
    local r=island(g,hit.nearest,pause)
    return pos..('mesh Z %.2f | poly %d | region %d (%d) | v%d | delta %.2f'):format(hit.z,hit.nearest,r,g.sizes[r],g.version,hit.delta)
end
-- Compact sets for cross-zone planning. Use the same floor tolerance as
-- pair(), and discard the full mesh after indexing candidate gates.
function M.region_set(g,hit,pause)
    local out={}
    if not hit or hit.id==nil then return out end
    out[island(g,hit.id,pause)]=true
    for i,z in pairs(hit.options or {}) do
        if abs(z-hit.z)<=.10001 then out[island(g,i,pause)]=true end
    end
    return out
end
-- At shared boundaries allow only a coincident floor within one vertical cell.
function M.pair(g,a,b,pause)
    if not a.id or not b.id then return end
    if a.id==b.id then return a.id,b.id end
    if island(g,a.id,pause)==island(g,b.id,pause) then return a.id,b.id end
    local goals={}
    for i,z in pairs(b.options) do
        if abs(z-b.z)<=.10001 then
            local r=island(g,i,pause)
            if not goals[r] or i==b.id then goals[r]=i end
        end
    end
    local start,goal
    for i,z in pairs(a.options) do
        if abs(z-a.z)<=.10001 then
            local j=goals[island(g,i,pause)]
            if j and (not start or i==a.id) then start,goal=i,j end
        end
    end
    return start,goal
end
local function length(x,y,z) return sqrt(x*x+y*y+z*z) end
local function portal(g,i,k)
    local a=corner(g,i,k)
    local b=corner(g,i,(k+1)%byte(g.data,g.offset[i]))
    local x,y=(g.x[a]+g.x[b])*.5,(g.y[a]+g.y[b])*.5
    local z=(g.z[a]+g.z[b])*.5
    if g.detail then z=height(g,i,x,y) or z end
    return x,y,z
end
-- Same centroid/portal costs as Manager. Binary min-heap with lazy duplicates.
function M.plan(g,start,goal,target,pause,avoid)
    avoid=terrain_avoid(g,pause,avoid)
    local ids,keys,closed,cost,parent,edge={},{},{},{[start]=0},{},{}
    local function push(id,key)
        local j=#ids+1
        while j>1 do
            local i=math.floor(j/2)
            if keys[i]<=key then break end
            ids[j],keys[j]=ids[i],keys[i]
            j=i
        end
        ids[j],keys[j]=id,key
    end
    local function pop()
        local n=#ids
        local id,last,key=ids[1],ids[n],keys[n]
        ids[n],keys[n]=nil,nil
        if n==1 then return id end
        local i=1
        while 2*i<n do
            local j=i*2
            if j+1<n and keys[j+1]<keys[j] then j=j+1 end
            if key<=keys[j] then break end
            ids[i],keys[i]=ids[j],keys[j]
            i=j
        end
        ids[i],keys[i]=last,key
        return id
    end
    local x,y,z=g.cx,g.cy,g.cz
    push(start,0)
    while #ids>0 do
        local i=pop()
        if i==goal then
            local route={{x=target.x,y=target.y,z=target.z,poly=goal}}
            while i~=start do
                local from,k=parent[i],edge[i]
                local a,b,c=portal(g,from,k)
                local valid=false
                local n=byte(g.data,g.offset[i])
                for j=0,n-1 do
                    if link(g,i,j)==from and corner(g,i,j)==corner(g,from,(k+1)%byte(g.data,g.offset[from]))
                        and corner(g,i,(j+1)%n)==corner(g,from,k) then valid=true; break end
                end
                check(valid)
                route[#route+1]={x=a,y=b,z=c,poly=from}
                i=from
                if #route%64==0 then pause() end
            end
            return route
        end
        if not closed[i] then
            closed[i]=true
            for k=0,byte(g.data,g.offset[i])-1 do
                local j=link(g,i,k)
                if j~=65535 and not closed[j] and not (avoid and avoid[i] and avoid[i][j]) then
                    local a,b,c=portal(g,i,k)
                    local v=cost[i]+length(x[i]-a,y[i]-b,z[i]-c)+length(x[j]-a,y[j]-b,z[j]-c)
                    if not cost[j] or v<cost[j] then
                        cost[j],parent[j],edge[j]=v,i,k
                        push(j,v+length(x[j]-x[goal],y[j]-y[goal],z[j]-z[goal]))
                    end
                end
            end
        end
        pause()
    end
end
-- Reconstruct a stored corridor from the current mesh, not from the
-- serialized waypoint coordinates. A mismatched arrival, missing link,
-- or changed payload returns nil and the caller runs normal live A*.
function M.route_hash(g,pause)
    if not g.routeFingerprint then g.routeFingerprint=gateRoutes.fingerprint(g.data,pause) end
    return g.routeFingerprint
end
local function validPoly(g,id)
    return type(id)=='number' and id%1==0 and id>=0 and id<g.count
end
local function reciprocal(g,from,to)
    if not validPoly(g,from) or not validPoly(g,to) then return end
    local n=byte(g.data,g.offset[from])
    for k=0,n-1 do
        if link(g,from,k)==to then
            local a,b=corner(g,from,k),corner(g,from,(k+1)%n)
            local nn=byte(g.data,g.offset[to])
            for j=0,nn-1 do
                if link(g,to,j)==from and corner(g,to,j)==b and corner(g,to,(j+1)%nn)==a then
                    return k
                end
            end
        end
    end
end
-- Cheap positive connectivity proof for the short zone trigger segment.
-- A miss is inconclusive; the caller retains the full region fallback.
function M.near_connected(g,from,to,pause)
    if not validPoly(g,from) or not validPoly(g,to) then return false end
    if from==to then return true end
    local q,seen={from},{[from]=true}
    local i=1
    while i<=#q and i<=32 do
        local at=q[i]
        for k=0,byte(g.data,g.offset[at])-1 do
            local other=link(g,at,k)
            if other~=65535 and not seen[other] and reciprocal(g,at,other) then
                if other==to then return true end
                seen[other]=true;q[#q+1]=other
            end
        end
        i=i+1;if i%8==0 then pause() end
    end
    return false
end
local function rebuild(g,start,goal,target,cached,pause,avoid,last)
    local stored=cached and cached.route
    if not stored or not last or last<1 or not validPoly(g,start) or not validPoly(g,goal)
        or stored[last].poly~=start or stored[1].poly~=goal then return end
    if (target.x-stored[1].x)^2+(target.y-stored[1].y)^2>.001 or math.abs(target.z-stored[1].z)>=1.25 then return end
    if M.route_hash(g,pause)~=cached.hash then return end
    local route={{x=target.x,y=target.y,z=target.z,poly=goal}}
    local seen={[goal]=true}
    for i=2,last do
        local from,to=stored[i].poly,stored[i-1].poly
        if not validPoly(g,from) or seen[from] or (avoid and avoid[from] and avoid[from][to]) then return end
        seen[from]=true
        local k=reciprocal(g,from,to)
        if not k then return end
        local x,y,z=portal(g,from,k)
        route[#route+1]={x=x,y=y,z=z,poly=from}
        if i%64==0 then pause() end
    end
    return route
end
function M.cached_plan(g,start,goal,target,cached,pause,avoid)
    return rebuild(g,start,goal,target,cached,pause,terrain_avoid(g,pause,avoid),cached and cached.route and #cached.route)
end
-- Resume against the actual primary floor hits. A later polygon on the
-- same stored corridor needs only its suffix. A neighboring arrival may
-- join through one genuine portal near the planned start; anything else
-- falls back to normal live A*. Never move along serialized coordinates.
function M.resume_cached(g,a,b,target,cached,pause,avoid)
    local stored=cached and cached.route
    if not stored or #stored==0 then return nil,'missing' end
    if not a or not b or not validPoly(g,a.id) or not validPoly(g,b.id) then return nil,'floor' end
    if stored[1].poly~=b.id or (target.x-stored[1].x)^2+(target.y-stored[1].y)^2>.001
        or math.abs(target.z-stored[1].z)>=1.25 then return nil,'goal' end
    if M.route_hash(g,pause)~=cached.hash then return nil,'fingerprint' end
    avoid=terrain_avoid(g,pause,avoid)
    for i=#stored,1,-1 do
        if stored[i].poly==a.id then
            local route=rebuild(g,a.id,b.id,target,cached,pause,avoid,i)
            if route then return route,i==#stored and 'exact' or 'suffix' end
            return nil,'invalid-corridor'
        end
        if i%64==0 then pause() end
    end
    -- Check only the first eight planned polygons, not the entire mesh.
    for i=#stored,math.max(1,#stored-7),-1 do
        local join=stored[i].poly
        if not (avoid and avoid[a.id] and avoid[a.id][join]) then
            local k=reciprocal(g,a.id,join)
            if k then
                local route=rebuild(g,join,b.id,target,cached,pause,avoid,i)
                if route then
                    local x,y,z=portal(g,a.id,k)
                    route[#route+1]={x=x,y=y,z=z,poly=a.id}
                    return route,'adjacent'
                end
            end
        end
    end
    return nil,'arrival'
end
-- A short lookahead may cross two adjacent portals without following
-- their midpoints. Convex coarse polygons guarantee the XY corridor when
-- the segment crosses the actual shared edges in order; detailed heights
-- must also agree throughout the segment. No arbitrary polygon skipping.
function M.shortcut(g,m,from,via,to,target)
    local startZ=height(g,from,m.x,m.y,true)
    if not startZ or abs(startZ-m.z)>=1.25 then return end
    local ux,uy=g.cx[to]-target.x,g.cy[to]-target.y
    local scale=math.min(1,.6/math.max(.001,sqrt(ux*ux+uy*uy)))
    local x,y=target.x+ux*scale,target.y+uy*scale
    local dx,dy=x-m.x,y-m.y
    local d=sqrt(dx*dx+dy*dy)
    if d<.15 or d>3 then return end
    local function crossing(a,b)
        local n=byte(g.data,g.offset[a])
        for k=0,n-1 do
            if link(g,a,k)==b then
                local i,j=corner(g,a,k),corner(g,a,(k+1)%n)
                local sx,sy=g.x[j]-g.x[i],g.y[j]-g.y[i]
                local px,py=g.x[i]-m.x,g.y[i]-m.y
                local det=dx*sy-dy*sx
                if abs(det)<1e-7 then return end
                local t=(px*sy-py*sx)/det
                local u=(px*dy-py*dx)/det
                if t>0 and t<1 and u>.01 and u<.99 then return t end
                return
            end
        end
    end
    local t1,t2=crossing(from,via),crossing(via,to)
    if not t1 or not t2 or t2<=t1 then return end
    local z=startZ
    local function segment(poly,a,b)
        local n=math.max(1,math.ceil((b-a)*d/.15))
        for k=0,n do
            local t=a+(b-a)*k/n
            local h=height(g,poly,m.x+t*dx,m.y+t*dy,true)
            if not h or abs(h-z)>.45 then return false end
            z=h
        end
        return true
    end
    if not segment(from,0,t1) or not segment(via,t1,t2) or not segment(to,t2,1) then return end
    return {x=x,y=y,z=z,poly=from}
end
-- Directed shared-edge geometry; the reciprocal edge must have exactly
-- the same two vertices reversed. Used both for smoothing and safe rejoining.
local function shared(g,a,b)
    if a==nil or b==nil or not g.offset[a] or not g.offset[b] then return end
    local n=byte(g.data,g.offset[a])
    local other=byte(g.data,g.offset[b])
    for k=0,n-1 do
        if link(g,a,k)==b then
            local i,j=corner(g,a,k),corner(g,a,(k+1)%n)
            for h=0,other-1 do
                if link(g,b,h)==a and corner(g,b,h)==j and corner(g,b,(h+1)%other)==i then
                    return i,j
                end
            end
        end
    end
end
-- Exact shared edge proximity and layer agreement for an *observed*
-- position. This does not certify a shortcut or issue a movement command.
function M.near_portal(g,a,b,m,radius)
    local i,j=shared(g,a,b)
    if not i then return false end
    local sx,sy=g.x[j]-g.x[i],g.y[j]-g.y[i]
    local len=sx*sx+sy*sy
    if len<1e-8 then return false end
    local t=math.max(0,math.min(1,((m.x-g.x[i])*sx+(m.y-g.y[i])*sy)/len))
    local function valid(f)
        local x,y=g.x[i]+f*sx,g.y[i]+f*sy
        if (m.x-x)^2+(m.y-y)^2>radius^2 then return false end
        local za,zb=height(g,a,x,y,true),height(g,b,x,y,true)
        return za and zb and abs(za-zb)<=.45 and abs(m.z-zb)<1.25
    end
    if valid(t) then return true end
    -- A coarse edge can contain a hole in the detail surface. Test nearby
    -- points on the *same reciprocal edge*, never another floor or edge.
    -- The observed destination still needs an exact full-mesh floor match.
    local step=.25/sqrt(len)
    for k=1,math.min(10,math.ceil(radius/.25)) do
        if t-k*step>=0 and valid(t-k*step) then return true end
        if t+k*step<=1 and valid(t+k*step) then return true end
    end
    return false
end
function M.neighbor(g,a,b,m) return M.near_portal(g,a,b,m,1.5) end
function M.reciprocal(g,a,b) return shared(g,a,b)~=nil end
-- Horizontal distance to the exact reciprocal portal; diagnostic only.
function M.portal_distance(g,a,b,m)
    local i,j=shared(g,a,b)
    if not i then return end
    local sx,sy=g.x[j]-g.x[i],g.y[j]-g.y[i]
    local len=sx*sx+sy*sy
    if len<1e-8 then return end
    local t=math.max(0,math.min(1,((m.x-g.x[i])*sx+(m.y-g.y[i])*sy)/len))
    return sqrt((m.x-g.x[i]-t*sx)^2+(m.y-g.y[i]-t*sy)^2)
end
function M.remember_terrain(g,from,to,pause)
    if not M.reciprocal(g,from,to) then return false end
    return terrain.remember(#g.data,M.route_hash(g,pause),from,to)
end
-- Check the full straight segment through the ordered route corridor.
-- Crossing each real reciprocal portal in sequence prevents wall cutting;
-- sample detail heights in each polygon as well, including both portal sides.
-- The lookahead is capped at 6 portals/12 yalms and avoids edge endpoints.
local function smooth_line(g,m,route,k,p,geometryOnly)
    local n=#route
    if k>=n or n-k>10 then return end
    local dx,dy=p.x-m.x,p.y-m.y
    local dist=sqrt(dx*dx+dy*dy)
    if dist<.15 or dist>18 then return end
    local times={}
    local last=0
    for h=n,k+1,-1 do
        local a,b=route[h].poly,route[h-1].poly
        local i,j=shared(g,a,b)
        if not i then return end
        local sx,sy=g.x[j]-g.x[i],g.y[j]-g.y[i]
        local det=dx*sy-dy*sx
        if abs(det)<1e-7 then return end
        local px,py=g.x[i]-m.x,g.y[i]-m.y
        local t,u=(px*sy-py*sx)/det,(px*dy-py*dx)/det
        local margin=math.max(.01,math.min(.10,.10/math.max(.001,sqrt(sx*sx+sy*sy))))
        if t<=last+1e-6 or t>=1 or u<=margin or u>=1-margin then return end
        times[h]=t;last=t
    end
    local z=height(g,route[n].poly,m.x,m.y,true)
    if not z or abs(z-m.z)>=1.25 then return end
    if geometryOnly then return true end
    last=0
    for h=n,k,-1 do
        local t=times[h] or 1
        local count=math.max(1,math.ceil((t-last)*dist/.25))
        for step=0,count do
            local f=last+(t-last)*step/count
            local heightAt=height(g,route[h].poly,m.x+dx*f,m.y+dy*f,true)
            if not heightAt or abs(heightAt-z)>.45 then return end
            z=heightAt
        end
        last=t
    end
    return z
end
-- A stalled long shortcut may be legal in the mesh but blocked by live
-- collision. Retry just the next reciprocal portal before rerouting.
-- Select a point inside its destination polygon and certify the entire
-- line using the same detail-height rules as normal smoothing.
function M.single_crossing(g,m,route)
    local n=#route
    if n<2 then return end
    local a,b=route[n].poly,route[n-1].poly
    local i,j=shared(g,a,b)
    if not i then return end
    for _,t in ipairs({.5,.35,.65,.2,.8}) do
        local x,y=g.x[i]+(g.x[j]-g.x[i])*t,g.y[i]+(g.y[j]-g.y[i])*t
        local dx,dy=g.cx[b]-x,g.cy[b]-y
        local factor=math.min(1,.45/math.max(.001,sqrt(dx*dx+dy*dy)))
        local p={x=x+dx*factor,y=y+dy*factor}
        local z=smooth_line(g,m,route,n-1,p)
        if z then p.z=z;p.poly=a;return p end
    end
end
function M.certify_crossing(g,m,route,p)
    if #route<2 then return end
    return smooth_line(g,m,route,#route-1,p)
end
function M.smooth(g,m,route,previous)
    local n=#route
    -- Retain a certified target while approaching it, rather than repeatedly
    -- choosing a different waypoint at each movement sample.
    if previous and previous.point and previous.index and previous.start>=n then
        local k=previous.index
        if k<n and n-k<=10 and route[k].poly==previous.to then
            local z=smooth_line(g,m,route,k,previous.point)
            if z then
                local p=previous.point
                return {x=p.x,y=p.y,z=z,poly=route[n].poly},k
            end
        end
    end
    local checked=0
    for k=math.max(1,n-10),n-1 do
        local entry=route[k+1]
        local id=route[k].poly
        local ux,uy=g.cx[id]-entry.x,g.cy[id]-entry.y
        local scale=math.min(1,.60/math.max(.001,sqrt(ux*ux+uy*uy)))
        local p={x=entry.x+ux*scale,y=entry.y+uy*scale}
        -- Aim straight at the final destination where genuinely visible,
        -- then try the interior point near the entry portal if it is not.
        if k==1 and (route[1].x-m.x)^2+(route[1].y-m.y)^2<=18^2 and
           smooth_line(g,m,route,k,route[1],true) then
            checked=checked+1
            local z=smooth_line(g,m,route,k,route[1])
            if z then return {x=route[1].x,y=route[1].y,z=z,poly=route[n].poly},k end
        end
        -- Aim farther through the target polygon towards its exit, rather
        -- than steering back towards the midpoint of every entry portal.
        if k>1 then
            local q=route[k]
            local ahead={x=entry.x+(q.x-entry.x)*.75,y=entry.y+(q.y-entry.y)*.75}
            if smooth_line(g,m,route,k,ahead,true) then
                checked=checked+1
                local z=smooth_line(g,m,route,k,ahead)
                if z then return {x=ahead.x,y=ahead.y,z=z,poly=route[n].poly},k end
            end
        end
        if checked>=2 then break end
        if smooth_line(g,m,route,k,p,true) then
            checked=checked+1
            local z=smooth_line(g,m,route,k,p)
            if z then return {x=p.x,y=p.y,z=z,poly=route[n].poly},k end
        end
        if checked>=2 then break end
    end
end
-- Read-only projected coarse mesh for the GUI's generated route map.
-- Restrict to the route island and viewport. No pathfinding or collision
-- decisions use this display data.
function M.map_polygons(g,bounds,route,visit,pause)
    -- Render just the planned corridor and its immediate mesh neighbors.
    -- Avoid a whole-zone raster scan on long trips or low-FPS clients.
    local ids,seen={},{}
    local function add(i)
        if i~=65535 and not seen[i] then seen[i]=true;ids[#ids+1]=i end
    end
    for n,p in ipairs(route) do
        local i=p.poly
        add(i)
        for k=0,byte(g.data,g.offset[i])-1 do add(link(g,i,k)) end
        if n%32==0 then pause() end
    end
    for k,i in ipairs(ids) do
        if g.xmax[i]>=bounds.minX and g.xmin[i]<=bounds.maxX and
            g.ymax[i]>=bounds.minY and g.ymin[i]<=bounds.maxY then
            local vertices={}
            for j=0,byte(g.data,g.offset[i])-1 do
                local v=corner(g,i,j)
                vertices[#vertices+1]={x=g.x[v],y=g.y[v]}
            end
            visit(vertices)
        end
        if k%32==0 then pause() end
    end
end
function M.inside(g,poly,m)
    if m.x<g.xmin[poly] or m.x>g.xmax[poly] or m.y<g.ymin[poly] or m.y>g.ymax[poly] then return false end
    local h=height(g,poly,m.x,m.y,true)
    return h and abs(h-m.z)<1.5
end
return M
