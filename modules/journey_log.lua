-- Local, bounded journey traces. No network or chat interception.
local M={}
function M.open(dir,clock)
    local J={}
    local file,path,last,started,nextSample,bytes
    local enabled=true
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
        started=clock();nextSample=0;bytes=0
        -- Flat data directory already exists; no shell or platform dependency.
        -- Rotate eight slots to bound disk use, preserving recent journeys.
        local index=0
        local f=io.open(dir..'journey-index.txt','r')
        if f then index=tonumber(f:read('*l')) or 0;f:close() end
        index=(math.floor(index)%8)+1
        path=dir..('journey-%d.tsv'):format(index)
        file=io.open(path,'w')
        if not file then started=nil;return end
        last=path
        f=io.open(dir..'journey-index.txt','w')
        if f then f:write(index);f:close() end
        write('START',('zone=%s mode=%s origin=%s destination_zone=%s destination=%s'):format(z,mode,xyz(m),tostring(dest and dest.zone or z),xyz(dest)))
    end
    function J.route(z,route,total,elapsed,pause)
        if not file then return end
        write('PLAN',('zone=%d points=%d distance=%.2f elapsed=%.2f'):format(z,#route,total,elapsed))
        for i=#route,1,-1 do
            local p=route[i]
            write('WAYPOINT',('zone=%d sequence=%d poly=%d xyz=%s'):format(z,#route-i+1,p.poly,xyz(p)))
            if i%16==0 then pause() end
        end
    end
    function J.sample(now,j,m,v,d)
        if not file or now<nextSample then return end
        nextSample=now+5
        write('SAMPLE',('zone=%s phase=%s xyz=%s target=%s poly=%s remaining=%s distance=%s best=%s readiness=%s'):format(tostring(j.zone),j.phase,xyz(m),xyz(v),tostring(v and v.poly),tostring(j.route and #j.route),tostring(d),tostring(j.best),tostring(j.readiness~=nil)))
    end
    function J.finish(reason)
        write('END',reason)
        if file then file:close();file=nil end
        started=nil
    end
    function J.command(option)
        if option=='off' then J.finish('Logging disabled');enabled=false;return 'Journey logging off.' end
        if option=='on' then enabled=true;return 'Journey logging on (next journey).' end
        if option=='last' then
            if not last then
                local f=io.open(dir..'journey-index.txt','r')
                if f then local i=tonumber(f:read('*l'));f:close();if i and i>=1 and i<=8 and i%1==0 then last=dir..('journey-%d.tsv'):format(i) end end
            end
            return last and ('Journey log: '..last) or 'No journey log yet.'
        end
        return 'Journey logging '..(enabled and 'on' or 'off')..'. //pn log on | off | last'
    end
    return J
end
return M
