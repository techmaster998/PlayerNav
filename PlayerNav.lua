_addon.name = 'PlayerNav'
_addon.author = 'PlayerNav'
_addon.version = '0.9.0-test.17'
_addon.commands = {'pn','playernav'}
local res = require('resources')
local clock = require('socket').gettime
local S, running, last = nil, false, 0
local function ensure_diagnostics(dir)
    -- Windower supplies filesystem helpers; no command shell is needed.
    dir=dir:gsub('[/\\]+$','')
    if windower.dir_exists and windower.dir_exists(dir) then return true end
    if windower.create_dir then
        local ok,result,err=pcall(windower.create_dir,dir)
        if ok and (result or (windower.dir_exists and windower.dir_exists(dir))) then return true end
        return false,ok and err or result
    end
    -- Offline harnesses may not expose directory creation.
    return true
end
local journey=assert(loadfile(windower.addon_path..'modules/journey_log.lua'))().open(
    windower.addon_path..'diagnostics/',clock,windower.addon_path..'data/',ensure_diagnostics)
local function say(t) journey.event('CHAT',t); windower.add_to_chat(207,'[PN] '..t) end
local journeyView=assert(loadfile(windower.addon_path..'modules/journey_view.lua'))()(clock)
local previewState={history=assert(loadfile(windower.addon_path..'modules/route_history.lua'))().open(
    windower.addon_path..'data/route-history/',ensure_diagnostics)}
local journeyMap=assert(loadfile(windower.addon_path..'modules/journey_map.lua'))()
local ffxidbMaps=assert(loadfile(windower.addon_path..'modules/ffxidb_maps.lua'))()
local ffxidbPreference=ffxidbMaps.preference(windower.addon_path..'data/ffxidb-map.txt')
previewState.mounts=assert(loadfile(windower.addon_path..'modules/mounts.lua'))().open(
    windower.addon_path..'data/mounts.txt',res,windower.ffxi,windower.send_command,clock)
journeyView.mount_policy(previewState.mounts.expected)

local function sample_journey(now,j,m,v,d)
    journeyView.sample(now,j,m,previewState.mounts.riding(windower.ffxi.get_player()))
    journey.sample(now,j,m,v,d)
end
-- The saved player file contains only the successfully located character name.
local target_path=windower.addon_path..'data/last_player.txt'
local last_player
local function valid_name(name) return type(name)=='string' and name:match('^%a+$') end
local function load_target()
    local f=io.open(target_path,'r')
    if f then local name=f:read('*l'); f:close(); if valid_name(name) then last_player=name end end
end
local function save_target(name)
    if not valid_name(name) or last_player==name then return end
    last_player=name
    local f=io.open(target_path,'w')
    if not f then return say('Could not save last player; target retained for this session.') end
    local ok=f:write(name..'\n'); local closed=f:close()
    if not ok or not closed then say('Could not finish saving last player.') end
end
load_target()
local function zone() local i=windower.ffxi.get_info(); return i and i.zone end
local function stopmove() if running then windower.ffxi.run(false); running=false end end
local checkpoint
local last_seen
local function finish(t)
    if S and S.map and S.phase=='search' and not S.map.direct and zone()==S.zone then
        checkpoint={name=S.name,zone=S.zone,goal=S.map.goal,from=S.map.from,visited=S.map.visited,plan=S.map.plan}
    end
    stopmove(); journeyView.finish(t or 'Task ended'); S=nil; if t then say(t) end; journey.finish(t or 'Task ended')
    if previewState.pending and t and t:find('preview only',1,true) then
        say('Preview ready. Use Navigation > Begin journey or //pn begin.')
    else
        previewState.pending=nil;journeyView.cancel_preview()
    end
    if previewState.transport then previewState.transport.finished(t) end
end
local function aa(t) windower.send_command('lua c autoattack '..t) end
-- Read-only status duration tracking, using the same clock as AutoAttack.
local protection_end = {}
windower.register_event('incoming chunk', function(id, data)
    if id ~= 0x063 or not data or #data < 0xC8 or data:byte(5) ~= 9 then return end
    local now, ends, period = os.time(), {}, 0x100000000 / 60
    for i=1,32 do
        local b=data:byte(i*2+7)+data:byte(i*2+8)*256
        if b==69 or b==71 then
            local o=i*4+0x45
            local raw=data:byte(o)+data:byte(o+1)*256+data:byte(o+2)*65536+data:byte(o+3)*16777216
            local base=1009810800+raw/60
            local remaining=base+math.ceil((now-base)/period)*period-now
            if remaining>0 and remaining<86400 then ends[b]=now+remaining end
        end
    end
    protection_end=ends
end)
local function protection_left(id)
    return math.max(0,(protection_end[id] or 0)-os.time())
end
local function mob(name)
    local m=windower.ffxi.get_mob_by_name(name)
    if m and m.name and m.name:lower()==name:lower() and not m.is_npc and m.id and m.id<0x1000000 and m.valid_target and type(m.x)=='number' and type(m.y)=='number' then return m end
end
local function distance(x,y,a,b) return math.sqrt((x-a)^2+(y-b)^2) end
local function origin_matches(m,p)
    return m and p and distance(m.x,m.y,p.x,p.y)<=.75 and math.abs(m.z-p.z)<=.45
end
-- Explicit farming handoff; AutoAttack owns invitation, sync and combat.
local function farm(name)
    name=name or last_player
    if not valid_name(name) then return say('Use //pn farm <player> or locate a player first.') end
    local p=windower.ffxi.get_player()
    if not p or not valid_name(p.name) or p.status~=0 then return say('Farm requires normal movement state.') end
    if name:lower()==p.name:lower() then return say('Cannot farm with yourself.') end
    if S and (S.phase=='travel' or S.phase=='query') then return say('Finish travel before farming.') end
    local t=mob(name)
    local m=windower.ffxi.get_mob_by_target('me')
    if not t or not m or not m.x or not m.y or not m.z or not t.z or math.abs(m.z-t.z)>=2 or distance(m.x,m.y,t.x,t.y)>6 then
        return say('Reach '..name..' before starting farm (within 6 yalms).')
    end
    name=t.name
    local party=windower.ffxi.get_party() or {}
    local leader, others, joined=nil,0,false
    for j=0,5 do
        local v=party['p'..j]
        if v and v.name then
            if v.name:lower()==name:lower() then joined=true end
            if party.party1_leader and (v.id or (v.mob and v.mob.id))==party.party1_leader then leader=v.name end
            if j>0 and not (v.mob and (v.mob.is_npc or (v.mob.id or 0)>=0x1000000)) then others=others+1 end
        end
    end
    if others>0 and not leader and party.p0 and party.p0.is_leader then leader=p.name end
    if others>0 and not leader then return say('Cannot determine party leader; no farm command sent.') end
    if others>0 and (not joined or leader:lower()~=name:lower()) then
        return say('Leave your current player party or contact its leader before handoff.')
    end
    finish(); say('Requesting invitation from '..name..' via AutoAttack tell.')
    windower.send_command('input /tell '..name..' aa invite me sync '..p.name..' leader '..name..' fight')
