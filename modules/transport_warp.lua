-- Home Point / Survival Guide warps, ported from AutoAttack's "aa nav" runner
-- (nav.lua), itself a port of SuperWarp by Akaden. Packet order, waits and
-- delays follow those addons. See transport-SuperWarp-LICENSE.txt.
--
-- The addon talks to the NPC, hides the menu from the game client and answers
-- it by packet. No keys are pressed and no menu is drawn, so window focus and
-- chat do not matter. One warp runs at a time.
--
-- host: send(id,fields), target(npc), release(npc,zone,menu), schedule(fn,s),
--       player()->{index,status,mounted}, zone(), mob(index), dismount(),
--       stop(), clock(), log(event,detail)
local M={}
local REPLY=0x05C
-- wait: this incoming packet must arrive before the step is sent.
-- delay: then wait this long. final: the event closes and money is spent.
function M.steps(job,npc,zone,menu,player)
    local function option(index,value,automated)
        return {['Target']=npc.id,['Option Index']=index,['_unknown1']=value,['Target Index']=npc.index,
            ['Automated Message']=automated,['_unknown2']=0,['Zone']=zone,['Menu ID']=menu}
    end
    local t=job.target
    local update={id=0x016,name='update',fields={['Target Index']=player.index}}
    local map={id=0x114,name='map',wait=REPLY}
    if job.kind=='sg' then
        return {update,
            {id=0x05B,name='chapter',fields=option(7,0,true)},
            map,
            {id=0x05B,name='select',delay=.2,fields=option(1,0,true)},
            {id=0x05B,name='warp',wait=REPLY,final=true,zoning=true,fields=option(job.tabs and 257 or 1,t.index,false)}}
    end
    local q={update,
        {id=0x05B,name='chapter',fields=option(8,0,true)},
        map,
        {id=0x05B,name='select',delay=.2,fields=option(2,t.index,true)}}
    local l=job.landing
    if l then
        q[5]={id=0x05C,name='move',wait=REPLY,final=true,fields={['Target ID']=npc.id,['Target Index']=npc.index,
            ['Zone']=zone,['Menu ID']=menu,['X']=l.x,['Y']=l.y,['Z']=l.z,['_unknown1']=l.code,['Rotation']=l.h}}
        q[6]={id=0x05B,name='complete',wait=REPLY,delay=1,fields=option(3,0,false)}
    else
        q[5]={id=0x05B,name='warp',wait=REPLY,final=true,zoning=true,fields=option(2,t.index,false)}
    end
    return q
