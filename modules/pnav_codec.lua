-- PNC1: independently compressed bounded blocks, preserving original PNAV bytes.
-- RFC 1951 raw DEFLATE decoder. Optional LuaJIT FFI buffers avoid the
-- per-match string/table churn; stock Lua 5.1 keeps the portable decoder.
local M={}
local byte,sub,rep,concat=string.byte,string.sub,string.rep,table.concat
local floor,min=math.floor,math.min
local ok,ffi=pcall(require,'ffi')
if not ok or not ffi or type(ffi.new)~='function' then ffi=nil end
-- Copy matches with non-overlapping chunks even when distance < length.
local function buffer_match(out,total,n,d)
    local first=min(d,n)
    ffi.copy(out+total,out+total-d,first)
    local done=first
    while done<n do
        local count=min(done,n-done)
        ffi.copy(out+total+done,out+total,count)
        done=done+count
    end
end
local pow,chars={},{}
for i=0,24 do pow[i]=2^i end
for i=0,255 do chars[i]=string.char(i) end
local function check(ok) if not ok then error('Invalid compressed PNAV. Reconvert from the original.',0) end end
local function u32(s,i)
    local a,b,c,d=byte(s,i,i+3);check(d)
    return a+256*b+65536*c+16777216*d
end
local function adler(s,pause)
    local a,b,i,n=1,0,1,#s
    -- Reduce modulo once per <= 1024 bytes, not twice per four.
    while i<=n do
        local last=min(n,i+1023)
        while i+3<=last do
            local w,x,y,z=byte(s,i,i+3)
            b=b+4*a+4*w+3*x+2*y+z
            a=a+w+x+y+z;i=i+4
        end
        while i<=last do a=a+byte(s,i);b=b+a;i=i+1 end
        a=a%65521;b=b%65521
        pause()
    end
    return b*65536+a
end
local function tree(lengths,n,pause)
    local counts,nextcode,tab,used={},{},{},0
    local max=0
    for i=0,n-1 do local l=lengths[i];check(l and l<=15);if l>0 then counts[l]=(counts[l] or 0)+1;used=used+1;max=math.max(max,l) end end
    if max==0 then return {bits=0,tab={}} end
    local code=0
    for l=1,max do
        code=(code+(counts[l-1] or 0))*2;nextcode[l]=code
        check(code+(counts[l] or 0)<=pow[l])
    end
    check(code+(counts[max] or 0)==pow[max] or (used==1 and max==1))
    local size=pow[max]
    local work=0
    for i=0,n-1 do
        local l=lengths[i]
        if l>0 then
            local x,r=nextcode[l],0;nextcode[l]=x+1
            for _=1,l do r=r*2+x%2;x=floor(x/2) end
            local value=i*16+l
            for j=r,size-1,pow[l] do
                tab[j]=value;work=work+1
                if pause and work%256==0 then pause() end
            end
        end
    end
    return {bits=max,tab=tab}
end
local fixedLit,fixedDist
do
    local a,b={},{}
    for i=0,287 do a[i]=i<144 and 8 or i<256 and 9 or i<280 and 7 or 8 end
    for i=0,31 do b[i]=5 end
    fixedLit,fixedDist=tree(a,288),tree(b,32)