end
local tomb_nodes={
    {x=-81.500,y=-127.920,adj={}},
    {x=-81.891,y=-132.608,adj={}},
    {x=-82.281,y=-137.295,adj={}},
    {x=-85.927,y=-138.959,adj={}},
    {x=-89.573,y=-140.512,adj={}},
    {x=-93.219,y=-142.064,adj={}},
    {x=-98.883,y=-140.834,adj={}},
    {x=-104.547,y=-139.605,adj={}},
    {x=-110.211,y=-138.556,adj={}},
    {x=-115.875,y=-140.000,adj={}},
    {x=-121.500,y=-141.000,adj={}},
    {x=-128.000,y=-143.000,adj={}},
    {x=-137.313,y=-153.975,adj={}},
    {x=-139.000,y=-158.500,adj={}},
    {x=-139.489,y=-163.450,adj={}},
    {x=-138.500,y=-169.500,adj={}},
    {x=-134.000,y=-176.000,adj={}},
    {x=-125.250,y=-179.000,adj={}},
    {x=-119.781,y=-177.500,adj={}},
    {x=-114.312,y=-174.535,adj={}},
    {x=-108.844,y=-175.576,adj={}},
    {x=-102.906,y=-174.951,adj={}},
    {x=-96.969,y=-174.326,adj={}},
    {x=-91.031,y=-173.701,adj={}},
    {x=-85.094,y=-173.076,adj={}},
    {x=-79.156,y=-172.451,adj={}},
    {x=-75.250,y=-174.274,adj={}},
    {x=-71.344,y=-176.097,adj={}},
    {x=-67.438,y=-177.920,adj={}},
    {x=-64.834,y=-182.086,adj={}},
    {x=-62.229,y=-186.254,adj={}},
    {x=-59.625,y=-190.420,adj={}},
    {x=-59.104,y=-195.368,adj={}},
    {x=-58.584,y=-200.316,adj={}},
    {x=-58.062,y=-205.264,adj={}},
    {x=-60.406,y=-209.170,adj={}},
    {x=-62.750,y=-213.076,adj={}},
    {x=-65.094,y=-216.983,adj={}},
    {x=-60.797,y=-220.108,adj={}},
    {x=-56.500,y=-223.233,adj={}},
    {x=-50.771,y=-223.233,adj={}},
    {x=-45.041,y=-223.233,adj={}},
    {x=-39.312,y=-223.233,adj={}},
    {x=-34.625,y=-219.326,adj={}},
    {x=-29.938,y=-215.420,adj={}},
    {x=-25.250,y=-211.514,adj={}},
    {x=-22.646,y=-206.045,adj={}},
    {x=-20.041,y=-200.576,adj={}},
    {x=-17.438,y=-195.108,adj={}},
    {x=-13.271,y=-191.983,adj={}},
    {x=-9.104,y=-188.858,adj={}},
    {x=-4.938,y=-185.733,adj={}},
    {x=0.010,y=-185.733,adj={}},
    {x=4.959,y=-185.733,adj={}},
    {x=9.906,y=-185.733,adj={}},
    {x=14.203,y=-190.029,adj={}},
    {x=18.500,y=-194.326,adj={}},
    {x=-68.219,y=-221.410,adj={}},
    {x=-71.344,y=-225.836,adj={}},
    {x=-74.469,y=-230.264,adj={}},
    {x=-70.562,y=-234.561,adj={}},
    {x=-66.656,y=-238.858,adj={}},
    {x=-69.000,y=-243.545,adj={}},
    {x=-71.344,y=-248.233,adj={}},
    {x=-76.812,y=-250.967,adj={}},
    {x=-82.281,y=-253.701,adj={}},
    {x=-86.448,y=-251.879,adj={}},
    {x=-90.615,y=-250.055,adj={}},
    {x=-94.781,y=-248.233,adj={}},
    {x=-99.078,y=-251.358,adj={}},
    {x=-103.375,y=-254.483,adj={}},
    {x=-105.979,y=-257.868,adj={}},
    {x=-108.584,y=-261.254,adj={}},
    {x=-111.188,y=-264.639,adj={}},
    {x=-115.875,y=-266.787,adj={}},
    {x=-120.562,y=-268.936,adj={}},
    {x=-125.250,y=-271.084,adj={}},
    {x=-129.938,y=-273.233,adj={}},
    {x=-135.406,y=-272.764,adj={}},
    {x=-140.875,y=-272.295,adj={}},
    {x=-146.344,y=-271.826,adj={}},
    {x=-151.812,y=-271.358,adj={}},
    {x=-157.281,y=-270.889,adj={}},
    {x=-162.750,y=-271.279,adj={}},
    {x=-168.219,y=-271.670,adj={}},
    {x=-173.688,y=-272.061,adj={}},
    {x=-179.156,y=-272.451,adj={}},
    {x=-181.500,y=-266.722,adj={}},
    {x=-183.844,y=-260.993,adj={}},
    {x=-186.188,y=-255.264,adj={}},
    {x=-186.448,y=-249.535,adj={}},
    {x=-186.709,y=-243.805,adj={}},
    {x=-186.969,y=-238.076,adj={}},
    {x=-190.875,y=-234.430,adj={}},
    {x=-194.781,y=-230.785,adj={}},
    {x=-198.688,y=-227.139,adj={}},
    {x=-203.180,y=-225.772,adj={}},
    {x=-207.672,y=-224.404,adj={}},
    {x=-212.164,y=-223.037,adj={}},
    {x=-216.656,y=-221.670,adj={}},
    {x=-221.930,y=-222.451,adj={}},
    {x=-227.203,y=-223.233,adj={}},
    {x=-232.477,y=-224.014,adj={}},
    {x=-237.750,y=-224.795,adj={}},
    {x=-242.633,y=-226.358,adj={}},
    {x=-247.516,y=-227.920,adj={}},
    {x=-252.398,y=-229.483,adj={}},
    {x=-257.281,y=-231.045,adj={}},
    {x=-259.885,y=-235.993,adj={}},
    {x=-262.490,y=-240.941,adj={}},
    {x=-265.094,y=-245.889,adj={}},
    {x=-264.938,y=-251.045,adj={}},
    {x=-264.781,y=-256.201,adj={}},
    {x=-264.625,y=-261.358,adj={}},
    {x=-264.469,y=-266.514,adj={}},
    {x=-264.312,y=-271.670,adj={}},
    {x=-261.773,y=-276.943,adj={}},
    {x=-259.234,y=-282.217,adj={}},
    {x=-256.695,y=-287.490,adj={}},
    {x=-254.156,y=-292.764,adj={}},
    {x=-249.469,y=-294.912,adj={}},
    {x=-244.781,y=-297.061,adj={}},
    {x=-240.094,y=-299.209,adj={}},
    {x=-235.406,y=-301.358,adj={}},
    {x=-230.523,y=-301.162,adj={}},
    {x=-225.641,y=-300.967,adj={}},
    {x=-220.758,y=-300.772,adj={}},
    {x=-215.875,y=-300.576,adj={}},
    {x=-211.188,y=-298.428,adj={}},
    {x=-206.500,y=-296.279,adj={}},
    {x=-201.812,y=-294.131,adj={}},
    {x=-197.125,y=-291.983,adj={}},
    {x=-193.740,y=-287.035,adj={}},
    {x=-190.354,y=-282.086,adj={}},
    {x=-186.969,y=-277.139,adj={}},
    {x=-183.062,y=-274.795,adj={}},
    {x=-259.234,y=-226.748,adj={}},
    {x=-261.188,y=-222.451,adj={}},
    {x=-263.141,y=-218.154,adj={}},
    {x=-265.094,y=-213.858,adj={}},
    {x=-265.094,y=-207.608,adj={}},
    {x=-265.094,y=-201.358,adj={}},
    {x=-265.094,y=-195.108,adj={}},
    {x=-265.094,y=-188.858,adj={}},
    {x=-264.508,y=-182.998,adj={}},
    {x=-263.922,y=-177.139,adj={}},
    {x=-263.336,y=-171.279,adj={}},
    {x=-262.750,y=-165.420,adj={}},
    {x=-262.750,y=-160.993,adj={}},
    {x=-262.750,y=-156.566,adj={}},
    {x=-262.750,y=-152.139,adj={}},
    {x=-262.750,y=-145.889,adj={}},
    {x=-262.750,y=-139.639,adj={}},
    {x=-108.844,y=-270.368,adj={}},
    {x=-106.500,y=-276.097,adj={}},
    {x=-104.156,y=-281.826,adj={}},
    {x=-100.445,y=-285.928,adj={}},
    {x=-96.734,y=-290.029,adj={}},
    {x=-93.023,y=-294.131,adj={}},
    {x=-89.312,y=-298.233,adj={}},
    {x=-83.531,y=-298.389,adj={}},
    {x=-77.750,y=-298.545,adj={}},
    {x=-71.969,y=-298.701,adj={}},
    {x=-66.187,y=-298.857,adj={}},
    {x=-60.406,y=-299.014,adj={}},
    {x=-55.250,y=-299.014,adj={}},
    {x=-50.094,y=-299.014,adj={}},
    {x=-44.938,y=-299.014,adj={}},
    {x=-39.781,y=-299.014,adj={}},
    {x=-34.625,y=-299.014,adj={}},
    {x=-29.547,y=-299.014,adj={}},
    {x=-24.469,y=-299.014,adj={}},
    {x=-19.391,y=-299.014,adj={}},
    {x=-14.312,y=-299.014,adj={}},
    {x=-104.938,y=-287.686,adj={}},
    {x=-105.719,y=-293.545,adj={}},
    {x=-106.500,y=-299.404,adj={}},
    {x=-107.281,y=-305.264,adj={}},
    {x=-107.594,y=-310.576,adj={}},
    {x=-107.906,y=-315.889,adj={}},
    {x=-108.219,y=-321.201,adj={}},
    {x=-108.531,y=-326.514,adj={}},
    {x=-108.844,y=-331.826,adj={}},
    {x=-111.448,y=-337.295,adj={}},
    {x=-114.052,y=-342.764,adj={}},
    {x=-116.656,y=-348.233,adj={}},
    {x=-119.260,y=-352.920,adj={}},
    {x=-121.865,y=-357.608,adj={}},
    {x=-124.469,y=-362.295,adj={}},
    {x=21.885,y=-190.941,adj={}},
    {x=25.271,y=-187.555,adj={}},
    {x=28.656,y=-184.170,adj={}},
    {x=33.344,y=-184.430,adj={}},
    {x=38.031,y=-184.691,adj={}},
    {x=42.719,y=-184.951,adj={}},
    {x=46.365,y=-187.816,adj={}},
    {x=50.010,y=-190.680,adj={}},
    {x=53.656,y=-193.545,adj={}},
    {x=55.479,y=-198.493,adj={}},
    {x=57.302,y=-203.441,adj={}},
    {x=59.125,y=-208.389,adj={}},
    {x=58.539,y=-214.053,adj={}},
    {x=57.953,y=-219.717,adj={}},
    {x=57.367,y=-225.381,adj={}},
    {x=56.781,y=-231.045,adj={}},
    {x=57.172,y=-236.514,adj={}},
    {x=57.562,y=-241.983,adj={}},
    {x=57.953,y=-247.451,adj={}},
    {x=58.344,y=-252.920,adj={}},
    {x=58.604,y=-258.649,adj={}},
    {x=58.865,y=-264.379,adj={}},
    {x=59.125,y=-270.108,adj={}},
    {x=63.812,y=-268.805,adj={}},
    {x=68.500,y=-267.504,adj={}},
    {x=73.188,y=-266.201,adj={}},
    {x=77.680,y=-263.662,adj={}},
    {x=82.172,y=-261.123,adj={}},
    {x=86.664,y=-258.584,adj={}},
    {x=91.156,y=-256.045,adj={}},
    {x=93.891,y=-251.553,adj={}},
    {x=96.625,y=-247.061,adj={}},
    {x=99.359,y=-242.568,adj={}},
    {x=102.094,y=-238.076,adj={}},
    {x=105.609,y=-232.998,adj={}},
    {x=109.125,y=-227.920,adj={}},
    {x=113.031,y=-226.358,adj={}},
    {x=116.938,y=-224.795,adj={}},
    {x=120.844,y=-223.233,adj={}},
    {x=126.312,y=-225.576,adj={}},
    {x=131.781,y=-227.920,adj={}},
    {x=135.297,y=-231.826,adj={}},
    {x=138.812,y=-235.733,adj={}},
    {x=139.203,y=-240.420,adj={}},
    {x=139.594,y=-245.108,adj={}},
    {x=139.984,y=-249.795,adj={}},
    {x=140.375,y=-254.483,adj={}},
    {x=140.961,y=-259.561,adj={}},
    {x=141.547,y=-264.639,adj={}},
    {x=142.133,y=-269.717,adj={}},
    {x=142.719,y=-274.795,adj={}},
    {x=144.477,y=-279.873,adj={}},
    {x=146.234,y=-284.951,adj={}},
    {x=147.992,y=-290.029,adj={}},
    {x=149.750,y=-295.108,adj={}},
    {x=154.959,y=-296.670,adj={}},
    {x=160.166,y=-298.233,adj={}},
    {x=165.375,y=-299.795,adj={}},
    {x=170.062,y=-299.795,adj={}},
    {x=174.750,y=-299.795,adj={}},
    {x=58.813,y=-275.733,adj={}},
    {x=58.500,y=-281.357,adj={}},
    {x=58.187,y=-286.983,adj={}},
    {x=57.875,y=-292.607,adj={}},
    {x=57.562,y=-298.233,adj={}},
    {x=56.977,y=-303.311,adj={}},
    {x=56.391,y=-308.389,adj={}},
    {x=55.805,y=-313.467,adj={}},
    {x=55.219,y=-318.545,adj={}},
    {x=52.094,y=-323.493,adj={}},
    {x=48.969,y=-328.441,adj={}},
    {x=45.844,y=-333.389,adj={}},
    {x=40.896,y=-334.430,adj={}},
    {x=35.948,y=-335.472,adj={}},
    {x=31.000,y=-336.514,adj={}},
    {x=25.531,y=-336.514,adj={}},
    {x=20.062,y=-336.514,adj={}},
    {x=14.594,y=-336.514,adj={}},
    {x=9.125,y=-336.514,adj={}},
    {x=4.438,y=-334.691,adj={}},
    {x=-0.250,y=-332.868,adj={}},
    {x=-4.938,y=-331.045,adj={}},
    {x=-8.062,y=-326.358,adj={}},
    {x=-11.188,y=-321.670,adj={}},
    {x=-14.312,y=-316.983,adj={}},
    {x=-14.312,y=-310.993,adj={}},
    {x=-14.312,y=-305.004,adj={}},
}
local tomb_edges={
    {1,2},
    {2,3},
    {3,4},
    {4,5},
    {5,6},
    {6,7},
    {7,8},
    {8,9},
    {9,10},
    {10,11},
    {11,12},
    {12,13},
    {13,14},
    {14,15},
    {15,16},
    {16,17},
    {17,18},
    {18,19},
    {19,20},
    {20,21},
    {21,22},
    {22,23},
    {23,24},
    {24,25},
    {25,26},
    {26,27},
    {27,28},
    {28,29},
    {29,30},
    {30,31},
    {31,32},
    {32,33},
    {33,34},
    {34,35},
    {35,36},
    {36,37},
    {37,38},
    {38,39},
    {38,58},
    {39,40},
    {40,41},
    {41,42},
    {42,43},
    {43,44},
    {44,45},
    {45,46},
    {46,47},
    {47,48},
    {48,49},
    {49,50},
    {50,51},
    {51,52},
    {52,53},
    {53,54},
    {54,55},
    {55,56},
    {56,57},
    {57,190},
    {58,59},
    {59,60},
    {60,61},
    {61,62},
    {62,63},
    {63,64},
    {64,65},
    {65,66},
    {66,67},
    {67,68},
    {68,69},
    {69,70},
    {70,71},
    {71,72},
    {72,73},
    {73,74},
    {74,75},
    {74,154},
    {75,76},
    {76,77},
    {77,78},
    {78,79},
    {79,80},
    {80,81},
    {81,82},
    {82,83},
    {83,84},
    {84,85},
    {85,86},
    {86,87},
    {87,88},
    {87,136},
    {88,89},
    {89,90},
    {90,91},
    {91,92},
    {92,93},
    {93,94},
    {94,95},
    {95,96},
    {96,97},
    {97,98},
    {98,99},
    {99,100},
    {100,101},
    {101,102},
    {102,103},
    {103,104},
    {104,105},
    {105,106},
    {106,107},
    {107,108},
    {108,109},
    {108,137},
    {109,110},
    {110,111},
    {111,112},
    {112,113},
    {113,114},
    {114,115},
    {115,116},
    {116,117},
    {117,118},
    {118,119},
    {119,120},
    {120,121},
    {121,122},
    {122,123},
    {123,124},
    {124,125},
    {125,126},
    {126,127},
    {127,128},
    {128,129},
    {129,130},
    {130,131},
    {131,132},
    {132,133},
    {133,134},
    {134,135},
    {135,136},
    {137,138},
    {138,139},
    {139,140},
    {140,141},
    {141,142},
    {142,143},
    {143,144},
    {144,145},
    {145,146},
    {146,147},
    {147,148},
    {148,149},
    {149,150},
    {150,151},
    {151,152},
    {152,153},
    {154,155},
    {155,156},
    {156,157},
    {156,175},
    {157,158},
    {158,159},
    {159,160},
    {160,161},
    {161,162},
    {162,163},
    {163,164},
    {164,165},
    {165,166},
    {166,167},
    {167,168},
    {168,169},
    {169,170},
    {170,171},
    {171,172},
    {172,173},
    {173,174},
    {174,276},
    {175,176},
    {176,177},
    {177,178},
    {178,179},
    {179,180},
    {180,181},
    {181,182},
    {182,183},
    {183,184},
    {184,185},
    {185,186},
    {186,187},
    {187,188},
    {188,189},
    {190,191},
    {191,192},
    {192,193},
    {193,194},
    {194,195},
    {195,196},
    {196,197},
    {197,198},
    {198,199},
    {199,200},
    {200,201},
    {201,202},
    {202,203},
    {203,204},
    {204,205},
    {205,206},
    {206,207},
    {207,208},
    {208,209},
    {209,210},
    {210,211},
    {211,212},
    {212,213},
    {212,250},
    {213,214},
    {214,215},
    {215,216},
    {216,217},
    {217,218},
    {218,219},
    {219,220},
    {220,221},
    {221,222},
    {222,223},
    {223,224},
    {224,225},
    {225,226},
    {226,227},
    {227,228},
    {228,229},
    {229,230},
    {230,231},
    {231,232},
    {232,233},
    {233,234},
    {234,235},
    {235,236},
    {236,237},
    {237,238},
    {238,239},
    {239,240},
    {240,241},
    {241,242},
    {242,243},
    {243,244},
    {244,245},
    {245,246},
    {246,247},
    {247,248},
    {248,249},
    {250,251},
    {251,252},
    {252,253},
    {253,254},
    {254,255},
    {255,256},
    {256,257},
    {257,258},
    {258,259},
    {259,260},
    {260,261},
    {261,262},
    {262,263},
    {263,264},
    {264,265},
    {265,266},
    {266,267},
    {267,268},
    {268,269},
    {269,270},
    {270,271},
    {271,272},
    {272,273},
    {273,274},
    {274,275},
    {275,276},
}
-- Keep steering targets close together, especially at corners.
local dense={}
for _,e in ipairs(tomb_edges) do
    local a,b=tomb_nodes[e[1]],tomb_nodes[e[2]]
    local count=math.ceil(distance(a.x,a.y,b.x,b.y)/1.5)
    local prev=e[1]
    for j=1,count-1 do
        local f=j/count
        tomb_nodes[#tomb_nodes+1]={x=a.x+(b.x-a.x)*f,y=a.y+(b.y-a.y)*f,adj={}}
        dense[#dense+1]={prev,#tomb_nodes}; prev=#tomb_nodes
    end
    dense[#dense+1]={prev,e[2]}
end
tomb_edges=dense
for _,e in ipairs(tomb_edges) do table.insert(tomb_nodes[e[1]].adj,e[2]); table.insert(tomb_nodes[e[2]].adj,e[1]) end
local function tomb_nearest(x,y)
    local best,d
    for i,n in ipairs(tomb_nodes) do local v=distance(x,y,n.x,n.y); if not d or v<d then best,d=i,v end end
    return best,d
end
-- Match projected position on a segment, preferring the last directed edge
-- and its immediate continuation when the geometry is ambiguous.
local function match_segment(m,cp,dx,dy)
    local best,score,dist
    for _,e in ipairs(tomb_edges) do
        for k=1,2 do
            local a,b=e[k],e[3-k]
            local u,v=tomb_nodes[a],tomb_nodes[b]
            local vx,vy=v.x-u.x,v.y-u.y
            local len=math.sqrt(vx*vx+vy*vy)
            if len>0.001 then
                local f=math.max(0,math.min(1,((m.x-u.x)*vx+(m.y-u.y)*vy)/(len*len)))
                local d=distance(m.x,m.y,u.x+f*vx,u.y+f*vy)
                local rank=d
                if dx then rank=rank-0.20*(dx*vx+dy*vy)/len end
                if not cp and not dx and k==1 then rank=rank-0.05 end
                if cp then
                    if a==cp.from and b==cp.goal then rank=rank-1.2
                    elseif a==cp.goal and b~=cp.from then rank=rank-0.9
                    elseif cp.plan then
                        local prev=cp.goal
                        for _,next_id in ipairs(cp.plan) do
                            if a==prev and b==next_id then rank=rank-0.85; break end
                            prev=next_id
                        end
                    elseif cp.visited[a] and not cp.visited[b] then rank=rank-0.25 end
                end
                if d<=2.5 and (not score or rank<score) then
                    best,score,dist={from=a,goal=b,f=f},rank,d
                end
            end
        end
    end
    return best,dist
end
local recent, motion
-- Successful detours are retained for this addon session only.
local detours={}
local function recovery_leg(r,x,y,now)
    r.x,r.y,r.time=x,y,now
    r.progress=nil
end
-- Entity positions are a collision hint, not a collision mesh. Never steer
-- off the route to avoid an entity; wait and retry the same direction.
local function blocking_entity(m,x,y,t)
    local dx,dy=x-m.x,y-m.y
    local len=math.sqrt(dx*dx+dy*dy)
    if len<0.1 or not windower.ffxi.get_mob_array then return nil end
    dx,dy=dx/len,dy/len
    local best,bd
    for _,e in pairs(windower.ffxi.get_mob_array() or {}) do
        if e.id and e.id~=m.id and (not t or e.id~=t.id) and e.valid_target
            and type(e.x)=='number' and type(e.y)=='number' and type(e.z)=='number'
            and math.abs(e.z-(m.z or 0))<1.5 and (not e.hpp or e.hpp>0) then
            local ex,ey=e.x-m.x,e.y-m.y
            local along=ex*dx+ey*dy
            local lateral=math.abs(ex*dy-ey*dx)
            local d=math.sqrt(ex*ex+ey*ey)
            if along>=-0.25 and along<=math.min(len+0.5,2.5) and lateral<=1.1 and d<=2.5
                and (not bd or d<bd) then best,bd=e,d end
        end
    end
    return best
end
-- Called before wall recovery on stalled movement, and while a wait is active.
-- Returns true when this tick is handled. A bounded retry avoids endless waiting.
local function entity_wait(q,m,x,y,t,now,stalled)
    local w=q.entity_wait
    if w and (distance(m.x,m.y,w.x,w.y)>0.7 or distance(x,y,w.gx,w.gy)>0.7) then
        q.entity_wait=nil; w=nil
    end
    if not w and not stalled then return false end
    local e=blocking_entity(m,x,y,t)
    if not e then q.entity_wait=nil; return false end
    if not w then
        w={x=m.x,y=m.y,gx=x,gy=y,start=now,until_time=now+0.8}
        q.entity_wait=w
        say('Possible entity obstruction: '..(e.name or '?')..'; waiting before retrying route.')
    end
    if now-w.start>=8 then finish('Entity still obstructing route; stopped without steering into walls. Retry search when clear.'); return true end
    q.progress={x=m.x,y=m.y,time=now}; q.since=now; q.retry=nil
    if q.goal and type(q.goal)=='table' then q.goal.time=now end
    if q.fail then q.fail=0 end
    if now<w.until_time then stopmove()
    else
        windower.ffxi.run(x-m.x,y-m.y); running=true
        if now>=w.until_time+1.4 then w.until_time=now+0.8 end
    end
    return true
end
local function tomb_tick(m,t,now)
    if not S.map then
        local cp=checkpoint and checkpoint.zone==S.zone and checkpoint.name:lower()==S.name:lower() and checkpoint or nil
        local dx,dy
        if motion and motion.zone==S.zone and now-motion.time<8 then dx,dy=motion.dx,motion.dy end
        local edge,d=match_segment(m,cp,dx,dy)
        if not edge or math.abs((m.z or 999)-7.5)>3 then return finish('No reliable nearby Tomb segment; move to corridor center or use //pn search free.') end
        local visited=cp and cp.visited or {}
        visited[edge.from]=true
        S.map={goal=edge.goal,from=edge.from,origin={x=m.x,y=m.y},visited=visited,since=now,progress={x=m.x,y=m.y,time=now}}
        say(string.format('%s Tomb route at segment %d -> %d (%.1f yalms from centerline).',cp and 'Resuming' or 'Joining',edge.from,edge.goal,d))
    end
    local q=S.map
    if not t then q.target_planned=nil end
    if math.abs((m.z or 999)-7.5)>3 then return finish('Left calibrated elevation; stopped.') end
    local n=tomb_nodes[q.goal]
    -- Directed edge, not the vector back to a missed waypoint.
    local function heading()
        local origin=q.from and tomb_nodes[q.from] or q.origin
        local dx,dy=n.x-origin.x,n.y-origin.y
        local len=math.sqrt(dx*dx+dy*dy)
        if len<0.001 then return 0,0 end
        return dx/len,dy/len
    end
    local function passed()
        local dx,dy=heading()
        local x,y=m.x-n.x,m.y-n.y
        return (dx~=0 or dy~=0) and x*dx+y*dy>=0 and math.abs(x*dy-y*dx)<=2.5
    end
    if not q.direct and entity_wait(q,m,n.x,n.y,t,now,q.retry or now-q.progress.time>=2.5 and distance(m.x,m.y,q.progress.x,q.progress.y)<0.35) then
        q.recovery=nil; return
    end
    if q.recovery then
        local r=q.recovery
        local dx,dy=r.dx,r.dy
        local remaining=(r.x-m.x)*dx+(r.y-m.y)*dy
        local reached=distance(m.x,m.y,r.x,r.y)<0.55 or (r.stage~='retreat' and remaining<=0)
        if not r.progress then r.progress={x=m.x,y=m.y,time=now} end
        if distance(m.x,m.y,r.progress.x,r.progress.y)>=0.35 then r.progress={x=m.x,y=m.y,time=now} end
        if entity_wait(q,m,n.x,n.y,t,now,now-r.progress.time>=2.5) then q.recovery=nil; return end
        if passed() and r.stage~='retreat' and reached then
            q.recovery=nil; q.retry=nil; q.progress={x=m.x,y=m.y,time=now}
        elseif not reached and now-r.progress.time<2.5 and now-r.time<8 then
            if r.stage=='retreat' then windower.ffxi.run(r.x-m.x,r.y-m.y)
            else windower.ffxi.run(dx,dy) end
            running=true; return
        else
            stopmove(); q.recovery=nil
            q.retry=not reached
            q.progress={x=m.x,y=m.y,time=now}; q.since=now
            if reached then
                if r.side then q.preferred_side=r.side end
                say('Recovery probe complete; advancing along route.')
            end
        end
    end
    if q.direct then
        if not t then return finish('Target lost during final approach; retry search.') end
        n=t
        if entity_wait(q,m,n.x,n.y,t,now,now-q.progress.time>=2.5 and distance(m.x,m.y,q.progress.x,q.progress.y)<0.35) then return end
    end
    if not q.direct and (distance(m.x,m.y,n.x,n.y)<0.55 or passed()) then
        stopmove(); q.visited[q.goal]=true
        local start=q.goal
        local target,td
        if t and math.abs((t.z or 999)-(m.z or 0))<2 then target,td=tomb_nearest(t.x,t.y) end
        if target and td<=3 and distance(m.x,m.y,t.x,t.y)<=5 then
            q.direct=true; n=t
        else
            -- A newly detected target is an explicit reason to plan once again.
            if target and td<=5 and not q.target_planned then q.plan=nil; q.target_planned=true end
            if not q.plan or #q.plan==0 then
                local queue={start}; local seen={[start]=true}; local parent={}; local idx=1
                local chosen
                -- Continue forward along a corridor before considering a reversal.
                if not (target and td<=5) then
                    local prev,cur=q.from,start
                    local plan={}; local used={[start]=true}
                    while true do
                        local next_id,count=nil,0
                        for _,v in ipairs(tomb_nodes[cur].adj) do
                            if v~=prev and not used[v] and not q.visited[v] then next_id=v; count=count+1 end
                        end
                        if count~=1 then break end
                        plan[#plan+1]=next_id; used[next_id]=true; prev,cur=cur,next_id
                    end
                    if #plan>0 then q.plan=plan end
                end
                if not q.plan or #q.plan==0 then
                    while idx<=#queue do
                        local a=queue[idx]; idx=idx+1
                        if a~=start and ((target and td<=5 and a==target) or (not (target and td<=5) and not q.visited[a])) then chosen=a; break end
                        for _,v in ipairs(tomb_nodes[a].adj) do
                            if not seen[v] then seen[v]=true; parent[v]=a; queue[#queue+1]=v end
                        end
                    end
                    if not chosen then return finish('Mapped corridors searched; target not reached. Move manually or use //pn search free.') end
                    q.plan={}; local a=chosen
                    while a~=start do table.insert(q.plan,1,a); a=parent[a] end
                end
            end
            q.from=start; q.goal=table.remove(q.plan,1); n=tomb_nodes[q.goal]
        end
        q.attempts=0; q.retry=nil; q.since=now; q.progress={x=m.x,y=m.y,time=now}
    end
    if q.retry or now-q.progress.time>=2.5 then
        local moved=distance(m.x,m.y,q.progress.x,q.progress.y)
        local gained=distance(q.progress.x,q.progress.y,n.x,n.y)-distance(m.x,m.y,n.x,n.y)
        if q.retry or moved<0.35 or now-q.since>20 then
            q.retry=nil
            stopmove(); q.attempts=(q.attempts or 0)+1
            if q.direct or q.attempts>8 then return finish(string.format('Mapped path blocked; goal %s (%.3f, %.3f), current (%.3f, %.3f, %.3f).', tostring(q.goal), n.x,n.y,m.x,m.y,m.z or 0)) end
            if q.from then detours[q.from..':'..q.goal]=nil end
            local dx,dy=heading()
            if dx==0 and dy==0 then return finish('No reliable forward heading; stopped.') end
            local side=q.preferred_side or 1
            local angles={60*side,-60*side,75*side,-75*side,45*side,-45*side,0,0}
            local angle=angles[q.attempts]*math.pi/180
            local stage=q.attempts>=7 and 'retreat' or 'angled'
            local length=stage=='retreat' and -0.8 or 1.2
            local ux,uy=dx*math.cos(angle)-dy*math.sin(angle),dy*math.cos(angle)+dx*math.sin(angle)
            q.recovery={stage=stage,side=stage=='angled' and (angle>0 and 1 or -1) or nil,dx=ux,dy=uy,x=m.x+ux*length,y=m.y+uy*length,time=now}
            q.since=now
            say(string.format('Recovery %d/8: %s, angle %d, route vector %.2f %.2f',q.attempts,stage,angles[q.attempts],dx,dy))
            return
        end
        q.progress={x=m.x,y=m.y,time=now}
    end
    if not q.direct then
        local dx,dy=heading()
        if (n.x-m.x)*dx+(n.y-m.y)*dy<0 then
            q.retry=true; stopmove(); return
        end
    end
    windower.ffxi.run(n.x-m.x,n.y-m.y); running=true
end

-- Geometry-derived floor grid; no blind wall recovery in this mode.
local geometry, geo_checkpoint
local function geo_tick(m,t,now)
    if not geometry then
        local ok,g=pcall(dofile,windower.addon_path..'geometry.lua')
        if not ok then return finish('Geometry module unavailable; use //pn search legacy.') end
        geometry=g.load(windower.addon_path..'data/geometry190.txt')
        if not geometry then return finish('Geometry data unavailable; use //pn search legacy.') end
    end
    local G=geometry
    if not S.geo then
        local c=G.near(m,1.5)
        if not c or not G.motion(m,c) then return finish('Outside validated floor grid; move to corridor center and retry.') end
        local old=S.phase~='return' and geo_checkpoint
        S.geo={visited=old and old.name==S.name and old.visited or {},blocked={},edges={},trail={},escape_used={},progress={x=m.x,y=m.y,time=now}}
        if S.phase~='return' then geo_checkpoint={name=S.name,visited=S.geo.visited} end
        say('Geometry search: matched walkable floor; planning connected route.')
    end
    local q=S.geo
    local c=G.near(m,1.5)
    if not c then return finish('Left validated floor grid; stopped.') end
    local remembered=last_seen and last_seen.name==S.name:lower() and last_seen.zone==S.zone and now-last_seen.time<=120 and last_seen or nil
    local mode=t and 'live' or remembered and 'last known' or 'exploration'
    if mode=='last known' and distance(m.x,m.y,remembered.x,remembered.y)<=2 and math.abs(m.z-remembered.z)<2 then
        last_seen=nil; remembered=nil; q.local_search={x=m.x,y=m.y,z=m.z,time=now}; mode='local search'
    elseif mode=='exploration' and q.local_search and now-q.local_search.time<20 then mode='local search' end
    if t then q.local_search=nil end
    if q.mode~=mode then
        stopmove(); q.path=nil; q.target=nil; q.retreat=nil; q.mode=mode; q.heading=nil
        q.retry_at=nil; q.target_retries=0
        say('Navigation mode: '..(S.phase=='return' and 'waypoint' or mode)..'.')
    end
    -- Retreat only along a previously traversed, still validated leg.
    if q.retreat then
        local r=q.retreat
        if distance(m.x,m.y,r.x,r.y)<.65 then
            stopmove(); q.retreat=nil; q.path=nil; q.progress={x=m.x,y=m.y,time=now}; q.retry_at=now+0.5; return
        end
        if now-r.time>8 or not G.motion(m,r) or not G.exit_leg(m,r) then
            return finish('Recovery could not reach validated floor; move manually and retry.')
        end
        windower.ffxi.run(r.x-m.x,r.y-m.y); running=true; return
    end
    local focused=mode=='live' or mode=='last known'
    local destination=t or remembered
    local target=focused and G.near(destination,3) or nil
    if target and G.exit_depth(target)>0 then target=nil end
    if S.phase=='return' and (not target or distance(t.x,t.y,target.x,target.y)>1.25) then return finish('Mark outside usable grid.') end
    if focused and not target then
        stopmove(); q.path=nil
        if not q.retry_at or now>=q.retry_at then say('Target detected or remembered, but no safe floor match; waiting.'); q.retry_at=now+3 end
        return
    end
    if target and (not q.target or distance(target.x,target.y,q.target.x,q.target.y)>1.5) then
        q.path=nil; q.target=target; q.retry_at=nil; q.target_retries=0
    end
    if not focused then q.target=nil end
    if not q.path then
        if q.retry_at and now<q.retry_at then return end
        if not G.motion(m,c) then return finish('Cannot safely join floor grid; move toward corridor center.') end
        G.mark(q.visited,c)
        q.path=G.plan(c,q.target,q.visited,q.blocked,focused and nil or q.heading,q.edges,mode=='local search' and q.local_search or nil)
        if not q.path then
            if focused then
                stopmove(); q.target_retries=(q.target_retries or 0)+1
                if q.target_retries>=4 then return finish('Target route unavailable after retries; stopped rather than exploring away.') end
                q.retry_at=now+2; say('Target route unavailable; retrying without exploration fallback.'); return
            end
            if mode=='local search' then q.local_search=nil; return end
            return finish('No connected unexplored geometry route found.')
        end
        q.index=distance(m.x,m.y,c.x,c.y)>.85 and G.exit_leg(m,c) and 1 or 2; q.progress={x=m.x,y=m.y,time=now}; q.entity_wait=nil
    end
    local n=q.path[q.index]
    while n and distance(m.x,m.y,n.x,n.y)<.85 and not G.denied(c,n,q.blocked,q.edges) do
        G.mark(q.visited,n); q.index=q.index+1; n=q.path[q.index]
    end
    if not n then
        stopmove(); q.path=nil
        if S.phase=='return' then return finish('Grid route ended outside arrival tolerance.') end
        if focused then
            if mode=='last known' then last_seen=nil; q.local_search={x=m.x,y=m.y,z=m.z,time=now}
            else q.retry_at=now+1 end
        end
        return
    end
    -- Prefer forward progress; never chase a passed waypoint if a later leg is safe.
    for j=math.min(#q.path,q.index+2),q.index+1,-1 do
        local v=q.path[j]
        if distance(m.x,m.y,v.x,v.y)<=2 and G.exit_leg(m,v) and G.motion(m,v) and G.shortcut(c,v,q.blocked,q.edges) then
            q.index=j; n=v; break
        end
    end
    if not G.exit_leg(m,n) or not G.motion(m,n) or not G.shortcut(c,n,q.blocked,q.edges) then
        stopmove(); q.failures=(q.failures or 0)+1
        say(string.format('Unsafe leg: %.3f %.3f %.3f -> %.3f %.3f %.3f; replan %d/8',m.x,m.y,m.z,n.x,n.y,n.z,q.failures))
        G.block_leg(c,n,q.edges)
        local alternative
        for i=#q.trail,1,-1 do
            local r=q.trail[i]; local d=distance(m.x,m.y,r.x,r.y)
            local v=G.near(r,.8)
            if v and d>=2.5 and d<=6 and not q.escape_used[G.key(v.i,v.j)] and G.motion(m,r) and G.exit_leg(m,r) then alternative=r; break end
        end
        alternative=alternative or G.escape(m,c,q.blocked,q.edges,q.escape_used)
        if alternative then
            local v=G.near(alternative,.8)
            if v then q.escape_used[G.key(v.i,v.j)]=true end
            q.retreat={x=alternative.x,y=alternative.y,z=alternative.z,time=now}
            q.heading=nil
            say('Recovering toward a new validated floor position.')
        end
        if q.failures>=8 then return finish('Repeated unsafe geometry legs; stopped safely.') end
        if not alternative then return finish('No distinct validated recovery position; move manually and retry.') end
        q.path=nil; return
    end
    local stalled=now-q.progress.time>=2.5 and distance(m.x,m.y,q.progress.x,q.progress.y)<.35
    if entity_wait(q,m,n.x,n.y,t,now,stalled) then return end
    if stalled then
        stopmove(); G.block_leg(c,n,q.edges); q.path=nil
        q.failures=(q.failures or 0)+1
        q.obstructions=(q.obstructions or 0)+1
        say(string.format('Obstruction at %.3f %.3f %.3f; recovery %d/8',m.x,m.y,m.z,q.failures))
        if q.failures>=8 or q.obstructions>=24 then return finish('Geometry recovery limit reached; stopped safely.') end
        if q.failures>=1 then
            for i=#q.trail,1,-1 do
                local r=q.trail[i]; local d=distance(m.x,m.y,r.x,r.y)
                local v=G.near(r,.8)
                if v and not q.escape_used[G.key(v.i,v.j)] and d>=2.5 and d<=6 and G.motion(m,r) and G.exit_leg(m,r) then
                    q.escape_used[G.key(v.i,v.j)]=true
                    q.retreat={x=r.x,y=r.y,z=r.z,time=now}; q.heading=nil
                    say('Returning to last traversed floor before replanning.'); break
                end
            end
        end
        return
    end
    if distance(m.x,m.y,q.progress.x,q.progress.y)>=.35 then
        q.progress={x=m.x,y=m.y,time=now}
        local last=q.trail[#q.trail]
        if not last or distance(m.x,m.y,last.x,last.y)>=.7 then
            q.trail[#q.trail+1]={x=m.x,y=m.y,z=m.z}
            if #q.trail>16 then table.remove(q.trail,1) end
        end
        if not q.anchor then q.anchor={x=m.x,y=m.y} end
        if distance(m.x,m.y,q.anchor.x,q.anchor.y)>=5 then q.failures=0; q.escape_used={}; q.anchor={x=m.x,y=m.y} end
    end
    local dx,dy=n.x-m.x,n.y-m.y
    local len=math.sqrt(dx*dx+dy*dy)
    if len>.1 then q.heading={x=dx/len,y=dy/len} end
    windower.ffxi.run(dx,dy); running=true
end
-- Entrance-only route owned by PlayerNav. Reference: AutoAttack nav.lua / aa_routes.lua.
local entry_points={}
local ef=io.open(windower.addon_path..'data/tomb_entry.txt','r')
if ef then
    for line in ef:lines() do
        local x,y=line:match('^([%d%.%-]+),([%d%.%-]+)$')
        if x and y then entry_points[#entry_points+1]={x=tonumber(x),y=tonumber(y)} end
    end
    ef:close()
end
local function entrance_arrived(m)
    return m and m.z and math.abs(m.z-7.297)<0.8 and distance(m.x,m.y,-81.5,-127.92)<3
end
local function entry_tick(m)
    local e=S.entry; local now=clock()
    if not m or not m.x or not m.y then stopmove(); return end
    if e.stage~='walk' and entrance_arrived(m) then
        S.approach_done=true; S.phase='ready'; S.settle=os.time()+3
        S.protect_at=nil; S.protect_sent=nil; S.protect_confirm=nil; S.protect_stage=nil; S.protect_clear=nil
        say('Deep entrance confirmed; preparing protection before player search.'); return
    end
    if e.stage=='walk' then
        local p=windower.ffxi.get_player()
        if not p or p.status~=0 then stopmove(); return end
        local n=entry_points[e.i]
        while n and distance(m.x,m.y,n.x,n.y)<1.5 do
            e.i=e.i+1; n=entry_points[e.i]
        end
        if not n then
            stopmove(); e.stage='target'; e.at=now; e.tries=0; return
        end
        if not e.progress or distance(m.x,m.y,e.progress.x,e.progress.y)>.5 then e.progress={x=m.x,y=m.y,t=now} end
        if now-e.progress.t>8 then return finish(string.format('Entrance approach blocked at point %d (%.2f, %.2f); stopped.',e.i,m.x,m.y)) end
        windower.ffxi.run(n.x-m.x,n.y-m.y); running=true
    elseif e.stage=='target' and now>=e.at then
        local npc=windower.ffxi.get_mob_by_index(548)
        if not npc or npc.name~='???' or not npc.valid_target or not npc.x or distance(m.x,m.y,npc.x,npc.y)>6 then return finish('Correct entrance NPC not in reach; stopped.') end
        local t=windower.ffxi.get_mob_by_target('t')
        if t and t.id==npc.id then
            windower.send_command('setkey enter down; wait 0.1; setkey enter up')
            e.stage='menu'; e.at=now+1.5; e.timeout=now+12
            say('Entrance activated; waiting for event state.'); return
        end
        if e.tries>=4 then return finish('Could not target correct entrance ???; target it manually and retry.') end
        e.tries=e.tries+1; e.at=now+.8
        windower.ffxi.turn(-math.atan2(npc.y-m.y,npc.x-m.x))
        windower.send_command(e.tries%2==1 and 'input /target "???"' or 'input /targetnpc')
    elseif e.stage=='menu' and now>=e.at then
        local p=windower.ffxi.get_player()
        if p and p.status==4 then
            if not e.menu_ready then e.menu_ready=now+0.5; return end
            if now<e.menu_ready then return end
            windower.send_command('setkey up down; wait 0.1; setkey up up; wait 0.3; setkey enter down; wait 0.1; setkey enter up')
            e.stage='verify'; e.at=now+30
        else
            e.menu_ready=nil
            if now>=e.timeout then return finish('Entrance event not confirmed; select Yes manually and retry.') end
        end
    elseif e.stage=='verify' and now>=e.at then
        return finish('Entrance landing not confirmed; complete the menu manually and retry.')
    end
end
local function route(z)
    if not S or not res.zones[z] then return finish('Invalid or unknown zone.') end
    save_target(S.name)
    S.zone=z; S.deadline=os.time()+900
    if z==zone() then S.phase='ready'; if not S.auto_farm then say('Target zone reached. Use //pn search to start local movement, or //pn follow '..S.name..' if nearby.') end
    else S.phase='travel'; S.used_travel=true; say('Delegating travel to AutoAttack: '..res.zones[z].en); aa('nav #z'..z) end
end
local function locate(name, auto_farm)
    if not name or not name:match('^%a+$') then return say('Enter a character name.') end
    if S then return say('Stop the current task first with //pn stop.') end
    S={name=name,auto_farm=auto_farm,phase='query',deadline=os.time()+20,nonce=tostring(math.random(100000,999999))}
    if mob(name) then return route(zone()) end
    for _,p in pairs(windower.ffxi.get_party() or {}) do
        if type(p)=='table' and p.name and p.name:lower()==name:lower() and tonumber(p.zone) and tonumber(p.zone)>0 then return route(tonumber(p.zone)) end
    end
    say('Requesting zone only via existing AutoAttack friend protocol.')
    windower.send_command('input /tell '..name..' aa~q '..S.nonce)
end
local function startsearch(follow,free)
    if not S or S.phase~='ready' then return say('Use //pn find <name> first, and finish AutoAttack travel.') end
    if zone()~=S.zone then return finish('Zone changed; locate again.') end
    if S.used_travel then aa('stop') end
    S.phase=follow and 'follow' or 'search'; S.deadline=os.time()+300
    S.map=nil; S.free=free; S.begin=os.time()+2; S.visited={}; S.heading=0; S.steps=0; S.fail=0; S.progress=nil; S.goal=nil; S.nodes={}; S.node=nil; S.back=false; S.lastpos=nil; S.blocked=0
    say('Local movement starts in two seconds. //pn stop cancels. Search is bounded and experimental.')
end
windower.register_event('chat message',function(message,sender,mode)
    if previewState.friends then previewState.friends.receive(message,sender,mode) end
    if not S or S.phase~='query' or mode~=3 or not sender or sender:lower()~=S.name:lower() then return end
    local n,z=(message or ''):match('^[Aa][Aa]~[Rr]%s+(%d+)%s+z(%d+)%s')
    if n==S.nonce then route(tonumber(z)) end
end)
local quiet = assert(loadfile(windower.addon_path..'modules/quiet.lua'))()(say,ensure_diagnostics)
windower.register_event('incoming text',quiet.incoming_text)

-- A session-only coordinate never becomes a player name, checkpoint, or farm target.
local mark
local destinations=assert(loadfile(windower.addon_path..'modules/destinations.lua'))().open(windower.addon_path..'data/destinations.tsv')
local locations=assert(loadfile(windower.addon_path..'modules/locations.lua'))()
local function position()
    local m=windower.ffxi.get_mob_by_target('me')
    local p=windower.ffxi.get_player()
    if previewState.mounts.mobile(p) and m and type(m.x)=='number' and type(m.y)=='number' and type(m.z)=='number' then return m end
end
-- The peer protocol never asks AutoAttack to run commands. Import only a
-- literal friend list from an existing local configuration, on first run.
do
    local codec=assert(loadfile(windower.addon_path..'modules/mark_code.lua'))()
    previewState.markCode=codec
    local function selfName()
        local info,p=windower.ffxi.get_info(),windower.ffxi.get_player()
        if info and info.logged_in~=false and p then return p.name end
    end
    local function validZone(z) return type(z)=='number' and res.zones and res.zones[z]~=nil end
    local function uniqueSave(name,p)
        local candidate=name
        for i=2,1000 do
            if not destinations.get(candidate) then
                local ok,why=destinations.save(candidate,p)
                return ok,ok and candidate or why
            end
            candidate=name..' '..i
        end
        return nil,'Too many marks with that name.'
    end
    previewState.saveUnique=uniqueSave
    previewState.validZone=validZone
    previewState.friends=assert(loadfile(windower.addon_path..'modules/friends.lua'))().open({
        path=windower.addon_path..'data/friends.tsv',
        sources={
            windower.addon_path..'../AutoAttack/aa_config.lua',
            windower.addon_path..'../AutoAttack/data/aa_config.lua',
            windower.addon_path..'../AutoAttack/modules/aa_config.lua',
        },
        codec=codec,clock=clock,selfName=selfName,validZone=validZone,
        position=function()
            -- Combat is allowed; zoning, invalid/stale entities and logout are not.
            local name,z=selfName(),zone()
            if not name or not validZone(z) or clock()<(previewState.friendReadyAt or 0) then return end
            local m=windower.ffxi.get_mob_by_target('me')
            if not m or type(m.name)~='string' or m.name:lower()~=name:lower() or m.valid_target==false then return end
            return {zone=z,x=m.x,y=m.y,z=m.z,mapid=locations.map(m)}
        end,
        notice=function(message) windower.add_to_chat(207,'[PN] '..message) end,
        send=function(name,message) windower.send_command('input /tell '..name..' '..message) end,
        save=function(name,p) return uniqueSave(name..' snapshot',p) end,
    })
end
local function describe(m)
    local z=m.zone or zone()
    local area=res.zones and res.zones[z]
    return string.format('%sZone %d | Map %s | X %.2f Y %.2f Z %.2f',area and area.en..' | ' or '',z,tostring(m.mapid or '?'),m.x,m.y,m.z)
end
local exits=assert(loadfile(windower.addon_path..'modules/crossings.lua'))()
local nav=assert(loadfile(windower.addon_path..'modules/pnav.lua'))()
nav.configure_terrain(windower.addon_path..'data/terrain-avoid.tsv')
local cache=assert(loadfile(windower.addon_path..'modules/zone_mesh.lua'))()(nav,res,clock)
local worldPlanner=assert(loadfile(windower.addon_path..'modules/world_route.lua'))()
previewState.sameOrigin=assert(loadfile(windower.addon_path..'modules/gate_routes.lua'))().same_origin
local follower=assert(loadfile(windower.addon_path..'modules/route_follow.lua'))()
local function has_mesh(z) return cache.file(z)~=nil end
-- Retain a compact current-leg tile. If the optional display fails,
-- leave route following unchanged.
local function preview_map(mesh,route,origin,pause,force)
    if not force and not (windower.prim and windower.prim.set_texture) then return end
    -- Capture once; map pixels are composed lazily by the display worker.
    local captured=journeyMap.capture(route,origin,pause)
    if captured then return captured end
    if not mesh then return end
    local task=coroutine.create(function() return journeyMap.tile(nav,mesh,route,origin,pause,true) end)
    while true do
        local ok,result=coroutine.resume(task)
        if not ok then journey.event('MAP_PREVIEW_FAILED',tostring(result));return end
        if coroutine.status(task)=='dead' then return result end
        coroutine.yield()
    end
end
function previewState.future(zoneId,originPoint,targetPoint,pause,load)
    if not originPoint or not targetPoint then return end
    local mesh=load(zoneId,pause)
    if not mesh then return end
    local a,b=nav.start(mesh,originPoint,pause),nav.goal(mesh,targetPoint,pause)
    local first,last=nav.pair(mesh,a,b,pause)
    if not first then return end
    local r=nav.plan(mesh,first,last,b.approach or targetPoint,pause)
    if not r then return end
    local total,prev=0,originPoint
    for i=#r,1,-1 do
        local v=r[i];total=total+distance(v.x,v.y,prev.x,prev.y);prev=v
        if i%64==0 then pause() end
    end
    return {route=r,origin=originPoint,distance=total,hash=nav.route_hash(mesh,pause),live=true}
end
local function begin_mesh(z,m,dest,mode,tracking,carry)
    local origin={x=m.x,y=m.y,z=m.z}
    if not carry then previewState.pending=nil end
    local job={tracking=tracking,dest=dest,zone=z,phase='pnav',name='PNAV '..mode,start=clock()}
    job.stage='loading';job.stageStart=job.start
    job.autoMount=mode=='exit' or mode=='goto' or mode=='return'
    if mode~='mesh' and mode~='maps' then job.planOrigin=origin end
    S=job
    if mode~='mesh' and mode~='maps' then
        if not carry then journeyView.begin(z,origin,dest,mode=='route') end
        local logError=journey.start(z,origin,dest,mode)
        if logError then say(logError) end
        journey.event('PRELOAD_MODE',cache.mode())
        journey.event('LEG',('zone=%d mode=%s'):format(z,mode))
    end
    local file=cache.file(z,mode=='mesh' or mode=='maps')
    job.task=coroutine.create(function()
        local function pause()
            if clock()>=job.slice then coroutine.yield() end
        end
        local mesh=cache.get(z,file,pause,mode=='mesh' or mode=='maps')
        if not mesh then return 'Missing PNAV for zone '..z..'. Export from PlayerNavManager.' end
        job.stage=mode=='maps' and 'indexing' or 'planning'
        job.stageStart=clock();job.stageNotice=nil
        if mode=='maps' then return cache.index(mesh,file,pause) end
        job.mesh=mesh
        journey.event('MESH',('zone=%d version=%d polygons=%d bytes=%d load_elapsed=%.2f'):format(z,mesh.version,mesh.count,#mesh.data,clock()-job.start))
        local a=nav.start(mesh,origin,pause)
        journey.event('FLOOR',('start_poly=%s mesh_z=%s delta=%s'):format(tostring(a.id),tostring(a.z),tostring(a.delta)))
        if a.entry then say(('PNAV: %.2f yalms outside mesh. Short entry available.'):format(a.entry.gap)) end
        if mode=='mesh' then
            say(nav.report(mesh,'Here',origin,a,pause))
            return ('PNAV zone %d | %d polygons | '):format(z,mesh.count)..
                (a.entry and 'near edge' or a.id and 'floor matched' or 'no floor match')
        end
        local route,reuseReason
        if job.trip and job.trip[1].auto then
            local edge=job.trip[1]
            local started=clock()
            local function check(candidate)
                local hit,prepared,why
                if candidate.cached then
                    hit=nav.probe(mesh,candidate.a,pause)
                    if hit.id then
                        local target={x=candidate.a.x,y=candidate.a.y,z=hit.z}
                        local began=clock()
                        prepared,why=nav.resume_cached(mesh,a,hit,target,candidate.cached,pause,job.avoid)
                        journey.event('PLAN_TIMING',('stage=cached_resume zone=%d seconds=%.3f result=%s'):format(
                            z,clock()-began,why or 'unavailable'))
                    end
                end
                -- A rebuilt cached corridor proves approach connectivity;
                -- still sample and verify the live zone-line crossing.
                local ok,reason,detail=exits.bind(nav,mesh,a,candidate,pause,prepared,hit)
                if ok then route,reuseReason=prepared,why end
                if not ok then
                    say(reason or 'Exit validation failed.')
                    if detail then say(detail) end
                end
                return ok
            end
            if not check(edge) then
                local fallback
                for _,other in ipairs(edge.alternatives or {}) do
                    if check(other) then fallback=other;break end
                end
                if not fallback then
                    say(nav.report(mesh,'Here',origin,a,pause))
                    return 'No validated exit. No movement.'
                end
                edge=fallback;job.trip[1]=edge
            end
            journey.event('PLAN_TIMING',('stage=exit_bind zone=%d seconds=%.3f'):format(z,clock()-started))
            dest=edge.a;job.dest=dest
            say(('Catalog exit %d -> %d | approach %.1f %.1f | line %.1f %.1f'):format(z,edge.to,dest.x,dest.y,edge.b.x,edge.b.y))
        end
        if mode=='route' and job.trip then
            local trip=job.trip
            local arrival=trip[1].arrival
            local nextEdge=trip[2]
            local target=nextEdge and nextEdge.a or trip.dest
            local stored=nextEdge and nextEdge.cached
            if not nextEdge then stored=trip.finalCached end
            if target and arrival and (not stored or not previewState.sameOrigin(stored.origin,arrival)) then
                local started=clock()
                local function loadFuture(id,p)
                    local path=cache.file(id)
                    return path and nav.load(path,p)
                end
                local z2=trip[1].to
                local revised=previewState.future(z2,arrival,target,pause,loadFuture)
                if not revised then return 'Preview incomplete: corrected arrival path unavailable.' end
                revised.map=preview_map(nil,revised.route,revised.origin,pause,true)
                journey.event('PLAN_TIMING',('stage=corrected_arrival zone=%d seconds=%.3f'):format(z2,clock()-started))
                if nextEdge then nextEdge.cached=revised else trip.finalCached=revised end
            end
            journeyView.itinerary(trip)
        end
        local b=nav.goal(mesh,dest,pause)
        local target=b.approach or dest
        local stored=job.trip and job.trip[1] and job.trip[1].cached or job.cachedPlan
        local started=clock()
        -- The auto gate binding may already have verified this route. For
        -- marks and learned gates, validate directly before any region flood.
        if route and (not b.id or route[1].poly~=b.id or route[1].x~=target.x or
            route[1].y~=target.y or route[1].z~=target.z) then route=nil end
        if not route then
            route,reuseReason=nav.resume_cached(mesh,a,b,target,stored,pause,job.avoid)
        end
        local reused=route~=nil
        journey.event('ROUTE_RESUME',('zone=%d cached=%s result=%s'):format(
            z,tostring(stored~=nil),reuseReason or 'missing'))
        if stored then
            journey.event('STATIC_ROUTE',reused and ('Validated cached corridor ('..reuseReason..').') or
                ('Cached corridor rejected ('..tostring(reuseReason)..'); using A*.'))
        end
        if not reused then
            local first,goal=nav.pair(mesh,a,b,pause)
            if not first or mode=='route' then
                say(nav.report(mesh,'Here',origin,a,pause))
                say(nav.report(mesh,'Goal',dest,b,pause))
            end
            if not first then
                local why=not a.id and 'player outside mesh or wrong Z' or
                    not b.id and 'goal outside mesh or wrong Z' or 'separate mesh regions'
                return 'PNAV: '..why..'. No movement.'
            end
            route=nav.plan(mesh,first,goal,target,pause)
        elseif mode=='route' then
            say(nav.report(mesh,'Here',origin,a,pause))
            say(nav.report(mesh,'Goal',dest,b,pause))
        end
        journey.event('PLAN_TIMING',('stage=local_corridor zone=%d seconds=%.3f cached=%s'):format(z,clock()-started,tostring(reused)))
        if not route then return 'PNAV: disconnected floors. No movement.' end
        if b.approach then
            say(('PNAV: goal %.2f yalms off mesh. Approaching edge at %.2f %.2f.'):format(
                b.approach.gap,b.approach.x,b.approach.y))
            job.requested=dest
        end
        local total,prev=0,origin
        for k=#route,1,-1 do
            local v=route[k]
            total=total+distance(v.x,v.y,prev.x,prev.y)
            prev=v
        end
        journey.route(z,route,total,clock()-job.start,pause)
        local map
        started=clock()
        if reused and reuseReason=='exact' and stored.map and stored.origin and
            distance(origin.x,origin.y,stored.origin.x,stored.origin.y)<=.25 and math.abs(origin.z-stored.origin.z)<=.25 then
            map=stored.map
        else map=preview_map(mesh,route,origin,pause,mode=='route') end
        journey.event('PLAN_TIMING',('stage=route_tile zone=%d seconds=%.3f'):format(z,clock()-started))
        journeyView.plan(z,route,total,origin,job.trip and job.trip[1],map)
        local info=('PNAV %s | %d crossings | %.1f horizontal yalms'):format(reused and 'cached' or 'A*',#route-1,total)
        if mode=='route' then
            local v=journeyView.snapshot()
            for _,leg in ipairs(v.legs) do
                if leg.source=='direct' then
                    return 'Preview incomplete: route or arrival changed; please retry.'
                end
            end
            local _,keep=previewState.history.list()
            if keep>0 then
                local id=previewState.history.save(v,pause)
                if id then journeyView.archive(id) else say('Preview ready, but could not save route history.') end
            end
            local saved={route=route,origin=origin,hash=nav.route_hash(mesh,pause),distance=total,live=true,map=map}
            if job.trip then job.trip[1].cached=saved end
            previewState.pending={zone=z,origin=origin,dest=job.trip and job.trip.dest or dest,trip=job.trip,cached=saved}
            return info..' | preview only.'
        end
        -- Cache the exact payload fingerprint during stationary planning,
        -- never hash megabytes on the frame that detects an obstruction.
        nav.route_hash(mesh,pause)
        job.entry=a.entry
        job.route=route
        job.routeTimeout=math.max(120,math.ceil(total/4+60))
        journey.event('BUDGET',('route_timeout=%ds distance=%.1f'):format(job.routeTimeout,total))
        job.start=clock()
        say(info..' | //pn stop cancels.')
    end)
    say('PNAV '..mode..' | '..(file and file:sub(#windower.addon_path+1) or 'zone '..z))
end
local readiness=assert(loadfile(windower.addon_path..'modules/zone_readiness.lua'))()
local function next_leg(trip,m)
    local edge=trip[1]
    if not edge then
        if not trip.dest then return finish('Entered destination zone '..zone()..'.') end
        begin_mesh(trip.dest.zone,m,trip.dest,'return',nil,true)
        S.cachedPlan=trip.finalCached
        return
    end
    if edge.from~=zone() then return finish('Wrong departure zone.') end
    begin_mesh(edge.from,m,edge.a,'exit',nil,true)
    S.trip=trip
end

local function travel_tick(now)
    local s=S
    sample_journey(now,s,position(),nil,nil)
    if now>s.untilTime then return finish('Walking exit timed out. Stopped.') end
    local z=zone()
    if s.phase=='learn' then
        if z==s.zone then
            local m=position()
            if m then
                local err=exits.sample(s,m,now)
                if err then return finish(err) end
            end
        end
        return
    end
    if s.phase=='settle' then
        if z~=s.zone or not position() then s.ready=nil;return end
        s.ready=s.ready or now+3
        if now>=s.ready then
            next_leg(s.trip,position())
            if S and S.phase=='pnav' then S.readiness=readiness.new(s.untilTime); say('Verifying movement after zoning.') end
            return
        end
        return
    end
    if s.waiting then return end
    local m=position()
    local dx,dy,progress
    if m and z==s.zone then dx,dy,progress=exits.steer(s.trip[1],m) end
    if s.readiness and dx then
        local action=readiness.step(s.readiness,m,dx,dy,now)
        if action=='timeout' then return finish('PNAV: movement not confirmed at zone exit.') end
        if action=='ready' then s.readiness=nil; s.walkUntil=now+exits.walk_time(s.trip[1]); say('Movement confirmed.')
        else if action=='run' then running=true; windower.ffxi.run(dx,dy) end; return end
    end
    if not dx or now>s.walkUntil or (s.progress and now-s.progressAt>1.5) then
        stopmove()
        s.waiting=true
        say('Waiting for zone change. //pn stop cancels.')
        return
    end
    if not s.progress or progress>s.progress+.1 then s.progress=progress;s.progressAt=now end
    running=true
    windower.ffxi.run(dx,dy)
end

local function verify_move(j,m,dx,dy,now)
    if not j.readiness then return false end
    local action=readiness.step(j.readiness,m,dx,dy,now)
    if action=='timeout' then finish('PNAV: movement not confirmed after zoning; entrance may be blocked.'); return true end
    if action=='ready' then
        j.readiness=nil; j.best=nil; j.at=now; j.start=now
        say('Movement confirmed. Resuming navigation.')
        return false
    end
    if action=='run' then running=true; windower.ffxi.run(dx,dy) end
    return true
end

-- Stay on the current verified mesh and preserve the trip/goal. An
-- alternate corridor is planned while stopped, using the normal time slice.
-- A failed detour never falls back to an unsafe straight-line command.
local function detour_mesh(j,m,hit,stalled,now)
    if j.readiness then return false end
    local plan=follower.detour(j,hit,stalled,m)
    if not plan and not stalled then plan=follower.rejoin(j,nav,j.mesh,m,hit) end
    if not plan and not stalled then plan=follower.edge_rejoin(j,nav,j.mesh,m,hit) end
    if not plan then return false end
    stopmove()
    local origin={x=m.x,y=m.y,z=m.z}
    j.detourOrigin=origin
    j.stage='planning';j.stageStart=now;j.stageNotice=nil
    j.route=nil;j.recentRoute=nil;j.lookahead=nil;j.safeRetry=nil;j.best=nil;j.off=nil;j.nearAt=nil;j.at=nil;j.terrainPending=nil;j.lastVerified=nil
    journeyView.count('detours')
    journey.event('ROUTE_DETOUR',('zone=%d from=%d to=%d attempt=%d reason=%s'):format(
        j.zone,plan.from,plan.to,plan.attempt,plan.edge and 'boundary' or plan.rejoin and 'neighbor' or stalled and 'stall' or 'rollback'))
    say(plan.edge and ('PNAV near mesh boundary. Attempting short verified re-entry (%d/2).'):format(plan.attempt) or plan.rejoin and ('PNAV entered an adjacent polygon. Rejoining route (%d/3).'):format(plan.attempt) or
        ('PNAV crossing blocked. Alternate route %d (local attempt %d/3).'):format(plan.attempt,plan.window))
    j.task=coroutine.create(function()
        local function pause()
            if clock()>=j.slice then coroutine.yield() end
        end
        local function snapshot()
            local p=position()
            if p and distance(p.x,p.y,origin.x,origin.y)<=.75 and math.abs(p.z-origin.z)<=.45 then
                return {x=p.x,y=p.y,z=p.z}
            end
        end
        local function failed(reason)
            journey.event('ROUTE_DETOUR_FAILED',('zone=%d reason=%s'):format(j.zone,reason))
            return 'PNAV blocked: '..reason..'. Stopped.'
        end
        -- FFXI may publish one last movement sample after run(false).
        -- Wait for a stable position (bounded to one second) before planning.
        local function settle()
            local t=clock()
            local last=snapshot()
            if not last then return end
            local stable=t
            repeat
                coroutine.yield()
                local p=snapshot()
                if not p then return end
                if distance(p.x,p.y,last.x,last.y)>.015 or math.abs(p.z-last.z)>.02 then
                    stable=clock();last=p
                end
                if clock()-stable>=.20 then return p end
            until clock()-t>1
        end
        -- Calculate the detour from the previously verified polygon once.
        -- If stop inertia lands us across the failed edge, prepend its
        -- genuine reverse portal, rather than starting on the wrong floor
        -- or sending a straight-line command back across unknown geometry.
        local route
        for retry=1,3 do
            local start=settle()
            if not start then return failed('position did not settle near crossing') end
            local at=nav.probe(j.mesh,start,pause)
            if plan.edge and at.id==nil and at.nearest==nil then
                at=nav.start(j.mesh,start,pause)
                if not at.entry or at.entry.gap>.15 or at.delta>.45 then
                    return failed('boundary re-entry no longer verified')
                end
            end
            if at.id~=plan.from and at.id~=plan.to then return failed('no matching floor at crossing') end
            if plan.rejoin and at.id~=plan.from then
                plan.from,plan.to=plan.to,plan.from
                route=nil
            end
            if not route then
                route=nav.plan(j.mesh,plan.from,plan.target.poly,plan.target,pause,j.avoid)
                if not route then return failed('no alternate corridor') end
            end
            local nextRoute={}
            for i,p in ipairs(route) do nextRoute[i]=p end
            if at.id~=plan.from then
                local back=nav.plan(j.mesh,at.id,plan.from,route[#route],pause,j.avoid)
                if not back or #back~=2 then return failed('no verified return portal') end
                nextRoute[#nextRoute+1]=back[2]
            end
            local function aligned()
                local p=snapshot()
                return p and distance(p.x,p.y,start.x,start.y)<=.25 and
                    math.abs(p.z-start.z)<=.20 and
                    (nav.inside(j.mesh,at.id,p) or (plan.edge and at.entry and
                        distance(p.x,p.y,start.x,start.y)<=.10 and math.abs(p.z-start.z)<=.10))
            end
            if aligned() then
                local total,prev=0,start
                for k=#nextRoute,1,-1 do
                    local v=nextRoute[k]
                    total=total+distance(v.x,v.y,prev.x,prev.y)
                    prev=v
                end
                journey.route(j.zone,nextRoute,total,clock()-now,pause)
                -- Logging and the optional map can yield. Do not publish
                -- a route unless the player's start is still verified.
                local map
                if aligned() then map=preview_map(j.mesh,nextRoute,start,pause) end
                if aligned() then
                    j.routeTimeout=math.max(j.routeTimeout or 120,clock()-j.start+math.ceil(total/4+60))
                    j.route=nextRoute
                    if at.entry then
                        at.entry.recovery=true
                        at.entry.deadline=clock()+1
                        j.entry=at.entry
                    end
                    journeyView.plan(j.zone,nextRoute,total,start,j.trip and j.trip[1],map)
                    journey.event('ROUTE_DETOUR_ANCHOR',('zone=%d actual=%d planned_from=%d retry=%d'):format(
                        j.zone,at.id,plan.from,retry))
                    journey.event('ROUTE_DETOUR_READY',('zone=%d crossings=%d distance=%.2f'):format(j.zone,#nextRoute-1,total))
                    say(('PNAV alternate route | %d crossings | %.1f horizontal yalms'):format(#nextRoute-1,total))
                    return
                end
            end
            journey.event('ROUTE_DETOUR_REANCHOR',('zone=%d retry=%d'):format(j.zone,retry))
        end
        return failed('position changed during replanning')
    end)
    return true
end

local function mesh_tick(now)
    local j=S
    if zone()~=j.zone then return finish('Zone changed; stopped.') end
    if j.mountState and j.mountState.pending then
        local action=previewState.mounts.step(j,windower.ffxi.get_player(),now,say)
        if action=='wait' then stopmove();return end
        if action=='blocked' then return finish('PNAV: movement state changed while mounting.') end
        j.start=now;j.next=nil
        if j.readiness then readiness.reset(j.readiness) end
    end
    if j.dismountState then
        local action=previewState.mounts.exit(j,windower.ffxi.get_player(),now,say)
        if action=='wait' then stopmove();return end
        if action=='blocked' then return finish('PNAV: could not dismount before entering the next area.') end
        j.dismountState=nil
    end
    local m=position()
    if not m then
        if j.readiness and now<j.readiness.deadline then stopmove(); readiness.reset(j.readiness); return end
        return finish('PNAV: normal movement state required.')
    end
    if j.world and not origin_matches(m,j.origin) then
        return finish('Player moved during world planning. Retry from your current position.')
    end
    local track=j.tracking
    if track and ((j.route and #j.route==1) or not j.check or now>=j.check) then
        j.check=now+.25
        if now>track.untilTime then return finish('Approach timed out.') end
        local t=windower.ffxi.get_mob_by_id(track.id)
        if not t or not t.valid_target or not t.x or not t.y or not t.z or t.name~=track.name or
           (track.npc and not locations.npc(t)) or (not track.npc and t.is_npc) then
            return finish('Target no longer visible. Stopped.')
        end
        if j.route and #j.route==1 and math.abs(t.z-m.z)<1.4 and distance(t.x,t.y,m.x,m.y)<=1.8 then
            finish('Reached '..track.name..'.')
            if track.farm then return farm(track.name) end
            return
        end
        if distance(t.x,t.y,j.dest.x,j.dest.y)>1.25 or math.abs(t.z-j.dest.z)>1 then
            if track.npc then return finish('NPC moved. Target it again.') end
            if now>=track.replan then
                stopmove()
                track.replan=now+1
                return begin_mesh(j.zone,m,{x=t.x,y=t.y,z=t.z},'approach',track,true)
            end
            stopmove();j.waiting=true
        else j.waiting=nil end
    end
    if j.waiting then return end
    if j.task then
        if j.planOrigin and not j.detourOrigin and not origin_matches(m,j.planOrigin) then
            return finish('Player moved during local planning. Retry from your current position.')
        end
        if j.detourOrigin and not origin_matches(m,j.detourOrigin) then
            return finish('Player moved during local replanning. Retry from your current position.')
        end
        local limit=j.world and 300 or (j.stage=='planning' and 90 or 180)
        local elapsed=now-j.stageStart
        if elapsed>limit then return finish('PNAV '..j.stage..' timed out.') end
        if elapsed>=5 and (not j.stageNotice or now-j.stageNotice>=15) then
            say(('PNAV %s... %.0fs elapsed. //pn stop cancels.'):format(j.stage,elapsed))
            j.stageNotice=now
        end
        -- Stopped planning gets a slightly larger slice than background
        -- walking work. Keep the callback cooperative and cancellable.
        j.slice=clock()+(j.world and .006 or .004)
        local ok,result=coroutine.resume(j.task)
        if not ok then return finish('PNAV: '..tostring(result)) end
        if coroutine.status(j.task)~='dead' then return end
        j.task=nil
        -- Planning, logging and map capture may yield. Never issue movement
        -- from the old position sample after a coroutine completes.
        if zone()~=j.zone then return finish('Zone changed; stopped.') end
        m=position()
        if not m then return finish('PNAV: normal movement state required.') end
        if j.world and not origin_matches(m,j.origin) then
            return finish('Player moved during world planning. Retry from your current position.')
        end
        if j.planOrigin and not origin_matches(m,j.planOrigin) then
            return finish('Player moved during local planning. Retry from your current position.')
        end
        if j.detourOrigin then j.detourOrigin=nil end
        if j.world then
            if not j.tripReady then return finish(result) end
            local trip=j.tripReady
            say('Region-connected walking route: '..j.routeName)
            if j.preview then
                begin_mesh(j.zone,m,trip[1].a,'route',nil,true)
                S.trip=trip
            else
                next_leg(trip,m)
            end
            if S and S.phase=='pnav' then return mesh_tick(now) end
            return
        end
        if not j.route then return finish(result) end
        j.planOrigin=nil
        -- Readiness is a movement check, not a planning timeout. A large
        -- valid destination mesh can take longer than the initial settle.
        if j.readiness then readiness.reset(j.readiness,clock()+60) end
    end
    if not j.mountState and not j.entry then
        stopmove()
        local action=previewState.mounts.step(j,windower.ffxi.get_player(),now,say)
        if action=='wait' then return end
        if action=='blocked' then return finish('PNAV: normal movement state required.') end
    end
    if j.next and now<j.next then return end
    j.next=now+(previewState.mounts.riding(windower.ffxi.get_player()) and .035 or .055)
    if now-j.start>(j.routeTimeout or 120) then return finish('PNAV: route timed out.') end
    local mesh=j.mesh
    local e=j.entry
    if e then
        if nav.inside(mesh,e.poly,m) then
            j.entry=nil
            if e.recovery then stopmove();j.best=nil;journey.event('ROUTE_EDGE_REENTERED','zone='..j.zone..' poly='..e.poly);return end
            -- Rejoin the actual surface on foot before asking to mount.
            if not j.mountState then stopmove();return end
        else
            local d=distance(m.x,m.y,e.x,e.y)
            if (e.deadline and now>e.deadline) or (not e.deadline and not j.readiness and now-j.start>1) or math.abs(m.z-e.origin.z)>.45 or d<.01 or
                distance(m.x,m.y,e.origin.x,e.origin.y)>(e.started and 1.1 or .12) then
                return finish('PNAV: could not enter mesh. Stopped.')
            end
            e.started=true
            if verify_move(j,m,e.x-m.x,e.y-m.y,now) then return end
            running=true
            windower.ffxi.run(e.x-m.x,e.y-m.y)
            return
        end
    end
    local route=j.route
    local n,onCurrent,catchup=follower.advance(j,nav,mesh,m)
    if catchup then
        journeyView.count('catchups')
        journey.event('ROUTE_CATCHUP',('zone=%d expected_poly=%d actual_poly=%d crossings=%d height_delta=%.3f'):format(
            j.zone,catchup.expected,catchup.actual,catchup.crossings,catchup.delta))
    end
    local v=route[n]
    local d=distance(m.x,m.y,v.x,v.y)
    if not onCurrent then
        local recovered=follower.recover(j,nav,mesh,m)
        if recovered then
            journeyView.count('recoveries')
            stopmove()
            journey.event('ROUTE_RECOVER',('zone=%d expected_poly=%d actual_poly=%d restored=%d retry=%d height_delta=%.3f'):format(
                j.zone,recovered.expected,recovered.actual,recovered.restored,recovered.count,recovered.delta))
            return
        end
    end
    v,d=follower.target(j,nav,mesh,m)
    sample_journey(now,j,m,v,d)
    if onCurrent and j.terrainPending then
        local pending=j.terrainPending
        j.terrainPending=nil
        stopmove()
        if n>1 and route[n].poly==pending.from and route[n-1].poly==pending.to then
            local hit=nav.probe(mesh,m,function()end)
            if hit.id==pending.from and detour_mesh(j,m,hit,true,now) then return end
            return finish('PNAV stopped: terrain crossing could not be safely replanned.')
        end
        -- A settled sample on the actual next polygon may confirm that
        -- the crossing already completed; the normal follower still checks it.
    end
    if n==1 and onCurrent and track and d<=1.65 and math.abs(m.z-v.z)<1.25 then
        stopmove();j.check=nil
        if not j.nearAt then j.nearAt=now end
        if now-j.nearAt>1.5 then return finish('At mesh edge. Target still out of reach.') end
        return
    end
    if n==1 and onCurrent and j.trip and d<=.7 and math.abs(m.z-v.z)<1.25 then
        if distance(m.x,m.y,j.dest.x,j.dest.y)>1 or not exits.steer(j.trip[1],m) then
            return finish(j.trip[1].auto and 'Cannot reach the catalog exit safely on this mesh.' or 'Cannot reach the recorded exit safely.')
        end
        stopmove()
        local action=previewState.mounts.exit(j,windower.ffxi.get_player(),now,say)
        if action=='wait' then return end
        if action=='blocked' then return finish('PNAV: could not dismount before entering the next area.') end
        journeyView.cross(now)
        S={phase='cross',name='Walking exit',zone=j.zone,trip=j.trip,untilTime=now+50,walkUntil=now+exits.walk_time(j.trip[1]),readiness=j.readiness}
        say('Walking to zone '..j.trip[1].to..'. //pn stop cancels.')
        return travel_tick(now)
    end
    if n==1 and j.requested then
        local target=j.requested
        local remaining=distance(m.x,m.y,target.x,target.y)
        if nav.inside(mesh,v.poly,m) and (remaining<=.7 or d<=.60) and math.abs(m.z-target.z)<1.25 then
            return finish(('PNAV reached edge | %.2f yalms from requested goal.'):format(remaining))
        end
    elseif n==1 and onCurrent and d<=.7 and math.abs(m.z-v.z)<1.25 then
        return finish(('PNAV arrived | %.2f yalms | %.1fs'):format(d,now-j.start))
    end
    if not onCurrent then
        if not j.off then j.off=now end
        stopmove()
        if now-j.off>.25 then
            stopmove()
            local hit=nav.probe(mesh,m,function() end)
            if journey.enabled() then
                journey.event('ROUTE_EXIT',('zone=%d xyz=%.4f,%.4f,%.4f expected_poly=%d target=%.4f,%.4f,%.4f next_poly=%s remaining=%d actual_poly=%s nearest_poly=%s mesh_z=%s height_delta=%s off_seconds=%.3f'):format(
                    j.zone,m.x,m.y,m.z,v.poly,v.x,v.y,v.z,tostring(n>1 and route[n-1].poly or nil),n,
                    tostring(hit.id),tostring(hit.nearest),tostring(hit.z),tostring(hit.delta),now-j.off))
            end
            if not j.terrainPending then
                local from,to=follower.terrain_miss(j,nav,mesh,m,hit,now)
                if from then
                    local learned,saved=nav.remember_terrain(mesh,from,to,function()end)
                    j.terrainPending={from=from,to=to,untilTime=now+.75}
                    journey.event('TERRAIN_AVOID',('zone=%d from=%d to=%d learned=%s saved=%s'):format(
                        j.zone,from,to,tostring(learned),tostring(saved)))
                end
            end
            if j.terrainPending then
                if now<j.terrainPending.untilTime then return end
                return finish('PNAV stopped: terrain height mismatch. Crossing avoided on future routes; move onto verified ground before retrying.')
            end
            if detour_mesh(j,m,hit,false,now) then return end
            return finish('PNAV stopped: left route or wrong floor.')
        end
        -- Tolerate a brief inconsistent server sample, but do not issue a
        -- fresh steering command until the corridor is verified again.
        return
    else j.off=nil end
    if verify_move(j,m,v.x-m.x,v.y-m.y,now) then return end
    if not j.best or d<j.best-.12 then j.best=d;j.at=now end
    if d<.001 or now-j.at>2 then
        stopmove()
        local hit=nav.probe(mesh,m,function()end)
        journey.event('ROUTE_STALL',('zone=%d expected=%d actual=%s delta=%s remaining=%d detours=%d'):format(j.zone,route[n].poly,tostring(hit.id),tostring(hit.delta),n,j.detours or 0))
        if onCurrent and follower.retry_crossing(j,nav,mesh,m,hit) then
            journey.event('ROUTE_SHORT_RETRY',('zone=%d from=%d to=%d'):format(j.zone,route[n].poly,route[n-1].poly))
            return
        end
        if detour_mesh(j,m,hit,true,now) then return end
        return finish('PNAV blocked. Stopped at polygon '..v.poly..'.')
    end
    j.lastVerified={x=m.x,y=m.y,z=m.z,poly=route[n].poly,at=now}
    running=true
    windower.ffxi.run(v.x-m.x,v.y-m.y)
end

-- Outside the Tomb, follow observed positions in reverse. Never guess a
-- shortcut from the mark's bearing: even adjacent positions can straddle a wall.
local trailClock=0
local function record_step(m)
    if not m or not mark or mark.gap or zone()~=mark.zone then return end
    local points=mark.points
    local n=#points
    local prev=points[n]
    local diff=distance(prev.x,prev.y,m.x,m.y)
    local dz=math.abs(prev.z-m.z)
    if diff>3 or dz>1.25 or n>=600 then
        mark.gap=true
        if not mark.pnav then say('Trail interrupted or full. Set a new mark before returning.') end
        return
    end
    if diff<.45 and dz<.3 then return end
    -- Remove only immediately retraced steps, never jump across the route.
    local back=points[n-1]
    if back and distance(m.x,m.y,back.x,back.y)<.32 and math.abs(m.z-back.z)<.4 then
        points[n]=nil
    else
        points[n+1]={x=m.x,y=m.y,z=m.z}
    end
end
local function return_tick(now)
    if not mark or zone()~=mark.zone then return finish('Zone changed; movement stopped.') end
    local m=position()
    if not m then return finish('Stopped: movement state or position unavailable.') end
    local d=distance(m.x,m.y,mark.x,mark.y)
    local dz=math.abs(m.z-mark.z)
    if now-S.start>=120 then return finish('Return timed out.') end
    if mark.zone==190 then
        if d<=1.6 and dz<1.5 then return finish(string.format('Reached mark (%.2f horizontal, %.2f vertical, %.1fs).',d,dz,now-S.start)) end
        return geo_tick(m,mark,now)
    end
    local points=mark.points
    local n=#points
    local goal=points[n]
    local delta=distance(m.x,m.y,goal.x,goal.y)
    while n>1 and delta<=.54 and math.abs(m.z-goal.z)<.75 do
        points[n]=nil
        n=n-1
        goal=points[n]
        delta=distance(m.x,m.y,goal.x,goal.y)
        S.best=nil
    end
    if n==1 and d<=.65 and dz<.75 then
        return finish(string.format('Reached mark (%.2f horizontal, %.2f vertical, %.1fs).',d,dz,now-S.start))
    end
    if delta>3.5 or math.abs(m.z-goal.z)>1.5 or delta<.01 then
        return finish('Off recorded trail. Stopped before an unverified step.')
    end
    if not S.best or delta<S.best-.12 then S.best=delta; S.progressAt=now end
    if now-S.progressAt>=2 then return finish('No progress for 2s; stopped. Check for a blocked or one-way step.') end
    running=true
    windower.ffxi.run(goal.x-m.x,goal.y-m.y)
end
local function go_zone(z,m,goal,dest,preview)
    if z==goal then return say('Already in zone '..z..'.') end
    if not has_mesh(z) then return say('Missing PNAV for current zone '..z..'.') end
    if not has_mesh(goal) then return say('Missing PNAV for destination zone '..goal..'.') end
    previewState.pending=nil
    local origin={x=m.x,y=m.y,z=m.z}
    local job={world=true,preview=preview,origin=origin,zone=z,phase='pnav',
        name='World route',stage='checking world route',start=clock()}
    job.stageStart=job.start
    S=job
    journeyView.begin(z,origin,dest or {zone=goal},preview)
    local logError=journey.start(z,origin,dest or {zone=goal},preview and 'route' or 'travel')
    if logError then say(logError) end
    journey.event('PRELOAD_MODE',cache.mode())
    say(('Checking region-connected route %d -> %d. //pn stop cancels.'):format(z,goal))
    job.task=coroutine.create(function()
        local function pause()
            if clock()>=job.slice then coroutine.yield() end
        end
        local function load(z2,p)
            local file=cache.file(z2)
            if not file then return nil end
            if z2==z then return cache.get(z2,file,p) end
            -- Future-zone inspection must not evict the player's current
            -- full mesh cache. The planner keeps only compact region sets.
            local stage,started='opening',clock()
            local function report(nextStage)
                journey.event('MESH_LOAD_TIMING',('zone=%d stage=%s seconds=%.3f'):format(z2,stage,clock()-started))
                stage,started=nextStage,clock()
                p()
            end
            local mesh=nav.load(file,p,nil,report)
            report('complete')
            return mesh
        end
        local function notice(kind,msg)
            journey.event(kind,msg)
            -- Fingerprints and per-pair index details stay in the journey
            -- trace; show actionable planning progress without chat spam.
            if kind~='WORLD_INDEX' and kind~='WORLD_GATE' then say(msg) end
        end
        local planner=worldPlanner(exits,nav,has_mesh,load,notice,pause,function(id) return cache.file(id) end,previewState.mounts.expected)
        local started=clock()
        local trip,detail=planner.plan(z,goal,origin,dest)
        journey.event('PLAN_TIMING',('stage=world_planner seconds=%.3f'):format(clock()-started))
        if not trip then return detail end
        -- A requested preview must finish all legs before offering Begin.
        -- Only fill gaps in the Manager's static cache; hold one extra mesh
        -- at a time and use the same floor/component checks as live travel.
        if preview then
            job.stage='preparing journey preview';job.stageStart=clock()
            for i=2,#trip do
                local e=trip[i]
                if not e.cached then e.cached=previewState.future(e.from,trip[i-1].arrival,e.a,pause,load) end
                if not e.cached then return 'Preview incomplete: no verified path through zone '..e.from..'.' end
                pause()
            end
            if dest and not trip.finalCached then
                trip.finalCached=previewState.future(goal,trip[#trip].arrival,dest,pause,load)
                if not trip.finalCached then return 'Preview incomplete: destination path unavailable.' end
            end
        end
        started=clock()
        -- Every Manager-certified intermediate route is immediately available
        -- for analytics and map rendering, without loading another mesh.
        for _,e in ipairs(trip) do
            if e.cached then
                e.cached.map=preview_map(nil,e.cached.route,e.cached.origin,pause,preview)
            end
            pause()
        end
        if trip.finalCached then
            trip.finalCached.map=preview_map(nil,trip.finalCached.route,trip.finalCached.origin,pause,preview)
        end
        journey.event('PLAN_TIMING',('stage=preview_capture seconds=%.3f'):format(clock()-started))
        journeyView.itinerary(trip)
        job.tripReady,job.routeName=trip,detail
    end)
end
-- Transportation is an optional coordinator layered on the established
-- walking follower. Existing mark and walking commands stay unchanged.
do
    local factory=assert(loadfile(windower.addon_path..'modules/transport_service.lua'))()
    local zones={}
    for id,r in pairs(res.zones or {}) do
        if type(id)=='number' and type(r)=='table' and type(r.en)=='string' and id>0 then
            zones[#zones+1]={id=id,name=r.en}
        end
    end
    table.sort(zones,function(a,b)return a.name:lower()<b.name:lower() or a.name:lower()==b.name:lower() and a.id<b.id end)
    previewState.transport=factory({
        root=windower.addon_path,clock=clock,zone=zone,position=position,nav=nav,logging=journey.enabled,
        ensure=ensure_diagnostics,say=say,file=cache.file,
        raw=function() return windower.ffxi.get_mob_by_target('me') end,
        identity=function()
            local p,i=windower.ffxi.get_player(),windower.ffxi.get_info()
            if not p or not i or i.logged_in==false or not p.name or not p.name:match('^%a+$') then return end
            local server=i.server or i.world or p.id
            if server==nil then return end
            return tostring(server):gsub('[^%w_%-]','_')..'-'..p.name:lower()
        end,
        gil=function()
            if windower.ffxi.get_items then
                local ok,items=pcall(windower.ffxi.get_items)
                if ok and items then return tonumber(items.gil) end
            end
        end,
        discount=function()
            if windower.ffxi.get_key_items then
                local ok,items=pcall(windower.ffxi.get_key_items)
                if ok then for _,id in pairs(items or {}) do if id==2884 then return true end end end
            end
            return false
        end,
        speed=function(z) return previewState.mounts.expected(z) and 8.1 or 4.5 end,
        npc=function(i) return windower.ffxi.get_mob_by_index and windower.ffxi.get_mob_by_index(i) end,
        entities=function() return windower.ffxi.get_mob_array and windower.ffxi.get_mob_array() or {} end,
        find_npc=function(p,matches)
            local found
            for _,n in pairs(windower.ffxi.get_mob_array and windower.ffxi.get_mob_array() or {}) do
                if locations.npc(n) and matches(p,n) then if found then return end;found=n end
            end
            return found
        end,
        native_state=function()
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            return {safe=i and i.logged_in==true and i.chat_open==false and i.menu_open==false and
                    windower.has_focus and windower.has_focus()==true,
                normal=p and p.status==0 and not previewState.mounts.riding(p),
                mounted=previewState.mounts.riding(p),target=windower.ffxi.get_mob_by_target('t')}
        end,
        native_menu_state=function()
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            return {safe=i and i.logged_in==true and i.chat_open==false and i.menu_open==true and
                    windower.has_focus and windower.has_focus()==true,
                event=p and p.status==4, target=windower.ffxi.get_mob_by_target('t')}
        end,
        transport_packet=function(kind,menu,index,automated)
            -- The opening menu was hidden from the client (see 0x034 below),
            -- so menu_open and focus do not apply. Check the event identity.
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            if not i or i.logged_in~=true or not p or type(menu)~='table' or
                not menu.id or not menu.index or not menu.zone or not menu.menu then return false end
            local npc=windower.ffxi.get_mob_by_index(menu.index)
            if i.zone~=menu.zone or not npc or npc.id~=menu.id then return false end
            local loaded,packets=pcall(require,'packets')
            if not loaded or not packets or not packets.new or not packets.inject then return false end
            local ok=pcall(function()
                local packet
                if kind=='update' then
                    packet=packets.new('outgoing',0x016,{['Target Index']=p.index})
                elseif kind=='chapter' then
                    packet=packets.new('outgoing',0x05B,{
                        ['Target']=menu.id,['Option Index']=8,['_unknown1']=0,
                        ['Target Index']=menu.index,['Automated Message']=true,
                        ['_unknown2']=0,['Zone']=menu.zone,['Menu ID']=menu.menu})
                elseif kind=='map' then
                    packet=packets.new('outgoing',0x114)
                elseif kind=='select' and type(index)=='number' and index>=0 and index<=127 then
                    packet=packets.new('outgoing',0x05B,{
                        ['Target']=menu.id,['Option Index']=2,['_unknown1']=index,
                        ['Target Index']=menu.index,['Automated Message']=automated==true,
                        ['_unknown2']=0,['Zone']=menu.zone,['Menu ID']=menu.menu})
                else error('Unsupported transportation packet action.') end
                packets.inject(packet)
            end)
            return ok
        end,
        transport_talk=function(npc)
            -- AutoAttack's NPC interaction packet, for a menu that stays hidden.
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            local live=type(npc)=='table' and npc.index and windower.ffxi.get_mob_by_index(npc.index)
            if not i or i.logged_in~=true or i.menu_open~=false or not p or p.status~=0 or
                not live or live.id~=npc.id or not live.valid_target then return false end
            local loaded,packets=pcall(require,'packets')
            if not loaded or not packets or not packets.new or not packets.inject then return false end
            return (pcall(function()
                packets.inject(packets.new('outgoing',0x01A,{
                    ['Target']=npc.id,['Target Index']=npc.index,['Category']=0,['Param']=0,['_unknown1']=0}))
            end))
        end,
        transport_release=function(menu)
            -- End a hidden event the way AutoAttack/SuperWarp do: unlock the
            -- client, then send the server the ordinary "cancel" answer.
            local loaded,packets=pcall(require,'packets')
            if not loaded or not packets or not packets.new or not packets.inject then return false end
            return (pcall(function()
                local inject=windower.packets.inject_incoming
                local id=menu.menu
                inject(0x052,string.char(0,0,0,0,0,0,0,0))
                inject(0x052,string.char(0,0,0,0,1,0,0,0))
                inject(0x052,string.char(0,0,0,0,2,id%256,math.floor(id/256)%256,0))
                inject(0x052,string.char(0,0,0,0,1,0,0,0))
                packets.inject(packets.new('outgoing',0x05B,{
                    ['Target']=menu.id,['Option Index']=0,['_unknown1']=16384,
                    ['Target Index']=menu.index,['Automated Message']=false,
                    ['_unknown2']=0,['Zone']=menu.zone,['Menu ID']=menu.menu}))
            end))
        end,
        native_key=function(key)
            if key~='up' and key~='down' and key~='enter' then return false end
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            if not i or i.logged_in~=true or i.chat_open~=false or i.menu_open~=true or
                not p or p.status~=4 or not windower.has_focus or not windower.has_focus() then return false end
            -- Native client key input only. No injected or constructed protocol packets.
            windower.send_command('setkey '..key..' down; wait 0.1; setkey '..key..' up')
            return true
        end,
        native_target=function(npc)
            -- Target the exact live entity by ID/index, not its display name.
            -- Numbered Home Points are not reliably selectable with /target.
            if type(npc)~='table' or type(npc.name)~='string' or not npc.id or not npc.index or
                (npc.name~='Survival Guide' and npc.name~='Home Point' and
                not npc.name:match('^Home Point #([1-9])$')) then return false end
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            local me=windower.ffxi.get_mob_by_target('me')
            if not i or i.logged_in~=true or i.chat_open~=false or i.menu_open~=false or
                not p or p.status~=0 or not me or not me.id or not me.index or
                not windower.has_focus or not windower.has_focus() then return false end
            local live=windower.ffxi.get_mob_by_index(npc.index)
            if not live or live.id~=npc.id or live.index~=npc.index or
                live.name~=npc.name or not live.valid_target then return false end
            local loaded,packets=pcall(require,'packets')
            if not loaded or not packets or not packets.new or not packets.inject then return false end
            local ok=pcall(function()
                packets.inject(packets.new('incoming',0x058,{
                    ['Player']=me.id,['Target']=live.id,['Player Index']=me.index}))
            end)
            return ok
        end,
        native_dismount=function()
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            if not i or i.logged_in~=true or i.chat_open~=false or i.menu_open~=false or
                not p or p.status~=0 or not windower.has_focus or not windower.has_focus() then return false end
            windower.send_command('input /dismount');return true
        end,
        native_enter=function()
            local i,p=windower.ffxi.get_info(),windower.ffxi.get_player()
            if not i or i.logged_in~=true or i.chat_open~=false or i.menu_open~=false or
                not p or p.status~=0 or not windower.has_focus or not windower.has_focus() then return false end
            windower.send_command('setkey enter down; wait 0.1; setkey enter up');return true
        end,
        mark=destinations.get,marks=destinations.list,zones=function()return zones end,
        idle=function() return S==nil end,
        set_task=function(phase,name) S={phase=phase,name=name,zone=zone()} end,
        clear_task=function()
            if S and (S.phase=='transport_plan' or S.phase=='transport_wait') then stopmove();S=nil end
        end,
        load=function(z,pause)
            local file=cache.file(z);if not file then return end
            if z==zone() then return cache.get(z,file,pause) end
            return nav.load(file,pause)
        end,
        stop_walk=function() if S then finish(nil) end end,
        walk=function(target)
            local m,z=position(),zone()
            if S or not m or not z or not has_mesh(z) or not has_mesh(target.zone) then return false end
            local dest={zone=target.zone,x=target.x,y=target.y,z=target.z,name=target.name or (target.location and target.location.name)}
            if z==dest.zone then begin_mesh(z,m,dest,'goto') else go_zone(z,m,dest.zone,dest,false) end
            return S~=nil
        end,
    })
    windower.register_event('incoming chunk',function(id,data,modified,injected,blocked)
        -- Match AutoAttack: packet waiters observe blocked replies too. Only
        -- injected packets are excluded; the active transaction decides whether
        -- an incoming 0x05C is the response it is waiting for.
        if injected then return end
        if id==0x034 then
            if blocked then return end
            local ok,result=pcall(previewState.transport.incoming,data)
            if not ok then journey.event('TRANSPORT_MENU_ERROR',tostring(result));previewState.transport.stop()
            elseif result==true then return true end -- hidden: PlayerNav answers this menu by packet
        elseif id==0x05C then pcall(previewState.transport.reply,id,data)
        elseif id==0x032 or id==0x052 then pcall(previewState.transport.interrupt,id,data) end
    end)
    windower.register_event('incoming text',function(original)
        pcall(previewState.transport.text,original)
    end)
    windower.register_event('outgoing chunk',function(id,data,modified,injected,blocked)
        if not injected and not blocked and (id==0x01A or id==0x05B or id==0x05C) then
            pcall(previewState.transport.outgoing,id,data,injected)
        end
    end)
end
local function waypoint(cmd,option)
    local m,z=position(),zone()
    if cmd=='status' then
        if not mark then return end
        if z~=mark.zone then return say('Mark | '..describe(mark)) end
        local remaining=m and string.format(' | %.2f yalms away',distance(m.x,m.y,mark.x,mark.y)) or ''
        if mark.pnav then remaining=remaining..' | PNAV' elseif z~=190 then remaining=remaining..(mark.gap and ' | trail interrupted' or ' | trail points: '..#mark.points) end
        return say((S and S.phase=='return' and 'Returning | ' or 'Mark | ')..describe(mark)..remaining)
    end
    if not m or not z or z==0 then return say('Wait for normal movement and a valid position.') end
    if S then return say('Use //pn stop before changing the mark or restarting.') end
    if cmd=='mark' then
        mark={x=m.x,y=m.y,z=m.z,zone=z,mapid=locations.map(m),pnav=has_mesh(z),points={{x=m.x,y=m.y,z=m.z}}}
        return say('Marked '..describe(mark)..(mark.pnav and ' | PNAV' or ''))
    elseif cmd=='return' or cmd=='route' or cmd=='retrace' then
        if cmd=='retrace' and z==190 then return say('Tomb uses the grid or PNAV. Use //pn return.') end
        if not mark then return say('Use //pn mark in this zone first.') end
        if z~=mark.zone then
            if cmd=='retrace' then return say('Trail ended at the zone line.') end
            if not has_mesh(mark.zone) then return say('Missing PNAV for marked zone. No travel started.') end
            if option~='aa' or cmd~='return' then
                if option and option~='travel' then return say('Use //pn return, //pn route or //pn return aa.') end
                return go_zone(z,m,mark.zone,mark,cmd=='route')
            end
            S={phase='travel',zone=mark.zone,name='Return to mark',returnMark=true,deadline=os.time()+900}
            say('Using AutoAttack for zone travel. PlayerNav will resume on arrival. //pn stop cancels.')
            return aa('nav #z'..mark.zone)
        end
        if cmd=='route' and not has_mesh(z) then return say('Missing data/'..z..'.pnav.') end
        if cmd~='retrace' and (mark.pnav or has_mesh(z)) then
            mark.pnav=true
            return begin_mesh(z,m,mark,cmd)
        end
        if z~=190 then
            local limit=cmd=='retrace' and 120 or 30
            if distance(m.x,m.y,mark.x,mark.y)>limit then return say('Start within '..limit..' yalms of the mark.') end
            record_step(m)
            if mark.gap then return say('No continuous trail. Set a new mark and walk the route again.') end
        end
        S={phase='return',zone=z,name='Waypoint',start=clock()}
        return say((z==190 and 'Tomb grid' or 'Recorded trail')..' return. //pn stop cancels.')
    end
end

local gui
-- The chat commands and GUI use the same storage and movement checks.
local function edit_destination(op,name,new)
    local ok,why
    if S then why='Use //pn stop first.'
    elseif op=='delete' then ok,why=destinations.remove(name)
    elseif op=='rename' then ok,why=destinations.rename(name,new)
    elseif op=='create' then
        local m,z=position(),zone()
        if m and new and new.zone==z then m=new end
        if not m or not z or z==0 then why='Wait for normal movement and a valid position.'
        else ok,why=destinations.save(name,{zone=z,x=m.x,y=m.y,z=m.z,mapid=new and new.mapid or (not new and locations.map(m) or nil)}) end
    else why='Unknown mark operation.' end
    say(ok and ('Named destination '..(op=='create' and 'saved' or op=='rename' and 'renamed' or 'deleted')..'.') or why)
    return ok,why
end
local function command(cmd,name,y,alt,extra,...)
    cmd=(cmd or 'help'):lower()
    if cmd=='gui' then
        if not gui then return say('PlayerNav GUI is unavailable. Chat commands still work.') end
        if not name or name=='toggle' then gui.toggle()
        elseif name=='show' then gui.open()
        elseif name=='hide' then gui.hide()
        elseif name=='size' or name=='scale' then return say(gui.size(y))
        elseif name=='reset' then return say(gui.reset())
        elseif name=='compact' then return say(gui.compact(y))
        elseif name=='search' then return gui.search()
        else say('Use //pn gui [show|hide|toggle|size 10-32|size reset|compact on/off|search|reset].') end
        return
    end
    if cmd=='editname' then
        if not gui then return say('No active name dialog.') end
        if not gui.submitName(table.concat({name,y,alt,extra,...},' ')) then
            say('No active name dialog. Open New mark or Rename first.')
        end
        return
    end
    -- Turning sharing off must work even while navigating.
    if cmd=='friends' then
        local f=previewState.friends
        local action=(name or 'list'):lower()
        local ok,why
        if action=='list' then
            local list=f.list()
            say(('Friends: %d | Location sharing: %s'):format(#list,f.enabled() and 'On' or 'Off'))
            for _,n in ipairs(list) do say(n) end
            return
        elseif action=='share' then
            ok,why=f.share(y and y:lower())
            return say(ok and ('Friend location sharing: '..y:lower()) or why)
        elseif action=='cancel' then f.cancel();return say('Friend request cancelled.')
        elseif action=='add' then ok,why=f.add(y)
        elseif action=='remove' then ok,why=f.remove(y)
        else return say('Use //pn friends [list|add NAME|remove NAME|share on/off|cancel].') end
        return say(ok and 'Friend list updated.' or why)
    end
    if cmd=='transport' then
        local action=(name or 'status'):lower()
        if action=='cancel' and S then return finish('Stopped.') end
        if S and action~='status' and action~='search' and action~='filter' and action~='probe' then return say('Stop navigation first.') end
        if action=='preview' or action=='preview-walk' or action=='goto' then
            previewState.pending=nil;journeyView.cancel_preview()
        end
        return previewState.transport.command(action,table.concat({y,alt,extra,...},' '))
    end
    if not S and previewState.transport.busy() and cmd~='stop' and cmd~='status' and cmd~='pos' then return say('Transportation journey active. Use //pn stop first.') end
    if not S and (cmd=='route' or cmd=='travel' or cmd=='visit' or cmd=='goto' or cmd=='return') then previewState.transport.clearIdle() end
    if cmd=='log' then return say(journey.command(name)) end
    if cmd=='preload' then
        local previous=cache.mode()
        local message=cache.preference(name)
        if previous~=cache.mode() then journey.event('PRELOAD_MODE',cache.mode()) end
        return say(message)
    end
    if S and (S.phase=='pnav' or S.trip or S.phase=='learn' or S.returnMark) and cmd~='status' and cmd~='stop' and cmd~='pos' then
        return say('PNAV active. Use //pn stop first.')
    end
    if cmd=='mount' then
        local args={y,alt,extra,...};local parts={}
        for _,v in ipairs(args) do parts[#parts+1]=tostring(v) end
        return say(previewState.mounts.command(name,table.concat(parts,' ')))
    end
    if cmd=='begin' then
        if S then return say('Stop the current task first.') end
        local pending=previewState.pending
        if not pending then return say('No ready preview. Use Preview route first.') end
        local m,z=position(),zone()
        if not m or z~=pending.zone then return say('Preview origin changed. Preview again from this zone.') end
        if not origin_matches(m,pending.origin) then
            return say('You moved since preview. Preview again from your current position.')
        end
        if not journeyView.resume() then return say('Open a new preview before beginning.') end
        previewState.pending=nil
        if pending.trip then
            local destination=pending.trip.dest or {zone=pending.trip[#pending.trip].to}
            local err=journey.start(z,m,destination,'travel')
            if err then say(err) end
            return next_leg(pending.trip,m)
        end
        begin_mesh(z,m,pending.dest,'return',nil,true);S.cachedPlan=pending.cached
        return
    elseif cmd=='cancel' then
        previewState.pending=nil;journeyView.cancel_preview();journeyView.review(nil)
        return say('Preview cancelled.')
    elseif cmd=='history' then
        local h=previewState.history
        if name=='clear' then
            if y~='confirm' then return say('Use //pn history clear confirm to delete all saved previews.') end
            if h.clear() then journeyView.review(nil);journeyView.archive(nil);previewState.cacheReset=true;return say('Saved routes cleared.') end
            return say('Could not clear route cache.')
        elseif name=='keep' then
            if h.retain(y) then return say('Route history retention: '..y) end
            return say('Use //pn history keep 0-100.')
        elseif name=='open' then
            local v=h.load(y)
            if not v then return say('Saved preview not available.') end
            previewState.pending=nil;journeyView.cancel_preview();journeyView.review(v)
            return say('Saved preview — review only. Preview again to travel.')
        elseif name=='close' then journeyView.review(nil);return
        else
            local entries,keep=h.list()
            say(('Saved previews: %d / %d'):format(#entries,keep))
            for i,e in ipairs(entries) do say(e.id..' | '..e.name) end
            return
        end
    end
    local namedQuery=table.concat({name,y,alt,extra,...},' ')
    if cmd=='export' then
        local dest=destinations.get(namedQuery)
        if not dest then return say('Unknown mark. Use //pn export <mark name>.') end
        local code,why=previewState.markCode.encode(dest)
        if not code then return say(why) end
        -- Never put a share token into the journey log.
        windower.add_to_chat(207,'[PN] Location code: '..code)
        if windower.copy_to_clipboard then
            local ok=pcall(windower.copy_to_clipboard,code)
            if ok then windower.add_to_chat(207,'[PN] Copied to clipboard.') end
        end
        return
    elseif cmd=='import' then
        if S then return say('Stop navigation before importing.') end
        local p,why=previewState.markCode.decode(name)
        if not p then return say(why) end
        if not previewState.validZone(p.zone) then return say('Unknown zone in location code.') end
        local label=table.concat({y,alt,extra,...},' ')
        local ok
        if label=='' then
            local area=res.zones[p.zone]
            label=(area.en or 'Zone '..p.zone):gsub('[^%w _%-]',''):sub(1,60)..' mark'
            ok,why=previewState.saveUnique(label,p)
        else
            ok,why=destinations.save(label,p)
            if ok then why=label end
        end
        return say(ok and ('Imported mark: '..why) or why)
    elseif cmd=='friend' then
        if S then return say('Stop navigation before requesting a location.') end
        local ok,why=previewState.friends.request(name)
        return say(ok and ('Requesting a one-time location from '..name..'...') or why)
    end
    if cmd=='marks' then
        local saved=destinations.list()
        if #saved==0 then return say('No named destinations. Use //pn mark <name>.') end
        for _,v in ipairs(saved) do say(v.name..' | '..describe(v)) end
        return
    end
    if cmd=='unmark' or cmd=='rename' or (cmd=='mark' and name) then
        if cmd=='unmark' then return edit_destination('delete',namedQuery) end
        if cmd=='rename' then
            local old,new=namedQuery:match('^(.-)%s+=>%s+(.+)$')
            if not old then old,new=name,y; if alt or extra then return say('Use //pn rename Old Name => New Name.') end end
            return edit_destination('rename',old,new)
        end
        return edit_destination('create',namedQuery)
    end
    if cmd=='visit' or (cmd=='return' and name and namedQuery:lower()~='aa' and namedQuery:lower()~='travel') or (cmd=='route' and name and destinations.get(namedQuery)) then
        if S then return say('Use //pn stop first.') end
        local dest=destinations.get(namedQuery)
        if not dest then return say('Unknown destination. Use //pn marks.') end
        local m,z=position(),zone()
        if not m or not z or z==0 then return say('Wait for normal movement.') end
        if not has_mesh(z) or not has_mesh(dest.zone) then return say('Named destinations require PNAV for both zones.') end
        say('Destination: '..dest.name..' | '..describe(dest))
        if z~=dest.zone then return go_zone(z,m,dest.zone,dest,cmd=='route') end
        return begin_mesh(z,m,dest,cmd=='route' and 'route' or 'goto')
    end
    if cmd=='travel' or (cmd=='route' and name) then
        if S then return say('Use //pn stop first.') end
        local m,z=position(),zone()
        if not m or not z or z==0 then return say('Wait for normal movement.') end
        local query=table.concat({name,y,alt,extra,...},' '):lower()
        local goal=tonumber(query)
        if not goal then
            for id,r in pairs(res.zones or {}) do
                if type(r)=='table' and r.en and r.en:lower()==query then
                    if goal then return say('Multiple zones match. Use the numeric zone ID.') end
                    goal=id
                end
            end
        end
        if not goal or goal<=0 or not res.zones[goal] then return say('Use //pn travel <zone ID or exact name>.') end
        return go_zone(z,m,goal,nil,cmd=='route')
    end
    if cmd=='learn' then
        if S then return say('Use //pn stop first.') end
        local m,z=position(),zone()
        if not m or not z or z==0 then return say('Wait for normal movement.') end
        S=exits.new(z,m,clock())
        return say('Learning one walking exit. Walk straight across now, no warps. //pn stop cancels.')
    end
    if cmd=='npc' or cmd=='snapshot' then
        if S then return say('Use //pn stop first.') end
        local m,z=position(),zone()
        if not m or not z or z==0 then return say('Wait for a valid position.') end
        if cmd=='snapshot' then return say(locations.snapshot(z,m,mark)) end
        if not has_mesh(z) then return say('Missing PNAV for NPC approach.') end
        local t,why=locations.find(table.concat({name,y,alt,extra,...},' '))
        if not t then return say(why) end
        return begin_mesh(z,m,{x=t.x,y=t.y,z=t.z},'npc',{npc=true,id=t.id,name=t.name,untilTime=clock()+120})
    end
    if cmd=='mesh' or cmd=='maps' or cmd=='goto' then
        if S then return say('Use //pn stop first.') end
        local m,z=position(),zone()
        if not m or not z or z==0 then return say('Wait for normal movement and a valid zone.') end
        if cmd=='mesh' or cmd=='maps' then return begin_mesh(z,m,nil,cmd) end
        local x,b,c=tonumber(name),tonumber(y),tonumber(alt)
        if extra or not x or not b or not c or not (math.abs(x)<100000 and math.abs(b)<100000 and math.abs(c)<100000) then
            return say('Use //pn goto X Y Z (FFXI coordinates).')
        end
        return begin_mesh(z,m,{x=x,y=b,z=c},cmd)
    end
    if cmd=='mark' or cmd=='return' or cmd=='route' or cmd=='retrace' then return waypoint(cmd,name) end
    if S and S.phase=='return' and cmd~='status' and cmd~='stop' and cmd~='pos' then
        return say('Return active. Use //pn stop first.')
    end
    if cmd=='quiet' then quiet.command(name)
    elseif cmd=='pos' then
        local m=windower.ffxi.get_mob_by_target('me')
        if not m or not m.x or not m.y or not m.z then return say('Position unavailable.') end
        say(string.format('Zone %s | X: %.3f | Y: %.3f | Z: %.3f', tostring(zone()), m.x, m.y, m.z))
    elseif cmd=='farm' then
        name=name or last_player
        if not valid_name(name) then return say('Use //pn farm <player>.') end
        if S then return say('Stop the current task first with //pn stop.') end
        local p=windower.ffxi.get_player()
        if not p or not valid_name(p.name) or p.status~=0 then return say('Farm requires normal movement state.') end
        if name:lower()==p.name:lower() then return say('Cannot farm with yourself.') end
        quiet.command('on'); locate(name,true)
    elseif cmd=='handoff' then farm(name)
    elseif cmd=='find' then locate(name)
    elseif cmd=='search' then
        if name and name:lower()=='quiet' then quiet.command('on'); name=nil end
        if name=='fresh' then checkpoint=nil; geo_checkpoint=nil; last_seen=nil end
        if not S and checkpoint and checkpoint.zone==zone() and name~='free' and (not last_player or checkpoint.name:lower()==last_player:lower()) then S={name=checkpoint.name,zone=checkpoint.zone,phase='ready'} end
        if not S and last_player and zone() then
            S={name=last_player,zone=zone(),phase='ready'}
            say('Searching current zone for saved player '..last_player..'. Use //pn find '..last_player..' to check their zone.')
        end
        startsearch(false,name=='free'); if S then S.legacy=name=='legacy' end
    elseif cmd=='follow' then
        if not name or not mob(name) then return say('Player must be detectable for follow.') end
        if S then return say('Stop the current task first.') end
        save_target(name); S={name=name,zone=zone(),phase='ready'}; startsearch(true)
    elseif cmd=='stop' then if S and (S.phase=='travel') then aa('nav cancel') end; finish('Stopped.')
    elseif cmd=='ffxidb' then
        local option=(name or 'status'):lower()
        if option=='on' or option=='off' then
            local ok,err=ffxidbPreference.set(option=='on')
            if not ok then return say(err) end
        elseif option~='status' then return say('Use //pn ffxidb on | off | status') end
        say('Game map images: '..(ffxidbPreference.enabled() and 'On' or 'Off')..'. Import from Manager Game maps; current zone view.')
        if option=='status' then
            local z=zone()
            local p=ffxidbMaps.point(windower.ffxi.get_map_data,z,position())
            if not p then return say('Live map coordinates unavailable. Stand in a mapped zone.') end
            local path,size,source=ffxidbMaps.find(windower.windower_path,z,p.map,windower.addon_path)
            say(('Zone %d | Map %d | Pixel %.1f, %.1f'):format(z,p.map,p.x,p.y))
            if path then say((source=='game' and 'Imported game map' or 'FFXIDB override')..' ready ('..size..'px): '..path)
            else say('Missing map image. Import this zone in PlayerNavManager > Game maps.') end
        end
    elseif cmd=='status' then say(S and (S.name..': '..S.phase..' (zone '..tostring(S.zone or '?')..')') or ('Idle. Saved player: '..(last_player or 'none')))
        waypoint('status')
        if cache.status() then say(cache.status()) end
    else say('//pn gui | transport | begin | cancel | history | marks | mark <name> | export <name> | import CODE [name] | friends | friend NAME | visit <name> | npc [name] | snapshot | mesh | maps | mark | route [zone] | travel <zone> | learn | return [travel|aa] | retrace | goto X Y Z | find <name> | search [free|fresh|quiet|legacy] | follow <name> | farm [name] | handoff [name] | stop | status | pos | mount [on|off|random|chocobo|select] | ffxidb [on|off|status] | preload [balanced|low|off|status] | quiet [on|off|status|debug]') end
end
local function zoneName(id)
    local entry=id and res.zones and res.zones[id]
    return entry and entry.en or (id and ('Zone '..id) or 'Unknown zone')
end
local function render_journey_map()
    local dir=windower.addon_path..'cache/'
    local provider=assert(loadfile(windower.addon_path..'modules/game_atlas.lua'))().open(
        windower.addon_path..'data/map-images/',function(z,p)
            return ffxidbMaps.point(windower.ffxi.get_map_data,z,p)
        end,zone)
    local normal,clearCards=journeyMap.open(dir,ensure_diagnostics,provider)
    previewState.clearMapCards=clearCards
    local real=ffxidbMaps.open(windower,dir,ensure_diagnostics,zone)
    return function(view,mode,name,pause,slot)
        if mode:match('^ffxidb:') then
            local image,why=real(view,mode,pause,slot)
            if image then return image end
            local map=normal(view,'local',name,pause,slot)
            if map then map.mode=mode;map.fallback=why end
            return map
        end
        if view.historyId then
            local h=previewState.history
            local saved=h.image(view.historyId,mode)
            if saved and saved.layoutVersion==journeyMap.layoutVersion then
                saved.id=view.id;saved.revision=view.mapRevision;saved.mode=mode;return saved
            end
            local path=h.imageTarget(view.historyId,mode)
            if path then
                local map=normal(view,mode,name,pause,slot,path)
                if map then h.saveImage(view.historyId,mode,map);return map end
            end
        end
        return normal(view,mode,name,pause,slot)
    end
end
local journeyPreview=assert(loadfile(windower.addon_path..'modules/journey_preview.lua'))()(
    journeyView,nav,journeyMap,function(z,pause,stage)
        local file=cache.file(z)
        -- Future-leg work never replaces the current-zone mesh. The stage
        -- hook also enables cooperative chunked reads for large files.
        return file and nav.load(file,pause,nil,stage or function()pause()end)
    end,clock,render_journey_map(),zoneName,journey.event)
do
    local adapter={}
    function adapter.snapshot() return previewState.transport.atlas() end
    function adapter.identity() local v=adapter.snapshot();if v then return v.id,v.mapRevision end end
    function adapter.preview_request() end
    function adapter.preview_valid() return false end
    local clearWalking=previewState.clearMapCards
    local render=render_journey_map()
    local clearTransport=previewState.clearMapCards
    previewState.clearMapCards=function()clearWalking();clearTransport()end
    previewState.transportAtlas=assert(loadfile(windower.addon_path..'modules/journey_preview.lua'))()(
        adapter,nav,journeyMap,function()end,clock,function(v,mode,name,pause,slot)
            return render(v,mode,name,pause,slot+20)
        end,zoneName,journey.event)
end
local function guiFailed(err)
    if gui then pcall(gui.destroy);gui=nil end
    say('PlayerNav GUI unavailable: '..tostring(err))
end
do
    local ok,result=pcall(function()
        local factory=assert(loadfile(windower.addon_path..'modules/gui.lua'))()
        local function chatOpen()
            -- The buffer can retain old text after the chat box closes.
            -- Only an explicit boolean from is_open identifies its focus.
            local chat=windower.chat
            if chat and type(chat.is_open)=='function' then
                local ok,open=pcall(chat.is_open)
                if ok and type(open)=='boolean' then return open end
            end
            local info=windower.ffxi.get_info()
            if info and type(info.chat_open)=='boolean' then return info.chat_open end
        end
        return factory({
            version=_addon.version,command=command,marks=destinations.list,getMark=destinations.get,
            edit=edit_destination,zoneName=zoneName,
            friends=previewState.friends,transport=previewState.transport,
            transportSearch=function()
                if chatOpen()==false then pcall(windower.send_command,'type "//pn transport filter "') end
            end,
            captureMark=function()
                local m,z=position(),zone()
                if m and z and z>0 then return {zone=z,x=m.x,y=m.y,z=m.z,mapid=locations.map(m)} end
            end,
            chatOpen=chatOpen,
            nativeName=function()
                -- Only prefill if the client confirms that chat is closed.
                -- If its status is unavailable, keep the manual command shown.
                if chatOpen()~=false then return end
                pcall(windower.send_command,'type "//pn editname "')
            end,journey=function() return journeyView.snapshot(S,position()) end,
            journeyMap=journeyPreview.get,transportMap=function(mode)
                local map=previewState.transportAtlas.get(mode)
                if map then
                    local copy={};for k,v in pairs(map) do copy[k]=v end
                    copy.slot=(map.slot or 1)+20;return copy
                end
            end,history=previewState.history.list,
            mapTiming=function(detail)journey.event('MAP_TEXTURE_TIMING',detail)end,
            ffxidbEnabled=ffxidbPreference.enabled,mounts=previewState.mounts.settings,preload=cache.mode,
            ffxidbPosition=function(z,p)
                if ffxidbPreference.enabled() and zone()==z then
                    return ffxidbMaps.point(windower.ffxi.get_map_data,z,p)
                end
            end,
            state=function()
                return {zone=zone(),busy=S~=nil or previewState.transport.busy(),status=S and S.name or nil,
                    stage=S and (S.mountState and S.mountState.pending and 'mounting' or S.task and S.stage or S.phase) or nil,
                    remaining=S and S.route and #S.route or nil,
                    cache=cache.status(),mark=mark,logging=journey.enabled()}
            end
        },clock,windower.addon_path..'data/gui-position.tsv')
    end)
    if ok then gui=result
    -- Some minimal Windower test harnesses and installations have no texts
    -- library. The GUI is optional; never prevent navigation from loading.
    elseif windower.text then guiFailed(result) end
end
windower.register_event('addon command',command)
windower.register_event('mouse',function(...)
    local kind=...
    if (kind==1 or kind==4) and previewState.transport then pcall(previewState.transport.manual_input,'mouse') end
    if not gui then return end
    local ok,result=pcall(gui.mouse,...)
    if not ok then guiFailed(result);return end
    return result
end)
windower.register_event('keyboard',function(...)
    local dik,pressed,flags,blocked=...
    if pressed and not blocked and previewState.transport then
        local key=({[200]='up',[208]='down',[28]='enter',[156]='enter'})[dik] or 'other'
        pcall(previewState.transport.manual_input,key)
    end
    if not gui then return end
    local ok,result=pcall(gui.keyboard,...)
    if not ok then guiFailed(result);return end
    return result
end)
windower.register_event('prerender',function()
    local started=clock()
    if gui then
        local ok,err=pcall(gui.tick)
        if not ok then guiFailed(err) end
    end
    -- Make optional previews only when requested. Give movement and live
    -- planning priority; drop an unloaded mesh before a live replan starts.
    if previewState.cacheReset then journeyPreview.clear();previewState.transportAtlas.clear();previewState.clearMapCards();previewState.cacheReset=nil end
    local mode,companion
    if gui then
        local ok,a,b=pcall(gui.mapRequest)
        if ok then mode,companion=a,b else guiFailed(a) end
    end
    local allow=not S or (S.phase=='pnav' and not S.task)
    local preloadMode=cache.mode()
    local background=preloadMode=='balanced' and .001 or preloadMode=='low' and .0005 or false
    local transportMode
    if gui then local ok,v=pcall(gui.transportMapRequest);if ok then transportMode=v end end
    local worker=transportMode and previewState.transportAtlas or journeyPreview
    local workerCompanion,workerBackground=companion,background
    if transportMode then workerCompanion=nil;workerBackground=false end
    local ok,completed,worked=pcall(worker.tick,transportMode or mode,allow,clock(),workerCompanion,not S,workerBackground)
    if not ok then worker.clear();journey.event('MAP_PREVIEW_FAILED',tostring(completed))
    elseif completed and gui then
        local success,err=pcall(transportMode and gui.transportMapReady or gui.mapReady,completed)
        if not success then guiFailed(err) end
    end
    previewState.mapWorked=ok and worked
    previewState.uiSeconds=clock()-started
end)
-- Keep one guarded movement callback and attribute its entire duration to
-- the phase which actually ran, including idle mesh work and zone settling.
local function movement_tick()
    quiet.tick()
    previewState.friends.tick()
    -- Sample only local waypoint tests at higher frequency. Preserve the
    -- existing 200 ms player search and Tomb planner cadence.
    local now=clock()
    if previewState.transport then
        local ok,handled=pcall(previewState.transport.tick,now)
        if not ok then finish('Transportation stopped: '..tostring(handled));return end
        if handled then return end
    end
    if not S then
        local err=cache.tick(now)
        if err then say(err) end
    end
    if S and (S.phase=='learn' or S.phase=='cross' or S.phase=='settle') then
        local ok,err=pcall(travel_tick,now)
        if ok and S and (S.phase=='cross' or S.phase=='settle') then
            local future=S.phase=='settle' and S.zone or S.trip and S.trip[1] and S.trip[1].to
            local notice=cache.warm(future,nil,(clock()-now)+(previewState.uiSeconds or 0))
            if notice then journey.event('MESH_WARM',notice) end
        end
        if not ok then finish('Walking exit stopped: '..tostring(err)) end
        return
    end
    if S and S.phase=='pnav' then
        if mark and mark.zone~=190 and now-trailClock>=.055 then
            trailClock=now
            record_step(position())
        end
        local started=clock()
        local ok,err=pcall(mesh_tick,now)
        if ok and S and S.phase=='pnav' and not S.task and not S.readiness and S.trip and S.trip[1] and not journeyPreview.busy()
            and (not previewState.mapWorked or now-(S.lastWarm or 0)>=.10) then
            S.lastWarm=now
            local notice=cache.warm(S.trip[1].to,previewState.mapWorked and .001 or .002,clock()-started+(previewState.uiSeconds or 0))
            if notice then journey.event('MESH_WARM',notice) end
        end
        if not ok then finish('PNAV stopped: '..tostring(err)) end
        return
    end
    if mark and mark.zone~=190 and now-trailClock>=.055 then
        trailClock=now
        if S and S.phase=='return' then
            local ok,err=pcall(return_tick,now)
            if not ok then finish('Return stopped: '..tostring(err)) end
            return
        elseif not S then record_step(position()) end
    end
    if S and S.phase=='return' and S.zone~=190 then return end
    if now-last<0.2 then return end; last=now
    local here=windower.ffxi.get_mob_by_target('me')
    local z=zone()
    if checkpoint and z and checkpoint.zone~=z then checkpoint=nil end
    if here and here.x and here.y then
        if recent and recent.zone==z then
            local dx,dy=here.x-recent.x,here.y-recent.y
            local len=math.sqrt(dx*dx+dy*dy)
            if len>=0.3 then motion={dx=dx/len,dy=dy/len,time=last,zone=z}; recent={x=here.x,y=here.y,zone=z} end
        else recent={x=here.x,y=here.y,zone=z}; motion=nil end
    end
    if not S then return end
    if S.phase=='return' then
        local ok,err=pcall(return_tick,last)
        if not ok then finish('Return stopped: '..tostring(err)) end
        return
    end
    if S.phase=='ready' then
        if S.auto_farm then
            if zone()~=S.zone then return finish('Zone changed before farm search.') end
            if S.settle and os.time()<S.settle then return end
            local p=windower.ffxi.get_player()
            if not p or p.status~=0 then
                if os.time()>=S.deadline then return finish('Timed out waiting for normal movement state.') end
                return
            end
            local t,m=mob(S.name),windower.ffxi.get_mob_by_target('me')
            if t and m and m.x and m.y and m.z and t.z and math.abs(m.z-t.z)<2 and distance(m.x,m.y,t.x,t.y)<=2 then
                local name=S.name; finish(); return farm(name)
            end
            if S.zone==190 and not S.approach_done and m and m.z and math.abs(m.z)<2 and distance(m.x,m.y,-120,248.5)<35 then
                if #entry_points~=123 then return finish('Entrance route missing or incomplete.') end
                aa('nav cancel'); stopmove()
                S.entry={i=1,stage='walk'}; S.phase='approach'; S.deadline=os.time()+900
                say('Following PlayerNav entrance-only route.')
                return
            end
            if S.zone==190 and not S.approach_done then
                if entrance_arrived(m) then S.approach_done=true
                elseif m and m.z then
                    local closest=math.huge; local idx
                    for i,v in ipairs(entry_points) do local d=distance(m.x,m.y,v.x,v.y); if d<closest then closest=d; idx=i end end
                    if closest<8 and idx then
                        S.entry={i=idx,stage='walk'}; S.phase='approach'; S.deadline=os.time()+900
                        say('Resuming entrance approach before protection.'); return
                    end
                    if not geometry then local ok,g=pcall(dofile,windower.addon_path..'geometry.lua'); if ok then geometry=g.load(windower.addon_path..'data/geometry190.txt') end end
                    if not geometry or not geometry.near(m,1.5) or m.y>-130 then return finish('Cannot confirm deep dungeon entry; move to entrance route or complete entrance manually.') end
                    S.approach_done=true
                else return finish('Cannot confirm dungeon position.') end
            end
            -- Protect local farming travel in the target zone, including unmapped zones.
            local sneak,invis=false,false
            for _,id in pairs(p.buffs or {}) do
                if id==71 then sneak=true elseif id==69 then invis=true end
            end
            if not S.protect_at then
                aa('stop'); stopmove(); S.protect_at=os.time()+2
                say('Preparing Sneak and Invisible before local travel.')
                return
            end
            if os.time()<S.protect_at then return end
            if not S.protect_stage then
                if sneak and invis and protection_left(71)>300 and protection_left(69)>300 then
                    say('Both protections have more than five minutes remaining; skipping refresh.')
                    return startsearch(false,false)
                end
                S.protect_stage='clear'; S.protect_clear=os.time()
                say('Refreshing protection together: Sneak first, then Invisible.')
                if invis then windower.send_command('lua c cancel 69') end
                if sneak then windower.send_command('lua c cancel 71') end
                return
            end
            if S.protect_stage=='clear' then
                if sneak or invis then
                    if os.time()-S.protect_clear>=12 then
                        return finish('Old protection still active; load Cancel (//lua load cancel) or remove buffs manually, then retry.')
                    end
                    return
                end
                protection_end={}
                S.protect_stage='apply'; S.protect_sent=os.time()
                aa('sneak invis')
                say('Waiting for AutoAttack to apply Sneak then Invisible.')
                return
            end
            if not sneak or not invis then
                S.protect_confirm=nil
                if os.time()-S.protect_sent>=40 then
                    return finish('Sneak or Invisible unavailable; farming search cancelled for safety.')
                end
                return
            end
            if not S.protect_confirm then S.protect_confirm=os.time()+3; return end
            if os.time()<S.protect_confirm then return end
            say('Sneak and Invisible confirmed; starting protected search.')
            return startsearch(false,false)
        end
        return
    end
    if os.time()>=S.deadline then if S.phase=='travel' then aa('nav cancel') end; return finish('Timed out; locate again or search manually.') end
    if S.phase=='query' then return end
    if S.phase=='travel' and S.returnMark then
        if not mark or mark.zone~=S.zone then aa('nav cancel');return finish('Mark unavailable.') end
        if z~=S.zone then S.settle=nil;return end
        local current=position()
        if not current then S.settle=nil;return end
        if not S.settle then S.settle=last+5;aa('nav cancel');return end
        if last>=S.settle then return begin_mesh(z,current,mark,'return') end
        return
    end
    if S.phase=='travel' then if zone()==S.zone then S.phase='ready'; if S.auto_farm then S.settle=os.time()+10; say('Arrived; waiting for travel to settle before automatic search.') else say('Arrived in target zone. Wait for AA travel to finish, then //pn search.') end end; return end
    if zone()~=S.zone then return finish('Zone changed; stopped.') end
    if S.phase=='approach' then return entry_tick(here) end
    if os.time()<S.begin then return end
    local p=windower.ffxi.get_player(); local m=windower.ffxi.get_mob_by_target('me')
    if not p or p.status~=0 or not m or not m.x or not m.y then return finish('Not in normal movement state; stopped.') end
    local t=mob(S.name); local now=clock()
    if t and type(t.z)=='number' then last_seen={name=S.name:lower(),zone=S.zone,x=t.x,y=t.y,z=t.z,time=now} end
    if t and math.abs((m.z or 0)-(t.z or 0))<2 and distance(m.x,m.y,t.x,t.y)<=2 then local name,auto=S.name,S.auto_farm; finish('Reached '..name..'.'); if auto then return farm(name) end; return end
    if t and t.z and m.z and not S.free and not S.legacy and has_mesh(S.zone) then
        stopmove()
        return begin_mesh(S.zone,m,{x=t.x,y=t.y,z=t.z},'approach',
            {id=t.id,name=t.name,farm=S.auto_farm,untilTime=now+120,replan=now+1})
    end
    if S.zone==190 and not S.free and S.phase=='search' then if S.legacy then return tomb_tick(m,t,now) else return geo_tick(m,t,now) end end
    if not t and S.phase=='follow' then return finish('Player no longer detectable.') end
    if S.goal and entity_wait(S,m,S.goal.x,S.goal.y,t,now,S.progress and now-S.progress.time>=1.5 and distance(m.x,m.y,S.progress.x,S.progress.y)<0.8) then return end
    if S.progress and now-S.progress.time>=1.5 then
        if distance(m.x,m.y,S.progress.x,S.progress.y)<0.8 then S.fail=S.fail+1; stopmove() else S.fail=0 end
        S.progress=nil
    end
    if S.fail>=8 then return finish('Blocked repeatedly; move manually and retry.') end
    if not S.progress then S.progress={x=m.x,y=m.y,time=now} end
    local dx,dy
    -- Explore a small graph of actual positions, not imaginary waypoints.
    local function node_at(x,y)
        for i,n in ipairs(S.nodes) do if distance(x,y,n.x,n.y)<3 then return i end end
    end
    local function add_node(x,y,parent)
        local i=#S.nodes+1; S.nodes[i]={x=x,y=y,parent=parent,tried={}}; return i
    end
    if not S.node then S.node=add_node(m.x,m.y,nil) end
    local n=S.nodes[S.node]
    if S.goal then
        local d=distance(m.x,m.y,S.goal.x,S.goal.y)
        if d<1.8 then
            local old=S.node
            S.node=S.goal.back or node_at(m.x,m.y) or add_node(m.x,m.y,old)
            S.goal=nil; S.fail=0; S.progress=nil; stopmove()
        elseif S.fail>0 or now-S.goal.time>5 then
            if S.goal.recover or S.goal.back then return finish('Known return path blocked; move manually and retry.') end
            S.blocked=S.blocked+1; S.goal=nil; S.fail=0; S.progress=nil; stopmove()
            -- Return to the last confirmed position before trying another branch.
            if distance(m.x,m.y,n.x,n.y)>2 then
                S.goal={x=n.x,y=n.y,time=now,back=S.node,recover=true}
            end
        end
    end
    n=S.nodes[S.node]
    if not S.goal then
        if S.steps>=100 or S.blocked>=35 then return finish('Search budget reached; player not detected or route blocked.') end
        local best,score
        for i=0,7 do
            if not n.tried[i] then
                local a=i*math.pi/4; local x,y=n.x+6*math.cos(a),n.y+6*math.sin(a)
                local v=20; for _,q in ipairs(S.nodes) do v=math.min(v,distance(x,y,q.x,q.y)) end
                if t then v=v-0.7*distance(x,y,t.x,t.y) end
                if not score or v>score then best={x=x,y=y,time=now,dir=i}; score=v end
            end
        end
        if t and distance(m.x,m.y,t.x,t.y)<6 and not n.direct then
            n.direct=true; best={x=t.x,y=t.y,time=now,direct=true}
        end
        if best then
            if best.dir then n.tried[best.dir]=true end
            S.goal=best; S.steps=S.steps+1
        elseif n.parent then
            local q=S.nodes[n.parent]; S.goal={x=q.x,y=q.y,time=now,back=n.parent}
        else return finish('Nearby routes exhausted; move manually and retry.') end
        S.progress={x=m.x,y=m.y,time=now}
    end
    if S.goal.direct and t then S.goal.x=t.x; S.goal.y=t.y end
    dx,dy=S.goal.x-m.x,S.goal.y-m.y
    windower.ffxi.run(dx,dy); running=true
end
windower.register_event('prerender',function()
    local started=clock()
    local mode=S and (S.phase=='pnav' and (S.task and 'planning' or 'following') or S.phase) or 'idle'
    local ok,err=pcall(movement_tick)
    local ui=previewState.uiSeconds or 0
    previewState.uiSeconds=nil
    if not ok then finish('PlayerNav stopped: '..tostring(err)) end
    journey.performance(started,math.max(0,clock()-started)+ui,mode)
end)
windower.register_event('zone change',function(newZone)
    previewState.friendReadyAt=clock()+3
    previewState.pending=nil;journeyView.cancel_preview()
    journeyPreview.cancel()
    if gui then pcall(gui.cancelEditor) end
    cache.reset(newZone or zone())
    if mark then mark.gap=true;mark.points={} end
    geo_checkpoint=nil;last_seen=nil;stopmove()
    local z=newZone or zone()
    if previewState.transport and previewState.transport.zone_changed(z) then return end
    if not S then return end
    if S.phase=='learn' then
        local ok,msg=pcall(exits.save,S,z,clock())
        return finish(ok and msg or 'Could not save exit.')
    elseif S.phase=='cross' then
        if z~=S.trip[1].to then return finish('Unexpected zone. Return stopped.') end
        journeyView.enter(z,clock())
        table.remove(S.trip,1)
        S={phase='settle',zone=z,trip=S.trip,name='Waiting for zone',untilTime=clock()+60}
        say('Entered zone '..z..'. Waiting for normal movement.')
    elseif S.phase~='travel' and S.phase~='query' then finish('Zone changed; stopped.') end
end)
windower.register_event('logout',function()
    if previewState.transport then previewState.transport.logout() end
    previewState.friends.cancel()
    previewState.friendReadyAt=clock()+3
    journeyPreview.clear()
    if gui then pcall(gui.cancelEditor) end
    cache.reset();nav.clear_cache(); mark=nil; protection_end={}; finish('Logged out.')
    journey.close_profile()
end)
windower.register_event('unload',function()
    if previewState.transport then previewState.transport.stop() end
    previewState.friends.cancel()
    journeyPreview.clear()
    if gui then pcall(gui.destroy);gui=nil end
    stopmove();journey.finish('Addon unloaded');journey.close_profile()
end)
