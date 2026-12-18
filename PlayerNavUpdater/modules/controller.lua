return function(say)
 local state={selected='Stable',status='Preview only - no files changed'}
 local M={}
 function M.state() return state end
 function M.select(channel) state.selected=channel end
 function M.action(name) state.status=name..' (preview only)'; say(state.status) end
 return M
end
