-- Simulate a slow low-FPS load and plan without using installed meshes.
local events,now,messages={},0,{}
local m={x=584.03,y=559.42,z=-5.52}
local function byte(n) return string.char(n%256,math.floor(n/256)) end
local function vertex(x,y) return byte(0)..byte(x)..byte(0)..byte(y)..byte(0)..byte(0xc0c0) end
local floor='PNAV'..byte(1)..byte(4)..byte(1)..
    vertex(0x4411,0x440a)..vertex(0x4415,0x440a)..vertex(0x4415,0x440e)..vertex(0x4411,0x440e)..
    string.char(4)..byte(0)..byte(1)..byte(2)..byte(3)..string.rep(string.char(255),8)
local open,load=io.open,loadfile
io.open=function(path)
    if path=='./data/104.pnav' or path=='./data/105.pnav' then
        return {read=function() return floor end,close=function() end}
    end
end
package.loaded.resources={zones={[104]={en='Jugner Forest'},[105]={en='Batallia Downs'}}}
package.loaded.socket={gettime=function()return now end}
_addon={}
windower={addon_path='./',register_event=function(k,f)events[k]=f end,
    add_to_chat=function(_,s)messages[#messages+1]=s end,
    ffxi={get_info=function()return {zone=104}end,get_player=function()return {status=0}end,
    get_mob_by_target=function()return m end,run=function(x)assert(not x,'Unexpected movement')end}}
local loads,steps=0,0
loadfile=function(path,...)
    local f=assert(load(path,...))
    if path~='./modules/pnav.lua' then return f end
    return function()
        local nav=f()
        local realLoad,realStart=nav.load,nav.start
        local function slow(pause)
            for i=1,600 do now=now+.003;steps=steps+1;pause() end
        end
        nav.load=function(file,pause)loads=loads+1;slow(pause);return realLoad(file,pause) end
        nav.start=function(g,pos,pause)slow(pause);return realStart(g,pos,pause) end
        return nav
    end
end
dofile('PlayerNav.lua')
local cmd=events['addon command']
local function tick(n)
    for i=1,n do now=now+.06;events.prerender() end
end
tick(10)
assert(loads==1 and steps==10)
cmd('route','105')
tick(10)
assert(loads==1 and steps>=20 and steps<=40,'World work must stay within the frame slice')
local beforeCancel=steps
cmd('stop')
tick(10)
assert(loads==1 and steps==beforeCancel+10,'Cancelling a route discarded the cache load')
cmd('route','105')
tick(2700)
local log=table.concat(messages,'\n')
assert(log:find('PNAV checking world route...',1,true) and log:find('PNAV planning...',1,true),log)
assert(log:find('preview only',1,true) and not log:find('timed out',1,true),log)
assert(loads==1)
cmd('status')
assert(messages[#messages]:find('Loaded 104.pnav',1,true),messages[#messages])
local traces={}
io.open=function(p,mode)
    if p:find('^%./diagnostics/') and mode=='w' then
        return {write=function(_,v)traces[#traces+1]=v;return true end,flush=function()end,close=function()end}
    end
    if p=='./data/104.pnav' or p=='./data/105.pnav' then
        return {read=function() return floor end,close=function()end}
    end
end
cmd('begin');cmd('stop')
assert(table.concat(traces):find('destination_zone=105',1,true),'Resumed journey must log final destination, not first exit')
io.open,loadfile=open,load
print('Slow loading, cancellable world preflight, local planning and cache reuse OK')

-- Warming a future zone must not replace the current mesh or alter movement.
local oldOpen=io.open
local warmNow,loadedZones=0,{}
windower={addon_path='./',ffxi={get_info=function()return{zone=1}end}}
io.open=function(path)
    return {close=function()end}
end
local warmCache=dofile('modules/zone_mesh.lua')({load=function(path,pause)
    loadedZones[#loadedZones+1]=path
    for i=1,3 do warmNow=warmNow+.002;pause() end
    return {path=path}
end},{zones={}},function()return warmNow end)
local current=warmCache.get(1,warmCache.file(1),function()end)
for i=1,8 do warmNow=warmNow+.05;warmCache.warm(2) end
assert(warmCache.get(1,warmCache.file(1),function()end)==current)
assert(#loadedZones==2 and warmCache.status()=='Loaded 1.pnav')
io.open=oldOpen
print('Next-zone preloading retains current movement mesh and runs only once')

-- Crossing before the warm finishes transfers that exact worker. The
-- live load still checks the actual file bytes before using its result.
local realOpen=io.open
local t,work,finished,validations=0,0,0,0
local warmData='original'
io.open=function()return {close=function()end}end
local navMock={load=function(path,pause,prepared)
    if prepared then
        validations=validations+1
        if prepared.data==warmData then return prepared end
    end
    for i=1,5 do work=work+1;t=t+.003;pause() end
    finished=finished+1;return {data=warmData}
end,route_hash=function(g,pause)g.hash=123 end}
local c=dofile('modules/zone_mesh.lua')(navMock,{zones={}},function()return t end)
c.get(1,c.file(1),function()end)
c.warm(2);t=t+.05;c.warm(2)
assert(work==7 and finished==1)
c.reset(2)
local arrived=c.get(2,c.file(2),function()end)
assert(work==10 and finished==2 and validations==1 and arrived.hash==123,
    'Partially warmed loader must survive zoning and be verified on arrival')
c.warm(3);for i=1,8 do t=t+.05;c.warm(3) end
warmData='replacement'
c.reset(3)
assert(c.get(3,c.file(3),function()end).data=='replacement','Changed mesh reused stale preload')
io.open=realOpen
print('Partial preloads survive zoning and changed files are revalidated')

-- A severe spike must suspend rather than restart optional work, and
-- disabling preloads must not prevent mandatory zone arrival.
local preference,starts,parts,t,checks=nil,0,0,0,0
io.open=function(path,mode)
    if path=='./data/preload-mode.txt' then
        if mode=='w' then return {write=function(_,v) preference=v:match('%a+');return true end,close=function()return true end} end
        if preference then return {read=function()return preference end,close=function()return true end} end
        return
    end
    return {close=function()return true end}
end
local spikeNav={load=function(path,pause,prepared,stage)
    if prepared then checks=checks+1;return prepared end
    starts=starts+1
    if stage then stage('detail') end
    for i=1,3 do parts=parts+1;t=t+(i==1 and .300 or .001);pause() end
    return {path=path}
end}
local function newCache()return dofile('modules/zone_mesh.lua')(spikeNav,{zones={}},function()return t end)end
local c=newCache()
assert(c.mode()=='balanced')
assert(c.preference('off'):find('off') and newCache().mode()=='off')
assert(not c.warm(2) and starts==0)
c.preference('low')
assert(newCache().mode()=='low')
assert(not c.warm(2,nil,.005) and starts==0,'Respect foreground budget')
local notice=c.warm(2)
assert(notice and notice:find('deferred to arrival') and notice:find('detail') and parts==1)
for i=1,30 do t=t+.1;assert(not c.warm(2)) end
assert(parts==1 and starts==1,'Suspended worker should not keep spiking')
c.preference('off')
c.reset(2)
assert(c.get(2,c.file(2),function()end).path=='./data/2.pnav')
assert(starts==1 and parts==3 and checks==1,'Suspended worker lost on arrival')
c.preference('balanced')
local balanced=c.warm(3)
assert(balanced and balanced:find('deferred to arrival'))
io.open=realOpen
print('Preload preference, foreground budget, spike suspension and mandatory arrival verified')

local decodes=0
io.open=function()return {close=function()end}end
local cold=dofile('modules/zone_mesh.lua')({load=function(path,pause,prepared,stage)
    if prepared then return prepared end
    if stage then stage('decode-cold') end
    decodes=decodes+1
    return {path=path}
end},{zones={}},function()return t end)
assert(cold.warm(2):find('avoid_moving_decode'))
for i=1,20 do t=t+.1;cold.warm(2) end
assert(decodes==0)
cold.reset(2);assert(cold.get(2,cold.file(2),function()end))
assert(decodes==1,'Arrival should resume the parked decoder once')
io.open=realOpen
print('Cold compressed next-zone decoder stays parked until stationary arrival')