end
local function u32(s,o) local a,b,c,d=s:byte(o,o+3);return d and a+b*256+c*65536+d*16777216 end
local function u16(s,o) local a,b=s:byte(o,o+1);return b and a+b*256 end
function M.new(host)
    local R={}
    local cur
    local advance,start
    local function trace(c,t) c.trace[#c.trace+1]=t;host.log('WARP_STEP',t) end
    -- End the event on the server and unlock the client.
    local function release(c)
        if c.menu and not c.released and host.zone()==c.zone then
            c.released=true;trace(c,'release');host.release(c.npc,c.zone,c.menu)
        end
    end
    local function fail(c,why)
        if cur~=c then return end
        cur=nil;release(c)
        c.job.failed(why,('WARP diagnostic: %s menu=%s npc=%d zone=%d try=%d | %s'):format(
            c.job.kind,tostring(c.menu or 'none'),c.npc.index,c.zone,c.retry+1,table.concat(c.trace,' ')))
    end
    -- One more attempt, but never after the paying packet has been sent.
    local function retry(c,why)
        if cur~=c then return end
        if c.committed or c.retry>=1 then return fail(c,why) end
        release(c);trace(c,'retry')
        c.phase='retry';c.job.notice(why..' Trying once more.')
        host.schedule(function() if cur==c then start(c.job,c.retry+1,c.trace) end end,2)
    end
    advance=function(c)
        if cur~=c or c.phase~='menu' then return end
        local a=c.queue[c.i]
        if not a then
            cur=nil
            return c.job.landed()
        end
        if a.wait then
            if not a.waiting then
                a.waiting=true
                host.schedule(function()
                    if cur==c and a.wait and c.phase=='menu' then
                        trace(c,'no-reply-before-'..a.name);retry(c,'The warp menu did not answer.')
                    end
                end,3)
            end
            return
        end
        if a.delay then
            local s=a.delay;a.delay=nil
            return host.schedule(function() advance(c) end,s)
        end
        local mob=host.mob(c.npc.index)
        if host.zone()~=c.zone or not mob or mob.id~=c.npc.id then return fail(c,'The warp NPC is gone.') end
        if a.final then
            local ok,why=c.job.authorize()
            if not ok then return fail(c,why or 'Fare or budget is no longer valid.') end
        end
        if not host.send(a.id,a.fields) then trace(c,a.name..'(failed)');return fail(c,'Could not send a warp packet.') end
        trace(c,a.name);c.i=c.i+1
        if a.final then c.committed=true;c.job.committed() end
        if a.zoning then
            c.phase='zoning'
            host.schedule(function() if cur==c then fail(c,'The warp was sent but no zone change followed.') end end,20)
            return
        end
        return advance(c)
    end
    start=function(job,attempt,trail)
        local c={job=job,npc=job.npc,zone=host.zone(),retry=attempt,phase='talk',trace=trail or {}}
        cur=c
        host.stop()
        local function talk(try)
            if cur~=c or c.phase~='talk' then return end
            if try>3 then return fail(c,c.npc.name..' did not answer.') end
            local mob=host.mob(c.npc.index)
            if not mob or mob.id~=c.npc.id then return fail(c,'The warp NPC is gone.') end
            if not host.send(0x01A,{['Target']=c.npc.id,['Target Index']=c.npc.index,['Category']=0,['Param']=0,['_unknown1']=0}) then
                return fail(c,'Could not talk to '..c.npc.name..'.')
            end
            trace(c,'talk')
            host.schedule(function() talk(try+1) end,try==1 and 1.5 or 1.75)
        end
        local function ready()
            if cur~=c then return end
            local p=host.player()
            if not p or p.status~=0 then return fail(c,'Your character is busy; warp not started.') end
            host.target(c.npc)
            host.schedule(function() talk(1) end,.2)
        end
        local p=host.player()
        if p and p.mounted then
            host.dismount();trace(c,'dismount')
            local t0=host.clock()
            local function wait()
                if cur~=c then return end
                p=host.player()
                if p and p.mounted then
                    if host.clock()-t0>=3 then return fail(c,'Could not dismount.') end
                    return host.schedule(wait,.2)
                end
                host.schedule(ready,.6)
            end
            host.schedule(wait,.2)
        else ready() end
    end
    -- job: kind, npc, target, tabs, landing, verify(data), authorize(),
    --      committed(), landed(), failed(why,diagnostic), notice(text)
    function R.start(job)
        if cur then return false end
        start(job,0);return true
    end
    function R.active() return cur~=nil end
    function R.phase() return cur and cur.phase end
    -- The new zone is the acknowledgement of a zoning warp.
    function R.zoned() cur=nil end
    function R.stop()
        local c=cur;cur=nil
        if c then release(c) end
    end
    -- Genuine (not injected) incoming packets. True hides one from the client.
    function R.incoming(id,data)
        local c=cur
        if not c then return end
        if id==REPLY then
            trace(c,'reply')
            local a=c.phase=='menu' and c.queue[c.i]
            if a and a.wait==id then a.wait=nil;host.schedule(function() advance(c) end,0) end
            return
        end
        if id==0x052 then
            if c.phase=='menu' and #data>=5 and data:byte(5)%16==2 then
                trace(c,'event-skip')
                host.schedule(function() retry(c,'The warp was interrupted.') end,0)
            end
            return
        end
        if id~=0x034 and id~=0x032 then return end
        if c.phase~='talk' then trace(c,'extra-menu');return true end
        local from=u32(data,5)
        if from~=c.npc.id or id~=0x034 then
            -- Not our provider: leave that menu to the player.
            trace(c,'other-menu');fail(c,'A different menu opened.');return
        end
        c.menu=u16(data,45);c.phase='menu';trace(c,'menu')
        local ok,why=c.job.verify(data)
        if not ok then
            host.schedule(function() fail(c,why or 'The warp menu does not match the plan.') end,0)
            return true
        end
        c.queue=M.steps(c.job,c.npc,c.zone,c.menu,host.player());c.i=1
        host.schedule(function() advance(c) end,0)
        return true
    end
    return R
end
return M
