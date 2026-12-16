local ICON <const> = "symbol:equal.square"
local NUMBER_ICON <const> = "symbol:number"
local CONVERT_ICON <const> = "symbol:arrow.left.arrow.right"
local CURRENCY_ICON <const> = "symbol:banknote"
local EXAMPLES <const> = "Try 5 km to mi, 180 cm in ft and in, or -40 °C"
local PAD_ICON <const> = "symbol:list.number"

local calc <const> = require "zwei.calc"
local function engine() return require "zwei.builtin.calc.parse", require "zwei.builtin.calc.format" end

local function copy(text)
  return function() zwei.clip.copy(text) end
end

local function paste(text)
  return {
    "Paste",
    key = "cmd+enter",
    icon = "symbol:doc.on.clipboard",
    run = function() zwei.clip.copy(text, { paste = true }) end,
  }
end

local function row(id, title, subtitle, plain, icon)
  return {
    id = id,
    title = title,
    subtitle = subtitle,
    icon = icon or ICON,
    text = plain,
    action = "Copy",
    run = copy(plain),
    actions = { paste(plain) },
  }
end

local function retry()
  local rates = require("zwei.builtin.calc.rates").refresh(true):join()
  if not rates then zwei.toast("Couldn’t refresh exchange rates", { kind = "error" }) end
  zwei.refresh()
  return false
end

local function unavailable(code)
  return {
    title = code and ("No ECB rate for " .. code) or "Exchange rates are unavailable",
    subtitle = code and "Try another currency or refresh the rates" or "Check your internet connection and retry",
    icon = CURRENCY_ICON,
    action = "Retry",
    keep_open = true,
    run = retry,
  }
end

local LOADING <const> = {
  title = "Getting exchange rates…",
  subtitle = "European Central Bank rates from api.frankfurter.dev",
  icon = CURRENCY_ICON,
  disabled = "Loading",
}

local function get_rates(ctx)
  local task = require("zwei.builtin.calc.rates").refresh()
  if not task then return end
  if ctx then ctx.set { LOADING } end
  return task:join()
end

