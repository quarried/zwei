local N <const> = _zwei_native
local task <const> = zwei._task

local open <const> = {}
local dirty <const> = {}
local pending
local disk <const> = { flights = {}, keep = 30 * 86400, limit = 256, bytes = 8 << 20 }
local memory <const> = { flights = {}, keep = 60, limit = 64 }
local mem <const> = {}

local function namespace(ns)
  ns = ns or N.owner() or "user"
  assert(
    type(ns) == "string" and ns ~= "" and ns ~= "." and ns ~= ".." and not ns:find("[/%z]"),
    "A store namespace must be a file name"
  )
  return ns
end

local function file(ns) return N.paths.store .. "/" .. ns .. ".json" end

local function flush(all)
  if pending then N.timer_cancel(pending) end
  pending = nil
  for ns, st in pairs(open) do
    local retry = st.failed and st.failed()
    if dirty[ns] or all or retry then
      local ok, stamp, failed = pcall(N.store_snapshot, st.data, ns, not retry and st.saved or nil)
      if not ok then
        N.report("store " .. ns, tostring(stamp))
      else
        st.saved, st.failed = stamp, failed or st.failed
        dirty[ns] = nil
      end
    end
  end
end

local function touch(ns)
  dirty[ns] = true
  if not pending then pending = N.timer(1, false, flush) end
end

local M = {}

local function fill(data, defaults)
  for k, v in pairs(defaults or {}) do
    if data[k] == nil then data[k] = type(v) == "table" and zwei.tbl.copy(v, true) or v end
  end
end

local function get(ns, defaults)
  ns = namespace(ns)
  local s = open[ns]
  if s then
    fill(s.data, defaults)
    return s.proxy
  end
  local data, stamp = N.store_load(file(ns))
  if not data then
    local ok, why = N.fs_move(file(ns), file(ns) .. ".corrupt")
    if not ok then error("Could not move unreadable store " .. ns .. ": " .. why, 0) end
    N.report("store " .. ns, "Unreadable data moved aside: " .. stamp)
    data, stamp = {}, N.store_snapshot({})
  end
  s = { data = data, saved = stamp }
  fill(data, defaults)
  s.proxy = setmetatable({}, {
    __index = data,
    __newindex = function(_, k, v)
      data[k] = v
      touch(ns)
    end,
    __pairs = function() return next, data end,
    __len = function() return #data end,
    __name = ns,
  })
  open[ns] = s
  return s.proxy
end

function M.save(proxy)
  for ns, s in pairs(open) do
    if s.proxy == proxy then return touch(ns) end
  end
end

function M.flush(final)
  flush(true)
  if final then
    N.store_sync()
    flush(false)
  end
end

local function reset(ns, keep, stamp)
  local s = open[ns]
  if s then
    for k in pairs(s.data) do
      s.data[k] = nil
    end
    setmetatable(s.data, keep and getmetatable(keep) or nil)
    for k, v in pairs(keep or {}) do
      s.data[k] = v
    end
    s.saved, s.failed, dirty[ns] = stamp or N.store_snapshot(s.data), nil, nil
  end
  if ns == "cache" then
    for k in pairs(mem) do
      mem[k] = nil
    end
    disk.flights, memory.flights, disk.flushed = {}, {}, nil
  end
end

function M.clear(ns)
  ns = namespace(ns)
  N.store_sync()
  if N.fs_exists(file(ns)) then
    local ok, err = N.fs_move(file(ns), file(ns) .. ".bak")
    if not ok then error(err, 0) end
  end
  reset(ns)
end

function M._erase(ns, keep)
  ns = namespace(ns)
  N.store_sync()
  for _, suffix in ipairs { ".bak", ".corrupt" } do
    local ok, err = N.store_remove(file(ns) .. suffix)
    if not ok then return nil, err end
  end
  if keep then
    local ok, stamp, failed = pcall(N.store_snapshot, keep, ns)
    if not ok then return nil, tostring(stamp) end
    N.store_sync()
    if failed() then return nil, "Could not save store " .. ns end
    reset(ns, keep, stamp)
  else
    local ok, err = N.store_remove(file(ns))
    if not ok then return nil, err end
    reset(ns)
  end
  return true
end

local used <const> = setmetatable({}, { __mode = "k" })
local sizes <const> = setmetatable({}, { __mode = "k" })
local sequence = 0
local function recent(entry)
  sequence = sequence + 1
  used[entry] = sequence
end

local function size(e, k)
  if not sizes[e] then
    local ok, text = pcall(N.json_encode, e)
    if not ok then return math.huge end
    sizes[e] = #text + #N.json_encode(k) + 2
  end
  return sizes[e]
end

