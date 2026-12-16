local ui <const> = zwei.ui
local ws <const> = require "zwei.builtin.workspaces.workspace"
local Editor = { icon = "symbol:square.grid.2x2", size = { 660, 440 }, shortcuts = { "cmd+s" } }

function Editor:append(values)
  if not self.targets or not values then return end
  for _, value in ipairs(values) do
    self.targets[#self.targets + 1] = value
  end
  self.targets = zwei.tbl.uniq(self.targets)
end

function Editor:load(args)
  self.id, self.original = args.id, args.entry
  self.name = args.entry and args.entry.name or ""
  self.targets = {}
  self:append(args.entry and args.entry.targets)
  self:append(args.extra)
end

function Editor:close() self.targets = nil end

function Editor:save()
  if not self.targets then return end
  ws.save(self.id, self.original, self.name, self.targets)
  zwei.pop()
  zwei.toast("Workspace saved")
end

function Editor:app()
  local rows = {}
  for _, app in ipairs(zwei.app.list()) do
    if app.path and app.path ~= zwei.app.self() then rows[#rows + 1] = ws.describe(app.path) end
  end
  local selected = zwei.pick(zwei.tbl.sort(rows, "title"), { title = "Add App", placeholder = "Find an app" })
  if selected then self:append { selected.path } end
end

function Editor:link(index)
  local original = index and self.targets[index]
  local text = zwei.ask(
    "Website",
    { default = ws.link(original), placeholder = "https://example.com", ok = index and "Update" or "Add" }
  )
  if not text or not self.targets then return end
  local value = ws.link(zwei.str.trim(text))
  if not value then zwei.fail("Enter a web link without sign-in details") end
  if index then
    if self.targets[index] ~= original then zwei.fail("This item changed. Open it again.") end
    self.targets[index] = value
    self.targets = zwei.tbl.uniq(self.targets)
  else
    self:append { value }
  end
end

local add <const> = {
  { "App", "app", "cmd+i", Editor.app },
  { "Running", "square.stack", "cmd+r", function(self) self:append(ws.running()) end },
  { "File", "doc", "cmd+o", function(self) self:append(zwei.fs.choose { multiple = true, prompt = "Add Files" }) end },
  {
    "Folder",
    "folder",
    "shift+cmd+o",
    function(self) self:append(zwei.fs.choose { multiple = true, folder = true, prompt = "Add Folders" }) end,
  },
  { "Website", "globe", "cmd+l", Editor.link },
}
for _, spec in ipairs(add) do
  Editor.shortcuts[#Editor.shortcuts + 1] = spec[3]
end

function Editor:keypressed(key, event)
  if event and event.repeated then return end
  if key == "cmd+s" then return self:save() end
  for _, spec in ipairs(add) do
    if key == spec[3] then return spec[4](self) end
  end
  return false
end

local function button(symbol, tip, enabled, on)
  return ui.button { icon = "symbol:" .. symbol, label = tip, tip = tip, enabled = enabled, on = on, style = "plain" }
end

function Editor:ui()
  local n = #self.targets
  local ready = n > 0 and zwei.str.trim(self.name) ~= ""
  local bar = { gap = 8, align = "center", ui.text { "Add", style = "label" } }
  for _, spec in ipairs(add) do
    bar[#bar + 1] = ui.button { spec[1], icon = "symbol:" .. spec[2], tip = zwei.key.display(spec[3]), on = spec[4] }
  end
  local rows = { align = "fill", gap = 8, grow = true }
  for i, value in ipairs(self.targets) do
    local item = ws.describe(value)
    local function move(delta)
      if self.targets[i] ~= value then return end
      table.remove(self.targets, i)
      if delta then table.insert(self.targets, i + delta, value) end
    end
    local edit = (not item.path or ws.link(value))
      and button("pencil", "Edit Website", true, function() self:link(i) end)
    rows[i] = ui.row {
      gap = 8,
      align = "center",
      ui.icon { item.icon, size = 26 },
      ui.col {
        gap = 2,
        grow = true,
        align = "fill",
        ui.text { item.title, lines = 1, weight = "medium" },
        ui.text { item.subtitle, lines = 1, color = "dim", style = "caption", tip = item.subtitle },
      },
      edit or ui.spacer { w = 22 },
      button("chevron.up", "Move Earlier", i > 1, function() move(-1) end),
      button("chevron.down", "Move Later", i < n, function() move(1) end),
      button("minus.circle", "Remove Item", true, function() move() end),
    }
  end
  if n == 0 then rows[1] = ui.text { "Choose items above to open them together.", color = "dim" } end
  local focus = zwei.opt.workspaces.focus
  local hint = focus == "None" and "Open in the background" or (focus .. " item comes to the front")
  return ui.col {
    pad = 16,
    gap = 12,
    align = "fill",
    ui.field {
      label = "Workspace name",
      placeholder = "Workspace name",
      bind = { self, "name" },
      focus = true,
      submit_on_return = true,
      on = function() self:save() end,
    },
    ui.row(bar),
    ui.card { align = "fill", grow = true, pad = 10, ui.scroll(rows) },
    ui.row {
      gap = 8,
      align = "center",
      ui.text { zwei.str.plural(n, "item") .. " · " .. hint, color = "dim", style = "caption", grow = true },
      ui.button { "Cancel", on = function() zwei.pop() end },
      ui.button { "Save Workspace", style = "primary", tip = "⌘S", enabled = ready, on = self.save },
    },
  }
end

return {
  show = function(id, entry, extra)
    local spec = zwei.tbl.copy(Editor)
    spec.title = id and "Edit Workspace" or "Create Workspace"
    return zwei.push(spec, { id = id, entry = entry, extra = extra })
  end,
}
