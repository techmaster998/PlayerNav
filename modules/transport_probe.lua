-- Explicit local diagnostic capture of transport menu exchanges only.
-- Does not block, alter, or send packets. No tells, chat, or player names.
return function(api)
    local path,last,count
    local savedPath
    local M={}
    local function u(s,o,n)
        if type(s)~='string' or #s<o+n-1 then return end
        local v=0;for i=n-1,0,-1 do v=v*256+s:byte(o+i) end;return v
    end
    local function hex(s)
        return (s:gsub('.',function(c)return ('%02x'):format(c:byte())end))
    end
    local function line(kind,...)
        if not path or count>=500 then return end
        local f=io.open(path,'a');if not f then return end
        local a={('%.3f'):format(api.clock()),kind}
        for _,v in ipairs({...}) do a[#a+1]=tostring(v):gsub('[%c]',' ') end
        f:write(table.concat(a,'\t')..'\n');f:close();count=count+1
    end
    function M.command(value)
        if value=='on' then
            if path then return 'Transportation probe already recording: '..path end
            local root=api.root..'diagnostics/'
            if not api.ensure(root) then return 'Cannot create diagnostics folder.' end
            local base=root..'transport-probe-'..os.date('%Y%m%d-%H%M%S')
            local target
            for i=0,99 do
                local candidate=base..(i==0 and '' or ('-'..i))..'.tsv'
                local old=io.open(candidate,'r')
                if old then old:close() else target=candidate;break end
            end
            if not target then return 'Cannot reserve transportation probe filename.' end
            local f=io.open(target,'w');if not f then return 'Cannot open transportation probe.' end
            f:write('PNTPROBE1\n');f:close();path=target;savedPath=target;last=nil;count=0
            line('START',api.zone() or '?')
            return 'Transportation probe recording: '..path
        elseif value=='off' then
            line('STOP',api.zone() or '?')
            local old=path;path=nil;last=nil
            if old then savedPath=old end
            return old and ('Transportation probe saved: '..old) or 'Transportation probe is off.'
        elseif value=='show' then
            local source=path or savedPath
            if not source then return 'No transportation probe log found. Run //pn transport probe on, reproduce once, then off.' end
            local f=io.open(source,'r')
            if not f then return 'Cannot read transportation probe log: '..source end
            local rows={}
            for row in f:lines() do
                if row~='' then rows[#rows+1]=row end
            end
            f:close()
            if #rows==0 then return 'Transportation probe log is empty: '..source end
            -- Keep chat output bounded and copyable. Preserve the header and
            -- latest 60 records; split long TSV/hex records into short lines.
            local first=math.max(1,#rows-60)
            api.say('--- PlayerNav transport probe ('..(#rows-first+1)..' records) ---')
            local emitted=0
            for i=first,#rows do
                local row=rows[i]
                local part=1
                while #row>0 do
                    local chunk=row:sub(1,130)
                    row=row:sub(#chunk+1)
                    api.say(('%02d.%d %s'):format(i,part,chunk))
                    part=part+1;emitted=emitted+1
                    if emitted>=120 then
                        api.say('Probe display capped; log remains saved at '..source)
                        return 'Probe log displayed partially ('..source..').'
                    end
                end
            end
            api.say('--- End transport probe ---')
            return 'Transportation probe displayed ('..source..').'
        end
        return path and ('Transportation probe recording: '..path) or 'Use //pn transport probe on/off/show.'
    end
    function M.menu(packet,npc,obs,reason)
        if not path then return end
        last={id=packet.id,index=packet.index,zone=packet.zone,menu=packet.menu,time=api.clock()}
        local p=api.raw() or {}
        line('MENU',packet.zone,packet.menu,packet.index,obs and obs.source.id or 'unmatched',
            npc and npc.is_npc and npc.name or '?',npc and npc.x or '?',npc and npc.y or '?',npc and npc.z or '?',
            p.x or '?',p.y or '?',p.z or '?',hex(packet.params))
        if not obs then line('UNMATCHED_REASON',packet.zone,packet.menu,reason or 'unavailable') end
    end
    function M.outgoing(id,data)
        if not path then return end
        if id==0x01A then
            local index=u(data,9,2)
            local npc=index and api.npc(index)
            if npc and npc.is_npc and type(npc.name)=='string' and (npc.name:find('Home Point',1,true) or npc.name:find('Survival Guide',1,true)) then
                line('INTERACT',api.zone() or '?',index,npc.name)
            end
        end
        if not last or api.clock()-last.time>180 then return end
        if id==0x05B and u(data,5,4)==last.id and u(data,13,2)==last.index and u(data,17,2)==last.zone and u(data,19,2)==last.menu then
            line('OPTION',last.zone,last.menu,u(data,9,2),u(data,11,2),u(data,15,1),u(data,16,1))
        elseif id==0x05C and u(data,17,4)==last.id and u(data,29,2)==last.index and u(data,25,2)==last.zone and u(data,27,2)==last.menu then
            line('SAME_ZONE_REQUEST',last.zone,last.menu,hex(data:sub(5,16)),u(data,21,4),u(data,32,1))
        end
    end
    function M.reply(id,data)
        if path and last and api.clock()-last.time<=180 and id==0x05C and type(data)=='string' and #data>=36 then
            line('MENU_REPLY',last.zone,last.menu,hex(data:sub(5,36)))
        end
    end
    function M.arrival(z)
        if path and last and api.clock()-last.time<=180 then
            line('ZONE',last.zone,z);last=nil
        end
    end
    function M.stop() if path then M.command('off') end end
    return M
end
