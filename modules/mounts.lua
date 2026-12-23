-- Regular game commands only; no injected movement or mount packets.
-- Explicit field allowlist: cities, dungeons, instances and unknown zones
-- never receive automatic mounting requests.
local M={}
local fields={}
for name in ([[
West Ronfaure|East Ronfaure|La Theine Plateau|Valkurm Dunes|Jugner Forest|Batallia Downs|North Gustaberg|South Gustaberg|Konschtat Highlands|Pashhow Marshlands|Rolanberry Fields|Beaucedine Glacier|Xarcabard|Cape Teriggan|Eastern Altepa Desert|Western Altepa Desert|West Sarutabaruta|East Sarutabaruta|Tahrongi Canyon|Buburimu Peninsula|Meriphataud Mountains|Sauromugue Champaign|The Sanctuary of Zi'Tah|Yuhtunga Jungle|Yhoator Jungle|Qufim Island|Behemoth's Dominion|Valley of Sorrows|Carpenters' Landing|Carpenter's Landing|Bibiki Bay|Wajaom Woodlands|Bhaflau Thickets|Caedarva Mire|Ro'Maeve|Mount Zhayolm|Uleguerand Range|Attohwa Chasm|Lufaise Meadows|Misareaux Coast|East Ronfaure [S]|Jugner Forest [S]|Vunkerl Inlet [S]|Batallia Downs [S]|North Gustaberg [S]|Grauberg [S]|Pashhow Marshlands [S]|Rolanberry Fields [S]|West Sarutabaruta [S]|Fort Karugo-Narugo [S]|Meriphataud Mountains [S]|Sauromugue Champaign [S]|Beaucedine Glacier [S]|Xarcabard [S]|Yahse Hunting Grounds|Ceizak Battlegrounds|Foret de Hennetiel|Yorcia Weald|Morimar Basalt Fields|Marjami Ravine|Kamihr Drifts
]]):gmatch('[^|\r\n]+') do fields[name:lower()]=true end
function M.riding(player)
    if not player then return false end
    if player.status==85 or player.status==5 then return true end
    if player.status~=0 then return false end
    for _,buff in ipairs(player.buffs or {}) do if buff==252 then return true end end
    return false
end
function M.mobile(player) return player and (player.status==0 or M.riding(player)) or false end
local function clean(name)
    if type(name)~='string' then return end
    name=name:gsub('^♪%s*',''):gsub('^%s+',''):gsub('%s+$','')
    if #name>0 and #name<=60 and not name:find('[%c";]') then return name end
end
function M.open(path,res,ffxi,send,clock)
    local api={riding=M.riding,mobile=M.mobile}
    local enabled,selected=true,'Chocobo'
    local f=io.open(path,'r')
    if f then
        local a,b=f:read('*l'),f:read('*l');f:close()
        if a=='off' then enabled=false end
        selected=clean(b) or selected
    end
    local cached,untilTime={},-1
    local lastAttempt=-1000
    function api.allowed(z)
        local area=res.zones and res.zones[z]
        return area and type(area.en)=='string' and fields[area.en:lower()] or false
    end
    function api.list(force)
        local now=clock()
        if not force and now<untilTime then return cached end
        untilTime=now+2
        local out,seen={},{}
        local items=ffxi.get_key_items and ffxi.get_key_items() or {}
        local owned={}
        for _,id in pairs(items or {}) do if type(id)=='number' then owned[id]=true end end
        local function add(name)
            name=clean(name)
            if name and not seen[name:lower()] then out[#out+1]=name;seen[name:lower()]=true end
        end
        -- Mount resources carry the actual /mount command names. Key item
        -- names may contain "companion", which is not part of the command.
        for id,v in pairs(res.mounts or {}) do
            if type(id)=='number' and owned[id+3072] then add(v.en) end
        end
        if owned[3055] or owned[3072] then add('Chocobo') end
        for id in pairs(owned) do
            local k=res.key_items and res.key_items[id]
            if not (res.mounts and res.mounts[id-3072]) and k and (k.category=='Mounts' or k.category=='Mount') and type(k.en)=='string' then
                local v=k.en:gsub('%s+[Cc]ompanion$','')
                add(v)
            end
        end
        table.sort(out,function(a,b)return a:lower()<b:lower() end)
        cached=out;return out
    end
    function api.settings()
        return {enabled=enabled,selected=selected,owned=api.list(),riding=M.riding(ffxi.get_player())}
    end
    function api.command(op,name)
        if op=='on' then enabled=true
        elseif op=='off' then enabled=false
        elseif op=='random' then selected='Random'
        elseif op=='chocobo' then selected='Chocobo'
        elseif op=='select' and name then
            local found
            for _,v in ipairs(api.list(true)) do if v:lower()==name:lower() then found=v;break end end
            if not found then return 'Mount is not in your unlocked list.' end
            selected=found
        else return ('Automatic mounts: %s | %s. //pn mount on/off/random/chocobo/select <name>'):format(enabled and 'On' or 'Off',selected) end
        local out=io.open(path,'w')
        if out then local saved=out:write((enabled and 'on' or 'off')..'\n'..selected..'\n');local closed=out:close();if saved and closed then return ('Automatic mounts: %s | %s.'):format(enabled and 'On' or 'Off',selected) end end
        return 'Mount preference changed for this session; could not save it.'
    end
    function api.choose(force)
        local owned=api.list(force)
        if selected=='Random' then return #owned>0 and owned[math.random(#owned)] or nil end
        for _,name in ipairs(owned) do if name:lower()==selected:lower() then return name end end
        -- Don't issue a command for a mount the character hasn't unlocked.
        for _,name in ipairs(owned) do if name=='Chocobo' then return name end end
        return owned[1]
    end
    function api.expected(z) return enabled and api.allowed(z) and #api.list()>0 end
    -- One attempt per leg; a global cooldown prevents spam across short zones.
    -- Never summon during a preview, an NPC approach or legacy movement.
    function api.step(job,player,now,notify)
        local state=job.mountState
        if state and state.pending then
            if M.riding(player) then
                state.pending=false;state.done=true;notify('Mounted: '..state.name..'.');return 'ready'
            end
            if player and (player.status==1 or player.status==2 or player.status==3) then return 'blocked' end
            if now<state.deadline then return 'wait' end
            state.pending=false;state.done=true
            if M.mobile(player) then notify('Mount unavailable; continuing on foot.');return 'ready' end
            return 'blocked'
        end
        if state and state.done then return 'ready' end
        if not M.mobile(player) then return 'blocked' end
        job.mountState={done=true}
        if M.riding(player) or not job.autoMount or not enabled or not api.allowed(job.zone) or now-lastAttempt<60 then return 'ready' end
        local name=api.choose(true)
        if not name then return 'ready' end
        lastAttempt=now
        job.mountState={pending=true,deadline=now+6,name=name}
        send('input /mount "'..name..'"')
        notify('Mounting '..name..'...')
        return 'wait'
    end
    function api.exit(job,player,now,notify)
        if not enabled or api.allowed(job.trip[1].to) then return 'ready' end
        local state=job.dismountState
        if state then
            if player and player.status==0 and not M.riding(player) then return 'ready' end
            if now>=state then return 'blocked' end
            if player and (player.status==1 or player.status==2 or player.status==3) then return 'blocked' end
            return 'wait'
        end
        if not M.riding(player) then return 'ready' end
        job.dismountState=now+6
        send('input /dismount');notify('Dismounting before entering the next area.')
        return 'wait'
    end
    return api
end
return M
