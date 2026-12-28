-- AutoAttack-style Home Point packet sequence for cross-zone travel.
-- The host hides the opening 0x034 from the game client, so this driver is the
-- only side answering the server event. Order (same as AutoAttack/SuperWarp):
--   update, chapter, [0x05C], map, select, [0x05C], final select, zone change.
local M={}
local function stop(d,why)
    d.stage='stopped';d.reason=why
    return false,why
end
function M.start(menu,target,pay,now)
    -- Manual fare approval needs the visible game menu, never this driver.
    if not pay or not menu or not target or target.kind~='hp' or target.zone==menu.zone then return end
    return {menu=menu,target={index=target.index},stage='update_due',due=now,deadline=now+15,
        selected=false,committed=false}
end
-- The event is still open on the server and has no client menu behind it.
function M.running(d) return d~=nil and d.stage~='done' and d.stage~='stopped' end
function M.reply(d,now)
    if not d then return false end
    if d.stage=='chapter_reply' then
        d.stage='map_due';d.due=now+.2;d.deadline=now+8
        return 'chapter'
    elseif d.stage=='select_reply' then
        -- The final automated=false option-2 packet is gated by this reply.
        d.stage='confirm_due';d.due=now+.2;d.deadline=now+8
        return 'select'
    end
    return false
end
-- The final packet closes the event; the zone change is its acknowledgement.
-- There is no further 0x05C to wait for.
function M.zoned(d)
    if d and d.stage=='zoning' then d.stage='done';return true end
    return false
end
function M.tick(d,now,io)
    if not d or d.stage=='done' then return true end
    if d.stage=='stopped' then return false,d.reason end
    if now>d.deadline then
        if d.stage=='zoning' then return stop(d,'Home Point accepted the destination but no zone change followed.') end
        return stop(d,'Home Point packet exchange timed out ('..d.stage..').')
    end
    -- Player/zone data is unavailable while the client is changing zones.
    if d.stage=='zoning' then return true end
    local safe,why=io.safe()
    if not safe then return stop(d,'Home Point safety check failed: '..tostring(why or 'unknown reason')) end
    if now<d.due then return true end
    local function send(kind,automated)
        return io.packet(kind,d.menu,d.target.index,automated)
    end
    local failed='Home Point packet injection failed or event identity changed.'
    local unpaid='Home Point fare or budget authorization failed before confirmation.'
    if d.stage=='update_due' then
        if not send('update',true) then return stop(d,failed) end
        d.stage='chapter_due';d.due=now+.2;d.deadline=now+8
    elseif d.stage=='chapter_due' then
        if not send('chapter',true) then return stop(d,failed) end
        d.stage='chapter_reply';d.deadline=now+8
    elseif d.stage=='map_due' then
        if not send('map',true) then return stop(d,failed) end
        d.stage='select_due';d.due=now+.2;d.deadline=now+8
    elseif d.stage=='select_due' then
        if not io.payment() then return stop(d,unpaid) end
        if not send('select',true) then return stop(d,failed) end
        d.selected=true;d.stage='select_reply';d.deadline=now+8
    elseif d.stage=='confirm_due' then
        if not io.payment() then return stop(d,unpaid) end
        if not send('select',false) then return stop(d,failed) end
        d.committed=true;d.stage='zoning';d.deadline=now+20
    end
    return true
end
function M.status(d) return d and d.stage end
return M
