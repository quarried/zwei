local ui <const> = zwei.ui
local ops <const> = require "zwei.builtin.text.operations"
local icon <const> = "symbol:wand.and.stars"
local source <const> = "text.transforms"
local M = {}

local function store() return zwei.store(source) end
local function label(id) return ops.by_id[id] and ops.by_id[id][1] or "Missing step" end
local function summary(steps) return table.concat(zwei.tbl.map(steps, label), " → ") end

local function clipboard()
  local text = zwei.clip.safe_text()
  if not text or text == "" then zwei.fail("Copy unprotected text first") end
  return text
end

local function copy(text, paste)
  if not text or text == "" then return end
  if not zwei.clip.copy(text, { paste = paste, toast = "result" }) then
    zwei.fail(paste and "Could not paste the result" or "Could not copy the result")
  end
end

local function compute(text, steps)
  local args = { text = text, steps = steps }
  if #text < 16384 and #steps < 7 then return ops.work(args) end
  local result, err = zwei.worker("zwei.builtin.text.operations", args)
  return result or { error = err or "Could not transform this text" }
end

local Editor = {
  title = "Transform Text",
  icon = icon,
  size = { 720, 464 },
  shortcuts = { "cmd+l", "cmd+o", "cmd+s", "cmd+enter", "shift+cmd+enter" },
}

function Editor:close()
  if self.job then self.job:cancel() end
  self.job, self.text, self.output = nil, nil, nil
end

function Editor:preview()
  if self.job then self.job:cancel() end
  self.output, self.problem, self.job = nil, nil, nil
  if self.text == "" or #self.steps == 0 then return end
  local text, steps = self.text, self.steps
  local function finish(result)
    if self.text ~= text or self.steps ~= steps then return end
    self.output, self.problem, self.job = result.text, result.error, nil
  end
  if #text < 16384 and #steps < 7 then return finish(compute(text, steps)) end
  self.job = zwei.go(function()
    zwei.wait(0.08)
    finish(compute(text, steps))
    self:redraw()
  end)
end

function Editor:load(args)
  self.text, self.name = args.text or "", args.name
  self.steps = zwei.tbl.copy(args.steps or {})
  self.undo, self.redo = {}, {}
  self:preview()
end

local function snapshot(self) return { steps = self.steps, name = self.name } end

