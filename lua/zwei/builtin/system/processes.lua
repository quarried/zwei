local M = {}

function M.quit(p, force)
  local label = p.name .. " (" .. p.pid .. ")"
  if
    force
    and not zwei.confirm(
      "Force quit " .. label .. "? Unsaved changes may be lost.",
      { ok = "Force Quit", danger = true, default = "cancel" }
    )
  then
    return
  end
  local ok, why = zwei.proc.kill(p.pid, force, p)
  if not ok then zwei.fail("Can’t quit " .. label .. ". " .. why) end
  zwei.toast("Sent " .. (force and "force quit" or "quit") .. " to " .. label)
  zwei.refresh()
end

function M.rows()
  local out = {}
  local list, err = zwei.proc.top()
  if err then zwei.fail(err) end
  for _, p in ipairs(list) do
    out[#out + 1] = {
      title = p.name,
      subtitle = string.format("%d · %.1f%% CPU · %s", p.pid, p.cpu, zwei.str.bytes(p.mem)),
      icon = "symbol:gearshape.2",
      id = "pid." .. p.pid .. "." .. p.start,
      action = "Quit",
      keep_open = true,
      run = function()
        M.quit(p)
        return false
      end,
      actions = {
        {
          "Force Quit",
          key = "cmd+enter",
          icon = "symbol:bolt",
          keep_open = true,
          run = function() M.quit(p, true) end,
        },
        {
          "Copy PID",
          key = "cmd+c",
          icon = "symbol:doc.on.doc",
          run = function() zwei.clip.copy(tostring(p.pid)) end,
        },
        {
          "Reveal Executable",
          icon = "symbol:folder",
          disabled = not p.path:find("^/") and "No path",
          run = function() zwei.open(p.path, { reveal = true }) end,
        },
      },
    }
  end
  return out
end

function M.open() zwei.push { title = "Processes", placeholder = "Search by name or PID", items = M.rows } end

return M
