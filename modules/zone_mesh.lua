-- One full zone per cache, including all transitions between its maps.
return function(nav,res,clock)
    local dir=windower.addon_path..'data/'
    local current,loaded,path,task,deadline,checked
    local nextCheck=0
    local M={}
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
    function M.reset() current,loaded,path,task,checked=nil,nil,nil,nil,nil end
    function M.file(z,force)
        return (not force and current==z and loaded and path) or resolve(z)
    end
    function M.get(z,file,pause,force)
        task=nil
        if not force and loaded and current==z and path==file then return loaded end
        M.reset()
        current,path,checked=z,file,true
        if file then loaded=nav.load(file,pause) end
        return loaded
    end
    function M.tick(now)
        if checked and not task and now<nextCheck then return end
        nextCheck=now+1
        local info=windower.ffxi.get_info()
        local z=info and info.zone
        if not z or z==0 then return end
        if current~=z then M.reset();current=z end
        if not checked then
            checked=true
            path=resolve(z)
            if path then
                task=coroutine.create(function()
                    loaded=nav.load(path,function() if clock()>=deadline then coroutine.yield() end end)
                end)
            end
        end
        if task then
            deadline=now+.001
            local ok,err=coroutine.resume(task)
            if coroutine.status(task)=='dead' then task=nil end
            if not ok then return 'PNAV load failed: '..tostring(err) end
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
