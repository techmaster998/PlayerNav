-- Local, bounded journey traces. No network or chat interception.
local M={}
function M.open(dir,clock,legacy,ensure)
    local J={}
    local probe
    if windower and windower.register_event and windower.addon_path then
        local factory=loadfile(windower.addon_path..'modules/FrameProbe.lua')
        if factory then
            probe=factory('module')(dir,ensure or function()return true end,
                function(msg)windower.add_to_chat(207,'[PN] '..msg)end,_addon.version)
            -- Registered before both PlayerNav render callbacks. The previous
            -- frame's work is paired with the interval ending at this call.
            windower.register_event('prerender',function()
                if probe.active then probe.frame(clock(),'partial') end
                if not probe.active and package.loaded.PlayerNavFrameProbe==probe then
                    package.loaded.PlayerNavFrameProbe=nil
                end
            end)
        end
    end
    local file,path,last,started,nextSample,bytes
    local enabled=true
    local previous,metrics,leg,perf
    local limit=4*1024*1024
    local function clean(s) return tostring(s or ''):gsub('[\r\n\t]',' ') end
    local function write(kind,msg,buffered)
        if not file then return end
        local line=('%s\t%.3f\t%s\t%s\n'):format(os.date('%Y-%m-%d %H:%M:%S'),clock()-started,kind,clean(msg))
        if bytes+#line>limit then file:write('LIMIT: trace capped at 4 MiB\n');file:close();file=nil;return end
        local ok=file:write(line)
        if not ok then file:close();file=nil;return end
        bytes=bytes+#line;if not buffered then file:flush() end
    end
    J.event=write
    local function xyz(p)
        if not p or not p.x then return 'unknown' end
        return ('%.3f,%.3f,%.3f'):format(p.x,p.y,p.z or 0)
    end
    function J.start(z,m,dest,mode)
        if not enabled or started then return end
        if ensure then
            local ok,err=ensure(dir)
            if not ok then return 'Journey logging unavailable: '..tostring(err or 'cannot create diagnostics folder') end
        end
        started=clock();nextSample=0;bytes=0
        previous=nil;leg=nil;perf=nil;metrics={distance=0,seconds=0,stationary=0}
        -- Rotate eight slots in the diagnostics directory. Legacy files are
        -- left untouched; a previous trace remains discoverable until a new one is written.
        local index=0
        local f=io.open(dir..'journey-index.txt','r')
        if f then index=tonumber(f:read('*l')) or 0;f:close() end
        if index~=index or index<1 or index>8 or index%1~=0 then index=0 end
        index=index%8+1
        path=dir..('journey-%d.tsv'):format(index)
        file=io.open(path,'w')
        if not file then started=nil;return 'Journey logging unavailable: cannot write '..path end
        last=path
        f=io.open(dir..'journey-index.txt','w')
        if f then f:write(index);f:close() end
        write('START',('zone=%s mode=%s origin=%s destination_zone=%s destination=%s version=%s'):format(z,mode,xyz(m),tostring(dest and dest.zone or z),xyz(dest),_addon and _addon.version or 'unknown'))
    end
    local function summary(kind,m)
        if not m then return end
        write(kind,('sampled_distance=%.2f observed_seconds=%.2f mean_speed=%.3f stationary_seconds=%.2f planned_distance=%s distance_ratio=%s'):format(m.distance,m.seconds,m.distance/math.max(.001,m.seconds),m.stationary,tostring(m.planned),m.planned and m.planned>0 and ('%.3f'):format(m.distance/m.planned) or 'n/a'))
    end
    function J.route(z,route,total,elapsed,pause)
        if not file then return end
        summary('LEG_METRICS',leg)
        leg={distance=0,seconds=0,stationary=0,planned=total}
        previous=nil;nextSample=0
        write('PLAN',('zone=%d points=%d distance=%.2f elapsed=%.2f'):format(z,#route,total,elapsed))
        for i=#route,1,-1 do
            local p=route[i]
            write('WAYPOINT',('zone=%d sequence=%d poly=%d xyz=%s'):format(z,#route-i+1,p.poly,xyz(p)),true)
            if i%16==0 then pause() end
        end
        if file then file:flush() end
    end
    function J.sample(now,j,m,v,d)
        if not file then return end
        local speed
        if m and previous and previous.zone==j.zone and previous.phase==j.phase then
            local dt=now-previous.time
            if dt>0 and dt<=1 then
                local dx,dy=m.x-previous.x,m.y-previous.y
                local dist=math.sqrt(dx*dx+dy*dy)
                -- Match dashboard filtering: do not count discontinuous
                -- server position samples or warps as walking distance.
                if dist<=20*dt+1 then
                    speed=dist/dt
                    metrics.distance=metrics.distance+dist;metrics.seconds=metrics.seconds+dt
                    if speed<.1 then metrics.stationary=metrics.stationary+dt end
                    if leg then
                        leg.distance=leg.distance+dist;leg.seconds=leg.seconds+dt
                        if speed<.1 then leg.stationary=leg.stationary+dt end
                    end
                end
            end
        end
        if m then
            previous=previous or {}
            previous.x,previous.y,previous.time,previous.zone,previous.phase=m.x,m.y,now,j.zone,j.phase
        else previous=nil end
        if now<nextSample then return end
        nextSample=now+5
        write('SPEED',('instant=%s mean=%.3f sampled_distance=%.2f stationary_seconds=%.2f'):format(speed and ('%.3f'):format(speed) or 'n/a',metrics.distance/math.max(.001,metrics.seconds),metrics.distance,metrics.stationary))
        write('SAMPLE',('zone=%s phase=%s xyz=%s target=%s poly=%s remaining=%s distance=%s best=%s readiness=%s'):format(tostring(j.zone),j.phase,xyz(m),xyz(v),tostring(v and v.poly),tostring(j.route and #j.route),tostring(d),tostring(j.best),tostring(j.readiness~=nil)))
    end
    -- Callback timing is measured independently of movement samples.
    -- Frame intervals are observed prerender cadence, not GPU utilization.
    -- Do not emit every frame; aggregate the work for five seconds.
    local function perf_summary(p)
        if not p or p.frames==0 then return end
        write('PERF',('mode=%s frames=%d mean_callback_ms=%.3f max_callback_ms=%.3f mean_frame_interval_ms=%.2f max_frame_interval_ms=%.2f lua_kib=%.0f'):format(
            p.mode,p.frames,1000*p.work/p.frames,1000*p.maxWork,
            1000*p.interval/math.max(1,p.intervals),1000*p.maxInterval,collectgarbage('count')))
    end
    function J.performance(now,elapsed,mode)
        if probe and probe.active then probe.measured(elapsed,mode) end
        if not file then return end
        if perf and (perf.mode~=mode or now-perf.start>=5) then
            perf_summary(perf);perf=nil
        end
        if not perf then
            perf={mode=mode,start=now,frames=0,interval=0,intervals=0,maxInterval=0,work=0,maxWork=0}
        end
        local p=perf
        if p.last and now>p.last then
            local dt=now-p.last
            p.interval=p.interval+dt;p.intervals=p.intervals+1;p.maxInterval=math.max(p.maxInterval,dt)
        end
        p.last=now;p.frames=p.frames+1;p.work=p.work+elapsed;p.maxWork=math.max(p.maxWork,elapsed)
    end
    function J.finish(reason)
        perf_summary(perf);perf=nil
        summary('LEG_METRICS',leg)
        summary('JOURNEY_METRICS',metrics)
        write('END',reason)
        previous=nil;leg=nil;metrics=nil
        if file then file:close();file=nil end
        started=nil
    end
    function J.enabled() return enabled end
    function J.close_profile()
        if probe and probe.active then probe.command('stop') end
        if package.loaded.PlayerNavFrameProbe==probe then package.loaded.PlayerNavFrameProbe=nil end
    end
    function J.command(option)
        if option=='profile' or option=='endprofile' or option=='cancelprofile' then
            if not probe then return 'Frame profiler unavailable.' end
            probe.command(option=='profile' and 90 or option=='endprofile' and 'stop' or 'cancel','pnav')
            package.loaded.PlayerNavFrameProbe=probe.active and probe or nil
            return probe.active and 'Frame capture active. //pn log endprofile to finish early.' or 'Frame capture inactive.'
        end
        if option=='off' then J.finish('Logging disabled');enabled=false;return 'Journey logging off.' end
        if option=='on' then enabled=true;return 'Journey logging on (next journey).' end
        if option=='last' then
            local function latest(folder)
                if not folder then return end
                local f=io.open(folder..'journey-index.txt','r')
                if not f then return end
                local i=tonumber(f:read('*l'));f:close()
                if i and i>=1 and i<=8 and i%1==0 then
                    return folder..('journey-%d.tsv'):format(i)
                end
            end
            if not last then last=latest(dir) or latest(legacy) end
            return last and ('Journey log: '..last) or 'No journey log yet.'
        end
        return 'Journey logging '..(enabled and 'on' or 'off')..'. //pn log on | off | last'
    end
    return J
end
return M
