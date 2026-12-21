local open=io.open
local files={['data/journey-index.txt']='6',['data/journey-6.tsv']='legacy'}
local function mock(path,mode)
    if mode=='r' and not files[path] then return end
    if mode=='w' then files[path]='' end
    return {read=function()return files[path] end,write=function(_,s) files[path]=files[path]..tostring(s);return true end,
        flush=function()end,close=function()return true end}
end
io.open=mock
local clock=0
local created=0
local J=dofile('modules/journey_log.lua').open('diagnostics/',function()return clock end,'data/',function(dir)
    assert(dir=='diagnostics/');created=created+1;return true
end)
assert(J.command('last')=='Journey log: data/journey-6.tsv')
assert(not J.start(1,{x=0,y=0,z=0},{x=1,y=1,z=0},'travel'))
clock=2;J.event('ROUTE_RECOVER','recovered')
J.performance(clock,.001,'planning');clock=2.02;J.performance(clock,.002,'planning')
clock=3;J.performance(clock,.0002,'following');J.finish('done')
assert(files['diagnostics/journey-1.tsv']:find('mode=planning frames=2 mean_callback_ms=1.500',1,true))
assert(files['diagnostics/journey-1.tsv']:find('mode=following frames=1',1,true))
assert(J.command('last')=='Journey log: diagnostics/journey-1.tsv')
assert(files['diagnostics/journey-1.tsv']:find('ROUTE_RECOVER',1,true))
assert(files['data/journey-6.tsv']=='legacy' and files['data/journey-index.txt']=='6')
assert(not J.start(1,{x=0,y=0,z=0},nil,'travel'));J.finish('done')
assert(created==2 and files['diagnostics/journey-index.txt']=='2')
local F=dofile('modules/journey_log.lua').open('missing/',function()return clock end,'data/',function()return false,'denied'end)
assert(F.start(1,{x=0,y=0,z=0},nil,'travel'):find('denied'))
assert(F.command('last')=='Journey log: data/journey-6.tsv')
-- Invalid rotation metadata must not prevent a new journey trace.
files['diagnostics/journey-index.txt']='1e999'
assert(not J.start(1,{x=0,y=0,z=0},nil,'travel'))
clock=10;J.sample(clock,{zone=1,phase='pnav'},{x=0,y=0,z=0})
clock=10.1;J.sample(clock,{zone=1,phase='pnav'},{x=100,y=0,z=0})
clock=10.2;J.sample(clock,{zone=1,phase='pnav'},{x=100.5,y=0,z=0})
J.finish('done')
assert(files['diagnostics/journey-index.txt']=='1')
assert(files['diagnostics/journey-1.tsv']:find('JOURNEY_METRICS\tsampled_distance=0.50',1,true))
io.open=open
print('Diagnostics folder rotation, legacy lookup, and creation error handling OK')
