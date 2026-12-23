-- Read the independent Manager graph; it is a planning hint, not movement authority.
local M={}
local function finite(n,limit) return n and n==n and math.abs(n)<limit end
function M.read(path,registry,fingerprint,catalog,extended,pause)
    local f=io.open(path,'rb');if not f then return nil,'Build Transportation graph in Manager first.' end
    local function fail(why) f:close();return nil,why end
    local header=(f:read('*l') or ''):gsub('\r$','')
    local version,a,b,c=header:match('^PNTRANS([12])\t(%d+)\t(%d+)\t(%d+)$')
    if tonumber(a)~=fingerprint(registry.bytes,pause) or tonumber(b)~=catalog or tonumber(c)~=extended then return fail('Transportation graph is stale; rebuild in Manager.') end
    local g={nodes={},adj={},zones={},meshes={},networks={hp={},sg={}},count=0}
    local lines=0
    for line in f:lines() do
        line=line:gsub('\r$','')
        lines=lines+1;if lines>500000 or #line>1024 then return fail('Oversized transportation graph.') end
        local z,h=line:match('^mesh\t(%d+)\t(%d+)$')
        if z then
            z,h=tonumber(z),tonumber(h);if z<1 or z>999 or h>=2147483647 or g.meshes[z] then return fail('Invalid mesh reference.') end
            g.meshes[z]=h
        else
            local id,zone,kind,x,y,z2=line:match('^node\t([^\t]+)\t(%d+)\t(%a+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$')
            if id then
                zone,x,y,z2=tonumber(zone),tonumber(x),tonumber(y),tonumber(z2)
                local p=registry.byId[id]
                if g.nodes[id] or not g.meshes[zone] or not finite(x,100000) or not finite(y,100000) or not finite(z2,100000) or
                    not ((p and p.zone==zone and p.kind==kind and math.abs(p.x-x)<.015 and math.abs(p.y-y)<.015 and (math.abs(p.z-z2)<=1.251 or (version=='2' and p.source~='superwarp' and math.abs(p.z+z2)<=1.251))) or
                         (kind=='entry' and id:match('^g%d+a$')) or (kind=='exit' and id:match('^g%d+e$'))) then return fail('Invalid transportation node.') end
                local n={id=id,zone=zone,kind=kind,x=x,y=y,z=z2,location=p}
                g.nodes[id]=n;g.adj[id]={};g.count=g.count+1
                local row=g.zones[zone] or {};row[#row+1]=n;g.zones[zone]=row
                if p then g.networks[kind][#g.networks[kind]+1]=n end
            else
                local from,to,k,cost=line:match('^edge\t([^\t]+)\t([^\t]+)\t(%a+)\t([^\t]+)$')
                local q,r=g.nodes[from],g.nodes[to];cost=tonumber(cost)
                if not q or not r or not finite(cost,10000000) or cost<0 or from==to or
                    not ((k=='walk' and q.zone==r.zone and q.kind~='exit' and r.kind~='entry') or
                        (k=='cross' and q.zone~=r.zone and q.kind=='exit' and r.kind=='entry' and from:sub(1,-2)==to:sub(1,-2))) then
                    return fail('Invalid transportation edge.')
                end
                g.adj[from][#g.adj[from]+1]={from=from,to=to,kind=k,cost=cost}
            end
        end
        if lines%64==0 then pause() end
    end
    f:close();if g.count==0 then return nil,'Transportation graph has no validated nodes.' end
    return g
end
return M
