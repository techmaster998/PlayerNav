local viewFactory=assert(loadfile('modules/journey_view.lua'))()
local previewFactory=assert(loadfile('modules/journey_preview.lua'))()
local now=0
local view=viewFactory(function()return now end)
local function p(x,y,z)return{x=x,y=y or 0,z=z or 0}end
local loads,renders,plans,fail=0,0,0,false
local itinerary
local function clock()now=now+.0005;return now end
local map={tile=function(nav,mesh,route,origin,pause)
    pause();return {pixels='tile'}
end}
local nav={route_hash=function(g,pause)pause();return 1234+g.zone end,
    start=function(g,p,pause)pause();return{id=1}end,
    goal=function(g,p,pause)pause();return{id=2}end,
    pair=function(g,a,b,pause)pause();return a.id,b.id end,
    plan=function(g,a,b,p,pause)plans=plans+1;pause();if not fail then return {p} end end}
local worker=previewFactory(view,nav,map,function(z,pause)
    loads=loads+1;pause();pause();return{zone=z}
end,clock,function(s,mode,name,pause)
    renders=renders+1;pause();pause();return{id=s.id,revision=s.mapRevision,mode=mode,path='atlas.bmp'}
end,function(z)return 'zone '..z end)
local function start()
    view.begin(1,p(0),{zone=3,x=50,y=0,z=0},false)
    itinerary={{from=1,to=2,a=p(10),b=p(11),arrival=p(100)},
                    {from=2,to=3,a=p(130),b=p(131),arrival=p(10)}}
    view.itinerary(itinerary)
    view.plan(1,{p(10)},10,p(0),{a=p(10),b=p(11),arrival=p(100)},{pixels='current'})
end
local function tick(mode,allow,n)
    for _=1,n do now=now+.03;worker.tick(mode,allow,now) end
end
start()
tick(nil,true,100);assert(loads==0 and renders==0)
tick('atlas',false,100);assert(loads==0 and renders==0)
tick('local',true,100);assert(loads==0 and renders==1 and worker.get().mode=='local')
tick('atlas',true,200)
local s=view.snapshot()
assert(loads==2 and plans==2 and renders==4 and s.legs[2].source=='preview' and s.legs[3].source=='preview')
assert(itinerary[2].cached.hash==1236 and itinerary[2].cached.route[1].x==130)
assert(itinerary.finalCached.hash==1237 and itinerary.finalCached.route[1].x==50)
assert(worker.get().revision==s.mapRevision)
local oldLoads,oldRenders=loads,renders
tick('atlas',true,100)
assert(loads==oldLoads and renders==oldRenders,'Unchanged map must not redraw')
tick('local',true,100)
local l=assert(worker.get('local'));local a=assert(worker.get('atlas'))
assert(l.slot~=a.slot)
oldRenders=renders
tick(nil,true,100);tick('atlas',true,100);tick('local',true,100);tick('atlas',true,100)
assert(renders==oldRenders and worker.get('atlas')==a and worker.get('local')==l,'Map view switches must reuse both renders')
view.enter(2,now)
worker.cancel();assert(worker.get().id==s.id)
tick('atlas',false,100);assert(renders==oldRenders,'Do not render while live loading')
view.plan(2,{p(130)},30,p(100),{a=p(130),b=p(131),arrival=p(10)},{pixels='live'})
tick('atlas',true,100);assert(worker.get().revision==view.snapshot().mapRevision)
-- Route cancellation and failed previews retain honest rough estimates.
start();worker.clear();fail=true
tick('game-atlas',true,200)
s=view.snapshot();assert(s.legs[2].previewFailed and s.legs[3].previewFailed and s.legs[2].source=='direct')
local n=loads;tick('atlas',true,100);assert(loads==n,'Failed previews should not retry every frame')
start();worker.clear();tick('atlas',true,4);view.finish('Stopped')
n=loads;tick('atlas',true,100);assert(loads==n and not view.snapshot().legs[2].map)
print('Display worker: on-demand budgeted future planning, no redraw loop, live priority, failure and cancellation OK')

