-- In-memory journey analytics, independent of diagnostic logging. No mesh
-- searches, file reads, or movement commands occur in this model.
return function(clock)
    local M={}
    local trip,serial,revision=nil,0,0
    local review
    local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])') or 'modules/'
    local sameOrigin=assert(loadfile(dir..'gate_routes.lua'))().same_origin
    local function changed() revision=revision+1 end
    local DEFAULT_SPEED=4.5
    local mountPolicy
    function M.mount_policy(fn) mountPolicy=fn end
    local DEFAULT_TRANSITION=15 -- loading/settling estimate, refined in-session
    local function point(p)
        if p and type(p.x)=='number' and type(p.y)=='number' then
            return {x=p.x,y=p.y,z=p.z}
        end
    end
    local function distance(a,b)
        if not a or not b then return nil end
        return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
    end
    local function roughLeg(zone,origin,goal,edge)
        local d=distance(point(origin),point(goal))
        local crossing=edge and distance(point(edge.a),point(edge.b)) or 0
        if edge and d and crossing then d=d+crossing end
        return {zone=zone,origin=point(origin),goal=point(goal),crossing=crossing,
            nextZone=edge and edge.to or nil,edge=edge,distance=d,source='direct',travelled=0,stationary=0}
    end
    function M.begin(z,m,dest,preview)
        review=nil
        local now=clock()
        local target=dest or {}
        serial=serial+1;changed()
        trip={id=serial,active=true,preview=not not preview,started=now,origin=point(m),
            destination={name=target.name,zone=target.zone or z,point=point(target)},
            legs={roughLeg(z,m,(not target.zone or target.zone==z) and target or nil)},index=1,travelled=0,stationary=0,
            movementSeconds=0,movementDistance=0,rideSeconds=0,rideDistance=0,footSeconds=0,footDistance=0,detours=0,catchups=0,recoveries=0,
            transition=DEFAULT_TRANSITION,transitions=0,legStarted=now}
    end
    function M.itinerary(edges)
        if not trip or not trip.active then return end
        local legs={}
        local origin=trip.origin
        for i,e in ipairs(edges) do
            legs[i]=roughLeg(e.from,origin,e.a,e)
            if e.cached then
                legs[i].source=e.cached.live and 'preview' or 'offline'
                legs[i].deferred=e.cached.deferred
                legs[i].distance=e.cached.distance+(legs[i].crossing or 0)
                legs[i].map=e.cached.map
            end
            origin=e.arrival
        end
        if #edges>0 then
            local z=edges[#edges].to
            local target=trip.destination.point
            local last=roughLeg(z,origin,target)
            if not target then last.distance=0;last.source='arrival'
            elseif edges.finalCached then
                last.distance=edges.finalCached.distance
                last.source=edges.finalCached.deferred and 'offline' or 'preview';last.deferred=edges.finalCached.deferred;last.map=edges.finalCached.map
            end
            legs[#legs+1]=last
        end
        if #legs>0 then trip.legs=legs;trip.edges=edges;trip.index=1;changed() end
    end
    -- Route is the reverse stack used by the follower. Prefix lengths
    -- are immutable for the plan; popping points is O(1) to account for.
    function M.plan(z,route,total,origin,edge,map)
        if not trip or not trip.active or not route or #route==0 then return end
        local leg=trip.legs[trip.index]
        if not leg or leg.zone~=z then return end
        if edge then
            leg.crossing=distance(point(edge.a),point(edge.b)) or 0
            local nextLeg=trip.legs[trip.index+1]
            local new=point(edge.arrival)
            if nextLeg and new and not sameOrigin(nextLeg.origin,new) then
                -- The same future itinerary is used by the follower.
                -- Discard the old plan if a gate changes the predicted arrival.
                if nextLeg.edge then nextLeg.edge.cached=nil
                elseif trip.edges then trip.edges.finalCached=nil end
                local replacement=roughLeg(nextLeg.zone,new,nextLeg.goal,nextLeg.edge)
                if nextLeg.source=='arrival' then replacement.source='arrival';replacement.distance=0 end
                trip.legs[trip.index+1]=replacement
            end
        end
        local lengths={[1]=0}
        for i=2,#route do lengths[i]=lengths[i-1]+distance(route[i-1],route[i]) end
        leg.source='mesh';leg.deferred=nil
        leg.planned=total+(leg.crossing or 0)
        leg.distance=leg.travelled+leg.planned
        leg.crossings=#route-1
        leg.lengths=lengths
        leg.route=route
        leg.goal=point(route[1])
        leg.last=point(origin)
        leg.map=map;changed()
        leg.plannedAt=clock()
        if trip.transitionStart then
            -- Measure from beginning the zone crossing through the next
            -- local plan, excluding sampled walking during the crossing.
            local elapsed=math.max(0,clock()-trip.transitionStart-(trip.transitionWalking or 0))
            if elapsed<=90 then
                trip.transitions=trip.transitions+1
                trip.transition=(trip.transition*(trip.transitions-1)+math.max(3,elapsed))/trip.transitions
            end
            trip.transitionStart=nil;trip.transitionWalking=nil;trip.enteredAt=nil
        end
        trip.previous=nil
    end
    function M.count(which)
        if trip and trip.active and trip[which]~=nil then trip[which]=trip[which]+1 end
    end
    function M.cross(now)
        if trip and trip.active then trip.transitionStart=now or clock();trip.transitionWalking=0 end
    end
    function M.enter(z,now)
        if not trip or not trip.active then return end
        local leg=trip.legs[trip.index]
        local nextLeg=trip.legs[trip.index+1]
        if not leg or not nextLeg or nextLeg.zone~=z then return end
        now=now or clock()
        leg.elapsed=math.max(0,now-trip.legStarted)
        leg.completed=true
        -- Keep only the compact tile and analytics; no full geometry/routes.
        leg.route=nil;leg.lengths=nil;leg.edge=nil;changed()
        trip.index=trip.index+1;trip.legStarted=now;trip.enteredAt=now
        trip.previous=nil
    end
    function M.sample(now,j,m,mounted)
        if not trip or not trip.active or trip.preview then return end
        if not m then trip.previous=nil;return end
        local leg=trip.legs[trip.index]
        if not leg or j.zone~=leg.zone then return end
        local p=trip.previous
        if mounted~=nil then leg.mounted=mounted end
        if p then
            local dt=now-p.time
            if dt>0 and dt<=1 then
                local dx,dy=m.x-p.x,m.y-p.y
                local d=math.sqrt(dx*dx+dy*dy)
                -- Reject teleport/discontinuous samples. Never count a
                -- coordinate change across zones as walking distance.
                if d<=20*dt+1 then
                    trip.travelled=trip.travelled+d;leg.travelled=leg.travelled+d
                    if d/dt<.1 then
                        trip.stationary=trip.stationary+dt;leg.stationary=leg.stationary+dt
                    else
                        trip.movementSeconds=trip.movementSeconds+dt
                        trip.movementDistance=trip.movementDistance+d
                        if p.mounted==mounted then
                            if mounted then trip.rideSeconds=trip.rideSeconds+dt;trip.rideDistance=trip.rideDistance+d
                            else trip.footSeconds=trip.footSeconds+dt;trip.footDistance=trip.footDistance+d end
                        end
                        if j.phase=='cross' and trip.transitionStart then
                            trip.transitionWalking=trip.transitionWalking+dt
                        end
                    end
                end
            end
        end
        if not p then p={};trip.previous=p end
        p.x,p.y,p.time,p.mounted=m.x,m.y,now,mounted
        leg.last=leg.last or {}
        leg.last.x,leg.last.y,leg.last.z=m.x,m.y,m.z
    end
    local function remaining(leg,j,m)
        if leg.completed then return 0 end
        if leg.source=='arrival' then return 0 end
        local pos=point(m) or leg.last
        if j and j.phase=='cross' and j.trip and j.trip[1] then
            return distance(pos,point(j.trip[1].b)) or leg.crossing
        end
        local route=j and j.route or leg.route
        if leg.lengths and route and #route>0 and leg.lengths[#route] then
            return (distance(pos,route[#route]) or 0)+leg.lengths[#route]+(leg.crossing or 0)
        end
        if leg.source=='mesh' and leg.planned then return leg.planned end
        return leg.distance
    end
    function M.finish(reason)
        if not trip or not trip.active then return end
        local now=clock()
        trip.active=false;trip.ended=now;trip.reason=reason
        trip.success=type(reason)=='string' and
            (reason:find('PNAV arrived',1,true) or reason:find('Entered destination zone',1,true) or
             reason:find('PNAV reached edge',1,true) or reason:find('Reached ',1,true))~=nil
        local leg=trip.legs[trip.index]
        if leg and trip.success then leg.completed=true;leg.elapsed=now-trip.legStarted end
        trip.previewReady=trip.preview and type(reason)=='string' and reason:find('preview only',1,true)~=nil
        trip.previous=nil;changed()
    end
    function M.identity(mode)
        local state=review or trip
        if not state then return end
        -- An atlas changes as other legs are planned or completed, but a
        -- current-zone texture depends only on its own tile and status.
        local signature
        if mode and (mode=='local' or mode=='game-local' or mode:match('^local@') or mode:match('^game%-local@') or mode:match('^ffxidb:')) then
            local leg=state.legs[state.index]
            if leg then
                signature=table.concat({state.index,leg.zone,tostring(leg.map),leg.source or '',tostring(leg.completed),tostring(leg.previewFailed)},':')
            end
        end
        return state.id,revision,signature
    end
    function M.resume()
        if not trip or not trip.previewReady or review then return false end
        trip.previewReady=false;trip.preview=false;trip.active=true;trip.ended=nil
        trip.started=clock();trip.legStarted=trip.started;trip.reason=nil;trip.historyId=nil;changed()
        return true
    end
    function M.cancel_preview()
        if trip and trip.previewReady then trip.previewReady=false;trip.reason='Preview cancelled';changed() end
    end
    function M.archive(id) if trip then trip.historyId=id end end
    function M.review(snapshot)
        if not snapshot then review=nil;changed();return end
        serial=serial+1;changed()
        snapshot.id=serial;snapshot.mapRevision=revision;snapshot.active=false
        snapshot.preview=true;snapshot.previewReady=false;snapshot.player=nil;snapshot.historyReview=true
        review=snapshot
    end
    -- The display worker may calculate a future leg independently. The
    -- token is the exact leg object, so stale/cancelled work cannot publish.
    function M.preview_request()
        if review or not trip or not (trip.active or trip.previewReady) then return end
        for i=trip.index+1,#trip.legs do
            local leg=trip.legs[i]
            if leg.source=='direct' and not leg.previewFailed and leg.origin and leg.goal and
               type(leg.origin.z)=='number' and type(leg.goal.z)=='number' then
                return {id=trip.id,index=i,token=leg,zone=leg.zone,origin=point(leg.origin),goal=point(leg.goal),edge=leg.edge}
            end
        end
    end
    function M.preview_valid(req)
        return not review and trip and trip.id==req.id and (trip.active or trip.previewReady) and
            req.index>trip.index and trip.legs[req.index]==req.token and req.token.source=='direct' and not req.token.previewFailed
    end
    function M.preview_publish(req,result)
        if not M.preview_valid(req) then return false end
        local leg=req.token
        if result and result.distance and (result.map or result.route) then
            leg.map=result.map;leg.distance=result.distance+(leg.crossing or 0);leg.source='preview'
            -- The itinerary is shared with PlayerNav's navigation task.
            -- Retain the certified, immutable route and payload fingerprint,
            -- not only its map. The live follower rebuilds portals on entry.
            if result.route and result.hash and result.origin then
                if leg.edge then leg.edge.cached=result
                elseif trip.edges then trip.edges.finalCached=result end
            end
        else leg.previewFailed=true end
        changed();return true
    end
    function M.snapshot(j,m)
        if review then review.mapRevision=revision;return review end
        if not trip then return end
        local now=trip.ended or clock()
        if not trip.active then j=nil;m=nil end
        local currentLeg=trip.legs[trip.index]
        if not j or not currentLeg or j.zone~=currentLeg.zone then j=nil;m=nil end
        local speed=trip.movementSeconds>=3 and trip.movementDistance/trip.movementSeconds or DEFAULT_SPEED
        speed=math.max(.5,math.min(20,speed))
        local state={id=trip.id,mapRevision=revision,active=trip.active,preview=trip.preview,success=trip.success,reason=trip.reason,
            previewReady=trip.previewReady,historyId=trip.historyId,destination=trip.destination,elapsed=math.max(0,now-trip.started),travelled=trip.travelled,
            stationary=trip.stationary,speed=speed,measured=trip.movementSeconds>=3,
            detours=trip.detours,catchups=trip.catchups,recoveries=trip.recoveries,
            index=trip.index,legs={},remaining=0,eta=0,rough=false,unknown=false,complete=0}
        for i,leg in ipairs(trip.legs) do
            local d=i==trip.index and remaining(leg,j,m) or (leg.completed and 0 or leg.distance)
            local rough=(leg.source=='direct' or leg.source=='preview' or leg.source=='offline') and not leg.completed
            local legSpeed=speed
            if mountPolicy then
                local riding=leg.mounted
                if riding==nil then riding=mountPolicy(leg.zone) end
                if riding then legSpeed=trip.rideSeconds>=3 and trip.rideDistance/trip.rideSeconds or DEFAULT_SPEED*1.8
                else legSpeed=trip.footSeconds>=3 and trip.footDistance/trip.footSeconds or DEFAULT_SPEED end
                legSpeed=math.max(.5,math.min(20,legSpeed))
            end
            local eta=d and d/legSpeed+(not leg.completed and leg.nextZone and trip.transition or 0) or nil
            if eta and trip.active and i==trip.index and trip.enteredAt and leg.source~='mesh' then
                eta=eta+math.max(0,trip.transition-(now-(trip.transitionStart or trip.enteredAt))+(trip.transitionWalking or 0))
            end
            if leg.completed then state.complete=state.complete+1 end
            if not d then state.unknown=true end
            if rough then state.rough=true end
            if d then state.remaining=state.remaining+d end
            if eta then state.eta=state.eta+eta end
            state.legs[i]={zone=leg.zone,completed=leg.completed,source=leg.source,distance=leg.distance,
                remaining=d,eta=eta,elapsed=leg.elapsed,travelled=leg.travelled,nextZone=leg.nextZone,deferred=leg.deferred,
                map=leg.map,origin=leg.origin,goal=leg.goal,previewFailed=leg.previewFailed or
                    (leg.source=='direct' and (not leg.origin or not leg.goal or type(leg.origin.z)~='number' or type(leg.goal.z)~='number'))}
        end
        if state.unknown then state.eta=nil;state.remaining=nil end
        if state.eta then state.totalEta=state.eta+(trip.preview and 0 or state.elapsed) end
        if state.remaining then
            local total=state.remaining+state.travelled
            state.progress=total>0 and state.travelled/total or (trip.success and 1 or 0)
        end
        local leg=trip.legs[trip.index]
        if leg then
            state.map=leg.map;state.player=point(m) or leg.last;state.crossings=(leg.completed and 0) or (j and j.route and #j.route-1) or (leg.route and #leg.route-1) or leg.crossings
            state.legElapsed=math.max(0,now-trip.legStarted)
        end
        return state
    end
    return M
end
