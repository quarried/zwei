local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}
local Hotkey = {}
Hotkey.__index = Hotkey
local bound <const> = {}
local seq = 0

function M.bind(chord, fn, o)
  seq = seq + 1
  local h = setmetatable({ id = "k" .. seq, chord = chord, fn = task.bind(fn), when = task.bind(o and o.when) }, Hotkey)
  h.ok = N.host("key.bind", { id = h.id, chord = chord }) == true
  if not h.ok and not zwei.headless then zwei.log.warn("could not bind", chord) end
  bound[h.id] = h
  return h
end

function Hotkey:off()
  N.host("key.unbind", { id = self.id })
  bound[self.id] = nil
end

zwei._rpc["key.fired"] = function(a)
  local h = bound[a.id]
  if h and (not h.when or h.when()) then task.act(h.fn) end
end

function M.tap(chord, o)
  return N.host("key.tap", {
    chord = chord,
    pid = o and o.pid,
    id = o and o.id,
    bundle_path = o and o.bundle_path,
    _started = o and o._started,
  })
end
function M.type(text) return N.host("key.type", { text = text }) end
function M.paste(text) return zwei.clip.paste(text) end
function M.mods() return N.host("key.mods", {}) or {} end

local glyphs <const> = {
  cmd = "⌘",
  alt = "⌥",
  ctrl = "⌃",
  shift = "⇧",
  enter = "↩",
  escape = "⎋",
  tab = "⇥",
  space = "Space",
  delete = "⌫",
  up = "↑",
  down = "↓",
  left = "←",
  right = "→",
}

function M.display(chord)
  local out = {}
  for part in (chord or ""):gmatch("[^+]+") do
    out[#out + 1] = glyphs[part] or part:upper()
  end
  if chord and (chord == "+" or chord:sub(-2) == "++") then out[#out + 1] = "+" end
  return table.concat(out)
end

return M
