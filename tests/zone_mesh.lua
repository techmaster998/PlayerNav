-- Passing a fourth argument writes an optional mock map index for Manager tests.
local demo,tomb,city,out=arg[1],arg[2],arg[3],arg[4]
local original=io.open
local files={['data/Northern San d\'Oria - 231.pnav']=city,['data/231.pnav']=demo,['data/190.pnav']=tomb}
local reads=0
io.open=function(file,mode)
    if mode=='wb' then
        assert(file=="data/Northern San d'Oria - 231.pnav.maps" and out)
        return original(out,mode)
    end
    reads=reads+1
    if files[file] then return original(files[file],mode) end
end
local zone=231
windower={addon_path='',ffxi={get_info=function() return {zone=zone} end,get_map_data=function(x,y,z)
    assert(type(x)=='number' and type(y)=='number' and type(z)=='number')
    return x<0 and 1 or 2,0,0
end}}
local clock=0
local nav=dofile('modules/pnav.lua')
local cache=dofile('modules/zone_mesh.lua')(nav,{zones={[231]={en="Northern San d'Oria"}}},function()
    clock=clock+.0002;return clock
end)
local function pause() end
for i=1,200 do assert(not cache.tick(clock)) end
assert(cache.status()=="Loaded Northern San d'Oria - 231.pnav")
local n=reads
local mesh=cache.get(231,cache.file(231),pause)
assert(mesh.count==2180 and n==reads)
if out then assert(cache.index(mesh,cache.file(231),pause):find('Saved 2')) end
zone=190;cache.reset()
for i=1,200 do cache.tick(clock) end
assert(cache.status()=='Loaded 190.pnav')
assert(cache.get(190,cache.file(190),pause).count==4467)
zone=232;cache.reset();cache.tick(clock);assert(not cache.status())
files["data/Northern San d'Oria - 231.pnav"]=nil
assert(cache.file(231)=='data/231.pnav')
cache.reset();assert(not cache.status())
io.open=original
print('Zone and map lookup OK')
