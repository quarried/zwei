local N <const> = _zwei_native
local M = {}
local players <const> = {
  { id = "com.spotify.client", name = "Spotify" },
  { id = "com.apple.Music", name = "Music" },
}
local last

local function preference() return zwei.option.get("media.player", "auto") end
local function tell(p, body) return zwei.auto.tell(p.id, body, { timeout = 4 }) end

local function running(name)
  local list = {}
  for _, p in ipairs(players) do
    if (name == "auto" or name == p.name or name == p.id) and zwei.app.running(p.id) then
      table.insert(list, last == p.name and 1 or #list + 1, p)
    end
  end
  return list
end

local function num(s) return tonumber((s:gsub(",", "."))) end

local function track(p)
  local out, err = tell(
    p,
    [[if player state is stopped then return ""
set sep to character id 31
set t to current track
return (get name of t) & sep & (get artist of t) & sep & (get album of t) & sep & (player state as string) & sep & (player position as string) & sep & ((duration of t) as string)]]
  )
  if not out or out == "" then return nil, err end
  local f = zwei.str.split(out, "\31", true)
  if #f ~= 6 then return nil, "Unexpected response from " .. p.name end
  local len = num(f[6])
  if p.name == "Spotify" and len then len = len / 1000 end
  return {
    title = f[1],
    artist = f[2],
    album = f[3],
    playing = f[4] == "playing",
    pos = num(f[5]),
    len = len,
    app = p.name,
    id = p.id,
  }
end

local function current(list)
  local paused, issue
  for _, p in ipairs(list) do
    local t, err = track(p)
    if t and t.playing then return t end
    paused, issue = paused or t, issue or err
  end
  if paused then return paused end
  return nil, issue
end

function M._observe(t)
  local want = preference()
  if want ~= "auto" and t.app ~= want then return false end
  if t.playing then last = t.app end
  return true
end

function M.player(app)
  local want = app or preference()
  local list = running(want)
  if #list > 1 then
    local t, err = current(list)
    if t then return { id = t.id, name = t.app } end
    if err then return nil, err end
  end
  if list[1] then return list[1] end
  if want ~= "auto" then return nil, "Open " .. want .. " to control playback" end
end

function M.now(app) return current(running(app or preference())) end

local function key(name, cmd, app)
  local p, err = M.player(app)
  if p then
    if not zwei.app.running(p.id) then return nil, p.name .. " has quit" end
    local ok, why = tell(p, cmd)
    if not ok then return nil, why end
    return true
  end
  if err then return nil, err end
  if name and N.host("media.key", { key = name }) then return true end
  return nil, "Open Music or Spotify to control playback"
end

function M.toggle(app) return key("toggle", "playpause", app) end
function M.play(app) return key(nil, "play", app) end
function M.pause(app) return key(nil, "pause", app) end
function M.next(app) return key("next", "next track", app) end
function M.prev(app) return key("prev", "previous track", app) end

function M.skip(seconds, app)
  local n = type(seconds) == "number" and math.tointeger(seconds)
  if not n or math.abs(n + 0.0) > 86400 then return nil, "Use whole seconds up to one day" end
  return key(
    nil,
    "set zweiPos to player position + ("
      .. n
      .. ")\nif zweiPos < 0 then set zweiPos to 0\nset player position to zweiPos",
    app
  )
end

return M
