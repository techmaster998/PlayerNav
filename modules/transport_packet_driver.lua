-- AutoAttack-style Home Point packet sequence for cross-zone travel.
local M={}
local function send(io,kind,d,automated)
    local safe,why=io.safe()
    if not safe then return nil,'Home Point safety check failed: '..tostring(why or 'unknown reason') end
    if not io.packet(kind,d.menu,d.target.index,automated) then
        return nil,'Home Point packet injection failed or event identity changed.'
    end
    return true
end
function M.start(menu,target,pay,now)
    if not menu or not target or target.kind~='hp' or target.zone==menu.zone then return end
    return {menu=menu,target={index=target.index},pay=pay==true,
        stage='chapter',due=now,deadline=now+15,selected=false,committed=false}
end
function M.chapter(d,now,io)
    if not d or d.stage~='chapter' then return nil,'Unexpected Home Point chapter action.' end
    local ok,why=send(io,'update',d,true)
    if not ok then d.stage='stopped';d.reason=why;return nil,why end
    -- AutoAttack waits for the 0x016 response interval before changing
    -- to the Home Point map chapter (0x05B option 8).
    d.stage='chapter_menu_due';d.due=now+.2;d.deadline=now+8
    return true
end
function M.reply(d,now)
    if not d then return false end
    if d.stage=='chapter_reply' then
        -- AutoAttack's map-request action waits for this 0x05C, then
        -- applies its configured response delay before injecting 0x114.
        d.stage='map_due';d.due=now+.2;d.deadline=now+8
        return 'chapter'
    elseif d.stage=='select_reply' then
        -- The final option-2 packet is sent only after the selection reply.
        d.stage='confirm_due';d.due=now+.2;d.deadline=now+8
        return 'select'
    elseif d.stage=='warp_reply' then
        d.stage='done';d.committed=true
        return 'warp'
    end
    return false
end
function M.tick(d,now,io)
    if not d or d.stage=='done' or d.stage=='manual' then return true end
    if d.stage=='stopped' then return false,d.reason end
    if now>d.deadline then
        local stage=d.stage;d.stage='stopped'
        d.reason='Home Point packet exchange timed out ('..stage..').'
        return false,d.reason
    end
    -- The initial chapter action can begin before Windower exposes menu_open.
    if d.stage~='chapter' then
        local safe,why=io.safe()
        if not safe then
            d.stage='stopped'
            d.reason='Home Point safety check failed: '..tostring(why or 'unknown reason')
            return false,d.reason
        end
    end
    if now<d.due then return true end
    if d.stage=='chapter_menu_due' then
        local ok,why=send(io,'chapter',d,true)
        if not ok then d.stage='stopped';d.reason=why;return false,why end
        d.stage='chapter_reply';d.deadline=now+8
        return true
    elseif d.stage=='map_due' then
        local ok,why=send(io,'map',d,true)
        if not ok then d.stage='stopped';d.reason=why;return false,why end
        -- AutoAttack delays the next option-2 selection after 0x114.
        d.stage='select_due';d.due=now+.2;d.deadline=now+8
        return true
    elseif d.stage=='select_due' then
        if d.pay and not io.payment() then
            d.stage='stopped';d.reason='Home Point fare or budget authorization failed before confirmation.'
            return false,d.reason
        end
        local ok,why=send(io,'select',d,true)
        if not ok then d.stage='stopped';d.reason=why;return false,why end
        d.selected=true
        if not d.pay then d.stage='manual';return true end
        -- AutoAttack waits for the selection's 0x05C reply before confirming.
        d.stage='select_reply';d.deadline=now+8
        return true
    elseif d.stage=='confirm_due' then
        if not io.payment() then
            d.stage='stopped';d.reason='Home Point fare or budget authorization failed before confirmation.'
            return false,d.reason
        end
        local ok,why=send(io,'select',d,false)
        if not ok then d.stage='stopped';d.reason=why;return false,why end
        d.stage='warp_reply';d.deadline=now+8
        return true
    end
    return true
end
function M.status(d) return d and d.stage end
return M
