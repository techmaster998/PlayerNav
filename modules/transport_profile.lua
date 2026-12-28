-- Per-character unlocks are plain data; unknown never means unlocked.
local M={}
local switches={auto=true,openmenu=true,menunav=true,nativepay=true,unity=true,escha=true,waypoint=true,proto=true,runic=true,abyssea=true}
-- extra: optional second catalog (transport_extra.lua) whose unlocks are kept too.
function M.open(root,registry,identity,ensure,extra)
    local function known(id) return registry.byId[id] or (extra and extra.byId[id]) end
    local current,states,balances,settings=nil,{}, {},nil
    local P={}
    local defaults={mode='balanced',gil=5000,tabs=50,value=200,tabvalue=20,auto=0,openmenu=1,menunav=1,nativepay=1,unity=1,escha=1,waypoint=1,proto=1,runic=1,abyssea=1}
    local function key()
        local id=identity()
        if type(id)=='string' and #id<=100 and id:match('^[%w_%-]+$') then return id end
    end
    local function update()
        local k=key()
        if k==current then return end
        current=k;states={};balances={};settings={}
        for a,v in pairs(defaults) do settings[a]=v end
        if not k then return end
        local f=io.open(root..k..'.tsv','r') or io.open(root..k..'.tsv.bak','r')
        if not f then return end
        local version=f:read('*l') or ''
        if version=='PNUNLOCK1' or version=='PNUNLOCK2' then
            for l in f:lines() do
                local id,status=l:match('^(%w+:%d+)\t([UL])$')
                if id and known(id) then states[id]=status end
                local name,value=l:match('^setting\t(%a+)\t(%S+)$')
                if name=='mode' and (value=='fastest' or value=='cheapest' or value=='balanced') then settings.mode=value
                elseif defaults[name] and name~='mode' and not (version=='PNUNLOCK1' and (name=='openmenu' or name=='menunav' or name=='nativepay')) then
                    local n=tonumber(value)
                    if n and n>=0 and n<=10000000 and n%1==0 and (name~='value' or n>0) and (not switches[name] or n<=1) then settings[name]=n end
                end
            end
        end
        f:close()
    end
    local function save()
        if not current or not ensure(root) then return nil end
        local path=root..current..'.tsv'
        local f=io.open(path..'.tmp','w');if not f then return nil end
        local lines={'PNUNLOCK2'}
        for _,p in ipairs(registry.list) do if states[p.id] then lines[#lines+1]=p.id..'\t'..states[p.id] end end
        for _,p in ipairs(extra and extra.list or {}) do if states[p.id] then lines[#lines+1]=p.id..'\t'..states[p.id] end end
        for _,k in ipairs({'mode','gil','tabs','value','tabvalue','auto','openmenu','menunav','nativepay','unity','escha','waypoint','proto','runic','abyssea'}) do lines[#lines+1]='setting\t'..k..'\t'..settings[k] end
        local ok=f:write(table.concat(lines,'\n')..'\n');local closed=f:close()
        if not ok or not closed then return nil end
        -- Windows rename cannot replace an existing file. Keep a recoverable
        -- previous copy; never execute any profile contents.
        os.remove(path..'.bak');os.rename(path,path..'.bak')
        if not os.rename(path..'.tmp',path) then os.rename(path..'.bak',path);return nil end
        os.remove(path..'.bak');return true
    end
    function P.observe(observation)
        update();if not current or not observation then return end
        local changed=false
        for id,s in pairs(observation.states) do if states[id]~=s then states[id]=s;changed=true end end
        balances.gil=observation.gil or balances.gil
        for k,v in pairs(observation.balances or {}) do balances[k]=v end
        if observation.kind=='sg' then balances.tabs=observation.tabs;balances.free=observation.free end
        if changed then return save() end
        return true
    end
    function P.state(id) update();return states[id] or '?' end
    function P.snapshot()
        update();local s={};for k,v in pairs(settings or defaults) do s[k]=v end
        local b={};for k,v in pairs(balances) do b[k]=v end
        local u={};for k,v in pairs(states) do u[k]=v end
        return {unlocks=u,settings=s,balances=b}
    end
    function P.set(k,v)
        update();if not current then return nil,'Log in first.' end
        if k=='mode' then if v~='fastest' and v~='cheapest' and v~='balanced' then return nil,'Choose fastest, cheapest or balanced.' end
        else
            if not defaults[k] then return nil,'Unknown transport setting.' end
            if switches[k] then v=v=='on' and 1 or v=='off' and 0 or v end
            v=tonumber(v);if not v or v%1~=0 or v<0 or v>10000000 or (k=='value' and v==0) or (switches[k] and v>1) then return nil,'Invalid transport limit/value.' end
        end
        settings[k]=v;local ok=save();if ok then return true end;return true,'Session only: could not save.'
    end
    function P.reset_session() current=nil;states={};balances={};settings=nil end
    return P
end
return M
