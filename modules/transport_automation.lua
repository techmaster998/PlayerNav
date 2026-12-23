-- Native interaction opener. No packet operations, menu cursor guesses,
-- keyboard blocking or scheduled confirmations. Enter is sent only after the
-- exact live provider target has been observed; menu/payment remain native.
local M={}
local function entity(a,b)
    return a and b and a.id==b.id and a.index==b.index
end
local function target_label(t)
    if not t then return 'none' end
    return tostring(t.name or '?')..' [id='..tostring(t.id or '?')..', index='..tostring(t.index or '?')..']'
end
function M.start(npc,now)
    if not npc or not npc.id or not npc.index or not npc.name then return end
    return {npc={id=npc.id,index=npc.index,name=npc.name},stage='ready',
        attempts=0,due=now+.8,deadline=now+8}
end
function M.tick(a,now,io)
    if now>a.deadline then return false,'Native interaction timed out.' end
    if now<a.due or a.stage=='opened' then return true end
    local s=io.state()
    if not s or not s.safe or not entity(a.npc,s.npc) then
        return false,'Game focus, menu, player or provider changed.'
    end
    if s.mounted then
        if a.stage=='ready' then
            a.stage='dismount';a.due=now+.8
            if not io.dismount() then return false,'Dismount command unavailable.' end
        elseif a.stage~='dismount' then return false,'Mount status changed.' end
        a.due=now+.25
        return true
    end
    if not s.normal then return false,'Player is not ready for interaction.' end
    if a.stage=='ready' or a.stage=='dismount' then
        if not entity(a.npc,s.target) then
            if not io.target(a.npc.name) then return false,'Native targeting unavailable.' end
            a.attempts=a.attempts+1
        end
        a.stage='target';a.due=now+.65
        return true
    end
    if a.stage=='target' then
        -- /target is asynchronous in Windower. Reissue it a bounded number
        -- of times, but never interact on a name-only or stale target match.
        if not entity(a.npc,s.target) then
            if a.attempts<3 then
                if not io.target(a.npc.name) then return false,'Native targeting unavailable.' end
                a.attempts=a.attempts+1;a.due=now+.65
                return true
            end
            return false,'Target did not match provider after '..a.attempts..
                ' attempts (expected '..target_label(a.npc)..'; current '..target_label(s.target)..').'
        end
        a.stage='opened';a.due=now+.5;a.deadline=now+8
        if not io.enter() then return false,'Native interaction unavailable.' end
        return true
    end
    return false,'Unexpected interaction stage.'
end
return M
