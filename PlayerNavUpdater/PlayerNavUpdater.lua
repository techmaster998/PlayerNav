_addon.name = 'PlayerNavUpdater'
_addon.version = '0.2.1'
_addon.commands = {'pnu','playernavupdater'}
local function load_module(name)
 return assert(loadfile(windower.addon_path..'modules/'..name..'.lua'))()
end
local function say(message) windower.add_to_chat(207,'[PNU] '..message) end
local read_installation=load_module('installation')(windower.addon_path)
local clock=require('socket').gettime
local worker=load_module('worker')(windower.addon_path,clock)
local profile=io.open(windower.addon_path..'developer.txt','r')
local developer=profile and profile:read('*l')=='Feature-Testing'
if profile then profile:close() end
local controller=load_module('controller')(say,read_installation,worker,clock,developer)
local gui=load_module('gui')(controller)
local commands=load_module('commands')(controller,gui,say)
windower.register_event('addon command',commands)
windower.register_event('mouse',gui.mouse)
windower.register_event('unload',gui.destroy)
windower.register_event('prerender',function()
 local prior=controller.state().status
 controller.tick()
 if prior~=controller.state().status then gui.refresh() end
end)
say('Updater 0.2.1 ready. '..(developer and 'Developer: //pnu update (Feature-Testing)' or '//pnu gui | //pnu status'))
