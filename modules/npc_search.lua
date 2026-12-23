-- Search only live, currently loaded NPC entities. This is deliberately
-- separate from the static transportation registry: entity indices are
-- session-local and are revalidated whenever a destination is resolved.
local M={}
local function valid(n,zone)
    return type(n)=='table' and n.is_npc==true and n.valid_target==true and
        n.spawn_type==2 and type(n.id)=='number' and type(n.index)=='number' and
        type(n.name)=='string' and n.name~='' and type(n.x)=='number' and
        type(n.y)=='number' and type(n.z)=='number' and
        (not zone or n.zone==nil or n.zone==zone)
end
function M.search(entities,query,zone)
    local q=(query or ''):lower()
    local out,seen={},{}
    for _,n in pairs(entities or {}) do
        if valid(n,zone) and not seen[n.index] and
            (q=='' or n.name:lower():find(q,1,true) or
                ('npc:'..n.index..':'..n.id)==q or ('npc:'..n.index)==q or tostring(n.index)==q) then
            seen[n.index]=true
            out[#out+1]={id='npc:'..n.index..':'..n.id,query='npc:'..n.index..':'..n.id,kind='npc',
                name=n.name,zone=zone or n.zone,x=n.x,y=n.y,z=n.z,
                entityId=n.id,entityIndex=n.index}
        end
    end
    table.sort(out,function(a,b)
        local ae,be=a.name:lower()==q,b.name:lower()==q
        if ae~=be then return ae end
        if a.name:lower()~=b.name:lower() then return a.name:lower()<b.name:lower() end
        return a.entityIndex<b.entityIndex
    end)
    return out
end
function M.resolve(entities,query,zone)
    local q=(query or ''):lower()
    local list=M.search(entities,q,zone)
    if #list==1 then return list[1] end
    if #list>1 then return nil,'Several NPCs match. Choose a specific NPC from Search.' end
    return nil,'NPC not currently visible or targetable. Move closer and search again.'
end
return M
