-- Native menu reference and unlock-filtered regional cursor planning.
-- Retail screenshots: HP and SG menu hierarchy, 2026-12-21.
-- Candidate ordering is separate from stable IDs and never authorizes payment.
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
        if p.kind==kind and p.id~=sourceId and (unlocks or {})[p.id]=='U' then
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
-- Labels are hints rather than cursor positions. Retail can arrange HP menus
-- by region or expansion; never assume what the current player chose.
function M.instructions(source,target,gil,tabs)
    if not source or not target or source.kind~=target.kind then return end
    local area=target.name:gsub(' %- Home Point #%d+$',''):gsub(' %- Survival Guide$','')
    local hint={area=area,payment=tabs>0 and (tostring(tabs)..' tabs') or (tostring(gil)..' gil')}
    if source.kind=='hp' then
        hint.entry='Travel to another home point.'
        hint.point='Home Point #'..target.number
        hint.confirm='Yes, please.'
        -- City groups are explicitly known, not inferred from expansion.
        hint.region=({[1]="San d'Oria",[2]="Bastok",[3]="Windurst"})[target.group]
    elseif source.kind=='sg' then
        hint.entry='Teleportation Assistance.'
        hint.confirm=tabs>0 and 'Travel using tabs.' or 'Travel using gil.'
    else return end
    return hint
end

-- Only include visited, available destinations, not the source itself.
-- A regional list may hide entire regions. Explicit order, never alphabetical.
function M.sequence(catalog,registry,states,source,target)
    if not source or not target or source.kind~=target.kind or source.id==target.id or states[target.id]~='U' then
        return nil,'Unavailable or identical destination.'
    end
    local kind=source.kind
    if kind~='hp' and kind~='sg' then return nil,'Unknown travel family.' end
    local groups=catalog[kind];if not groups then return nil,'No menu catalog.' end
    local regions,sourceRegion,targetRegion={},nil,nil
    for gi,zones in ipairs(groups) do
        local areas={}
        for _,z in ipairs(zones) do
            if z==source.zone then sourceRegion=gi end
            if z==target.zone then targetRegion=gi end
            local points={}
            for _,p in ipairs(registry.byZone[z] or {}) do
                if p.kind==kind and p.id~=source.id and states[p.id]=='U' then points[#points+1]=p end
            end
            table.sort(points,function(a,b)return a.number<b.number end)
            if #points>0 then areas[#areas+1]={zone=z,points=points} end
        end
        if #areas>0 then regions[#regions+1]={group=gi,areas=areas} end
    end
    for ri,r in ipairs(regions) do
        if r.group==targetRegion then
            for ai,a in ipairs(r.areas) do
                if a.zone==target.zone then
                    for pi,p in ipairs(a.points) do
                        if p.id==target.id then
                            -- Zero-based moves from the initial cancel row.
                            local region=kind=='hp' and (sourceRegion==targetRegion and 2 or ri+2) or ri+1
                            return {region=region,area=ai,point=kind=='hp' and pi or nil}
                        end
                    end
                end
            end
        end
    end
    return nil,'Destination not present in regional menu catalog.'
end
-- Only match the exact English retail quote for the chosen point and planned fare.
function M.hp_quote(text,target,gil)
    if type(text)~='string' or not target or target.kind~='hp' then return false end
    local line=text:gsub('[%c]',' '):gsub('%s+',' '):lower()
    local area=target.name:gsub(' %- Home Point #%d+$',''):lower()
    local dest='home point #'..tostring(target.number)..' in '..area
    if gil==0 then return line:find('there is no fee for teleporting to '..dest..'.',1,true)~=nil end
    return line:find('it costs '..tostring(gil)..' gil to teleport to '..dest..'.',1,true)~=nil
end
return M