local function prune(box, policy, now)
  local count, bytes, cap = 0, 2, policy.bytes or math.huge
  for k, e in pairs(box) do
    if type(e) ~= "table" or type(e.at) ~= "number" or now - e.at > (tonumber(e.ttl) or 0) + policy.keep then
      box[k] = nil
    else
      local n = policy.bytes and size(e, k) or 0
      if n + 2 > cap then
        box[k] = nil
      else
        count, bytes = count + 1, bytes + n
      end
    end
  end
  if count > policy.limit or bytes > cap then
    local keys = {}
    for k in pairs(box) do
      keys[#keys + 1] = k
    end
    local function age(e) return used[e] or (e.at - now) end
    table.sort(keys, function(a, b) return age(box[a]) < age(box[b]) end)
    for _, k in ipairs(keys) do
      if count <= policy.limit and bytes <= cap then break end
      count, bytes = count - 1, bytes - (sizes[box[k]] or 0)
      box[k] = nil
    end
  end
  policy.flushed = now
end

local function refill(box, policy, key, ttl, fn, on_refresh)
  local flights = policy.flights
  local waiters = { owner = task.current() }
  flights[key] = waiters
  local _ <close> = setmetatable({}, {
    __close = function()
      if flights[key] ~= waiters then return end
      flights[key] = nil
      task.notify(waiters, nil, "cancelled")
    end,
  })
  local ok, v, err = pcall(fn)
  if not ok then
    v, err = nil, task.plain(v)
  end
  if v ~= nil and flights == policy.flights and flights[key] == waiters then
    local now = os.time()
    local e = { at = now, ttl = ttl, value = v }
    if not policy.bytes or size(e, key) + 2 <= policy.bytes then
      recent(e)
      box[key] = e
      prune(box, policy, now)
    elseif box[key] then
      box[key] = nil
    end
  end
  flights[key] = nil
  task.notify(waiters, v, err)
  if on_refresh and flights == policy.flights then on_refresh(v, err) end
  return v, err
end

function M.peek(key, o)
  local e = (o and o.mem and mem or get("cache"))[key]
  if type(e) == "table" then return e.value, e.at end
end

function M.cache(key, ttl, fn, o)
  o = o or {}
  if not o.mem and type(key) ~= "string" then return nil, "Disk cache keys must be strings" end
  local now = os.time()
  local box, policy = o.mem and mem or get("cache"), o.mem and memory or disk
  if not policy.flushed or now - policy.flushed > policy.keep then prune(box, policy, now) end
  local hit = box[key]
  if hit then recent(hit) end
  if hit and now - hit.at < ttl then return hit.value end
  local flight = policy.flights[key]
  if hit and o.stale then
    if not flight then task.go(refill, box, policy, key, ttl, fn, o.on_refresh) end
    return hit.value
  end
  if flight then
    local current = task.current()
    if not current or current == flight.owner then return nil, "Cache refresh already in progress" end
    return task.suspend(function(done) return task.subscribe(flight, done) end)
  end
  return refill(box, policy, key, ttl, fn)
end

local function quoted(s) return '"' .. s:gsub('[\\"]', "\\%0") .. '"' end

local function security(argv, o)
  if task.current() then return zwei.proc.run(argv, o) end
  return N.proc_run_sync(argv, o)
end

local function keychain(service, key, value)
  if not zwei.headless then
    local args <const> = { service = service, account = key, value = value }
    local r <const> = zwei.win._host(value == nil and "kc.get" or "kc.set", args)
    if value == nil then return r end
    return r == true
  end
  if value == nil then
    local r = security({ "security", "find-generic-password", "-s", service, "-a", key, "-w" }, { timeout = 30 })
    return r.ok and (r.stdout:gsub("\n$", "")) or nil
  end
  if tostring(value):find("[\r\n]") then return false end
  local cmd = "add-generic-password -U -s "
    .. quoted(service)
    .. " -a "
    .. quoted(key)
    .. " -w "
    .. quoted(tostring(value))
  local r = security({ "security", "-i" }, { stdin = cmd .. "\n", timeout = 30 })
  return r.ok and r.stderr == ""
end

local secrets <const> = {}

function M.secret(key, value, o)
  local service = "zwei." .. (o and o.ns or N.owner() or "user")
  local id = service .. "\0" .. key
  if value == nil then
    local hit = secrets[id] or keychain(service, key)
    secrets[id] = hit
    return hit
  end
  local r = keychain(service, key, value)
  secrets[id] = nil
  zwei.has.reset("secret")
  return r
end

zwei.on("zwei.quit", M.flush)

return setmetatable(M, { __call = function(_, ns, defaults) return get(ns, defaults) end })
