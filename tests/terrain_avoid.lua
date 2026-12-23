local yes=function()end
local terrain=dofile('modules/terrain_avoid.lua')
local path=os.tmpname()
os.remove(path)
local a=terrain.open(path)
local route={{poly=10798},{poly=10811}}
assert(a.blocked(976496386,route,yes))
assert(not a.blocked(976496387,route,yes))
assert(not a.edges(3269334,976496386)[10811])
assert(a.edges(3269333,976496386)[10811][10798])
local added,saved=a.remember(100,123,10,11)
assert(added and saved)
assert(not a.remember(100,123,10,11))
local b=terrain.open(path)
assert(b.edges(100,123)[10][11])
assert(not b.edges(101,123)[10])
assert(not b.blocked(123,{{poly=10},{poly=11}},yes))
assert(b.blocked(123,{{poly=11},{poly=10}},yes))
assert(b.edges(100,123,{[11]={[12]=true}})[11][12])
os.remove(path)
print('Terrain exclusions: mesh fingerprint and size, direction, persistence, local overlay OK')

-- Optional test.8 incident: the exact fingerprint is deliberately avoided,
-- not a global relaxation of floor tolerance.
if arg and arg[1] then
    local nav=dofile('modules/pnav.lua')
    local mesh=assert(nav.load(arg[1],yes))
    if #mesh.data==3269333 and nav.route_hash(mesh,yes)==976496386 then
        local bad={x=167.8908,y=19.7826,z=2.9273}
        local hit=nav.probe(mesh,bad,yes)
        assert(hit.id==nil and hit.nearest==10811 and hit.delta>1.69 and hit.delta<1.70)
        assert(not nav.inside(mesh,10811,bad))
        local origin={x=63,y=-13,z=.4}
        local goal={x=584.034,y=558.296,z=-5.697}
        local a,b=nav.pair(mesh,nav.start(mesh,origin,yes),nav.goal(mesh,goal,yes),yes)
        local route=assert(nav.plan(mesh,a,b,goal,yes))
        assert(not nav.route_blocked(nav.route_hash(mesh,yes),route,yes))
        local prev,total=origin,0
        for i=#route,1,-1 do
            local p=route[i]
            total=total+math.sqrt((p.x-prev.x)^2+(p.y-prev.y)^2);prev=p
        end
        assert(total>1002 and total<1004,total)
        print(('Test.8 actual Jugner mesh: bad floor still rejected, directed alternative %.2fy'):format(total))
    end
end
