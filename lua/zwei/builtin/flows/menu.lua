local ICON <const> = "symbol:point.3.connected.trianglepath.dotted"

local function item(f)
  return {
    f.name,
    icon = "symbol:" .. f.icon,
    disabled = (f.broken and "Has errors") or (f.disabled and "Disabled") or nil,
    run = function() zwei.flow.run(f.path) end,
  }
end

return {
  options = {
    { "favorites", {}, key = "flowmenu.favorites", type = "list", title = "Favorites", group = "Menu" },
    { "flowmenu", false, key = "bar.flowmenu", title = "Workflows Menu", type = "bool", group = "Items", order = 60 },
  },
  bar = {
    id = "flowmenu",
    name = "Workflows Menu",
    order = 60,
    default = false,
    icon = ICON,
    tooltip = "Workflows",
    opts = { "flowmenu" },
    menu = function()
      local fav, list = {}, zwei.flow.list()
      for _, name in ipairs(zwei.opt.flowmenu.favorites) do
        fav[name] = true
      end
      local out, rest = { { header = "Favorites" } }, {}
      for _, f in ipairs(list) do
        if fav[f.name] then
          out[#out + 1] = item(f)
        else
          rest[#rest + 1] = item(f)
        end
      end
      if #out == 1 then
        out[1] = { header = "Workflows" }
        for _, r in ipairs(rest) do
          out[#out + 1] = r
        end
        rest = {}
      end
      if #list == 0 then out[#out + 1] = { "No workflows yet", disabled = true } end
      if #rest > 0 then out[#out + 1] = { "All Workflows", items = rest } end
      local live = {}
      for _, s in ipairs(zwei.bar.list()) do
        if s.id:match("^status%.") then
          live[#live + 1] = { s.name, icon = "symbol:circle.dotted", run = function() zwei.bar.get(s.id):open() end }
        end
      end
      if #live > 0 then
        out[#out + 1] = { header = "Running" }
        for _, l in ipairs(live) do
          out[#out + 1] = l
        end
      end
      out[#out + 1] = "-"
      out[#out + 1] = {
        "Favorites",
        items = function()
          local picks = {}
          for _, f in ipairs(list) do
            picks[#picks + 1] = {
              f.name,
              checked = fav[f.name] or false,
              run = function() zwei.option.toggle("flowmenu.favorites", f.name) end,
            }
          end
          return picks
        end,
      }
      out[#out + 1] = {
        "Open Workflow Editor",
        icon = "symbol:square.grid.3x3.topleft.filled",
        run = function() zwei.host_op("flows.open", {}) end,
      }
      return out
    end,
  },
}
