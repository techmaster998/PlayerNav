-- Bounded, local, display-only route archives. No executable Lua content.
-- Binary-safe length-prefixed records; malformed files never become movement plans.
local M={}
local MAX=32*1024*1024
local function write(path,value,pause)
    local bytes,n,parts,blocks=0,0,{},{}
    local function emit(s)
        bytes=bytes+#s;n=n+1
        if bytes>MAX then error('Route cache write limit') end
        parts[#parts+1]=s
        if #parts>=512 then
            blocks[#blocks+1]=table.concat(parts);parts={}
            if pause then coroutine.yield() end
        end
    end
    local function encode(v,depth)
        if depth>12 then error('Route cache nesting limit') end
        local t=type(v)
        if t=='table' then
            emit('T')
            for k,x in pairs(v) do encode(k,depth+1);encode(x,depth+1) end
            emit('E')
        elseif t=='string' then emit('S'..#v..':'..v)
        elseif t=='number' and v==v and math.abs(v)<1e15 then emit('N'..tostring(v)..':')
        elseif t=='boolean' then emit(v and 'Y' or 'F')
        else error('Unsupported route cache value') end
    end
    -- Prepare chunks cooperatively. No open file survives cancellation.
    local task=coroutine.create(function()encode(value,0)end)
    while true do
        local ok=coroutine.resume(task)
        if not ok then return false end
        if coroutine.status(task)=='dead' then break end
        if pause then pause() end
    end
    blocks[#blocks+1]=table.concat(parts)
    local f=io.open(path..'.tmp','wb');if not f then return false end
    local ok=f:write(table.concat(blocks));local closed=f:close()
    if not ok or not closed then os.remove(path..'.tmp');return false end
    if not os.rename(path..'.tmp',path) then
        -- Windows does not replace existing files with rename. Retain backup
        -- until the new index is successfully installed.
        os.remove(path..'.bak')
        local moved=os.rename(path,path..'.bak')
        if not os.rename(path..'.tmp',path) then
            if moved then os.rename(path..'.bak',path) end
            os.remove(path..'.tmp');return false
        end
        os.remove(path..'.bak')
    end
    return true
end
local function read(path)
    local f=io.open(path,'rb');if not f then return end
    local size=f:seek('end')
    if not size or size>MAX then f:close();return end
    f:seek('set',0);local data=f:read('*a');f:close()
    local i,n=1,0
    local function decode(depth)
        n=n+1;if depth>12 or n>1000000 or i>#data then error('Invalid route cache') end
        local t=data:sub(i,i);i=i+1
        if t=='T' then
            local out={}
            while data:sub(i,i)~='E' do
                local k=decode(depth+1)
                if type(k)~='string' and type(k)~='number' then error('Invalid key') end
                out[k]=decode(depth+1)
            end
            i=i+1;return out
        elseif t=='Y' then return true elseif t=='F' then return false
        elseif t=='S' or t=='N' then
            local j=data:find(':',i,true)
            if not j or j-i>32 then error('Invalid value') end
            local v=tonumber(data:sub(i,j-1));i=j+1
            if not v or v~=v or math.abs(v)>=1e15 then error('Invalid number') end
            if t=='N' then return v end
            if v<0 or v%1~=0 or i+v-1>#data then error('Invalid length') end
            local s=data:sub(i,i+v-1);i=i+v;return s
        end
        error('Invalid record')
    end
    local ok,value=pcall(decode,0)
    if ok and i==#data+1 and type(value)=='table' then return value end
end
local function valid(id) return type(id)=='string' and #id<=32 and id:match('^%d+%-%d+$') end
function M.open(dir,ensure)
    local H={}
    local index=read(dir..'index.pnh') or read(dir..'index.pnh.bak') or {}
    local entries,keep={},20
    if type(index.keep)=='number' and index.keep%1==0 then keep=math.max(0,math.min(100,index.keep)) end
    if type(index.entries)=='table' then
        for _,e in ipairs(index.entries) do
            if type(e)=='table' and valid(e.id) and type(e.name)=='string' and type(e.zone)=='number' then entries[#entries+1]=e end
            if #entries>=100 then break end
        end
    end
    local function base(id) return dir..'route-'..id end
    local function persist() return ensure(dir) and write(dir..'index.pnh',{keep=keep,entries=entries}) end
    local function erase(id)
        if not valid(id) then return end
        for _,suffix in ipairs({'.pnh','-atlas.bmp','-atlas.pnh','-game-atlas.bmp','-game-atlas.pnh','-local.bmp','-local.pnh','-game-local.bmp','-game-local.pnh'}) do
            os.remove(base(id)..suffix);os.remove(base(id)..suffix..'.tmp');os.remove(base(id)..suffix..'.bak')
        end
    end
    local function prune()
        local removed={}
        while #entries>keep do removed[#removed+1]=table.remove(entries) end
        if not persist() then
            for i=#removed,1,-1 do entries[#entries+1]=removed[i] end
            return false
        end
        for _,e in ipairs(removed) do erase(e.id) end
        return true
    end
    function H.list() return entries,keep end
    function H.retain(n)
        n=tonumber(n);if not n or n%1~=0 or n<0 or n>100 then return false end
        local old=keep;keep=n
        if not prune() then keep=old;return false end
        return true
    end
    function H.clear()
        local old=entries;entries={}
        if not persist() then entries=old;return false end
        for _,e in ipairs(old) do erase(e.id) end
        return true
    end
    local serial=0
    function H.save(view,pause)
        if keep==0 or not view or not ensure(dir) then return end
        local id
        repeat
            serial=serial+1;id=('%d-%d'):format(os.time(),serial)
            local existing=io.open(base(id)..'.pnh','rb')
            if existing then existing:close() else break end
        until false
        -- Exclude live player coordinates/flags; retained render data is
        -- immutable, and never contains live mesh/corridor objects.
        local record={}
        for k,v in pairs(view) do if k~='player' and k~='historyId' and k~='map' then record[k]=v end end
        record.active=false;record.preview=true;record.previewReady=false;record.historyId=id
        if not write(base(id)..'.pnh',record,pause) then return end
        table.insert(entries,1,{id=id,name=view.destination.name or ('Zone '..view.destination.zone),zone=view.destination.zone,
            time=os.time(),distance=view.remaining,eta=view.eta})
        if not prune() then table.remove(entries,1);erase(id);return end
        return id
    end
    function H.load(id)
        if not valid(id) then return end
        local found
        for _,e in ipairs(entries) do if e.id==id then found=true;break end end
        if not found then return end
        local v=read(base(id)..'.pnh')
        if not v or type(v.legs)~='table' or #v.legs<1 or #v.legs>512 or type(v.destination)~='table' then return end
        if type(v.index)~='number' or v.index%1~=0 or v.index<1 or v.index>#v.legs or
           type(v.destination.zone)~='number' then return end
        for i=1,#v.legs do
            if type(v.legs[i])~='table' or type(v.legs[i].zone)~='number' then return end
        end
        v.historyId=id;v.map=v.legs[v.index].map;return v
    end
    local function imagePath(id,mode)
        if not valid(id) or not (mode=='atlas' or mode=='game-atlas' or mode=='local' or mode=='game-local') then return end
        for _,e in ipairs(entries) do if e.id==id then return base(id)..'-'..mode end end
    end
    function H.image(id,mode)
        local p=imagePath(id,mode);if not p then return end
        local map=read(p..'.pnh')
        local f=io.open(p..'.bmp','rb')
        if not f then return end
        local sig=f:read(2);f:close()
        if sig~='BM' or not map or not map.width or not map.height then return end
        map.path=p..'.bmp';return map
    end
    function H.imageTarget(id,mode)
        local p=imagePath(id,mode);return p and p..'.bmp'
    end
    function H.saveImage(id,mode,map)
        local p=imagePath(id,mode);if not p then return end
        local copy={}
        for k,v in pairs(map) do if k~='path' and k~='key' and k~='slot' then copy[k]=v end end
        write(p..'.pnh',copy)
    end
    return H
end
return M
