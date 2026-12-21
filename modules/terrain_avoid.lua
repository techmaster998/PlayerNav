-- Persistent, bounded directed exclusions tied to the exact mesh payload.
-- No new links, floor tolerance changes, or inferred travel instructions.
local M={}
local limit=128
function M.open(path)
    local sizes,hashes,learned={},{},{}
    local function add(size,hash,from,to)
        sizes[size]=true
        hashes[hash]=hashes[hash] or {}
        local edges=hashes[hash]
        edges[from]=edges[from] or {}
        if edges[from][to] then return false end
        edges[from][to]=size
        return true
    end
    -- test.8: Jugner 104 -> 105 at (167.8908,19.7826,2.9273).
    -- Verified against the exact uploaded 3,269,333-byte mesh; A* found
    -- a 1,002.7y alternative avoiding the reported outgoing crossing.
    add(3269333,976496386,10811,10798)
    if path then
        local f=io.open(path,'r')
        if f then
            for i=1,limit do
                local line=f:read('*l')
                if not line then break end
                local size,hash,from,to=line:match('^(%d+)\t(%d+)\t(%d+)\t(%d+)$')
                size,hash,from,to=tonumber(size),tonumber(hash),tonumber(from),tonumber(to)
                if size and size>=10 and size<=64000000 and hash<2147483647 and
                    from<65535 and to<65535 and from~=to and add(size,hash,from,to) then
                    learned[#learned+1]={size,hash,from,to}
                end
            end
            f:close()
        end
    end
    local A={}
    function A.has_size(size) return sizes[size] end
    function A.edges(size,hash,avoid)
        local saved=hashes[hash]
        if not saved then return avoid end
        local result={}
        for from,list in pairs(avoid or {}) do
            result[from]={};for to,v in pairs(list) do result[from][to]=v end
        end
        for from,list in pairs(saved) do
            for to,bytes in pairs(list) do
                if size==bytes then
                    result[from]=result[from] or {};result[from][to]=true
                end
            end
        end
        return result
    end
    function A.blocked(hash,route,pause)
        local edges=hashes[hash]
        if not edges or not route then return false end
        for i=#route,2,-1 do
            local list=edges[route[i].poly]
            if list and list[route[i-1].poly] then return true end
            if i%64==0 and pause then pause() end
        end
        return false
    end
    function A.remember(size,hash,from,to)
        if #learned>=limit or not add(size,hash,from,to) then return false end
        learned[#learned+1]={size,hash,from,to}
        if not path then return true,false end
        -- Rewrite a bounded list (never append an unbounded diagnostic).
        local f=io.open(path,'w')
        if not f then return true,false end
        local lines={}
        for _,e in ipairs(learned) do lines[#lines+1]=table.concat(e,'\t') end
        local ok=f:write(table.concat(lines,'\n')..'\n')
        local closed=f:close()
        return true,not not (ok and closed)
    end
    return A
end
return M
