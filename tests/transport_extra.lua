-- Unity, Escha and Waypoint warps: catalog, planning and full journeys against
-- a simulated client and server. No game input or packets.
local lib=assert(loadfile('modules/transport_extra.lua'))()
local X=assert(lib.read('modules/transport_extra_data.lua'))
local hash=assert(loadfile('modules/gate_routes.lua'))().fingerprint
local reg=assert(assert(loadfile('modules/transport_registry.lua'))().read('modules/transport-locations.tsv'))
local noop=function()end
local function le(n,k) local t={};for i=1,k do t[i]=string.char(n%256);n=math.floor(n/256) end;return table.concat(t) end
local count={}
for _,p in ipairs(X.list) do
    count[p.kind]=(count[p.kind] or 0)+1
    assert(p.zone and p.x and p.y and p.z and (p.landed or p.npc),p.id)
    if p.to then assert(X.byId[p.to].landed) end
end
assert(count.unity==53 and count.eschan==33 and count.waypoint==56 and count.escha==18 and count.proto==31 and
    count.runic==7 and count.runicback==8 and count.abynpc==15 and count.abygate==36 and count.conflux==75)
for zone,text in pairs(X.walks) do for a,b in text:gmatch('(%S+) (%S+) %d+') do
    for _,k in ipairs({a,b}) do assert(k:match('^[ae]:') or (X.byId[k] or reg.byId[k]).zone==zone,k) end
end end
-- Waypoint fares: town, field, back to town, same field zone, impossible.
local w=X.byId
assert(lib.waypoint_cost(w['wp:1'],w['wp:21'])==1 and lib.waypoint_cost(w['wp:1'],w['wp:91'])==50)
assert(lib.waypoint_cost(w['wp:91'],w['wp:1'])==15 and lib.waypoint_cost(w['wp:91'],w['wp:92'])==2)
assert(not lib.waypoint_cost(w['wp:91'],w['wp:81']))
assert(lib.waypoint_cost(w['wp:1'],w['wp:300'])==150 and not lib.waypoint_cost(w['wp:91'],w['wp:300']) and not lib.waypoint_cost(w['wp:300'],w['wp:1']))
assert(lib.waypoint_cost(w['wp:1'],w['wp:100'])==15 and lib.waypoint_cost(w['wp:100'],w['wp:1'])==15 and not lib.waypoint_cost(w['wp:100'],w['wp:300']))
-- Journeys.
local base=assert(io.open('modules/zone_lines.lua','rb'));local bh=hash(base:read('*a'),noop);base:close()
local ext=assert(io.open('modules/zone_lines_extended.lua','rb'));local eh=hash(ext:read('*a'),noop);ext:close()
local prefix=os.tmpname();os.remove(prefix)
local open,rename,remove=io.open,os.rename,os.remove
local function redirected(path)
    if path=='./data/transport-network.tsv' then return prefix..'-graph' end
    local x=path:match('^%./data/transport%-profile/(.+)$');return x and prefix..'-'..x or path
