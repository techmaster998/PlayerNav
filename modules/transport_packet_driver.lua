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
    -- AutoAttack applies its simulated-response delay after the update request.
    d.stage='chapter_menu_due';d.due=now+.2;d.deadline=now+8
    return true
end
function M.reply(d,now)
    if not d then return false end
    if d.stage=='chapter_reply' then
        -- AutoAttack's map action waits for the chapter-change 0x05C.
        d.stage='map_due';d.due=now+.2;d.deadline=now+8
        return 'chapter'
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
        -- AutoAttack waits for the chapter-change 0x05C before requesting
        -- the map; the delay belongs to the map action itself.
        d.stage='chapter_reply';d.deadline=now+8
        return true
    elseif d.stage=='map_due' then
        local ok,why=send(io,'map',d,true)
        if not ok then d.stage='stopped';d.reason=why;return false,why end
        -- The next AutoAttack action is destination selection after 0.2s;
        -- the map request itself does not wait for another 0x05C.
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
        -- AutoAttack queues the final option-2 packet after a 0.2s delay;
        -- there is no intermediate 0x05C wait after destination selection.
        d.stage='confirm_due';d.due=now+.2;d.deadline=now+8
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
