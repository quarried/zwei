local N <const> = _zwei_native

local M = {}

local function sh(argv)
  if zwei._task.current() then return zwei.proc.run(argv, { timeout = 5 }) end
  return N.proc_run_sync(argv, { timeout = 5 })
end
local function osa(script) return zwei.auto.osa(script, { timeout = 5 }) end

local bin
function M.cli()
  if bin then return bin end
  local bundle = not zwei.headless and N.host("app.bundle", {})
  local helper = bundle and (bundle .. "/Contents/Helpers/zwei")
  bin = helper and N.fs_exists(helper) and helper or N.which("zwei")
  return bin
end

function M.zwei(args, o)
  local b = M.cli()
  if not b then return nil, "Needs the zwei command" end
  local argv = { b }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  local r = zwei.proc.run(argv, zwei.tbl.merge({ timeout = 60 }, o or {}))
  if r.ok then return r.stdout end
  local err = zwei.str.trim(r.stderr)
  return nil, err ~= "" and err or ("zwei " .. tostring(args[1]) .. " failed")
end

function M.dark(on)
  if on == nil then
    if not zwei.headless then return N.host("bar", { op = "dark" }) end
    local r = sh { "/usr/bin/defaults", "read", "-g", "AppleInterfaceStyle" }
    if r.ok then return r.stdout:find("Dark") ~= nil end
    if r.stderr:find("does not exist", 1, true) then return false end
    return nil, "Could not read appearance"
  end
  local text, err = osa(
    'tell application "System Events" to tell appearance preferences\nset dark mode to '
      .. (on and "true" or "false")
      .. "\nreturn dark mode\nend tell"
  )
  if text ~= "true" and text ~= "false" then return nil, err or "Appearance unavailable" end
  if (text == "true") ~= on then return nil, "Could not change appearance" end
  return on
end

function M.battery()
  if not zwei.headless then
    local b = zwei.bar.battery()
    if b then b.minutes = b.full or b.empty end
    return b
  end
  local out = sh({ "pmset", "-g", "batt" }).stdout
  local pct = out:match("(%d+)%%")
  if not pct then return nil end
  local h, m = out:match("(%d+):(%d+) remaining")
  return {
    percent = tonumber(pct),
    charging = out:find("; charging") ~= nil,
    plugged = out:find("AC Power") ~= nil,
    minutes = h and (tonumber(h) * 60 + tonumber(m)) or nil,
  }
end

function M.lid()
  local out = sh({ "ioreg", "-r", "-k", "AppleClamshellState", "-d", "1" }).stdout
  local state = out:match('"AppleClamshellState" = (%a+)')
  if not state then return nil end
  return state == "Yes" and "closed" or "open"
end

function M.idle()
  local out = sh({ "ioreg", "-c", "IOHIDSystem", "-d", "4" }).stdout
  local ns = out:match('"HIDIdleTime" = (%d+)')
  return ns and tonumber(ns) / 1e9 or 0
end

function M.thermal() return N.host("sys.thermal", {}) or "nominal" end

local function read(...) return zwei.proc.sh({ ... }, { timeout = 5 }) end

function M.wifi(on)
  local cmd <const> = "/usr/sbin/networksetup"
  local ports, err = read(cmd, "-listallhardwareports")
  local dev = ports and ports:match("Wi%-Fi\nDevice: (%w+)")
  if not dev then return nil, err or "No Wi-Fi interface" end
  if on ~= nil then
    local ok, why = read(cmd, "-setairportpower", dev, on and "on" or "off")
    if not ok then return nil, why end
  end
  local out, why = read(cmd, "-getairportpower", dev)
  local state = out and out:match(":%s*(%a+)%s*$")
  if state ~= "On" and state ~= "Off" then return nil, why or "Could not read Wi-Fi power" end
  local power = state == "On"
  if on ~= nil and power ~= on then return nil, "Could not change Wi-Fi power" end
  local info = power and read("/usr/sbin/ipconfig", "getsummary", dev)
  return { on = power, ssid = info and info:match("\n%s+SSID : ([^\n]+)") or nil, device = dev }
end

function M.bluetooth(on)
  local cmd = N.which("blueutil")
  if not cmd then return nil, "Needs blueutil" end
  if on ~= nil then
    local ok, why = read(cmd, "--power", on and "1" or "0")
    if not ok then return nil, why end
  end
  local text, err = read(cmd, "--power")
  if text ~= "0" and text ~= "1" then return nil, err or "Could not read Bluetooth power" end
  if on ~= nil and (text == "1") ~= on then return nil, "Could not change Bluetooth power" end
  return text == "1"
end

function M.brightness(v)
  local cli = N.which("brightness")
  if type(v) == "number" and cli then
    sh { cli, tostring(math.max(0, math.min(1, v))) }
  elseif v == "up" or v == "down" then
    N.host("media.key", { key = v == "up" and "brightup" or "brightdown" })
  elseif type(v) == "number" then
    for _ = 1, 16 do
      N.host("media.key", { key = "brightdown" })
    end
    for _ = 1, math.floor(math.max(0, math.min(1, v)) * 16 + 0.5) do
      N.host("media.key", { key = "brightup" })
    end
  end
  if cli then return tonumber(sh({ cli, "-l" }).stdout:match("brightness (%d[%d.]*)")) end
end

function M.focus(on, shortcut) return zwei.auto.shortcut(shortcut or "Set Focus", on and "on" or "off") end

function M.location()
  local cli = N.which("CoreLocationCLI")
  if not cli then return nil, "Needs CoreLocationCLI (brew install corelocationcli)" end
  local out = sh({ cli, "-once", "-format", "%latitude %longitude %address" }).stdout
  local lat, lon, addr = out:match("^(%S+) (%S+) ?(.*)$")
  if not lat then return nil, out end
  return { lat = tonumber(lat), lon = tonumber(lon), address = addr ~= "" and addr:gsub("%s+$", "") or nil }
end

function M.info()
  local function v(argv) return (sh(argv).stdout:gsub("%s+$", "")) end
  return {
    os = v { "sw_vers", "-productVersion" },
    build = v { "sw_vers", "-buildVersion" },
    model = v { "sysctl", "-n", "hw.model" },
    chip = v { "sysctl", "-n", "machdep.cpu.brand_string" },
    memory = tonumber(v { "sysctl", "-n", "hw.memsize" }),
    host = v { "scutil", "--get", "ComputerName" },
    user = os.getenv("USER"),
  }
end

function M.lock() return N.host("sys.lock", {}) end
function M.sleep() return sh { "pmset", "sleepnow" } end
function M.displaysleep() return sh { "pmset", "displaysleepnow" } end
function M.screensaver() return sh { "open", "-a", "ScreenSaverEngine" } end
function M.logout() return osa('tell application "System Events" to log out') end
function M.restart() return osa('tell application "System Events" to restart') end
function M.shutdown() return osa('tell application "System Events" to shut down') end
function M.emptytrash() return osa('tell application "Finder" to empty trash') end

function M.admin(cmd, cb)
  local script = "do shell script " .. zwei.str.applescript(cmd) .. " with administrator privileges"
  return zwei.proc.sh({ "osascript", "-e", script }, { timeout = 120 }, cb)
end

function M.perm(name) return N.host("perm", { name = name }) or "unknown" end

return M
