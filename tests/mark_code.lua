local C=dofile('modules/mark_code.lua')
local alphabet='0123456789ABCDEFGHJKMNPQRSTVWXYZ'
local p={zone=4095,x=-5242.88,y=5242.87,z=-1.235,mapid=1022}
local token=assert(C.encode(p))
assert(#token==20 and token:match('^[0-9A-Z]+$'))
local q=assert(C.decode(token))
assert(q.zone==p.zone and q.mapid==p.mapid and q.x==p.x and q.y==p.y and math.abs(q.z-p.z)<=.005001)
assert(C.encode(q)==token)
assert(C.decode(token:lower()).zone==p.zone)
assert(C.decode(token:sub(1,5)..'-'..token:sub(6)).zone==p.zone)
for i=1,#token do
    for j=1,#alphabet do
        local c=alphabet:sub(j,j)
        if c~=token:sub(i,i) then
            assert(not C.decode(token:sub(1,i-1)..c..token:sub(i+1)), 'Single character corruption not rejected')
        end
    end
end
for _,bad in ipairs({'','*'..token:sub(2),token..'0',token:sub(1,19),'hello; lua u all'}) do
    assert(not C.decode(bad))
end
for _,bad in ipairs({math.huge,-math.huge,0/0,5242.88,-5242.89,'0'}) do
    assert(not C.encode({zone=1,x=bad,y=0,z=0}))
end
assert(not C.encode({zone=0,x=0,y=0,z=0}))
assert(not C.encode({zone=4096,x=0,y=0,z=0}))
assert(not C.encode({zone=1.3,x=0,y=0,z=0}))
assert(C.decode(assert(C.encode({zone=231,x=0,y=0,z=0}))).mapid==nil)
assert(C.decode(assert(C.encode({zone=231,x=0,y=0,z=0,mapid=0}))).mapid==0)
math.randomseed(42)
for i=1,1000 do
    local p={zone=math.random(1,4095),x=math.random(-500000,500000)/100+.001,
        y=math.random(-500000,500000)/100-.001,z=math.random(-500000,500000)/100+.004,mapid=math.random(0,1022)}
    local q=assert(C.decode(assert(C.encode(p))))
    assert(q.zone==p.zone and q.mapid==p.mapid)
    for _,k in ipairs({'x','y','z'}) do assert(math.abs(p[k]-q[k])<=.005001) end
end
print('Location codes: 1000 round trips, boundaries, map IDs, typo detection and invalid inputs OK')
