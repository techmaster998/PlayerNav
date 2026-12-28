local M=assert(loadfile('modules/transport_menus.lua'))()
local real=assert(loadfile('modules/transport_registry.lua'))().read('modules/transport-locations.tsv')
local states={}
for _,p in ipairs(real.list) do states[p.id]='U' end
assert(#M.candidates(real,states,'hp')==121 and #M.candidates(real,states,'sg')==98)
local hpHint=M.instructions(real.byId['hp:0'],real.byId['hp:3'],0,0)
assert(hpHint.area=="Northern San d'Oria" and hpHint.point=='Home Point #1' and hpHint.payment=='0 gil')
local sgHint=M.instructions(real.byId['sg:0'],real.byId['sg:3'],0,10)
assert(sgHint.entry=='Teleportation Assistance.' and sgHint.payment=='10 tabs' and sgHint.confirm=='Travel using tabs.')
print('Manual warp guidance: unlocked candidates and menu hints passed')
