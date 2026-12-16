local HARNESSES <const> = {
  { id = "claude", title = "Claude Code", bin = "claude", setup = "claude", resume = "claude --resume %s" },
  { id = "codex", title = "Codex", bin = "codex", setup = "codex", resume = "codex resume %s" },
  { id = "pi", title = "pi", bin = "pi", setup = "pi", skill_only = true },
  { id = "omp", title = "omp", bin = "omp" },
  { id = "hermes", title = "Hermes", bin = "hermes", paste = true },
  { id = "opencode", title = "OpenCode", bin = "opencode", setup = "opencode", paste = true },
  { id = "cursor-agent", title = "Cursor Agent", bin = "cursor-agent", setup = "cursor" },
  { id = "gemini", title = "Gemini", bin = "gemini", setup = "gemini", flag = "-i" },
}

local IDS <const> = {}
for i, h in ipairs(HARNESSES) do
  IDS[i] = h.id
end

local M <const> = {}
local S <const> = { card = nil, sessions = {}, busy = false }

local function opt() return zwei.opt.agents end

local q <const> = zwei.str.shell

local function harness(id)
  return zwei.tbl.find(HARNESSES, function(h) return h.id == id end)
end
M.harness = harness

local function setup_kind(h)
  if h.skill_only then return "Skill" end
  return (h.id == "claude" or h.id == "codex") and "Skill and MCP" or "MCP"
end

