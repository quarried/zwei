local gfx, ui, media = zwei.gfx, zwei.ui, zwei.media
local T, art, panel, version = {}, {}, nil, 0

local function playing() return T.title and T.title ~= "" end
local function line() return zwei.str.join(" — ", T.title, T.artist) end

local function clear()
  if art.task then art.task:cancel() end
  if art.file then os.remove(art.file) end
  art = {}
end

local function load(t, a)
  local file = _zwei_native.fs_temp(os.getenv("TMPDIR") or "/tmp")
  if not file then return end
  local _ <close> = setmetatable({}, {
    __close = function()
      if a.file ~= file then os.remove(file) end
    end,
  })
  local ok
  if t.app == "Spotify" then
    local url = zwei.auto.tell("com.spotify.client", "artwork url of current track", { timeout = 4 })
    if url and url:match("^https://") then
      local r = zwei.http.get(url, { output = file, timeout = 8 })
      ok = r and r.ok
    end
  else
    ok = zwei.auto.osa(
      [[on run argv
tell application id "com.apple.Music" to set d to raw data of artwork 1 of current track
set f to open for access POSIX file (item 1 of argv) with write permission
try
  write d to f
on error
  close access f
  return "failed"
end try
close access f
return "ok"
end run]],
      { args = { file }, timeout = 4 }
    ) == "ok"
  end
  if ok and art == a and panel then
    a.file = file
    panel:redraw()
  end
end

local function update()
  if not panel then return end
  local key = playing() and zwei.str.join("\31", T.app, T.title, T.artist, T.album)
  if key ~= art.key then clear() end
  if key and zwei.opt.nowplaying.art and (not art.key or (not art.file and zwei.time.now() >= art.retry)) then
    art.key, art.retry = key, zwei.time.now() + 30
    art.task = zwei.go(load, T, art)
  end
  if panel.timer then
    panel.timer:stop()
    panel.timer = nil
  end
  if T.playing and T.pos and T.len and T.len > 0 then
    panel.timer = zwei.timer.every(1, function()
      if panel then panel:redraw() end
    end)
  end
  panel:redraw()
end

local function sync(t)
  if not zwei.opt.bar.nowplaying then return end
  if t and not media._observe(t) then return end
  version = version + 1
  local seq = version
  if not t or not t.playing or not t.title or t.title == "" then
    local fresh, err = media.now()
    if seq ~= version or not zwei.opt.bar.nowplaying then return end
    if err and not t then return end
    t = fresh or (t and t.state == "paused" and t) or {}
  end
  T = t
  T.at = zwei.time.now()
  zwei.bar.update("nowplaying")
  update()
end

local function control(fn, app)
  return function()
    local ok, err = fn(app)
    if not ok then zwei.fail(err) end
    sync()
  end
end

local function controls()
  return ui.row {
    gap = 8,
    align = "center",
    ui.button { "", icon = "symbol:backward.fill", style = "glass", on = control(media.prev, T.app) },
    ui.button {
      "",
      icon = T.playing and "symbol:pause.fill" or "symbol:play.fill",
      style = "glass",
      on = control(T.playing and media.pause or media.play, T.app),
    },
    ui.button { "", icon = "symbol:forward.fill", style = "glass", on = control(media.next, T.app) },
  }
end

local Panel = { size = { 320, nil } }
function Panel:load()
  panel = self
  update()
  zwei.go(sync)
end
function Panel:close()
  if self.timer then
    self.timer:stop()
    self.timer = nil
  end
  if panel == self then
    panel = nil
    clear()
  end
