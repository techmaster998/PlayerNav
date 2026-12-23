local G={}
local floor,abs,sqrt=math.floor,math.abs,math.sqrt
local function key(i,j) return i*10000+j end
local dirs={{1,0},{-1,0},{0,1},{0,-1}}
function G.load(path)
 local f=io.open(path,'r'); if not f then return nil,'geometry file missing' end
 local x,y,s=f:read('*l'):match('([^ ]+) ([^ ]+) ([^ ]+)'); G.x,G.y,G.s=tonumber(x),tonumber(y),tonumber(s); G.cells={}
 for l in f:lines() do local i,j,z=l:match('(%d+) (%d+) ([%-%d.]+)'); if i then i,j,z=tonumber(i),tonumber(j),tonumber(z); G.cells[key(i,j)]={i=i,j=j,z=z,x=G.x+i*G.s,y=G.y+j*G.s} end end
 f:close(); return G
end
function G.cell(x,y) return G.cells[key(floor((x-G.x)/G.s+.5),floor((y-G.y)/G.s+.5))] end
function G.near(m,r)
 local i,j=floor((m.x-G.x)/G.s+.5),floor((m.y-G.y)/G.s+.5); local best,bd; local n=math.ceil(r/G.s)
 for a=i-n,i+n do for b=j-n,j+n do local c=G.cells[key(a,b)]; if c and abs(c.z-m.z)<1.25 then local d=(c.x-m.x)^2+(c.y-m.y)^2; if d<=r*r and (not bd or d<bd) then best,bd=c,d end end end end
 return best
end
function G.line(a,b)
 local d=sqrt((a.x-b.x)^2+(a.y-b.y)^2); local n=math.max(1,math.ceil(d/.2)); local prev=a.z
 for i=0,n do local t=i/n; local c=G.cell(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t); if not c or abs(c.z-prev)>.65 then return false end; prev=c.z end
 return abs(prev-b.z)<.8
end
-- Permit a short fringe around the conservative grid, but not gaps across it.
function G.motion(a,b)
 local d=sqrt((a.x-b.x)^2+(a.y-b.y)^2)
 local n=math.max(1,math.ceil(d/.25)); local prev=a.z
 for i=0,n do
  local t=i/n; local x,y=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t
  local c=G.cell(x,y)
  if not c or abs(c.z-prev)>.75 then c=G.near({x=x,y=y,z=prev},.8) end
  if not c or abs(c.z-prev)>.75 then return false end
  prev=c.z
 end
 return abs(prev-b.z)<.9
end
-- Entrance A: conservative exclusion on the outward side of the spawn.
-- The inward corridor runs toward decreasing Y here.
function G.exit_depth(c)
 if math.abs(c.x+81.5)>12 then return 0 end
 return math.max(0,c.y+130)
end
function G.exit_leg(a,b)
 local da,db=G.exit_depth(a),G.exit_depth(b)
 return db<=0 or (da>0 and db<da-0.001)
end
local function edge(a,b) return key(a.i,a.j)..':'..key(b.i,b.j) end
function G.block_leg(a,b,edges)
 edges[edge(a,b)]=true
 -- Block the first grid transition toward the obstruction, not the whole corridor.
 local dx,dy=b.i-a.i,b.j-a.j
 if dx~=0 then edges[edge(a,{i=a.i+(dx>0 and 1 or -1),j=a.j})]=true end
 if dy~=0 then edges[edge(a,{i=a.i,j=a.j+(dy>0 and 1 or -1)})]=true end
end
function G.denied(a,b,blocked,edges)
 if edges[edge(a,b)] or blocked[key(b.i,b.j)] then return true end
 local dx,dy=b.i-a.i,b.j-a.j
 if dx~=0 and edges[edge(a,{i=a.i+(dx>0 and 1 or -1),j=a.j})] then return true end
 if dy~=0 and edges[edge(a,{i=a.i,j=a.j+(dy>0 and 1 or -1)})] then return true end
 return false
