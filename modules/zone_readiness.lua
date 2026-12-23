-- Confirm actual forward movement after a zone transition.
local M={}
function M.new(deadline) return {deadline=deadline} end
function M.reset(s,deadline)
    s.x=nil; s.y=nil; s.next=nil
    if deadline then s.deadline=deadline end
end
function M.step(s,m,dx,dy,now)
    if now>=s.deadline then return 'timeout' end
    if s.x and (m.x-s.x)*s.ux+(m.y-s.y)*s.uy>=.2 then return 'ready' end
    local len=math.sqrt(dx*dx+dy*dy)
    if len<.001 then return 'wait' end
    if not s.next or now>=s.next then
        if not s.x then s.x=m.x; s.y=m.y; s.ux=dx/len; s.uy=dy/len end
        s.next=now+.5
        return 'run'
    end
    return 'wait'
end
return M
