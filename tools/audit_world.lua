-- Run with Lua 5.1/LuaJIT from the PlayerNav repository root.
-- lua tools/audit_world.lua [mesh directory] [report path]
-- Uses exactly the same gate catalog and floor/region checks as the addon.
local dir=(arg[1] or 'data'):gsub('[/\\]+$','')..'/'
local report=arg[2] or 'world-connectivity.tsv'
windower={addon_path='./'}
local nav=assert(loadfile('modules/pnav.lua'))()
local crossings=assert(loadfile('modules/crossings.lua'))()
local graph=crossings.graph()
local zones={}
local function add(z,e,kind,p)
    zones[z]=zones[z] or {}
    table.insert(zones[z],{edge=e,kind=kind,p=p})
end
for _,row in pairs(graph) do
    for _,list in pairs(row) do
        for _,e in ipairs(list) do
            add(e.from,e,'exit',e.a)
            add(e.to,e,'entry',e.arrival)
        end
    end
end
-- Enumerate filenames without depending on Windower or LuaFileSystem.
local windows=package.config:sub(1,1)=='\\'
assert(not dir:find('[\"\r\n]') and not dir:find('%%') and not dir:find('!') and not dir:find('`') and not dir:find('%$'), 'Unsupported directory characters')
local cmd=windows and ('dir /b /a-d "'..dir..'*.pnav" 2>nul') or ('ls -1 "'..dir..'"')
local pipe=assert(io.popen(cmd))
local files={}
for name in pipe:lines() do
    local z=tonumber(name:match(' %- (%d+)%.pnav$') or name:match('^(%d+)%.pnav$'))
    if z and (not files[z] or name:match(' %- %d+%.pnav$')) then files[z]=dir..name end
end
pipe:close()
assert(next(files),'No PNAV files found in '..dir)
local out=assert(io.open(report,'w'))
local function row(...)
    local a={...}
    for i=1,#a do a[i]=tostring(a[i]):gsub('[\t\r\n]',' ') end
    out:write(table.concat(a,'\t'),'\n')
end
row('zone','edge','from','to','kind','status','x','y','estimated_z','mesh_z','delta','regions','detail')
local ids={}
for z in pairs(zones) do ids[#ids+1]=z end
table.sort(ids)
local function pause() end
for _,z in ipairs(ids) do
    local ok,g=false,nil
    if files[z] then ok,g=pcall(nav.load,files[z],pause) end
    local entries,exits={},{}
    for _,v in ipairs(zones[z]) do
        local e,p=v.edge,v.p
        local status,hit,regions,detail='OK',{}, {},''
        if not files[z] then status='MISSING_MESH'
        elseif not ok or not g then status='INVALID_MESH';detail=tostring(g)
        elseif not p or type(p.z)~='number' then status='MISSING_LANDING'
        else
            hit=nav[v.kind=='entry' and 'start' or (e.auto and 'probe' or 'goal')](g,p,pause)
            regions=nav.region_set(g,hit,pause)
            if not hit.id then status=hit.nearest and 'HEIGHT_MISMATCH' or 'NO_COVERAGE' end
            if status=='OK' and v.kind=='exit' and e.auto then
                local copy={from=e.from,to=e.to,a={x=e.a.x,y=e.a.y,z=e.a.z},b={x=e.b.x,y=e.b.y,z=e.b.z}}
                local bound,reason= crossings.bind(nav,g,hit,copy,pause)
                if not bound then status='CROSSING_FAILED';detail=reason end
            end
        end
        local rr={}
        for id in pairs(regions) do rr[#rr+1]=id end
        table.sort(rr)
        row(z,e.key,e.from,e.to,v.kind,status,p and p.x or '',p and p.y or '',p and p.z or '',hit.z or '',hit.delta or '',table.concat(rr,','),detail)
        local list=v.kind=='entry' and entries or exits
        list[#list+1]={key=e.key,regions=regions,status=status}
    end
    for _,a in ipairs(entries) do
        for _,b in ipairs(exits) do
            local connected=false
            for id in pairs(a.regions) do if b.regions[id] then connected=true;break end end
            row(z,a.key..'>'..b.key,'','','pair',connected and a.status=='OK' and b.status=='OK' and 'CONNECTED' or 'REJECTED','','','','','','',a.status..'/'..b.status)
        end
    end
    out:flush()
    print('Audited zone '..z)
    g=nil
    collectgarbage('collect')
end
out:close()
print('Report: '..report)
