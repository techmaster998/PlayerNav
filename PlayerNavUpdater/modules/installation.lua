-- Read only the updater's known metadata fields; never execute file contents.
return function(addon_path)
 local root=addon_path:gsub('[/\\]+$','')..'/../PlayerNav'
 local function read(path)
  local f=io.open(path,'rb')
  if not f then return nil end
  local data=f:read(16385)
  f:close()
  if not data or #data>16384 then return nil end
  return data
 end
 local function exists(path)
  local f=io.open(path,'rb')
  if not f then return false end
  f:close()
  return true
 end
 return function()
  local installed=exists(root..'/PlayerNav.lua')
  local rollback=exists(root..'.rollback/PlayerNav.lua')
  local data=read(root..'/.playernav-version.json') or ''
  local ref=data:match('"ref"%s*:%s*"([%w%._/%-]+)"')
  local commit=data:match('"commit"%s*:%s*"([a-fA-F0-9]+)"')
  if not commit or #commit~=40 then commit=nil; ref=nil end
  if not installed then ref=nil; commit=nil end
  return {installed=installed,rollback=rollback,ref=ref,commit=commit}
 end
end
