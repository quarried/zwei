local F = {}

local function settings() zwei.open("x-apple.systempreferences:com.apple.Focus-Settings.extension") end

return {
  option = { "always", false, key = "focus.always", title = "Show When No Focus Is On", group = "Focus" },
  name = { "name", false, key = "focus.name", title = "Show Focus Name", group = "Focus" },
  bar = {
    id = "focus",
    order = 80,
    default = false,
    on = { "focus.change" },
    state = function()
      F = zwei.bar.focus()
      if F.error then return { icon = "symbol:moon.zzz", tooltip = F.error } end
      if not F.on then return { hidden = not zwei.opt.focus.always, icon = "symbol:moon", tooltip = "No Focus" } end
      return { icon = "symbol:" .. F.symbol, title = zwei.opt.focus.name and F.name or nil, tooltip = F.name }
    end,
    menu = function()
      if F.error then
        local rows = {
          { header = "Focus" },
          { F.error, disabled = true },
          { "Retry", icon = "symbol:arrow.clockwise", run = function() zwei.bar.update("focus") end },
        }
        if F.error == "Needs Full Disk Access" then
          rows[#rows + 1] = {
            "Open Privacy Settings…",
            run = function() zwei.open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") end,
          }
        end
        rows[#rows + 1] = { "Focus Settings…", run = settings }
        return rows
      end
      return { { header = F.on and F.name or "No Focus" }, "-", { "Focus Settings…", run = settings } }
    end,
  },
}
