-- AutoAttack-style Home Point packet sequence for cross-zone travel.
local M={}
local function send(io,kind,d,automated)
    -- M.tick has just checked safety. The host packet adapter performs its
    -- own final focus/menu/target checks immediately before injection.
    if not io.packet(kind,d.menu,d.target.index,automated) then
        return nil,'Home Point packet injection failed or event identity changed.'
    end
    return true
end
function M.start(menu,target,pay,now)
    if not menu or not target or target.kind~='hp' or target.zone==menu.zone then return end
    -- AutoAttack begins with the update request as soon as the verified
    -- provider menu is available; it does not wait for a native option-8 press.
    return {menu=menu,target={index=target.index},pay=pay==true,
        stage='update_due',due=now,deadline=now+15,safetyDeadline=now+3,selected=false,committed=false}
end
function M.reply(d,now)
    if not d then return false end
    if d.stage=='chapter_reply' then
        -- AutoAttack's map action waits for the chapter-change 0x05C.
        d.stage='map_due';d.due=now+.2;d.deadline=now+8
        return 'chapter'
    elseif d.stage=='select_reply' then
        -- The final automated=false option-2 packet is gated by this reply.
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
    local safe,why=io.safe()
    if not safe then
        -- The provider-open packet can arrive before Windower reports the
        -- client menu as open. Wait only during this initial UI transition;
        -- never inject a packet until every safety check passes.
        if d.safetyDeadline and now<d.safetyDeadline then return true end
        d.stage='stopped'
        d.reason='Home Point safety check failed: '..tostring(why or 'unknown reason')
        return false,d.reason
    end
    d.safetyDeadline=nil
    if now<d.due then return true end
    if d.stage=='update_due' then
        local ok,err=send(io,'update',d,true)
        if not ok then d.stage='stopped';d.reason=err;return false,err end
        -- AutoAttack's simulated-response delay follows the update request.
        d.stage='chapter_due';d.due=now+.2;d.deadline=now+8
        return true
    elseif d.stage=='chapter_due' then
        local ok,err=send(io,'chapter',d,true)
        if not ok then d.stage='stopped';d.reason=err;return false,err end
        d.stage='chapter_reply';d.deadline=now+8
        return true
    elseif d.stage=='map_due' then
        local ok,err=send(io,'map',d,true)
        if not ok then d.stage='stopped';d.reason=err;return false,err end
        -- The next action selects the destination after AutoAttack's 0.2s delay.
        d.stage='select_due';d.due=now+.2;d.deadline=now+8
        return true
    elseif d.stage=='select_due' then
        if d.pay and not io.payment() then
            d.stage='stopped';d.reason='Home Point fare or budget authorization failed before confirmation.'
            return false,d.reason
        end
        local ok,err=send(io,'select',d,true)
        if not ok then d.stage='stopped';d.reason=err;return false,err end
        d.selected=true
        if not d.pay then d.stage='manual';return true end
        -- AutoAttack's final option-2 action waits for a 0x05C from this selection.
        d.stage='select_reply';d.deadline=now+8
        return true
    elseif d.stage=='confirm_due' then
        if not io.payment() then
            d.stage='stopped';d.reason='Home Point fare or budget authorization failed before confirmation.'
            return false,d.reason
        end
        local ok,err=send(io,'select',d,false)
        if not ok then d.stage='stopped';d.reason=err;return false,err end
        d.stage='warp_reply';d.deadline=now+8
        return true
    end
    return true
end
function M.status(d) return d and d.stage end
return M
