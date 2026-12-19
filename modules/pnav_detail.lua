-- Packed per-polygon PNAV v2 detail; no expanded vertex tables.
local M={}
local byte,abs=string.byte,math.abs
function M.load(g,p,u16,float,check,pause)
    local s=g.data
    g.detail={}
    for i=0,g.count-1 do
        check(p+3<=#s)
        local nv,nt=u16(s,p),u16(s,p+2)
        check(nv>=3 and nv<=256 and nt>=1 and nt<=512)
        local v,t=p+4,p+4+12*nv
        check(t+3*nt-1<=#s)
        for j=0,nv-1 do
            local k=v+12*j
            float(s,k);float(s,k+4);float(s,k+8)
            if j%32==0 then pause() end
        end
        for j=t,t+3*nt-1 do check(byte(s,j)<nv) end
        g.detail[i]=p
        p=t+3*nt
        if i%32==0 then pause() end
    end
    return p
end
function M.height(g,i,x,y,float)
    local s,p=g.data,g.detail[i]
    local a,b,c,d=byte(s,p,p+3)
    local nv,nt=a+b*256,c+d*256
    local v,t=p+4,p+4+12*nv
    for j=t,t+3*nt-1,3 do
        local ia,ib,ic=byte(s,j,j+2)
        local a,b,c=v+12*ia,v+12*ib,v+12*ic
        local ax,ay=float(s,a),float(s,a+4)
        local ux,uy=float(s,b)-ax,float(s,b+4)-ay
        local vx,vy=float(s,c)-ax,float(s,c+4)-ay
        local det=ux*vy-uy*vx
        if abs(det)>1e-7 then
            local dx,dy=x-ax,y-ay
            local r,q=(dx*vy-dy*vx)/det,(ux*dy-uy*dx)/det
            if r>=-.00001 and q>=-.00001 and r+q<=1.00001 then
                local az=float(s,a+8)
                return az+r*(float(s,b+8)-az)+q*(float(s,c+8)-az)
            end
        end
    end
end
return M
