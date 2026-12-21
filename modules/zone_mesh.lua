-- One full zone per cache, including all transitions between its maps.
return function(nav,res,clock)
    local dir=windower.addon_path..'data/'
    local current,loaded,path,task,deadline,checked
    local warm
    local nextCheck=0
    local M={}
    local modePath=dir..'preload-mode.txt'
    local modes={
        balanced={slice=.001,interval=.012,slow=.050,strikes=3,critical=.250,frameBudget=.006},
        low={slice=.0005,interval=.075,slow=.040,strikes=1,critical=.100,frameBudget=.003},
        off={}
    }
    local mode='balanced'
    do
        local f=io.open(modePath,'r')
        if f then
            local v=f.read and f:read('*l');f:close()
            if modes[v] then mode=v end
        end
    end
    function M.mode() return mode end
    function M.preference(value)
        if not value or value=='status' then return 'Background preload: '..mode end
        value=tostring(value):lower()
        if not modes[value] then return 'Use //pn preload balanced | low | off | status.' end
        if value==mode then return 'Background preload: '..mode end
        mode=value
        if warm then warm.strikes=0;warm.deferred=nil;warm.next=0 end
        local f=io.open(modePath,'w')
        if f then
            local ok=f:write(mode..'\n');local closed=f:close()
            if ok and closed then return 'Background preload: '..mode end
        end
        return 'Background preload: '..mode..' (session only; could not save preference).'
    end
    local function exists(file)
        local f=io.open(file,'rb')
        if f then f:close();return true end
    end
    local function resolve(z)
        local record=res.zones and res.zones[z]
        if record and record.en and not record.en:find('[<>:"/\\|?*]') then
            local named=dir..record.en..' - '..z..'.pnav'
            if exists(named) then return named end
        end
        local legacy=dir..z..'.pnav'
        if exists(legacy) then return legacy end
    end
    function M.reset(entering)
        current,loaded,path,task,checked=nil,nil,nil,nil,nil
        if not warm or warm.zone~=entering then warm=nil end
    end
    function M.file(z,force)
        return (not force and current==z and loaded and path) or resolve(z)
    end
    local function begin(z,file)
        local arriving=warm and warm.zone==z and warm.file==file and warm
        M.reset()
        current,path,checked=z,file,true
        if file then
            task=coroutine.create(function()
                local function pause() if clock()>=deadline then coroutine.yield() end end
                local prepared
                if arriving then
                    -- Resume a partially completed preload instead of throwing
                    -- away forty seconds of work at the zone boundary.
                    prepared=arriving.mesh
                    while arriving.task do
                        local ok,result=coroutine.resume(arriving.task)
                        if not ok then arriving.task=nil;break end
                        if coroutine.status(arriving.task)=='dead' then
                            prepared=result;arriving.task=nil
                        else coroutine.yield() end
                    end
                end
                -- Reread and compare actual payload bytes; installing/rebaking
                -- a zone while walking cannot reuse stale warmed geometry.
                return nav.load(file,pause,prepared)
            end)
        end
    end
    local function step(slice)
        deadline=clock()+slice
        local ok,result=coroutine.resume(task)
        if not ok then task=nil;return result end
        if coroutine.status(task)=='dead' then loaded=result;task=nil end
    end
    function M.get(z,file,pause,force)
        if force then warm=nil end
        if force or current~=z or path~=file or (not loaded and not task) then
            begin(z,file)
        end
        -- Resume the idle loader. If a route is cancelled, its loader stays
        -- owned by the cache and can continue on subsequent idle frames.
        while task do
            local err=step(.002)
            if err then error(err,0) end
            if task then pause() end
        end
        return loaded
    end
    -- Warm only the next zone, at low priority while walking. Completed
    -- data enters nav's bounded byte-exact cache; arrival rereads the file.
    -- A small budget is cooperative, not a hard deadline: Lua GC, disk
    -- access and native calls can overrun it. Suspend repeated overruns
    -- for the rest of this leg and transfer the paused worker on arrival.
    function M.warm(z,slice,frameSpent)
        if not z or z==current or mode=='off' then return end
        local policy=modes[mode]
        if frameSpent and frameSpent>=policy.frameBudget then return end
        if not warm or warm.zone~=z then
            local file=resolve(z)
            local w={zone=z,file=file,next=0,spikes=0,strikes=0,maxSlice=0,
                stage='opening',work=0,steps=0,started=clock()}
            warm=w
            if file then
                w.task=coroutine.create(function()
                    local function pause()if clock()>=deadline then coroutine.yield() end end
                    local function stage(name)
                        w.stage=name
                        if name=='decode-cold' then
                            -- Cold Lua decompression can trigger a long GC
                            -- pause even with frequent cooperative yields.
                            -- Resume this exact worker on stationary arrival.
                            w.cold=true;coroutine.yield();w.cold=nil
                        end
                        pause()
                    end
                    local mesh=nav.load(file,pause,nil,stage)
                    if mesh and nav.route_hash then stage('fingerprint');nav.route_hash(mesh,pause) end
                    return mesh
                end)
            end
        end
        if not warm.task or warm.deferred or warm.cold then return end
        local started=clock()
        if started<warm.next then return end
        local budget=math.min(slice or policy.slice,policy.slice)
        deadline=started+budget
        local firstStage=warm.stage
        local ok,result=coroutine.resume(warm.task)
        local duration=math.max(0,clock()-started)
        local probe=package.loaded.PlayerNavFrameProbe
        if probe then probe.warm=duration*1000 end
        warm.steps=warm.steps+1;warm.work=warm.work+duration
        warm.maxSlice=math.max(warm.maxSlice,duration)
        warm.next=clock()+policy.interval
        if duration>.012 then warm.next=math.max(warm.next,clock()+math.min(1,duration*4)) end
        if duration>=policy.slow then
            warm.spikes=warm.spikes+1;warm.strikes=warm.strikes+1
        end
        if not ok then warm.task=nil;return 'Zone '..z..' preload unavailable: '..tostring(result) end
        if coroutine.status(warm.task)=='dead' then
            warm.task=nil;warm.mesh=result
            if result then
                return ('Zone %d preloaded. mode=%s slow_slices=%d max_slow_slice_ms=%.1f steps=%d work_seconds=%.3f'):format(
                    z,mode,warm.spikes,1000*warm.maxSlice,warm.steps,warm.work)
            end
        elseif warm.cold then
            warm.deferred=true
            return ('Zone %d preload deferred to arrival. mode=%s stage=decode-cold reason=avoid_moving_decode'):format(z,mode)
        elseif duration>=policy.critical or warm.strikes>=policy.strikes then
            warm.deferred=true
            return ('Zone %d preload deferred to arrival. mode=%s stage=%s->%s slow_slices=%d max_slow_slice_ms=%.1f steps=%d work_seconds=%.3f'):format(
                z,mode,firstStage,warm.stage,warm.spikes,1000*warm.maxSlice,warm.steps,warm.work)
        end
    end
    function M.tick(now)
        warm=nil
        if checked and not task and now<nextCheck then return end
        nextCheck=now+1
        local info=windower.ffxi.get_info()
        local z=info and info.zone
        if not z or z==0 then return end
        if current~=z or not checked then begin(z,resolve(z)) end
        if task then
            local err=step(.001)
            if err then return 'PNAV load failed: '..tostring(err) end
        end
    end
    function M.status()
        if path then return (loaded and 'Loaded ' or task and 'Loading ' or 'Selected ')..path:sub(#dir+1) end
    end

    -- Optional viewer index. Match the exact PNAV bytes, even across rebakes
    -- with an unchanged polygon count. No character positions are recorded.
    function M.index(g,file,pause)
        if not windower.ffxi.get_map_data then return 'Map lookup unavailable.' end
        local hash=0
        for i=1,#g.data do
            hash=(hash*31+g.data:byte(i))%2147483647
            if i%2048==0 then pause() end
        end
        local ids,seen,count={},{},0
        for i=0,g.count-1 do
            local id=windower.ffxi.get_map_data(g.cx[i],g.cy[i],g.cz[i])
            if type(id)~='number' or id<0 or id>255 or id%1~=0 then return 'Invalid map ID. Index not saved.' end
            if not seen[id] then count=count+1;seen[id]=true end
            ids[i+1]=string.char(id)
            if i%16==15 then pause() end
        end
        local f=io.open(file..'.maps','wb')
        if not f then return 'Cannot write map index beside mesh.' end
        local ok=f:write(('PMAP1 %d %d\n'):format(hash,g.count)..table.concat(ids))
        local closed=f:close()
        if not ok or not closed then return 'Map index write failed.' end
        return ('Saved %d map ID(s). Reopen the PNAV in Manager.'):format(count)
    end
    return M
end
