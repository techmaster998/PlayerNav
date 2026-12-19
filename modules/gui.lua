-- Windower text-based panel for PlayerNav. UI state is separate from navigation.
return function(api,clock,path)
    local texts=require('texts')
    local Editor=assert(loadfile(windower.addon_path..'modules/name_editor.lua'))()
    local widgets,groups={},{}
    local x,y=24,150
    local expanded,hidden=false,false
    local tab,page,selected='Marks',1,nil
    local press,nextTick,signature=nil,0,nil
    local modal,notice,captured=nil,nil,{}
    local width,height=80,22
    local cols,perPage=46,6
    local defaultSize,minSize,maxSize=18,10,32
    local requestedSize,fontSize=defaultSize,defaultSize
    local scrollOffset,scrollLast,scrollCount=1,0,0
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
        local px,py,ps=line:match('^(%-?%d+)\t(%-?%d+)\t(%d+)$')
        if not px then px,py=line:match('^(%-?%d+)\t(%-?%d+)$') end
        px,py,ps=tonumber(px),tonumber(py),tonumber(ps)
        if px and py and math.abs(px)<10000 and math.abs(py)<10000 then x,y=px,py end
        if ps and ps>=minSize and ps<=maxSize then requestedSize=ps;fontSize=ps end
    end
    local function savePosition()
        local f=io.open(path,'w')
        if f then f:write(('%d\t%d\t%d\n'):format(math.floor(x),math.floor(y),requestedSize));f:close() end
    end
    local function changeSize(n)
        requestedSize=math.max(minSize,math.min(maxSize,n))
        scrollOffset=1
        savePosition()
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
        local t=texts.new(' ',{pos={x=x,y=y},text={font='Consolas',size=fontSize,red=224,green=233,blue=243},
            bg={visible=true,alpha=235,red=22,green=34,blue=48},flags={draggable=false},padding=math.max(3,math.floor(fontSize/5))})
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
        -- Measure real Windower text extents at the requested font size.
        -- Keep the title/tabs accessible, even on small game resolutions.
        local sw,sh=screen()
        local used=0
        local function measure(group)
            local row={items={},w=0,h=0}
            for _,spec in ipairs(group) do
                used=used+1
                local r=allocate(used)
                r.id,r.action=spec.id,spec.action
                if r.fontSize~=fontSize then
                    r.t:size(fontSize);r.t:pad(math.max(3,math.floor(fontSize/5)))
                    r.fontSize=fontSize
                end
                if r.label~=spec.label then r.t:text(spec.label);r.label=spec.label end
                if r.style~=spec.style then
                    local c=colors[spec.style]
                    r.t:color(c[1],c[2],c[3]);r.t:bg_color(c[4],c[5],c[6]);r.style=spec.style
                end
                r.t:show()
                local w,h=r.t:extents()
                if type(w)~='number' or w<=0 then w=#spec.label*fontSize*.8+6 end
                if type(h)~='number' or h<=0 then h=fontSize*1.6+6 end
                row.items[#row.items+1]={widget=r,dx=row.w}
                row.w=row.w+w+2;row.h=math.max(row.h,h)
            end
            row.w=math.max(0,row.w-2)
            return row
        end
        local rows,totalHeight,maxWidth
        fontSize=requestedSize
        repeat
            used=0;rows={};totalHeight,maxWidth=0,0
            for _,group in ipairs(groups) do
                local row=measure(group)
                rows[#rows+1]=row
                totalHeight=totalHeight+row.h+2;maxWidth=math.max(maxWidth,row.w)
            end
            if maxWidth<=sw-8 or fontSize<=minSize then break end
            fontSize=math.max(minSize,math.min(fontSize-1,math.floor(fontSize*(sw-8)/maxWidth)))
        until false
        local fixed=expanded and (modal and 1 or 2) or 1
        local visible={}
        if #rows>fixed and totalHeight>sh-8 then
            local fixedHeight=0
            for i=1,fixed do visible[#visible+1]=rows[i];fixedHeight=fixedHeight+rows[i].h+2 end
            scrollCount=#rows-fixed
            scrollOffset=math.max(1,math.min(scrollOffset,scrollCount))
            local function footerItem(label,n,id,action,enabled)
                return item(label,n,enabled and 'action' or 'muted',enabled and id or nil,enabled and action or nil)
            end
            -- Measure a footer before reserving space for the visible body.
            local footerIndex=used
            local footer=measure({item('  Up  ',12,'muted'),item(' ',18,'muted'),item(' Down  ',12,'muted')})
            local available=math.max(1,sh-8-fixedHeight-footer.h-2)
            local usedHeight=0
            scrollLast=scrollOffset-1
            for i=scrollOffset,scrollCount do
                local row=rows[fixed+i]
                if usedHeight+row.h+2>available and scrollLast>=scrollOffset then break end
                visible[#visible+1]=row
                usedHeight=usedHeight+row.h+2;scrollLast=i
            end
            -- Keep body navigation on screen. Scrolling is separate from
            -- the named-mark page controls.
            local stride=math.max(1,scrollLast-scrollOffset)
            used=footerIndex
            footer=measure({
                footerItem(' ^ Up ',12,'scroll-up',function()scrollOffset=math.max(1,scrollOffset-stride)end,scrollOffset>1),
                item((' %d-%d / %d '):format(scrollOffset,scrollLast,scrollCount),18,'muted'),
                footerItem(' Down v ',12,'scroll-down',function()scrollOffset=math.min(scrollCount,scrollOffset+stride)end,scrollLast<scrollCount)
            })
            visible[#visible+1]=footer
        else
            visible=rows;scrollOffset=1;scrollLast=0;scrollCount=0
        end
        for _,r in ipairs(widgets) do r.active=false;r.t:hide() end
        local dy=0
        maxWidth=0
        for _,row in ipairs(visible) do
            for _,cell in ipairs(row.items) do
                local r=cell.widget
                r.active=true;r.dx=cell.dx;r.dy=dy;r.t:show()
            end
            dy=dy+row.h+2;maxWidth=math.max(maxWidth,row.w)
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
    local function inputAvailable()
        if windower.has_focus and not windower.has_focus() then return nil,'Focus FFXI before editing.' end
        if windower.chat and windower.chat.is_open and windower.chat.is_open() then
            return nil,'Close the game chat box before editing.'
        end
        return true
    end
    local function sameMark(a,b)
        return a and b and a.name==b.name and a.zone==b.zone and
            a.x==b.x and a.y==b.y and a.z==b.z and a.mapid==b.mapid
    end
    local function startEdit(kind,mark)
        local state=api.state()
        if state.busy then notice='Stop navigation before editing marks.';return end
        if not state.zone or state.zone==0 then notice='Wait for a valid zone.';return end
        local ok,why=inputAvailable()
        if not ok then notice=why;return end
        notice=nil;scrollOffset=1
        modal={kind=kind,mark=mark,zone=state.zone}
        if kind~='delete' then modal.editor=Editor.new(kind=='rename' and mark.name or '') end
    end
    local function cancelEdit()
        modal=nil;notice=nil;scrollOffset=1
    end
    local function commitEdit()
        if not modal then return end
        local state=api.state()
        if state.busy or state.zone~=modal.zone then cancelEdit();notice='Edit cancelled because state changed.';return end
        local ok,why=inputAvailable()
        if not ok then cancelEdit();notice=why;return end
        if modal.mark and not sameMark(modal.mark,api.getMark(modal.mark.name)) then
            cancelEdit();notice='The mark changed. Select it again.';return
        end
        local name=modal.editor and modal.editor.value():match('^%s*(.-)%s*$')
        if modal.kind=='create' then ok,why=api.edit('create',name)
        elseif modal.kind=='rename' then ok,why=api.edit('rename',modal.mark.name,name)
        else ok,why=api.edit('delete',modal.mark.name) end
        if not ok then modal.error=why or 'Could not change mark.';return end
        local kind=modal.kind
        cancelEdit()
        if kind=='delete' then selected=nil;notice='Mark deleted.'
        else
            selected=name:lower()
            notice=kind=='create' and 'Mark saved.' or 'Mark renamed.'
            for i,m in ipairs(api.marks()) do
                if m.name:lower()==selected then page=math.ceil(i/perPage);break end
            end
        end
    end
    local function displayName(name)
        for i=1,#name,cols do line(name:sub(i,i+cols-1)) end
    end
    local function modalView()
        if modal.kind=='delete' then
            line('Delete saved mark?','title')
            displayName(modal.mark.name)
            line(api.zoneName(modal.mark.zone)..' | Zone '..modal.mark.zone,'muted')
            line(('X %.2f   Y %.2f   Z %.2f'):format(modal.mark.x,modal.mark.y,modal.mark.z))
            line('This removes the saved destination.','muted')
            cells(button(' Confirm delete ',22,'confirm-delete',commitEdit,true,'stop'),
                button(' Cancel ',22,'cancel-edit',cancelEdit,true))
        else
            line(modal.kind=='create' and 'New mark at current position' or 'Rename saved mark','title')
            if modal.kind=='rename' then line('Current name','muted');displayName(modal.mark.name) end
            local text,all=modal.editor.view(cols-2)
            line(all and 'Name selected (type to replace)' or 'Name (type here)','muted')
            line(' '..text,all and 'selected' or 'action')
            line('Letters, numbers, spaces, - and _','muted')
            line('Enter: save  Esc: cancel  Ctrl+A: select all','muted')
            cells(button(' Save ',22,'save-edit',commitEdit,true,'good'),
                button(' Cancel ',22,'cancel-edit',cancelEdit,true))
        end
        if modal.error then line(modal.error,'stop') end
    end
    local function markView(state,marks)
        local total=math.max(1,math.ceil(#marks/perPage))
        page=math.max(1,math.min(page,total))
        local chosen
        for _,m in ipairs(marks) do if m.name:lower()==selected then chosen=m;break end end
        if not chosen then selected=nil end
        line(('Saved destinations (%d)'):format(#marks),'title')
        line('[ New mark ]',state.busy and 'muted' or 'good',not state.busy and 'new-mark' or nil,
            not state.busy and function()startEdit('create')end or nil)
        if notice then line(notice,'muted') end
        if #marks==0 then
            line('No saved marks.','muted')
            line('Choose New mark to save your location.','muted')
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
                cells(button(' Rename ',22,'rename:'..selected,function()startEdit('rename',chosen)end,not state.busy),
                    button(' Delete ',22,'delete:'..selected,function()startEdit('delete',chosen)end,not state.busy,'stop'))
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
        if state.busy then line('Navigation active. Stop before changes.','muted') end
    end
    local function build(state,marks)
        groups={}
        if hidden then return end
        if not expanded then
            line(state.busy and ' [PN *] ' or ' [PN] ','title','title')
            return
        end
        cells(item('PlayerNav '..api.version..' [Minimize]',36,'title','title'),
            button(' - ',5,'size-down',function()changeSize(requestedSize-2)end,requestedSize>minSize),
            button(' + ',5,'size-up',function()changeSize(requestedSize+2)end,requestedSize<maxSize))
        if modal then return modalView() end
        local tabs={}
        for _,name in ipairs({'Marks','Travel','Journey','Settings'}) do
            local value=name
            tabs[#tabs+1]=item(' '..name..' ',10,tab==name and 'selected' or 'action','tab:'..name,
                function()tab=value;scrollOffset=1 end)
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
            line(('GUI size: %d pt'):format(requestedSize),'title')
            if fontSize<requestedSize then line('Fitted to current window: '..fontSize..' pt','muted') end
            cells(button(' Smaller ',22,'settings-size-down',function()changeSize(requestedSize-2)end,requestedSize>minSize),
                button(' Larger ',22,'settings-size-up',function()changeSize(requestedSize+2)end,requestedSize<maxSize,'good'))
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
        if modal then
            local ok,why=inputAvailable()
            if state.busy or state.zone~=modal.zone or not ok then
                cancelEdit();notice=why or 'Edit cancelled because state changed.'
            end
        end
        local marks=expanded and tab=='Marks' and api.marks() or {}
        local _,sh=screen()
        local newPerPage=math.max(1,math.min(6,math.floor((sh-8)/(requestedSize*1.6+8))-12))
        if newPerPage~=perPage then
            local anchor=(page-1)*perPage+1
            perPage=newPerPage;page=math.ceil(anchor/perPage)
            if selected then for i,m in ipairs(marks) do
                if m.name:lower()==selected then page=math.ceil(i/perPage);break end
            end end
        end
        build(state,marks)
        local sig={tostring(expanded),tab,tostring(page),selected or '',tostring(requestedSize),tostring(scrollOffset)}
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
        hidden=false;expanded=true;press=nil;scrollOffset=1;refresh(true)
    end
    local function hide()
        cancelEdit();hidden=true;expanded=false;press=nil;refresh(true)
    end
    local function toggle()
        if hidden or not expanded then return open() end
        cancelEdit();expanded=false;press=nil;refresh(true)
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
        if kind==10 and not hidden and expanded and not blocked and scrollCount>0 and
            mx>=x and mx<=x+width and my>=y and my<=y+height then
            if delta and delta>0 then scrollOffset=math.max(1,scrollOffset-2)
            elseif delta and delta<0 and scrollLast<scrollCount then scrollOffset=math.min(scrollCount,scrollOffset+2) end
            refresh(true);return true
        end
        if kind~=1 or hidden or blocked then return end
        for _,r in ipairs(widgets) do
            if r.active and r.t:hover(mx,my) then
                -- Block clicks on the panel itself, including disabled actions.
                press={row=r,id=r.id,mx=mx,my=my,dx=mx-x,dy=my-y}
                return true
            end
        end
        -- Clicking outside an edit dialog releases focus immediately.
        if modal then cancelEdit();refresh(true) end
    end
    local function keyboard(dik,pressed,flags,blocked)
        if not pressed then
            local was=captured[dik];captured[dik]=nil
            if modal and modal.editor then modal.editor.key(dik,false) end
            return was or nil
        end
        if blocked then return end
        if not modal or not expanded or hidden then captured[dik]=nil;return end
        local state=api.state()
        local ok,why=inputAvailable()
        if not ok or state.busy or state.zone~=modal.zone then
            cancelEdit();notice=why or 'Edit cancelled because state changed.';refresh(true);return
        end
        -- Leave operating system shortcuts alone. An explicit Alt/Win press
        -- cancels the dialog and releases the keyboard.
        if dik==56 or dik==184 or dik==219 or dik==220 then cancelEdit();refresh(true);return end
        if modal.kind=='delete' then
            if dik==1 then captured[dik]=true;cancelEdit();refresh(true);return true end
            return
        end
        captured[dik]=true
        local action,err=modal.editor.key(dik,true,windower.get_from_clipboard)
        if action=='cancel' then cancelEdit()
        elseif action=='submit' then commitEdit()
        elseif modal then modal.error=err end
        refresh(true)
        return true
    end
    local M={mouse=mouse,keyboard=keyboard,toggle=toggle,open=open,hide=hide}
    function M.size(value)
        if value then
            local n=value=='reset' and defaultSize or tonumber(value)
            if not n or n%1~=0 or n<minSize or n>maxSize then
                return 'Use //pn gui size 10-32, or //pn gui size reset.'
            end
            changeSize(n);open()
        end
        return ('PlayerNav GUI size: %d pt%s.'):format(requestedSize,
            fontSize<requestedSize and (' (fitted to '..fontSize..' pt for the window)') or '')
    end
    function M.cancelEditor()
        if modal then cancelEdit();refresh(true) end
    end
    function M.tick()
        local now=clock()
        if now>=nextTick then nextTick=now+.5;refresh(false) end
    end
    function M.destroy()
        cancelEdit();press=nil;hidden=true;captured={}
        for _,r in ipairs(widgets) do r.t:destroy() end
        widgets={}
    end
    local ok,err=pcall(refresh,true)
    if not ok then pcall(M.destroy);error(err,0) end
    return M
end
