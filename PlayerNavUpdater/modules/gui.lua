return function(controller)
    local texts=require('texts')
    local rows={}
    local x,y=200,150
    local expanded,hidden=false,false
    local press
    local function row(r,g,b)
        local t=texts.new(' ',{pos={x=x,y=y},text={font='Consolas',size=11,red=r,green=g,blue=b},
            bg={visible=true,alpha=235,red=17,green=28,blue=43},flags={draggable=false},padding=3})
        local item={t=t}
        rows[#rows+1]=item
        return item
    end
    local title=row(128,212,255)
    local installed=row(224,233,243)
    local feature=row(249,205,133)
    local stable=row(171,219,255)
    local update=row(124,245,191)
    local check=row(176,215,254)
    local rollback=row(255,181,150)
    local confirm=row(124,245,191)
    local cancel=row(255,181,150)
    local status=row(224,233,243)

    local function position()
        local settings=windower.get_windower_settings and windower.get_windower_settings() or {}
        x=math.max(4,math.min(x,(settings.ui_x_res or 1024)-(expanded and 410 or 90)))
        y=math.max(4,math.min(y,(settings.ui_y_res or 768)-(expanded and 235 or 32)))
        for _,r in ipairs(rows) do if r.active then r.t:pos(x,y+r.offset) end end
    end
    local function refresh()
        local state=controller.state()
        local pending=controller.pending()
        local offset=0
        local function show(r,label,action)
            r.active=true
            r.offset=offset
            r.action=action
            r.t:text(expanded and (' %-41s '):format(label) or label)
            r.t:show()
            offset=offset+26
        end
        for _,r in ipairs(rows) do r.active=false; r.t:hide() end
        if hidden then return end
        if not expanded then
            show(title,state.busy and ' [PNU ...] ' or ' [PNU] ')
        else
            show(title,'PlayerNav Updater       [ Minimize ]')
            show(installed,'Installed  '..controller.summary():sub(1,30))
            if state.busy then
                show(update,'Working... Please wait.')
            elseif pending then
                show(confirm,'[ Confirm '..pending..' ]','confirm')
                show(cancel,'[ Cancel ]','cancel')
            else
                show(feature,(state.selected=='Feature-Testing' and '(*) ' or '( ) ')..'Feature-Testing','Feature-Testing')
                show(stable,(state.selected=='Stable' and '(*) ' or '( ) ')..'Stable','Stable')
                show(update,controller.direct() and '[ Update now ]' or '[ Update... ]','update')
                show(check,'[ Check connection ]','check')
                if state.installation.rollback then show(rollback,'[ Rollback... ]','rollback')
                else show(rollback,'Rollback unavailable') end
            end
            local s=state.status:gsub('[%c]',' ')
            if #s>41 then s=s:sub(1,38)..'...' end
            show(status,s)
        end
        position()
    end
    local function toggle()
        press=nil
        hidden=false
        expanded=not expanded
        controller.refresh()
        refresh()
    end
    local function mouse(kind,mx,my,delta,blocked)
        if kind==2 and press then
            local p=press
            press=nil
            if blocked or p.moved or not p.row.active or p.row.action~=p.action or
               not p.row.t:hover(mx,my) then return true end
            if p.row==title then toggle()
            elseif p.action then
                if p.action=='Feature-Testing' or p.action=='Stable' then controller.select(p.action)
                else controller.action(p.action,true) end
                refresh()
            end
            return true
        end
        if kind==0 and press and press.row==title then
            if math.abs(mx-press.mx)+math.abs(my-press.my)>4 then press.moved=true end
            if press.moved then x,y=mx-press.dx,my-press.dy; position() end
            return true
        end
        if hidden or blocked or kind~=1 then return end
        for _,r in ipairs(rows) do
            if r.active and r.t:hover(mx,my) then
                press={row=r,action=r.action,mx=mx,my=my,dx=mx-x,dy=my-y}
                return true
            end
        end
    end
    refresh()
    return {toggle=toggle,refresh=refresh,mouse=mouse,
        hide=function() hidden=true; expanded=false; press=nil; refresh() end,
        destroy=function() for _,r in ipairs(rows) do r.t:destroy() end end}
end
