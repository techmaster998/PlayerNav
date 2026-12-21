-- Future-leg planner and independent image worker. At most one extra
-- mesh is held here. Publish fingerprinted corridors to the current itinerary;
-- the live follower must still verify each one against the actual arrival.
return function(view,nav,map,load,clock,render,name,notice)
    local M={}
    local deadline,result,preview,request
    local idleFrame,parked=false,false
    local nextTick=0
    local entries,slots,jobs,serial,currentId={}, {},{},0,nil
    local function slot_for(mode)
        if slots[mode] then return slots[mode] end
        local used={}
        for _,slot in pairs(slots) do used[slot]=true end
        for i=1,8 do if not used[i] then slots[mode]=i;return i end end
        local oldest,age
        for m,e in pairs(entries) do
            if not age or e.age<age then oldest,age=m,e.age end
        end
        if not oldest then for m in pairs(slots) do oldest=m;break end end
        local slot=slots[oldest];entries[oldest]=nil;slots[oldest]=nil;jobs[oldest]=nil
        slots[mode]=slot;return slot
    end
    local function dropPreview() preview=nil;request=nil;parked=false end
    local function pause() if clock()>=deadline then coroutine.yield() end end
    local function nextLeg(req)
        local mesh=load(req.zone,pause,function(stage)
            if stage=='decode-cold' then
                while not idleFrame do parked=true;coroutine.yield() end
                parked=false
            end
            pause()
        end)
        if not mesh then return end
        local start=nav.start(mesh,req.origin,pause)
        local goal=nav.goal(mesh,req.goal,pause)
        local first,last=nav.pair(mesh,start,goal,pause)
        if not first then return end
        local route=nav.plan(mesh,first,last,goal.approach or req.goal,pause)
        if not route then return end
        local distance,prev=0,req.origin
        for i=#route,1,-1 do
            local p=route[i]
            distance=distance+math.sqrt((p.x-prev.x)^2+(p.y-prev.y)^2)
            prev=p
            if i%32==0 then pause() end
        end
        local tile=map.capture and map.capture(route,req.origin,pause) or map.tile(nav,mesh,route,req.origin,pause,true)
        -- Capture the actual corridor before releasing the mesh. A render
        -- failure must not discard usable path data.
        return {route=route,origin=req.origin,hash=nav.route_hash(mesh,pause),
            map=tile,distance=distance,live=true}
    end
    local function wanted(mode)
        local id,rev,signature=view.identity(mode)
        if not id then return end
        return ('%s:%s:%s'):format(id,signature or rev,mode),id,rev,signature and signature:match('^%d+:%d+:')
    end
    function M.get(mode)
        if not mode then return result end
        local e=entries[mode]
        if e then
            serial=serial+1;e.age=serial
            local k,id,rev,leg=wanted(mode)
            if e.value.id~=id or (leg and leg~=e.leg) then return end
            if e.value.key==k then e.value.revision=rev end
            return e.value
        end
    end
    function M.cancel() dropPreview();jobs={} end
    -- Only future mesh planning blocks the warm cache. Texture-only work
    -- is independent and can share alternate frames with mesh preloading.
    function M.busy() return preview~=nil and not parked end
    function M.clear() M.cancel();result=nil;entries={};slots={};currentId=nil end
    local function ready(mode)
        local e=entries[mode]
        return e and e.value.key==wanted(mode)
    end
    local function startRender(mode)
        local k,_,_,leg=wanted(mode)
        local snapshot=view.snapshot()
        local slot=slot_for(mode)
        -- Retain the visible and companion jobs. If the user jumps to a
        -- third mode, evict the oldest suspended render, not its image.
        local count,oldest,age=0
        for m,j in pairs(jobs) do
            count=count+1
            if not age or j.age<age then oldest,age=m,j.age end
        end
        if count>=2 then jobs[oldest]=nil end
        serial=serial+1
        jobs[mode]={key=k,leg=leg,age=serial,started=clock(),work=0,task=coroutine.create(function()
            return render(snapshot,mode,name,pause,slot)
        end)}
        return jobs[mode]
    end
    function M.tick(mode,allow,now,companion,idle,background)
        idleFrame=not not idle
        local wantFuture=mode=='atlas' or mode=='game-atlas' or type(background)=='number'
        local id=view.identity()
        if not id then M.clear();return end
        if currentId~=id then M.clear();currentId=id;nextTick=0 end
        for m,j in pairs(jobs) do if j.key~=wanted(m) then jobs[m]=nil end end
        if preview and (not wantFuture or not allow or not view.preview_valid(request)) then dropPreview() end
        -- A hidden window or live planning pauses pure image work without
        -- destroying completed pixels or the in-progress render.
        if (not mode and not wantFuture) or not allow or now<nextTick then return end
        nextTick=now+.016
        local visibleReady=mode and ready(mode)
        if visibleReady then result=M.get(mode) end
        local job,renderMode
        if mode and not visibleReady then renderMode=mode
        elseif mode and companion and companion~=mode and not ready(companion) then renderMode=companion end
        if renderMode then
            job=jobs[renderMode] or startRender(renderMode)
            serial=serial+1;job.age=serial
        elseif wantFuture then
            if not preview then
                local req=view.preview_request()
                if req then request=req;preview=coroutine.create(function()return nextLeg(req)end) end
            end
        end
        local task=job and job.task or (not renderMode and (not parked or idleFrame) and preview)
        if not task then return end
        local started=clock()
        deadline=started+(idle and .004 or (job and .0015 or type(background)=='number' and background or .0015))
        local ok,value=coroutine.resume(task)
        if job then job.work=job.work+clock()-started end
        local completed
        if not ok or coroutine.status(task)=='dead' then
            if not ok and notice then notice('MAP_PREVIEW_FAILED',tostring(value)) end
            if job then
                local _,_,rev=wanted(renderMode)
                local v
                if ok and value then value.key=job.key;value.slot=slots[renderMode];value.revision=rev;v=value
                else v={id=id,revision=rev,mode=renderMode,failed=true,key=job.key} end
                serial=serial+1;entries[renderMode]={value=v,age=serial,leg=job.leg}
                if renderMode==mode then result=v end
                jobs[renderMode]=nil
                completed=renderMode
                if notice then notice('MAP_TIMING',('mode=%s seconds=%.3f callback_seconds=%.3f success=%s'):format(renderMode,clock()-job.started,job.work,tostring(ok and value~=nil))) end
            else
                local accepted=view.preview_publish(request,ok and value or nil)
                if accepted and notice then
                    notice('ROUTE_CACHE',('zone=%d result=%s points=%d'):format(request.zone,
                        ok and value and value.route and 'stored' or 'unavailable',
                        ok and value and value.route and #value.route or 0))
                end
                dropPreview()
            end
        end
        local duration=clock()-started
        if duration>.012 then nextTick=now+math.min(.5,duration*4) end
        local probe=package.loaded.PlayerNavFrameProbe
        if probe then
            probe.worker=duration*1000
            probe.kind=job and renderMode or 'future-route'
        end
        return completed,true
    end
    return M
end
