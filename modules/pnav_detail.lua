-- Packed per-polygon PNAV v2 detail; no expanded vertex tables.
local M={}
local byte,abs=string.byte,math.abs
-- IEEE-754 single magnitude is ordered by its unsigned bits. Validate
-- packed vertices against the same 200000-unit bound without decoding
-- mantissas/exponents for vertices that may never be queried.
local function bounded(a,b,c,d)
    d=d%128
    return d<72 or (d==72 and (c<67 or (c==67 and (b<80 or (b==80 and a==0)))))
end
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
            local a,b,c,d,e,f,h,ii,jj,l,m,n=byte(s,k,k+11)
            check(bounded(a,b,c,d) and bounded(e,f,h,ii) and bounded(jj,l,m,n))
            if j%16==15 then pause() end
        end
        for j=t,t+3*nt-1 do
            check(byte(s,j)<nv)
            if (j-t)%128==127 then pause() end
        end
        g.detail[i]=p
        p=t+3*nt
        if i%16==0 then pause() end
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
-- Keep a small, bounded cache for the active walking corridor only. Decode
-- detail triangles once instead of unpacking nine floats for every height
-- sample. Dense polygons fall back to the original packed implementation.
function M.cached_height(g,i,x,y,float)
    local cache=g.walkDetail
    if not cache then cache={items={},order={},next=1};g.walkDetail=cache end
    local tris=cache.items[i]
    if not tris then
        local s,p=g.data,g.detail[i]
        local a,b,c,d=byte(s,p,p+3)
        local nv,nt=a+b*256,c+d*256
        if nt>64 then return M.height(g,i,x,y,float) end
        local v,t=p+4,p+4+12*nv
        tris={}
        for j=t,t+3*nt-1,3 do
            local ia,ib,ic=byte(s,j,j+2)
            local a,b,c=v+12*ia,v+12*ib,v+12*ic
            local ax,ay,az=float(s,a),float(s,a+4),float(s,a+8)
            local ux,uy=float(s,b)-ax,float(s,b+4)-ay
            local vx,vy=float(s,c)-ax,float(s,c+4)-ay
            local det=ux*vy-uy*vx
            if abs(det)>1e-7 then
                local k=#tris
                tris[k+1],tris[k+2],tris[k+3]=ax,ay,az
                tris[k+4],tris[k+5],tris[k+6],tris[k+7]=ux,uy,vx,vy
                tris[k+8],tris[k+9],tris[k+10]=det,float(s,b+8)-az,float(s,c+8)-az
            end
        end
        local old=cache.order[cache.next]
        if old~=nil then cache.items[old]=nil end
        cache.items[i]=tris;cache.order[cache.next]=i;cache.next=cache.next%64+1
    end
    for k=1,#tris,10 do
        local dx,dy=x-tris[k],y-tris[k+1]
        local ux,uy,vx,vy,det=tris[k+3],tris[k+4],tris[k+5],tris[k+6],tris[k+7]
        local r,q=(dx*vy-dy*vx)/det,(ux*dy-uy*dx)/det
        if r>=-.00001 and q>=-.00001 and r+q<=1.00001 then
            return tris[k+2]+r*tris[k+8]+q*tris[k+9]
        end
    end
end

return M
