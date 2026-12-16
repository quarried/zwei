local N <const> = _zwei_native

local M = {}

local function output(key, value)
  local set = value ~= nil and ("set volume output " .. key .. " " .. tostring(value) .. "\n") or ""
  return zwei.auto.osa(set .. "return output " .. key .. " of (get volume settings)", { timeout = 5 })
end

function M.volume(v)
  if v ~= nil and (type(v) ~= "number" or v ~= v) then return nil, "Invalid volume" end
  local wanted = v and math.floor(math.max(0, math.min(100, v * 100)) + 0.5)
  local text, err = output("volume", wanted)
  local n = tonumber(text)
  if not n or n < 0 or n > 100 then return nil, err or "Volume unavailable" end
  return n / 100
end

function M.mute(on)
  if on ~= nil and type(on) ~= "boolean" then return nil, "Expected a mute state" end
  local text, err = output("muted", on)
  if text ~= "true" and text ~= "false" then return nil, err or "Mute unavailable" end
  if on ~= nil and (text == "true") ~= on then return nil, "Could not change mute" end
  return text == "true"
end

function M.devices(kind) return N.host("audio.devices", { kind = kind or "output" }) or {} end
function M.output(dev) return N.host("audio.device", { kind = "output", id = type(dev) == "table" and dev.id or dev }) end
function M.input(dev) return N.host("audio.device", { kind = "input", id = type(dev) == "table" and dev.id or dev }) end

function M.play(name, o) return N.host("sound.play", { name = name, volume = o and o.volume }) end

function M.sounds()
  local out = {}
  for _, dir in ipairs { "/System/Library/Sounds", "~/Library/Sounds" } do
    for _, e in ipairs(zwei.fs.list(dir)) do
      out[#out + 1] = zwei.path.stem(e.name)
    end
  end
  table.sort(out)
  return out
end

function M.say(text, o)
  o = o or {}
  local argv = { "say" }
  if o.voice then
    argv[#argv + 1], argv[#argv + 2] = "-v", o.voice
  end
  if o.rate then
    argv[#argv + 1], argv[#argv + 2] = "-r", tostring(o.rate)
  end
  argv[#argv + 1], argv[#argv + 2] = "--", text
  return zwei.proc.spawn(argv)
end

return M
