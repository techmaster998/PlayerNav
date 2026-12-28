-- Presentation-only overview from validated graph nodes, not path geometry.
-- Cross-zone and same-zone teleports create a new card; no line crosses
-- coordinate systems or pretends that an unplanned corridor is walkable.
local M={}
function M.build(plan,graph,id)
    if not plan or not plan.edges or #plan.edges==0 then return end
    local view={id=id,mapRevision=1,index=1,legs={},preview=true}
    local group=1
    local function point(n) return {x=n.x,y=n.y,z=n.z} end
    local function card(n)
        local p=point(n)
        local l={zone=n.zone,origin=p,goal=p,points={p},estimate=true,source='direct',group=group}
        view.legs[#view.legs+1]=l
        return l
    end
    local leg=card(graph.nodes[plan.edges[1].from])
    for _,e in ipairs(plan.edges) do
        local b=graph.nodes[e.to]
        if e.kind~='walk' and e.kind~='cross' then
            group=group+2;leg=card(b)
        elseif b.zone~=leg.zone then leg=card(b)
        else
            local p=point(b)
            if type(p.x)=='number' and type(p.y)=='number' then leg.points[#leg.points+1]=p;leg.goal=p end
        end
    end
    for _,l in ipairs(view.legs) do
        if #l.points==1 then l.source='arrival';l.goal=nil end
    end
    return view
end
function M.update(view,active,zone,player,complete)
    local index=view.index
    if complete then index=#view.legs
    elseif active then
        for i=view.index,#view.legs do
            local l=view.legs[i]
            if l.group<=active.index and l.zone==zone then index=i;break end
        end
        -- A later walking/warp group takes priority even if it reuses a zone.
        for i=index+1,#view.legs do
            local l=view.legs[i]
            if l.group>active.index then break end
            if l.group>view.legs[index].group and l.zone==zone then index=i;break end
        end
    end
    if view.index~=index or complete and not view.success then
        view.index=index;view.mapRevision=view.mapRevision+1
        for i,l in ipairs(view.legs) do l.completed=complete or i<index end
    end
    view.preview=not active and not complete;view.active=not not active;view.success=not not complete
    view.player=active and view.legs[index].zone==zone and player or nil
    return view
end
return M
