local zwei = { headless = true, worker = true, _rpc = {}, _deferred = {} }
_G.zwei = zwei
package.loaded.zwei = zwei

local pure <const> =
  { json = true, str = true, tbl = true, path = true, fs = true, time = true, game = true, url = true }

setmetatable(zwei, {
  __index = function(t, k)
    if pure[k] then
      local m = require("zwei." .. k)
      rawset(t, k, m)
      return m
    end
    local stub = setmetatable({}, {
      __index = function(_, f)
        return function() error("zwei." .. k .. "." .. tostring(f) .. " is not available in a worker", 2) end
      end,
    })
    rawset(t, k, stub)
    return stub
  end,
})

zwei.log = setmetatable({}, {
  __call = function() end,
  __index = function()
    return function() end
  end,
})
zwei.on = function()
  return function() end
end
print = function() end

return zwei
