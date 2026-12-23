-- AutoAttack-style Home Point packet sequence for cross-zone travel.
local M={}
local function send(io,kind,d)
    local safe,why=io.safe()
    if not safe then return nil,'Home Point safety check failed: '..tostring(why or 'unknown reason') end
    if not io.packet(kind,d.menu,d.target.index,d.target.automated) then
        return nil,'Home Point packet injection failed or event identity changed.'
    end
    return true
end
function M.start(menu,target,pay,now)
    if not menu or not target or target.kind~='hp' or target.zone==menu.zone then return end
    return {menu=menu,target={index=target.index,automated=true},pay=pay==true,
        stage='chapter',due=now,deadline=now+15,selected=false,committed=false}
end
function M.chapter(d,now,io)
    if not d or d.stage~='chapter' then return nil,'Unexpected Home Point chapter action.' end
    local ok,why=send(io,'update',d);if not ok then d.stage='stopped';d.reason=why;return nil,why end
    ok,why=send(io,'map',d);if not ok then d.stage='stopped';d.reason=why;return nil,why end
    d.stage='map_reply';d.deadline=now+8
    return true
end
function M.reply(d,now)
    if not d or d.stage~='map_reply' then return false end
    d.stage='select_due';d.due=now+.2;d.deadline=now+8
    return true
end
function M.quote(d,now)
    if d and d.stage=='quote' then d.quote=true;d.stage='commit_due';d.due=now+.2;d.deadline=now+8 end
end
function M.tick(d,now,io)
    if not d or d.stage=='done' or d.stage=='manual' then return true end
    if d.stage=='stopped' then return false,d.reason end
    if now>d.deadline then local stage=d.stage;d.stage='stopped';d.reason='Home Point packet exchange timed out ('..stage..').';return false,d.reason end
    -- The chapter action is the game's menu-opening handshake. The event
    -- can be observed before Windower reports menu_open/status=4, so do not
    -- run the open-menu guard until the chapter packet has arrived.
    if d.stage~='chapter' then
        local safe,why=io.safe()
        if not safe then d.stage='stopped';d.reason='Home Point safety check failed: '..tostring(why or 'unknown reason');return false,d.reason end
    end
    if now<d.due then return true end
    if d.stage=='select_due' then
        local ok,why=send(io,'select',d);if not ok then d.stage='stopped';d.reason=why;return false,why end
        d.selected=true
        if d.pay then d.stage='quote';d.deadline=now+12 else d.stage='manual' end
        return true
    elseif d.stage=='commit_due' then
        if not d.pay or not d.quote or not io.payment() then
            d.stage='stopped';d.reason='Home Point fare or budget authorization was revoked.';return false,d.reason
        end
        d.target.automated=false
        local ok,why=send(io,'select',d);if not ok then d.stage='stopped';d.reason=why;return false,why end
        d.committed=true;d.stage='done'
        return true
    end
    return true
end
function M.status(d) return d and d.stage end
return M
