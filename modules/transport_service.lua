-- Multimodal coordinator: optional native menu navigation and payment.
-- All inputs go through the real game menu; network exchanges are observed only.
-- Walking and arrival use the existing live PlayerNav follower.
return function(api)
    local dir=api.root..'modules/'
    local registryLib=assert(loadfile(dir..'transport_registry.lua'))()
    local npcSearch=assert(loadfile(dir..'npc_search.lua'))()
    local profileLib=assert(loadfile(dir..'transport_profile.lua'))()
    local graphLib=assert(loadfile(dir..'transport_network.lua'))()
    local planner=assert(loadfile(dir..'transport_planner.lua'))()
    local atlasLib=assert(loadfile(dir..'transport_atlas.lua'))()
    local menus=assert(loadfile(dir..'transport_menus.lua'))()
    local opener=assert(loadfile(dir..'transport_automation.lua'))()
    local menuCatalog=assert(loadfile(dir..'transport_menu_catalog.lua'))()
    local menuDriver=assert(loadfile(dir..'transport_menu_driver.lua'))()
    local lastJourney,atlasSerial=nil,0
    local connect=assert(loadfile(dir..'transport_connect.lua'))()
    local fingerprint=assert(loadfile(dir..'gate_routes.lua'))().fingerprint
    local registry,profile,preview,job,active,lastMessage=nil,nil,nil,nil,nil,nil
    local probe=assert(loadfile(dir..'transport_probe.lua'))()(api)
    local M={}
    local filter=""
    local log=assert(loadfile(dir..'transport_journey_log.lua'))()(api)
    local function tell(t) lastMessage=t;api.say(t);log.event('STATUS',t) end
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
        if dest.zoneOnly then
            for _,r in pairs(results) do
                if r.edges then
                    local e=r.edges[#r.edges]
                    if e and e.to=='goal' then
                        local target=g.nodes[e.from]
                        r.destination={name=dest.name,zone=target.zone,x=target.x,y=target.y,z=target.z}
                        table.remove(r.edges)
                    end
                end
            end
        end
        return {graph=g,results=results,origin=origin,dest=dest,mode=p.settings.mode,profile=p,created=api.clock()}
    end
    local function goal(query)
        local npcIndex,npcId=query:match('^npc:(%d+):(%d+)$')
        npcIndex,npcId=tonumber(npcIndex),tonumber(npcId)
        if npcIndex and npcId then
            local entity=api.npc and api.npc(npcIndex)
            local resolved=npcSearch.resolve(entity and {entity} or {},query,api.zone())
            if not resolved or not entity or entity.id~=npcId or entity.id~=resolved.entityId or entity.index~=resolved.entityIndex then
                return nil,'NPC is no longer visible or targetable. Search again.'
            end
            return {id=resolved.id,kind='npc',name=resolved.name,zone=resolved.zone,
                x=resolved.x,y=resolved.y,z=resolved.z,entityId=resolved.entityId,entityIndex=resolved.entityIndex}
        end
        local mark
        if not query:match('^zone:%d+$') and not registry.byId[query] then
            mark=api.mark(query:gsub('^mark:',''))
            if mark then return mark end
            if query:match('^mark:') then return nil,'Saved mark not found.' end
        end
        local zoneID=tonumber(query:match('^zone:(%d+)$') or query)
        local match
        if api.zones then
            for _,z in ipairs(api.zones()) do
                if z.id==zoneID or z.name:lower()==query:lower() then
                    if match then return nil,'Several zones match; choose a search result.' end
                    match=z
                end
            end
        end
        if match then return {zone=match.id,name=match.name,zoneOnly=true} end
        local list=registry.search(query)
        if #list==1 then return list[1] end
        return nil,#list==0 and 'No matching zone, mark or transportation location.' or 'Several locations match; use the location ID.'
    end
    local function cancel(message,quiet)
        local walking=active and active.walking
        if active then
            log.finish('STOP',active.spentGil,active.spentTabs,message or 'Stopped')
            lastJourney={dest=active.dest,elapsed=api.clock()-active.started,success=false,gil=active.spentGil,tabs=active.spentTabs}
        end
        job=nil;preview=nil;active=nil
        if walking and api.stop_walk then api.stop_walk() else api.clear_task() end
        if message and not quiet then tell(message) end
    end
    function M.stop() cancel(nil,true) end
    function M.clearIdle()
        if not active and not job then preview=nil;lastJourney=nil end
    end
    function M.logout() M.stop();probe.stop();if profile then profile.reset_session() end end
    local function stop_menu(w,why)
        if w and w.driver and w.driver.stage~='done' and w.driver.stage~='stopped' then
            menuDriver.abort(w.driver,why);tell(why..' Continue in the game menu manually.')
        end
    end
    function M.manual_input(key)
        local w=active and active.wait
        if not w then return end
        if w.lastKey==key and api.clock()-(w.lastKeyAt or 0)<.3 then return end
        if w.opening then w.opening=nil end
        if w.driver and w.driver.stage=='manual' then return end
        stop_menu(w,'Native input interrupted automatic menu navigation.')
    end
    function M.text(original)
        local w=active and active.wait
        if not w or type(original)~='string' then return end
        local line=original:gsub('[%c]',' '):gsub('%s+',' '):lower()
        local kind
        if line:find('before you lies a survival guide',1,true) then kind='intro'
        elseif line:find('adventurers may travel to the location of any previous books visited',1,true) then kind='explanation'
        elseif menus.hp_quote(original,w.leg.target.location,w.leg.gil) then kind='quote'
        elseif w.driver and w.selected and w.leg.kind=='hp' and
            (line:find('gil to teleport to home point #',1,true) or line:find('there is no fee for teleporting to home point #',1,true)) then
            stop_menu(w,'Native Home Point fare or destination differs from the plan.');return
        end
        if kind then
            if kind=='intro' then w.introAt=api.clock() end
            if w.driver then menuDriver.text(w.driver,kind,api.clock());log.event('MENU_TEXT',kind) end
        end
    end
    function M.outgoing(id,data,injected)
        if injected then return end
        probe.outgoing(id,data)
        local w=active and active.wait
        if not w then return end
        -- A fresh genuine NPC interaction invalidates any previous menu
        -- evidence, even if the next event is not a transport menu.
        if id==0x01A and not w.committed and not w.sameCompleted then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil
            w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
            -- Our own Enter also produces 0x01A; do not re-arm the opener.
            w.opening=nil;w.driver=nil
            return
        end
        if not w.menuVerified or not w.menu then return end
        local action,index,currency=registryLib.native_option(id,data,w.menu)
        if w.driver and action then
            menuDriver.action(w.driver,action,index==w.leg.target.location.index,api.clock())
            if w.driver.stage=='stopped' and action=='other' then tell('Unexpected menu option. Continue manually.') end
            log.event('MENU_ACTION',action..' '..tostring(index or ''))
        end
        if action=='cancel' then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil;w.sameSelected=nil
            w.sameRequested=nil;w.sameCompleted=nil;w.committed=nil;w.arrivedAt=nil
            tell('Native menu cancelled. Reopen the planned provider or stop navigation.')
            return
        end
        if action=='select' then
            w.selected=index==w.leg.target.location.index
            w.committed=nil
            if not w.selected then tell('Wrong destination selected. Back out and choose '..w.leg.target.location.name..'.') end
        elseif action=='confirm' then
            local expected=w.leg.tabs>0 and 'tabs' or 'gil'
            if w.leg.source.zone~=w.leg.target.zone then
                w.committed=w.selected and index==w.leg.target.location.index and currency==expected
                if not w.committed then tell('Native selection differs from the plan. Navigation will not resume.') end
            end
        end
        if not w.sameMenu then return end
        local same,point=registryLib.home_point_action(id,data,w.sameMenu)
        if same=='select' then
            w.sameSelected=point==w.leg.target.location.index
            w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
        elseif same=='request' then
            if w.driver then menuDriver.action(w.driver,'same_request',true,api.clock()) end
            w.sameRequested=w.sameSelected;w.sameCompleted=nil
        elseif same=='complete' then
            w.sameCompleted=w.sameRequested
        end
    end
    function M.reply(id,data)
        probe.reply(id,data)
        local w=active and active.wait
        if w and w.menuVerified and w.driver and id==0x05C and type(data)=='string' and #data>=36 then
            menuDriver.reply(w.driver,api.clock(),w.leg.kind=='sg' and registryLib.sg_reply_tabs(data) or nil)
            log.event('MENU_REPLY',w.driver.stage)
        end
    end
    function M.interrupt()
        -- Generic client menu transitions may occur during a legitimate
        -- event. Never send cancellation or release packets.
    end
    function M.busy() return active~=nil or job~=nil end
    -- Only called for the original menu-open packet. Live NPC and current
    -- zone identity are checked before any unlock state is updated.
    function M.incoming(data)
        local packet=registryLib.decode_packet(data)
        if not packet then M.interrupt();return end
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
            w.menuVerified=false;w.arrivedAt=nil;w.selected=nil;w.committed=nil;w.menu=nil;w.opening=nil
            w.sameMenu=nil;w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.driver=nil
        end
        if not observed then
            return
        end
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
                        w.menuVerified=true;w.menu=packet;w.gilBefore=observed.gil;w.observation=observed
                    end
                end
                if w.menuVerified then
                    if w.leg.kind=='hp' and w.leg.source.zone==w.leg.target.zone then w.sameMenu=packet end
                    local path,err
                    if active.menunav then path,err=menus.sequence(menuCatalog,registry,observed.states,w.leg.source.location,w.leg.target.location) end
                    if (path or active.nativepay) and api.native_key and api.native_menu_state then
                        w.driver=menuDriver.start(w.leg.kind,path,active.nativepay,api.clock())
                        if w.introAt and api.clock()-w.introAt<5 then menuDriver.text(w.driver,'intro',api.clock()) end
                        if path then tell('Navigating native regional menu: '..w.leg.target.location.name..'.')
                        else tell('Choose '..w.leg.target.location.name..' manually; automatic payment needs verified selection and fare.') end
                        if err then tell(err) end
                    else
                        tell('Unlock and funds verified. Choose '..w.leg.target.location.name..' in the game menu; check fee before accepting.')
                    end
                    local h=w.hint
                    if h then tell('Menu: '..h.entry..' > '..(h.region and (h.region..' > ') or '')..h.area..(h.point and (' > '..h.point) or '')..' > '..h.confirm..' ('..h.payment..').') end
                else
                    tell('Transportation fare estimate changed or exceeds budget. Do not accept; stop and preview again.')
                end
            else
                w.menuVerified=false
            end
        end
    end
    local function plan(query,walkingOnly,startImmediately)
        if not api.idle() or active or job then return tell('Stop the current journey first.') end
        local origin=where();if not origin then return tell('Wait for normal movement.') end
        if query=='' then return tell('Use //pn transport preview <mark or location ID>.') end
        local dest,why=goal(query);if not dest then return tell(why) end
        dest={zone=dest.zone,x=dest.x,y=dest.y,z=dest.z,name=dest.name,id=dest.id,zoneOnly=dest.zoneOnly}
        if dest.zoneOnly and dest.zone==origin.zone then return tell('Already in '..dest.name..'; choose a specific destination.') end
        preview=nil;lastJourney=nil
        job={origin=origin,dest=dest,deadline=api.clock()+180,walkingOnly=walkingOnly,startImmediately=startImmediately}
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
        active={legs=planner.legs(result,preview.graph,p),graph=preview.graph,plan=result,index=1,
            capGil=math.min(p.settings.gil,result.gil),capTabs=math.min(p.settings.tabs,result.tabs),spentGil=0,spentTabs=0,legStarted=api.clock(),
            auto=false,menunav=p.settings.menunav==1,nativepay=p.settings.nativepay==1,openmenu=p.settings.openmenu==1 or p.settings.menunav==1,identity=api.identity(),started=api.clock(),dest=result.destination or preview.dest}
        if not result.atlas then atlasSerial=atlasSerial+1;result.atlas=atlasLib.build(result,preview.graph,-atlasSerial) end
        active.atlas=result.atlas
        preview=nil
        log.begin(active)
        tell(('Beginning %s route | estimated %dg / %d tabs.'):format(mode,result.gil,result.tabs))
    end
    local function arrived(success)
        if not active or not active.walking then return end
        active.walking=nil
        if not success then cancel('Transportation journey stopped; preview again from your position.');return end
        local leg=active.legs[active.index]
        if not within(where(),leg.target,2,1.5) then cancel('Walking finished outside the planned endpoint.');return end
        active.index=active.index+1;active.legStarted=api.clock()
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
            if z~=w.leg.target.zone or not w.menuVerified or not w.committed then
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
        local w={leg=leg,deadline=now+180,menuVerified=false,hint=menus.instructions(source,target,leg.gil,leg.tabs)}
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
        if active.openmenu and api.native_state and api.native_target and api.native_enter and api.native_dismount then
            w.opening=opener.start(npc,now)
            if w.opening then tell('Opening the native provider menu if the game is ready.') end
        end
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
                if j.startImmediately then return begin('cheapest') or true end
                for _,mode in ipairs({'fastest','cheapest','balanced'}) do
                    local r=result.results[mode]
                    tell(r.error and (mode..': '..r.error) or ('%s: ~%ds | %dg / %d tabs'):format(mode,math.ceil(r.time),r.gil,r.tabs))
                end
                tell('Choose route in Navigation or //pn transport begin fastest|cheapest|balanced.')
            end
            return true
        end
        if not active then return false end
        local identity=api.identity()
        if identity and identity~=active.identity then cancel('Character changed; transportation stopped.');return true end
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
            if w.opening then
                local source=w.leg.source
                local ran,why=opener.tick(w.opening,now,{
                    state=function()
                        local s=api.native_state()
                        if not s or api.identity()~=active.identity or not within(where(),source,2,1.5) then return end
                        local n=api.find_npc(source.location,function(p,m) return registryLib.matches(p,m,source) end)
                        local me=where()
                        if n and within({zone=z,x=n.x,y=n.y,z=n.z},me,6,2) then s.npc=n end
                        return s
                    end,
                    target=api.native_target,enter=function() w.lastKey='enter';w.lastKeyAt=now;return api.native_enter() end,dismount=api.native_dismount
                })
                if not ran then w.opening=nil;tell((why or 'Automatic opening unavailable.')..' Use the native menu manually.') end
            end
            if w.driver and w.driver.stage~='stopped' and w.driver.stage~='done' then
                local function payment(d)
                    if not active.nativepay or not w.menuVerified or not w.selected or w.committed or w.sameRequested then return end
                    local leg=w.leg;local p=snapshot()
                    local liveGil=api.gil()
                    if liveGil==nil or liveGil<leg.gil or leg.tabs>p.tabs or active.spentGil+leg.gil>active.capGil or active.spentTabs+leg.tabs>active.capTabs then return end
                    if leg.kind=='hp' and not d.quote then return end
                    if leg.kind=='sg' then
                        -- The captured retail selection reply carries the
                        -- tabs fee in its first word. Free-event layout is
                        -- different and is deliberately manual until tested.
                        if w.observation.free or d.sgTabs~=(p.discount and 10 or 50) then return end
                    end
                    for _,fare in ipairs(planner.price(leg.source.location,leg.target.location,p.discount,w.observation.free) or {}) do
                        if fare.gil==leg.gil and fare.tabs==leg.tabs then return leg.tabs>0 and 'tabs' or 'gil' end
                    end
                end
                local function safe()
                    local s=api.native_menu_state()
                    if not s or not s.safe or api.identity()~=active.identity or api.zone()~=w.menu.zone or not w.menuVerified then return false end
                    if s.target and (s.target.id~=w.menu.id or s.target.index~=w.menu.index) then return false end
                    local npc=api.npc(w.menu.index)
                    return s.event and npc and npc.id==w.menu.id and npc.index==w.menu.index
                end
                local state=api.native_menu_state()
                if state and not state.safe then stop_menu(w,'Game focus or chat changed.')
                else
                    local ran,why=menuDriver.tick(w.driver,now,{safe=safe,payment=payment,key=function(key)
                        w.lastKey=key;w.lastKeyAt=now;log.event('MENU_KEY',w.driver.stage..' '..key)
                        return api.native_key(key)
                    end})
                    if not ran then tell((why or 'Menu navigation stopped.')..' Continue manually.') end
                end
            end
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
                    active.spentGil=active.spentGil+math.max(actual or 0,w.leg.gil);active.spentTabs=active.spentTabs+w.leg.tabs
                    active.wait=nil;active.index=active.index+1;active.legStarted=api.clock();api.clear_task()
                    log.event('WARP_ARRIVAL',('zone=%d reserved_gil=%d reserved_tabs=%d observed_gil=%s'):format(z,w.leg.gil,w.leg.tabs,tostring(actual)))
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
            log.finish('COMPLETE',active.spentGil,active.spentTabs,'Arrived')
            lastJourney={dest=active.dest,elapsed=now-active.started,success=true,gil=active.spentGil,tabs=active.spentTabs,atlas=active.atlas}
            tell(('Transportation journey complete | estimated spend %dg / %d tabs.'):format(active.spentGil,active.spentTabs));active=nil;return true
        end
        if leg.kind=='walk' then
            if within(where(),leg.target,.7,1) then active.index=active.index+1;active.legStarted=api.clock();return true end
            active.walking=true
            log.event('WALK',('leg=%d zone=%d'):format(active.index,leg.target.zone))
            if not api.walk(leg.target) then cancel('Unable to start walking leg.') end
        else
            log.event('WARP',('leg=%d kind=%s from=%s to=%s gil=%d tabs=%d'):format(active.index,leg.kind,leg.source.id,leg.target.id,leg.gil,leg.tabs))
            approach_provider(leg,now)
        end
        return true
    end
    function M.command(action,query,value)
        action=action or 'status';query=(query or ''):match('^%s*(.-)%s*$')
        if action=='probe' then return tell(probe.command(query)) end
        if action=='cancel' then return cancel('Transportation preview cancelled.') end
        local ok,why=init();if not ok then return tell(why) end
        if action=='preview' then return plan(query)
        elseif action=='preview-walk' then return plan(query,true)
        elseif action=='begin' then return begin(query:lower())
        elseif action=='filter' then filter=query;return
        elseif action=='search' then
            local list=M.search(query);local limit=math.min(#list,20)
            for i=1,limit do local p=list[i];api.say(p.id..' | '..(p.unlock or p.kind)..' | '..p.name) end
            return tell(('%d matches (showing %d). U=unlocked, L=locked, ?=unknown.'):format(#list,limit))
        elseif action=='goto' then
            if not api.idle() or active then return tell('Stop navigation first.') end
            return plan(query,true,true)
        elseif action=='auto' then
            return tell('Legacy auto setting ignored. Use //pn transport menunav on and //pn transport nativepay on for native input.')
        elseif action=='menu' then
            local kind=query:lower()
            if kind~='hp' and kind~='sg' then return tell('Use //pn transport menu hp|sg for unlocked locations.') end
            local list=menus.candidates(registry,profile.snapshot().unlocks,kind)
            local limit=math.min(#list,20)
            for i=1,limit do api.say(list[i].id..' | '..list[i].name) end
            return tell(('%d unlocked destinations (showing %d; use search for all). Not cursor order.'):format(#list,limit))
        elseif action=='mode' or action=='gil' or action=='tabs' or action=='value' or action=='tabvalue' or action=='openmenu' or action=='menunav' or action=='nativepay' then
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
        api.say('Native menu opening: '..(p.settings.openmenu==1 and 'ON' or 'OFF')..'. Menu navigation: '..(p.settings.menunav==1 and 'ON' or 'OFF')..'. Automatic payment: '..(p.settings.nativepay==1 and 'ON' or 'OFF')..'.')
        api.say('Open any Home Point and Survival Guide once to learn each network. //pn transport search, preview, goto, begin, mode, gil, tabs, value, tabvalue, openmenu, menunav, nativepay, menu, probe, cancel.')
    end
    local function search_all(query,category)
        local q=(query or ''):lower()
        local list={}
        local unlocked=profile.snapshot().unlocks
        local function add(row)
            if (category=='all' or category==nil or category==row.kind) and
                (row.name:lower():find(q,1,true) or row.id:lower()==q or tostring(row.zone)==q) then
                list[#list+1]=row
            end
        end
        for _,m in ipairs(api.marks and api.marks() or {}) do
            add({id='mark:'..m.name,name=m.name,kind='mark',zone=m.zone,query='mark:'..m.name})
        end
        for _,z in ipairs(api.zones and api.zones() or {}) do
            add({id='zone:'..z.id,name=z.name,kind='zone',zone=z.id,query='zone:'..z.id})
        end
        for _,p in ipairs(registry.list) do
            add({id=p.id,name=p.name,kind=p.kind,zone=p.zone,query=p.id,unlock=unlocked[p.id] or '?'})
        end
        if api.entities then
            local visible=npcSearch.search(api.entities(),q,api.zone())
            for _,n in ipairs(visible) do
                if category=='all' or category==nil or category=='npc' then list[#list+1]=n end
            end
        end
        table.sort(list,function(a,b)
            local ae,be=a.name:lower()==q,b.name:lower()==q
            if ae~=be then return ae end
            local rank={mark=1,zone=2,hp=3,sg=4,npc=5}
            if rank[a.kind]~=rank[b.kind] then return rank[a.kind]<rank[b.kind] end
            if a.name:lower()~=b.name:lower() then return a.name:lower()<b.name:lower() end
            return a.id<b.id
        end)
        return list
    end
    function M.search(query,category)
        if not init() then return {} end
        return search_all(query,category)
    end
    function M.select(mode)
        if preview and preview.results[mode] and not preview.results[mode].error then preview.choice=mode end
    end
    function M.atlas()
        if preview then
            local r=preview.results[preview.choice or preview.mode]
            if r and not r.error and not r.atlas then
                atlasSerial=atlasSerial+1;r.atlas=atlasLib.build(r,preview.graph,-atlasSerial)
            end
            return r and r.atlas
        elseif active and active.atlas then
            return atlasLib.update(active.atlas,active,api.zone(),where(true))
        elseif lastJourney and lastJourney.atlas then
            return atlasLib.update(lastJourney.atlas,nil,api.zone(),nil,lastJourney.success)
        end
    end
    function M.view(query)
        if not registry then
            local ok=init();if not ok then return {status='Transportation catalog unavailable.'} end
        end
        local p=profile.snapshot()
        if active then
            local remaining=0
            for i=active.index,#active.legs do
                local seconds=active.legs[i].seconds or 0
                if i==active.index then seconds=math.max(0,seconds-(api.clock()-active.legStarted)) end
                remaining=remaining+seconds
            end
            active.remaining=remaining
        end
        local list=registry.search(query or filter)
        p.settings.auto=0
        local v={settings=p.settings,list=list,unlocks=p.unlocks,preview=preview,active=active,planning=job~=nil,status=lastMessage,filter=filter,last=lastJourney}
        return v
    end
    return M
end
))
        if npcIndex then
            local entity=api.npc and api.npc(npcIndex)
            local resolved=npcSearch.resolve(entity and {entity} or {},query,api.zone())
            if not resolved or not entity or entity.id~=npcId or entity.id~=resolved.entityId or entity.index~=resolved.entityIndex then
                return nil,'NPC is no longer visible or targetable. Search again.'
            end
            return {id=resolved.id,kind='npc',name=resolved.name,zone=resolved.zone,
                x=resolved.x,y=resolved.y,z=resolved.z,entityId=resolved.entityId,entityIndex=resolved.entityIndex}
        end
        local mark
        if not query:match('^zone:%d+$') and not registry.byId[query] then
            mark=api.mark(query:gsub('^mark:',''))
            if mark then return mark end
            if query:match('^mark:') then return nil,'Saved mark not found.' end
        end
        local zoneID=tonumber(query:match('^zone:(%d+)$') or query)
        local match
        if api.zones then
            for _,z in ipairs(api.zones()) do
                if z.id==zoneID or z.name:lower()==query:lower() then
                    if match then return nil,'Several zones match; choose a search result.' end
                    match=z
                end
            end
        end
        if match then return {zone=match.id,name=match.name,zoneOnly=true} end
        local list=registry.search(query)
        if #list==1 then return list[1] end
        return nil,#list==0 and 'No matching zone, mark or transportation location.' or 'Several locations match; use the location ID.'
    end
    local function cancel(message,quiet)
        local walking=active and active.walking
        if active then
            log.finish('STOP',active.spentGil,active.spentTabs,message or 'Stopped')
            lastJourney={dest=active.dest,elapsed=api.clock()-active.started,success=false,gil=active.spentGil,tabs=active.spentTabs}
        end
        job=nil;preview=nil;active=nil
        if walking and api.stop_walk then api.stop_walk() else api.clear_task() end
        if message and not quiet then tell(message) end
    end
    function M.stop() cancel(nil,true) end
    function M.clearIdle()
        if not active and not job then preview=nil;lastJourney=nil end
    end
    function M.logout() M.stop();probe.stop();if profile then profile.reset_session() end end
    local function stop_menu(w,why)
        if w and w.driver and w.driver.stage~='done' and w.driver.stage~='stopped' then
            menuDriver.abort(w.driver,why);tell(why..' Continue in the game menu manually.')
        end
    end
    function M.manual_input(key)
        local w=active and active.wait
        if not w then return end
        if w.lastKey==key and api.clock()-(w.lastKeyAt or 0)<.3 then return end
        if w.opening then w.opening=nil end
        if w.driver and w.driver.stage=='manual' then return end
        stop_menu(w,'Native input interrupted automatic menu navigation.')
    end
    function M.text(original)
        local w=active and active.wait
        if not w or type(original)~='string' then return end
        local line=original:gsub('[%c]',' '):gsub('%s+',' '):lower()
        local kind
        if line:find('before you lies a survival guide',1,true) then kind='intro'
        elseif line:find('adventurers may travel to the location of any previous books visited',1,true) then kind='explanation'
        elseif menus.hp_quote(original,w.leg.target.location,w.leg.gil) then kind='quote'
        elseif w.driver and w.selected and w.leg.kind=='hp' and
            (line:find('gil to teleport to home point #',1,true) or line:find('there is no fee for teleporting to home point #',1,true)) then
            stop_menu(w,'Native Home Point fare or destination differs from the plan.');return
        end
        if kind then
            if kind=='intro' then w.introAt=api.clock() end
            if w.driver then menuDriver.text(w.driver,kind,api.clock());log.event('MENU_TEXT',kind) end
        end
    end
    function M.outgoing(id,data,injected)
        if injected then return end
        probe.outgoing(id,data)
        local w=active and active.wait
        if not w then return end
        -- A fresh genuine NPC interaction invalidates any previous menu
        -- evidence, even if the next event is not a transport menu.
        if id==0x01A and not w.committed and not w.sameCompleted then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil
            w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
            -- Our own Enter also produces 0x01A; do not re-arm the opener.
            w.opening=nil;w.driver=nil
            return
        end
        if not w.menuVerified or not w.menu then return end
        local action,index,currency=registryLib.native_option(id,data,w.menu)
        if w.driver and action then
            menuDriver.action(w.driver,action,index==w.leg.target.location.index,api.clock())
            if w.driver.stage=='stopped' and action=='other' then tell('Unexpected menu option. Continue manually.') end
            log.event('MENU_ACTION',action..' '..tostring(index or ''))
        end
        if action=='cancel' then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil;w.sameSelected=nil
            w.sameRequested=nil;w.sameCompleted=nil;w.committed=nil;w.arrivedAt=nil
            tell('Native menu cancelled. Reopen the planned provider or stop navigation.')
            return
        end
        if action=='select' then
            w.selected=index==w.leg.target.location.index
            w.committed=nil
            if not w.selected then tell('Wrong destination selected. Back out and choose '..w.leg.target.location.name..'.') end
        elseif action=='confirm' then
            local expected=w.leg.tabs>0 and 'tabs' or 'gil'
            if w.leg.source.zone~=w.leg.target.zone then
                w.committed=w.selected and index==w.leg.target.location.index and currency==expected
                if not w.committed then tell('Native selection differs from the plan. Navigation will not resume.') end
            end
        end
        if not w.sameMenu then return end
        local same,point=registryLib.home_point_action(id,data,w.sameMenu)
        if same=='select' then
            w.sameSelected=point==w.leg.target.location.index
            w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
        elseif same=='request' then
            if w.driver then menuDriver.action(w.driver,'same_request',true,api.clock()) end
            w.sameRequested=w.sameSelected;w.sameCompleted=nil
        elseif same=='complete' then
            w.sameCompleted=w.sameRequested
        end
    end
    function M.reply(id,data)
        probe.reply(id,data)
        local w=active and active.wait
        if w and w.menuVerified and w.driver and id==0x05C and type(data)=='string' and #data>=36 then
            menuDriver.reply(w.driver,api.clock(),w.leg.kind=='sg' and registryLib.sg_reply_tabs(data) or nil)
            log.event('MENU_REPLY',w.driver.stage)
        end
    end
    function M.interrupt()
        -- Generic client menu transitions may occur during a legitimate
        -- event. Never send cancellation or release packets.
    end
    function M.busy() return active~=nil or job~=nil end
    -- Only called for the original menu-open packet. Live NPC and current
    -- zone identity are checked before any unlock state is updated.
    function M.incoming(data)
        local packet=registryLib.decode_packet(data)
        if not packet then M.interrupt();return end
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
            w.menuVerified=false;w.arrivedAt=nil;w.selected=nil;w.committed=nil;w.menu=nil;w.opening=nil
            w.sameMenu=nil;w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.driver=nil
        end
        if not observed then
            return
        end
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
                        w.menuVerified=true;w.menu=packet;w.gilBefore=observed.gil;w.observation=observed
                    end
                end
                if w.menuVerified then
                    if w.leg.kind=='hp' and w.leg.source.zone==w.leg.target.zone then w.sameMenu=packet end
                    local path,err
                    if active.menunav then path,err=menus.sequence(menuCatalog,registry,observed.states,w.leg.source.location,w.leg.target.location) end
                    if (path or active.nativepay) and api.native_key and api.native_menu_state then
                        w.driver=menuDriver.start(w.leg.kind,path,active.nativepay,api.clock())
                        if w.introAt and api.clock()-w.introAt<5 then menuDriver.text(w.driver,'intro',api.clock()) end
                        if path then tell('Navigating native regional menu: '..w.leg.target.location.name..'.')
                        else tell('Choose '..w.leg.target.location.name..' manually; automatic payment needs verified selection and fare.') end
                        if err then tell(err) end
                    else
                        tell('Unlock and funds verified. Choose '..w.leg.target.location.name..' in the game menu; check fee before accepting.')
                    end
                    local h=w.hint
                    if h then tell('Menu: '..h.entry..' > '..(h.region and (h.region..' > ') or '')..h.area..(h.point and (' > '..h.point) or '')..' > '..h.confirm..' ('..h.payment..').') end
                else
                    tell('Transportation fare estimate changed or exceeds budget. Do not accept; stop and preview again.')
                end
            else
                w.menuVerified=false
            end
        end
    end
    local function plan(query,walkingOnly,startImmediately)
        if not api.idle() or active or job then return tell('Stop the current journey first.') end
        local origin=where();if not origin then return tell('Wait for normal movement.') end
        if query=='' then return tell('Use //pn transport preview <mark or location ID>.') end
        local dest,why=goal(query);if not dest then return tell(why) end
        dest={zone=dest.zone,x=dest.x,y=dest.y,z=dest.z,name=dest.name,id=dest.id,zoneOnly=dest.zoneOnly}
        if dest.zoneOnly and dest.zone==origin.zone then return tell('Already in '..dest.name..'; choose a specific destination.') end
        preview=nil;lastJourney=nil
        job={origin=origin,dest=dest,deadline=api.clock()+180,walkingOnly=walkingOnly,startImmediately=startImmediately}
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
        active={legs=planner.legs(result,preview.graph,p),graph=preview.graph,plan=result,index=1,
            capGil=math.min(p.settings.gil,result.gil),capTabs=math.min(p.settings.tabs,result.tabs),spentGil=0,spentTabs=0,legStarted=api.clock(),
            auto=false,menunav=p.settings.menunav==1,nativepay=p.settings.nativepay==1,openmenu=p.settings.openmenu==1 or p.settings.menunav==1,identity=api.identity(),started=api.clock(),dest=result.destination or preview.dest}
        if not result.atlas then atlasSerial=atlasSerial+1;result.atlas=atlasLib.build(result,preview.graph,-atlasSerial) end
        active.atlas=result.atlas
        preview=nil
        log.begin(active)
        tell(('Beginning %s route | estimated %dg / %d tabs.'):format(mode,result.gil,result.tabs))
    end
    local function arrived(success)
        if not active or not active.walking then return end
        active.walking=nil
        if not success then cancel('Transportation journey stopped; preview again from your position.');return end
        local leg=active.legs[active.index]
        if not within(where(),leg.target,2,1.5) then cancel('Walking finished outside the planned endpoint.');return end
        active.index=active.index+1;active.legStarted=api.clock()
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
            if z~=w.leg.target.zone or not w.menuVerified or not w.committed then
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
        local w={leg=leg,deadline=now+180,menuVerified=false,hint=menus.instructions(source,target,leg.gil,leg.tabs)}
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
        if active.openmenu and api.native_state and api.native_target and api.native_enter and api.native_dismount then
            w.opening=opener.start(npc,now)
            if w.opening then tell('Opening the native provider menu if the game is ready.') end
        end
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
                if j.startImmediately then return begin('cheapest') or true end
                for _,mode in ipairs({'fastest','cheapest','balanced'}) do
                    local r=result.results[mode]
                    tell(r.error and (mode..': '..r.error) or ('%s: ~%ds | %dg / %d tabs'):format(mode,math.ceil(r.time),r.gil,r.tabs))
                end
                tell('Choose route in Navigation or //pn transport begin fastest|cheapest|balanced.')
            end
            return true
        end
        if not active then return false end
        local identity=api.identity()
        if identity and identity~=active.identity then cancel('Character changed; transportation stopped.');return true end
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
            if w.opening then
                local source=w.leg.source
                local ran,why=opener.tick(w.opening,now,{
                    state=function()
                        local s=api.native_state()
                        if not s or api.identity()~=active.identity or not within(where(),source,2,1.5) then return end
                        local n=api.find_npc(source.location,function(p,m) return registryLib.matches(p,m,source) end)
                        local me=where()
                        if n and within({zone=z,x=n.x,y=n.y,z=n.z},me,6,2) then s.npc=n end
                        return s
                    end,
                    target=api.native_target,enter=function() w.lastKey='enter';w.lastKeyAt=now;return api.native_enter() end,dismount=api.native_dismount
                })
                if not ran then w.opening=nil;tell((why or 'Automatic opening unavailable.')..' Use the native menu manually.') end
            end
            if w.driver and w.driver.stage~='stopped' and w.driver.stage~='done' then
                local function payment(d)
                    if not active.nativepay or not w.menuVerified or not w.selected or w.committed or w.sameRequested then return end
                    local leg=w.leg;local p=snapshot()
                    local liveGil=api.gil()
                    if liveGil==nil or liveGil<leg.gil or leg.tabs>p.tabs or active.spentGil+leg.gil>active.capGil or active.spentTabs+leg.tabs>active.capTabs then return end
                    if leg.kind=='hp' and not d.quote then return end
                    if leg.kind=='sg' then
                        -- The captured retail selection reply carries the
                        -- tabs fee in its first word. Free-event layout is
                        -- different and is deliberately manual until tested.
                        if w.observation.free or d.sgTabs~=(p.discount and 10 or 50) then return end
                    end
                    for _,fare in ipairs(planner.price(leg.source.location,leg.target.location,p.discount,w.observation.free) or {}) do
                        if fare.gil==leg.gil and fare.tabs==leg.tabs then return leg.tabs>0 and 'tabs' or 'gil' end
                    end
                end
                local function safe()
                    local s=api.native_menu_state()
                    if not s or not s.safe or api.identity()~=active.identity or api.zone()~=w.menu.zone or not w.menuVerified then return false end
                    if s.target and (s.target.id~=w.menu.id or s.target.index~=w.menu.index) then return false end
                    local npc=api.npc(w.menu.index)
                    return s.event and npc and npc.id==w.menu.id and npc.index==w.menu.index
                end
                local state=api.native_menu_state()
                if state and not state.safe then stop_menu(w,'Game focus or chat changed.')
                else
                    local ran,why=menuDriver.tick(w.driver,now,{safe=safe,payment=payment,key=function(key)
                        w.lastKey=key;w.lastKeyAt=now;log.event('MENU_KEY',w.driver.stage..' '..key)
                        return api.native_key(key)
                    end})
                    if not ran then tell((why or 'Menu navigation stopped.')..' Continue manually.') end
                end
            end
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
                    active.spentGil=active.spentGil+math.max(actual or 0,w.leg.gil);active.spentTabs=active.spentTabs+w.leg.tabs
                    active.wait=nil;active.index=active.index+1;active.legStarted=api.clock();api.clear_task()
                    log.event('WARP_ARRIVAL',('zone=%d reserved_gil=%d reserved_tabs=%d observed_gil=%s'):format(z,w.leg.gil,w.leg.tabs,tostring(actual)))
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
            log.finish('COMPLETE',active.spentGil,active.spentTabs,'Arrived')
            lastJourney={dest=active.dest,elapsed=now-active.started,success=true,gil=active.spentGil,tabs=active.spentTabs,atlas=active.atlas}
            tell(('Transportation journey complete | estimated spend %dg / %d tabs.'):format(active.spentGil,active.spentTabs));active=nil;return true
        end
        if leg.kind=='walk' then
            if within(where(),leg.target,.7,1) then active.index=active.index+1;active.legStarted=api.clock();return true end
            active.walking=true
            log.event('WALK',('leg=%d zone=%d'):format(active.index,leg.target.zone))
            if not api.walk(leg.target) then cancel('Unable to start walking leg.') end
        else
            log.event('WARP',('leg=%d kind=%s from=%s to=%s gil=%d tabs=%d'):format(active.index,leg.kind,leg.source.id,leg.target.id,leg.gil,leg.tabs))
            approach_provider(leg,now)
        end
        return true
    end
    function M.command(action,query,value)
        action=action or 'status';query=(query or ''):match('^%s*(.-)%s*$')
        if action=='probe' then return tell(probe.command(query)) end
        if action=='cancel' then return cancel('Transportation preview cancelled.') end
        local ok,why=init();if not ok then return tell(why) end
        if action=='preview' then return plan(query)
        elseif action=='preview-walk' then return plan(query,true)
        elseif action=='begin' then return begin(query:lower())
        elseif action=='filter' then filter=query;return
        elseif action=='search' then
            local list=M.search(query);local limit=math.min(#list,20)
            for i=1,limit do local p=list[i];api.say(p.id..' | '..(p.unlock or p.kind)..' | '..p.name) end
            return tell(('%d matches (showing %d). U=unlocked, L=locked, ?=unknown.'):format(#list,limit))
        elseif action=='goto' then
            if not api.idle() or active then return tell('Stop navigation first.') end
            return plan(query,true,true)
        elseif action=='auto' then
            return tell('Legacy auto setting ignored. Use //pn transport menunav on and //pn transport nativepay on for native input.')
        elseif action=='menu' then
            local kind=query:lower()
            if kind~='hp' and kind~='sg' then return tell('Use //pn transport menu hp|sg for unlocked locations.') end
            local list=menus.candidates(registry,profile.snapshot().unlocks,kind)
            local limit=math.min(#list,20)
            for i=1,limit do api.say(list[i].id..' | '..list[i].name) end
            return tell(('%d unlocked destinations (showing %d; use search for all). Not cursor order.'):format(#list,limit))
        elseif action=='mode' or action=='gil' or action=='tabs' or action=='value' or action=='tabvalue' or action=='openmenu' or action=='menunav' or action=='nativepay' then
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
        api.say('Native menu opening: '..(p.settings.openmenu==1 and 'ON' or 'OFF')..'. Menu navigation: '..(p.settings.menunav==1 and 'ON' or 'OFF')..'. Automatic payment: '..(p.settings.nativepay==1 and 'ON' or 'OFF')..'.')
        api.say('Open any Home Point and Survival Guide once to learn each network. //pn transport search, preview, goto, begin, mode, gil, tabs, value, tabvalue, openmenu, menunav, nativepay, menu, probe, cancel.')
    end
    local function search_all(query,category)
        local q=(query or ''):lower()
        local list={}
        local unlocked=profile.snapshot().unlocks
        local function add(row)
            if (category=='all' or category==nil or category==row.kind) and
                (row.name:lower():find(q,1,true) or row.id:lower()==q or tostring(row.zone)==q) then
                list[#list+1]=row
            end
        end
        for _,m in ipairs(api.marks and api.marks() or {}) do
            add({id='mark:'..m.name,name=m.name,kind='mark',zone=m.zone,query='mark:'..m.name})
        end
        for _,z in ipairs(api.zones and api.zones() or {}) do
            add({id='zone:'..z.id,name=z.name,kind='zone',zone=z.id,query='zone:'..z.id})
        end
        for _,p in ipairs(registry.list) do
            add({id=p.id,name=p.name,kind=p.kind,zone=p.zone,query=p.id,unlock=unlocked[p.id] or '?'})
        end
        table.sort(list,function(a,b)
            local ae,be=a.name:lower()==q,b.name:lower()==q
            if ae~=be then return ae end
            local rank={mark=1,zone=2,hp=3,sg=4}
            if rank[a.kind]~=rank[b.kind] then return rank[a.kind]<rank[b.kind] end
            if a.name:lower()~=b.name:lower() then return a.name:lower()<b.name:lower() end
            return a.id<b.id
        end)
        return list
    end
    function M.search(query,category)
        if not init() then return {} end
        return search_all(query,category)
    end
    function M.select(mode)
        if preview and preview.results[mode] and not preview.results[mode].error then preview.choice=mode end
    end
    function M.atlas()
        if preview then
            local r=preview.results[preview.choice or preview.mode]
            if r and not r.error and not r.atlas then
                atlasSerial=atlasSerial+1;r.atlas=atlasLib.build(r,preview.graph,-atlasSerial)
            end
            return r and r.atlas
        elseif active and active.atlas then
            return atlasLib.update(active.atlas,active,api.zone(),where(true))
        elseif lastJourney and lastJourney.atlas then
            return atlasLib.update(lastJourney.atlas,nil,api.zone(),nil,lastJourney.success)
        end
    end
    function M.view(query)
        if not registry then
            local ok=init();if not ok then return {status='Transportation catalog unavailable.'} end
        end
        local p=profile.snapshot()
        if active then
            local remaining=0
            for i=active.index,#active.legs do
                local seconds=active.legs[i].seconds or 0
                if i==active.index then seconds=math.max(0,seconds-(api.clock()-active.legStarted)) end
                remaining=remaining+seconds
            end
            active.remaining=remaining
        end
        local list=registry.search(query or filter)
        p.settings.auto=0
        local v={settings=p.settings,list=list,unlocks=p.unlocks,preview=preview,active=active,planning=job~=nil,status=lastMessage,filter=filter,last=lastJourney}
        return v
    end
    return M
end
))
        if npcIndex then
            local entity=api.npc and api.npc(npcIndex)
            local resolved=npcSearch.resolve(entity and {entity} or {},query,api.zone())
            if not resolved or not entity or entity.id~=resolved.entityId or entity.index~=resolved.entityIndex then
                return nil,'NPC is no longer visible or targetable. Search again.'
            end
            return {id=resolved.id,kind='npc',name=resolved.name,zone=resolved.zone,
                x=resolved.x,y=resolved.y,z=resolved.z,entityId=resolved.entityId,entityIndex=resolved.entityIndex}
        end
        local mark
        if not query:match('^zone:%d+$') and not registry.byId[query] then
            mark=api.mark(query:gsub('^mark:',''))
            if mark then return mark end
            if query:match('^mark:') then return nil,'Saved mark not found.' end
        end
        local zoneID=tonumber(query:match('^zone:(%d+)$') or query)
        local match
        if api.zones then
            for _,z in ipairs(api.zones()) do
                if z.id==zoneID or z.name:lower()==query:lower() then
                    if match then return nil,'Several zones match; choose a search result.' end
                    match=z
                end
            end
        end
        if match then return {zone=match.id,name=match.name,zoneOnly=true} end
        local list=registry.search(query)
        if #list==1 then return list[1] end
        return nil,#list==0 and 'No matching zone, mark or transportation location.' or 'Several locations match; use the location ID.'
    end
    local function cancel(message,quiet)
        local walking=active and active.walking
        if active then
            log.finish('STOP',active.spentGil,active.spentTabs,message or 'Stopped')
            lastJourney={dest=active.dest,elapsed=api.clock()-active.started,success=false,gil=active.spentGil,tabs=active.spentTabs}
        end
        job=nil;preview=nil;active=nil
        if walking and api.stop_walk then api.stop_walk() else api.clear_task() end
        if message and not quiet then tell(message) end
    end
    function M.stop() cancel(nil,true) end
    function M.clearIdle()
        if not active and not job then preview=nil;lastJourney=nil end
    end
    function M.logout() M.stop();probe.stop();if profile then profile.reset_session() end end
    local function stop_menu(w,why)
        if w and w.driver and w.driver.stage~='done' and w.driver.stage~='stopped' then
            menuDriver.abort(w.driver,why);tell(why..' Continue in the game menu manually.')
        end
    end
    function M.manual_input(key)
        local w=active and active.wait
        if not w then return end
        if w.lastKey==key and api.clock()-(w.lastKeyAt or 0)<.3 then return end
        if w.opening then w.opening=nil end
        if w.driver and w.driver.stage=='manual' then return end
        stop_menu(w,'Native input interrupted automatic menu navigation.')
    end
    function M.text(original)
        local w=active and active.wait
        if not w or type(original)~='string' then return end
        local line=original:gsub('[%c]',' '):gsub('%s+',' '):lower()
        local kind
        if line:find('before you lies a survival guide',1,true) then kind='intro'
        elseif line:find('adventurers may travel to the location of any previous books visited',1,true) then kind='explanation'
        elseif menus.hp_quote(original,w.leg.target.location,w.leg.gil) then kind='quote'
        elseif w.driver and w.selected and w.leg.kind=='hp' and
            (line:find('gil to teleport to home point #',1,true) or line:find('there is no fee for teleporting to home point #',1,true)) then
            stop_menu(w,'Native Home Point fare or destination differs from the plan.');return
        end
        if kind then
            if kind=='intro' then w.introAt=api.clock() end
            if w.driver then menuDriver.text(w.driver,kind,api.clock());log.event('MENU_TEXT',kind) end
        end
    end
    function M.outgoing(id,data,injected)
        if injected then return end
        probe.outgoing(id,data)
        local w=active and active.wait
        if not w then return end
        -- A fresh genuine NPC interaction invalidates any previous menu
        -- evidence, even if the next event is not a transport menu.
        if id==0x01A and not w.committed and not w.sameCompleted then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil
            w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
            -- Our own Enter also produces 0x01A; do not re-arm the opener.
            w.opening=nil;w.driver=nil
            return
        end
        if not w.menuVerified or not w.menu then return end
        local action,index,currency=registryLib.native_option(id,data,w.menu)
        if w.driver and action then
            menuDriver.action(w.driver,action,index==w.leg.target.location.index,api.clock())
            if w.driver.stage=='stopped' and action=='other' then tell('Unexpected menu option. Continue manually.') end
            log.event('MENU_ACTION',action..' '..tostring(index or ''))
        end
        if action=='cancel' then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil;w.sameSelected=nil
            w.sameRequested=nil;w.sameCompleted=nil;w.committed=nil;w.arrivedAt=nil
            tell('Native menu cancelled. Reopen the planned provider or stop navigation.')
            return
        end
        if action=='select' then
            w.selected=index==w.leg.target.location.index
            w.committed=nil
            if not w.selected then tell('Wrong destination selected. Back out and choose '..w.leg.target.location.name..'.') end
        elseif action=='confirm' then
            local expected=w.leg.tabs>0 and 'tabs' or 'gil'
            if w.leg.source.zone~=w.leg.target.zone then
                w.committed=w.selected and index==w.leg.target.location.index and currency==expected
                if not w.committed then tell('Native selection differs from the plan. Navigation will not resume.') end
            end
        end
        if not w.sameMenu then return end
        local same,point=registryLib.home_point_action(id,data,w.sameMenu)
        if same=='select' then
            w.sameSelected=point==w.leg.target.location.index
            w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
        elseif same=='request' then
            if w.driver then menuDriver.action(w.driver,'same_request',true,api.clock()) end
            w.sameRequested=w.sameSelected;w.sameCompleted=nil
        elseif same=='complete' then
            w.sameCompleted=w.sameRequested
        end
    end
    function M.reply(id,data)
        probe.reply(id,data)
        local w=active and active.wait
        if w and w.menuVerified and w.driver and id==0x05C and type(data)=='string' and #data>=36 then
            menuDriver.reply(w.driver,api.clock(),w.leg.kind=='sg' and registryLib.sg_reply_tabs(data) or nil)
            log.event('MENU_REPLY',w.driver.stage)
        end
    end
    function M.interrupt()
        -- Generic client menu transitions may occur during a legitimate
        -- event. Never send cancellation or release packets.
    end
    function M.busy() return active~=nil or job~=nil end
    -- Only called for the original menu-open packet. Live NPC and current
    -- zone identity are checked before any unlock state is updated.
    function M.incoming(data)
        local packet=registryLib.decode_packet(data)
        if not packet then M.interrupt();return end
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
            w.menuVerified=false;w.arrivedAt=nil;w.selected=nil;w.committed=nil;w.menu=nil;w.opening=nil
            w.sameMenu=nil;w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.driver=nil
        end
        if not observed then
            return
        end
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
                        w.menuVerified=true;w.menu=packet;w.gilBefore=observed.gil;w.observation=observed
                    end
                end
                if w.menuVerified then
                    if w.leg.kind=='hp' and w.leg.source.zone==w.leg.target.zone then w.sameMenu=packet end
                    local path,err
                    if active.menunav then path,err=menus.sequence(menuCatalog,registry,observed.states,w.leg.source.location,w.leg.target.location) end
                    if (path or active.nativepay) and api.native_key and api.native_menu_state then
                        w.driver=menuDriver.start(w.leg.kind,path,active.nativepay,api.clock())
                        if w.introAt and api.clock()-w.introAt<5 then menuDriver.text(w.driver,'intro',api.clock()) end
                        if path then tell('Navigating native regional menu: '..w.leg.target.location.name..'.')
                        else tell('Choose '..w.leg.target.location.name..' manually; automatic payment needs verified selection and fare.') end
                        if err then tell(err) end
                    else
                        tell('Unlock and funds verified. Choose '..w.leg.target.location.name..' in the game menu; check fee before accepting.')
                    end
                    local h=w.hint
                    if h then tell('Menu: '..h.entry..' > '..(h.region and (h.region..' > ') or '')..h.area..(h.point and (' > '..h.point) or '')..' > '..h.confirm..' ('..h.payment..').') end
                else
                    tell('Transportation fare estimate changed or exceeds budget. Do not accept; stop and preview again.')
                end
            else
                w.menuVerified=false
            end
        end
    end
    local function plan(query,walkingOnly,startImmediately)
        if not api.idle() or active or job then return tell('Stop the current journey first.') end
        local origin=where();if not origin then return tell('Wait for normal movement.') end
        if query=='' then return tell('Use //pn transport preview <mark or location ID>.') end
        local dest,why=goal(query);if not dest then return tell(why) end
        dest={zone=dest.zone,x=dest.x,y=dest.y,z=dest.z,name=dest.name,id=dest.id,zoneOnly=dest.zoneOnly}
        if dest.zoneOnly and dest.zone==origin.zone then return tell('Already in '..dest.name..'; choose a specific destination.') end
        preview=nil;lastJourney=nil
        job={origin=origin,dest=dest,deadline=api.clock()+180,walkingOnly=walkingOnly,startImmediately=startImmediately}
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
        active={legs=planner.legs(result,preview.graph,p),graph=preview.graph,plan=result,index=1,
            capGil=math.min(p.settings.gil,result.gil),capTabs=math.min(p.settings.tabs,result.tabs),spentGil=0,spentTabs=0,legStarted=api.clock(),
            auto=false,menunav=p.settings.menunav==1,nativepay=p.settings.nativepay==1,openmenu=p.settings.openmenu==1 or p.settings.menunav==1,identity=api.identity(),started=api.clock(),dest=result.destination or preview.dest}
        if not result.atlas then atlasSerial=atlasSerial+1;result.atlas=atlasLib.build(result,preview.graph,-atlasSerial) end
        active.atlas=result.atlas
        preview=nil
        log.begin(active)
        tell(('Beginning %s route | estimated %dg / %d tabs.'):format(mode,result.gil,result.tabs))
    end
    local function arrived(success)
        if not active or not active.walking then return end
        active.walking=nil
        if not success then cancel('Transportation journey stopped; preview again from your position.');return end
        local leg=active.legs[active.index]
        if not within(where(),leg.target,2,1.5) then cancel('Walking finished outside the planned endpoint.');return end
        active.index=active.index+1;active.legStarted=api.clock()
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
            if z~=w.leg.target.zone or not w.menuVerified or not w.committed then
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
        local w={leg=leg,deadline=now+180,menuVerified=false,hint=menus.instructions(source,target,leg.gil,leg.tabs)}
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
        if active.openmenu and api.native_state and api.native_target and api.native_enter and api.native_dismount then
            w.opening=opener.start(npc,now)
            if w.opening then tell('Opening the native provider menu if the game is ready.') end
        end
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
                if j.startImmediately then return begin('cheapest') or true end
                for _,mode in ipairs({'fastest','cheapest','balanced'}) do
                    local r=result.results[mode]
                    tell(r.error and (mode..': '..r.error) or ('%s: ~%ds | %dg / %d tabs'):format(mode,math.ceil(r.time),r.gil,r.tabs))
                end
                tell('Choose route in Navigation or //pn transport begin fastest|cheapest|balanced.')
            end
            return true
        end
        if not active then return false end
        local identity=api.identity()
        if identity and identity~=active.identity then cancel('Character changed; transportation stopped.');return true end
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
            if w.opening then
                local source=w.leg.source
                local ran,why=opener.tick(w.opening,now,{
                    state=function()
                        local s=api.native_state()
                        if not s or api.identity()~=active.identity or not within(where(),source,2,1.5) then return end
                        local n=api.find_npc(source.location,function(p,m) return registryLib.matches(p,m,source) end)
                        local me=where()
                        if n and within({zone=z,x=n.x,y=n.y,z=n.z},me,6,2) then s.npc=n end
                        return s
                    end,
                    target=api.native_target,enter=function() w.lastKey='enter';w.lastKeyAt=now;return api.native_enter() end,dismount=api.native_dismount
                })
                if not ran then w.opening=nil;tell((why or 'Automatic opening unavailable.')..' Use the native menu manually.') end
            end
            if w.driver and w.driver.stage~='stopped' and w.driver.stage~='done' then
                local function payment(d)
                    if not active.nativepay or not w.menuVerified or not w.selected or w.committed or w.sameRequested then return end
                    local leg=w.leg;local p=snapshot()
                    local liveGil=api.gil()
                    if liveGil==nil or liveGil<leg.gil or leg.tabs>p.tabs or active.spentGil+leg.gil>active.capGil or active.spentTabs+leg.tabs>active.capTabs then return end
                    if leg.kind=='hp' and not d.quote then return end
                    if leg.kind=='sg' then
                        -- The captured retail selection reply carries the
                        -- tabs fee in its first word. Free-event layout is
                        -- different and is deliberately manual until tested.
                        if w.observation.free or d.sgTabs~=(p.discount and 10 or 50) then return end
                    end
                    for _,fare in ipairs(planner.price(leg.source.location,leg.target.location,p.discount,w.observation.free) or {}) do
                        if fare.gil==leg.gil and fare.tabs==leg.tabs then return leg.tabs>0 and 'tabs' or 'gil' end
                    end
                end
                local function safe()
                    local s=api.native_menu_state()
                    if not s or not s.safe or api.identity()~=active.identity or api.zone()~=w.menu.zone or not w.menuVerified then return false end
                    if s.target and (s.target.id~=w.menu.id or s.target.index~=w.menu.index) then return false end
                    local npc=api.npc(w.menu.index)
                    return s.event and npc and npc.id==w.menu.id and npc.index==w.menu.index
                end
                local state=api.native_menu_state()
                if state and not state.safe then stop_menu(w,'Game focus or chat changed.')
                else
                    local ran,why=menuDriver.tick(w.driver,now,{safe=safe,payment=payment,key=function(key)
                        w.lastKey=key;w.lastKeyAt=now;log.event('MENU_KEY',w.driver.stage..' '..key)
                        return api.native_key(key)
                    end})
                    if not ran then tell((why or 'Menu navigation stopped.')..' Continue manually.') end
                end
            end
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
                    active.spentGil=active.spentGil+math.max(actual or 0,w.leg.gil);active.spentTabs=active.spentTabs+w.leg.tabs
                    active.wait=nil;active.index=active.index+1;active.legStarted=api.clock();api.clear_task()
                    log.event('WARP_ARRIVAL',('zone=%d reserved_gil=%d reserved_tabs=%d observed_gil=%s'):format(z,w.leg.gil,w.leg.tabs,tostring(actual)))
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
            log.finish('COMPLETE',active.spentGil,active.spentTabs,'Arrived')
            lastJourney={dest=active.dest,elapsed=now-active.started,success=true,gil=active.spentGil,tabs=active.spentTabs,atlas=active.atlas}
            tell(('Transportation journey complete | estimated spend %dg / %d tabs.'):format(active.spentGil,active.spentTabs));active=nil;return true
        end
        if leg.kind=='walk' then
            if within(where(),leg.target,.7,1) then active.index=active.index+1;active.legStarted=api.clock();return true end
            active.walking=true
            log.event('WALK',('leg=%d zone=%d'):format(active.index,leg.target.zone))
            if not api.walk(leg.target) then cancel('Unable to start walking leg.') end
        else
            log.event('WARP',('leg=%d kind=%s from=%s to=%s gil=%d tabs=%d'):format(active.index,leg.kind,leg.source.id,leg.target.id,leg.gil,leg.tabs))
            approach_provider(leg,now)
        end
        return true
    end
    function M.command(action,query,value)
        action=action or 'status';query=(query or ''):match('^%s*(.-)%s*$')
        if action=='probe' then return tell(probe.command(query)) end
        if action=='cancel' then return cancel('Transportation preview cancelled.') end
        local ok,why=init();if not ok then return tell(why) end
        if action=='preview' then return plan(query)
        elseif action=='preview-walk' then return plan(query,true)
        elseif action=='begin' then return begin(query:lower())
        elseif action=='filter' then filter=query;return
        elseif action=='search' then
            local list=M.search(query);local limit=math.min(#list,20)
            for i=1,limit do local p=list[i];api.say(p.id..' | '..(p.unlock or p.kind)..' | '..p.name) end
            return tell(('%d matches (showing %d). U=unlocked, L=locked, ?=unknown.'):format(#list,limit))
        elseif action=='goto' then
            if not api.idle() or active then return tell('Stop navigation first.') end
            return plan(query,true,true)
        elseif action=='auto' then
            return tell('Legacy auto setting ignored. Use //pn transport menunav on and //pn transport nativepay on for native input.')
        elseif action=='menu' then
            local kind=query:lower()
            if kind~='hp' and kind~='sg' then return tell('Use //pn transport menu hp|sg for unlocked locations.') end
            local list=menus.candidates(registry,profile.snapshot().unlocks,kind)
            local limit=math.min(#list,20)
            for i=1,limit do api.say(list[i].id..' | '..list[i].name) end
            return tell(('%d unlocked destinations (showing %d; use search for all). Not cursor order.'):format(#list,limit))
        elseif action=='mode' or action=='gil' or action=='tabs' or action=='value' or action=='tabvalue' or action=='openmenu' or action=='menunav' or action=='nativepay' then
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
        api.say('Native menu opening: '..(p.settings.openmenu==1 and 'ON' or 'OFF')..'. Menu navigation: '..(p.settings.menunav==1 and 'ON' or 'OFF')..'. Automatic payment: '..(p.settings.nativepay==1 and 'ON' or 'OFF')..'.')
        api.say('Open any Home Point and Survival Guide once to learn each network. //pn transport search, preview, goto, begin, mode, gil, tabs, value, tabvalue, openmenu, menunav, nativepay, menu, probe, cancel.')
    end
    local function search_all(query,category)
        local q=(query or ''):lower()
        local list={}
        local unlocked=profile.snapshot().unlocks
        local function add(row)
            if (category=='all' or category==nil or category==row.kind) and
                (row.name:lower():find(q,1,true) or row.id:lower()==q or tostring(row.zone)==q) then
                list[#list+1]=row
            end
        end
        for _,m in ipairs(api.marks and api.marks() or {}) do
            add({id='mark:'..m.name,name=m.name,kind='mark',zone=m.zone,query='mark:'..m.name})
        end
        for _,z in ipairs(api.zones and api.zones() or {}) do
            add({id='zone:'..z.id,name=z.name,kind='zone',zone=z.id,query='zone:'..z.id})
        end
        for _,p in ipairs(registry.list) do
            add({id=p.id,name=p.name,kind=p.kind,zone=p.zone,query=p.id,unlock=unlocked[p.id] or '?'})
        end
        if api.entities then
            local visible=npcSearch.search(api.entities(),q,api.zone())
            for _,n in ipairs(visible) do
                if category=='all' or category==nil or category=='npc' then list[#list+1]=n end
            end
        end
        table.sort(list,function(a,b)
            local ae,be=a.name:lower()==q,b.name:lower()==q
            if ae~=be then return ae end
            local rank={mark=1,zone=2,hp=3,sg=4,npc=5}
            if rank[a.kind]~=rank[b.kind] then return rank[a.kind]<rank[b.kind] end
            if a.name:lower()~=b.name:lower() then return a.name:lower()<b.name:lower() end
            return a.id<b.id
        end)
        return list
    end
    function M.search(query,category)
        if not init() then return {} end
        return search_all(query,category)
    end
    function M.select(mode)
        if preview and preview.results[mode] and not preview.results[mode].error then preview.choice=mode end
    end
    function M.atlas()
        if preview then
            local r=preview.results[preview.choice or preview.mode]
            if r and not r.error and not r.atlas then
                atlasSerial=atlasSerial+1;r.atlas=atlasLib.build(r,preview.graph,-atlasSerial)
            end
            return r and r.atlas
        elseif active and active.atlas then
            return atlasLib.update(active.atlas,active,api.zone(),where(true))
        elseif lastJourney and lastJourney.atlas then
            return atlasLib.update(lastJourney.atlas,nil,api.zone(),nil,lastJourney.success)
        end
    end
    function M.view(query)
        if not registry then
            local ok=init();if not ok then return {status='Transportation catalog unavailable.'} end
        end
        local p=profile.snapshot()
        if active then
            local remaining=0
            for i=active.index,#active.legs do
                local seconds=active.legs[i].seconds or 0
                if i==active.index then seconds=math.max(0,seconds-(api.clock()-active.legStarted)) end
                remaining=remaining+seconds
            end
            active.remaining=remaining
        end
        local list=registry.search(query or filter)
        p.settings.auto=0
        local v={settings=p.settings,list=list,unlocks=p.unlocks,preview=preview,active=active,planning=job~=nil,status=lastMessage,filter=filter,last=lastJourney}
        return v
    end
    return M
end
))
        if npcIndex then
            local entity=api.npc and api.npc(npcIndex)
            local resolved=npcSearch.resolve(entity and {entity} or {},query,api.zone())
            if not resolved or not entity or entity.id~=resolved.entityId or entity.index~=resolved.entityIndex then
                return nil,'NPC is no longer visible or targetable. Search again.'
            end
            return {id=resolved.id,kind='npc',name=resolved.name,zone=resolved.zone,
                x=resolved.x,y=resolved.y,z=resolved.z,entityId=resolved.entityId,entityIndex=resolved.entityIndex}
        end
        local mark
        if not query:match('^zone:%d+$') and not registry.byId[query] then
            mark=api.mark(query:gsub('^mark:',''))
            if mark then return mark end
            if query:match('^mark:') then return nil,'Saved mark not found.' end
        end
        local zoneID=tonumber(query:match('^zone:(%d+)$') or query)
        local match
        if api.zones then
            for _,z in ipairs(api.zones()) do
                if z.id==zoneID or z.name:lower()==query:lower() then
                    if match then return nil,'Several zones match; choose a search result.' end
                    match=z
                end
            end
        end
        if match then return {zone=match.id,name=match.name,zoneOnly=true} end
        local list=registry.search(query)
        if #list==1 then return list[1] end
        return nil,#list==0 and 'No matching zone, mark or transportation location.' or 'Several locations match; use the location ID.'
    end
    local function cancel(message,quiet)
        local walking=active and active.walking
        if active then
            log.finish('STOP',active.spentGil,active.spentTabs,message or 'Stopped')
            lastJourney={dest=active.dest,elapsed=api.clock()-active.started,success=false,gil=active.spentGil,tabs=active.spentTabs}
        end
        job=nil;preview=nil;active=nil
        if walking and api.stop_walk then api.stop_walk() else api.clear_task() end
        if message and not quiet then tell(message) end
    end
    function M.stop() cancel(nil,true) end
    function M.clearIdle()
        if not active and not job then preview=nil;lastJourney=nil end
    end
    function M.logout() M.stop();probe.stop();if profile then profile.reset_session() end end
    local function stop_menu(w,why)
        if w and w.driver and w.driver.stage~='done' and w.driver.stage~='stopped' then
            menuDriver.abort(w.driver,why);tell(why..' Continue in the game menu manually.')
        end
    end
    function M.manual_input(key)
        local w=active and active.wait
        if not w then return end
        if w.lastKey==key and api.clock()-(w.lastKeyAt or 0)<.3 then return end
        if w.opening then w.opening=nil end
        if w.driver and w.driver.stage=='manual' then return end
        stop_menu(w,'Native input interrupted automatic menu navigation.')
    end
    function M.text(original)
        local w=active and active.wait
        if not w or type(original)~='string' then return end
        local line=original:gsub('[%c]',' '):gsub('%s+',' '):lower()
        local kind
        if line:find('before you lies a survival guide',1,true) then kind='intro'
        elseif line:find('adventurers may travel to the location of any previous books visited',1,true) then kind='explanation'
        elseif menus.hp_quote(original,w.leg.target.location,w.leg.gil) then kind='quote'
        elseif w.driver and w.selected and w.leg.kind=='hp' and
            (line:find('gil to teleport to home point #',1,true) or line:find('there is no fee for teleporting to home point #',1,true)) then
            stop_menu(w,'Native Home Point fare or destination differs from the plan.');return
        end
        if kind then
            if kind=='intro' then w.introAt=api.clock() end
            if w.driver then menuDriver.text(w.driver,kind,api.clock());log.event('MENU_TEXT',kind) end
        end
    end
    function M.outgoing(id,data,injected)
        if injected then return end
        probe.outgoing(id,data)
        local w=active and active.wait
        if not w then return end
        -- A fresh genuine NPC interaction invalidates any previous menu
        -- evidence, even if the next event is not a transport menu.
        if id==0x01A and not w.committed and not w.sameCompleted then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil
            w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
            -- Our own Enter also produces 0x01A; do not re-arm the opener.
            w.opening=nil;w.driver=nil
            return
        end
        if not w.menuVerified or not w.menu then return end
        local action,index,currency=registryLib.native_option(id,data,w.menu)
        if w.driver and action then
            menuDriver.action(w.driver,action,index==w.leg.target.location.index,api.clock())
            if w.driver.stage=='stopped' and action=='other' then tell('Unexpected menu option. Continue manually.') end
            log.event('MENU_ACTION',action..' '..tostring(index or ''))
        end
        if action=='cancel' then
            w.menuVerified=false;w.menu=nil;w.selected=nil;w.sameMenu=nil;w.sameSelected=nil
            w.sameRequested=nil;w.sameCompleted=nil;w.committed=nil;w.arrivedAt=nil
            tell('Native menu cancelled. Reopen the planned provider or stop navigation.')
            return
        end
        if action=='select' then
            w.selected=index==w.leg.target.location.index
            w.committed=nil
            if not w.selected then tell('Wrong destination selected. Back out and choose '..w.leg.target.location.name..'.') end
        elseif action=='confirm' then
            local expected=w.leg.tabs>0 and 'tabs' or 'gil'
            if w.leg.source.zone~=w.leg.target.zone then
                w.committed=w.selected and index==w.leg.target.location.index and currency==expected
                if not w.committed then tell('Native selection differs from the plan. Navigation will not resume.') end
            end
        end
        if not w.sameMenu then return end
        local same,point=registryLib.home_point_action(id,data,w.sameMenu)
        if same=='select' then
            w.sameSelected=point==w.leg.target.location.index
            w.sameRequested=nil;w.sameCompleted=nil;w.arrivedAt=nil
        elseif same=='request' then
            if w.driver then menuDriver.action(w.driver,'same_request',true,api.clock()) end
            w.sameRequested=w.sameSelected;w.sameCompleted=nil
        elseif same=='complete' then
            w.sameCompleted=w.sameRequested
        end
    end
    function M.reply(id,data)
        probe.reply(id,data)
        local w=active and active.wait
        if w and w.menuVerified and w.driver and id==0x05C and type(data)=='string' and #data>=36 then
            menuDriver.reply(w.driver,api.clock(),w.leg.kind=='sg' and registryLib.sg_reply_tabs(data) or nil)
            log.event('MENU_REPLY',w.driver.stage)
        end
    end
    function M.interrupt()
        -- Generic client menu transitions may occur during a legitimate
        -- event. Never send cancellation or release packets.
    end
    function M.busy() return active~=nil or job~=nil end
    -- Only called for the original menu-open packet. Live NPC and current
    -- zone identity are checked before any unlock state is updated.
    function M.incoming(data)
        local packet=registryLib.decode_packet(data)
        if not packet then M.interrupt();return end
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
            w.menuVerified=false;w.arrivedAt=nil;w.selected=nil;w.committed=nil;w.menu=nil;w.opening=nil
            w.sameMenu=nil;w.sameSelected=nil;w.sameRequested=nil;w.sameCompleted=nil;w.driver=nil
        end
        if not observed then
            return
        end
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
                        w.menuVerified=true;w.menu=packet;w.gilBefore=observed.gil;w.observation=observed
                    end
                end
                if w.menuVerified then
                    if w.leg.kind=='hp' and w.leg.source.zone==w.leg.target.zone then w.sameMenu=packet end
                    local path,err
                    if active.menunav then path,err=menus.sequence(menuCatalog,registry,observed.states,w.leg.source.location,w.leg.target.location) end
                    if (path or active.nativepay) and api.native_key and api.native_menu_state then
                        w.driver=menuDriver.start(w.leg.kind,path,active.nativepay,api.clock())
                        if w.introAt and api.clock()-w.introAt<5 then menuDriver.text(w.driver,'intro',api.clock()) end
                        if path then tell('Navigating native regional menu: '..w.leg.target.location.name..'.')
                        else tell('Choose '..w.leg.target.location.name..' manually; automatic payment needs verified selection and fare.') end
                        if err then tell(err) end
                    else
                        tell('Unlock and funds verified. Choose '..w.leg.target.location.name..' in the game menu; check fee before accepting.')
                    end
                    local h=w.hint
                    if h then tell('Menu: '..h.entry..' > '..(h.region and (h.region..' > ') or '')..h.area..(h.point and (' > '..h.point) or '')..' > '..h.confirm..' ('..h.payment..').') end
                else
                    tell('Transportation fare estimate changed or exceeds budget. Do not accept; stop and preview again.')
                end
            else
                w.menuVerified=false
            end
        end
    end
    local function plan(query,walkingOnly,startImmediately)
        if not api.idle() or active or job then return tell('Stop the current journey first.') end
        local origin=where();if not origin then return tell('Wait for normal movement.') end
        if query=='' then return tell('Use //pn transport preview <mark or location ID>.') end
        local dest,why=goal(query);if not dest then return tell(why) end
        dest={zone=dest.zone,x=dest.x,y=dest.y,z=dest.z,name=dest.name,id=dest.id,zoneOnly=dest.zoneOnly}
        if dest.zoneOnly and dest.zone==origin.zone then return tell('Already in '..dest.name..'; choose a specific destination.') end
        preview=nil;lastJourney=nil
        job={origin=origin,dest=dest,deadline=api.clock()+180,walkingOnly=walkingOnly,startImmediately=startImmediately}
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
        active={legs=planner.legs(result,preview.graph,p),graph=preview.graph,plan=result,index=1,
            capGil=math.min(p.settings.gil,result.gil),capTabs=math.min(p.settings.tabs,result.tabs),spentGil=0,spentTabs=0,legStarted=api.clock(),
            auto=false,menunav=p.settings.menunav==1,nativepay=p.settings.nativepay==1,openmenu=p.settings.openmenu==1 or p.settings.menunav==1,identity=api.identity(),started=api.clock(),dest=result.destination or preview.dest}
        if not result.atlas then atlasSerial=atlasSerial+1;result.atlas=atlasLib.build(result,preview.graph,-atlasSerial) end
        active.atlas=result.atlas
        preview=nil
        log.begin(active)
        tell(('Beginning %s route | estimated %dg / %d tabs.'):format(mode,result.gil,result.tabs))
    end
    local function arrived(success)
        if not active or not active.walking then return end
        active.walking=nil
        if not success then cancel('Transportation journey stopped; preview again from your position.');return end
        local leg=active.legs[active.index]
        if not within(where(),leg.target,2,1.5) then cancel('Walking finished outside the planned endpoint.');return end
        active.index=active.index+1;active.legStarted=api.clock()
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
            if z~=w.leg.target.zone or not w.menuVerified or not w.committed then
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
        local w={leg=leg,deadline=now+180,menuVerified=false,hint=menus.instructions(source,target,leg.gil,leg.tabs)}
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
        if active.openmenu and api.native_state and api.native_target and api.native_enter and api.native_dismount then
            w.opening=opener.start(npc,now)
            if w.opening then tell('Opening the native provider menu if the game is ready.') end
        end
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
                if j.startImmediately then return begin('cheapest') or true end
                for _,mode in ipairs({'fastest','cheapest','balanced'}) do
                    local r=result.results[mode]
                    tell(r.error and (mode..': '..r.error) or ('%s: ~%ds | %dg / %d tabs'):format(mode,math.ceil(r.time),r.gil,r.tabs))
                end
                tell('Choose route in Navigation or //pn transport begin fastest|cheapest|balanced.')
            end
            return true
        end
        if not active then return false end
        local identity=api.identity()
        if identity and identity~=active.identity then cancel('Character changed; transportation stopped.');return true end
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
            if w.opening then
                local source=w.leg.source
                local ran,why=opener.tick(w.opening,now,{
                    state=function()
                        local s=api.native_state()
                        if not s or api.identity()~=active.identity or not within(where(),source,2,1.5) then return end
                        local n=api.find_npc(source.location,function(p,m) return registryLib.matches(p,m,source) end)
                        local me=where()
                        if n and within({zone=z,x=n.x,y=n.y,z=n.z},me,6,2) then s.npc=n end
                        return s
                    end,
                    target=api.native_target,enter=function() w.lastKey='enter';w.lastKeyAt=now;return api.native_enter() end,dismount=api.native_dismount
                })
                if not ran then w.opening=nil;tell((why or 'Automatic opening unavailable.')..' Use the native menu manually.') end
            end
            if w.driver and w.driver.stage~='stopped' and w.driver.stage~='done' then
                local function payment(d)
                    if not active.nativepay or not w.menuVerified or not w.selected or w.committed or w.sameRequested then return end
                    local leg=w.leg;local p=snapshot()
                    local liveGil=api.gil()
                    if liveGil==nil or liveGil<leg.gil or leg.tabs>p.tabs or active.spentGil+leg.gil>active.capGil or active.spentTabs+leg.tabs>active.capTabs then return end
                    if leg.kind=='hp' and not d.quote then return end
                    if leg.kind=='sg' then
                        -- The captured retail selection reply carries the
                        -- tabs fee in its first word. Free-event layout is
                        -- different and is deliberately manual until tested.
                        if w.observation.free or d.sgTabs~=(p.discount and 10 or 50) then return end
                    end
                    for _,fare in ipairs(planner.price(leg.source.location,leg.target.location,p.discount,w.observation.free) or {}) do
                        if fare.gil==leg.gil and fare.tabs==leg.tabs then return leg.tabs>0 and 'tabs' or 'gil' end
                    end
                end
                local function safe()
                    local s=api.native_menu_state()
                    if not s or not s.safe or api.identity()~=active.identity or api.zone()~=w.menu.zone or not w.menuVerified then return false end
                    if s.target and (s.target.id~=w.menu.id or s.target.index~=w.menu.index) then return false end
                    local npc=api.npc(w.menu.index)
                    return s.event and npc and npc.id==w.menu.id and npc.index==w.menu.index
                end
                local state=api.native_menu_state()
                if state and not state.safe then stop_menu(w,'Game focus or chat changed.')
                else
                    local ran,why=menuDriver.tick(w.driver,now,{safe=safe,payment=payment,key=function(key)
                        w.lastKey=key;w.lastKeyAt=now;log.event('MENU_KEY',w.driver.stage..' '..key)
                        return api.native_key(key)
                    end})
                    if not ran then tell((why or 'Menu navigation stopped.')..' Continue manually.') end
                end
            end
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
                    active.spentGil=active.spentGil+math.max(actual or 0,w.leg.gil);active.spentTabs=active.spentTabs+w.leg.tabs
                    active.wait=nil;active.index=active.index+1;active.legStarted=api.clock();api.clear_task()
                    log.event('WARP_ARRIVAL',('zone=%d reserved_gil=%d reserved_tabs=%d observed_gil=%s'):format(z,w.leg.gil,w.leg.tabs,tostring(actual)))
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
            log.finish('COMPLETE',active.spentGil,active.spentTabs,'Arrived')
            lastJourney={dest=active.dest,elapsed=now-active.started,success=true,gil=active.spentGil,tabs=active.spentTabs,atlas=active.atlas}
            tell(('Transportation journey complete | estimated spend %dg / %d tabs.'):format(active.spentGil,active.spentTabs));active=nil;return true
        end
        if leg.kind=='walk' then
            if within(where(),leg.target,.7,1) then active.index=active.index+1;active.legStarted=api.clock();return true end
            active.walking=true
            log.event('WALK',('leg=%d zone=%d'):format(active.index,leg.target.zone))
            if not api.walk(leg.target) then cancel('Unable to start walking leg.') end
        else
            log.event('WARP',('leg=%d kind=%s from=%s to=%s gil=%d tabs=%d'):format(active.index,leg.kind,leg.source.id,leg.target.id,leg.gil,leg.tabs))
            approach_provider(leg,now)
        end
        return true
    end
    function M.command(action,query,value)
        action=action or 'status';query=(query or ''):match('^%s*(.-)%s*$')
        if action=='probe' then return tell(probe.command(query)) end
        if action=='cancel' then return cancel('Transportation preview cancelled.') end
        local ok,why=init();if not ok then return tell(why) end
        if action=='preview' then return plan(query)
        elseif action=='preview-walk' then return plan(query,true)
        elseif action=='begin' then return begin(query:lower())
        elseif action=='filter' then filter=query;return
        elseif action=='search' then
            local list=M.search(query);local limit=math.min(#list,20)
            for i=1,limit do local p=list[i];api.say(p.id..' | '..(p.unlock or p.kind)..' | '..p.name) end
            return tell(('%d matches (showing %d). U=unlocked, L=locked, ?=unknown.'):format(#list,limit))
        elseif action=='goto' then
            if not api.idle() or active then return tell('Stop navigation first.') end
            return plan(query,true,true)
        elseif action=='auto' then
            return tell('Legacy auto setting ignored. Use //pn transport menunav on and //pn transport nativepay on for native input.')
        elseif action=='menu' then
            local kind=query:lower()
            if kind~='hp' and kind~='sg' then return tell('Use //pn transport menu hp|sg for unlocked locations.') end
            local list=menus.candidates(registry,profile.snapshot().unlocks,kind)
            local limit=math.min(#list,20)
            for i=1,limit do api.say(list[i].id..' | '..list[i].name) end
            return tell(('%d unlocked destinations (showing %d; use search for all). Not cursor order.'):format(#list,limit))
        elseif action=='mode' or action=='gil' or action=='tabs' or action=='value' or action=='tabvalue' or action=='openmenu' or action=='menunav' or action=='nativepay' then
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
        api.say('Native menu opening: '..(p.settings.openmenu==1 and 'ON' or 'OFF')..'. Menu navigation: '..(p.settings.menunav==1 and 'ON' or 'OFF')..'. Automatic payment: '..(p.settings.nativepay==1 and 'ON' or 'OFF')..'.')
        api.say('Open any Home Point and Survival Guide once to learn each network. //pn transport search, preview, goto, begin, mode, gil, tabs, value, tabvalue, openmenu, menunav, nativepay, menu, probe, cancel.')
    end
    local function search_all(query,category)
        local q=(query or ''):lower()
        local list={}
        local unlocked=profile.snapshot().unlocks
        local function add(row)
            if (category=='all' or category==nil or category==row.kind) and
                (row.name:lower():find(q,1,true) or row.id:lower()==q or tostring(row.zone)==q) then
                list[#list+1]=row
            end
        end
        for _,m in ipairs(api.marks and api.marks() or {}) do
            add({id='mark:'..m.name,name=m.name,kind='mark',zone=m.zone,query='mark:'..m.name})
        end
        for _,z in ipairs(api.zones and api.zones() or {}) do
            add({id='zone:'..z.id,name=z.name,kind='zone',zone=z.id,query='zone:'..z.id})
        end
        for _,p in ipairs(registry.list) do
            add({id=p.id,name=p.name,kind=p.kind,zone=p.zone,query=p.id,unlock=unlocked[p.id] or '?'})
        end
        table.sort(list,function(a,b)
            local ae,be=a.name:lower()==q,b.name:lower()==q
            if ae~=be then return ae end
            local rank={mark=1,zone=2,hp=3,sg=4}
            if rank[a.kind]~=rank[b.kind] then return rank[a.kind]<rank[b.kind] end
            if a.name:lower()~=b.name:lower() then return a.name:lower()<b.name:lower() end
            return a.id<b.id
        end)
        return list
    end
    function M.search(query,category)
        if not init() then return {} end
        return search_all(query,category)
    end
    function M.select(mode)
        if preview and preview.results[mode] and not preview.results[mode].error then preview.choice=mode end
    end
    function M.atlas()
        if preview then
            local r=preview.results[preview.choice or preview.mode]
            if r and not r.error and not r.atlas then
                atlasSerial=atlasSerial+1;r.atlas=atlasLib.build(r,preview.graph,-atlasSerial)
            end
            return r and r.atlas
        elseif active and active.atlas then
            return atlasLib.update(active.atlas,active,api.zone(),where(true))
        elseif lastJourney and lastJourney.atlas then
            return atlasLib.update(lastJourney.atlas,nil,api.zone(),nil,lastJourney.success)
        end
    end
    function M.view(query)
        if not registry then
            local ok=init();if not ok then return {status='Transportation catalog unavailable.'} end
        end
        local p=profile.snapshot()
        if active then
            local remaining=0
            for i=active.index,#active.legs do
                local seconds=active.legs[i].seconds or 0
                if i==active.index then seconds=math.max(0,seconds-(api.clock()-active.legStarted)) end
                remaining=remaining+seconds
            end
            active.remaining=remaining
        end
        local list=registry.search(query or filter)
        p.settings.auto=0
        local v={settings=p.settings,list=list,unlocks=p.unlocks,preview=preview,active=active,planning=job~=nil,status=lastMessage,filter=filter,last=lastJourney}
        return v
    end
    return M
end
