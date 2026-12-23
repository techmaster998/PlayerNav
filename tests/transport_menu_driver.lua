local M=assert(loadfile('modules/transport_menu_driver.lua'))()
local function harness(kind,path,pay)
    local d=M.start(kind,path,pay,0)
    local keys,time,safe,auth={},0,true,nil
    local io={safe=function()return safe end,payment=function(d)return auth end,
        key=function(k) keys[#keys+1]=k;return true end}
    local function tick(n) for _=1,n do time=time+.5;M.tick(d,time,io) end end
    return d,keys,tick,function()return time end,function(v)auth=v end,function(v)safe=v end
end
-- HP: only chapter Enter before native ack; region/area/point via local keys.
local d,k,tick,now,auth,safe=harness('hp',{region=2,area=1,point=2},true)
tick(3);assert(#k==1 and d.stage=='chapter')
tick(3);assert(#k==1)
M.action(d,'chapter',true,now());tick(3);assert(#k==1)
M.reply(d,now());tick(20)
assert(table.concat(k,',')=='enter,down,down,enter,down,enter,down,down,enter')
assert(d.stage=='selection')
M.action(d,'select',true,now());tick(2);assert(#k==9)
M.reply(d,now());tick(2);assert(#k==9)
M.text(d,'quote',now());auth('gil');tick(5)
assert(k[10]=='up' and k[11]=='enter' and #k==11)
M.action(d,'confirm',true,now());tick(20);assert(#k==11 and d.stage=='done')
-- Wrong actual destination cancels all queued keys and any later payment.
d,k,tick,now,auth=harness('hp',{region=2,area=1,point=2},true)
tick(3);M.action(d,'chapter',true,now());M.reply(d,now());tick(5)
M.action(d,'select',false,now());M.reply(d,now());auth('gil');local count=#k
tick(20);assert(#k==count and d.stage=='stopped')
-- SG: intro and explanation must be observed, one chapter confirmation.
d,k,tick,now,auth=harness('sg',{region=2,area=1},true)
tick(4);assert(#k==0)
M.text(d,'intro',now());tick(8)
assert(table.concat(k,',')=='enter,down,enter' and d.stage=='chapter')
M.action(d,'chapter',true,now());M.reply(d,now());tick(2);assert(#k==3)
M.text(d,'explanation',now());tick(15)
assert(table.concat(k,',')=='enter,down,enter,enter,down,down,enter,down,enter' and d.stage=='selection')
M.action(d,'select',true,now());M.reply(d,now(),10);auth('tabs');tick(5)
assert(k[10]=='up' and k[11]=='enter' and #k==11 and d.sgTabs==10)
-- Losing focus or the verified event aborts immediately; stale keys never resume.
d,k,tick,now,auth,safe=harness('sg',nil,true)
tick(5);assert(#k==0);M.action(d,'select',true,now());M.reply(d,now(),10)
auth('gil');safe(false);tick(1);assert(#k==0 and d.stage=='stopped')
safe(true);tick(6);assert(#k==0)
-- Revoked balance/authorization before Enter stops spending.
d,k,tick,now,auth=harness('hp',nil,true)
M.action(d,'select',true,now());M.reply(d,now());auth('gil');tick(2)
assert(#k==1 and k[1]=='up')
auth(nil);tick(5);assert(#k==1 and d.stage=='stopped')
-- Manual payment opt-out, no later native input after selection.
d,k,tick,now,auth=harness('hp',nil,false)
M.action(d,'select',true,now());M.reply(d,now());auth('gil');tick(30)
assert(#k==0 and d.stage=='manual')
print('Native controller: HP, SG, gil/tabs, mismatches, fail-closed focus/event guard, opt-out and revoked authorization passed')
