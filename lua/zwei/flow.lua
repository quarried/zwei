local N <const> = _zwei_native
local values <const> = require "zwei.flow.values"
local expression <const> = require "zwei.flow.expression"
local schedule <const> = require "zwei.flow.schedule"
local task <const> = zwei._task
local array <const> = { __array = true }

local M = { kinds = {}, order = {}, flows = {}, tracing = false, busy = 0, results = {} }
local run_errors = {}

M.groups = {
  { "Triggers", "bolt" },
  { "Input", "tray.and.arrow.down" },
  { "Logic", "arrow.triangle.branch" },
  { "Lists", "list.bullet" },
  { "Text", "textformat" },
  { "Data", "curlybraces" },
  { "Files", "folder" },
  { "Apps", "square.grid.2x2" },
  { "System", "gearshape" },
  { "Web", "globe" },
  { "Output", "bell" },
}

local Flow = {}
local Node = {}
local Port = {}

local function port(node, name)
  local ports = rawget(node, "_ports")
  if not ports then
    ports = {}
    rawset(node, "_ports", ports)
  end
  local p = ports[name]
  if not p then
    p = setmetatable({ node = node, port = name }, Port)
    ports[name] = p
  end
  return p
end

Node.__index = function(n, k) return port(n, k) end

Flow.__index = function(f, k)
  if Flow[k] then return Flow[k] end
  return function(self, cfg)
    local node = setmetatable({ kind = k, cfg = cfg or {}, flow = self, index = #self.nodes + 1 }, Node)
    rawset(node, "edges", {})
    self.nodes[#self.nodes + 1] = node
    return node
  end
end

function M.new(meta) return setmetatable({ meta = meta or {}, nodes = {}, stops = {}, runs = {} }, Flow) end

local function split(x)
  if getmetatable(x) == Port then return rawget(x, "node"), rawget(x, "port") end
  return x, "out"
end

function Flow:wire(...)
  local list = { ... }
  for i = 1, #list - 1 do
    local from, p = split(list[i])
    local to = split(list[i + 1])
    local edges = rawget(from, "edges")
    edges[#edges + 1] = { port = p, to = to }
  end
  return self
end

local failure <const> = {}
local function message(err)
  if type(err) == "table" then
    err = rawget(err, "msg") or rawget(err, "message") or rawget(err, "reason") or "Workflow step failed"
  end
  local ok, s = pcall(tostring, err)
  if ok then
    s = s:match("^[^\n]*"):gsub("^[^:\n]*:%d+: ", "")
    if s:find("%S") then return s end
  end
  return "Workflow step failed"
end

local privacy <const> = setmetatable({}, { __mode = "k" })

local function preview(v, depth)
  if type(v) == "string" and #v > 800 then return ("%d bytes"):format(#v) end
  if type(v) ~= "table" then return v end
  if depth == 0 then return "…" end
  local out, n = {}, 0
  for key, value in pairs(v) do
    if n == 10 then
      out["…"] = "…"
      break
    end
    out[preview(key, 0)] = preview(value, depth - 1)
    n = n + 1
  end
  return out
end

local tracing
local function trace(f, node, state, v, run, port)
  local job = run and run.job
  local events = job and job.events
  if events and rawget(f, "path") ~= job.path then events = nil end
  if events and #events >= 4096 then
    job.truncated, events = true, nil
  end
  local live = M.tracing
  if live and tracing and tracing.path then
    if tracing.flow ~= f then
      tracing.flow = f
      tracing.matches = tracing.path == rawget(f, "path") and tracing.source == rawget(f, "source")
    end
    live = tracing.matches
  end
  if not live and not events then return end
  if run and run.private then v = nil end
  local shown = preview(v, 2)
  if type(v) == "table" then
    shown = zwei.inspect(shown, 2)
  elseif v ~= nil then
    shown = tostring(shown)
  end
  local e = {
    flow = rawget(f, "path"),
    node = rawget(node, "index"),
    state = state,
    kind = rawget(node, "kind"),
    count = #f.nodes,
    run = run and run.id,
    port = port,
    value = shown and zwei.str.truncate(shown, 200) or nil,
  }
  if live then N.host("flow.trace", e) end
  if events then events[#events + 1] = e end
end

local function targets(node, p)
  local out = {}
  for _, e in ipairs(rawget(node, "edges")) do
    if e.port == p then out[#out + 1] = e.to end
  end
  return out
end

local walk

local function branches(f, nodes, input, vars)
  local jobs = {}
  for i, node in ipairs(nodes) do
    jobs[i] = task.child(function() return pcall(walk, f, node, input, vars) end)
  end
  return jobs
end

local function fan(f, nodes, v, vars)
  if #nodes == 0 then return v end
  if #nodes == 1 then return walk(f, nodes[1], v, vars) end
  local ts = branches(f, nodes, v, vars)
  local last, err
  for _, t in ipairs(ts) do
    local ok, r = t:join()
    if not ok then
      err = err or r
    elseif r ~= nil then
      last = r
    end
  end
  if err then error(err, 0) end
  return last
end

local Ctx = {}
Ctx.__index = Ctx

function Ctx:follow(p, v) return fan(self.flow, targets(self.node, p), v, self.vars) end
function Ctx:has(p) return #targets(self.node, p) > 0 end
function Ctx:eval(src, input) return expression.eval(src, values.fallback(input, self.input), self) end
function Ctx:test(t) return expression.tester(t, self) end

local function context(f, node, input, vars)
  local cfg = rawget(node, "cfg")
  local ctx = setmetatable({ vars = vars, flow = f, node = node, input = input, cfg = cfg }, Ctx)
  ctx.text = function(v, x) return expression.expand(v, values.fallback(x, input), ctx, cfg) end
  ctx.value = function(v, x) return expression.value(v, values.fallback(x, input), ctx, cfg) end
  ctx.fill = function(s)
    local out = {}
    for whole, k in tostring(s or ""):gmatch("({([%w_.*-]+)[|%w_]*})") do
      if select(2, expression.lookup(k, input, ctx, cfg)) then
        out[whole] = expression.expand(whole, input, ctx, cfg)
      end
    end
    return out
  end
  return ctx
end

local interactive <const> = { selection = true, choosefile = true, paste = true }

local function step(f, node, input, vars)
  local kind = rawget(node, "kind")
  local k = M.kinds[kind]
  if not k then error({ msg = "unknown block " .. tostring(kind) }, 0) end
  if not k.run then return nil end
  local cfg = rawget(node, "cfg")
  local run = privacy[vars]
  if run.turn ~= task.resumes then
    run.turn, run.steps = task.resumes, 0
  end
  run.steps = run.steps + 1
  if run.steps > math.max(10000, #f.nodes * 2) then
    error({ msg = "Workflow ran too many blocks without waiting. Check its wires or add a Wait block." }, 0)
  end
  local action = kind == "action" and zwei.kit._action(cfg[1])
  if kind == "secret" or (kind == "ask" and cfg.secret) or (action and action.secret) then run.private = true end
  local ctx = context(f, node, input, vars)
  trace(f, node, "run", input, run)
  local fn = k.run
  if zwei.headless and interactive[kind] then fn = function() error("Open Zwei to use " .. k.title, 0) end end
  local ok, out, p = xpcall(fn, function(e)
    if getmetatable(e) == failure then return e end
    local msg = message(e)
    return setmetatable({ msg = msg, trace = debug.traceback(msg, 2), node = rawget(node, "index") }, failure)
  end, input, cfg, ctx)
  if not ok then
    trace(f, node, "error", out.msg, run, "err")
    if #targets(node, "err") > 0 then
      vars.error = out.msg
      return out.msg, "err"
    end
    error(out, 0)
  end
  trace(f, node, "done", out, run, p or (p == nil and out ~= nil and "out" or nil))
  return out, p
end

walk = function(f, node, input, vars)
  while true do
    local out, p = step(f, node, input, vars)
    if p == false then return out end
    if out == nil and p == nil then return nil end
    local next = targets(node, p or "out")
    if #next == 0 then return out end
    if #next > 1 then return fan(f, next, out, vars) end
    node, input = next[1], out
  end
end

local function report(f, err)
  local msg = getmetatable(err) == failure and ((err.trace or err.msg) .. (err.node and ("\nblock " .. err.node) or ""))
    or message(err)
  N.report("flow " .. (f.meta.name or "?"), tostring(msg))
end

local function launch(f, job, fn)
  if job then job.pending = job.pending + 1 end
  M.busy = M.busy + 1
  local runs = f.runs
  local t <const> = task.go(fn)
  if job then job.tasks[t] = true end
  local function done()
    M.busy = M.busy - 1
    runs[t] = nil
    if job then
      job.pending = job.pending - 1
      job.tasks[t] = nil
      if t.cancelled then
        job.error = "Workflow cancelled"
      elseif t.err and not job.error then
        job.error = "Workflow could not finish"
      end
    end
  end
  if t:done() then
    done()
  else
    runs[t], t.on_done = true, done
  end
end

function Flow:_emit(node, v, p, job)
  launch(self, job, function()
    local vars, run = {}, { job = job }
    privacy[vars] = run
    if M.tracing or (job and job.events) then run.id = job and job.id or zwei.str.uuid() end
    trace(self, node, "done", v, run, p or "out")
    local ok, r = pcall(fan, self, targets(node, p or "out"), v, vars)
    if run.private then r = not ok and "A private workflow step failed" or nil end
    local path = rawget(self, "path") or ""
    if ok then
      if job then
        job.result = r
      else
        M.results[path] = r
      end
    else
      local msg = message(r)
      if job then
        job.error = msg
      else
        run_errors[path] = msg
      end
      report(self, r)
      zwei.toast((self.meta.name or "Workflow") .. ": " .. msg, { kind = "error" })
    end
  end)
end

function Flow:_start(strict, defer_emits)
  local activation = { pending = defer_emits and {} or nil }
  self.activation = activation
  for _, node in ipairs(self.nodes) do
    local k = M.kinds[rawget(node, "kind")]
    if k and k.start then
      local live = true
      local function fire(v, p)
        if not live or rawget(self, "activation") ~= activation then return end
        self:_emit(node, v, p)
      end
      local ok, stop = pcall(k.start, rawget(node, "cfg"), function(v, p)
        if not live or rawget(self, "activation") ~= activation then return end
        local pending = activation.pending
        if pending then
          pending[#pending + 1] = { fire, v, p }
        else
          fire(v, p)
        end
      end, self, node)
      if ok and stop then self.stops[#self.stops + 1] = stop end
      if not ok then
        live = false
        if strict then return nil, message(stop) or tostring(stop) end
        N.report("flow " .. (self.meta.name or "?"), message(stop) or tostring(stop))
      end
    end
  end
  return self
end

function Flow:_release_emits(replay)
  local activation = rawget(self, "activation")
  local pending = activation and activation.pending
  if not pending then return end
  activation.pending = nil
  if replay then
    for _, event in ipairs(pending) do
      event[1](event[2], event[3])
    end
  end
end

function Flow:_unregister()
  self:_release_emits(false)
  self.activation = nil
  for _, s in ipairs(self.stops) do
    pcall(s)
  end
  self.stops = {}
end

function Flow:_stop()
  self:_unregister()
  for t in pairs(self.runs) do
    t:cancel()
  end
  for _, node in ipairs(self.nodes) do
    local k = M.kinds[rawget(node, "kind")]
    if k and k.cleanup then pcall(k.cleanup, node) end
  end
end

local function entries(f)
  local starts, all = {}, {}
  for _, node in ipairs(f.nodes) do
    local k = M.kinds[rawget(node, "kind")]
    if k and k.trigger then
      all[#all + 1] = node
      if rawget(node, "kind") == "start" then starts[#starts + 1] = node end
    end
  end
  return #starts > 0 and starts or all
end

function Flow:_run(v, job)
  local starts = entries(self)
  if #starts == 0 then error("Add a trigger before running this workflow", 0) end
  for _, node in ipairs(starts) do
    self:_emit(node, v, nil, job)
  end
end

local depths <const> = setmetatable({}, { __mode = "k" })

function Flow:_call(v, vars, entry)
  vars = vars or {}
  if (depths[vars] or 0) > 16 then error({ msg = "workflows call each other too deeply" }, 0) end
  privacy[vars] = privacy[vars] or {}
  local last
  for _, node in ipairs(entry and { entry } or entries(self)) do
    local x = fan(self, targets(node, "out"), v, vars)
    if x ~= nil then last = x end
  end
  return last
end

function M.kind(name, spec)
  spec.kind = name
  spec.group = spec.group or "Logic"
  if not M.kinds[name] then M.order[#M.order + 1] = name end
  M.kinds[name] = spec
  M.catalog = nil
end

local function nested(ctx)
  local vars = {}
  privacy[vars] = privacy[ctx.vars]
  depths[vars] = (depths[ctx.vars] or 0) + 1
  return vars
end

function Ctx:_command(node, input)
  local f = rawget(node, "flow")
  if zwei.fs.read(f.path) ~= f.source then error("Workflow changed on disk. Reload Zwei.", 0) end
  f:_call(input, nested(self), node)
end

function Ctx:_branches(input) return branches(self.flow, targets(self.node, "out"), input, self.vars) end

function Ctx:_iterator()
  local nodes = targets(self.node, "out")
  return function(index, input)
    local vars = setmetatable({ index = index }, { __index = self.vars, __newindex = self.vars })
    privacy[vars], depths[vars] = privacy[self.vars], depths[self.vars]
    return task.child(function() return pcall(fan, self.flow, nodes, input, vars) end)
  end
end

function Ctx:_conceal() privacy[self.vars].private = true end

function Ctx:_clip_options()
  if privacy[self.vars].private then
    return { transient = true, concealed = true, clear = zwei.option.get("passwords.clear_after", 30) }
  end
end

function Ctx:_resume(port, input)
  launch(self.flow, nil, function()
    local ok, err = pcall(self.follow, self, port, input)
    if not ok then report(self.flow, privacy[self.vars].private and "A private workflow step failed" or err) end
  end)
end

require("zwei.flow.blocks.triggers")(M.kind)
require("zwei.flow.blocks.input")(M.kind)
require("zwei.flow.blocks.logic")(M.kind, message)
require("zwei.flow.blocks.lists")(M.kind)
require("zwei.flow.blocks.text")(M.kind)
require("zwei.flow.blocks.data")(M.kind)
require("zwei.flow.blocks.files")(M.kind)
require("zwei.flow.blocks.apps")(M.kind)
require("zwei.flow.blocks.system")(M.kind)
require("zwei.flow.blocks.web")(M.kind)
require("zwei.flow.blocks.output")(M.kind)

local function workflow_chunk(path, source)
  local text = source:gsub("^\239\187\191", ""):gsub("^#![^\n]*", "")
  return load(text, "@" .. path, "t")
end

local function load_flow(path, source)
  if source == nil then
    local err
    source, err = zwei.fs.read(path)
    if not source then return nil, err end
  end
  local chunk, err = workflow_chunk(path, source)
  if not chunk then return nil, err end
  local ok, f = xpcall(chunk, debug.traceback)
  if not ok then return nil, f end
  if getmetatable(f) ~= Flow then return nil, "a workflow file must return its flow" end
  if type(f.meta) ~= "table" then return nil, "workflow metadata must be a table" end
  f.path, f.source = path, source
  return f
end

function M.dir() return N.paths.config .. "/flows" end

function M.boot(entries)
  for _, e in ipairs(entries or zwei.fs.list(M.dir())) do
    if e.name:match("%.lua$") then M.load(e.path) end
  end
end

local function ports_of(k, cfg)
  local out = { err = true }
  for _, p in ipairs(k.ports or { "out" }) do
    out[p] = true
  end
  local dyn = k.dynamic and cfg[k.dynamic]
  if type(dyn) == "table" then
    for _, c in ipairs(dyn) do
      out[tostring(type(c) == "table" and c[1] or c)] = true
    end
  end
  if k.dynamic == "action" then out.out = true end
  return out
end

function M.check(f)
  local out = setmetatable({}, array)
  local form
  local function bad(node, msg)
    out[#out + 1] = string.format("block %d (%s): %s", rawget(node, "index"), rawget(node, "kind"), msg)
  end
  for _, node in ipairs(f.nodes) do
    local k, cfg = M.kinds[rawget(node, "kind")], rawget(node, "cfg")
    if not k then
      bad(node, "unknown block")
    elseif type(cfg) ~= "table" then
      bad(node, "settings must be a table")
    else
      local function check(fn, v)
        local ok, err = pcall(fn, v)
        if not ok then bad(node, message(err)) end
      end
      if
        (k.kind == "event" or k.kind == "watch" or k.kind == "link")
        and (type(cfg[1]) ~= "string" or not cfg[1]:find("%S"))
      then
        bad(node, "missing " .. k.fields[1][1])
      end
      if k.kind == "schedule" then
        check(schedule.interval, cfg)
      elseif k.kind == "at" then
        check(schedule.next_at, cfg)
      elseif k.kind == "hotkey" then
        if cfg[1] ~= nil and type(cfg[1]) ~= "string" then bad(node, "Record a keyboard shortcut") end
        if cfg.app ~= nil and type(cfg.app) ~= "string" then
          bad(node, "Choose an app")
        elseif cfg.except and not (cfg.app or ""):find("%S") then
          bad(node, "Choose an app to exclude")
        end
      elseif k.kind == "designer_form" then
        if form then bad(node, "Use one Designed Form per workflow") end
        form = true
        local tree, err = zwei.designer._check(cfg.design, rawget(f, "source"))
        if not tree then bad(node, err) end
      end
      local pos = 0
      for _, fd in ipairs(k.fields or {}) do
        local v
        if fd.key then
          v = cfg[fd.key]
        else
          pos = pos + 1
          v = cfg[pos]
        end
        local templ = not k.trigger
          and fd.type ~= "expr"
          and not fd.choices
          and type(v) == "string"
          and v:find("{", 1, true)
        if v ~= nil and type(v) ~= "function" and not templ then
          if fd.choices and not zwei.tbl.index(fd.choices, tostring(v)) then
            bad(node, fd[1] .. " must be one of " .. table.concat(fd.choices, ", "))
          elseif fd.type == "number" and tonumber(v) == nil then
            bad(node, fd[1] .. " must be a number")
          elseif type(fd[2]) == "boolean" and type(v) ~= "boolean" then
            bad(node, fd[1] .. " must be true or false")
          elseif (fd.type == "list" or fd.type == "cases" or fd.type == "map") and type(v) ~= "table" then
            bad(node, fd[1] .. " must be a table")
          elseif fd.type == "cases" then
            for _, c in ipairs(v) do
              if type(c) ~= "table" or type(c[1]) ~= "string" or c[1] == "" or c[2] == nil then
                bad(node, "each case needs { name, test }")
              elseif type(c[2]) == "string" and c[2] ~= "" then
                check(expression.compile, c[2])
              end
            end
          elseif fd.type == "expr" and type(v) == "string" and v ~= "" then
            check(expression.compile, v)
          end
        end
      end
      if k.kind == "lua" and type(cfg[1]) ~= "function" then bad(node, "needs a Lua function") end
      if k.dynamic == "action" and type(cfg[1]) ~= "function" then
        bad(node, "needs an app action such as zwei.kit.music.play")
      end
      local ports = ports_of(k, cfg)
      for _, e in ipairs(rawget(node, "edges")) do
        if not ports[e.port] then bad(node, "has no output named " .. e.port) end
        local to = M.kinds[rawget(e.to, "kind")]
        if to and (to.trigger or to.passive) then
          bad(node, "is wired into a " .. (to.trigger and "trigger" or to.title))
        end
      end
    end
  end
  return out
end

local function checked_flow(path, source)
  local f, err = load_flow(path, source)
  if not f then return nil, message(err) end
  local ok, problems = pcall(M.check, f)
  if not ok then return nil, message(problems) end
  if #problems > 0 then return nil, problems[1] end
  return f
end

function M.load(path)
  local old = M.flows[path]
  if old then old:_stop() end
  M.flows[path] = nil
  local f, err = checked_flow(path)
  if f and not f.meta.disabled then
    local started, problem = f:_start(true, true)
    if not started then
      f:_stop()
      f, err = nil, problem
    end
  end
  if not f then
    N.report("workflow " .. zwei.path.base(path), err)
    return nil, err
  end
  M.flows[path] = f
  f:_release_emits(true)
  return f
end

function M._save(path, source, draft, publish)
  local f, err = checked_flow(path, source)
  if not f and not draft then return nil, err end

  local old = M.flows[path]
  if old then old:_unregister() end
  local function restore()
    if old and not old.meta.disabled then
      old:_start(false, true)
      old:_release_emits(false)
    end
  end
  if f and not f.meta.disabled then
    local started, problem = f:_start(true, true)
    if not started then
      f:_stop()
      restore()
      return nil, problem
    end
  end

  local ok, revision, failure = pcall(publish)
  if not ok then
    revision, failure = nil, message(revision)
  end
  if not revision then
    if f then f:_stop() end
    restore()
    return nil, failure
  end
  if old then old:_stop() end
  M.flows[path] = f
  if f then f:_release_emits(true) end
  return revision, err
end

local function fresh(path, source)
  source = source or assert(zwei.fs.read(path))
  local f = M.flows[path]
  if f and f.source == source then
    local issues = M.check(f)
    if #issues > 0 then error(issues[1], 0) end
  else
    local err
    f, err = checked_flow(path, source)
    if not f then error(err, 0) end
  end
  return f
end

function M._run_saved(path, source, input, job)
  local f = fresh(path, source)
  if not job then
    M.results[path], run_errors[path] = nil, nil
  end
  f:_run(input, job)
end

local function flowpath(name)
  local p = zwei.path.expand(name)
  if not p:find("/") then p = M.dir() .. "/" .. p end
  if not p:find("%.lua$") then p = p .. ".lua" end
  return p
end

function Ctx:_workflow(cfg)
  local flow = fresh(flowpath(self.text(cfg[1])))
  local vars = nested(self)
  for key, arg in pairs(cfg.args or {}) do
    vars[key] = self.value(arg)
  end
  return flow:_call(self.input, vars)
end

require("zwei.flow.catalog")(M)

zwei._rpc["flow.check"] = function(a)
  if a and a.source ~= nil then
    if type(a.source) ~= "string" then return { "Workflow source must be text" } end
    local _, err = workflow_chunk(type(a.path) == "string" and a.path or "Workflow", a.source)
    return setmetatable({ err }, array)
  end
  if not a or type(a.path) ~= "string" or a.path == "" then return { "Choose a workflow file" } end
  return zwei._rpc["flow.validate"](a)
end

zwei._rpc["flow.validate"] = function(a)
  local f, err = load_flow(a.path, a.source)
  if not f then return { message(err) } end
  return M.check(f)
end

zwei._rpc["flow.busy"] = function() return M.busy end
zwei._rpc["flow.run_error"] = function(a) return run_errors[(a or {}).path or ""] end
zwei._rpc["flow.result"] = function(a) return values.plain(M.results[(a or {}).path or ""]) end

zwei._rpc["flow.reload"] = function(a)
  if not zwei.fs.exists(a.path) then
    local old = M.flows[a.path]
    if old then old:_stop() end
    M.flows[a.path] = nil
    return {}
  end
  local _, err = M.load(a.path)
  return { error = err and tostring(err):match("^[^\n]*") or nil }
end
function M.run(path, input)
  if type(path) ~= "string" or path == "" then error("Choose a workflow file", 0) end
  M._run_saved(path, nil, input)
end
zwei._rpc["flow.run"] = function(a) M.run(a and a.path, a and a.input) end
local jobs <const> = {}

local function status(job, release)
  local running = job.pending > 0
  if running then
    return { id = job.id, running = true, events = release and job.events or nil, truncated = job.truncated }
  end
  jobs[job.id] = nil
  if job.timer then N.timer_cancel(job.timer) end
  local events, result = job.events, job.result
  job.events, job.result = nil, nil
  return {
    id = job.id,
    running = running,
    result = values.plain(result),
    error = job.error,
    events = events,
    truncated = job.truncated,
  }
end

zwei._rpc["flow.execute"] = function(a)
  local id = zwei.str.uuid()
  local job = { id = id, path = a.path, pending = 0, tasks = {}, events = a.trace and {} or nil }
  if type(a.source) ~= "string" then error("Supply the workflow source", 0) end
  M._run_saved(a.path, a.source, a.input, job)
  if job.pending > 0 then
    jobs[id] = job
    job.timer = N.timer(180, false, function()
      jobs[id], job.events = nil, nil
    end)
  end
  return status(job)
end

zwei._rpc["flow.poll"] = function(a)
  local job = assert(jobs[a.id], "Workflow run expired or Zwei reloaded")
  if a.cancel then
    for t in pairs(job.tasks) do
      t:cancel()
    end
  end
  return status(job, a.release)
end

zwei._rpc["flow.trace"] = function(a)
  M.tracing = a.on and true or false
  tracing = M.tracing and { path = a.path, source = a.source } or nil
end
function M.list()
  local out = setmetatable({}, array)
  for _, e in ipairs(zwei.fs.list(M.dir())) do
    if e.name:match("%.lua$") then
      local f = M.flows[e.path]
      out[#out + 1] = {
        path = e.path,
        name = f and f.meta.name or zwei.path.stem(e.name),
        icon = f and f.meta.icon or "point.3.connected.trianglepath.dotted",
        disabled = f and f.meta.disabled or false,
        broken = f == nil,
      }
    end
  end
  return out
end
zwei._rpc["flow.list"] = M.list

function M.stop_all()
  for path, f in pairs(M.flows) do
    f:_stop()
    M.flows[path] = nil
  end
end

return M