local function others(rec, o, ctx)
  if rec.kind == "currency" then
    local Rates = require "zwei.builtin.calc.rates"
    if not rec.q.u[1].d.f then
      local r = get_rates(ctx) or Rates.current
      if not rec.q.u[1].d.f then return { unavailable(r and rec.q.u[1].d.cur) } end
    else
      Rates.refresh()
    end
  end
  local _, F = engine()
  local items = {}
  for _, a in ipairs(F.alternatives(rec, o)) do
    local sub = a.name
    if rec.kind == "currency" then
      local rates = require "zwei.builtin.calc.rates"
      if rates.current then sub = sub .. " · " .. rates.label(rates.current) end
    end
    local it = row(a.id, a.title, sub, a.plain, rec.q.u and CONVERT_ICON or NUMBER_ICON)
    it.keywords = { a.name }
    items[#items + 1] = it
  end
  return items
end

local function dir() return zwei.paths.data .. "/pads" end
local function file(name) return dir() .. "/" .. name .. ".txt" end
local function current() return zwei.store("calc").pad or "Scratch" end
local function write(name, text)
  local ok, err = zwei.fs.write(file(name), text, { atomic = true })
  if not ok then zwei.toast("Can't save the pad: " .. tostring(err), { kind = "error" }) end
  return ok
end

local unsaved <const> = {}
local function flush()
  for name, state in pairs(unsaved) do
    local path = file(name)
    local current_text, err
    if zwei.fs.exists(path) then
      current_text, err = zwei.fs.read(path)
    end
    if err then
      zwei.toast("Can't check the saved pad: " .. tostring(err), { kind = "error" })
    elseif current_text ~= state.saved and current_text ~= state.text then
      local recovery = zwei.fs.free(file(name .. " (Recovered)"))
      local recovered = zwei.path.stem(recovery)
      if write(recovered, state.text) then
        state.name, state.saved, unsaved[name] = recovered, state.text, nil
        if current() == name then zwei.store("calc").pad = recovered end
        zwei.toast("Pad changed on disk. Saved edits to " .. recovered, { icon = PAD_ICON })
      end
    elseif current_text == state.text or write(name, state.text) then
      state.saved, unsaved[name] = state.text, nil
    end
  end
end
local save_soon <const> = zwei.timer.debounce(1, flush)
local function clean(name) return name and name:gsub("[/:]", "-"):gsub("^[%s.]+", ""):gsub("%s+$", "") or "" end

local function open_pad(name, line)
  flush()
  name = name or current()
  local p = file(name)
  local pending = unsaved[name]
  local text, err = pending and pending.text, nil
  if text == nil and zwei.fs.exists(p) then
    text, err = zwei.fs.read(p)
  end
  if err then return zwei.toast("Can't open the pad: " .. tostring(err), { kind = "error" }) end
  zwei.store("calc").pad = name
  local state = { name = name, text = text or "", saved = text }
  if pending then state.saved = pending.saved end
  if line then
    state.text = state.text .. ((state.text == "" or state.text:sub(-1) == "\n") and "" or "\n") .. line
    unsaved[name] = state
    flush()
  end
  local Pad <const> = require "zwei.builtin.calc.pad"
  local Rates <const> = require "zwei.builtin.calc.rates"
  local ui <const> = zwei.ui
  local function calculate(force)
    local o = calc.options()
    state.rates = o.money and Rates.load()
    local due = o.money and (force or Rates.due())
    state.r, state.fx, state.missing =
      Pad.eval(state.text, o, due and "…" or Rates.due(true) and "—" or "Rate unavailable")
    return state.fx and due
  end
  local function update(force)
    if not calculate(force) or state.waiting then return end
    state.waiting = true
    Rates.refresh(force):join()
    state.waiting = false
    if not state.closed then calculate() end
  end
  local function edit(text)
    state.text, unsaved[state.name] = text, state
    save_soon()
    update()
  end
  zwei.push {
    title = name,
    icon = PAD_ICON,
    size = { 680, 420 },
    load = function(self)
      state.unwatch = zwei.option.watch("calc", function()
        update()
        if not state.closed then self:redraw() end
      end)
      update()
    end,
    ui = function()
      local status, old
      if state.rates then
        status, old = Rates.label(state.rates)
      end
      local retry = state.fx and not state.waiting and (old or not state.rates or state.missing)
      status = status or (retry and "Couldn’t get exchange rates" or "Getting exchange rates…")
      return ui.col {
        gap = 0,
        align = "fill",
        ui.pad {
          value = state.text,
          answers = state.r.lines,
          spans = state.r.spans,
          focus = true,
          grow = true,
          on = edit,
        },
        ui.row {
          hidden = not state.fx,
          align = "center",
          pad = { 4, 16, 10, 16 },
          ui.text { status, style = "caption", color = "dim" },
          ui.spacer {},
          retry and ui.button {
            "Retry",
            icon = "symbol:arrow.clockwise",
            style = "plain",
            color = "accent",
            on = function() update(true) end,
          } or false,
        },
      }
    end,
    close = function()
      state.closed = true
      state.unwatch()
      flush()
    end,
  }
end

local function pads()
  flush()
  local items = {}
  for _, e in ipairs(zwei.fs.list(dir()) or {}) do
    local name = e.name:match("^(.+)%.txt$")
    if name and not e.dir then
      local sample = unsaved[name] and unsaved[name].text or zwei.fs.read(e.path, { max = 4096 }) or ""
      local first = zwei.str.oneline(sample:match("[^\n]*%S[^\n]*") or "", 100)
      items[#items + 1] = {
        title = name,
        subtitle = first ~= "" and first or "Empty",
        icon = PAD_ICON,
        action = "Open",
        badge = name == current() and "Last Used" or nil,
        run = function() open_pad(name) end,
        actions = {
          {
            "Rename",
            icon = "symbol:pencil",
            run = function()
              zwei.ask("New name for " .. name, { default = name, ok = "Rename" }, function(to)
                to = clean(to)
                if to == "" or to == name then return end
                local moved, err = zwei.fs.move(file(name), file(to), { exclusive = true })
                if not moved then
                  return zwei.toast(
                    err and ("Can't rename: " .. err) or ("A pad named " .. to .. " exists"),
                    { kind = "error" }
                  )
                end
                if unsaved[name] then unsaved[name].name = to end
                unsaved[to], unsaved[name] = unsaved[name], nil
                if current() == name then zwei.store("calc").pad = to end
                zwei.refresh()
              end)
            end,
          },
          {
            "Delete",
            icon = "symbol:trash",
            run = function()
              zwei.confirm("Delete " .. name .. "?", { ok = "Delete", danger = true }, function(yes)
                if yes then
                  local ok, err = zwei.fs.trash(file(name))
                  if not ok then return zwei.toast(err or "Can't move the pad to Trash", { kind = "error" }) end
                  unsaved[name] = nil
                  if current() == name then zwei.store("calc").pad = nil end
                  zwei.refresh()
                end
              end)
            end,
          },
        },
      }
    end
  end
  items[#items + 1] = {
    title = "New Pad",
    icon = "symbol:plus",
    action = "Create",
    run = function()
      zwei.ask("Pad name", { ok = "Create" }, function(name)
        name = clean(name)
        if name == "" then return end
        if not zwei.fs.exists(file(name)) then write(name, "") end
        open_pad(name)
      end)
    end,
  }
  return items
end

local function open_pads() zwei.push { title = "Pads", icon = PAD_ICON, placeholder = "Search pads", items = pads } end

local function uses_money(rec) return rec.kind == "currency" or (rec.r.src and rec.r.src.u and rec.r.src.u[1].d.cur) end

local function item(rec, o, rates)
  local money = uses_money(rec)
  local sub = rec.subtitle
  local stale
  if rec.r.rates and rates then
    local label, old = require("zwei.builtin.calc.rates").label(rates)
    sub, stale = (sub and sub .. " · " or "") .. label, old
  end
  local it = row("calc", rec.title, sub, rec.plain, money and CURRENCY_ICON or rec.q.u and CONVERT_ICON or ICON)
  it.score = 90
  local _, F = engine()
  local q = rec.q
  local value = q.pct and q.n * 100 or q.n
  local precise = F.precise(value)
  if precise then
    if q.pct then precise = precise .. "%" end
    local shown = tonumber((rec.plain:gsub("%%$", "")))
    if shown and not rec.r.mixed and not rec.r.radix and shown ~= value then
      if math.abs(shown - value) > math.abs(value) * 1e-14 then it.badge = "Rounded" end
      it.actions[#it.actions + 1] = { "Copy Full Precision · " .. precise, icon = NUMBER_ICON, run = copy(precise) }
    end
    local unit = rec.unit or q.u and require("zwei.builtin.calc.units").sym(q.u, q.n == 1)
    local answer = (o.dec == "," and precise:gsub("%.", ",") or precise) .. (unit and " " .. unit or "")
    if rec.r.em and unit and unit:find("em") or rec.r.ppi and unit == "px" then
      local meters = F.precise(require("zwei.builtin.calc.parse").si(q))
      answer = (o.dec == "," and meters:gsub("%.", ",") or meters) .. " m"
    end
    it.actions[#it.actions + 1] = {
      "Continue with Answer",
      key = "cmd+right",
      icon = ICON,
      keep_open = true,
      run = function()
        zwei.query(answer .. " ")
        return false
      end,
    }
  end
  if stale then
    it.actions[#it.actions + 1] =
      { "Refresh Exchange Rates", icon = "symbol:arrow.clockwise", keep_open = true, run = retry }
  end
  for _, note in ipairs(rec.r.notes or {}) do
    local x = F.quantity(note[2], o)
    it.actions[#it.actions + 1] = { "Copy " .. note[1] .. " · " .. x.short, icon = NUMBER_ICON, run = copy(x.plain) }
  end
  it.actions[#it.actions + 1] =
    { "Open in Calculator", icon = PAD_ICON, run = function() open_pad(nil, rec.r.input) end }
  if rec.short ~= rec.plain then
    table.insert(it.actions, 1, { "Copy with Unit", icon = "symbol:doc.on.doc", run = copy(rec.short) })
  end
  if rec.title ~= rec.plain and rec.title ~= rec.short then
    table.insert(it.actions, 1, { "Copy as Shown", icon = "symbol:textformat", run = copy(rec.title) })
  end
  local units = rec.q.u ~= nil
  it.drill_title = units and "Convert to Other Units" or "Number Formats"
  it.drill = function()
    zwei.push {
      title = units and "Other Units" or "Number Formats",
      placeholder = units and "Filter units" or "Filter formats",
      icon = units and CONVERT_ICON or NUMBER_ICON,
      items = others(rec, o),
    }
  end
  return it
end

local function based(rec)
  local base = rec.r.p and rec.r.p.base
  if not base or base == 10 or rec.q.u then return nil end
  local _, F = engine()
  local s = F.radix(rec.q.n, base)
  if not s or s == rec.title then return nil end
  local it = row("based", s, ({ [16] = "Hexadecimal", [2] = "Binary", [8] = "Octal" })[base], s, NUMBER_ICON)
  it.score = 89
  return it
end

local function evaluate(text, ctx, o)
  local P, F = engine()
  local Rates = require "zwei.builtin.calc.rates"
  local rates = o.money and Rates.load()
  local ok, r, err = pcall(P.run, text, o)
  if not ok then
    zwei.log.warn("calc: " .. tostring(r))
    return nil
  end
  if o.money and err and err.rates then
    rates = get_rates(ctx) or rates
    if not rates then return nil, unavailable() end
    ok, r, err = pcall(P.run, text, o)
    if not ok then return nil end
    if err and err.rates then return nil, unavailable(err.code) end
  elseif o.money and r and r.rates and Rates.due() then
    local task = Rates.refresh()
    if task then
      if ctx and not task:done() then
        local old = F.result(r, o)
        if old then ctx.set { item(old, o, rates) } end
      end
      local fresh = task:join()
      if fresh then
        rates = fresh
        ok, r, err = pcall(P.run, text, o)
        if not ok then return nil end
        if err and err.rates then return nil, unavailable(err.code) end
      end
    end
  end
  if not r then
    if err and err.dim then
      return nil, { title = err.title, subtitle = err.subtitle, icon = ICON, disabled = err.title }
    end
    return nil
  end
  local fine, rec = pcall(F.result, r, o)
  if not fine then
    zwei.log.warn("calc: " .. tostring(rec))
    return nil
  end
  if not rec then
    return nil, { title = "Choose another number format", icon = ICON, disabled = "Unsupported format" }
  end
  return rec, nil, rates
end

local last = {}

local function query(text, ctx)
  local o = calc.options()
  last.text, last.shown, last.raw = text, false, nil
  local rec, why, rates = evaluate(text, ctx, o)
  if not rec then return { why } end
  if rec.r.trivial and not rec.alt then return {} end
  if rec.title:gsub("[%s,]", "") == text:gsub("[%s,]", "") then return {} end
  last.shown = true
  return { item(rec, o, rates), based(rec) }
end

local function spans(text)
  local s = text:match("^%s*(.-)$")
  if last.raw == text then return last.spans end
  local P = engine()
  local o = calc.options()
  local shown = last.shown
  if last.text ~= s then
    local ok, r = pcall(P.run, s, o)
    shown = ok and r ~= nil and (not r.trivial or r.alone)
  end
  last.raw, last.spans = text, shown and P.tokens(text, o) or nil
  return last.spans
end

local function conversion_query(text, ctx)
  if text == "" then return {} end
  local o = calc.options()
  local rec, why, rates = evaluate(text, ctx, o)
  last.text, last.shown, last.raw = text, rec ~= nil, nil
  if rec and rec.q.u then
    if rec.r.conv or rec.r.mixed then return { item(rec, o, rates) } end
    local items = others(rec, o, ctx)
    if #items > 0 then return items end
  end
  return {
    why
      or { title = "Enter a value and compatible units", subtitle = EXAMPLES, icon = CONVERT_ICON, disabled = EXAMPLES },
  }
end

local function open_converter()
  zwei.push {
    title = "Convert Units",
    placeholder = "Enter a value and unit",
    icon = CONVERT_ICON,
    empty = { title = "Convert Units", subtitle = EXAMPLES, icon = CONVERT_ICON },
    query = conversion_query,
    spans = spans,
  }
end

return {
  name = "calc",
  title = "Calculator",
  icon = "symbol:plus.forwardslash.minus",
  order = 22,
  options = {
    { "precision", 10, min = 0, max = 15, title = "Decimal Places", group = "Format" },
    { "grouping", true, title = "Thousands Separators", group = "Format" },
    {
      "decimal",
      "system",
      choices = {
        { value = "system", title = "System" },
        { value = "dot", title = "1,234.5" },
        { value = "comma", title = "1.234,5" },
      },
      title = "Decimal Separator",
      group = "Format",
    },
    { "currency", true, title = "Convert Currencies (rates from api.frankfurter.dev)", group = "Currency" },
  },
  spans = spans,
  teardown = flush,
  events = { ["zwei.quit"] = flush },
  commands = {
    {
      "Calculator",
      icon = PAD_ICON,
      subtitle = "A pad that works out each line as you type",
      keywords = { "pad", "notepad", "soulver", "numi", "math" },
      run = function() open_pad() end,
      drill = open_pads,
      drill_title = "Pads",
      actions = { { "Pads…", icon = "symbol:folder", run = open_pads } },
    },
    {
      "Convert Units",
      icon = CONVERT_ICON,
      subtitle = "Length, area, volume, mass, temperature, speed, data, energy and more",
      keywords = { "calculator", "unit conversion" },
      run = open_converter,
      drill = open_converter,
      drill_title = "Convert Units",
    },
  },
  sources = {
    { name = "calc", title = "Calculator", icon = ICON, min_query = 1, query = query, frecency = false, weight = 1.5 },
  },
}