-- Both views render ahead of the click, and a later future-zone update
-- must not invalidate the current leg's unchanged image.
start();worker.clear();fail=false
for i=1,250 do now=now+.03;worker.tick('atlas',true,now,'local') end
local localImage=assert(worker.get('local'))
local atlasImage=assert(worker.get('atlas'))
assert(localImage.path and atlasImage.path)
local before=renders
tick('local',true,100);tick('atlas',true,100)
assert(renders==before and worker.get('local')==localImage)
start();worker.clear()
tick('local',true,100)
localImage=worker.get('local');before=renders
local req=view.preview_request()
assert(view.preview_publish(req,{map={pixels='future'},distance=30}))
tick('local',true,100)
assert(renders==before and worker.get('local')==localImage and localImage.revision==view.snapshot().mapRevision)
print('Companion pre-render and per-leg texture invalidation passed')

-- Interrupt a visible render with its companion, hide the panel, and
-- temporarily prioritize live movement. Both workers resume, no restart.
start();worker.clear();before=renders
tick('atlas',true,1);tick('local',true,1)
tick(nil,true,10);tick('atlas',false,10)
tick('atlas',true,2)
local completedAtlas=worker.get('atlas')
tick('local',true,20)
assert(completedAtlas and worker.get('local') and renders==before+2,'Interrupted render restarted unnecessarily')
-- An old local map must not be displayed as the new current zone.
view.enter(2,now)
assert(not worker.get('local'),'Previous zone texture shown as new zone')
print('Interrupted view workers resume and old-zone local textures are rejected')

-- With balanced preload, routes are planned even when GUI is minimized or
-- the user watches the current area. The exact same itinerary survives the
-- zone-change handler's table.remove and no future path gets recalculated.
start();worker.clear();before=renders;local oldPlans=plans
for i=1,200 do now=now+.03;worker.tick(nil,true,now,nil,false,.001) end
assert(renders==before and plans==oldPlans+2)
local nextRoute=assert(itinerary[2].cached)
local finalRoute=assert(itinerary.finalCached)
view.enter(2,now);table.remove(itinerary,1);worker.cancel()
assert(itinerary[1].cached==nextRoute and itinerary.finalCached==finalRoute)
for i=1,100 do now=now+.03;worker.tick(nil,true,now,nil,false,.001) end
assert(plans==oldPlans+2,'A planned future leg was calculated again after zoning')
view.enter(3,now);table.remove(itinerary,1)
assert(itinerary.finalCached==finalRoute)
print('Hidden background route cache survives intermediate and final zone transitions')

-- A gate correction invalidates only the old predicted arrival's plan.
start();worker.clear()
for i=1,200 do now=now+.03;worker.tick(nil,true,now,nil,false,.001) end
finalRoute=assert(itinerary.finalCached)
itinerary[1].arrival=p(101)
view.plan(1,{p(10)},10,p(0),itinerary[1],{pixels='corrected'})
assert(not itinerary[2].cached and itinerary.finalCached==finalRoute)
assert(view.preview_request().origin.x==101)
print('Changed arrival invalidates only its affected cached route')

-- A future-leg planner must not decompress a cold zone while navigating.
start()
local decoded=0
local parked=previewFactory(view,nav,map,function(z,pause,stage)
    stage('decode-cold');decoded=decoded+1;return {zone=z}
end,clock,function(s,mode,name,pause)
    return {id=s.id,revision=s.mapRevision,mode=mode,path='atlas.bmp'}
end,function(z)return 'zone '..z end)
for i=1,100 do now=now+.03;parked.tick('atlas',true,now,nil,false,.001) end
assert(decoded==0 and not parked.busy())
for i=1,100 do now=now+.03;parked.tick('atlas',true,now,nil,true,.001) end
assert(decoded>=1,'Stopped preview should resume parked decoder')
print('Future route cold decoding is deferred while moving')
