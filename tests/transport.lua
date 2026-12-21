local registry=assert(loadfile('modules/transport_registry.lua'))()
local profile=assert(loadfile('modules/transport_profile.lua'))()
local planner=assert(loadfile('modules/transport_planner.lua'))()
local network=assert(loadfile('modules/transport_network.lua'))()
local hash=assert(loadfile('modules/gate_routes.lua'))().fingerprint
local noop=function()end
local reg=assert(registry.read('modules/transport-locations.tsv'))
assert(#reg.list==219 and #reg.search("Survival Guide")==98 and #reg.search("Home Point")==121)
assert(reg.byId['sg:3'].zone==243 and reg.byId['sg:0'].zone==231)
assert(reg.byId['hp:67']==nil)
local function bytes(flags,gil,tabs,hp)
    local b={};for i=1,32 do b[i]=0 end
    for _,bit in ipairs(flags) do local i=math.floor(bit/8)+1;b[i]=b[i]+2^(bit%8) end
    local off=hp and 21 or 9
    for i=0,3 do b[off+i]=math.floor(gil/256^i)%256 end
    if not hp then b[7]=tabs%256;b[8]=math.floor(tabs/256) end
    return string.char((table.unpack or unpack)(b))
end
local sg=reg.byId['sg:3'];local sg0=reg.byId['sg:0']
local npc={id=12345,index=77,name='Survival Guide',is_npc=true}
local function le(n,k)local b={};for i=1,k do b[i]=string.char(n%256);n=math.floor(n/256) end;return table.concat(b) end
local raw=string.rep('\0',4)..le(npc.id,4)..bytes({sg.bit,sg0.bit},1000,27,false)..le(npc.index,2)..le(sg.zone,2)..le(8500,2)..'\0\0'
local packet=assert(registry.decode_packet(raw))
local obs=assert(registry.observe(reg,packet,npc,sg.zone))
assert(obs.states[sg.id]=='U' and obs.states[sg0.id]=='U' and obs.states['sg:1']=='L' and obs.gil==1000 and obs.tabs==27)
assert(not obs.states['hp:0'])
assert(not registry.observe(reg,packet,{id=npc.id,index=npc.index,name='Not Guide',is_npc=true},sg.zone))
assert(not registry.observe(reg,packet,npc,231))
assert(not registry.decode_packet(raw:sub(1,20)))
local hp=reg.byId['hp:0'];local hp1=reg.byId['hp:1'];local hp3=reg.byId['hp:3']
local hpn={id=57,index=hp.npc+2,name='Home Point #1',is_npc=true,x=hp.x,y=hp.y,z=hp.z}
local hpobs=assert(registry.observe(reg,{id=hpn.id,index=hpn.index,zone=hp.zone,menu=8700,params=bytes({hp.bit,hp3.bit,192},9000,0,true)},hpn,hp.zone))
assert(hpobs.states[hp.id]=='U' and hpobs.states[hp3.id]=='U' and hpobs.states['sg:0']==nil)
assert(registry.observe(reg,{id=hpn.id,index=hpn.index,zone=hp.zone,menu=8700,params=bytes({hp.bit,hp3.bit},9000,0,true)},hpn,hp.zone).states[hp3.id]=='L')
local tmp=os.tmpname();os.remove(tmp)
local id='A'
local p=profile.open(tmp..'-',reg,function()return id end,function()return true end)
assert(p.state(sg.id)=='?');assert(p.observe(obs));assert(p.state(sg.id)=='U')
assert(p.set('gil',100));assert(p.snapshot().settings.gil==100)
id='B';assert(p.state(sg.id)=='?' and p.snapshot().settings.gil==5000)
id='A';assert(p.state(sg.id)=='U' and p.snapshot().settings.gil==100)
assert(not p.set('gil',-1));assert(not p.set('value',0))
os.remove(tmp..'-A.tsv');os.remove(tmp..'-B.tsv')
local graph={nodes={},adj={},networks={hp={},sg={}}}
local function n(id,zone,loc,x)
    local q={id=id,zone=zone,location=loc,x=x or 0,y=0,z=0};graph.nodes[id]=q;graph.adj[id]={}
    if loc then graph.networks[loc.kind][#graph.networks[loc.kind]+1]=q end
end
local function edge(a,b,t) graph.adj[a][#graph.adj[a]+1]={from=a,to=b,kind='walk',seconds=t} end
n('origin',1);n('goal',4)
local a={id='a',kind='hp',zone=1,group=0,gil=1000};local b={id='b',kind='hp',zone=2,group=0,gil=1000}
local c={id='c',kind='sg',zone=2,group=0,gil=1000};local d={id='d',kind='sg',zone=4,group=0,gil=1000}
n('a',1,a);n('b',2,b);n('c',2,c);n('d',4,d)
edge('origin','a',1);edge('origin','b',120);edge('b','c',1);edge('d','goal',1);edge('origin','goal',500)
local prof={settings={gil=1000,tabs=0,value=200,tabvalue=20},gil=1000,tabs=0,discount=false,unlocks={a='U',b='U',c='U',d='U'}}
local r=planner.alternatives(graph,'origin','goal',prof,noop)
-- Faster HP prefix spends all gil; slower walking prefix must survive to use SG.
assert(r.fastest.time==140 and r.fastest.gil==1000 and r.fastest.tabs==0)
assert(r.cheapest.time==500 and r.cheapest.gil==0)
assert(r.balanced.time==140)
prof.settings.gil=0;assert(planner.plan(graph,'origin','goal',prof,'fastest',noop).time==500)
prof.settings.tabs=50;prof.tabs=50;assert(planner.plan(graph,'origin','goal',prof,'fastest',noop).tabs==50)
prof.unlocks.d='?';assert(planner.plan(graph,'origin','goal',prof,'fastest',noop).time==500)
prof.unlocks.d='L';assert(planner.plan(graph,'origin','goal',prof,'fastest',noop).time==500)
prof.unlocks.d='U';prof.free=true;assert(planner.plan(graph,'origin','goal',prof,'fastest',noop).gil==0)
assert(planner.price(a,b,true)[1].gil==200)
assert(planner.price(c,d,true)[2].tabs==10)
local g=io.open(tmp,'wb')
local fp=hash(reg.bytes,noop)
g:write(('PNTRANS1\t%d\t12\t0\r\nmesh\t243\t42\r\nnode\t%s\t%d\tsg\t%.9f\t%.9f\t%.9f\r\n'):format(fp,sg.id,sg.zone,sg.x,sg.y,sg.z));g:close()
assert(network.read(tmp,reg,hash,12,0,noop))
assert(not network.read(tmp,reg,hash,13,0,noop))
g=io.open(tmp,'ab');g:write('edge\tsg:3\tmissing\twalk\t1\n');g:close()
assert(not network.read(tmp,reg,hash,12,0,noop));os.remove(tmp)
-- PNTRANS2 allows a narrowly validated server candidate mirror, never a
-- changed authoritative landing. PNTRANS1 cannot claim the new correction.
local function mirror_fixture(version,q)
    local f=assert(io.open(tmp,'wb'))
    f:write(('PNTRANS%d\t%d\t12\t0\nmesh\t%d\t42\nnode\t%s\t%d\t%s\t%.9f\t%.9f\t%.9f\n'):format(version,fp,q.zone,q.id,q.zone,q.kind,q.x,q.y,-q.z));f:close()
    local result=network.read(tmp,reg,hash,12,0,noop);os.remove(tmp);return result
end
assert(mirror_fixture(2,sg0) and not mirror_fixture(1,sg0))
assert(not mirror_fixture(2,hp3))
print('Transportation: 219 locations, strict menu decoding, character isolation, Pareto caps, unknown unlocks, stale graph OK')
-- Offline coordinator: no real input or packets are sent. Existing walking
-- is stubbed only at the boundary. Verify menu, future mesh and same-session
-- arrival are required before continuing.
do
    local base=assert(io.open('modules/zone_lines.lua','rb'));local bh=hash(base:read('*a'),noop);base:close()
    local ext=assert(io.open('modules/zone_lines_extended.lua','rb'));local eh=hash(ext:read('*a'),noop);ext:close()
    local prefix=os.tmpname();os.remove(prefix)
    local open,rename,remove=io.open,os.rename,os.remove
    local function redirected(path)
        if path=='./data/transport-network.tsv' then return prefix..'-graph' end
        local x=path:match('^%./data/transport%-profile/(.+)$')
        return x and prefix..'-'..x or path
    end
    io.open=function(path,mode) return open(redirected(path),mode) end
    os.rename=function(a,b) return rename(redirected(a),redirected(b)) end
    os.remove=function(a) return remove(redirected(a)) end
    local meshBytes={[hp.zone]='mesh-A',[hp3.zone]='mesh-B'}
    local f=assert(io.open('./data/transport-network.tsv','wb'))
    f:write(('PNTRANS1\t%d\t%d\t%d\n'):format(fp,bh,eh))
    for zone,data in pairs(meshBytes) do
        f:write(('mesh\t%d\t%d\n'):format(zone,hash(data,noop)))
    end
    for _,q in ipairs({hp,hp1,hp3}) do
        f:write(('node\t%s\t%d\thp\t%.9f\t%.9f\t%.9f\n'):format(q.id,q.zone,q.x,q.y,q.z))
    end
    f:close()
    local current=hp;local busy=false;local time=0;local chat={};local walked,stopped=false,false
    local service=assert(loadfile('modules/transport_service.lua'))()({
        root='./',clock=function()return time end,zone=function()return current.zone end,
        position=function()return current end,raw=function()return current end,
        identity=function()return 'test-character' end,ensure=function()return true end,say=function(s)chat[#chat+1]=s end,
        file=function(z)return meshBytes[z] and tostring(z) end,load=function(z)return {hash=hash(meshBytes[z],noop)} end,
        nav={start=function()return {id=1}end,goal=function()return {id=1}end,pair=function()return 1,1 end,
            plan=function(_,_,_,b)return {b}end,route_hash=function(m)return m.hash end,
            read_payload=function(path)return meshBytes[tonumber(path)]end},
        mark=function(q)if q=='destination' then return hp3 elseif q=='same' then return hp1 elseif q=='nearby' then return {zone=hp.zone,x=hp.x+10,y=hp.y,z=hp.z} end end,
        gil=function()return 9000 end,discount=function()return false end,speed=function()return 5 end,
        npc=function()return hpn end,find_npc=function(p,matches)if matches(p,hpn) then return hpn end end,
        idle=function()return not busy end,set_task=function()busy=true end,clear_task=function()busy=false end,
        walk=function()walked=true;busy=true;return true end,
        stop_walk=function()stopped=true;busy=false end,
    })
    local hpraw=string.rep('\0',4)..le(hpn.id,4)..bytes({hp.bit,hp1.bit,hp3.bit,192},9000,0,true)..le(hpn.index,2)..le(hp.zone,2)..le(8700,2)..'\0\0'
    service.incoming(hpraw)
    service.command('preview','destination');assert(busy);service.tick(time)
    local view=service.view();assert(view.preview and view.preview.results.fastest.gil==0)
    service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    assert(service.view().active.wait and not service.view().active.wait.menuVerified)
    service.incoming(hpraw);assert(service.view().active.wait.menuVerified)
    service.incoming(raw);assert(not service.view().active.wait.menuVerified)
    service.incoming(hpraw);assert(service.view().active.wait.menuVerified)
    current=hp3;assert(service.zone_changed(hp3.zone));service.tick(time);time=4;service.tick(time)
    service.tick(time);service.tick(time)
    assert(not service.view().active and not busy)
    -- A new warp must have a fresh provider menu. An unexpected arrival
    -- cannot silently advance to the next walking leg.
    current=hp;service.command('preview','destination');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    current=hp3;service.zone_changed(hp3.zone)
    assert(not service.view().active and not busy)
    -- Walk-only direct registry/mark command and cancellation during a live leg.
    current=hp;service.command('goto','nearby');service.tick(time)
    assert(service.view().active and service.view().active.plan.gil==0)
    service.tick(time);assert(walked and busy and service.view().active.walking)
    service.command('cancel');assert(stopped and not busy and not service.view().active)
    -- Same-zone arrival must be supported by the original manual menu
    -- exchange, not by walking into the target radius or another warp.
    current=hp;service.command('preview','same');service.tick(time)
    service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    assert(service.view().active.wait and service.view().active.wait.leg.target.id==hp1.id)
    service.incoming(hpraw);assert(service.view().active.wait.menuVerified)
    current=hp1;service.tick(time);time=time+5;service.tick(time)
    assert(service.view().active.wait)
    current=hp;service.tick(time)
    local function option(index,value,automated)
        return string.rep('\0',4)..le(hpn.id,4)..le(index,2)..le(value,2)..le(hpn.index,2)..le(automated,1)..'\0'..le(hp.zone,2)..le(8700,2)
    end
    local request=string.rep('\0',16)..le(hpn.id,4)..string.rep('\0',4)..le(hp.zone,2)..le(8700,2)..le(hpn.index,2)..'\0\0'
    service.outgoing(0x05B,option(2,hp3.index,1))
    service.outgoing(0x05C,request);service.outgoing(0x05B,option(3,0,0))
    assert(not service.view().active.wait.sameCompleted)
    service.outgoing(0x05B,option(2,hp1.index,1))
    service.outgoing(0x05C,request);service.outgoing(0x05B,option(3,0,0))
    assert(service.view().active.wait.sameCompleted)
    service.outgoing(0x05B,option(0,16384,0))
    assert(not service.view().active.wait.menuVerified and not service.view().active.wait.sameCompleted)
    service.incoming(hpraw)
    service.outgoing(0x05B,option(2,hp1.index,1))
    service.outgoing(0x05C,request);service.outgoing(0x05B,option(3,0,0))
    assert(service.view().active.wait.sameCompleted)
    current=hp1;service.tick(time);time=time+4;service.tick(time)
    service.tick(time);service.tick(time)
    assert(not service.view().active and not busy)
    -- The opt-in probe must capture menu evidence even when the shipped
    -- catalog is missing (as with the old updater allowlist).
    local log=prefix..'-probe.tsv'
    local priorOpen=io.open
    io.open=function(path,mode)
        if path=='./modules/transport-locations.tsv' then return nil end
        if path:match('^%./diagnostics/transport%-probe%-') then return open(log,mode) end
        return priorOpen(path,mode)
    end
    local missing=assert(loadfile('modules/transport_service.lua'))()({
        root='./',clock=function()return time end,zone=function()return hp.zone end,
        raw=function()return hp end,npc=function()return hpn end,
        ensure=function()return true end,say=noop
    })
    missing.command('probe','on');missing.incoming(hpraw);missing.command('probe','off')
    local evidence=assert(open(log,'rb'));local content=evidence:read('*a');evidence:close()
    assert(content:find('MENU',1,true) and content:find('unmatched',1,true))
    remove(log)
    io.open,os.rename,os.remove=open,rename,remove
    remove(prefix..'-graph');remove(prefix..'-test-character.tsv');remove(prefix..'-test-character.tsv.bak')
    print('Transportation coordinator: preview, handoff, verified landing, cancellation OK')
end