end
function Panel:ui()
  if not playing() then return ui.col { pad = 18, ui.text { "Nothing playing", color = "dim" } } end
  local pos = (T.pos or 0) + (T.playing and zwei.time.now() - T.at or 0)
  local cover = art.file
  local seek = T.len and T.len > 0 and T.pos
  return ui.col {
    pad = 16,
    gap = 12,
    align = "fill",
    ui.row {
      gap = 14,
      align = "center",
      ui.canvas {
        w = 88,
        h = 88,
        draw = function(w, h)
          if cover then return gfx.image(cover, 0, 0, w, h, { r = 10 }) end
          gfx.color("text", 0.08)
          gfx.rect("fill", 0, 0, w, h, 10)
          gfx.color("dim")
          gfx.symbol("music.note", w / 2, h / 2, 34)
        end,
      },
      ui.col {
        gap = 3,
        grow = true,
        ui.text { T.title, style = "headline", lines = 2 },
        ui.text { T.artist or "", color = "dim" },
        ui.text { T.album or "", color = "faint", lines = 1 },
        ui.text { T.app, color = "dim", style = "caption" },
      },
    },
    seek and ui.progress { math.min(1, pos / T.len) } or false,
    seek and ui.text {
      zwei.time.fmt(math.min(pos, T.len), "clock") .. " / " .. zwei.time.fmt(T.len, "clock"),
      color = "dim",
      style = "caption",
    } or false,
    controls(),
  }
end

local function draw(w, h, it)
  local s = it.s
  if not s.text then return end
  gfx.color("text")
  gfx.symbol(s.playing and "music.note" or "pause.fill", 8, h / 2, 13)
  gfx.font(13)
  gfx.clip(18, 0, w - 18, h)
  local x = 19
  if not s.every then return gfx.text(s.text, x, h / 2, { valign = "middle" }) end
  if it.pass ~= s.rev then
    it.pass, it.t0 = s.rev, it.t
  end
  local e = it.t - it.t0 - 1.5
  local span = s.tw + 36
  local off = math.max(0, math.min(span, e * 28))
  gfx.text(s.text, x - off, h / 2, { valign = "middle" })
  gfx.text(s.text, x - off + span, h / 2, { valign = "middle" })
  return off < span
end

return {
  options = {
    { "width", 160, key = "nowplaying.width", min = 60, max = 400, title = "Maximum Width", unit = "pt" },
    { "marquee", true, key = "nowplaying.marquee", title = "Scroll Long Titles" },
    {
      "art",
      true,
      key = "nowplaying.art",
      title = "Show Album Artwork",
      description = "Loads Spotify covers when you open the panel.",
    },
    { "nowplaying", false, key = "bar.nowplaying", title = "Now Playing", type = "bool", group = "Items", order = 10 },
  },
  bar = {
    id = "nowplaying",
    name = "Now Playing",
    order = 10,
    default = false,
    draw = draw,
    panel = Panel,
    opts = { "nowplaying" },
    state = function()
      if not playing() then return { hidden = true } end
      local text, o = line(), zwei.opt.nowplaying
      local tw = math.ceil(gfx.measure(text, nil, { 13 }))
      local scroll = T.playing and tw > o.width - 19 and o.marquee
      return {
        text = text,
        tw = tw,
        playing = T.playing,
        w = math.min(o.width, tw + 21),
        tooltip = text,
        every = scroll and 12 or nil,
        rev = scroll and (text .. os.time() // 12) or nil,
      }
    end,
    menu = function()
      if not playing() then return { { header = "Nothing Playing" } } end
      local app, label = T.app, line()
      return {
        { header = app },
        { T.title, detail = T.artist, icon = "symbol:music.note", run = function() zwei.clip.copy(label) end },
        "-",
        {
          T.playing and "Pause" or "Play",
          icon = T.playing and "symbol:pause.fill" or "symbol:play.fill",
          run = control(T.playing and media.pause or media.play, app),
        },
        { "Next Track", icon = "symbol:forward.fill", run = control(media.next, app) },
        { "Previous Track", icon = "symbol:backward.fill", run = control(media.prev, app) },
        "-",
        { "Copy Track", icon = "symbol:doc.on.doc", run = function() zwei.clip.copy(label) end },
        { "Open " .. app, run = function() zwei.app.open(app) end },
      }
    end,
  },
  setup = function()
    local off
    local function refresh()
      version = version + 1
      T = {}
      clear()
      if off then
        off()
        off = nil
      end
      if zwei.opt.bar.nowplaying then
        off = zwei.on("media.change", sync)
        zwei.bar.update("nowplaying")
        zwei.go(sync)
      end
    end
    zwei.option.watch("bar.nowplaying", refresh)
    zwei.option.watch("media.player", refresh)
    zwei.option.watch("nowplaying.art", function()
      clear()
      update()
    end)
    refresh()
  end,
}
