local M=assert(loadfile('modules/transport_menus.lua'))()
local registry={list={
    {id='hp:0',kind='hp',name='Southern San d\'Oria - Home Point #1',zone=230,number=1},
    {id='hp:1',kind='hp',name='Southern San d\'Oria - Home Point #2',zone=230,number=2},
    {id='hp:2',kind='hp',name='Southern San d\'Oria - Home Point #3',zone=230,number=3},
    {id='hp:3',kind='hp',name='Northern San d\'Oria - Home Point #1',zone=231,number=1},
    {id='sg:0',kind='sg',name='Bastok Mines',zone=234,number=1}
}}
local unlocks={['hp:0']='U',['hp:1']='U',['hp:2']='L',['sg:0']='U'}
local hp=M.candidates(registry,unlocks,'hp','hp:0')
assert(#hp==1 and hp[1].id=='hp:1')
assert(hp[1].menuPositionVerified==false)
local sg=M.candidates(registry,unlocks,'sg')
assert(#sg==1 and sg[1].id=='sg:0')
assert(#M.candidates(registry,{},'hp')==0)
assert(#M.candidates(registry,unlocks,'unknown')==0)
assert(M.reference.sg.intro.dialogue and M.reference.sg.explanation.dialogue)
assert(M.reference.hp.region.prefix[3]=='Current region.')
assert(M.reference.hp.confirmation.visible[2]=='Yes, please.')
local sequence,reason=M.sequence(registry,unlocks,'hp:1')
assert(sequence==nil and type(reason)=='string')
local real=assert(loadfile('modules/transport_registry.lua'))().read('modules/transport-locations.tsv')
local states={}
for _,p in ipairs(real.list) do states[p.id]='U' end
assert(#M.candidates(real,states,'hp')==121 and #M.candidates(real,states,'sg')==98)
local hpHint=M.instructions(real.byId['hp:0'],real.byId['hp:3'],0,0)
assert(hpHint.area=="Northern San d'Oria" and hpHint.point=='Home Point #1' and hpHint.payment=='0 gil')
local sgHint=M.instructions(real.byId['sg:0'],real.byId['sg:3'],0,10)
assert(sgHint.entry=='Teleportation Assistance.' and sgHint.payment=='10 tabs' and sgHint.confirm=='Travel using tabs.')
print('transport menu catalog tests passed')
