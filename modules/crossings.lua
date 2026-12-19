-- Directed walking exits. Only explicit training can add an edge.
local C={}
local path=windower.addon_path..'data/crossings.tsv'
local function copy(m) return {x=m.x,y=m.y,z=m.z} end
local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function valid(e)
    local d=dist(e.a,e.b)
    return e.from>0 and e.to>0 and e.to~=e.from and e.from%1==0 and e.to%1==0
        and d>=1.5 and d<=14 and math.abs(e.a.z-e.b.z)<=2
end
function C.new(z,m,now)
    return {zone=z,phase='learn',name='Walking exit',points={copy(m)},untilTime=now+60}
end
function C.sample(s,m,now)
    local pts=s.points
    local p=pts[#pts]
    local d=dist(m,p)
    if d>3 or math.abs(m.z-p.z)>1.2 or #pts>100 or dist(pts[1],m)>14 then
        return 'Training stopped. Start 4-8 yalms before the exit and walk straight through.'
    end
    if d>=.2 then pts[#pts+1]=copy(m);s.moved=now end
end
function C.save(s,z,now)
    local pts=s.points
    local a,b=pts[1],pts[#pts]
    local e={from=s.zone,to=z,a=a,b=b}
    if not z or not valid(e) or not s.moved or now-s.moved>45 or now>s.untilTime then
        return 'No walking exit recorded. Try again closer to the crossing.'
    end
    local d=dist(a,b)
    local prev=0
    for _,p in ipairs(pts) do
        local x,y=p.x-a.x,p.y-a.y
        local along=(x*(b.x-a.x)+y*(b.y-a.y))/d
        if along<prev-.35 or math.abs(x*(b.y-a.y)-y*(b.x-a.x))/d>.65 then
            return 'Exit too curved. Retry with a straight walk.'
        end
        prev=math.max(prev,along)
    end
    local f=io.open(path,'a')
    if not f then return 'Cannot write data/crossings.tsv.' end
    local ok=f:write(('%d\t%d\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\n'):format(s.zone,z,a.x,a.y,a.z,b.x,b.y,b.z))
    if not f:close() or not ok then return 'Exit save failed.' end
    return ('Learned walking exit %d -> %d (%.1f yalms).'):format(s.zone,z,d)
end
function C.route(start,goal,has)
    local f=io.open(path,'r')
    if not f then return end
    local edges={}
    for line in f:lines() do
        local v={}
        for word in line:gmatch('%S+') do
            local n=tonumber(word)
            if not n or not (math.abs(n)<100000) then v={};break end
            v[#v+1]=n
        end
        if #v==8 then
            local e={from=v[1],to=v[2],a={x=v[3],y=v[4],z=v[5]},b={x=v[6],y=v[7],z=v[8]}}
            if valid(e) then
                edges[e.from]=edges[e.from] or {}
                edges[e.from][e.to]=e
            end
        end
    end
    f:close()
    local q,prev={start},{[start]=true}
    local i=1
    while q[i] do
        for z,e in pairs(edges[q[i]] or {}) do
            if not prev[z] and has(z) then
                prev[z]=e
                if z==goal then
                    local r={}
                    while z~=start do table.insert(r,1,prev[z]);z=prev[z].from end
                    return r
                end
                q[#q+1]=z
            end
        end
        i=i+1
    end
end
function C.steer(e,m)
    local a,b=e.a,e.b
    local d=dist(a,b)
    local dx,dy=(b.x-a.x)/d,(b.y-a.y)/d
    local x,y=m.x-a.x,m.y-a.y
    local along=x*dx+y*dy
    local lateral=x*dy-y*dx
    if math.abs(lateral)>1.1 or along< -1 or along>d+1.6 or
        math.abs(m.z-(a.z+(b.z-a.z)*math.max(0,math.min(1,along/d))))>1.25 then return end
    return dx*math.max(1,d-along)-lateral*dy,dy*math.max(1,d-along)+lateral*dx,along
end
return C