function Editor:edit(steps, name)
  if #self.undo >= 64 then table.remove(self.undo, 1) end
  self.undo[#self.undo + 1], self.redo = snapshot(self), {}
  self.steps, self.name = steps, name or self.name
  self:preview()
end

function Editor:restore(from, to)
  if #from == 0 then return end
  to[#to + 1] = snapshot(self)
  local state = table.remove(from)
  self.steps, self.name = state.steps, state.name
  self:preview()
end

function Editor:choose()
  local saved, choices = store(), {}
  for _, name in ipairs(zwei.tbl.keys(saved)) do
    local steps = saved[name]
    if type(steps) == "table" and #steps > 0 then
      choices[#choices + 1] = { title = name, subtitle = summary(steps), icon = icon, action = "Load Steps" }
    end
  end
  if #choices == 0 then
    zwei.toast("Save a transform to reuse its steps")
    return
  end
  local row = zwei.pick(choices, { title = "Load Transform", placeholder = "Search saved transforms", icon = icon })
  if not row or not self.text then return end
  if not saved[row.title] then zwei.fail("This transform was deleted") end
  self:edit(zwei.tbl.copy(saved[row.title]), row.title)
end

function Editor:add()
  local choices = {}
  local input = self.output or self.text
  for _, op in ipairs(ops.all) do
    local item = { title = op[1], id = op.id, icon = "symbol:" .. op[2], action = "Add Step" }
    if input ~= "" and #input < 16384 then
      item.preview = function()
        local result, err = ops.apply(op, input)
        return { text = result or err, mono = true }
      end
    end
    choices[#choices + 1] = item
  end
  local row = zwei.pick(choices, { title = "Add Step", placeholder = "Search operations", icon = icon })
  if not row or not self.text then return end
  local steps = zwei.tbl.copy(self.steps)
  steps[#steps + 1] = row.id
  self:edit(steps)
end

function Editor:save()
  if #self.steps == 0 then return end
  local name = zwei.ask("Name this transform", { default = self.name, ok = "Save" })
  if not name then return end
  name = zwei.str.trim(name)
  if name == "" then zwei.fail("Enter a name") end
  local saved = store()
  if
    saved[name]
    and name ~= self.name
    and not zwei.confirm("Replace “" .. name .. "”?", { ok = "Replace", danger = true })
  then
    return
  end
  saved[name] = zwei.tbl.copy(self.steps)
  self.name = name
  zwei.refresh(source)
  zwei.toast("Saved “" .. name .. "”")
end

function Editor:keypressed(key)
  if key == "cmd+enter" or key == "shift+cmd+enter" then
    zwei._task.act(copy, self.output, key == "shift+cmd+enter")
  elseif key == "cmd+l" then
    zwei._task.act(self.add, self)
  elseif key == "cmd+o" then
    zwei._task.act(self.choose, self)
  elseif key == "cmd+s" then
    zwei._task.act(self.save, self)
  else
    return false
  end
end

local function button(symbol, tip, enabled, on)
  return ui.button { icon = "symbol:" .. symbol, label = tip, tip = tip, enabled = enabled, on = on, style = "plain" }
end

function Editor:ui()
  local steps = { h = 116, gap = 5, pad = 4 }
  for i, id in ipairs(self.steps) do
    local function move(by)
      local next = zwei.tbl.copy(self.steps)
      table.remove(next, i)
      if by then table.insert(next, i + by, id) end
      self:edit(next)
    end
    steps[i] = ui.row {
      gap = 8,
      align = "center",
      ui.text { tostring(i), color = "dim", style = "digits", w = 22 },
      ui.text { label(id), grow = true },
      button("chevron.up", "Move earlier", i > 1, function() move(-1) end),
      button("chevron.down", "Move later", i < #self.steps, function() move(1) end),
      button("minus.circle", "Remove step", true, function() move() end),
    }
  end
  if #steps == 0 then
    steps[1] =
      ui.text { "Add a step to preview its effect. Saved transforms keep only the steps.", color = "dim", lines = 2 }
  end
  local available = self.output ~= nil
  local info = self.problem or (self.job and "Working…") or (available and zwei.str.bytes(#self.output) or "Result")
  return ui.col {
    gap = 10,
    pad = 16,
    align = "fill",
    ui.row {
      align = "center",
      gap = 10,
      ui.text { self.name or "Steps", weight = "semibold", grow = true },
      button(
        "arrow.uturn.backward",
        "Undo step change",
        #self.undo > 0,
        function() self:restore(self.undo, self.redo) end
      ),
      button(
        "arrow.uturn.forward",
        "Redo step change",
        #self.redo > 0,
        function() self:restore(self.redo, self.undo) end
      ),
      ui.button { "Add Step", icon = "symbol:plus", tip = "⌘L", on = self.add },
      ui.button { "Load…", icon = "symbol:folder", tip = "⌘O", on = self.choose },
      ui.button { "Save…", icon = "symbol:bookmark", enabled = #self.steps > 0, tip = "⌘S", on = self.save },
    },
    ui.card { pad = 4, align = "fill", ui.scroll(steps) },
    ui.row {
      align = "center",
      gap = 10,
      ui.text { "Input", style = "label" },
      ui.button {
        "Use Clipboard",
        size = "small",
        on = function()
          self.text = clipboard()
          self:preview()
        end,
      },
      ui.spacer { grow = true },
      ui.text { info, lines = 2, tip = info, color = self.problem and "warn" or "dim" },
    },
    ui.row {
      grow = true,
      equal = true,
      align = "fill",
      gap = 12,
      ui.card {
        grow = true,
        align = "fill",
        pad = 4,
        ui.editor {
          label = "Input",
          bind = { self, "text" },
          focus = true,
          grow = true,
          on = function() self:preview() end,
        },
      },
      ui.card {
        grow = true,
        align = "fill",
        pad = 4,
        ui.editor { label = "Result", value = self.output or "", editable = false, grow = true },
      },
    },
    ui.row {
      align = "center",
      gap = 8,
      ui.text { "⌘↩ Copy   ⇧⌘↩ Paste", color = "dim", style = "caption" },
      ui.spacer { grow = true },
      ui.button { "Paste Result", enabled = available, on = function() copy(self.output, true) end },
      ui.button { "Copy Result", style = "primary", enabled = available, on = function() copy(self.output) end },
    },
  }
end

function M.open(text, name) return zwei.push(Editor, { text = text, name = name, steps = name and store()[name] }) end

function M.saved()
  local out, saved = {}, store()
  for _, name in ipairs(zwei.tbl.keys(saved)) do
    local steps = saved[name]
    if type(steps) == "table" and #steps > 0 then
      local function run(paste)
        local result = compute(clipboard(), steps)
        if result.error then zwei.fail(result.error) end
        copy(result.text, paste)
      end
      out[#out + 1] = {
        title = name,
        icon = icon,
        subtitle = summary(steps),
        id = "transform:" .. name,
        keywords = { "text", "transform", "recipe" },
        action = "Preview Clipboard",
        run = function() M.open(zwei.clip.safe_text(), name) end,
        actions = {
          {
            "Transform and Copy Clipboard",
            key = "cmd+enter",
            icon = "symbol:doc.on.doc",
            run = function() run(false) end,
          },
          {
            "Transform and Paste Clipboard",
            key = "shift+cmd+enter",
            icon = "symbol:doc.on.clipboard",
            run = function() run(true) end,
          },
          { "Enter Text…", key = "cmd+e", icon = "symbol:pencil", run = function() M.open(nil, name) end },
          {
            "Delete Transform…",
            key = "cmd+delete",
            icon = "symbol:trash",
            keep_open = true,
            run = function()
              if zwei.confirm("Delete “" .. name .. "”?", { ok = "Delete", danger = true }) then
                require("zwei.builtin.zwei.personal").retarget("transform:" .. name)
                saved[name] = nil
                zwei.refresh(source)
              end
            end,
          },
        },
      }
    end
  end
  return out
end

return M
