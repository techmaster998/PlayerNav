-- Display-only future-leg planner. At most one unloaded mesh is held, and
-- it never enters the movement cache or changes the itinerary/steering.
return function(view,nav,map,load,clock,render,name,notice)
    local M={}
    local task,kind,key,request,deadline,result,renderMode
    local nextTick=0
    local visible=false
    local entries,slots,serial,currentId={}, {},0,nil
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
        local slot=slots[oldest];entries[oldest]=nil;slots[oldest]=nil
        slots[mode]=slot;return slot
    end
    local function drop() task=nil;kind=nil;key=nil;request=nil;renderMode=nil end
    local function pause() if clock()>=deadline then coroutine.yield() end end
    local function nextLeg(req)
        local mesh=load(req.zone,pause)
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
        local tile=map.tile(nav,mesh,route,req.origin,pause,true)
        if tile then return {map=tile,distance=distance} end
    end
    local function wanted(mode)
        local id,rev,signature=view.identity(mode)
        if not id then return end
        return ('%s:%s:%s'):format(id,signature or rev,mode),id,rev
    end
    function M.get(mode)
        if not mode then return result end
        local e=entries[mode]
        if e then
            serial=serial+1;e.age=serial
            local k,_,rev=wanted(mode)
            if e.value.key==k then e.value.revision=rev end
            return e.value
        end
    end
    function M.cancel() drop() end
    function M.busy() return visible and task~=nil end
    function M.clear() drop();result=nil;entries={};slots={};currentId=nil end
    local function ready(mode)
        local e=entries[mode]
        return e and e.value.key==wanted(mode)
    end
    local function startRender(mode)
        drop();kind='render';renderMode=mode;key=wanted(mode)
        local snapshot=view.snapshot()
        local slot=slot_for(mode)
        task=coroutine.create(function()return render(snapshot,mode,name,pause,slot)end)
    end
    function M.tick(mode,allow,now,companion)
        visible=not not mode
        if not mode then
            -- Tab changes do not invalidate a texture. Pause an in-flight
            -- texture render, but never retain a hidden extra zone mesh.
            if kind=='preview' or not allow then drop() end
            return
        end
        local id,revision=view.identity()
        if not id then M.clear();return end
        if currentId~=id then M.clear();currentId=id end
        if task and ((kind=='render' and key~=wanted(renderMode)) or
            (kind=='preview' and ((mode~='atlas' and mode~='game-atlas') or not view.preview_valid(request)))) then drop() end
        if not allow then
            if task then drop() end
            return
        end
        if now<nextTick then return end
        nextTick=now+.025
        local visibleReady=ready(mode)
        if visibleReady then result=M.get(mode) end
        if not visibleReady and not (kind=='render' and renderMode==mode) then
            startRender(mode)
        elseif not task and companion and companion~=mode and not ready(companion) then
            -- Render the other tab once, ahead of a click; use the same
            -- captured route tiles and projections as the visible atlas.
            startRender(companion)
        elseif not task and (mode=='atlas' or mode=='game-atlas') then
            local req=view.preview_request()
            if req then request=req;kind='preview';task=coroutine.create(function()return nextLeg(req)end) end
        end
        if not task then return end
        local started=clock()
        deadline=started+.001
        local ok,value=coroutine.resume(task)
        if not ok or coroutine.status(task)=='dead' then
            if not ok and notice then notice('MAP_PREVIEW_FAILED',tostring(value)) end
            if kind=='render' then
                local _,_,rev=wanted(renderMode)
                local v
                if ok and value then value.key=key;value.slot=slots[renderMode];value.revision=rev;v=value
                else v={id=id,revision=rev,mode=renderMode,failed=true,key=key} end
                serial=serial+1;entries[renderMode]={value=v,age=serial}
                if renderMode==mode then result=v end
            elseif kind=='preview' then
                view.preview_publish(request,ok and value or nil)
            end
            drop()
        end
        local duration=clock()-started
        if duration>.012 then nextTick=now+math.min(.5,duration*4) end
    end
    return M
end
