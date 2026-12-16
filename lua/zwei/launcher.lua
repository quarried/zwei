local N <const> = _zwei_native
local task <const> = zwei._task

local presentation = 0

zwei._rpc["permissions.changed"] = function() zwei.has.reset("perm") end

zwei.on("zwei.show", function()
  zwei.has.reset("perm")
  zwei.has.reset("cli")
end)
zwei.on("zwei.hide", function() presentation = presentation + 1 end)

function zwei.visible() return not zwei.headless and N.host("ui.visible", {}) == true end
function zwei.show(query) N.host("ui.show", { query = query, keep = N.view_depth() > 0 }) end
function zwei.hide(opts)
  local was = zwei.visible()
  N.host("ui.hide", { instant = type(opts) == "table" and opts.instant == true })
  if not was or zwei.headless or not task.current() then return end
  local me = zwei.app.self()
  for _ = 1, 15 do
    local f = N.host("app.front", {})
    if not f or f.path ~= me then return end
    task.wait(0.02)
  end
end
function zwei.toggle() N.host("ui.toggle", {}) end

local function refresh(name)
  N.refresh(name)
  local pkg = package.loaded["zwei.pkg"]
  if not zwei.headless and pkg and pkg._targets[name] then
    N.host("commands.changed", {})
    zwei.emit("launcher.targets_changed", name)
  end
end

function zwei.refresh(name)
  local p = name and require("zwei.pkg").get(name)
  if not p or p.name ~= name then return refresh(name) end
  for _, ns in ipairs(p.command_sources) do
    N.refresh(ns .. ":commands")
  end
  for _, s in ipairs(p.spec.sources or {}) do
    refresh(s.name)
  end
  if package.loaded["zwei.bar"] then zwei.bar._refresh(name) end
end

function zwei.query(text)
  if text then N.host("ui.query", { text = text }) end
  return N.query_text()
end

function zwei.command(spec) return require("zwei.pkg").command(spec) end

local empties, blanks = {}, {}

function zwei.source(spec)
  N.source(spec)
  if spec.name then empties[spec.name] = spec.empty end
  return spec
end

function zwei.package(spec) return require("zwei.pkg").add(spec) end

local function blank(e)
  if type(e) ~= "table" then return nil end
  local a = type(e.action) == "table" and e.action or nil
  return { icon = e.icon, title = e.title, subtitle = e.subtitle, action = a and (a[1] or a.title) or nil }, a and a.run
end

local function push_list(v)
  local e, run = blank(v.empty or empties[v.source or (v.sources or {})[1] or ""])
  local close <const> = task.tasked(v.close)
  local id
  id = N.view_push {
    title = v.title,
    placeholder = v.placeholder,
    text = v.text,
    limit = v.limit,
    debounce = v.debounce,
    source = v.source,
    sources = v.sources,
    items = v.items,
    query = v.query,
    run = v.run,
    actions = v.actions,
    preview = v.preview,
    icon = v.icon,
    action = v.action,
    pick = v.pick,
    drill = v.drill,
    drill_title = v.drill_title,
    close = run and function()
      blanks[id] = nil
      if close then close() end
    end or close,
    data = { icon = v.icon, empty = e, appearance = v._appearance },
  }
  blanks[id] = run
  if v.spans then zwei.spans.view(id, v.spans) end
  return id
end

function zwei.push(v, args)
  if v.draw or v.ui then return (require("zwei.view").push(v, args)) end
  push_list(v)
  return v
end

zwei._rpc["view.empty"] = function()
  local run = blanks[N.view_id()]
  if run then task.act(run) end
end

function zwei.pop(n)
  for _ = 1, n or 1 do
    if not N.view_pop() then break end
  end
end

local function prompt(push, done)
  if zwei.headless then error("Open Zwei to answer this prompt", 0) end
  local opened = not zwei.visible() and presentation
  local id
  local function dismiss()
    if N.view_remove(id) and opened == presentation and N.view_depth() == 0 then N.host("ui.hide", {}) end
  end
  local function settle(remove, value)
    local complete = done
    if not complete then return end
    done = nil
    if remove then dismiss() end
    complete(value)
  end
  id = push(function(value) settle(true, value) end, function() settle(false, nil) end)
  if opened and done then zwei.show() end
  return function()
    if not done then return end
    done = nil
    dismiss()
  end
end

local function list_prompt(spec, done, value)
  return prompt(function(finish, close)
    spec.pick = value and function(item) finish(value(item)) end or finish
    spec.close = close
    return push_list(spec)
  end, done)
end

