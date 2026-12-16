local media, audio = zwei.media, zwei.audio
local nowplaying = require "zwei.builtin.media.nowplaying"
local show_nowplaying = not zwei.headless and require("zwei.pkg").feature_enabled("nowplaying")

local function checked(v, err)
  if v == nil then zwei.fail(err or "Audio unavailable") end
  return v
end

local function step(d)
  return function()
    local current = checked(audio.volume())
    local v = checked(audio.volume(current + d * zwei.opt.media.step))
    zwei.toast(string.format("Volume %d%%", math.floor(v * 100 + 0.5)), { icon = "symbol:speaker.wave.2" })
  end
end

local function controls()
  local t, err = media.now()
  if err then zwei.fail(err) end
  if not t then return {} end
  local function control(fn, delta)
    return function()
      if delta then
        checked(fn(delta, t.app))
      else
        checked(fn(t.app))
      end
      zwei.refresh()
      return false
    end
  end
  local function copy() zwei.clip.copy(zwei.str.join(" — ", t.title, t.artist)) end
  local function open() zwei.app.open(t.id) end
  local elapsed = t.pos and zwei.time.fmt(t.pos, "clock")
  if elapsed and t.len and t.len > 0 then elapsed = elapsed .. " / " .. zwei.time.fmt(t.len, "clock") end
  local skip = zwei.opt.media.skip
  return {
    {
      title = t.title,
      subtitle = zwei.str.join(" · ", t.artist, t.album, t.app),
      badge = elapsed,
      icon = "app:" .. t.id,
      action = t.playing and "Pause" or "Play",
      keep_open = true,
      run = control(t.playing and media.pause or media.play),
      actions = {
        { "Copy Track", icon = "symbol:doc.on.doc", key = "cmd+c", run = copy },
        { "Open " .. t.app, icon = "symbol:arrow.up.forward.app", key = "cmd+o", run = open },
        {
          "Refresh",
          icon = "symbol:arrow.clockwise",
          key = "cmd+r",
          keep_open = true,
          run = function() zwei.refresh() end,
        },
      },
    },
    { title = "Next Track", icon = "symbol:forward.fill", keep_open = true, run = control(media.next) },
    { title = "Previous Track", icon = "symbol:backward.fill", keep_open = true, run = control(media.prev) },
    {
      title = "Forward " .. skip .. " Seconds",
      icon = "symbol:goforward",
      keep_open = true,
      run = control(media.skip, skip),
    },
    {
      title = "Back " .. skip .. " Seconds",
      icon = "symbol:gobackward",
      keep_open = true,
      run = control(media.skip, -skip),
    },
    { title = "Copy Track", icon = "symbol:doc.on.doc", run = copy },
    { title = "Open " .. t.app, icon = "symbol:arrow.up.forward.app", run = open },
  }
end

local function devices(kind)
  return function()
    local out = {}
    for _, d in ipairs(audio.devices(kind)) do
      local icon = d.current and "checkmark.circle.fill" or (kind == "input" and "mic" or "hifispeaker")
      out[#out + 1] = {
        title = d.name,
        icon = "symbol:" .. icon,
        subtitle = d.current and "Current" or nil,
        run = function()
          if d.current then return end
          if not audio[kind](d) then return zwei.toast("Can't switch to " .. d.name, { kind = "error" }) end
          zwei.toast(
            (kind == "input" and "Input: " or "Output: ") .. d.name,
            { icon = kind == "input" and "symbol:mic" or "symbol:hifispeaker" }
          )
        end,
      }
    end
    return out
  end
end

local function chooser(kind)
  return function()
    local input = kind == "input"
    zwei.push {
      title = input and "Input" or "Output",
      placeholder = input and "Input device" or "Output device",
      items = devices(kind),
      empty = {
        icon = input and "mic.slash" or "speaker.slash",
        title = input and "No Input Devices" or "No Output Devices",
      },
    }
  end
end

local function mute()
  local on = checked(audio.mute(not checked(audio.mute())))
  zwei.toast(on and "Sound muted" or "Sound on", { icon = on and "symbol:speaker.slash" or "symbol:speaker.wave.2" })
end

local function microphone(mute)
  local icon = mute and "symbol:mic.slash" or "symbol:mic"
  local verb = mute and "Mute" or "Unmute"
  return {
    verb .. " Microphone",
    icon = icon,
    needs = "host",
    subtitle = "Default sound input",
    run = function()
      if not _zwei_native.host("audio.mic", { mute = mute }) then
        zwei.fail("Could not " .. verb:lower() .. " the default microphone. Check Sound Input.")
      end
      zwei.toast(mute and "Default microphone muted" or "Default microphone unmuted", { icon = icon })
    end,
  }
end

return {
  name = "media",
  title = "Media",
  icon = "symbol:music.note",
  order = 31,
  options = {
    { "player", "auto", choices = { "auto", "Music", "Spotify" }, title = "Player", group = "General" },
    { "step", 0.1, type = "number", min = 0.02, max = 0.25, step = 0.01, title = "Volume Step", group = "General" },
    { "skip", 10, min = 1, max = 120, unit = "s", title = "Skip by", group = "General" },
    table.unpack(nowplaying.options),
  },
  commands = {
    {
      "Play / Pause",
      icon = "symbol:playpause.fill",
      keywords = { "music", "song" },
      run = function() checked(media.toggle()) end,
    },
    {
      "Now Playing",
      icon = "symbol:music.note",
      keywords = { "music", "song", "track" },
      run = function()
        zwei.push {
          title = "Now Playing",
          items = controls,
          placeholder = "Search playback controls",
          empty = { icon = "music.note", title = "Nothing Playing", subtitle = "Play a track in Music or Spotify" },
        }
        return false
      end,
    },
    {
      "Next Track",
      icon = "symbol:forward.fill",
      keywords = { "music", "skip" },
      run = function() checked(media.next()) end,
    },
    {
      "Previous Track",
      icon = "symbol:backward.fill",
      keywords = { "music" },
      run = function() checked(media.prev()) end,
    },
    { "Volume Up", icon = "symbol:speaker.plus", keep_open = true, run = step(1) },
    { "Volume Down", icon = "symbol:speaker.minus", keep_open = true, run = step(-1) },
    { "Toggle Mute", icon = "symbol:speaker.slash", keywords = { "sound", "silence" }, run = mute },
    microphone(true),
    microphone(false),
    {
      "Sound Output",
      icon = "symbol:hifispeaker.2",
      keywords = { "audio", "device", "headphones", "speaker" },
      needs = "host",
      run = chooser("output"),
    },
    {
      "Sound Input",
      icon = "symbol:mic",
      keywords = { "audio", "device", "microphone" },
      needs = "host",
      run = chooser("input"),
    },
  },
  bar = show_nowplaying and nowplaying.bar or nil,
  setup = show_nowplaying and nowplaying.setup or nil,
}
