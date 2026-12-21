-- Small ASCII destination-name editor. Its owner enables keyboard capture
-- only while the user has an explicit edit dialog open.
local M={}
local keys={[12]='-',[57]=' '}
for i=2,11 do keys[i]=tostring((i-1)%10) end
for _,row in ipairs({{16,'qwertyuiop'},{30,'asdfghjkl'},{44,'zxcvbnm'}}) do
    for i=1,#row[2] do keys[row[1]+i-1]=row[2]:sub(i,i) end
end
for code,digit in pairs({[71]=7,[72]=8,[73]=9,[75]=4,[76]=5,[77]=6,[79]=1,[80]=2,[81]=3,[82]=0}) do
    keys[code]=tostring(digit)
end
keys[74]='-'
local shiftKeys={[42]=true,[54]=true}
local ctrlKeys={[29]=true,[157]=true}
function M.new(initial)
    local value=initial or ''
    local cursor=#value
    local all=#value>0
    local shift,ctrl,caps={},{},false
    local E={}
    function E.value() return value end
    function E.view(width)
        local start=math.max(1,cursor-width+5)
        if all then start=1 end
        local display=all and value or value:sub(1,cursor)..'|'..value:sub(cursor+1)
        local prefix=start>1 and '< ' or ''
        local last=start+width-#prefix-1
        local suffix=#display>last and ' >' or ''
        display=prefix..display:sub(start,last-#suffix)..suffix
        return display,all
    end
    local function insert(s)
        if type(s)~='string' or s=='' or not s:match('^[%w _%-]+$') then
            return 'Use letters, numbers, spaces, - or _.'
        end
        if all then
            if #s>80 then return 'Name exceeds 80 characters.' end
            value=s;cursor=#s;all=false;return
        end
        if #value+#s>80 then return 'Name exceeds 80 characters.' end
        value=value:sub(1,cursor)..s..value:sub(cursor+1);cursor=cursor+#s
    end
    function E.key(dik,pressed,clipboard)
        if shiftKeys[dik] then shift[dik]=pressed or nil;return end
        if ctrlKeys[dik] then ctrl[dik]=pressed or nil;return end
        if not pressed then return end
        if dik==1 then return 'cancel' end
        if dik==28 or dik==156 then return 'submit' end
        if dik==58 then caps=not caps;return end
        if next(ctrl) then
            if dik==30 then all=true;cursor=#value
            elseif dik==47 and clipboard then
                local text=clipboard()
                if not text or text=='' then return nil,'Clipboard has no text.' end
                return nil,insert(text)
            end
            return
        end
        if dik==14 or dik==211 then
            if all then value='';cursor=0;all=false
            elseif dik==14 and cursor>0 then
                value=value:sub(1,cursor-1)..value:sub(cursor+1);cursor=cursor-1
            elseif dik==211 and cursor<#value then value=value:sub(1,cursor)..value:sub(cursor+2) end
        elseif dik==199 then cursor=0;all=false
        elseif dik==207 then cursor=#value;all=false
        elseif dik==203 then cursor=all and 0 or math.max(0,cursor-1);all=false
        elseif dik==205 then cursor=all and #value or math.min(#value,cursor+1);all=false
        elseif keys[dik] then
            local c=keys[dik];local shifted=next(shift)~=nil
            if c:match('%a') then if shifted~=caps then c=c:upper() end
            elseif dik==12 and shifted then c='_'
            elseif shifted and dik>=2 and dik<=11 then return nil,'Use unshifted numbers in names.' end
            return nil,insert(c)
        end
    end
    return E
end
return M