---@return {id: string, title: string, icon: string, ok: boolean, reason: string?}[]
function M.targets()
  local out = {}
  for _, h in ipairs(HARNESSES) do
    local ok, why = zwei.has("cli:" .. h.bin)
    out[#out + 1] = { id = h.id, title = h.title, icon = "symbol:sparkle", ok = ok, reason = why }
  end
  return out
end

local function write_new(path, text)
  if zwei.fs.exists(path) then return end
  local tmp = path .. "." .. zwei.str.uuid()
  local ok, err = zwei.fs.write(tmp, text)
  if not ok then zwei.fail(err) end
  local moved, why, exists = zwei.fs.move(tmp, path, { exclusive = true })
  if not moved then
    zwei.fs.rm(tmp)
    if not exists then zwei.fail(why) end
  end
end

function M.prepare(dir)
  if dir == zwei.paths.config then return end
  local text = zwei.fs.read(zwei.paths.config .. "/AGENTS.md")
    or ("Read " .. zwei.paths.config .. "/AGENTS.md before writing Zwei Lua.\n")
  write_new(dir .. "/AGENTS.md", text)
  write_new(dir .. "/CLAUDE.md", "@AGENTS.md\n")
end

local zwei_cmd <const> = zwei.sys.zwei

local function registration(h, dry)
  local args = { "--json", "editor", "install", h.setup }
  if dry then args[#args + 1] = "--dry-run" end
  local out, err = zwei_cmd(args)
  if not out then return nil, err end
  local results = zwei.json.decode(out)
  local r = type(results) == "table" and results[1]
  if not r or r.target ~= h.setup or type(r.changed) ~= "boolean" or r.dry_run ~= dry then
    return nil, "Update the zwei command to check agent setup"
  end
  return not dry or not r.changed
end

---@async
function M.registered(id)
  local h = harness(id)
  if h and h.setup then return registration(h, true) end
end

---@async
function M.install(id)
  local h = harness(id)
  if not (h and h.setup) then return false end
  local ok, err = registration(h, false)
  if not ok then
    zwei.toast(err, { kind = "error" })
    return false
  end
  zwei.toast("Zwei set up for " .. h.title)
  return true
end

local function terminal()
  local name, app, why = require("zwei.kit").choose("terminal", nil, "run")
  if not name then return why or (app .. " can't run commands from Zwei") end
end

local function missing(dir)
  local info = dir and dir ~= "" and zwei.fs.stat(dir)
  if not info or not info.dir then return "Choose an existing project folder" end
end

---@async
function M.launch(id, dir, prompt)
  local h = harness(id)
  if not h then error("no harness " .. tostring(id), 0) end
  dir = zwei.path.expand(dir or zwei.paths.config)
  zwei.has.reset("cli:" .. h.bin)
  local ok, why = zwei.has("cli:" .. h.bin)
  local issue = not ok and why or missing(dir) or terminal()
  if issue then
    zwei.toast(issue, { kind = "warn" })
    return false
  end
  if prompt and prompt:find("[%z\1-\8\11\12\14-\31\127]") then
    zwei.fail("Remove control characters from the prompt")
  end
  if
    prompt
    and prompt ~= ""
    and h.paste
    and not zwei.confirm(
      "Replace the clipboard with the prompt for " .. h.title .. "?",
      { ok = "Copy and Launch", default = "cancel" }
    )
  then
    return false
  end
  if opt().mcp and h.setup and not h.skill_only then
    local ready, err = M.registered(id)
    if ready == nil then
      zwei.toast(err, { kind = "error" })
      return false
    end
    if not ready and not M.install(id) then return false end
  end
  local cmd = h.bin
  if prompt and prompt ~= "" then
    if h.paste then
      if not zwei.clip.set(prompt, { concealed = true, transient = true }) then
        zwei.fail("Could not copy the prompt")
      end
      zwei.toast("Prompt copied. Paste it into " .. h.title)
    else
      if prompt:sub(1, 1) == "-" then prompt = " " .. prompt end
      cmd = cmd .. (h.flag and (" " .. h.flag) or "") .. " " .. q(prompt)
    end
  end
  local launched, err = zwei.term(cmd, { dir = dir })
  if launched == false or (not launched and err) then
    zwei.toast(err or "Couldn’t open the terminal", { kind = "error" })
    return false
  end
  return true
end

---@return zwei.Action[]
function M.menu(dir, prep)
  local out = {}
  for _, t in ipairs(M.targets()) do
    out[#out + 1] = {
      t.title,
      icon = t.icon,
      disabled = not t.ok and t.reason or nil,
      run = function()
        if prep then prep() end
        M.launch(t.id, dir)
      end,
    }
  end
  return out
end

zwei.has.define("ax", function()
  return zwei.proc.which("ax") ~= nil,
    "Needs agent tricks (ax) on your PATH",
    { "Copy Install Command", function() zwei.clip.copy(opt().ax_install) end }
end)

---@async
function M.ax(args)
  local ax = zwei.proc.which("ax")
  if not ax then return nil, "ax is not installed" end
  local argv = { ax }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  argv[#argv + 1] = "--json"
  return zwei.proc.json(argv, { timeout = 60 })
end

local function usage(kind, range)
  local args = { "usage" }
  if kind then args[#args + 1] = kind end
  if range then
    args[#args + 1], args[#args + 2] = "--range", range
  end
  for f in (opt().ax_flags or ""):gmatch("%S+") do
    args[#args + 1] = f
  end
  return M.ax(args)
end

local function epoch(iso) return zwei.time.date(iso) or 0 end

local function money(v) return string.format("$%.2f", tonumber(v) or 0) end

local function active(s)
  local age = os.time() - epoch(s.last)
  return age >= 0 and age < 600
end

local function short(p) return p and zwei.path.short(p) or "?" end

function M.refresh()
  zwei.has.reset("ax")
  if S.busy or not opt().bar then return end
  if not zwei.has("ax") then
    S.card, S.sessions = nil, {}
    zwei.bar.update("agents")
    return
  end
  local day, ticket = os.date("%Y-%m-%d"), {}
  S.busy, S.failed = ticket, nil
  zwei.go(function()
    local r = zwei.all { function() return usage(nil, "today") end, function() return usage("sessions", "today") end }
    if S.busy ~= ticket then return end
    S.busy = false
    if type(r[1]) == "table" and type(r[2]) == "table" and day == os.date("%Y-%m-%d") then
      S.card, S.sessions, S.day = r[1], r[2].session_list or {}, day
    else
      S.card, S.sessions, S.failed = nil, {}, true
    end
    zwei.bar.update("agents")
  end)
end

function M.today()
  local c = S.card
  if not c or S.day ~= os.date("%Y-%m-%d") then return nil end
  local n = 0
  for _, s in ipairs(S.sessions) do
    if active(s) then n = n + 1 end
  end
  return {
    cost = c.total and c.total.cost or 0,
    tokens = c.total and c.total.tokens or 0,
    active = n,
    sessions = c.sessions or #S.sessions,
    burn = c.burn_per_hour,
  }
end

local function open_menu(dir) return require("zwei.builtin.develop").menu(dir) end

local function session_item(s)
  local h = harness(s.harness)
  local live = active(s)
  local proj = type(s.project) == "string" and s.project ~= "" and zwei.path.expand(s.project)
  local resume = h and h.resume and s.id and s.id ~= "" and not tostring(s.id):match("^%-")
  local label = resume and "Continue Session" or "Start New in Project"
  local folder_issue = missing(proj)
  local function issue()
    if not h then return "Unknown harness. Choose one in Agent Harnesses." end
    local ok, reason = zwei.has("cli:" .. h.bin)
    return not ok and reason or terminal()
  end
  local disabled = folder_issue or issue()
  local function continue()
    if h then zwei.has.reset("cli:" .. h.bin) end
    local why = missing(proj) or issue()
    if why then
      zwei.toast(why, { kind = "warn" })
      return false
    end
    if resume then return zwei.term(string.format(h.resume, q(s.id)), { dir = proj }) end
    return M.launch(h.id, proj)
  end
  return {
    title = proj and zwei.path.base(proj) or s.id or "Unknown project",
    icon = live and "symbol:circle.fill" or "symbol:circle",
    subtitle = zwei.str.join(
      " · ",
      s.harness or "?",
      s.model,
      money(s.cost),
      zwei.str.compact(s.tokens) .. " tokens",
      zwei.time.ago(epoch(s.last))
    ),
    mark = live and "running" or nil,
    badge = live and "Active" or nil,
    text = s.id,
    action = label,
    run = continue,
    disabled = disabled,
    actions = {
      { label, disabled = disabled, icon = "symbol:arrow.uturn.forward", run = continue },
      { "Open Project", icon = "symbol:folder", disabled = folder_issue, run = function() zwei.open(proj) end },
      {
        "Open Project in",
        icon = "symbol:arrow.up.forward.app",
        disabled = folder_issue,
        items = function() return open_menu(proj) end,
      },
      {
        "Copy Session ID",
        disabled = not s.id and "No session ID" or nil,
        icon = "symbol:doc.on.doc",
        run = function() zwei.clip.set(s.id) end,
      },
    },
  }
end

local function sessions_items()
  local r, err = usage("sessions", "today")
  if not r then zwei.fail(err or "Couldn't read sessions") end
  S.sessions = r.session_list or {}
  local list = zwei.tbl.copy(S.sessions)
  table.sort(list, function(a, b) return epoch(a.last) > epoch(b.last) end)
  local out = {}
  for _, s in ipairs(list) do
    out[#out + 1] = session_item(s)
  end
  if #out == 0 then
    out[1] = { title = "No agent sessions today", icon = "symbol:moon.zzz", disabled = "Nothing yet" }
  end
  return out
end

local RANGES <const> = { today = "Today", ["7d"] = "Last 7 Days", ["30d"] = "Last 30 Days", all = "All Time" }

local function usage_view(range)
  return {
    title = "Agent Usage · " .. RANGES[range],
    placeholder = "Search usage",
    items = function()
      local err
      local r = zwei.all {
        function()
          local v, e = usage(nil, range)
          err = e
          return v
        end,
        function() return usage("plans") end,
      }
      local c, plans = r[1], r[2]
      if not c then zwei.fail("Couldn't read usage: " .. tostring(err or "ax usage failed")) end
      if range == "today" then
        S.card, S.day = c, os.date("%Y-%m-%d")
      end
      local switch = {}
      for _, k in ipairs { "today", "7d", "30d", "all" } do
        if k ~= range then switch[#switch + 1] = { RANGES[k], run = function() zwei.push(usage_view(k)) end } end
      end
      local function row(t)
        t.section, t.actions = t.section or RANGES[range], switch
        return t
      end
      local t = c.total or {}
      local out = {
        row {
          title = money(t.cost) .. " spent",
          icon = "symbol:dollarsign.circle",
          subtitle = zwei.str.compact(t.tokens)
            .. " tokens · "
            .. (t.requests or 0)
            .. " requests · "
            .. (c.sessions or 0)
            .. " sessions",
        },
      }
      if c.burn_per_hour then
        out[#out + 1] = row { title = money(c.burn_per_hour) .. " per hour", icon = "symbol:flame" }
      end
      for _, dim in ipairs { "models", "providers", "tools", "harnesses" } do
        local rows = {}
        for name, v in pairs(type(c[dim]) == "table" and c[dim] or {}) do
          rows[#rows + 1] = {
            title = name,
            subtitle = money(v.cost) .. " · " .. zwei.str.compact(v.tokens) .. " tokens",
            cost = v.cost or 0,
          }
        end
        table.sort(rows, function(a, b) return a.cost > b.cost end)
        for _, x in ipairs(rows) do
          x.cost = nil
          out[#out + 1] =
            row { title = x.title, subtitle = x.subtitle, icon = "symbol:chart.bar", section = zwei.str.title(dim) }
        end
      end
      for _, p in ipairs(plans and plans.plans or {}) do
        local parts = {}
        for _, w in ipairs(p.windows or {}) do
          parts[#parts + 1] = string.format("%s %d%%", w.label, math.floor((w.used or 0) * 100 + 0.5))
        end
        out[#out + 1] = row {
          title = (p.name or p.provider or "?") .. " " .. (p.plan or ""),
          icon = "symbol:gauge",
          subtitle = #parts > 0 and table.concat(parts, " · ") or p.state,
          section = "Plans",
        }
      end
      return out
    end,
  }
end

local function pick(t, ...)
  for _, k in ipairs { ... } do
    if t[k] ~= nil and t[k] ~= "" then return t[k] end
  end
end

local function progress_view(run, dir)
  return {
    title = "Run " .. run,
    items = function()
      local r, err = M.ax { "progress", run, "--project", dir }
      if not r then zwei.fail(err or "Couldn't read progress") end
      local list = r.assignments or r.progress or (r[1] and r) or {}
      local out = {}
      for _, a in ipairs(list) do
        local state = pick(a, "state", "status") or "?"
        local result = pick(a, "output", "result", "answer", "summary", "error")
        local text = type(result) == "string" and result or zwei.json.encode(result or a, true)
        out[#out + 1] = {
          title = tostring(pick(a, "title", "name", "assignment", "id") or "?"),
          subtitle = state,
          icon = state == "done" and "symbol:checkmark.circle.fill" or "symbol:circle.dotted",
          text = text,
          preview = zwei.preview.text(text),
          action = result and "Copy Output" or "Copy Assignment",
          run = function() zwei.clip.copy(text) end,
        }
      end
      if #out == 0 then
        out[1] = { title = "No assignments recorded", disabled = true, preview = zwei.json.encode(r, true) }
      end
      return out
    end,
  }
end

local function runs_items()
  local projects = {}
  local p, err = usage("projects", "30d")
  if not p then zwei.fail("Couldn't read runs: " .. tostring(err)) end
  for dir, v in pairs(p and p.projects or {}) do
    projects[#projects + 1] = { dir = dir, last = epoch(v.last) }
  end
  table.sort(projects, function(a, b) return a.last > b.last end)
  local jobs = {}
  for i = 1, math.min(#projects, 12) do
    local dir = projects[i].dir
    jobs[#jobs + 1] = function()
      local runs, why = M.ax { "history", "list", "--project", dir }
      return { dir = dir, runs = runs, error = why }
    end
  end
  local out, errors = {}, {}
  local results, failures = zwei.all(jobs)
  for i = 1, #jobs do
    local r = results[i] or { dir = projects[i].dir, error = failures and failures[i] }
    if type(r.runs) ~= "table" then
      errors[#errors + 1] = short(r.dir) .. " · " .. tostring(r.error or "No history returned")
    end
    local folder_issue = missing(r.dir)
    for _, run in ipairs(type(r.runs) == "table" and r.runs or {}) do
      local id = tostring(pick(run, "id", "run", "name") or "?")
      local dir = r.dir
      local invalid = (id == "?" or id:sub(1, 1) == "-") and "Missing or invalid run ID" or nil
      local function resume()
        local why = missing(dir) or terminal() or invalid
        if why then return zwei.toast(why, { kind = "warn" }) end
        zwei.term("ax resume " .. q(id), { dir = dir })
      end
      out[#out + 1] = {
        title = tostring(pick(run, "title", "task", "goal", "prompt", "id") or id),
        subtitle = zwei.str.join(" · ", zwei.path.base(dir), pick(run, "state", "status"), id),
        icon = "symbol:point.3.connected.trianglepath.dotted",
        section = short(dir),
        action = "Progress",
        disabled = invalid,
        run = function() zwei.push(progress_view(id, dir)) end,
        actions = {
          { "Resume Run", icon = "symbol:play.fill", disabled = folder_issue or invalid, run = resume },
          { "Progress", icon = "symbol:list.bullet", run = function() zwei.push(progress_view(id, dir)) end },
          { "Open Project", icon = "symbol:folder", disabled = folder_issue, run = function() zwei.open(dir) end },
          {
            "Open Project in",
            icon = "symbol:arrow.up.forward.app",
            disabled = folder_issue,
            items = function() return open_menu(dir) end,
          },
        },
      }
    end
  end
  if #errors > 0 then
    table.insert(out, 1, {
      title = "Couldn’t read history for " .. #errors .. (#errors == 1 and " project" or " projects"),
      action = "Retry",
      icon = "symbol:arrow.clockwise",
      subtitle = errors[1],
      preview = zwei.preview.text(table.concat(errors, "\n")),
      keep_open = true,
      run = function() zwei.refresh() end,
    })
  elseif #out == 0 then
    out[1] = {
      title = "No saved runs",
      icon = "symbol:tray",
      disabled = "Start one with ax run in a project",
      subtitle = "Checked the " .. math.min(#projects, 12) .. " most recent projects",
    }
  end
  return out
end

local function folders()
  local out =
    { { title = "Config", subtitle = short(zwei.paths.config), path = zwei.paths.config, icon = "symbol:gearshape" } }
  for _, p in ipairs(require("zwei.pkg").list()) do
    if p.path then out[#out + 1] = { title = p.title, subtitle = short(p.path), path = p.path, icon = p.icon } end
  end
  local seen = {}
  for _, s in ipairs(S.sessions) do
    if s.project and not seen[s.project] then
      seen[s.project] = true
      out[#out + 1] = {
        title = zwei.path.base(s.project),
        subtitle = short(s.project),
        path = s.project,
        icon = "symbol:folder",
        section = "Recent",
      }
    end
  end
  out[#out + 1] = { title = "Other Folder…", icon = "symbol:folder.badge.plus", path = false }
  return out
end

local function choose_harness(title)
  local list = {}
  for _, t in ipairs(M.targets()) do
    local item = { title = t.title, icon = t.icon, id = t.id, disabled = not t.ok and t.reason or nil }
    if t.id == opt().harness then
      table.insert(list, 1, item)
    else
      list[#list + 1] = item
    end
  end
  local it = zwei.pick(list, { title = title, placeholder = "Harness" })
  return it and it.id
end

local function choose_folder()
  local it = zwei.pick(folders(), { title = "Folder", placeholder = "Where should it work?" })
  if not it then return nil end
  if it.path == false then
    local p = zwei.ask("Folder", { default = "~/", placeholder = "Path" })
    return p and p ~= "" and zwei.path.expand(p) or nil
  end
  return it.path
end

---@async
function M.ask()
  local task = zwei.ask("Ask an agent", { placeholder = "What should it do?", verbatim = true })
  if not task or not task:find("%S") then return end
  local id = choose_harness("Ask an Agent")
  if not id then return end
  local dir = choose_folder()
  if dir then M.launch(id, dir, task) end
end

local function ask_about(p)
  local paths = p.files and #p.files > 0 and p.files
  local context = paths and table.concat(paths, "\n") or p.text and p.text ~= "" and p.text or p.url
  if not context or context == "" then return zwei.toast("Select text, a link or files first", { kind = "warn" }) end
  local dir = paths and (missing(paths[1]) and zwei.path.dir(paths[1]) or paths[1]) or choose_folder()
  if not dir then return end
  local id = opt().harness
  if not harness(id) or not zwei.has("cli:" .. harness(id).bin) then id = choose_harness("Ask About Selection") end
  if not id then return end
  local text = (paths and "Review these paths:" or "Explain this selection:") .. "\n\n" .. context
  require("zwei.builtin.agents.compose")(M, choose_folder, id, dir, text)
end

function M.ask_in(dir) ask_about { files = { dir } } end

local function selection()
  if zwei.visible() then zwei.hide() end
  local p, why = zwei.selection()
  if zwei.visible() then return end
  if not p then return zwei.toast(why or "Select text or files first", { kind = "warn" }) end
  zwei.show()
  ask_about(p)
end

local function harness_items()
  local info = {}
  for _, h in ipairs(M.ax { "harness", "list" } or {}) do
    info[h.name] = h
  end
  local jobs, targets = {}, M.targets()
  for i, t in ipairs(targets) do
    jobs[i] = function() return t.ok and M.registered(t.id) end
  end
  local reg = zwei.all(jobs)
  local out = {}
  for i, t in ipairs(targets) do
    local h, a = harness(t.id), info[t.id] or {}
    local bits = {}
    local kind = setup_kind(h)
    if reg[i] == true then
      bits[#bits + 1] = "Zwei " .. kind .. " ✓"
    elseif reg[i] == false and t.ok then
      bits[#bits + 1] = "Zwei " .. kind .. " not set up"
    elseif t.ok and h.setup then
      bits[#bits + 1] = "Check setup"
    end
    if a.skill_installed then bits[#bits + 1] = "ax skill ✓" end
    if a.path then bits[#bits + 1] = short(a.path) end
    out[#out + 1] = {
      title = t.title,
      icon = t.icon,
      disabled = not t.ok and t.reason or nil,
      subtitle = zwei.str.join(" · ", table.unpack(bits)),
      action = "Launch",
      run = function()
        local d = choose_folder()
        if d then M.launch(t.id, d) end
      end,
      actions = {
        {
          "Set Up Zwei (" .. kind .. ")",
          icon = "symbol:wrench.and.screwdriver",
          disabled = not h.setup and "Not supported" or nil,
          run = function() M.install(t.id) end,
        },
        {
          "Launch in Config Folder",
          icon = "symbol:folder.badge.gearshape",
          run = function() M.launch(t.id, zwei.paths.config) end,
        },
      },
    }
  end
  return out
end

M.views = {
  sessions = function() return { title = "Agent Sessions", placeholder = "Search sessions", items = sessions_items } end,
  usage = function() return usage_view("today") end,
  runs = function() return { title = "Agent Runs", placeholder = "Search runs", items = runs_items } end,
  harnesses = function() return { title = "Agent Harnesses", placeholder = "Search harnesses", items = harness_items } end,
}

local pages <const> = {
  {
    "sessions",
    "Sessions",
    "bubble.left.and.text.bubble.right",
    "Continue a conversation or open a project",
    needs = "ax",
  },
  {
    "usage",
    "Usage",
    "chart.bar",
    "Compare spend, tokens and plan limits",
    needs = "ax",
    keywords = { "spend", "tokens", "cost" },
  },
  {
    "runs",
    "Runs",
    "point.3.connected.trianglepath.dotted",
    "Inspect progress and copy reported output",
    needs = "ax",
  },
  { "harnesses", "Harnesses", "sparkle", "Launch a coding agent or set up Zwei", keywords = { "mcp", "skill" } },
}

local function settings() zwei.settings.open("agents") end

local function bar_menu()
  local s = M.today()
  local out = {}
  if s then
    out[#out + 1] = { money(s.cost) .. " today", detail = zwei.str.compact(s.tokens) .. " tokens", disabled = true }
    out[#out + 1] = { s.active .. " active of " .. s.sessions .. " sessions", disabled = true }
    local live = {}
    for _, x in ipairs(S.sessions) do
      if active(x) then live[#live + 1] = x end
    end
    if #live > 0 then out[#out + 1] = "Active" end
    for _, x in ipairs(live) do
      local it = session_item(x)
      out[#out + 1] = {
        it.title,
        detail = it.disabled or it.action,
        icon = "symbol:circle.fill",
        disabled = it.disabled ~= nil,
        run = it.run,
      }
    end
  else
    out[#out + 1] = {
      not zwei.has("ax") and "Install ax to see usage"
        or S.busy and "Loading…"
        or "Usage unavailable. Refresh to retry.",
      disabled = true,
    }
  end
  out[#out + 1] = "-"
  out[#out + 1] = { "Ask an Agent…", icon = "symbol:text.bubble", run = M.ask }
  out[#out + 1] = { "Ask About Selection…", icon = "symbol:text.magnifyingglass", run = selection }
  for _, p in ipairs(pages) do
    out[#out + 1] = {
      p[2] .. "…",
      icon = "symbol:" .. p[3],
      run = function()
        zwei.push(M.views[p[1]]())
        zwei.show()
      end,
    }
  end
  out[#out + 1] = "-"
  out[#out + 1] = { "Refresh", icon = "symbol:arrow.clockwise", run = M.refresh }
  out[#out + 1] = { "Agent Settings…", icon = "symbol:gearshape", run = settings }
  return out
end

local function root()
  local rows = {
    { title = "Ask an Agent…", icon = "symbol:text.bubble", section = "Start", run = M.ask },
    { title = "Ask About Selection…", icon = "symbol:text.magnifyingglass", section = "Start", run = selection },
  }
  local ax, why, fix = zwei.has("ax")
  if not ax and fix then
    rows[#rows + 1] = {
      title = "Set Up Agent Activity",
      subtitle = why,
      section = "Activity",
      icon = "symbol:terminal",
      action = fix[1],
      run = fix[2],
    }
  end
  for _, p in ipairs(pages) do
    rows[#rows + 1] = {
      title = p[2],
      icon = "symbol:" .. p[3],
      subtitle = p[4],
      keywords = p.keywords,
      section = p.needs and "Activity" or "Tools",
      disabled = p.needs and not ax and why or nil,
      run = function() zwei.push(M.views[p[1]]()) end,
      keep_open = true,
    }
  end
  rows[#rows + 1] = { title = "Agent Settings…", section = "Tools", icon = "symbol:gearshape", run = settings }
  return { title = "Agents", placeholder = "Find an action or activity", items = rows }
end

local timer, initial

local function disarm()
  if timer then
    timer:stop()
    timer = nil
  end
  if initial then
    initial:stop()
    initial = nil
  end
  S.busy = false
end

M.spec = {
  name = "agents",
  title = "Agents",
  icon = "symbol:sparkle",
  order = 85,
  summary = "Coding agents: launch harnesses, set up Zwei's skill and MCP, and watch sessions and spend with ax",
  options = {
    { "harness", "claude", type = "enum", choices = IDS, title = "Preferred Harness" },
    {
      "terminal",
      "auto",
      type = "enum",
      choices = { "auto", "iterm", "ghostty", "terminal" },
      title = "Terminal",
      hidden = true,
    },
    { "mcp", false, title = "Set Up the Zwei MCP Server Before Launching" },
    { "bar", true, title = "Show Agent Activity in the Menu Bar" },
    { "refresh", 120, type = "int", min = 30, max = 3600, step = 30, unit = "s", title = "Refresh Every" },
    { "ax_flags", "", title = "Extra ax usage Flags", group = "agent tricks" },
    { "ax_install", "go run ./tools/setup", title = "ax Install Command", group = "agent tricks" },
  },
  actions = {
    {
      "Ask an Agent About Selection…",
      icon = "symbol:text.bubble",
      accepts = { "text", "url", "files" },
      run = ask_about,
    },
  },
  commands = {
    {
      "Ask an Agent About Selection…",
      icon = "symbol:text.bubble",
      keywords = { "ai", "explain", "file", "selected" },
      needs = "host",
      run = selection,
    },
    { "Agents", icon = "symbol:sparkle", keywords = { "ai", "ax", "claude", "codex" }, view = root },
    { "Ask an Agent…", icon = "symbol:text.bubble", keywords = { "ai", "claude", "codex", "prompt" }, run = M.ask },
  },
  bar = {
    id = "agents",
    name = "Agents",
    show = "agents.bar",
    icon = "symbol:sparkle",
    state = function()
      local s = M.today()
      if not zwei.has("ax") then return { hidden = true } end
      if not s then return { title = "", tooltip = S.failed and "Usage unavailable. Refresh to retry." or "Agents" } end
      return {
        title = money(s.cost) .. (s.active > 0 and (" · " .. s.active) or ""),
        active = s.active > 0,
        icon = "symbol:sparkle",
        tooltip = s.active .. " active sessions · " .. zwei.str.compact(s.tokens) .. " tokens today",
      }
    end,
    menu = bar_menu,
  },
  setup = function()
    if zwei.headless then return end
    local function arm()
      disarm()
      if not opt().bar then return end
      timer = zwei.timer.every(math.max(30, opt().refresh or 120), M.refresh)
      initial = zwei.timer.after(3, M.refresh)
    end
    zwei.option.watch("agents.refresh", arm)
    zwei.option.watch("agents.bar", arm)
    arm()
  end,
  teardown = disarm,
}

for _, p in ipairs(pages) do
  local commands = M.spec.commands
  commands[#commands + 1] =
    { "Agent " .. p[2], icon = "symbol:" .. p[3], keywords = p.keywords, needs = p.needs, view = M.views[p[1]] }
end

return setmetatable(M.spec, { __index = M })