end
io.open=function(p,m)return open(redirected(p),m)end
os.rename=function(a,b)return rename(redirected(a),redirected(b))end;os.remove=function(a)return remove(redirected(a))end
local hp=reg.byId['hp:0'];local f=open(prefix..'-graph','wb')
f:write(('PNTRANS1\t%d\t%d\t%d\nmesh\t%d\t%d\nnode\thp:0\t%d\thp\t%.9f\t%.9f\t%.9f\n'):format(hash(reg.bytes,noop),bh,eh,hp.zone,hash('m',noop),hp.zone,hp.x,hp.y,hp.z));f:close()
local current,time,busy,npc,chat,injected,released,timers,walks,runs=nil,0,false,nil,{},{},{},{},0,0
local meshes={}
local function start_service()
    return assert(loadfile('modules/transport_service.lua'))()({root='./',clock=function()return time end,zone=function()return current.zone end,
        position=function()return current end,raw=function()return current end,identity=function()return 'extra-test' end,
        ensure=function()return true end,say=function(s)chat[#chat+1]=s end,file=function(z)return meshes[z] and tostring(z) end,
        load=function()return {hash=hash('m',noop)} end,
        nav={start=function()return {id=1}end,goal=function()return {id=1}end,pair=function()return 1,1 end,plan=function(_,_,_,b)return {b}end,
            route_hash=function(m)return m.hash end,read_payload=function()return 'm' end},
        mark=function()end,marks=function()return{}end,zones=function()return {{id=288,name="Escha - Zi'Tah"},{id=291,name='Reisenjima'},{id=235,name='Bastok Markets'},{id=245,name='Lower Jeuno'}} end,
        gil=function()return 0 end,discount=function()return false end,speed=function()return 5 end,
        schedule=function(fn,s)timers[#timers+1]={at=time+s,fn=fn}end,warp_player=function()return {index=5,status=0}end,warp_stop=noop,warp_run=function(dx,dy)runs=runs+1;local d=math.sqrt(dx*dx+dy*dy);local s=math.min(.25,d);current={zone=current.zone,x=current.x+dx/d*s,y=current.y+dy/d*s,z=current.z-.13}end,
        warp_dismount=noop,warp_target=noop,warp_send=function(id,q)injected[#injected+1]={id=id,f=q};return true end,
        warp_release=function(_,_,m)released[#released+1]=m;return true end,
        npc=function(i)if npc and npc.index==i then return npc end end,entities=function()return {} end,
        find_npc=function(p,matches,object)assert(object);if npc and matches(p,npc) then return npc end end,
        idle=function()return not busy end,set_task=function()busy=true end,clear_task=function()busy=false end,
        walk=function(t)walks=walks+1;busy=true;return true end,stop_walk=function()busy=false end})
end
local service=start_service()
local function bits(set,fields)
    local b={};for i=1,32 do b[i]=0 end
    for _,n in ipairs(set) do local i=math.floor(n/8)+1;b[i]=b[i]+2^(n%8) end
    for o,v in pairs(fields) do local s=le(v,(o==1 or o==17) and 1 or (o==3 or fields.short==o) and 2 or 4);for i=1,#s do b[o+i-1]=s:byte(i) end end
    return string.char((table.unpack or unpack)(b))
end
local function menu34(number,params) return string.rep('\0',4)..le(npc.id,4)..params..le(npc.index,2)..le(npc.zone,2)..le(number,2)..'\0\0' end
local function menu32(number) return string.rep('\0',4)..le(npc.id,4)..le(npc.index,2)..le(npc.zone,2)..le(number,2)..string.rep('\0',6) end
local function stand(id) -- player and NPC at a warp point
    local p=X.byId[id];meshes[p.zone]=true
    current={zone=p.zone,x=p.x,y=p.y,z=p.z}
    npc={id=17000000+p.zone,index=300,name=p.npc,is_npc=true,x=p.x+1,y=p.y,z=p.z,zone=p.zone}
end
local wait,opener
-- wait: reply packet the server uses for automated answers and moves.
local function run(seconds)
    local seen,stop=#injected,time+seconds
    while time<stop do
        time=time+.05;local due={}
        for i=#timers,1,-1 do if timers[i].at<=time then table.insert(due,1,table.remove(timers,i)) end end
        for _,t in ipairs(due) do t.fn() end
        while seen<#injected do
            seen=seen+1;local q=injected[seen]
            if q.id==0x01A then
                local id,data=opener();local hidden
                if id==0x034 then hidden=service.incoming(data) else hidden=service.interrupt(id,data) end
                assert(hidden==true,'menu hidden')
            elseif q.id==0x05C or (q.id==0x05B and q.f['Automated Message']) then
                if wait==0x05C then service.reply(wait,string.rep('\0',32)) else service.interrupt(0x052,string.char(0,0,0,0,1,0,0,0)) end
            end
        end
        service.tick(time)
    end
end
local function begin(query)
    injected,released,timers,chat={},{},{},{};service.command('preview',query);service.tick(time)
    local v=service.view();if not v.preview then return nil,chat[#chat] end
    if v.preview.results.fastest.error then local why=v.preview.results.fastest.error;service.command('cancel');return nil,why end
    local extras=v.preview.results.fastest.extras;service.command('begin','fastest');service.tick(time);return true,extras
end
local function ids() local r={};for _,q in ipairs(injected) do r[#r+1]=('%03X'):format(q.id)..(q.id==0x05B and ':'..q.f['Option Index'] or '') end;return table.concat(r,' ') end
local function land(id) local p=X.byId[id];current={zone=p.zone,x=p.x+30,y=p.y,z=p.z};assert(service.zone_changed(p.zone));run(5) end
-- Unity: zone-only landing far from the estimate still counts as arrival.
meshes[127]=true;stand('us:0');wait=0x05C
opener=function()return 0x034,menu34(598,bits({193,195},{[9]=1500})) end
local ok,extras=begin('un:49');assert(ok and extras=='100 accolades',extras)
run(3);assert(ids()=='01A 016 05B:10 05B:7 05B:1569',ids())
land('un:49');assert(service.view().active.walking and walks==1);service.command('cancel')
-- Unlocks and balance are remembered: 1,3 set; 2 is locked.
local u=service.view().unlocks;assert(u['un:12']=='U' and u['un:19']=='L' and u['un:42']=='U')
meshes[X.byId['un:19'].zone]=true;stand('us:0');local bad,why=begin('un:19');assert(not bad and why:find('No route',1,true))
-- Too few accolades: closed unpaid, then not offered again.
opener=function()return 0x034,menu34(598,bits({},{[9]=99})) end
assert(begin('un:49'));run(3);assert(ids()=='01A' and #released==1 and table.concat(chat,'\n'):find('Not enough accolades',1,true))
assert(not begin('un:49'))
-- Confluence into Escha by zone: menu without parameters, release as reply.
stand('es:0');meshes[288]=true;wait=0x052;opener=function()return 0x032,menu32(65) end
ok,extras=begin('zone:288');assert(ok and extras==nil);run(4)
assert(ids()=='01A 016 05B:0 05B:1',ids());land('el:0');assert(service.view().last.success and not service.view().active)
-- Crag portal uses option 2; a wrong menu is refused.
stand('es:4');meshes[291]=true;opener=function()return 0x032,menu32(926) end
assert(begin('zone:291'));run(4);assert(ids()=='01A 016 05B:0 05B:2',ids());service.command('cancel')
opener=function()return 0x032,menu32(14) end
assert(begin('zone:291'));run(3);assert(ids()=='01A' and #released==1)
-- Waypoints and portals must be learned first, by opening one normally.
-- Until then a same-zone trip is planned as a walk.
stand('wp:21');ok,extras=begin('wp:27');assert(ok and not extras);service.command('cancel')
local params=bits({32+21,32+15,32+166,32+4},{[1]=21,[3]=900});assert(service.incoming(menu34(5000,params))==nil)
assert(service.view().unlocks['wp:27']=='U' and service.view().unlocks['wp:28']=='L')
wait=0x05C;opener=function()return 0x034,menu34(5000,params) end
ok,extras=begin('wp:27');assert(ok and extras=='1 kinetic units');run(4)
local pick=21+2*128+7*2048
assert(ids()=='01A 114 016 05B:'..pick..' 05C 05B:0',ids());assert(injected[4].f['_unknown1']==32 and injected[5].f['X']==X.byId['wp:27'].landing.x)
local q=X.byId['wp:27'];current={zone=q.zone,x=q.x,y=q.y,z=q.z};run(5);service.command('cancel')
-- Another zone: final answer is the waypoint index.
stand('wp:21');meshes[267]=true;ok,extras=begin('wp:91');assert(ok and extras=='50 kinetic units');run(3)
assert(ids()=='01A 114 016 05B:'..(21+9*128+1*2048)..' 05B:91',ids());service.command('cancel')
-- Eschan Portal.
stand('ep:0');wait=0x052;params=bits({32,34},{[21]=5000});service.incoming(menu34(9100,params))
opener=function()return 0x034,menu34(9100,params) end
ok,extras=begin('ep:2');assert(ok and extras=='50 silt');run(4)
assert(ids()=='01A 016 114 05B:1 05C 05B:2',ids());assert(injected[4].f['_unknown1']==2 and injected[5].f['_unknown1']==131074)
service.command('cancel');assert(service.view().unlocks['ep:1']=='L')
-- Proto-Waypoint: same answer twice, field landing at the fount.
local function learn(id,params,number) stand(id);service.incoming(menu34(number,params));opener=function()return 0x034,menu34(number,params) end end
wait=0x05C;meshes[104]=true;learn('ps:248',bits({0,11},{[13]=500}),10012)
ok,extras=begin('pl:15');assert(ok and extras=='100 kinetic units',extras);run(3)
assert(ids()=='01A 05B:15 05B:15',ids());land('pl:15');service.command('cancel')
-- Enigmatic Device and the Jeuno waypoint.
params=bits({32+0,32+160},{[1]=1,[3]=900});meshes[258]=true;meshes[245]=true;learn('wp:1',params,5000)
ok,extras=begin('wp:300');assert(ok and extras=='150 kinetic units');run(3)
assert(ids()=='01A 114 016 05B:'..(1+11*128+1*2048)..' 05B:300',ids());service.command('cancel')
assert(service.view().unlocks['wp:301']=='L')
-- Runic Portal: climb the stairs first; standing pays option 1000+n.
meshes[52]=true;learn('rs:0',bits({32+3},{[13]=5000}),101);npc.x,npc.y,npc.z=125,64.4,-4.2
assert(service.incoming(menu34(101,bits({32+3},{[13]=5000})))==nil and service.view().unlocks['rl:3']=='U')
ok,extras=begin('rl:3');assert(ok and extras=='200 imperial standing');run(5)
assert(runs>10 and math.abs(current.y-60.5)<1.1 and ids()=='01A 05B:1003',ids()..' '..runs)
service.command('cancel')
-- A captain pays nothing. Assault orders open another menu and stop it.
stand('rs:0');npc.x,npc.y,npc.z=125,64.4,-4.2;opener=function()return 0x034,menu34(101,bits({32+3},{[13]=0,[17]=1})) end
assert(begin('rl:3'));run(5);assert(ids()=='01A 05B:3',ids());service.command('cancel')
stand('rs:0');npc.x,npc.y,npc.z=125,64.4,-4.2;opener=function()return 0x034,menu34(121,bits({},{[13]=5000})) end
service.observe=nil;local offered=begin('rl:3');if offered then run(5);assert(ids()=='01A' and not service.view().active) end
-- Back to Whitegate.
stand('rb:2');meshes[50]=true;opener=function()return 0x032,menu32(109) end
assert(begin('rw:0'));run(3);assert(ids()=='01A 05B:0 05B:1',ids());service.command('cancel')
-- Abyssea: city NPC to a maw, through it, a conflux, and out again.
learn('an:0',bits({64,97},{[5]=9000}),404);meshes[102]=true;meshes[132]=true
ok,extras=begin('al:0');assert(ok and extras=='200 cruor');run(4);assert(ids()=='01A 016 05B:260 05B:260',ids());service.command('cancel')
assert(service.view().unlocks['al:1']=='L' and service.view().unlocks['al:4']=='U')
stand('ag:0');opener=function()return 0x034,menu34(218,bits({},{})) end
assert(begin('ah:0'));run(3);assert(ids()=='01A 016 05B:0 05B:1',ids());land('ah:0');assert(service.view().active.walking);service.command('cancel')
learn('cx:1321',bits({128,130},{[29]=9000}),2132);npc.name='Veridical Conflux #01'
service.incoming(menu34(2132,bits({128,130},{[29]=9000})))
ok,extras=begin('cx:1323');assert(ok and extras=='150 cruor',extras);run(4)
assert(ids()=='01A 05B:1 05C 05B:3' and injected[2].f['_unknown1']==3,ids());service.command('cancel')
wait=0x052;stand('ax:0');opener=function()return 0x032,menu32(200) end
assert(begin('ay:0'));run(3);assert(ids()=='01A 016 05B:0 05B:1',ids());service.command('cancel')
-- NPC directory: other zones, by name or id, planned like a mark.
meshes[235]=true;local igsli=service.search('igsli','npc');assert(#igsli==1 and igsli[1].zone==235 and igsli[1].name=='Igsli (Bastok Markets)')
stand('us:0');current.x=current.x+40;npc=nil
assert(begin('Igsli') and service.view().active.dest.name=='Igsli (Bastok Markets)');service.command('cancel')
assert(begin(igsli[1].query));service.command('cancel')
local none,many=begin('Nomad Moogle');assert(not none and many:find('NPCs match',1,true))
none,many=begin('who:235:99999');assert(not none and many:find('not found',1,true))
assert(#service.search('ig','all')==0 or service.search('ig','all')[1].kind~='npc')
-- Switches and automatic warps off remove the links; saved with the profile.
stand('es:0');service.command('escha','off');assert(not begin('zone:288'));service.command('escha','on')
service.command('auto','off');assert(not begin('zone:288'));service.command('auto','on')
service.command('waypoints','off');service=start_service();service.command('status')
local v=service.view();assert(v.settings.waypoint==0 and v.settings.escha==1 and v.unlocks['wp:300']=='U')
assert(#service.search('Behemoth','unity')==1 and #service.search('','waypoint')==56 and #service.search('','abyssea')==84 and #service.search('','runic')==6 and #service.search('','proto')==26 and #service.search('','escha')==33)
io.open,os.rename,os.remove=open,rename,remove
remove(prefix..'-graph');remove(prefix..'-extra-test.tsv');remove(prefix..'-extra-test.tsv.bak')
print('Extra warps: Unity, Escha entrances, Eschan Portals, Waypoints, Proto-Waypoints, Runic Portals, Abyssea, NPC directory, unlock learning, balances and switches passed')