end
local order={16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
local lb={3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local le={0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local db={1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local de={0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
local function inflate(s,expected,pause)
    local i,bits,buf=1,0,0
    local function fill(n)
        while bits<n and i<=#s do buf=buf+byte(s,i)*pow[bits];bits=bits+8;i=i+1 end
    end
    local function read(n)
        fill(n);check(bits>=n)
        local v=buf%pow[n];buf=floor(buf/pow[n]);bits=bits-n;return v
    end
    local function sym(t)
        fill(t.bits)
        local v=t.tab[buf%pow[t.bits]];check(v)
        local n=v%16;check(bits>=n)
        buf=floor(buf/pow[n]);bits=bits-n;return floor(v/16)
    end
    local pieces,ends,literals,buckets={}, {}, {}, {}
    local nextBucket=1
    local out=ffi and ffi.new("uint8_t[?]",expected)
    local total,work=0,0
    local function append(x)
        if #x==0 then return end
        check(total+#x<=expected)
        if out then ffi.copy(out+total,x,#x) end
        total=total+#x
        if not out then
            local k=#pieces+1
            pieces[k],ends[k]=x,total
            while nextBucket<=total do
                buckets[floor((nextBucket-1)/32)]=k;nextBucket=nextBucket+32
            end
        end
    end
    local function flush()
        if #literals>0 then append(concat(literals));literals={} end
    end
    local function copy(from,n)
        local lo=buckets[floor((from-1)/32)]
        while ends[lo]<from do lo=lo+1 end
        local start=from-(ends[lo-1] or 0)
        if from+n-1<=ends[lo] then return sub(pieces[lo],start,start+n-1) end
        local result={}
        while n>0 do
            local start=from-(ends[lo-1] or 0)
            local len=min(n,ends[lo]-from+1)
            result[#result+1]=sub(pieces[lo],start,start+len-1)
            from=from+len;n=n-len;lo=lo+1
        end
        return concat(result)
    end
    local final
    repeat
        final=read(1)==1
        local typ=read(2)
        if typ==0 then
            read(bits%8)
            local n,inv=read(16),read(16);check(n+inv==65535)
            flush();check(total+n<=expected)
            -- read() may have prefetched bytes belonging to the next block.
            local start=i-floor(bits/8)
            check(start>=1 and start+n-1<=#s)
            append(sub(s,start,start+n-1));i=start+n;bits=0;buf=0
        else
            check(typ==1 or typ==2)
            local lit,dist=fixedLit,fixedDist
            if typ==2 then
                local nl,nd,nc=read(5)+257,read(5)+1,read(4)+4
                check(nl<=286)
                local lens={}
                for j=0,18 do lens[j]=0 end
                for j=1,nc do lens[order[j]]=read(3) end
                local code=tree(lens,19,pause)
                lens={};local j=0
                while j<nl+nd do
                    local v=sym(code)
                    if v<16 then lens[j]=v;j=j+1
                    else
                        local count,value
                        if v==16 then check(j>0);count=read(2)+3;value=lens[j-1]
                        elseif v==17 then count=read(3)+3;value=0
                        else check(v==18);count=read(7)+11;value=0 end
                        check(j+count<=nl+nd)
                        for _=1,count do lens[j]=value;j=j+1 end
                    end
                end
                check(lens[256]>0)
                local ds={};for k=0,nd-1 do ds[k]=lens[nl+k] end
                lit,dist=tree(lens,nl,pause),tree(ds,nd,pause)
            end
            while true do
                local v=sym(lit)
                if v<256 then
                    if out then
                        check(total<expected);out[total]=v;total=total+1
                    else
                        literals[#literals+1]=chars[v];check(total+#literals<=expected)
                        if #literals>=256 then flush() end
                    end
                elseif v==256 then flush();break
                else
                    check(v<=285);flush()
                    local k=v-256
                    local n=lb[k]+read(le[k]);local d=sym(dist)+1;check(d<=30)
                    d=db[d]+read(de[d]);check(d<=total and total+n<=expected)
                    if out then
                        buffer_match(out,total,n,d);total=total+n
                    else
                        local x=copy(total-d+1,min(n,d))
                        if n>d then x=sub(rep(x,math.ceil(n/d)),1,n) end
                        append(x)
                    end
                end
                work=work+1
                if work%64==0 then pause() end
            end
        end
        pause()
    until final
    check(total==expected and i-floor(bits/8)==#s+1)
    return out and ffi.string(out,total) or concat(pieces)
end
-- Raw LZ4 block: fast profile. Match copies reference already decoded
-- pieces and are bounded to a single 64KiB block.
local function lz4_buffer(s,expected,pause)
    local source=ffi.cast('const uint8_t*',s)
    local out=ffi.new('uint8_t[?]',expected)
    local p,total,work=0,0,0
    local size=#s
    local function length(n)
        if n==15 then
            local b
            repeat check(p<size);b=source[p];p=p+1;n=n+b;check(n<=expected) until b~=255
        end
        return n
    end
    while p<size do
        local token=source[p];p=p+1
        local n=length(floor(token/16))
        check(p+n<=size and total+n<=expected)
        ffi.copy(out+total,source+p,n);p=p+n;total=total+n
        if p==size then break end
        check(p+2<=size)
        local d=source[p]+source[p+1]*256;p=p+2
        check(d>0 and d<=total)
        n=length(token%16)+4;check(total+n<=expected)
        buffer_match(out,total,n,d);total=total+n
        work=work+1;if work%64==0 then pause() end
    end
    check(total==expected)
    return ffi.string(out,expected)
end
local function lz4(s,expected,pause)
    local p,total,work=1,0,0
    local chunks,ends,buckets={},{},{}
    local nextBucket=1
    local function add(x)
        if #x==0 then return end
        total=total+#x;check(total<=expected)
        local k=#chunks+1
        chunks[k]=x;ends[k]=total
        while nextBucket<=total do
            buckets[floor((nextBucket-1)/16)]=k;nextBucket=nextBucket+16
        end
    end
    local function length(n)
        if n==15 then
            local b
            repeat b=byte(s,p);check(b);p=p+1;n=n+b;check(n<=expected) until b~=255
        end
        return n
    end
    while p<=#s do
        local token=byte(s,p);p=p+1
        local n=length(floor(token/16))
        check(p+n-1<=#s and total+n<=expected)
        add(sub(s,p,p+n-1));p=p+n
        if p>#s then break end
        local a,b=byte(s,p,p+1);check(b);p=p+2
        local d=a+b*256;check(d>0 and d<=total)
        n=length(token%16)+4;check(total+n<=expected)
        local from,left=total-d+1,min(n,d)
        local lo=buckets[floor((from-1)/16)]
        while ends[lo]<from do lo=lo+1 end
        local start=from-(ends[lo-1] or 0)
        local x
        if from+left-1<=ends[lo] then
            x=sub(chunks[lo],start,start+left-1)
        else
            local result={}
            while left>0 do
                start=from-(ends[lo-1] or 0)
                local len=min(left,ends[lo]-from+1)
                result[#result+1]=sub(chunks[lo],start,start+len-1)
                from=from+len;left=left-len;lo=lo+1
            end
            x=concat(result)
        end
        if n>d then x=sub(rep(x,math.ceil(n/d)),1,n) end
        add(x);work=work+1
        if work%64==0 then pause() end
    end
    check(total==expected)
    return concat(chunks)
end
-- Independently checked random-access block for the endpoint index.
function M.block(bytes,raw,stored,hash,pause)
    local fast=stored>=2147483648
    if fast then stored=stored-2147483648 end
    check(raw>=1 and raw<=65536 and stored>0 and stored<=raw and #bytes==stored)
    local block=bytes
    if stored<raw then
        if fast then block=(ffi and lz4_buffer or lz4)(block,raw,pause) else block=inflate(block,raw,pause) end
    else check(not fast) end
    check(adler(block,pause)==hash)
    return block
end
-- Header: "PNC1", raw length u32. Blocks: raw length, stored length,
-- Adler-32 (all little endian u32), payload. Stored size high bit
-- selects LZ4, otherwise DEFLATE; equal lengths denote an uncompressed block.
function M.decode(s,pause)
    pause=pause or function() end
    check(s and #s>=10)
    if sub(s,1,4)=='PNAV' then check(#s<=64000000);return s end
    check(sub(s,1,4)=='PNC1')
    local total=u32(s,5);check(total>=10 and total<=64000000)
    local chunks,p,n={},9,0
    while n<total do
        check(p+11<=#s)
        local raw,stored,hash=u32(s,p),u32(s,p+4),u32(s,p+8);p=p+12
        local fast=stored>=2147483648
        if fast then stored=stored-2147483648 end
        check(raw==min(65536,total-n) and stored>0 and stored<=raw and p+stored-1<=#s)
        local block=sub(s,p,p+stored-1)
        if stored<raw then
            if fast then block=(ffi and lz4_buffer or lz4)(block,raw,pause) else block=inflate(block,raw,pause) end
        else check(not fast) end
        check(adler(block,pause)==hash)
        chunks[#chunks+1]=block;p=p+stored;n=n+raw;pause()
    end
    check(p==#s+1)
    local data=concat(chunks);check(sub(data,1,4)=='PNAV')
    return data
end
-- Exact encoded bytes key a small session cache; changed files or
-- cancelled/failed decompression cannot return an old payload.
local cache,serial={},0
local LIMIT=24*1024*1024
function M.clear_cache() cache={};serial=0 end
function M.read(path,pause,stage)
    if stage then stage("read") end
    local f=io.open(path,'rb');if not f then return nil end
    local size=f.seek and f:seek('end')
    if size then
        if size<10 or size>64020000 then f:close();check(false) end
        f:seek('set',0)
    end
    local s
    if stage and size and size>262144 then
        -- Background reads close the file before yielding, so cancelling a
        -- coroutine does not leave a locked mesh open on Windows.
        local parts,offset={},0
        while offset<size do
            local want=min(262144,size-offset)
            local chunk=f:read(want);f:close()
            check(chunk and #chunk==want)
            parts[#parts+1]=chunk;offset=offset+want
            pause()
            if offset<size then
                f=io.open(path,'rb');check(f)
                local fileSize=f:seek('end')
                if fileSize~=size or not f:seek('set',offset) then f:close();check(false) end
            end
        end
        s=concat(parts)
    else s=f:read(size or 64020001);f:close() end
    check(s and #s<=64020000)
    if stage then stage("decode") end
    if sub(s,1,4)=='PNAV' then return M.decode(s,pause) end
    serial=serial+1
    local old=cache[path]
    if old and old.encoded==s then old.age=serial;return old.raw end
    cache[path]=nil
    if stage then stage("decode-cold") end
    local raw=M.decode(s,pause)
    local bytes=#s+#raw
    if bytes<=LIMIT then
        local used,n=0,0
        for _,e in pairs(cache) do used=used+e.bytes;n=n+1 end
        while used+bytes>LIMIT or n>=5 do
            local oldest,age
            for k,e in pairs(cache) do if not age or e.age<age then oldest,age=k,e.age end end
            if not oldest then break end
            used=used-cache[oldest].bytes;cache[oldest]=nil;n=n-1
        end
        cache[path]={encoded=s,raw=raw,bytes=bytes,age=serial}
    end
    return raw
end
function M.compressed(path)
    local f=io.open(path,'rb');if not f then return false end
    local magic=f:read(4);f:close()
    return magic=='PNC1'
end
return M
