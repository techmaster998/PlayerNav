-- Synthetic hill: coarse triangle is flat, detail reaches Z=2 inside.
local nav=dofile('modules/pnav.lua')
local function u16(n) return string.char(n%256,math.floor(n/256)) end
local f={[0]=string.char(0,0,0,0),[2]=string.char(0,0,0,64),[4]=string.char(0,0,128,64),[8]=string.char(0,0,0,65)}
local function v(x,y,z) return f[x]..f[y]..f[z] end
local base=u16(3)..u16(1)..v(0,0,0)..v(8,0,0)..v(0,8,0)..string.char(3)..u16(0)..u16(1)..u16(2)..u16(65535):rep(3)
local detail=u16(4)..u16(3)..v(0,0,0)..v(8,0,0)..v(0,8,0)..v(2,2,2)..string.char(0,1,3,1,2,3,2,0,3)
local path=os.tmpname()
local function load(version,tail)
    local file=assert(io.open(path,'wb'));file:write('PNAV',u16(version),base,tail or '');file:close()
    return nav.load(path,function() end)
end
local ok,err=pcall(function()
    local point={x=2,y=2,z=2}
    local coarse=load(1)
    assert(not nav.inside(coarse,0,point))
    local g=load(2,detail)
    assert(nav.inside(g,0,point))
    local hit=nav.probe(g,point,function() end)
    assert(hit.id==0 and math.abs(hit.z-2)<.0001)
    assert(not nav.inside(g,0,{x=2,y=2,z=5}))
    assert(not nav.inside(g,0,{x=8,y=8,z=0}))
    -- The packed and cached paths must agree around the exact floor
    -- threshold, including detail triangle boundaries.
    for x=0,8,.25 do for y=0,8-x,.25 do
        local h=nav.probe(g,{x=x,y=y,z=0},function()end)
        if h.z then
            assert(nav.inside(g,0,{x=x,y=y,z=h.z+1.499}))
            assert(not nav.inside(g,0,{x=x,y=y,z=h.z+1.501}))
        end
    end end
    -- Invalid packed floats must be rejected at load, not when walking.
    local inf=string.char(0,0,128,127)
    local tooLarge=string.char(1,80,67,72)
    assert(not pcall(load,2,detail:sub(1,4)..inf..detail:sub(9)))
    assert(not pcall(load,2,detail:sub(1,4)..tooLarge..detail:sub(9)))
    assert(not pcall(load,2,detail:sub(1,-2)))
    assert(not pcall(load,2,detail:sub(1,-2)..string.char(255)))
end)
os.remove(path)
assert(ok,err)
print('PNAV v2 detail checks passed')
