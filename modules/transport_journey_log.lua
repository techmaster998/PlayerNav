-- One diagnostic timeline per multimodal journey. Walking detail logs are
-- retained separately; logging never affects route execution.
return function(api)
    local M={}
    local path,started
    local serial=0
    function M.event(event,detail)
        if not path then return end
        local f=io.open(path,'a')
        if not f then path=nil;return end
        f:write(('%s\t%.3f\t%s\t%s\n'):format(os.date('%Y-%m-%d %H:%M:%S'),api.clock()-started,event,tostring(detail or ''):gsub('[%c]',' ')))
        f:close()
    end
    function M.begin(a)
        path=nil
        if not api.logging or not api.logging() or not api.ensure(api.root..'diagnostics/') then return end
        serial=serial+1
        local root=api.root..'diagnostics/'
        local base=root..'transport-journey-'..os.date('%Y%m%d-%H%M%S')..'-'
        for i=serial,serial+100 do
            local candidate=base..i..'.tsv'
            local f=io.open(candidate,'r')
            if f then f:close() else path=candidate;serial=i;break end
        end
        if not path then return end
        started=api.clock()
        M.event('START',('mode=%s destination_zone=%d authorized_gil=%d authorized_tabs=%d automatic_payment=%s native_open=%s'):format(a.plan.mode,a.dest.zone,a.capGil,a.capTabs,tostring(a.auto),tostring(a.openmenu)))
        for _,l in ipairs(a.legs) do
            M.event('LEG',('%s zone=%d destination=%s estimated_seconds=%.2f gil=%d tabs=%d'):format(l.kind,l.target.zone,l.target.id,l.seconds or 0,l.gil or 0,l.tabs or 0))
        end
    end
    function M.finish(event,gil,tabs,reason)
        M.event(event,('reserved_spend_gil=%d reserved_spend_tabs=%d %s'):format(gil,tabs,reason));path=nil
    end
    return M
end
