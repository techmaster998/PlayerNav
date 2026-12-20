-- One full zone per cache, including all transitions between its maps.
return function(nav,res,clock)
    local dir=windower.addon_path..'data/'
    local current,loaded,path,task,deadline,checked
    local warm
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
    function M.reset() current,loaded,path,task,checked=nil,nil,nil,nil,nil;warm=nil end
    function M.file(z,force)
        return (not force and current==z and loaded and path) or resolve(z)
    end
    local function begin(z,file)
        M.reset()
        current,path,checked=z,file,true
        if file then
            task=coroutine.create(function()
                return nav.load(file,function() if clock()>=deadline then coroutine.yield() end end)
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
    function M.warm(z)
        if not z or z==current then warm=nil;return end
        if not warm or warm.zone~=z then
            local file=resolve(z)
            warm={zone=z}
            if file then
                warm.task=coroutine.create(function()
                    return nav.load(file,function()if clock()>=deadline then coroutine.yield() end end)
                end)
            end
        end
        if not warm.task then return end
        deadline=clock()+.0015
        local ok,result=coroutine.resume(warm.task)
        if not ok then warm.task=nil;return 'Zone '..z..' preload unavailable: '..tostring(result) end
        if coroutine.status(warm.task)=='dead' then
            warm.task=nil
            if result then return 'Zone '..z..' preloaded.' end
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
