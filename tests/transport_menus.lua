local M=assert(loadfile('modules/transport_menus.lua'))()
local catalog=assert(loadfile('modules/transport_menu_catalog.lua'))()
local real=assert(loadfile('modules/transport_registry.lua'))().read('modules/transport-locations.tsv')
local states={}
for _,p in ipairs(real.list) do states[p.id]='U' end
assert(#M.candidates(real,states,'hp')==121 and #M.candidates(real,states,'sg')==98)
local hpHint=M.instructions(real.byId['hp:0'],real.byId['hp:3'],0,0)
assert(hpHint.area=="Northern San d'Oria" and hpHint.point=='Home Point #1' and hpHint.payment=='0 gil')
local sgHint=M.instructions(real.byId['sg:0'],real.byId['sg:3'],0,10)
assert(sgHint.entry=='Teleportation Assistance.' and sgHint.payment=='10 tabs' and sgHint.confirm=='Travel using tabs.')
-- Every registry zone is in exactly one candidate regional group.
for _,kind in ipairs({'hp','sg'}) do
    local seen={}
    for _,group in ipairs(catalog[kind]) do
        for _,zone in ipairs(group) do assert(not seen[zone]);seen[zone]=true end
    end
    for _,p in ipairs(real.list) do if p.kind==kind then assert(seen[p.zone],p.name) end end
end
local hp0,hp3=real.byId['hp:0'],real.byId['hp:3']
local path=M.sequence(catalog,real,states,hp0,hp3)
assert(path.region==2 and path.area==2 and path.point==1)
path=M.sequence(catalog,real,states,hp3,hp0)
assert(path.region==2 and path.area==1 and path.point==1)
path=M.sequence(catalog,real,states,real.byId['hp:3'],real.byId['hp:1'])
assert(path.region==2 and path.area==1 and path.point==2)
states['hp:0']='L'
path=M.sequence(catalog,real,states,hp3,real.byId['hp:1'])
assert(path.point==1)
assert(not M.sequence(catalog,real,states,hp3,hp0))
path=M.sequence(catalog,real,states,real.byId['sg:0'],real.byId['sg:1'])
assert(path.region==2 and path.area==1 and path.point==nil)
assert(M.hp_quote('There is no fee for teleporting to Home Point #1 in Southern San d\'Oria.',hp0,0))
assert(M.hp_quote('It costs 100 gil to teleport to Home Point #1 in Southern San d\'Oria.',hp0,100))
assert(not M.hp_quote('It costs 100 gil to teleport to Home Point #1 in Southern San d\'Oria.',hp0,0))
assert(not M.hp_quote('It costs 100 gil to teleport to Home Point #1 in Southern San d\'Oria.',hp3,100))
print('Regional catalog covers 219 locations; unlock filtering and exact HP quote checks passed')
