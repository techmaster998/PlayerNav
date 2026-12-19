-- Windower text-based panel for PlayerNav. UI state is separate from navigation.
return function(api,clock,path)
    local texts=require('texts')
    local widgets,groups={},{}
    local x,y=24,150
    local expanded,hidden=false,false
    local tab,page,selected='Marks',1,nil
    local press,nextTick,signature=nil,0,nil
    local width,height=80,22
    local cols,perPage=46,6
    local colors={
        title={128,212,255,17,28,43}, normal={224,233,243,22,34,48},
        muted={156,174,190,22,34,48}, action={150,219,255,27,48,67},
        selected={190,234,255,41,78,103}, good={124,245,191,29,53,61},
        stop={255,181,150,65,40,43},
    }
    local file=io.open(path,'r')
    if file then
        local line=file:read('*l') or ''
        file:close()
        local px,py=line:match('^(%-?%d+)\t(%-?%d+)$')
        px,py=tonumber(px),tonumber(py)
        if px and py and math.abs(px)<10000 and math.abs(py)<10000 then x,y=px,py end
    end
    local function savePosition()
        local f=io.open(path,'w')
        if f then f:write(('%d\t%d\n'):format(math.floor(x),math.floor(y)));f:close() end
    end
    local function clean(s) return tostring(s or ''):gsub('[%c]',' ') end
    local function fit(s,n)
        s=clean(s)
        if #s>n then s=s:sub(1,n-3)..'...' end
        return s..string.rep(' ',n-#s)
    end
    local function screen()
        local s=windower.get_windower_settings and windower.get_windower_settings() or {}
        return tonumber(s.ui_x_res) or 1024,tonumber(s.ui_y_res) or 768
    end
    local function position()
        local sw,sh=screen()
        x=math.max(4,math.min(x,sw-width-4))
        y=math.max(4,math.min(y,sh-height-4))
        for _,r in ipairs(widgets) do if r.active then r.t:pos(x+r.dx,y+r.dy) end end
    end
    local function allocate(i)
        if widgets[i] then return widgets[i] end
        local t=texts.new(' ',{pos={x=x,y=y},text={font='Consolas',size=11,red=224,green=233,blue=243},
            bg={visible=true,alpha=235,red=22,green=34,blue=48},flags={draggable=false},padding=3})
        local r={t=t};widgets[i]=r
        return r
    end
    local function item(label,n,style,id,action)
        return {label=fit(label,n),style=style,id=id,action=action}
    end
    local function line(label,style,id,action)
        groups[#groups+1]={item(label,expanded and cols or #clean(label),style or 'normal',id,action)}
    end
    local function cells(...)
        groups[#groups+1]={...}
    end
    local function redraw()
        -- Reuse the same text objects and leave unchanged labels untouched.
        local i,dy,maxWidth=0,0,0
        for _,group in ipairs(groups) do
            local dx,rowHeight=0,0
            for _,spec in ipairs(group) do
                i=i+1
                local r=allocate(i)
                r.active=true;r.dx=dx;r.dy=dy
                r.id,r.action=spec.id,spec.action
                if r.label~=spec.label then r.t:text(spec.label);r.label=spec.label end
                if r.style~=spec.style then
                    local c=colors[spec.style]
                    r.t:color(c[1],c[2],c[3]);r.t:bg_color(c[4],c[5],c[6]);r.style=spec.style
                end
                r.t:show()
                local w,h=r.t:extents()
                if type(w)~='number' or w<=0 then w=#spec.label*8+6 end
                if type(h)~='number' or h<=0 then h=22 end
                dx=dx+w+2;rowHeight=math.max(rowHeight,h)
            end
            maxWidth=math.max(maxWidth,dx-2)
            dy=dy+rowHeight+2
        end
        for j=i+1,#widgets do
            local r=widgets[j];r.active=false;r.id=nil;r.action=nil;r.t:hide()
        end
        width,height=maxWidth,math.max(1,dy-2)
        position()
    end
    local function run(cmd,arg)
        -- Invoke the existing command handler directly. Mark names never
        -- become a shell command or a new Windower command string.
        return function() api.command(cmd,arg) end
    end
    local function button(label,n,id,action,enabled,style)
        return item(label,n,enabled and (style or 'action') or 'muted',enabled and id or nil,enabled and action or nil)
    end
    local function markView(state,marks)
        local total=math.max(1,math.ceil(#marks/perPage))
        page=math.max(1,math.min(page,total))
        local chosen
        for _,m in ipairs(marks) do if m.name:lower()==selected then chosen=m;break end end
        if not chosen then selected=nil end
        line(('Saved destinations (%d)'):format(#marks),'title')
        if #marks==0 then
            line('No saved marks.','muted')
            line('Save one with //pn mark <name>','muted')
        else
            for i=(page-1)*perPage+1,math.min(page*perPage,#marks) do
                local m=marks[i];local key=m.name:lower()
                local label=(key==selected and '> ' or '  ')..fit(m.name,24)..' '..fit(api.zoneName(m.zone),17)
                line(label,key==selected and 'selected' or 'normal','mark:'..key,function() selected=key end)
            end
            cells(button(' < Previous ',14,'previous',function()page=page-1 end,page>1),
                item((' %d / %d '):format(page,total),13,'muted'),
                button(' Next > ',15,'next',function()page=page+1 end,page<total))
            if chosen then
                line('Selected: '..chosen.name,'title')
                line(('Zone %d | %s | Map %s'):format(chosen.zone,api.zoneName(chosen.zone),tostring(chosen.mapid or '?')))
                line(('X %.2f   Y %.2f   Z %.2f'):format(chosen.x,chosen.y,chosen.z))
                cells(button(' Preview route ',22,'preview:'..selected,run('route',chosen.name),not state.busy),
                    button(' Visit mark ',22,'visit:'..selected,run('visit',chosen.name),not state.busy,'good'))
            else
                line('Select a mark to preview or visit.','muted')
            end
        end
        if state.mark then
            line('Session mark: '..api.zoneName(state.mark.zone),'title')
            line(('X %.2f   Y %.2f   Z %.2f'):format(state.mark.x,state.mark.y,state.mark.z))
            cells(button(' Preview return ',22,'session-preview',run('route'),not state.busy),
                button(' Return ',22,'session-return',run('return'),not state.busy,'good'))
        end
        if state.busy then line('Navigation active. Stop before a new visit.','muted') end
    end
    local function build(state,marks)
        groups={}
        if hidden then return end
        if not expanded then
            line(state.busy and ' [PN *] ' or ' [PN] ','title','title')
            return
        end
        line('PlayerNav  '..api.version..'  [Minimize]','title','title')
        local tabs={}
        for _,name in ipairs({'Marks','Travel','Journey','Settings'}) do
            local value=name
            tabs[#tabs+1]=item(' '..name..' ',10,tab==name and 'selected' or 'action','tab:'..name,
                function()tab=value end)
        end
        groups[#groups+1]=tabs
        if tab=='Marks' then markView(state,marks)
        elseif tab=='Travel' then
            line('Current area','title')
            line(api.zoneName(state.zone)..' | Zone '..tostring(state.zone or '?'))
            line(state.cache or 'No mesh selected.','muted')
            line('Walking travel','title')
            line('//pn route <zone ID or name>','muted')
            line('//pn travel <zone ID or name>','muted')
            line('Choose saved destinations in Marks.','muted')
            line('[ Status in chat ]','action','status',run('status'))
        elseif tab=='Journey' then
            line(state.busy and 'Navigation active' or 'Idle','title')
            line(state.status or 'No journey running.')
            if state.stage then line('Stage: '..state.stage,'muted') end
            if state.remaining then line(('Remaining route points: %d'):format(state.remaining)) end
            line(state.cache or 'No mesh selected.','muted')
            line(state.logging and 'Journey logging: On' or 'Journey logging: Off')
            line('[ Show latest log path ]','action','log-last',run('log','last'))
            line('[ Stop navigation ]',state.busy and 'stop' or 'muted',state.busy and 'stop' or nil,
                state.busy and run('stop') or nil)
        else
            line('Journey recording','title')
            line(state.logging and 'Logging is enabled.' or 'Logging is disabled.')
            cells(button(' Enable logging ',22,'log-on',run('log','on'),not state.busy and not state.logging),
                button(' Disable logging ',22,'log-off',run('log','off'),not state.busy and state.logging))
            if state.busy then line('Finish the journey before changing logging.','muted') end
            line('Drag the title bar to move this panel.','muted')
            line('[ Hide panel ]','action','hide',function()hidden=true;expanded=false end)
            line('Reopen with //pn gui','muted')
        end
    end
    local function refresh(force)
        if hidden then
            if signature~='hidden' then groups={};redraw();signature='hidden' end
            return
        end
        local state=api.state()
        local marks=expanded and tab=='Marks' and api.marks() or {}
        build(state,marks)
        local sig={tostring(expanded),tab,tostring(page),selected or ''}
        for _,group in ipairs(groups) do
            for _,spec in ipairs(group) do
                sig[#sig+1]=spec.label;sig[#sig+1]=spec.style;sig[#sig+1]=spec.id or ''
            end
        end
        local sw,sh=screen();sig[#sig+1]=sw;sig[#sig+1]=sh
        sig=table.concat(sig,'\n')
        if force or sig~=signature then signature=sig;redraw() end
    end
    local function open()
        hidden=false;expanded=true;press=nil;refresh(true)
    end
    local function hide()
        hidden=true;expanded=false;press=nil;refresh(true)
    end
    local function toggle()
        if hidden or not expanded then return open() end
        expanded=false;press=nil;refresh(true)
    end
    local function mouse(kind,mx,my,delta,blocked)
        if kind==2 and press then
            local p=press;press=nil
            if p.moved then savePosition();return true end
            if blocked or not p.row.active or p.row.id~=p.id or not p.row.t:hover(mx,my) then return true end
            if p.id=='title' then toggle()
            elseif p.row.action then p.row.action();refresh(true) end
            return true
        end
        if kind==0 and press and press.id=='title' then
            if math.abs(mx-press.mx)+math.abs(my-press.my)>4 then press.moved=true end
            if press.moved then x,y=mx-press.dx,my-press.dy;position() end
            return true
        end
        if kind~=1 or hidden or blocked then return end
        for _,r in ipairs(widgets) do
            if r.active and r.t:hover(mx,my) then
                -- Block clicks on the panel itself, including disabled actions.
                press={row=r,id=r.id,mx=mx,my=my,dx=mx-x,dy=my-y}
                return true
            end
        end
    end
    local M={mouse=mouse,toggle=toggle,open=open,hide=hide}
    function M.tick()
        local now=clock()
        if now>=nextTick then nextTick=now+.5;refresh(false) end
    end
    function M.destroy()
        press=nil;hidden=true
        for _,r in ipairs(widgets) do r.t:destroy() end
        widgets={}
    end
    local ok,err=pcall(refresh,true)
    if not ok then pcall(M.destroy);error(err,0) end
    return M
end
