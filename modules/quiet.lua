-- PlayerNav quiet subsystem. Display filtering and diagnostics only.
return function(say,ensure)
-- Optional display-only filter. Never modify game chat settings or packets.
local quiet, hidden = false, 0
local debug_until, debug_rows, debug_seen = 0, {}, {}
local sample_modes = {[101]=true,[110]=true,[207]=true,[161]=true}
local function debug_sample(t)
    t=(t or ''):gsub('[\30\31].',''):gsub('%c',' ')
    -- Avoid recognizable conversation formats and addon control messages.
    local lower=t:lower()
    if lower:find('>>',1,true) or lower:find(' tells ',1,true)
        or lower:find(' says',1,true) or lower:find(' shouts',1,true)
        or lower:find(' yells',1,true) or lower:find('aa~',1,true) or lower:find('pn~',1,true)
        or lower:match('^%s*[%w%-]+%s*[:>]') then return nil end
    return t:sub(1,240)
end
local function debug_report()
    debug_until=0
    local dir=windower.addon_path..'diagnostics/'
    if ensure then
        local ok,err=ensure(dir)
        if not ok then return say('Could not create diagnostics folder: '..tostring(err)) end
    end
    local path=dir..'chat_debug.txt'
    local f,err=io.open(path,'w')
    if not f then return say('Could not save chat diagnostic: '..tostring(err)) end
    f:write('PlayerNav chat diagnostic\nOriginal/modified/previously blocked | count | filtered by PN | sample\n')
    for _,r in ipairs(debug_rows) do
        f:write(string.format('%s | %d | %d | %s\n',r.key,r.count,r.filtered,r.sample))
        for _,sample in ipairs(r.samples) do f:write('    '..sample..'\n') end
    end
    f:close()
    say('Chat diagnostic saved: '..path)
end
local function quiet_command(arg)
    arg=(arg or 'toggle'):lower()
    if arg=='debug' then
        if debug_until>0 then return debug_report() end
        debug_rows, debug_seen = {}, {}
        debug_until=os.time()+20
        return say('Recording chat categories and targeted samples for 20 seconds; //pn quiet debug ends early.')
    elseif arg=='on' then quiet=true
    elseif arg=='off' then quiet=false
    elseif arg=='toggle' then quiet=not quiet
    elseif arg~='status' then return say('Usage: //pn quiet [on|off|status|debug]') end
    say('Battle spam filter: '..(quiet and 'ON' or 'OFF')..' | Hidden this session: '..hidden)
