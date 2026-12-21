local History=dofile('modules/route_history.lua')
local dir=os.tmpname();os.remove(dir)
assert(os.execute('mkdir "'..dir..'"'))
dir=dir..'/'
local h=History.open(dir,function()return true end)
local payload={id=1,mapRevision=2,index=1,destination={name='Church',zone=231},remaining=40,eta=12,
    legs={{zone=231,distance=40,map={width=2,height=2,pixels=string.char(0,1,2,255),points={{x=0,y=0,z=0},{x=10,y=3,z=0}}}}}}
assert(h.retain(2))
local a=assert(h.save(payload))
local b=assert(h.save(payload))
local c=assert(h.save(payload))
assert(not h.load(a))
local v=assert(h.load(c));assert(v.legs[1].map.pixels==payload.legs[1].map.pixels and v.preview and not v.active and not v.previewReady)
local path=assert(h.imageTarget(c,'game-atlas'))
local f=assert(io.open(path,'wb'));f:write('BMtest');f:close()
h.saveImage(c,'game-atlas',{mode='game-atlas',width=512,height=256,generation=1,boxes={}})
h=History.open(dir,function()return true end)
assert(#h.list()==2 and h.load(b) and h.load(c))
assert(h.image(c,'game-atlas').path==path)
assert(not h.load('../index'))
assert(h.retain(1) and not h.load(b) and h.load(c))
assert(h.clear() and not h.load(c) and not io.open(path,'rb'))
-- A readable but structurally invalid archive must never reach the GUI.
payload.index=3
local bad=assert(h.save(payload));assert(not h.load(bad))
payload.index=1
local goodLeg=payload.legs[1]
payload.legs[1]='bad'
bad=assert(h.save(payload));assert(not h.load(bad))
payload.legs[1]=goodLeg
assert(h.clear())
assert(h.retain(0) and not h.save(payload))
h=History.open(dir,function()return true end)
local list,keep=h.list();assert(#list==0 and keep==0)
os.remove(dir..'index.pnh');os.remove(dir..'index.pnh.bak');os.remove(dir)
print('Route history: restart, binary tile integrity, image cache, retention, clear, disabled history OK')
