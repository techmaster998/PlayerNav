-- The executable path is constant. Only the listed operations reach the backend.
return function(root,clock)
    local job
    local function read(path)
        local f=io.open(path,'rb')
        if not f then return end
        local data=f:read(256)
        f:close()
        return data
    end
    local function write(path,value)
        local f=io.open(path,'wb')
        if not f then return false end
        local ok=f:write(value)
        return f:close() and ok
    end
    local function start(action,done)
        if job then return false,'Update already running.' end
        if action~='Feature-Testing' and action~='Stable' and action~='Rollback' and action~='Check' then return false,'Invalid channel.' end
        local id=tostring(os.time())..tostring(math.random(100000,999999))
        local base=root..'job-'..id
        if read(base..'.result') or read(base..'.ready') or read(base..'.go') then return false,'Retry with a new job ID.' end
        if not write(root..'request.txt',id..' '..action) then return false,'Cannot write in PlayerNavUpdater.' end
        local ok,result=pcall(windower.execute,root..'Start-Update.cmd',{})
        if not ok or result==false then return false,'Could not launch Start-Update.cmd.' end
        job={action=action,base=base,done=done,started=clock(),phase='starting'}
        return true
    end
    local function finish(ok,message)
        local j=job
        job=nil
        if j.phase=='sent' and ok then windower.send_command('lua load PlayerNav') end
        j.done(ok,message,j.phase~='starting')
        if ok and message=='UPDATED' then windower.send_command('lua reload PlayerNavUpdater') end
    end
    local function tick()
        local j=job
        if not j then return end
        local now=clock()
        if j.next and now<j.next then return end
        j.next=now+.25
        local result=read(j.base..'.result')
        if j.action=='Check' and result=='CHECKED' then return finish(true,result) end
        if j.action=='Feature-Testing' and result=='CURRENT' and j.phase=='starting' then return finish(true,result) end
        if result then
            return finish((result=='OK' or result=='UPDATED') and j.phase=='sent',result)
        end
        if j.phase=='starting' then
            if now-j.started>30 then return finish(false,'Worker did not start. Check PowerShell policy, gh and other running jobs.') end
            if j.action~='Check' and read(j.base..'.ready')=='READY' then
                windower.send_command('lua unload PlayerNav')
                j.phase='unloading'
                j.at=now+2
            end
        elseif j.phase=='unloading' and now>=j.at then
            if not write(j.base..'.go','GO') then return finish(false,'Could not acknowledge worker.') end
            j.phase='sent'
        elseif now-j.started>600 then
            return finish(false,'Timed out. Check worker and files before reloading.')
        end
    end
    return {start=start,tick=tick}
end