end
local combat_patterns={
    ' hits? .+ for %d+ points? of damage',
    ' takes %d+ points? of damage',
    ' misses .+', ' attacks%.', ' scores a critical hit',
    ' parries ', ' evades ', ' dodges ',
    ' uses .+', ' casts .+',
    '%d+ critical hit%f[%W]', '%d+ hit%f[%W]',
    ' missed%f[%W]', ' parried%f[%W]',
    ' %d+ hp drain%f[%W]',
    ' defeats the ', ' defeats %a', ' %d+ hp ',
    '^%s*%b[]%s*.-→%s*%S',
    '^%s*%b[]%s*%b[]%s*.-→%s*%S',
    '^%s*[%a][%w%- ]+%s+.-→%s*%S',
    ' %d+ critical hit', ' %d+ hit',
    ' readies .+', ' starts casting ', ' begins casting ',
    ' recovers %d+', ' restores %d+', ' gains the effect of ',
    ' loses the effect of ', ' is afflicted with ', ' is no longer ',
    ' receives the effect of ', ' absorbs %d+', ' drains %d+',
    ' takes %d+ damage', ' deals %d+ damage', ' %d+ damage',
    ' resists the effects of ', ' has no effect on ', ' falls to the ground',
}
local function incoming_text(original,modified,mode,modified_mode,blocked)
    local diagnostic
    if debug_until>0 and type(mode)=='number' then
        local key=tostring(mode)..'/'..tostring(modified_mode)..'/'..tostring(blocked)
        diagnostic=debug_seen[key]
        if not diagnostic and #debug_rows<256 then
            -- No raw text: category IDs and counts cannot expose conversations.
            diagnostic={key=key,count=0,filtered=0,sample='[text omitted outside targeted categories]',samples={},sample_seen={}}
            debug_seen[key]=diagnostic
            debug_rows[#debug_rows+1]=diagnostic
        end
        if diagnostic then
            diagnostic.count=diagnostic.count+1
            if sample_modes[mode] and not blocked and #diagnostic.samples<5 then
                local a,b=debug_sample(original),debug_sample(modified or original)
                if a and b then
                    local sample='original: '..a
                    if b~=a then sample=sample..' | modified: '..b end
                    if not diagnostic.sample_seen[sample] then
                        diagnostic.sample_seen[sample]=true
                        diagnostic.samples[#diagnostic.samples+1]=sample
                    end
                end
            end
        end
    end
    if not quiet or blocked or type(mode)~='number' then return end
    -- Restrict to battle-like channels; explicitly exclude public chat channels.
    local observed_modes = {[101]=true,[110]=true,[212]=true}
    local function battle_mode(m)
        return type(m)=='number' and ((m>=20 and m<=79 and m~=26 and m~=27) or observed_modes[m])
    end
    -- Check both channels because BattleMod may recolor incoming text.
    -- Never suppress ordinary player chat, even if another addon recolors it.
    -- Unity chat uses mode 33; do not record its text.
    if mode==33 then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    local function npc_unity(t)
        t=(t or ''):gsub('[\30\31].',''):lower()
        return t:find('{apururu}',1,true) and t:find('a group of monsters has appeared',1,true) and t:find('in advance of',1,true)
    end
    if npc_unity(original) or npc_unity(modified) then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    if mode<=8 or mode==26 or mode==27 or mode==34 or mode==35 then return end
    local player=windower.ffxi.get_player()
    if not player or not player.name then return end
    local function clean(t)
        return (t or ''):gsub('[\30\31].',''):lower()
    end
    local a=clean(original); local b=clean(modified or original)
    if a:find(player.name:lower(),1,true) or b:find(player.name:lower(),1,true) then return end
    if a:find('[pn]',1,true) or b:find('[pn]',1,true) or a:find('[aa]',1,true) or b:find('[aa]',1,true) then return end
    if a:match('^you%f[%W]') or b:match('^you%f[%W]') then return end
    local function interrupted(t)
        return t:match("^%s*[%a][%w%- ]*'s casting is interrupted%.%s*$")
    end
    if interrupted(a) or interrupted(b) then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    local function conquest(t)
        return t:find('conquest update',1,true) or t:find('conquest results',1,true)
            or t:find('conquest standings',1,true) or t:find('conquest tally',1,true)
            or t:find('conquest ranking',1,true)
    end
    if conquest(a) or conquest(b) then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    local function formatted_attack(t)
        return t:match('^%s*%b[]%s*%d+%s+hit%f[%W]')
            or t:match('^%s*%b[]%s*%b[]%s*%d+%s+hit%f[%W]')
            or t:match('^%s*%b[]%s*evaded by%f[%W]')
            or t:match('^%s*%b[]%s*%b[]%s*evaded by%f[%W]')
    end
    if formatted_attack(a) or formatted_attack(b) then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    if not battle_mode(mode) and not battle_mode(modified_mode) then return end
    -- Category 110 contains BattleMod action messages; preserve own actions above.
    if (mode==110 or mode==101) and (a:match('^%s*%b[]%s*%S') or b:match('^%s*%b[]%s*%S')) then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    -- These observed battle-like categories are suppressed without requiring a text match.
    -- Ambiguous high categories still require a combat pattern.
    local direct = {[20]=true,[21]=true,[22]=true,[29]=true,[50]=true,[56]=true,[57]=true}
    if direct[mode] then
        hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true
    end
    for _,pat in ipairs(combat_patterns) do
        if a:find(pat) or b:find(pat) then hidden=hidden+1; if diagnostic then diagnostic.filtered=diagnostic.filtered+1 end; return true end
    end
end
local function tick()
    if debug_until>0 and os.time()>=debug_until then debug_report() end
end
return {command=quiet_command, incoming_text=incoming_text, tick=tick}
end
