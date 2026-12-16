local M = {}
local count = 0

function M.describe(items, snapshot)
  local out = {}
  for i, it in ipairs(items or {}) do
    if it == "-" or it.separator then
      out[#out + 1] = { separator = true }
    elseif it.header then
      out[#out + 1] = { header = it.header }
    else
      local kids = it.items
      if type(kids) == "function" then kids = kids() end
      local disabled = zwei.has.why(it)
      local children = snapshot and kids and {}
      if snapshot and not disabled then snapshot[i] = { run = it.run, items = children } end
      out[#out + 1] = {
        name = it[1] or it.title or it.name,
        icon = it.icon,
        key = it.key,
        checked = it.checked or nil,
        disabled = disabled,
        detail = it.detail,
        badge = it.badge,
        children = kids and M.describe(kids, children) or nil,
      }
    end
  end
  return out
end

function M.at(items, path)
  local cur, list = nil, items
  for _, i in ipairs(path or {}) do
    if type(list) == "function" then list = list() end
    cur = list and list[i + 1]
    if not cur then return nil end
    list = cur.items
  end
  return cur
end

function M.add(spec)
  count = count + 1
  local draw = spec.draw
  return zwei.bar.add {
    id = spec.id or ("menu" .. count),
    pkg = spec.pkg,
    name = spec.name,
    title = spec.title,
    icon = spec.icon,
    tooltip = spec.tooltip,
    w = spec.w,
    hidden = spec.hidden,
    menu = spec.items,
    click = spec.click,
    right = spec.right_click,
    scroll = spec.scroll,
    order = spec.order,
    draw = draw and function(w, h, it) return draw(w, h, 0, it) end,
  }
end

return M
