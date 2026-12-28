local registry=assert(loadfile('modules/transport_registry.lua'))()
local profile=assert(loadfile('modules/transport_profile.lua'))()
local planner=assert(loadfile('modules/transport_planner.lua'))()
local network=assert(loadfile('modules/transport_network.lua'))()
local hash=assert(loadfile('modules/gate_routes.lua'))().fingerprint
local noop=function()end

-- Native provider targeting may take more than one Windower command cycle.
-- Retry a bounded number of times, but Enter is allowed only for the exact
-- live entity ID/index. A persistent mismatch must fail closed.
do
    local opener=assert(loadfile('modules/transport_automation.lua'))()
    local provider={id=123,index=4,name='Home Point #3'}
    local currentTarget=nil;local targetCalls,enterCalls=0,0
    local a=opener.start(provider,0)
    local function tick(t)
        return opener.tick(a,t,{state=function()
            return {safe=true,normal=true,npc=provider,target=currentTarget}
        end,target=function(requested)
            assert(requested.id==provider.id and requested.index==provider.index)
            targetCalls=targetCalls+1
            if targetCalls==2 then currentTarget=provider end
            return true
        end,enter=function()enterCalls=enterCalls+1;return true end})
    end
    assert(tick(1));assert(a.stage=='target' and targetCalls==1 and enterCalls==0)
    assert(tick(1.7));assert(targetCalls==2 and enterCalls==0)
    assert(tick(2.4));assert(a.stage=='opened' and enterCalls==1)

    currentTarget={id=999,index=9,name='Other NPC'}
    targetCalls,enterCalls=0,0;a=opener.start(provider,0)
    local ok,why
    local function mismatch_tick(t)
        return opener.tick(a,t,{state=function()
            return {safe=true,normal=true,npc=provider,target=currentTarget}
        end,target=function(requested)assert(requested.id==provider.id and requested.index==provider.index);targetCalls=targetCalls+1;return true end,
        enter=function()enterCalls=enterCalls+1;return true end})
    end
    assert(mismatch_tick(1));assert(mismatch_tick(1.7));assert(mismatch_tick(2.4))
    ok,why=mismatch_tick(3.1)
    assert(not ok and why:find('expected Home Point #3',1,true) and
        why:find('current Other NPC',1,true) and enterCalls==0 and targetCalls==3)
end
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
local reply=string.rep('\0',16)..le(npc.id,4)..string.rep('\0',4)..le(sg.zone,2)..le(8500,2)..le(npc.index,2)..string.rep('\0',6)
assert(registry.reply_matches(reply,packet))
-- Retail 0x05C menu replies are 32 bytes and omit the opening packet's
-- NPC/menu identity fields. They are correlated by the active verified wait.
local retailReply=string.rep('\\0',32)
assert(registry.reply_matches(retailReply,packet))
assert(not registry.reply_matches(retailReply:sub(1,31),packet))
assert(not registry.reply_matches(retailReply,nil))

local hp=reg.byId['hp:0'];local hp1=reg.byId['hp:1'];local hp3=reg.byId['hp:3'];local hp40=reg.byId['hp:40']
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
-- PNUNLOCK1 profiles retain unlocks and budgets, but migrate old opt-in
-- automation flags to native automatic HP/SG travel. PNUNLOCK2 persists opt-outs.
do
    local path=tmp..'-A.tsv';local f=assert(io.open(path,'w'))
    f:write('PNUNLOCK1\n'..sg.id..'\tU\nsetting\tmode\tfastest\nsetting\tgil\t321\nsetting\ttabs\t7\nsetting\topenmenu\t0\nsetting\tmenunav\t0\nsetting\tnativepay\t0\n');f:close()
    local migrated=profile.open(tmp..'-',reg,function()return 'A' end,function()return true end)
    local snap=migrated.snapshot()
    assert(snap.unlocks[sg.id]=='U' and snap.settings.mode=='fastest' and snap.settings.gil==321 and snap.settings.tabs==7)
    assert(snap.settings.openmenu==1 and snap.settings.menunav==1 and snap.settings.nativepay==1)
    assert(migrated.set('nativepay','off'))
    local f=assert(io.open(path,'r'));assert(f:read('*l')=='PNUNLOCK2');f:close()
    local reopened=profile.open(tmp..'-',reg,function()return 'A' end,function()return true end)
    assert(reopened.snapshot().settings.nativepay==0)
