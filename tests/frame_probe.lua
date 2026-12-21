local factory=assert(loadfile('modules/FrameProbe.lua'))('module')
local clock=function()return 1 end
local last,output,opens=nil,'',0
local original=io.open
io.open=function(path,mode)
    opens=opens+1
    if mode=='rb' then return end
    assert(mode=='wb' and path:find('frames-',1,true))
    return {write=function(self,s)output=output..s;return true end,close=function()return true end}
end
local probe=factory('',function()return true end,function(s)last=s end,'test')
probe.command(1,'../invalid');assert(not probe.active)
probe.command(1,'trial');probe.frame(100,'following')
probe.gui=1;probe.worker=2;probe.bind=3;probe.warm=50;probe.measured(.06,'following');probe.kind='future-route'
probe.frame(100.120,'settle');assert(opens==0)
probe.frame(101.000,'idle')
assert(not probe.active and last:find('2 gaps',1,true))
assert(output:find('120.000\tfollowing\t1.000\t2.000\t3.000\t4.000\t50.000\t60.000',1,true))
assert(output:find('880.000\tsettle\t0.000',1,true))
probe.command(5);probe.frame(1,'idle');probe.command('cancel');assert(not probe.active)
probe.command(5);probe.frame(1,'idle');probe.frame(.5,'idle');assert(not probe.active)
local events,now={},0
_addon={}
package.loaded.socket={gettime=function()return now end}
windower={addon_path='./',register_event=function(k,f)events[k]=f end,add_to_chat=function(_,s)last=s end}
dofile('modules/FrameProbe.lua')
events['addon command']('1','off')
events.prerender();now=1;events.prerender()
assert(output:find('observer-1',1,true) and last:find('1 gaps',1,true))
-- Multiple registrations must run in order, unlike the older one-handler mocks.
local callbacks={}
package.loaded.resources={zones={}}
windower.register_event=function(k,f)
    if k=='prerender' then callbacks[#callbacks+1]=f else events[k]=f end
end
windower.ffxi={get_info=function()return {zone=0}end,get_player=function()return nil end,get_mob_by_target=function()return nil end}
io.open=function()end
dofile('PlayerNav.lua')
assert(#callbacks==3)
io.open=function(path,mode)
    if mode=='rb' then return end
    return {write=function(self,s)output=output..s;return true end,close=function()return true end}
end
events['addon command']('log','profile')
for i=1,40 do now=now+.033;for _,cb in ipairs(callbacks)do cb()end end
events['addon command']('log','endprofile')
assert(output:find('\tidle\t',1,true) and output:find(_addon.version,1,true))
events['addon command']('log','profile')
for i=1,10 do now=now+.033;for _,cb in ipairs(callbacks)do cb()end end
events.logout()
assert(package.loaded.PlayerNavFrameProbe==nil and last:find('gaps',1,true))
io.open=original
print('Frame attribution, cancellation, clock rollback, independent observer and all PlayerNav callbacks OK')
