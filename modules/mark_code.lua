-- Versioned, case-insensitive location tokens. No name or account data.
-- 100 bits: version(4), zone(12), xyz(20 each, signed centimetre-yalms),
-- map(10, 1023=unknown), checksum(14). No bit library or >53-bit arithmetic.
local M={}
local alphabet='0123456789ABCDEFGHJKMNPQRSTVWXYZ'
local function integer(n,lo,hi)
    return type(n)=='number' and n>=lo and n<=hi and n%1==0
end
local function quantize(n)
    if type(n)~='number' or not (n>=-5242.88 and n<=5242.87) then return end
    return math.floor(n*100+.5)+524288
end
local function checksum(bits)
    -- CRC-14 with polynomial 0x0805; arithmetic XOR keeps Lua 5.1 portable.
    local crc=0
    local function xor(a,b)
        local result,p=0,1
        while a>0 or b>0 do
            if a%2~=b%2 then result=result+p end
            a,b,p=math.floor(a/2),math.floor(b/2),p*2
        end
        return result
    end
    for i=1,#bits do
        local high=math.floor(crc/8192)
        crc=(crc*2)%16384
        if high~=bits[i] then crc=xor(crc,2053) end
    end
    return crc
end
function M.encode(p)
    if type(p)~='table' or not integer(p.zone,1,4095) then return nil,'Invalid zone.' end
    local x,y,z=quantize(p.x),quantize(p.y),quantize(p.z)
    if not (x and y and z) then return nil,'Position outside location-code range.' end
    local map=integer(p.mapid,0,1022) and p.mapid or 1023
    local bits={}
    local function put(n,width)
        for i=width-1,0,-1 do bits[#bits+1]=math.floor(n/2^i)%2 end
    end
    put(1,4);put(p.zone,12);put(x,20);put(y,20);put(z,20);put(map,10)
    put(checksum(bits),14)
    local out={}
    for i=1,#bits,5 do
        local n=0
        for j=i,i+4 do n=n*2+bits[j] end
        out[#out+1]=alphabet:sub(n+1,n+1)
    end
    return table.concat(out)
end
function M.decode(code)
    if type(code)~='string' or #code>40 then return nil,'Invalid location code.' end
    code=code:upper():gsub('%-',''):gsub('O','0'):gsub('[IL]','1')
    if #code~=20 then return nil,'Location code must contain 20 characters.' end
    local bits={}
    for i=1,#code do
        local n=alphabet:find(code:sub(i,i),1,true)
        if not n then return nil,'Invalid location code character.' end
        for j=4,0,-1 do bits[#bits+1]=math.floor((n-1)/2^j)%2 end
    end
    local pos=1
    local function get(width)
        local n=0
        for i=pos,pos+width-1 do n=n*2+bits[i] end
        pos=pos+width;return n
    end
    local version,zone=get(4),get(12)
    local x,y,z=(get(20)-524288)/100,(get(20)-524288)/100,(get(20)-524288)/100
    local map,crc=get(10),get(14)
    for i=100,87,-1 do bits[i]=nil end
    if checksum(bits)~=crc then return nil,'Location code checksum failed.' end
    if version~=1 or zone==0 then return nil,'Unsupported location code.' end
    return {zone=zone,x=x,y=y,z=z,mapid=map~=1023 and map or nil}
end
return M
