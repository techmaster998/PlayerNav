-- Position snapshots stay local. Never include other players, chat or account names.
local M={}
function M.map(m)
    if not windower.ffxi.get_map_data then return end
    local ok,id=pcall(windower.ffxi.get_map_data,m.x,m.y,m.z)
    if ok and type(id)=='number' then return id end
end
function M.npc(t)
    return t and t.is_npc and t.valid_target and t.spawn_type==2 and t.id and
        type(t.name)=='string' and t.name~='' and type(t.x)=='number' and
        type(t.y)=='number' and type(t.z)=='number'
end
function M.find(name)
    if name=='' then
        local t=windower.ffxi.get_mob_by_target('t')
        if M.npc(t) then return t end
        return nil,'Target a nearby NPC, or use //pn npc <partial name>.'
    end
    local q=name:lower()
    local exact,matches=nil,{}
    for _,t in pairs(windower.ffxi.get_mob_array() or {}) do
        if M.npc(t) then
            local n=t.name:lower()
            if n==q then
                if exact then return nil,'Several exact matches. Target one and use //pn npc.' end
                exact=t
            elseif n:find(q,1,true) then
                matches[#matches+1]=t
            end
        end
    end
    if exact then return exact end
    if #matches==1 then return matches[1] end
    if #matches>1 then return nil,'Several NPCs match. Use a more specific name or target one and use //pn npc.' end
    return nil,'NPC not visible or targetable. Check the name or move closer.'
end
function M.snapshot(z,m,mark)
    local lines={'PNS1\t'..z}
    local function add(kind,name,p)
        lines[#lines+1]=('%s\t%s\t%.3f\t%.3f\t%.3f'):format(kind,name:gsub('[%c]',' '),p.x,p.y,p.z)
    end
    add('player','You',m)
    if mark and mark.zone==z then add('mark','Mark',mark) end
    local count=0
    for _,t in pairs(windower.ffxi.get_mob_array() or {}) do
        if M.npc(t) then add('npc',t.name,t);count=count+1 end
    end
    local file=z..'.points.tsv'
    local f=io.open(windower.addon_path..'data/'..file,'wb')
    if not f then return 'Cannot write '..file end
    local ok=f:write(table.concat(lines,'\n')..'\n')
    if not f:close() or not ok then return 'Snapshot write failed.' end
    return ('Saved data/%s | %d nearby NPCs.'):format(file,count)
end
return M