end
function G.shortcut(a,b,blocked,edges)
 local d=sqrt((a.x-b.x)^2+(a.y-b.y)^2); local n=math.max(1,math.ceil(d/.15)); local prev=a
 for i=1,n do
  local t=i/n; local x,y=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t
  local c=G.cell(x,y)
  if not c or abs(c.z-prev.z)>.75 then c=G.near({x=x,y=y,z=prev.z},.8) end
  if not c or abs(c.z-prev.z)>.75 or G.denied(prev,c,blocked,edges) then return false end
  prev=c
 end
 return true
end
function G.escape(m,c,blocked,edges,used)
 used=used or {}
 local best,score
 for i=-10,10 do for j=-10,10 do
  local v=G.cells[key(c.i+i,c.j+j)]
  if v and not used[key(v.i,v.j)] then
   local d=sqrt((v.x-m.x)^2+(v.y-m.y)^2)
   if d>=2.5 and d<=5 and not G.denied(c,v,blocked,edges) and G.exit_leg(m,v) and G.motion(m,v) then
    local clearance=0
    for _,dir in ipairs(dirs) do if G.cells[key(v.i+dir[1],v.j+dir[2])] then clearance=clearance+1 end end
    local value=clearance-d*.2
    if not score or value>score then best,score=v,value end
   end
  end
 end end
 return best
end
function G.plan(start,target,visited,blocked,heading,edges,local_area)
 edges=edges or {}
 local q={start}; local head=1; local sk=key(start.i,start.j); local parents={[sk]=false}; local goal; local bestscore; local tk=target and key(target.i,target.j)
 while head<=#q and head<=100000 do
  local c=q[head]; head=head+1; local k=key(c.i,c.j)
  if tk and k==tk and G.exit_depth(c)==0 then goal=c; break end
  if not tk then
   local dx,dy=c.x-start.x,c.y-start.y
   local d=sqrt(dx*dx+dy*dy)
   if d>=(local_area and 4 or 12) and not visited[k] and G.exit_depth(c)==0 and (not local_area or (c.x-local_area.x)^2+(c.y-local_area.y)^2<=100) then
    local score=math.min(d,24)*.15
    if heading then score=score+4*(dx*heading.x+dy*heading.y)/d end
    -- Prefer cells surrounded by walkable floor, not fringe cells.
    for _,v in ipairs(dirs) do if G.cells[key(c.i+v[1]*2,c.j+v[2]*2)] then score=score+.5 end end
    if not bestscore or score>bestscore then goal,bestscore=c,score end
   end
   if head>12000 or (goal and d>25) then break end
  end
  for _,d in ipairs(dirs) do local nk=key(c.i+d[1],c.j+d[2]); local v=G.cells[nk]; if v and parents[nk]==nil and not G.denied(c,v,blocked,edges) and G.exit_leg(c,v) and abs(v.z-c.z)<=.55 then parents[nk]=c; q[#q+1]=v end end
 end
 if not goal then return nil end
 local rev={}; local c=goal; while c do rev[#rev+1]=c; c=parents[key(c.i,c.j)] end
 local raw={}; for i=#rev,1,-1 do raw[#raw+1]=rev[i] end
 local path={raw[1]}; local i=1
 while i<#raw do local j=math.min(#raw,i+3); while j>i+1 and (not G.shortcut(raw[i],raw[j],blocked,edges) or not G.line(raw[i],raw[j]) or not G.exit_leg(raw[i],raw[j])) do j=j-1 end; path[#path+1]=raw[j]; i=j end
 return path
end
function G.mark(visited,c)
 for i=-8,8 do for j=-8,8 do if i*i+j*j<=64 then local v=G.cells[key(c.i+i,c.j+j)]; if v and G.line(c,v) then visited[key(v.i,v.j)]=true end end end end
end
G.key=key
return G
