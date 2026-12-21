-- Persistent named destinations; append-only journal, no executable data.
local M={}
local function key(name)
    if type(name)~='string' or #name>80 or not name:match('^[%w _%-]+$') or not name:match('%w') then return nil end
    return name:lower()
end
local function valid(n) return type(n)=='number' and math.abs(n)<100000 end
function M.open(path)
    local entries={}
    local function apply(line)
        local op,name,rest=line:match('^([SDR])\t([^\t]+)\t?(.*)$')
        local k=key(name)
        if not k then return end
        if op=='S' then
            local z,x,y,h,map=rest:match('^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)$')
            z,x,y,h=tonumber(z),tonumber(x),tonumber(y),tonumber(h)
            if valid(z) and z>0 and z%1==0 and valid(x) and valid(y) and valid(h) then
                entries[k]={name=name,zone=z,x=x,y=y,z=h,mapid=tonumber(map)}
            end
        elseif op=='D' then entries[k]=nil
        elseif op=='R' and key(rest) and entries[k] then
            local v=entries[k]; entries[k]=nil; v.name=rest; entries[key(rest)]=v
        end
    end
    local f=io.open(path,'r')
    if f then for line in f:lines() do apply(line) end; f:close() end
    local function append(line)
        local out=io.open(path,'a')
        if not out then return nil,'Cannot open destination file.' end
        local ok=out:write('\n'..line..'\n')
        local closed=out:close()
        if not ok or not closed then return nil,'Cannot save destination file.' end
        apply(line); return true
    end
    local api={}
    function api.get(name) local v=entries[key(name) or '']; if v then return {name=v.name,zone=v.zone,x=v.x,y=v.y,z=v.z,mapid=v.mapid} end end
    function api.list()
        local out={}
        for _,v in pairs(entries) do out[#out+1]=api.get(v.name) end
        table.sort(out,function(a,b) return a.name:lower()<b.name:lower() end)
        return out
    end
    function api.save(name,v)
        if not key(name) then return nil,'Use 1-80 letters, digits, spaces, underscores or hyphens.' end
        if entries[key(name)] then return nil,'Name already exists; delete or rename it first.' end
        if not valid(v.zone) or v.zone<=0 or v.zone%1~=0 or not valid(v.x) or not valid(v.y) or not valid(v.z) then return nil,'Invalid position.' end
        return append(string.format('S\t%s\t%d\t%.9g\t%.9g\t%.9g\t%s',name,v.zone,v.x,v.y,v.z,tostring(tonumber(v.mapid) or '?')))
    end
    function api.remove(name)
        if not api.get(name) then return nil,'Unknown destination.' end
        return append('D\t'..name)
    end
    function api.rename(old,new)
        if not api.get(old) then return nil,'Unknown destination.' end
        if not key(new) then return nil,'Invalid new name.' end
        if key(old)~=key(new) and api.get(new) then return nil,'Name already exists.' end
        return append('R\t'..old..'\t'..new)
    end
    return api
end
return M
