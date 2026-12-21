-- Explicitly authorized, single-attempt transportation menu state machine.
-- No timer callbacks, retries, generated incoming packets or arbitrary input.
-- The coordinator owns the transport session and performs all budget checks.
local M={}
local wait=1.0
local function next_step(a,stage,now,delay)
    a.stage=stage;a.due=now+(delay or wait);a.timeout=now+12
end
function M.start(npc,now)
    return {npc={id=npc.id,index=npc.index},stage='approach',due=now+wait,timeout=now+20}
end
local function option(a,code,value,automated)
    local m=a.menu
    return 0x05B,{Target=m.id,['Target Index']=m.index,Zone=m.zone,['Menu ID']=m.menu,
        ['Option Index']=code,['_unknown1']=value,['Automated Message']=automated,['_unknown2']=0}
end
local function emit(a,send,id,fields)
    local ok,result=pcall(send,id,fields)
    return ok and result==true
end
function M.opened(a,menu,now)
    if a.stage~='opening' or menu.id~=a.npc.id or menu.index~=a.npc.index then return false end
    a.menu=menu;a.owned=true;next_step(a,'menu',now)
    return true
end
function M.reply(a,now)
    -- 0x05C contains only event parameters, not an NPC ID. Accept it only
    -- within our exclusively owned event, and only after a response was due.
    if a.stage=='menu_reply' then next_step(a,'map',now)
    elseif a.stage=='selection_reply' then next_step(a,'confirm',now,1.25)
    elseif a.stage=='move_reply' then next_step(a,'finish_same',now,1.25)
    else return false end
    return true
end
function M.abort(a,send,zone)
    -- Never retry a confirmation or send a release against a different
    -- zone/menu. An owned, unconfirmed event can be closed normally.
    if a and a.owned and not a.committed and a.menu.zone==zone then
        a.owned=false
        local id,fields=option(a,0,16384,false)
        emit(a,send,id,fields)
    end
end
function M.tick(a,leg,now,io)
    if a.stage=='committed' then return true end
    if now>a.timeout then return nil,'Automatic transportation timed out; no retry.' end
    if now<a.due then return true end
    local stage=a.stage
    local id,fields
    if stage=='approach' then
        local ready,reason=io.approach(a)
        if ready==false then return nil,reason end
        if not ready then return true end
        id=0x01A;fields={Target=a.npc.id,['Target Index']=a.npc.index,Category=0,Param=0,['_unknown1']=0}
        next_step(a,'opening',now,0)
    elseif stage=='opening' or stage:match('_reply$') then return true
    else
        local ok,why=io.authorize()
        if not ok then return nil,why or 'Automatic transportation authorization changed.' end
        if stage=='menu' then
            id,fields=option(a,leg.kind=='hp' and 8 or 7,0,true)
            next_step(a,'menu_reply',now,0)
        elseif stage=='map' then
            id,fields=0x114,{};next_step(a,'select',now)
        elseif stage=='select' then
            id,fields=option(a,leg.kind=='hp' and 2 or 1,leg.kind=='hp' and leg.target.location.index or 0,true)
            next_step(a,'selection_reply',now,0)
        elseif stage=='confirm' then
            if leg.kind=='hp' and leg.source.zone==leg.target.zone then
                local target=io.same
                if not target then return nil,'Same-zone landing metadata unavailable.' end
                id,fields=0x05C,{['Target ID']=a.menu.id,['Target Index']=a.menu.index,Zone=a.menu.zone,
                    ['Menu ID']=a.menu.menu,X=target.x,Y=target.y,Z=target.z,Rotation=target.h,['_unknown1']=target.code,['_unknown2']=1}
                -- Request moves the client within a zone; never resend it.
                a.committed=true
                next_step(a,'move_reply',now,0)
            else
                id,fields=option(a,leg.kind=='hp' and 2 or leg.tabs>0 and 257 or 1,leg.target.location.index,false)
                a.committed=true;next_step(a,'committed',now)
            end
        elseif stage=='finish_same' then
            id,fields=option(a,3,0,false)
            a.committed=true;next_step(a,'committed',now)
        else return nil,'Invalid automatic transportation state.' end
    end
    if not emit(a,io.send,id,fields) then return nil,'Transportation action failed; no retry.' end
    return true
end
return M
