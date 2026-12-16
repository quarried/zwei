local N <const> = _zwei_native

local M = {}

M.inspect = zwei.inspect

function M.profile(fn, n, ...)
  n = n or 1
  local t0 = N.now()
  for _ = 1, n do
    fn(...)
  end
  local dt = (N.now() - t0) / n
  return dt, string.format("%.3f ms", dt * 1000)
end

function M.reload() N.reload() end
function M.problems() return N.problems() end

local watching
function M.watch(on)
  if on == false then
    if watching then watching:stop() end
    watching = nil
    return
  end
  if watching then return end
  local debounced = zwei.timer.debounce(0.2, function() N.reload() end)
  watching = zwei.fs.watch(N.paths.config, function(paths)
    for _, p in ipairs(paths) do
      if p:match("%.lua$") then return debounced() end
    end
  end, { recursive = true })
end

function M.test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  zwei.log((ok and "pass " or "FAIL ") .. name .. (ok and "" or ("\n" .. err)))
  return ok
end

return M