end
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
    local meshBytes={[hp.zone]='mesh-A',[hp3.zone]='mesh-B',[hp40.zone]='mesh-C'}
    local f=assert(io.open('./data/transport-network.tsv','wb'))
    f:write(('PNTRANS1\t%d\t%d\t%d\n'):format(fp,bh,eh))
    for zone,data in pairs(meshBytes) do
        f:write(('mesh\t%d\t%d\n'):format(zone,hash(data,noop)))
    end
    for _,q in ipairs({hp,hp1,hp3,hp40}) do
        f:write(('node\t%s\t%d\thp\t%.9f\t%.9f\t%.9f\n'):format(q.id,q.zone,q.x,q.y,q.z))
    end
    f:close()
    local current=hp;local busy=false;local time=0;local balance=9000;local discounted=false;local chat={};local walked,stopped=false,false
    local searchNpc={id=987,index=88,name='Curilla',is_npc=true,valid_target=true,spawn_type=2,x=hp.x+2,y=hp.y,z=hp.z,zone=hp.zone}
    local sent,keys={},{};local injected,released,talked={},{},{};local game={safe=true,normal=true,target=nil}
    local service=assert(loadfile('modules/transport_service.lua'))()({
        root='./',clock=function()return time end,zone=function()return current.zone end,
        position=function()return current end,raw=function()return current end,
        identity=function()return 'test-character' end,ensure=function()return true end,say=function(s)chat[#chat+1]=s end,
        file=function(z)return meshBytes[z] and tostring(z) end,load=function(z)return {hash=hash(meshBytes[z],noop)} end,
        nav={start=function()return {id=1}end,goal=function()return {id=1}end,pair=function()return 1,1 end,
            plan=function(_,_,_,b)return {b}end,route_hash=function(m)return m.hash end,
            read_payload=function(path)return meshBytes[tonumber(path)]end},
        mark=function(q)if q=='destination' then return hp3 elseif q=='paid' then return hp40 elseif q=='same' then return hp1 elseif q=='nearby' then return {zone=hp.zone,x=hp.x+10,y=hp.y,z=hp.z} end end,
        gil=function()return balance end,discount=function()return discounted end,speed=function()return 5 end,
        send_packet=function(id,fields)sent[#sent+1]={id=id,fields=fields};return true end,
        transport_packet=function(kind,menu,index,automated)injected[#injected+1]={kind=kind,index=index,automated=automated};return true end,
        transport_talk=function(n)talked[#talked+1]=n;return true end,
        transport_release=function(menu)released[#released+1]=menu;return true end,
        native_state=function()return game end,
        native_menu_state=function()return {safe=game.safe,event=true,target=hpn} end,
        native_key=function(key)keys[#keys+1]=key;return true end,
        native_target=function(n) keys[#keys+1]='target:'..n.name;game.target=hpn;return true end,
        native_enter=function() keys[#keys+1]='enter';return true end,
        native_dismount=function() keys[#keys+1]='dismount';return true end,
        zones=function()return {{id=hp.zone,name='Southern San d\'Oria'},{id=hp3.zone,name='Northern San d\'Oria'}}end,
        marks=function()return {{name='destination',zone=hp3.zone}}end,
        npc=function(i)if i==searchNpc.index then return searchNpc elseif i==hpn.index then return hpn end end,
        entities=function()return {searchNpc} end,
        find_npc=function(p,matches)if matches(p,hpn) then return hpn end end,
        idle=function()return not busy end,set_task=function()busy=true end,clear_task=function()busy=false end,
        walk=function()walked=true;busy=true;return true end,
        stop_walk=function()stopped=true;busy=false end,
    })
    -- Keep coordinator regression scenarios deterministic; separate profile
    -- migration tests above verify that real profiles default to full automation.
    service.command('openmenu','off');service.command('menunav','off');service.command('nativepay','off')
    local npcResults=service.search('cur','npc')
    assert(#npcResults==1 and npcResults[1].query=='npc:88:987' and npcResults[1].x==searchNpc.x)
    assert(#service.search('cur','sg')==0)
    assert(#service.search('npc:88:987','npc')==1)
    local hpraw=string.rep('\0',4)..le(hpn.id,4)..bytes({hp.bit,hp1.bit,hp3.bit,hp40.bit,192},9000,0,true)..le(hpn.index,2)..le(hp.zone,2)..le(8700,2)..'\0\0'
    local function option(index,value,automated)
        return string.rep('\0',4)..le(hpn.id,4)..le(index,2)..le(value,2)..le(hpn.index,2)..le(automated,1)..'\0'..le(hp.zone,2)..le(8700,2)
    end
    local function confirm(point)
        service.outgoing(0x05B,option(2,point.index,1))
        service.outgoing(0x05B,option(2,point.index,0))
    end
    local hpReply=string.rep('\0',16)..le(hpn.id,4)..string.rep('\0',4)..le(hp.zone,2)..le(8700,2)..le(hpn.index,2)..string.rep('\0',6)
    service.incoming(hpraw)
    service.command('preview','destination');assert(busy);service.tick(time)
    local view=service.view();assert(view.preview and view.preview.results.fastest.gil==0)
    service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    assert(service.view().active.wait and not service.view().active.wait.menuVerified)
    service.incoming(hpraw);assert(service.view().active.wait.menuVerified)
    -- Another provider's menu stops the journey rather than being reused.
    service.incoming(raw);assert(not service.view().active and not busy)
    service.command('preview','destination');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    service.incoming(hpraw);assert(service.view().active.wait.menuVerified)
    confirm(hp3);current=hp3;assert(service.zone_changed(hp3.zone));service.tick(time);time=4;service.tick(time)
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
    local request=string.rep('\0',16)..le(hpn.id,4)..string.rep('\0',4)..le(hp.zone,2)..le(8700,2)..le(hpn.index,2)..'\0\0'
    service.outgoing(0x05B,option(2,hp3.index,1))
    service.outgoing(0x05C,request);service.outgoing(0x05B,option(3,0,0))
    assert(not service.view().active.wait.sameCompleted)
    service.outgoing(0x05B,option(2,hp1.index,1))
    service.outgoing(0x05C,request);service.outgoing(0x05B,option(3,0,0))
    assert(service.view().active.wait.sameCompleted)
    service.outgoing(0x05B,option(0,16384,0))
    -- Backing out of the menu ends the journey; it must be planned again.
    assert(not service.view().active and not busy)
    service.command('preview','same');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    service.incoming(hpraw)
    service.outgoing(0x05B,option(2,hp1.index,1))
    service.outgoing(0x05C,request);service.outgoing(0x05B,option(3,0,0))
    assert(service.view().active.wait.sameCompleted)
    current=hp1;service.tick(time);time=time+4;service.tick(time)
    service.tick(time);service.tick(time)
    assert(not service.view().active and not busy)
    -- A stale legacy payment opt-in must not re-enable packet automation.
    current=hp;assert(service.view().settings.auto==0)
    local hits=service.search('Northern San','zone')
    assert(#hits==1 and hits[1].query=='zone:231')
    assert(#service.search('destination','mark')==1)
    service.command('auto','on');assert(service.view().settings.auto==0)
    service.command('openmenu','on');assert(service.view().settings.openmenu==1)
    service.command('preview','231');service.tick(time)
    local prv=assert(service.view().preview)
    assert(prv.results.fastest.destination.zone==hp3.zone)
    local atlas=assert(service.atlas());assert(#atlas.legs==2)
    service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    assert(service.view().active.wait.opening)
    time=time+1;service.tick(time);assert(keys[#keys]=='target:Home Point #1')
    time=time+1;service.tick(time);assert(keys[#keys]=='enter')
    service.incoming(hpraw)
    assert(not service.view().active.wait.opening)
    local nativeCount=#keys;time=time+1;service.tick(time);assert(#keys==nativeCount)
    -- Neither stale nor injected confirmations authorize progression.
    service.outgoing(0x05B,option(2,hp3.index,1),true)
    service.outgoing(0x05B,option(2,hp3.index,0),true)
    assert(not service.view().active.wait.committed)
    confirm(hp3)
    current=hp3;assert(service.zone_changed(hp3.zone))
    service.tick(time);time=time+4;service.tick(time);service.tick(time);service.tick(time)
    assert(not service.view().active and service.view().last.success)
    assert(service.atlas().success)
    -- Changed balance or wrong native destination may not authorize a warp.
    current=hp;service.command('preview','paid');service.tick(time)
    assert(service.view().preview.results.fastest.gil==500)
    service.command('begin','fastest');for i=1,4 do service.tick(time) end
    assert(service.view().active.capGil==500)
    balance=499;service.incoming(hpraw)
    assert(not service.view().active.wait.menuVerified)
    balance=9000;service.incoming(hpraw);confirm(hp3)
    assert(not service.view().active.wait.committed)
    service.command('cancel')
    service.command('preview','paid');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    service.incoming(hpraw);confirm(hp40)
    balance=8500;current=hp40;assert(service.zone_changed(hp40.zone))
    service.tick(time);time=time+4;service.tick(time);service.tick(time);service.tick(time)
    assert(service.view().last.success and service.view().last.gil==500)
    balance=9000
    -- Cancellation never interacts with the game or releases a user menu.
    current=hp;service.command('preview','destination');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    service.incoming(hpraw)
    nativeCount=#keys;service.command('cancel')
    assert(#keys==nativeCount and #sent==0 and not service.view().active)
    service.command('openmenu','off');assert(service.view().settings.openmenu==0)
    -- Native payment is separately opted in; even a matching actual
    -- destination/reply cannot trigger a purchase without the exact HP quote.
    assert(service.view().settings.nativepay==0 and service.view().settings.menunav==0)
    service.command('nativepay','on')
    service.command('preview','paid');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    service.incoming(hpraw)
    service.manual_input('down') -- manual browse remains available
    service.outgoing(0x05B,option(2,hp40.index,1))
    service.reply(0x05C,string.rep('\0',36))
    local count=#keys;time=time+2;service.tick(time);assert(#keys==count)
    service.text("It costs 500 gil to teleport to Home Point #1 in Mhaura.")
    time=time+1;service.tick(time);assert(keys[#keys]=='up' and #keys==count+1)
    time=time+1;service.tick(time);assert(keys[#keys]=='enter' and #keys==count+2)
    service.outgoing(0x05B,option(2,hp40.index,0))
    balance=8500;current=hp40;assert(service.zone_changed(hp40.zone))
    service.tick(time);time=time+4;service.tick(time);service.tick(time);service.tick(time)
    assert(service.view().last.success and service.view().last.gil==500)
    -- Candidate route drives the native chapter, but a wrong actual target
    -- stops the journey. Manual payment keeps the real menu visible.
    balance=9000;current=hp;service.command('menunav','on');service.command('nativepay','off')
    service.command('preview','destination');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    assert(service.incoming(hpraw)~=true)
    -- Retail may emit the initial HP chapter action immediately on menu open.
    -- It must acknowledge the chapter without sending a duplicate Enter.
    local beforeChapter=#keys
    service.outgoing(0x05B,option(8,0,1))
    service.reply(0x05C,hpReply)
    time=time+1;service.tick(time);assert(keys[#keys]=='down' and #keys==beforeChapter+1)
    time=time+1;service.tick(time);assert(keys[#keys]=='down')
    service.outgoing(0x05B,option(2,hp40.index,1))
    count=#keys;assert(not service.view().active and #injected==0 and #released==0)
    -- Automatic cross-zone travel: the menu is hidden from the client and
    -- answered by packet. The server below replies to each automated 0x05B
    -- and zones the character after the final one, as retail does.
    service.command('nativepay','on')
    local function start_paid()
        injected,released={},{};game.safe=false -- hidden menu: client menu state must not matter
        balance=9000;current=hp
        service.command('preview','paid');service.tick(time);service.command('begin','fastest')
        for i=1,4 do service.tick(time) end
        assert(service.incoming(hpraw)==true)
    end
    local function exchange(silentAt,untilTime)
        local seen=0;local stopAt=time+untilTime
        while time<stopAt and service.view().active do
            time=time+.05;service.tick(time)
            while seen<#injected do
                seen=seen+1;local q=injected[seen]
                if q.kind==silentAt then return end
                if (q.kind=='chapter' or q.kind=='select') and q.automated then service.reply(0x05C,string.rep('\0',32)) end
                if q.kind=='select' and not q.automated then return true end
            end
        end
    end
    local function kinds() local r={};for _,q in ipairs(injected) do r[#r+1]=q.kind end;return table.concat(r,',') end
    start_paid();count=#keys;assert(exchange(nil,10))
    assert(kinds()=='update,chapter,map,select,select' and injected[5].index==hp40.index and injected[5].automated==false)
    assert(service.view().active.wait.committed and #keys==count)
    service.manual_input('other');assert(service.view().active) -- too late to cancel
    balance=8500;current=hp40;assert(service.zone_changed(hp40.zone))
    service.tick(time);time=time+4;service.tick(time);service.tick(time);service.tick(time)
    assert(service.view().last.success and service.view().last.gil==500 and #released==0)
    -- No reply after the selection (the test.15 failure): never pays, and the
    -- hidden event is closed exactly once.
    start_paid();exchange('select',10)
    for i=1,200 do time=time+.05;service.tick(time) end
    assert(not service.view().active and kinds()=='update,chapter,map,select')
    assert(#released==1 and released[1].id==hpn.id and released[1].menu==8700)
    local said=table.concat(chat,'\n')
    assert(said:find('select_reply',1,true) and said:find('sent: update chapter map select | replies=1 reopened=0 | client: none',1,true))
    -- The same menu arriving twice stays hidden and does not restart.
    start_paid();time=time+.05;service.tick(time);assert(service.incoming(hpraw)==true and #injected==2)
    assert(exchange(nil,10) and kinds()=='update,chapter,map,select,select');service.command('cancel')
    -- Automatic opening uses the talk packet, never Enter, for a hidden menu.
    game.safe=true;game.target=hpn;service.command('openmenu','on')
    service.command('preview','paid');service.tick(time);service.command('begin','fastest')
    for i=1,4 do service.tick(time) end
    count=#keys;for i=1,40 do time=time+.05;service.tick(time) end
    assert(#talked==1 and talked[1].id==hpn.id and #keys==count and service.view().active)
    service.command('cancel');service.command('openmenu','off')
    -- Player cancel, a key press and a server event skip also close it.
    start_paid();service.command('cancel');assert(#released==1 and not service.view().active)
    start_paid();time=time+1;service.manual_input('other');assert(#released==1 and not service.view().active)
    start_paid();service.interrupt(0x052,string.char(0,0,0,0,1,0,0,0));assert(service.view().active)
    service.interrupt(0x052,string.char(0,0,0,0,2,0,0,0));assert(#released==1 and not service.view().active)
    -- The client's own packets cannot invalidate the hidden exchange.
    start_paid();time=time+.05;service.tick(time);service.outgoing(0x01A,string.rep('\0',16))
    assert(exchange(nil,10));service.command('cancel');game.safe=true
    service.command('menunav','off');service.command('nativepay','off');balance=9000;current=hp

    assert(p.set('auto','on'));assert(p.snapshot().settings.auto==1)
    assert(p.set('openmenu','on'));assert(p.snapshot().settings.openmenu==1)
    assert(p.set('menunav','on'));assert(p.set('nativepay','on'));assert(not p.set('nativepay',2))
    id='B';assert(p.snapshot().settings.auto==0 and p.snapshot().settings.openmenu==1 and p.snapshot().settings.menunav==1 and p.snapshot().settings.nativepay==1)
    id='A';assert(p.snapshot().settings.auto==1 and p.snapshot().settings.openmenu==1 and p.snapshot().settings.menunav==1 and p.snapshot().settings.nativepay==1)
    os.remove(tmp..'-A.tsv');os.remove(tmp..'-B.tsv')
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
    missing.command('probe','on')
    missing.outgoing(0x01A,string.rep('\0',8)..le(hpn.index,2))
    missing.incoming(hpraw);missing.command('probe','off')
    local evidence=assert(open(log,'rb'));local content=evidence:read('*a');evidence:close()
    assert(content:find('MENU',1,true) and content:find('unmatched',1,true))
    assert(content:find('START',1,true) and content:find('INTERACT',1,true) and content:find('STOP',1,true))
    remove(log)
    io.open,os.rename,os.remove=open,rename,remove
    remove(prefix..'-graph');remove(prefix..'-test-character.tsv');remove(prefix..'-test-character.tsv.bak')
    print('Transportation coordinator: preview, handoff, verified landing, cancellation OK')
end
