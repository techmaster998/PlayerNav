local now=0
local view=assert(loadfile('modules/journey_view.lua'))()(function()return now end)
local function p(x,y,z) return {x=x,y=y or 0,z=z or 0} end
local target=p(40);target.zone=1;target.name='Church'
local function near(a,b) assert(math.abs(a-b)<.001,('%s ~= %s'):format(a,b)) end
view.begin(1,p(0),target,false)
view.itinerary({
    {from=1,to=2,a=p(20),b=p(22),arrival=p(1000)},
    {from=2,to=1,a=p(1030),b=p(1032),arrival=p(10)},
})
local s=view.snapshot()
assert(#s.legs==3 and s.legs[1].zone==1 and s.legs[2].zone==2 and s.legs[3].zone==1)
near(s.remaining,84)
assert(s.rough and s.totalEta and not s.measured)
local route={p(20),p(10,10),p(0)}
local map={path='cache.bmp'}
view.plan(1,route,math.sqrt(200)*2,p(0),{a=p(20),b=p(22)},map)
local job={zone=1,route=route}
s=view.snapshot(job,p(0))
assert(s.legs[1].source=='mesh' and s.legs[2].source=='direct' and s.map==map)
near(s.remaining,math.sqrt(200)*2+64)
for i=0,4 do now=i;view.sample(now,job,p(i*4)) end
s=view.snapshot(job,p(16))
near(s.travelled,16);near(s.speed,4);assert(s.measured)
route[3]=nil;route[2]=nil
near(view.snapshot(job,p(16)).legs[1].remaining,6)
now=5;view.sample(now,job,p(16));near(view.snapshot().stationary,1)
view.count('detours');view.count('recoveries');view.count('catchups')
view.cross(now)
now=9;view.enter(2,now)
s=view.snapshot({zone=2},p(1000))
assert(s.index==2 and s.complete==1 and s.legs[1].elapsed==9 and not s.map)
near(s.travelled,16)
now=10;view.sample(now,{zone=2},p(1000))
now=11;view.sample(now,{zone=2},p(1004))
now=12;view.sample(now,{zone=2},p(5000)) -- teleport ignored
near(view.snapshot().travelled,20)
view.plan(2,{p(1030),p(1004)},26,p(1004),{a=p(1030),b=p(1032)})
now=25;view.enter(1,now)
view.plan(1,{p(40),p(10)},30,p(10))
now=35;view.finish('PNAV arrived | 0.1 yalms')
s=view.snapshot()
assert(s.success and not s.active and s.complete==3 and s.eta==0 and s.totalEta==35 and s.progress==1)
assert(s.detours==1 and s.recoveries==1 and s.catchups==1)
-- A world preview ends without starting movement. Future estimates survive.
view.begin(1,p(0),{zone=2},true)
assert(view.snapshot().unknown)
view.itinerary({{from=1,to=2,a=p(8),b=p(10),arrival=p(1000)}})
view.plan(1,{p(8)},8,p(0),{a=p(8),b=p(10)},map)
view.finish('PNAV A* | preview only.')
s=view.snapshot()
assert(s.preview and not s.active and not s.success and s.legs[2].source=='arrival' and s.eta>0 and s.totalEta==s.eta)
near(s.travelled,0)
assert(not view.preview_request(),'Zone-only arrival needs no mesh load')
view.begin(1,p(0),{zone=3,x=40,y=0,z=0},false)
view.itinerary({{from=1,to=2,a=p(8),b=p(10),arrival=p(1000)},
                {from=2,to=3,a=p(1030),b=p(1032),arrival=p(5)}})
view.plan(1,{p(8)},8,p(0),{a=p(8),b=p(10),arrival=p(1000)},map)
local req=view.preview_request()
assert(req.zone==2 and req.index==2)
assert(view.preview_publish(req,{map=map,distance=42}))
s=view.snapshot()
assert(s.legs[2].source=='preview' and s.legs[2].distance==44 and s.legs[2].map==map and s.rough)
local finalReq=view.preview_request()
assert(finalReq.zone==3)
view.enter(2,now)
s=view.snapshot()
assert(s.index==2 and s.legs[1].completed and s.legs[1].map==map and s.legs[2].map==map)
assert(not view.preview_publish(req,{map=map,distance=1000}),'Stale result must not overwrite arrived leg')
view.plan(2,{p(1030)},30,p(1000),{a=p(1030),b=p(1032),arrival=p(7)},map)
assert(not view.preview_valid(finalReq),'Changed arrival invalidates the next preview')
local updated=view.preview_request();assert(updated.origin.x==7)
view.finish('Stopped')
assert(not view.preview_valid(updated) and not view.preview_request())
view.begin(1,p(0),{zone=2,x=9,y=9},false)
assert(view.snapshot().unknown)
view.itinerary({{from=1,to=2,a=p(1),b=p(2)}})
assert(view.snapshot().unknown and not view.snapshot().eta)
view.finish('Stopped')
assert(not view.snapshot().success)
print('Journey analytics: ordered/repeated zones, mesh and rough ETAs, motion sampling, transitions, preview, failure OK')

view.begin(1,p(0),{zone=3,x=40,y=0,z=0},false)
local legs={{from=1,to=2,a=p(8),b=p(10),arrival=p(1000)},
            {from=2,to=3,a=p(1030),b=p(1032),arrival=p(5),cached={distance=55,map=map}}}
legs.finalCached={distance=48,map=map,live=true}
view.itinerary(legs)
s=view.snapshot()
assert(s.legs[2].source=='offline' and s.legs[2].distance==57 and s.legs[2].map==map)
assert(s.legs[3].source=='preview' and s.legs[3].distance==48 and not view.preview_request())
print('Static intermediate and live final routes already available before departure')

-- Manager coordinates are written with finite precision. Keep a cached
-- future leg across sub-cell float rounding, but not a real change of floor.
view.plan(1,{p(8)},8,p(0),{a=p(8),b=p(10),arrival=p(1000.001,0,.000001)},map)
assert(view.snapshot().legs[2].map==map and view.snapshot().legs[2].source=='offline')
view.plan(1,{p(8)},8,p(0),{a=p(8),b=p(10),arrival=p(1000,0,.5)},map)
assert(view.snapshot().legs[2].source=='direct' and not view.snapshot().legs[2].map)
print('Rounded cached arrival retained; meaningful floor shift invalidated')
