local root = assert(os.getenv("ZWEI_CHECK_ROOT"), "Run scripts/dev check")
assert(zwei.headless and zwei.paths.config == root .. "/config" and zwei.paths.data == root .. "/data")

local lines = zwei.calc.pad("21 + 5\n\n10f in m\n\n10 miles to cm").lines
assert(lines[1].plain == "26" and lines[3].plain == "3.048" and lines[5].plain == "1609344")
local reply, calls = nil, 0
zwei.http.get = function()
  calls = calls + 1
  return zwei.await(function(done) reply = done end)
end
zwei.pkg.get("calc").spec.commands[1].run()
local function pad(text)
  local function render() return zwei._rpc["ui.render"] { app = 1 }.tree.c[1] end
  if text then zwei._rpc["ui.event"] { app = 1, node = render().id, type = "change", value = text } end
  return render().answers
end
assert(pad("$2\n$3\ntotal")[3].plain == "5.00" and calls == 0)
assert(pad("10 USD to EUR\ntotal")[2].plain == nil)
pad("20 USD to EUR\nprev * 2\ntotal")
assert(calls == 1)
reply({ ok = true, json = function() return { date = "2026-01-02", base = "EUR", rates = { USD = 2 } } end })
assert(pad()[3].plain == "30.00" and pad("€3 in USD")[1].plain == "6.00" and calls == 1)
zwei.pop()
local function reference(name)
  local src = assert(zwei.fs.read("lua/zwei/help/types/" .. name .. ".luadoc"))
  assert(src == zwei.fs.read(root .. "/data/types/" .. name .. ".lua"), "Missing or stale types for " .. name)
  return src
end
for _, name in ipairs { "zwei", "gfx", "bar", "zwei/designer" } do
  reference(name)
end
assert(zwei.kit.types() == reference("kit"), "Regenerate kit.luadoc")
assert(zwei.flow.types() == reference("zwei/flow"), "Regenerate zwei/flow.luadoc")

