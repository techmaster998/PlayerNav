-- Loaded as a module by PlayerNav or copied unchanged to addons/FrameProbe.
-- One interval belongs to the work that preceded it. No file writes during capture.
local function create(folder,ensure,notify,version)
    local M={}
    local keys={'epoch','gap_ms','phase','gui_ms','worker_ms','bind_ms','other_ms','warm_ms','total_ms','lua_kib','worker'}
    local cap=12000
    local run
    local function save(r)
        if not ensure(folder) then return nil,'Cannot create diagnostics directory' end
        local stem=folder..'frames-'..os.date('%Y%m%d-%H%M%S')..'-'..r.label
        local path
        for i=1,100 do
            path=stem..'-'..i..'.tsv'
            local old=io.open(path,'rb')
            if not old then break end
            old:close();path=nil
        end
        if not path then return nil,'No free capture slot' end
        local f,err=io.open(path,'wb')
        if not f then return nil,err end
        local ok=f:write(table.concat(keys,'\t')..'\tversion\n')
        local gaps,spikes={},0
        for i=1,r.n do
            local gap=r[2][i]
            gaps[i]=gap
            if gap>=100 then spikes=spikes+1 end
            if ok then ok=f:write(('%.6f\t%.3f\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.0f\t%s\t%s\n'):format(
                r[1][i],gap,r[3][i],r[4][i],r[5][i],r[6][i],r[7][i],r[8][i],r[9][i],r[10][i],r[11][i],version)) end
        end
        if not f:close() or not ok then return nil,'Incomplete write to '..path end
        table.sort(gaps)
        local function q(p)return gaps[math.ceil(r.n*p)] or 0 end
        return ('%d gaps, median %.1f ms, p95 %.1f, p99 %.1f, max %.1f, >=100 ms %d. %s'):format(
            r.n,q(.5),q(.95),q(.99),q(1),spikes,path)
    end
    local function finish()
        local r=run;run=nil;M.active=false
        if not r or r.n==0 then return notify('No complete frame intervals recorded.') end
        local ok,msg,err=pcall(save,r)
        notify(ok and (msg or tostring(err)) or tostring(msg))
    end
    function M.command(seconds,label)
        if seconds=='stop' then return finish() end
        if seconds=='cancel' then run=nil;M.active=false;return notify('Capture discarded.') end
        if run then return notify('Capture already running. Use stop or cancel.') end
        seconds=tonumber(seconds or 60);label=label or 'sample'
        if not seconds or seconds%1~=0 or seconds<1 or seconds>180 or #label>24 or not label:match('^[%w_-]+$') then
            return notify('Use 1-180 seconds and a short label using letters, digits, - or _.')
        end
        run={n=0,seconds=seconds,label=label}
        for i=1,#keys do run[i]={} end
        M.active=true
        notify(('Recording up to %d seconds or %d intervals.'):format(seconds,cap))
    end
    function M.measured(seconds,mode)
        if not run or not run.last then return end
        run.phase=mode
        M.other=math.max(0,seconds*1000-M.gui-M.worker-M.bind-M.warm)
    end
    function M.frame(now,phase)
        local r=run
        if not r then return end
        if r.last and now<r.last then run=nil;M.active=false;return notify('Clock moved backward. Capture discarded.') end
        if r.last then
            local i=r.n+1;r.n=i
            r[1][i]=r.last;r[2][i]=(now-r.last)*1000;r[3][i]=r.phase
            r[4][i]=M.gui;r[5][i]=M.worker;r[6][i]=M.bind
            r[7][i]=M.other;r[8][i]=M.warm;r[9][i]=M.gui+M.worker+M.bind+M.other+M.warm
            r[10][i]=collectgarbage('count');r[11][i]=M.kind
            if i>=cap or now-r.start>=r.seconds then return finish() end
        else r.start=now end
        r.last=now;r.phase=phase
        M.gui,M.worker,M.bind,M.other,M.warm,M.kind=0,0,0,0,0,'none'
    end
    return M
end
if ...=='module' then return create end
_addon.name='FrameProbe'
_addon.version='1.0'
_addon.commands={'fp','frameprobe'}
local clock=require('socket').gettime
local observer=create(windower.addon_path,function()return true end,
    function(s)windower.add_to_chat(207,'[FP] '..s)end,'observer-1')
windower.register_event('addon command',observer.command)
windower.register_event('prerender',function()
    if observer.active then observer.frame(clock(),'observer') end
end)
