-- Native menu reference, not an input driver.
-- Retail screenshots: HP and SG menu hierarchy, 2026-12-21.
-- Registry order is NOT retail cursor order. Candidate lists are display only.
local M={}
M.reference={
    hp={
        entry={title='What will you do?',visible={'Travel to another home point.','Set this as your home point.','Other settings.'}},
        region={title='Teleport to which region?',prefix={'On second thought, none.','Select from favorites.','Current region.','San d\'Oria.','Bastok.','Windurst.'}},
        area={title='Teleport where?',prefix={'Never mind.'}},
        point={title='Teleport where? (area)',prefix={'Nowhere.'}},
        confirmation={title='Teleport?',visible={'Add to favorites.','Yes, please.','No, thank you.'}}
    },
    sg={
        intro={dialogue=true},
        entry={title='What chapter will you read?',visible={'None.','Teleportation Assistance.','Other mysteries.'}},
        explanation={dialogue=true},
        region={title='Travel to which region?',prefix={'On second thought, none.','Select from amongst favorites.','Bastok.'}},
        area={title='Where will you travel?',prefix={'Nowhere.'}},
        confirmation={title='Travel to area?',visible={'Travel using gil.','Travel using tabs.','Not just yet.'}}
    }
}
function M.candidates(registry,unlocks,kind,sourceId)
    local result={}
    if kind~='hp' and kind~='sg' then return result end
    for _,p in ipairs(registry.list or {}) do
        if p.kind==kind and p.id~=sourceId and unlocks[p.id]=='U' then
            result[#result+1]={id=p.id,name=p.name,zone=p.zone,number=p.number,
                expansion=p.expansion,menuPositionVerified=false}
        end
    end
    table.sort(result,function(a,b)
        if a.name==b.name then return a.id<b.id end
        return a.name<b.name
    end)
    return result
end
-- No executable sequence until actual menu state and ordering are verified.
function M.sequence()
    return nil,'Native menu ordering and cursor state not yet verified; use manual selection.'
end
return M