do
  local flow <const> = zwei.flow
  local check <const> = zwei._rpc["flow.check"]
  local trigger <const> = { path = "test.lua", source = 'local f = zwei.flow.new(); f:command { "Test" }; return f' }
  assert(zwei.json.encode(zwei._rpc["flow.list"]()) == "[]")
  assert(zwei.json.encode(check(trigger)) == "[]")
  assert(zwei.json.encode(zwei._rpc["flow.validate"](trigger)) == "[]")
  assert(check { path = trigger.path, source = "local =" }[1]:find("test.lua:1:", 1, true))
  local seen <const> = {}
  for _, name in ipairs(flow.order) do
    assert(not seen[name] and flow.kinds[name].kind == name, name)
    seen[name] = true
  end
  local f <const> = flow.new()
  f:wire(f:start(), f:trim(), f:filter { "num > 0" }, f:sum(), f:math { "num * 2" }, f:text { "total={input}" })
  assert(#flow.check(f) == 0)
  assert(f:_call { " 2 ", "-1", "3" } == "total=10")
  local parallel <const> = flow.new()
  local all <const> = parallel:all()
  parallel:wire(parallel:start(), all)
  parallel:wire(all, parallel:math { "num + 1" })
  parallel:wire(all, parallel:math { "num * 3" })
  parallel:wire(all.done, parallel:sum())
  assert(#flow.check(parallel) == 0)
  assert(parallel:_call(2) == 9)
  local bad <const> = flow.new()
  bad:schedule { every = "0s" }
  assert(#flow.check(bad) > 0)
end

do
  local N, opened, state = _zwei_native, 0, "denied"
  local host = N.host
  zwei.headless = false
  N.host = function(op)
    if op == "permissions.open" then
      opened = opened + 1
    elseif op == "perm" then
      return state
    else
      error(op)
    end
  end
  for _, cmd in ipairs(zwei.pkg.get("zwei").spec.commands) do
    if cmd[1] == "Permissions" then cmd.run() end
  end
  assert(opened == 1)
  for _, value in ipairs { "denied", "granted", "denied" } do
    state = value
    zwei._rpc["permissions.changed"]()
    assert(zwei.has("perm:accessibility") == (state == "granted"))
  end
  zwei.headless, N.host = true, host
  zwei.has.reset("perm")
end

local function intent(text, id)
  local m = assert(zwei.nl.intent(text), text)
  assert(m.id == "nl." .. id, text .. " matched " .. m.id)
  return m
end

for _, text in ipairs { "date", "time", "what day is it?", "date tomorrow", "tomorrow at 5pm" } do
  local m = intent(text, "date")
  assert(m.plan.agenda == m.slots.d.t and m.spec.action == "Open Agenda")
  local actions = {}
  for _, a in ipairs(m.spec.actions(m.slots)) do
    actions[a.key or a[1]] = true
  end
  assert(actions["cmd+e"] and actions["cmd+r"] and actions["cmd+o"] and actions["cmd+shift+c"])
end
assert(intent("calendar tomorrow", "agenda").plan.agenda)
for _, text in ipairs { "tomorrow", "date tomorrow", "what day is it tomorrow?", "next Friday" } do
  local m = intent(text, "date")
  assert(m.title == zwei.time.stamp(m.plan.agenda, "long"))
end
local both = intent("date and time", "date")
assert(both.title == zwei.nl.clock(both.plan.agenda) .. " · " .. zwei.time.stamp(both.plan.agenda, "long"))
assert(intent("date night Friday at 8pm", "event").plan.params.title == "date night")
assert(intent("switch to light mode", "dark").plan.on == false)
assert(intent("turn off light mode", "dark").plan.on == true)
assert(intent("switch dark mode off", "dark").plan.on == false)
assert(intent("turn light mode on in 5 minutes", "later").plan.plan.on == false)
assert(not zwei.nl.intent("on mode") and not zwei.nl.intent("off mode"))
assert(intent("dark mode on in 10 minutes", "later").plan.plan.on == true)
local task = intent("remind me to order coffee tomorrow at 5pm", "task").plan
assert(task.kit == "reminders" and task.params.title == "order coffee" and os.date("%H:%M", task.params.due) == "17:00")
local early = intent("tomorrow at 5pm remind me to order coffee", "task").plan
assert(early.params.title == task.params.title and early.params.due == task.params.due)
assert(intent("5 min timer", "timer").plan.args.text == "300")

local templates = require "zwei.builtin.web.template"
local link = assert(templates.parse("https://example.test/{arg:City}?q={argument:City}&body={clipboard}"))
assert(#link.fields == 1)
assert(templates.render(link, { city = "a+b" }, "&") == "https://example.test/a%2Bb?q=a%2Bb&body=%26")
assert(not templates.parse("https://example.test/{q"))

local ops = require "zwei.builtin.text.operations"
local steps = { "trim-each-line", "remove-duplicate-lines", "sort-lines" }
assert(ops.work { text = " B \r\nA\r\nB", steps = steps }.text == "A\r\nB")
assert(ops.work { text = "!", steps = { "base64-decode" } }.error)

do
  local commands = {}
  for _, c in ipairs(zwei.pkg.get("screenshot").spec.commands) do
    commands[c.id] = c
  end
  assert(commands.screen and commands.window and commands.region)

  local sh, which = zwei.sh, zwei.proc.which
  local shot, path = zwei.screen.shot, root .. "/shot.png"
  local native, pst = "/usr/sbin/screencapture -x", "/mock/pst"
  local cmd, failure
  zwei.proc.which = function(name)
    assert(name == "pst")
    return pst
  end
  zwei.sh = function(argv)
    local out = argv[#argv]
    if out:sub(1, 1) == "/" then
      assert(zwei.fs.write(out, failure or "image"))
      argv[#argv] = "file"
    end
    cmd = table.concat(argv, " ")
    return "", failure
  end
  assert(shot { path = path } == path and cmd == native .. " -m file")
  assert(zwei.fs.read(path) == "image")
  assert(shot { mode = "window", clip = true } and cmd == native .. " -i -w -c")
  assert(shot { mode = "region", clip = true } and cmd == native .. " -i -c")
  assert(shot { backend = "pst", cursor = true, clip = true } and cmd == pst .. " -s -c : +")
  assert(shot { backend = "pst", mode = "window", clip = true } and cmd == pst .. " -s . +")
  assert(shot { backend = "pst", mode = "region", im = true } and cmd == pst .. " -s @ im")
  local opts = zwei.opt.screenshot
  assert(opts.backend == "native" and opts.destination == "file")
  opts.backend, opts.destination = "pst", "clipboard"
  commands.window.run()
  assert(cmd == pst .. " -s . +")
  opts.backend, opts.destination = "native", "file"
  local folder = root .. "/Test Shots"
  local first = assert(shot { dir = folder })
  local second = assert(shot { dir = folder })
  assert(first ~= second and zwei.fs.read(first) == "image" and zwei.fs.read(second) == "image")
  failure = "exit 1"
  for _, backend in ipairs { "native", "pst" } do
    local ok, err = shot { backend = backend, mode = "region", path = path }
    assert(ok == nil and err == nil and zwei.fs.read(path) == "image")
  end
  local ok, err = shot { backend = "pst", mode = "window", clip = true }
  assert(not ok and err == failure)
  pst = nil
  ok, err = shot { backend = "pst", clip = true }
  assert(not ok and err:find("pst"))
  zwei.sh, zwei.proc.which = sh, which
end

do
  local fs, N = zwei.fs, _zwei_native
  local dir = root .. "/Test Files"
  local file = dir .. "/Résumé 1.txt"
  assert(fs.write(file, "keep\0me"))
  assert(not fs.rm(file:sub(1, #dir)) and not fs.copy(file, file))
  for _, opts in ipairs { {}, { append = true }, { atomic = false } } do
    assert(not fs.write(dir .. "/missing/name\0.txt", "", opts) and not fs.exists(dir .. "/missing"))
  end
  local invalid = file .. "\0suffix"
  for _, op in ipairs { fs.move, fs.copy } do
    assert(not op(file, invalid) and not op(invalid, file))
  end
  local ok, err, occupied = fs.move(file, invalid, { exclusive = true })
  assert(not ok and err and occupied == false)
  assert(not N.fs_relocate({ file, invalid }, root, true))
  assert(fs.read(file) == "keep\0me" and not fs.exists(root .. "/Résumé 1.txt"))
  local host, sh = N.host, zwei.proc.sh
  local calls = 0
  local function unexpected() calls = calls + 1 end
  zwei.headless, N.host, zwei.proc.sh = false, unexpected, unexpected
  assert(not fs.copy(file, invalid, { clone = true }))
  assert(not fs.trash(invalid) and not pcall(zwei.files.trash, { file, invalid }))
  zwei.headless, N.host, zwei.proc.sh = true, host, sh
  assert(calls == 0 and not pcall(fs.tmp, "../name"))
  assert(zwei.path.home == root and fs.mkdir(root .. "/Desktop"))
  for _, p in ipairs { "", " ", ".", "..", "/", "~", "~///", "~/Desktop", root, dir .. "/..", dir .. "/." } do
    assert(not N.fs_target(p, true))
  end
  local leaves = { "", ".", "..", " ", "\t", "\0name", "../name", "x/../name" }
  local rng = 731
  for _ = 1, 4096 do
    rng = (rng * 48271) % 2147483647
    local name = ("Résumé %d"):format(rng):sub(1, 9 + rng % 5)
    local prefix = dir .. ("/"):rep(1 + rng % 4) .. name .. "/"
    assert(not N.fs_target(prefix .. leaves[1 + rng % #leaves]))
    assert(N.fs_target(prefix .. "report.txt"))
  end
  local original, replacement
  do
    local stage <close> = assert(fs._stage(dir))
    original = stage.path
    assert(fs.write(original .. "/partial", "partial"))
    stage.path = dir
  end
  assert(not fs.exists(original) and fs.read(file) == "keep\0me")
  do
    local stage <close> = assert(fs._stage(dir))
    original, replacement = stage.path, dir .. "/moved"
    assert(fs.write(original .. "/first", "first"))
    assert(fs.move(original, replacement))
    assert(fs.write(original .. "/second", "second"))
  end
  assert(fs.read(original .. "/second") == "second" and fs.read(replacement .. "/first") == "first")
  assert(fs.rm(file))
end

local original, opened = zwei.open, {}
zwei.open = function(value, opts)
  opened[#opened + 1] = { value, opts.background }
  return true
end
local w = require "zwei.builtin.workspaces.workspace"
local id = w.save(nil, nil, "Work", { "/tmp/A.app", "example.com", "https://example.com" })
local old = zwei.opt.workspaces.saved
local row = w.items(old)[1]
row.run()
assert(#opened == 2 and opened[1][2] and not opened[2][2] and opened[2][1] == "https://example.com")
zwei.option.set("workspaces.focus", "First")
row.run()
assert(opened[3][2] and not opened[4][2] and opened[4][1] == "/tmp/A.app")
w.save(id, old[id], "Changed", { "/tmp" })
assert(not pcall(row.run) and #opened == 4)

local files = require "zwei.builtin.files.actions"
local dir, name = zwei.paths.data, "Example.txt"
zwei.fs.choose = function() return dir end
zwei.ask = function() return name end
files.create()
local file = dir .. "/" .. name
assert(zwei.fs.read(file) == "")
assert(zwei.fs.write(file, "keep"))
assert(not pcall(files.create) and zwei.fs.read(file) == "keep")
name = "../outside.txt"
assert(not pcall(files.create))
zwei.open = original

zwei.opt.files.roots = { dir }
zwei.worker = function(module, args) return require(module).work(args) end
zwei.proc.run = function() return { stdout = file .. "\0" } end
local query = zwei.pkg.get("files").spec.sources[1].query
for _, text in ipairs { "ext:txt Example", "Example ext:txt", "Example kind:text" } do
  assert(query(text, {})[1].file == file, text)
end
assert(#query("Example ext:pdf", {}) == 0)

local picker
zwei.push = function(view) picker = view end
local before = zwei.fs.read(zwei.paths.init)
for _, key in ipairs(require "zwei.options") do
  require("zwei.builtin.zwei.appearance").choose(key)
  local values = picker._appearance.values
  local current = false
  for _, row in ipairs(picker.items) do
    assert(values[row.title] ~= nil)
    if row.badge then current = values[row.title] == zwei.option.get(key) end
  end
  assert(current, key)
end
assert(zwei.fs.read(zwei.paths.init) == before)
