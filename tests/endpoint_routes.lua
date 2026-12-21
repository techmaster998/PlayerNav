local endpoint=dofile('modules/endpoint_routes.lua')
local nav=dofile('modules/pnav.lua')
local hash=dofile('modules/gate_routes.lua').fingerprint
local no=function()end
local function hex(s)return(s:gsub('..',function(x)return string.char(tonumber(x,16))end))end
local function u16(n)return string.char(n%256,math.floor(n/256)%256)end
local function u32(n)return u16(n%65536)..u16(math.floor(n/65536))end
local f={[0]='\0\0\0\0',[8]='\0\0\0\65',[2]='\0\0\0\64',[1]='\0\0\128\63'}
local function F(x)return assert(f[x])end
local raw=hex('504e415602000300010000000000000000000000000000000041000000000000000000000000000000410000000003000001000200ffffffffffff04000300000000000000000000000000000000410000000000000000000000000000004100000000000000400000004000000040000103010203020003')
local compressed={hex('504e433178000000780000003400008016094f5fab504e415602000300010001001f411000018103000001000200ff01003f04000335001100010015400400800103010203020003'),
hex('504e433178000000780000002900000016094f5f0bf0730c63626066606440038ed8f8cc0c40854c0cffc18005c42542131038c0312333231333d04200')}
local function n(s,i)local a,b,c,d=s:byte(i,i+3);return a+b*256+c*65536+d*16777216 end
local prefix=os.tmpname();os.remove(prefix)
local path=prefix..'.pnav'
local function write(path,data)local w=assert(io.open(path,'wb'));assert(w:write(data));w:close()end
local h=hash(raw,no)
local origin={x=1,y=1,z=1}
local target={x=2,y=2,z=2}
for _,bytes in ipairs(compressed) do
    write(path,bytes)
    local sig=#raw
    for _,i in ipairs({9,13,17}) do sig=(sig*31+n(bytes,i))%2147483647 end
    local key=2147483648
    write(prefix..'.pne','PNE1'..u32(h)..u32(#bytes)..u32(sig)..u32(1)..u32(1)..u32(#raw)..
        u32(key)..u32(40)..u32(1)..u16(0)..F(0)..F(8)..F(0)..F(8)..u32(59))
    write(prefix..'-c1.pnt','PNT1'..u32(h)..u32(1)..u32(1)..F(1)..F(1)..F(1)..u16(0)..F(0)..F(0)..F(0))
    local index=assert(endpoint.open(prefix,path,h,target,no),'exact compressed endpoint lookup')
    local route=assert(endpoint.path(index,'c1',origin,no),'gate tree path')
    local g=assert(nav.load(path,no))
    assert(route.deferred and #route.route==1 and route.distance==math.sqrt(2))
    assert(nav.cached_plan(g,0,0,target,route,no),'live route validation')
    assert(not endpoint.open(prefix,path,h,{x=2,y=2,z=10},no),'wrong floor accepted')
    assert(not endpoint.open(prefix,path,h+1,target,no),'wrong fingerprint accepted')
    assert(not endpoint.path(index,'c2',origin,no),'unknown entry accepted')
    assert(not endpoint.path(index,'c1',{x=1,y=1,z=10},no),'wrong arrival floor accepted')
    write(prefix..'-c1.pnt','PNT1'..u32(h)..u32(1)..u32(1)..F(1)..F(1)..F(1)..u16(65535)..F(0)..F(0)..F(0))
    assert(endpoint.path(index,'c1',origin,no)==false,'unreachable tree accepted')
    write(path,bytes:sub(1,16)..string.char((bytes:byte(17)+1)%256)..bytes:sub(18))
    assert(not endpoint.open(prefix,path,h,target,no),'changed block identity accepted')
end
for _,suffix in ipairs({'.pnav','.pne','-c1.pnt'})do os.remove(prefix..suffix)end
print('Fast endpoint lookup: independent compressed blocks, exact floor, gate tree, live validation and stale fallback OK')
