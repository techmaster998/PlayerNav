-- Independent zlib/liblz4 vectors of a valid v2 hill; both decode to the exact
-- legacy mesh and are accepted by the unmodified geometry parser.
local codec=dofile('modules/pnav_codec.lua')
local nav=dofile('modules/pnav.lua')
local function hex(s) return (s:gsub('..',function(h)return string.char(tonumber(h,16))end)) end
local raw=hex('504e415602000300010000000000000000000000000000000041000000000000000000000000000000410000000003000001000200ffffffffffff04000300000000000000000000000000000000410000000000000000000000000000004100000000000000400000004000000040000103010203020003')
local fast=hex('504e433178000000780000003400008016094f5fab504e415602000300010001001f411000018103000001000200ff01003f04000335001100010015400400800103010203020003')
local compact=hex('504e433178000000780000002900000016094f5f0bf0730c63626066606440038ed8f8cc0c40854c0cffc18005c42542131038c0312333231333d04200')
local dynamic=hex('504e43318c1300008c1300001c000000faf6b0c0edc1310d00000803306d3340b8e65f0a2af8daeea40100000000de1d')
assert(codec.decode(dynamic)=='PNAV'..string.rep('A',5000))
local path=os.tmpname()
for _,data in ipairs({raw,fast,compact}) do
    assert(codec.decode(data)==raw)
    local f=assert(io.open(path,'wb'));f:write(data);f:close()
    local g=nav.load(path,function()end)
    assert(g.data==raw and g.version==2 and nav.inside(g,0,{x=2,y=2,z=2}))
end
-- Cache is keyed by exact encoded data; malformed replacements cannot
-- accidentally reuse a previous good payload or indexed mesh.
local a=assert(nav.load(path,function()end))
local b=assert(nav.load(path,function()end));assert(a==b)
local f=assert(io.open(path,'wb'));f:write(compact:sub(1,-2));f:close()
assert(not pcall(nav.load,path,function()end))
f=assert(io.open(path,'wb'));f:write(fast);f:close()
assert(nav.load(path,function()end).data==raw)
nav.clear_cache()
os.remove(path)
for _,data in ipairs({fast,compact,dynamic}) do
    assert(not pcall(codec.decode,data:sub(1,-2)))
    assert(not pcall(codec.decode,data..'x'))
    assert(not pcall(codec.decode,data:sub(1,16)..string.char((data:byte(17)+1)%256)..data:sub(18)))
end
local function u32(n)
    return string.char(n%256,math.floor(n/256)%256,math.floor(n/65536)%256,math.floor(n/16777216)%256)
end
local function adler(data)
    local a,b=1,0
    for i=1,#data do a=(a+data:byte(i))%65521;b=(b+a)%65521 end
    return b*65536+a
end
local p1='PNAV'..string.rep('q',65532)
local p2='last block'
local function stored(s)return u32(#s)..u32(#s)..u32(adler(s))..s end
assert(codec.decode('PNC1'..u32(#p1+#p2)..stored(p1)..stored(p2))==p1..p2)
assert(not pcall(codec.decode,'PNC1'..u32(64000001)..stored(p1)))
assert(not pcall(codec.decode,'PNC1'..u32(#p1+#p2)..stored(p2)..stored(p1)))
-- Cancellation must propagate through cooperatively sliced decompression.
local worker=coroutine.create(function()return codec.decode(dynamic,function()coroutine.yield()end)end)
local count=0
while coroutine.status(worker)~='dead' do
    local ok,result=coroutine.resume(worker);assert(ok,result);count=count+1
    if coroutine.status(worker)=='dead' then assert(result=='PNAV'..string.rep('A',5000)) end
end
assert(count>1)
print('PNC1 codec, exact geometry, checksums, bounds and cooperative loading passed')

-- Large staged reads close the handle at every chunk boundary and resume
-- into the same lossless decoder. No dependency on a new file format.
local payload=p1:rep(5)..p2
local large='PNC1'..u32(#payload)..stored(p1):rep(5)..stored(p2)
local f=assert(io.open(path,'wb'));f:write(large);f:close()
local stages={}
local worker=coroutine.create(function()
    return codec.read(path,function()coroutine.yield()end,function(name)stages[#stages+1]=name end)
end)
local ok,value=coroutine.resume(worker);assert(ok,value)
-- A file changed during the sliced read may not enter the mesh cache.
local f=assert(io.open(path,'ab'));f:write('!');f:close()
assert(not coroutine.resume(worker))
f=assert(io.open(path,'wb'));f:write(large);f:close()
worker=coroutine.create(function()
    return codec.read(path,function()coroutine.yield()end,function(name)stages[#stages+1]=name end)
end)
while coroutine.status(worker)~='dead' do
    local ok,result=coroutine.resume(worker);assert(ok,result)
    if coroutine.status(worker)=='dead' then assert(result==payload)end
end
assert(stages[1]=='read' and stages[#stages-1]=='decode' and stages[#stages]=='decode-cold')
os.remove(path)
print('Chunked staged mesh reads and size-change detection passed')
