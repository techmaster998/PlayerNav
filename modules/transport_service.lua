-- Experimental multimodal journey coordinator. It never sends an NPC packet
-- or spends currency: the retail menu remains the authority. Walking and
-- arrival resumption use the existing live PlayerNav follower.
return function(api)
    local dir=api.root..'modules/'
    local registryLib=assert(loadfile(dir..'transport_registry.lua'))()
    local profileLib=assert(loadfile(dir..'transport_profile.lua'))()
    local graphLib=assert(loadfile(dir..'transport_network.lua'))()
    local planner=assert(loadfile(dir..'transport_planner.lua'))()
    local connect=assert(loadfile(dir..'transport_connect.lua'))()
    local fingerprint=assert(loadfile(dir..'gate_routes.lua'))().fingerprint
    local registry,profile,preview,job,active,lastMessage=nil,nil,nil,nil,nil,nil
    local probe=assert(loadfile(dir..'transport_probe.lua'))()(api)
    local M={}
    local filter=""
    local function tell(t) lastMessage=t;api.say(t) end
    local function init()
        if registry then return true end
        local r,why=registryLib.read(dir..'transport-locations.tsv')
        if not r then return nil,why end
        registry=r;profile=profileLib.open(api.root..'data/transport-profile/',registry,api.identity,api.ensure)
        return true
    end
    local function within(a,b,range,height)
        return a and b and a.zone==b.zone and (a.x-b.x)^2+(a.y-b.y)^2<=range^2 and math.abs(a.z-b.z)<=height
    end
    local function where(raw)
        local m=raw and api.raw() or api.position();local z=api.zone()
        if m and z and type(m.x)=='number' and type(m.y)=='number' and type(m.z)=='number' then
            return {zone=z,x=m.x,y=m.y,z=m.z}
        end
    end
    local function snapshot()
        local p=profile.snapshot();local speeds={}
        return {settings=p.settings,unlocks=p.unlocks,gil=api.gil() or p.balances.gil or 0,tabs=p.balances.tabs or 0,
            discount=api.discount(),free=p.balances.free==true,speed=function(z) if not speeds[z] then speeds[z]=api.speed(z) end;return speeds[z] end}
    end
    local function hash_file(path,pause,optional)
        local f=io.open(path,'rb');if not f then return optional and 0 or nil end
        local data=f:read(2000001);f:close()
        if not data or #data>2000000 then return end
        return fingerprint(data,pause)
    end
    local function prepare(origin,dest,pause,walkingOnly)
        local base=hash_file(dir..'zone_lines.lua',pause)
        local ext=hash_file(dir..'zone_lines_extended.lua',pause,true)
        if not base or not ext then return nil,'Walking catalog unavailable.' end
        local g,why=graphLib.read(api.root..'data/transport-network.tsv',registry,fingerprint,base,ext,pause)
        if not g then return nil,why end
        if dest.id and registry.byId[dest.id] then
            local n=g.nodes[dest.id]
            if not n then return nil,'This transportation location did not attach to its mesh. Check Manager audit.' end
            dest={id=dest.id,name=dest.name,zone=n.zone,x=n.x,y=n.y,z=n.z}
        end
        g,why=connect(g,api.nav,api.load,api.file,origin,dest,pause,api.speed)
        if not g then return nil,why end
        local p=snapshot();p.disableWarps=walkingOnly
        local results=planner.alternatives(g,'origin','goal',p,pause)
        return {graph=g,results=results,origin=origin,dest=dest,mode=p.settings.mode,profile=p,created=api.clock()}
    end
    local function goal(query)
        local mark=api.mark(query)
        if mark then return mark end
        local list=registry.search(query)
        if #list==1 then return list[1] end
        return nil,#list==0 and 'No matching mark or transportation location.' or 'Several locations match; use the location ID.'
    end
    local function cancel(message,quiet)
        local walking=active and active.walking
        job=nil;preview=nil;active=nil
        if walking and api.stop_walk then api.stop_walk() else api.clear_task() end
        if message and not quiet then tell(message) end
    end
    function M.stop() cancel(nil,true) end
    function M.logout() M.stop();probe.stop();if profile then profile.reset_session() end end
    function M.outgoing(id,data)
        probe.outgoing(id,data)
        local w=active and active.wait
        if not w or not w.menuVerified or not w.sameMenu then return end
        local action,index=registryLib.home_point_action(id,data,w.sameMenu)
        if action=='select' then
            w.sameSelected=index==w.leg.target.location.index
            w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
        elseif action=='request' then
            w.sameRequested=w.sameSelected;w.sameCompleted=nil
        elseif action=='complete' then
            w.sameCompleted=w.sameRequested
        elseif action=='cancel' then
            w.menuVerified=false;w.sameMenu=nil;w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
        end
    end
    function M.reply(id,data) probe.reply(id,data) end
    function M.busy() return active~=nil or job~=nil end
    -- Only called for the original menu-open packet. Live NPC and current
    -- zone identity are checked before any unlock state is updated.
    function M.incoming(data)
        local packet=registryLib.decode_packet(data)
        if not packet then return end
        local npc=api.npc(packet.index)
        local ready,why=init()
        local observed
        if ready then observed,why=registryLib.observe(registry,packet,npc,api.zone()) end
        -- Keep the opt-in diagnostic usable even when installation is
        -- incomplete. Unmatched menus never update unlocks or authorize
        -- arrival using a stale observation from a previous menu.
        probe.menu(packet,npc,observed,why)
        if active and active.wait then
            local w=active.wait
            w.menuVerified=false;w.arrivedAt=nil
            w.sameMenu=nil;w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil
        end
        if not observed then return end
        local ok=profile.observe(observed)
        if not ok then api.say('Transportation unlocks observed; could not save profile.') end
        if active and active.wait then
            local w=active.wait
            if observed.source.id==w.leg.source.id and observed.states[w.leg.target.id]=='U' and
                registryLib.matches(w.leg.source.location,npc,w.leg.source) then
                local p=snapshot()
                local price=planner.price(w.leg.source.location,w.leg.target.location,p.discount,observed.free)
                for _,c in ipairs(price or {}) do
                    if c.gil==w.leg.gil and c.tabs==w.leg.tabs and c.gil<=p.gil and c.tabs<=p.tabs and
                        active.spentGil+c.gil<=active.capGil and active.spentTabs+c.tabs<=active.capTabs then
                        w.menuVerified=true;w.gilBefore=observed.gil
                    end
                end
                if w.menuVerified then
                    if w.leg.kind=='hp' and w.leg.source.zone==w.leg.target.zone then w.sameMenu=packet end
                    tell('Unlock and funds verified. Choose '..w.leg.target.location.name..' in the game menu; check fee before accepting.')
                else tell('Transportation quote changed or exceeds budget. Do not accept; stop and preview again.') end
            else w.menuVerified=false end
        end
    end
    local function plan(query,walkingOnly)
        if not api.idle() or active or job then return tell('Stop the current journey first.') end
        local origin=where();if not origin then return tell('Wait for normal movement.') end
        if query=='' then return tell('Use //pn transport preview <mark or location ID>.') end
        local dest,why=goal(query);if not dest then return tell(why) end
        dest={zone=dest.zone,x=dest.x,y=dest.y,z=dest.z,name=dest.name,id=dest.id}
        preview=nil
        job={origin=origin,dest=dest,deadline=api.clock()+180,walkingOnly=walkingOnly}
        local j=job
        j.task=coroutine.create(function()
            return prepare(origin,dest,function() if api.clock()>=j.slice then coroutine.yield() end end,j.walkingOnly)
        end)
        api.set_task('transport_plan','Planning transportation')
        tell('Comparing Fastest, Cheapest and Balanced. No movement until Begin.')
    end
    local function begin(mode)
        if not preview or not api.idle() or active then return tell('Preview a transportation route first.') end
        mode=mode~='' and mode or preview.mode
        local result=preview.results[mode]
        if not result or result.error then return tell(result and result.error or 'Choose fastest, cheapest or balanced.') end
        if not within(where(),preview.origin,.75,.45) then preview=nil;return tell('Origin changed; preview again.') end
        local p=snapshot()
        if result.gil>math.min(p.gil,p.settings.gil) or result.tabs>math.min(p.tabs,p.settings.tabs) then return tell('Budget or balance changed; preview again.') end
        active={legs=planner.legs(result,preview.graph),graph=preview.graph,plan=result,index=1,
            capGil=p.settings.gil,capTabs=p.settings.tabs,spentGil=0,spentTabs=0,started=api.clock(),dest=preview.dest}
        preview=nil
        tell(('Beginning %s route | estimated %dg / %d tabs.'):format(mode,result.gil,result.tabs))
    end
    local function arrived(success)
        if not active or not active.walking then return end
        active.walking=nil
        if not success then cancel('Transportation journey stopped; preview again from your position.');return end
        local leg=active.legs[active.index]
        if not within(where(),leg.target,2,1.5) then cancel('Walking finished outside the planned endpoint.');return end
        active.index=active.index+1
    end
    function M.finished(message)
        if active and active.walking then
            arrived(type(message)=='string' and message:match('^PNAV arrived')~=nil)
        elseif active or job then cancel(nil,true)
        elseif message=='Stopped.' then preview=nil end
    end
    function M.zone_changed(z)
        probe.arrival(z)
        if active and active.wait then
            local w=active.wait
            if z~=w.leg.target.zone or not w.menuVerified then
                cancel('Unexpected or unverified warp; transportation stopped.');return true
            end
            w.zoneAt=api.clock();return true
        end
        if job or (active and active.verify) then cancel('Zone changed during transportation verification.');return true end
        if preview then preview=nil end
    end
    local function approach_provider(leg,now)
        local p=snapshot();local source,target=leg.source.location,leg.target.location
        if not within(where(),leg.source,2,1.5) or p.unlocks[source.id]~='U' or p.unlocks[target.id]~='U' or
            leg.gil>p.gil or leg.tabs>p.tabs or active.spentGil+leg.gil>active.capGil or active.spentTabs+leg.tabs>active.capTabs then
            return cancel('Warp prerequisites changed; preview again.')
        end
        -- Confirm the actual local NPC exists near the preprocessed point.
        local npc=api.find_npc(source,function(p,n) return registryLib.matches(p,n,leg.source) end)
        local me=where()
        if not npc or not within({zone=source.zone,x=npc.x,y=npc.y,z=npc.z},me,6,2) then
            return cancel('Transport NPC not within reach at the mapped landing. No warp initiated.')
        end
        local w={leg=leg,deadline=now+180,menuVerified=false}
        -- Validate the actual destination mesh before asking for a payment.
        if active.verifiedTarget~=leg.target.id then
            local f=api.file(leg.target.zone)
            if not f then return cancel('Warp destination mesh is missing.') end
            active.verify={deadline=now+120,leg=leg}
            local v=active.verify
            v.task=coroutine.create(function()
                local function pause() if api.clock()>=v.slice then coroutine.yield() end end
                local bytes=api.nav.read_payload(f,pause)
                return bytes and fingerprint(bytes,pause)==active.graph.meshes[leg.target.zone]
            end)
            api.set_task('transport_wait','Checking destination mesh')
            return
        end
        active.verifiedTarget=nil
        active.wait=w;api.set_task('transport_wait','Waiting for '..source.kind:upper()..' selection')
        tell(('Dismount if mounted. Use %s, select %s. Estimated %dg / %d tabs; do not accept a higher fee. Navigation resumes after verified arrival.'):format(
            source.name,target.name,leg.gil,leg.tabs))
    end
    function M.tick(now)
        if job then
            local j=job
            if now>j.deadline or not within(where(),j.origin,.75,.45) then cancel('Transportation preview cancelled: timeout or movement.');return true end
            j.slice=api.clock()+.005
            local ok,result,why=coroutine.resume(j.task)
            if not ok then cancel('Transportation planning failed: '..tostring(result));return true end
            if coroutine.status(j.task)=='dead' then
                job=nil;api.clear_task()
                if not result then tell(why or 'No transportation route.');return true end
                preview=result
                if j.walkingOnly then return begin('cheapest') or true end
                for _,mode in ipairs({'fastest','cheapest','balanced'}) do
                    local r=result.results[mode]
                    tell(r.error and (mode..': '..r.error) or ('%s: ~%ds | %dg / %d tabs'):format(mode,math.ceil(r.time),r.gil,r.tabs))
                end
                tell('Choose route in Travel or //pn transport begin fastest|cheapest|balanced.')
            end
            return true
        end
        if not active then return false end
        if active.verify then
            local v=active.verify
            if now>v.deadline or not within(where(),v.leg.source,2,1.5) then cancel('Destination verification cancelled.');return true end
            v.slice=api.clock()+.004
            local ok,result=coroutine.resume(v.task)
            if not ok then cancel('Destination mesh verification failed.');return true end
            if coroutine.status(v.task)=='dead' then
                active.verify=nil;api.clear_task()
                if not result then cancel('Destination mesh changed; rebuild transportation graph.');return true end
                active.verifiedTarget=v.leg.target.id
                approach_provider(v.leg,now)
            end
            return true
        end
        if active.wait then
            local w=active.wait;local z=api.zone()
            if now>w.deadline then cancel('Warp handoff timed out.');return true end
            -- Same-zone movement alone cannot prove a teleport. Require
            -- the manually selected destination and observed native request
            -- and completion, in addition to a stable landing.
            if w.menuVerified and within(where(),w.leg.target,8,2.5) and
                (w.zoneAt or (w.leg.source.zone==w.leg.target.zone and w.sameCompleted)) then
                w.arrivedAt=w.arrivedAt or now
                if now-w.arrivedAt>=3 then
                    local balance=api.gil()
                    local actual=w.gilBefore and balance and math.max(0,w.gilBefore-balance)
                    if actual and actual>w.leg.gil then return cancel('Observed gil spend exceeded the selected estimate. Journey stopped; preview again.') end
                    active.spentGil=active.spentGil+(actual or w.leg.gil);active.spentTabs=active.spentTabs+w.leg.tabs
                    active.wait=nil;active.index=active.index+1;api.clear_task()
                    tell('Warp arrival confirmed. Resuming live walking route.')
                end
            elseif w.zoneAt and now-w.zoneAt>30 and where() then cancel('Warp arrived outside the expected landing.');return true
            else w.arrivedAt=nil end
            return true
        end
        if active.walking then return false end
        if not api.idle() then return false end
        local leg=active.legs[active.index]
        if not leg then
            tell(('Transportation journey complete | estimated spend %dg / %d tabs.'):format(active.spentGil,active.spentTabs));active=nil;return true
        end
        if leg.kind=='walk' then
            if within(where(),leg.target,.7,1) then active.index=active.index+1;return true end
            active.walking=true
            if not api.walk(leg.target) then cancel('Unable to start walking leg.') end
        else
            approach_provider(leg,now)
        end
        return true
    end
    function M.command(action,query,value)
        action=action or 'status';query=query or ''
        if action=='probe' then return tell(probe.command(query)) end
        if action=='cancel' then return cancel('Transportation preview cancelled.') end
        local ok,why=init();if not ok then return tell(why) end
        if action=='preview' then return plan(query)
        elseif action=='begin' then return begin(query:lower())
        elseif action=='filter' then filter=query;return
        elseif action=='search' then
            local list=registry.search(query);local limit=math.min(#list,20)
            for i=1,limit do local p=list[i];api.say(p.id..' | '..profile.state(p.id)..' | '..p.name) end
            return tell(('%d matches (showing %d). U=unlocked, L=locked, ?=unknown.'):format(#list,limit))
        elseif action=='goto' then
            if not api.idle() or active then return tell('Stop navigation first.') end
            return plan(query,true)
        elseif action=='mode' or action=='gil' or action=='tabs' or action=='value' or action=='tabvalue' then
            if not api.idle() or active then return tell('Stop navigation first.') end
            local saved,err=profile.set(action,query:lower());if saved then preview=nil end
            return tell(saved and (action..' set to '..query..(err and (' ('..err..')') or '')) or err)
        end
        local p=snapshot()
        local totals={hp={U=0,L=0,['?']=0},sg={U=0,L=0,['?']=0}}
        for _,loc in ipairs(registry.list) do
            local t=totals[loc.kind];local state=p.unlocks[loc.id] or '?';t[state]=t[state]+1
        end
        local h,g=totals.hp,totals.sg
        tell(('%d unlocked, %d locked, %d unknown | %s | caps %dg / %d tabs'):format(h.U+g.U,h.L+g.L,h['?']+g['?'],p.settings.mode,p.settings.gil,p.settings.tabs))
        api.say(('Home Points: %d U / %d L / %d ? | Survival Guides: %d U / %d L / %d ?'):format(h.U,h.L,h['?'],g.U,g.L,g['?']))
        api.say('Open any Home Point and Survival Guide once to learn each network. //pn transport search, preview, goto, begin, mode, gil, tabs, value, tabvalue, probe, cancel.')
    end
    function M.view(query)
        if not registry then
            local ok=init();if not ok then return {status='Transportation catalog unavailable.'} end
        end
        local p=profile.snapshot()
        local list=registry.search(query or filter)
        local v={settings=p.settings,list=list,unlocks=p.unlocks,preview=preview,active=active,planning=job~=nil,status=lastMessage,filter=filter}
        return v
    end
    return M
end
