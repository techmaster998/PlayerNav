local M=assert(loadfile('modules/npc_search.lua'))()
local entities={
 {id=100,index=10,name='Curilla',is_npc=true,valid_target=true,spawn_type=2,x=1,y=2,z=3,zone=230},
 {id=101,index=11,name='Curilla',is_npc=true,valid_target=true,spawn_type=2,x=4,y=5,z=6,zone=230},
 {id=102,index=12,name='Curilla Jr.',is_npc=true,valid_target=true,spawn_type=2,x=7,y=8,z=9,zone=230},
 {id=103,index=13,name='Goblin',is_npc=false,valid_target=true,spawn_type=2,x=0,y=0,z=0,zone=230},
 {id=104,index=14,name='???',is_npc=true,valid_target=false,spawn_type=2,x=0,y=0,z=0,zone=230},
 {id=105,index=15,name='Distant',is_npc=true,valid_target=true,spawn_type=2,x=0,y=0,z=0,zone=231},
}
local all=M.search(entities,'',230)
assert(#all==3)
local partial=M.search(entities,'cur',230)
assert(#partial==3 and partial[1].name=='Curilla')
local exact,why=M.resolve(entities,'npc:10',230)
assert(exact and exact.entityId==100 and not why)
local stable,stableWhy=M.resolve(entities,'npc:10:100',230)
assert(stable and stable.entityId==100 and not stableWhy)
local recycled,recycledWhy=M.resolve(entities,'npc:10:999',230)
assert(not recycled and recycledWhy)
local ambiguous,reason=M.resolve(entities,'Curilla',230)
assert(not ambiguous and reason:find('Several NPCs',1,true))
local missing,err=M.resolve(entities,'Distant',230)
assert(not missing and err:find('not currently visible',1,true))
local dedup=M.search({entities[1],entities[1]},'curilla',230)
assert(#dedup==1)
print('NPC discovery: visibility, targetability, zone filtering, partial search, ambiguity and live index resolution passed')
