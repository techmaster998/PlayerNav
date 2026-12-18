_addon.name = 'PlayerNavUpdater'
_addon.version = '0.1.2'
_addon.commands = {'pnu','playernavupdater'}
local function load_module(name)
 return assert(loadfile(windower.addon_path..'modules/'..name..'.lua'))()
end
local function say(message) windower.add_to_chat(207,'[PNU] '..message) end
local read_installation=load_module('installation')(windower.addon_path)
local controller=load_module('controller')(say,read_installation)
local gui=load_module('gui')(controller)
local commands=load_module('commands')(controller,gui,say)
windower.register_event('addon command',commands)
windower.register_event('mouse',gui.mouse)
windower.register_event('unload',gui.destroy)
say('GUI preview loaded. //pnu gui')
