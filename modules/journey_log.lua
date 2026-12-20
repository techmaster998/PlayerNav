-- Local, bounded journey traces. No network or chat interception.
local M={}
function M.open(dir,clock,legacy,ensure)
    local J={}
    local file,path,last,started,nextSample,bytes
    local enabled=true
    local previous,metrics,leg
    local limit=4*1024*1024
    local function clean(s) return tostring(s or ''):gsub('[\r\n\t]',' ') end
    local function write(kind,msg)
        if not file then return end
        local line=('%s\t%.3f\t%s\t%s\n'):format(os.date('%Y-%m-%d %H:%M:%S'),clock()-started,kind,clean(msg))
        if bytes+#line>limit then file:write('LIMIT: trace capped at 4 MiB\n');file:close();file=nil;return end
        local ok=file:write(line)
        if not ok then file:close();file=nil;return end
        bytes=bytes+#line;file:flush()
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
        previous=nil;leg=nil;metrics={distance=0,seconds=0,stationary=0}
        -- Rotate eight slots in the diagnostics directory. Legacy files are
        -- left untouched; a previous trace remains discoverable until a new one is written.
        local index=0
        local f=io.open(dir..'journey-index.txt','r')
        if f then index=tonumber(f:read('*l')) or 0;f:close() end
        index=(math.floor(index)%8)+1
        path=dir..('journey-%d.tsv'):format(index)
        file=io.open(path,'w')
        if not file then started=nil;return 'Journey logging unavailable: cannot write '..path end
        last=path
        f=io.open(dir..'journey-index.txt','w')
        if f then f:write(index);f:close() end
        write('START',('zone=%s mode=%s origin=%s destination_zone=%s destination=%s'):format(z,mode,xyz(m),tostring(dest and dest.zone or z),xyz(dest)))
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
            write('WAYPOINT',('zone=%d sequence=%d poly=%d xyz=%s'):format(z,#route-i+1,p.poly,xyz(p)))
            if i%16==0 then pause() end
        end
    end
    function J.sample(now,j,m,v,d)
        if not file then return end
        local speed
        if m and previous and previous.zone==j.zone and previous.phase==j.phase then
            local dt=now-previous.time
            if dt>0 and dt<=1 then
                local dx,dy=m.x-previous.x,m.y-previous.y
                local dist=math.sqrt(dx*dx+dy*dy)
                speed=dist/dt
                for _,a in ipairs({metrics,leg}) do
                    a.distance=a.distance+dist;a.seconds=a.seconds+dt
                    if speed<.1 then a.stationary=a.stationary+dt end
                end
            end
        end
        previous=m and {x=m.x,y=m.y,time=now,zone=j.zone,phase=j.phase} or nil
        if now<nextSample then return end
        nextSample=now+5
        write('SPEED',('instant=%s mean=%.3f sampled_distance=%.2f stationary_seconds=%.2f'):format(speed and ('%.3f'):format(speed) or 'n/a',metrics.distance/math.max(.001,metrics.seconds),metrics.distance,metrics.stationary))
        write('SAMPLE',('zone=%s phase=%s xyz=%s target=%s poly=%s remaining=%s distance=%s best=%s readiness=%s'):format(tostring(j.zone),j.phase,xyz(m),xyz(v),tostring(v and v.poly),tostring(j.route and #j.route),tostring(d),tostring(j.best),tostring(j.readiness~=nil)))
    end
    function J.finish(reason)
        summary('LEG_METRICS',leg)
        summary('JOURNEY_METRICS',metrics)
        write('END',reason)
        previous=nil;leg=nil;metrics=nil
        if file then file:close();file=nil end
        started=nil
    end
    function J.enabled() return enabled end
    function J.command(option)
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
