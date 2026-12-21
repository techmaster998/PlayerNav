-- Independent local friend list + opt-in point-in-time tell protocol.
-- AutoAttack is an optional one-time data source, never executed or required.
local M={}
local function namekey(name)
    if type(name)=='string' and #name>=2 and #name<=16 and name:match('^[A-Za-z]+$') then return name:lower() end
end
-- Lex only the tokens needed to recognize literal tables. Skip Lua comments,
-- quoted/long strings and unrelated tables; never load or evaluate the file.
function M.parse_autoattack(text)
    if type(text)~='string' or #text>524288 then return end
    local tokens={}
    local i=1
    local function long(at)
        local eq=text:match('^%[(=*)%[',at)
        if eq==nil then return end
        local _,last=text:find(']'..eq..']',at+#eq+2,true)
        return last and last+1 or #text+1
    end
    while i<=#text do
        local c=text:sub(i,i)
        if c:match('%s') then i=i+1
        elseif text:sub(i,i+1)=='--' then i=long(i+2) or text:find('\n',i+2,true) or #text+1
        elseif c=='"' or c=="'" then
            local j=i+1;local escaped=false
            while j<=#text and text:sub(j,j)~=c do
                if text:sub(j,j)=='\\' then escaped=true;j=j+1 end
                j=j+1
            end
            if j>#text then return end
            tokens[#tokens+1]={str=not escaped and text:sub(i+1,j-1) or nil}
            i=j+1
        elseif c=='[' and long(i) then tokens[#tokens+1]={str=false};i=long(i)
        elseif c:match('[%a_]') then
            local word=text:match('^[%w_]+',i);tokens[#tokens+1]=word;i=i+#word
        else tokens[#tokens+1]=c;i=i+1 end
    end
    for idx=1,#tokens-3 do
        if tokens[idx]=='local' and tokens[idx+1]=='party' and tokens[idx+2]=='=' and tokens[idx+3]=='{' then
            local depth=1
            for j=idx+4,#tokens do
                local token=tokens[j]
                if depth==1 and token=='friends' and tokens[j+1]=='=' and tokens[j+2]=='{' then
                    local list,seen,level={}, {},1
                    for k=j+3,#tokens do
                        local t=tokens[k]
                        if level==2 and t=='name' and tokens[k+1]=='=' and type(tokens[k+2])=='table' then
                            local name=tokens[k+2].str;local key=namekey(name)
                            if key and not seen[key] and #list<200 then list[#list+1]=name;seen[key]=true end
                        end
                        if t=='{' then level=level+1 elseif t=='}' then level=level-1 end
                        if level==0 then return list end
                    end
                    return
                end
                if token=='{' then depth=depth+1 elseif token=='}' then depth=depth-1 end
                if depth==0 then return end
            end
        end
    end
end
function M.open(opts)
    local friends,sharing={},{}
    local pending,sequence,lastOut=nil,0,-math.huge
    local inbound,lastReply={},-math.huge
    local f,_,errno=io.open(opts.path,'r')
    local healthy=false
    local function apply(line)
        local op,n,value=line:match('^([ADP])\t([^\t]+)\t?(.*)$')
        local k=namekey(n)
        if not k then return end
        if op=='A' then friends[k]=n
        elseif op=='D' then friends[k]=nil
        elseif op=='P' then sharing[k]=value=='on' end
    end
    if f then
        healthy=f:read('*l')=='PNFR1'
        if healthy then for line in f:lines() do apply(line) end end
        f:close()
    elseif errno==2 or errno==nil then
        -- Missing only. An existing empty/corrupt file is never reimported.
        local entries={}
        for _,path in ipairs(opts.sources or {}) do
            local src=io.open(path,'rb')
            if src then
                local data=src:read(524289);src:close()
                local list=M.parse_autoattack(data)
                if list then entries=list;break end
            end
        end
        local lines={'PNFR1'}
        for _,n in ipairs(entries) do lines[#lines+1]='A\t'..n end
        local out=io.open(opts.path,'w')
        if out then
            local ok=out:write(table.concat(lines,'\n')..'\n')
            healthy=not not (out:close() and ok)
            if healthy then for _,n in ipairs(entries) do friends[namekey(n)]=n end end
        end
        if healthy and #entries>0 then opts.notice('Imported '..#entries..' AutoAttack friend names. Location sharing is off.') end
    end
    local api={}
    local function append(line)
        if not healthy then return nil,'Friend list unavailable; check data/friends.tsv.' end
        local out=io.open(opts.path,'a')
        if not out then return nil,'Cannot save friend list.' end
        local ok=out:write('\n'..line..'\n')
        if not out:close() or not ok then return nil,'Cannot save friend list.' end
        apply(line);return true
    end
    local function selfkey() return namekey(opts.selfName()) end
    function api.list()
        local list,own={},selfkey()
        for k,n in pairs(friends) do if k~=own then list[#list+1]=n end end
        table.sort(list,function(a,b)return a:lower()<b:lower()end)
        return list
    end
    function api.enabled() return healthy and sharing[selfkey() or '']==true end
    function api.add(name)
        local k=namekey(name)
        if not k or k==selfkey() then return nil,'Enter a valid other character name.' end
        if friends[k] then return nil,'Friend already exists.' end
        if #api.list()>=200 then return nil,'Friend list is full.' end
        return append('A\t'..name)
    end
    function api.remove(name)
        local k=namekey(name)
        if not k or not friends[k] then return nil,'Unknown friend.' end
        local ok,why=append('D\t'..friends[k])
        if ok and pending and pending.key==k then pending=nil end
        return ok,why
    end
    function api.share(value)
        local name=opts.selfName()
        if not namekey(name) then return nil,'Log in before changing sharing.' end
        if value~='on' and value~='off' then return nil,'Use sharing on or off.' end
        return append('P\t'..name..'\t'..value)
    end
    function api.cancel() pending=nil end
    function api.tick()
        if pending and opts.clock()>=pending.deadline then
            local n=pending.name;pending=nil
            opts.notice('No location reply from '..n..' (offline, unavailable or sharing disabled).')
        end
    end
    function api.pending() return pending and pending.name end
    function api.request(name)
        api.tick()
        local k=namekey(name)
        if not healthy or not k or not friends[k] or k==selfkey() then return nil,'Choose a saved friend.' end
        if pending then return nil,'A friend request is already pending.' end
        local now=opts.clock()
        if now-lastOut<3 then return nil,'Wait a few seconds before requesting again.' end
        if not selfkey() then return nil,'Log in first.' end
        sequence=(sequence+1)%100000
        local nonce=('%d%05d'):format(math.floor(now*1000)%1000000000,sequence)
        pending={key=k,name=friends[k],nonce=nonce,deadline=now+15}
        lastOut=now
        local sent=pcall(opts.send,friends[k],'pn~q1 '..nonce)
        if not sent then pending=nil;return nil,'Could not send location request.' end
        return true
    end
    function api.receive(message,sender,mode)
        if mode~=3 or type(message)~='string' or #message>100 or message:sub(1,3)~='pn~' then return end
        local k=namekey(sender)
        local own=selfkey()
        if not healthy or not own or not k or not friends[k] or k==own then return end
        api.tick()
        local nonce=message:match('^pn~q1 (%d+)$')
        if nonce and #nonce<=14 then
            if not api.enabled() then return end
            local now=opts.clock()
            if now-lastReply<3 or now-(inbound[k] or -math.huge)<15 then return end
            local p=opts.position()
            local code=p and opts.codec.encode(p)
            if not code then return end
            inbound[k]=now;lastReply=now
            pcall(opts.send,friends[k],'pn~r1 '..nonce..' '..code)
            return
        end
        local reply,code=message:match('^pn~r1 (%d+) ([A-Z0-9]+)$')
        if not pending or pending.key~=k or reply~=pending.nonce or not code then return end
        local p=opts.codec.decode(code)
        if not p or not opts.validZone(p.zone) then return end
        local n=pending.name;pending=nil
        local ok,why=opts.save(n,p)
        opts.notice(ok and ('Received '..n..' snapshot as mark: '..why) or ('Could not save friend snapshot: '..tostring(why)))
    end
    return api
end
return M