local function sheet(opts, build, result, done)
  local ui = require "zwei.ui"
  return prompt(function(finish, close)
    local _, id = require("zwei.view").push {
      title = opts.title,
      icon = opts.icon,
      size = { opts.w or 520, opts.h },
      ui = function()
        local rows = { gap = 10, pad = 20, align = "fill" }
        if opts.prompt then rows[#rows + 1] = ui.text { opts.prompt, style = "headline" } end
        local function submit()
          local value, problem = result()
          if problem then
            zwei.toast(problem, { kind = "warn" })
          else
            finish(value)
          end
        end
        rows[#rows + 1] = build(ui, submit)
        rows[#rows + 1] = ui.row {
          gap = 8,
          ui.spacer { grow = true },
          ui.button { opts.cancel or "Cancel", on = function() finish(nil) end },
          ui.button { opts.ok or "Done", style = "primary", on = submit },
        }
        return ui.col(rows)
      end,
      close = close,
    }
    return id
  end, done)
end

function zwei.form(fields, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  opts = opts or {}
  local specs, values = {}, {}
  for i, f in ipairs(fields) do
    if type(f) ~= "table" then f = { tostring(f) } end
    local key = f.key or f[1]
    specs[i] = f
    local v = f[2]
    if v == nil then v = f.default end
    if v == nil then
      if f.type == "bool" then
        v = false
      else
        v = (f.choices and f.choices[1]) or ""
      end
    end
    values[key] = f.type ~= "bool" and not f.choices and tostring(v) or v
  end
  return task.call(function(done)
    return sheet({
      title = opts.title or "Form",
      icon = opts.icon,
      prompt = opts.prompt,
      ok = opts.ok,
      h = opts.h or math.min(560, 110 + #specs * 44 + (opts.prompt and 30 or 0)),
    }, function(ui, submit)
      local col = { gap = 10, align = "fill" }
      for _, f in ipairs(specs) do
        local bind = { values, f.key or f[1] }
        if f.type == "bool" then
          col[#col + 1] = ui.toggle { f[1], bind = bind }
        elseif f.type == "hotkey" then
          col[#col + 1] = ui.hotkey { f[1], bind = bind }
        elseif f.choices then
          col[#col + 1] = ui.picker { f[1], bind = bind, choices = f.choices }
        else
          col[#col + 1] = ui.row {
            gap = 12,
            align = "center",
            ui.text { f[1], w = 130 },
            ui.field {
              bind = bind,
              label = f[1],
              focus = f == specs[1],
              placeholder = f.hint or "",
              submit_on_return = true,
              on = submit,
            },
          }
        end
      end
      return ui.scroll(col)
    end, function()
      local out = {}
      for _, f in ipairs(specs) do
        local k = f.key or f[1]
        if f.type == "number" then
          local n = tonumber(values[k])
          if not n or math.abs(n) == math.huge then return nil, "Enter a number for " .. f[1] end
          out[k] = n
        else
          out[k] = values[k]
        end
      end
      return out
    end, done)
  end, cb)
end

local function many(items, opts, cb)
  local on = {}
  return task.call(function(done)
    return sheet({
      title = opts.title or "Choose",
      icon = opts.icon,
      prompt = opts.prompt,
      ok = opts.ok,
      h = opts.h or math.min(560, 120 + #items * 32),
    }, function(ui)
      local col = { gap = 6 }
      for i, it in ipairs(items) do
        col[#col + 1] = ui.toggle { type(it) == "table" and it.title or tostring(it), bind = { on, i } }
      end
      return ui.scroll(col)
    end, function()
      local out = {}
      for i, it in ipairs(items) do
        if on[i] then out[#out + 1] = it end
      end
      return out
    end, done)
  end, cb)
end

function zwei.pick(items, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  opts = opts or {}
  if opts.multi then return many(items, opts, cb) end
  return task.call(
    function(done)
      return list_prompt({
        title = opts.title,
        placeholder = opts.placeholder,
        icon = opts.icon,
        items = items,
        preview = opts.preview,
      }, done)
    end,
    cb
  )
end

local function secret_prompt(label, opts, done)
  if zwei.headless then error("Open Zwei to enter a secret", 0) end
  local request
  local function cancel()
    if request then
      local id = request
      request = nil
      N.host("ui.secret.cancel", { id = id })
    end
  end
  local dismiss = prompt(function(finish, close)
    local title = opts.title or label
    local view = push_list {
      title = title,
      icon = opts.icon,
      items = {},
      close = function()
        cancel()
        close()
      end,
    }
    request = N.host_async(
      "ui.secret",
      { title = title, placeholder = opts.placeholder or label, default = opts.default, ok = opts.ok },
      function(value)
        if request then
          request = nil
          finish(value)
        end
      end
    )
    return view
  end, done)
  return function()
    cancel()
    dismiss()
  end
end

function zwei.ask(prompt, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  opts = opts or {}
  return task.call(function(done)
    if opts.secret then return secret_prompt(prompt, opts, done) end
    return list_prompt({
      title = opts.title or prompt,
      placeholder = opts.placeholder or prompt,
      text = opts.default,
      icon = opts.icon,
      query = function(text)
        return {
          {
            title = text ~= "" and text or prompt,
            icon = opts.icon or "symbol:return",
            action = opts.ok or "Confirm",
            value = text,
          },
        }
      end,
    }, done, function(item) return opts.verbatim and N.query_text() or item.value end)
  end, cb)
end

function zwei.confirm(text, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  opts = opts or {}
  local items = {
    {
      title = opts.ok or "Confirm",
      icon = opts.danger and "symbol:exclamationmark.triangle" or "symbol:checkmark",
      value = true,
    },
    { title = "Cancel", icon = "symbol:xmark", value = false },
  }
  if opts.default == "cancel" or (opts.default == nil and opts.danger) then
    items[1], items[2] = items[2], items[1]
  end
  return task.call(function(done)
    local handle = zwei.pick(
      items,
      { title = text, placeholder = text },
      function(item) done(item ~= nil and item.value) end
    )
    return handle.cancel
  end, cb)
end

function zwei.toast(text, opts)
  opts = opts or {}
  N.host("ui.toast", { text = tostring(text), icon = opts.icon, kind = opts.kind, secs = opts.secs })
end

function zwei.fail(msg) error(tostring(msg), 0) end

function task.fail(owner, err, trace)
  local msg, bug = task.plain(err)
  if bug then N.report(owner, trace) end
  local p = owner and require("zwei.pkg").get(owner)
  zwei.toast(msg, { kind = "error", icon = p and p.spec.icon or nil })
end

function zwei.open(target, opts)
  opts = opts or {}
  if zwei.headless then
    local argv = { "open" }
    if opts.with then
      argv[#argv + 1], argv[#argv + 2] = "-a", opts.with
    end
    if opts.reveal then argv[#argv + 1] = "-R" end
    if opts.background then argv[#argv + 1] = "-g" end
    argv[#argv + 1] = N.expand(target)
    return N.proc_run_sync(argv, {}).ok
  end
  return N.host("open", { target = target, with = opts.with, reveal = opts.reveal, background = opts.background })
end

function zwei.reload() N.reload() end
function zwei.call(method, args) return N.host("core.call", { method = method, args = args or {} }) end
function zwei.host_op(op, args) return N.host(op, args or {}) end

function zwei.edit(path, line) return require("zwei.kit").edit(path, line) end
function zwei.term(cmd, o) return require("zwei.kit").term(cmd, o) end

function zwei.largetype(text) N.host("ui.largetype", { text = tostring(text) }) end

function zwei.quicklook(p) N.host("quicklook", { path = N.expand(p) }) end

function zwei.selection(cb)
  return task.call(function(done)
    N.host_async("selection", {}, function(p)
      if p and p.error then
        done(nil, p.error)
      else
        done(p)
      end
    end)
  end, cb)
end

zwei._rpc.show = function(a)
  if a.view then
    local ok = require("zwei.pkg").open(a.view)
    if not ok then error("no view named " .. a.view, 0) end
  end
  zwei.show(a.query)
end
zwei._rpc.hide = function() N.host("ui.hide", {}) end
zwei._rpc.toggle = zwei.toggle
zwei._rpc.run = function(a)
  local ok, err = require("zwei.pkg").run(a.name, a.args)
  if not ok then error(err, 0) end
  return true
end
zwei._rpc.drop = function(payload) require("zwei.drag").drop(payload) end

local picking = {}

zwei._deferred.pick = function(a, reply)
  local t = task.go(function()
    local ok, item = pcall(zwei.pick, a.items, { title = a.prompt ~= "" and a.prompt or nil, placeholder = a.prompt })
    picking[reply] = nil
    N.reply(reply, ok and item and (type(item) == "table" and item.title or item) or nil)
  end)
  if not t:done() then picking[reply] = t end
end

zwei._rpc.cancel = function(a)
  local t = picking[a.id]
  if t then
    picking[a.id] = nil
    t:cancel()
  end
end

if not zwei.headless then zwei.on("zwei.ready", function() return zwei.app end) end
