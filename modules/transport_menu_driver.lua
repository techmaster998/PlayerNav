-- Native UI key controller only. Never constructs or sends game packets.
-- One key per tick, bounded stages, verified event identity and fail-closed input.
local M={}
local delays={up=.42,down=.42,enter=1.05}
local function queue(d,key,count,phase)
    for _=1,count do d.keys[#d.keys+1]={key=key,phase=phase} end
end
local function transition(d,stage,now)
    d.stage=stage;d.due=now+.8;d.deadline=now+10
end
function M.start(kind,path,pay,now)
    if kind~='hp' and kind~='sg' then return end
    local d={kind=kind,path=path,pay=pay==true,keys={},due=now+.9,deadline=now+12,
        stage=path and (kind=='hp' and 'entry' or 'intro') or 'manual'}
    if path and kind=='hp' then queue(d,'enter',1,'chapter') end
    return d
end
function M.abort(d,why)
    d.stage='stopped';d.keys={};d.reason=why
end
-- The native chapter selection must be acknowledged before entering the
-- local submenus. Mismatch stops the driver, including automatic payment.
function M.action(d,action,correct,now)
    if not d or d.stage=='stopped' or d.stage=='done' then return end
    if action=='chapter' then
        if d.stage=='entry' then
            -- Some retail HP menus emit the initial chapter action as part
            -- of opening the menu, before our delayed Enter can run.
            -- Treat that observed action as the acknowledgement and discard
            -- the queued duplicate key; the matching reply gates navigation.
            d.keys={};transition(d,'chapter_reply',now)
        elseif d.stage=='chapter' then transition(d,'chapter_reply',now)
        elseif d.stage~='manual' then M.abort(d,'Unexpected travel chapter.') end
    elseif action=='select' then
        d.keys={}
        if not correct then return M.abort(d,'Selected destination differs from plan.') end
        if not d.pay then d.stage='manual';return end
        d.quote=nil;d.sgTabs=nil
        transition(d,'selected_reply',now)
    elseif action=='confirm' or action=='same_request' then
        d.keys={};d.stage='done'
    elseif action=='cancel' or action=='other' then M.abort(d,'Native menu changed or cancelled.') end
end
function M.reply(d,now,sgTabs)
    if not d then return end
    if d.stage=='chapter_reply' then
        if d.kind=='sg' then transition(d,'explanation',now)
        else transition(d,'route',now) end
    elseif d.stage=='selected_reply' then
        d.sgTabs=sgTabs
        transition(d,'quote',now)
    end
end
function M.text(d,kind,now)
    if not d then return end
    if kind=='intro' then d.intro=true
    elseif kind=='explanation' then d.explanation=true
    elseif kind=='quote' then d.quote=true end
end
function M.tick(d,now,io)
    if d.stage=='stopped' then return false,d.reason end
    if d.stage=='manual' or d.stage=='done' then return true end
    if now>d.deadline then M.abort(d,'Menu step timed out ('..d.stage..').');return false,d.reason end
    -- Never wait through focus loss, chat, menu closure or event changes.
    if not io.safe() then M.abort(d,'Native menu safety check failed; automatic input stopped.');return false,d.reason end
    if now<d.due then return true end
    if d.stage=='intro' and d.intro then
        queue(d,'enter',1);queue(d,'down',1);queue(d,'enter',1,'chapter')
        d.stage='entry'
    elseif d.stage=='explanation' and d.explanation then
        queue(d,'enter',1);d.stage='route';d.due=now+.8
    end
    if d.stage=='route' and #d.keys==0 then
        local p=d.path
        if not p then M.abort(d,'Missing menu route.');return false,d.reason end
        queue(d,'down',p.region);queue(d,'enter',1)
        queue(d,'down',p.area);queue(d,'enter',1,not p.point and 'selection' or nil)
        if p.point then queue(d,'down',p.point);queue(d,'enter',1,'selection') end
        d.stage='navigation'
        d.deadline=now+math.min(60,8+#d.keys*1.1)
    elseif d.stage=='quote' then
        -- Confirmation opens on the final, negative response (verified by
        -- user). HP fee is verified from native dialog text; SG payment
        -- requires price, balance and retail reply evidence.
        local authorized=io.payment(d)
        if authorized then
            queue(d,'up',d.kind=='sg' and authorized=='gil' and 2 or 1)
            queue(d,'enter',1,'payment_sent')
            d.stage='payment';d.deadline=now+6
        end
    end
    local item=d.keys[1]
    if not item then return true end
    -- Re-check at every payment key, including the final Enter.
    if d.stage=='payment' and not io.payment(d) then
        M.abort(d,'Payment no longer authorized.');return false,d.reason
    end
    table.remove(d.keys,1)
    if item.phase then d.stage=item.phase;d.deadline=now+10 end
    d.due=now+delays[item.key]
    if not io.key(item.key) then M.abort(d,'Native input unavailable.');return false,d.reason end
    return true
end
return M
