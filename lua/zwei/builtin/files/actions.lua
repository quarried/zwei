local N <const> = _zwei_native
local F <const> = zwei.files
local fs, path = zwei.fs, zwei.path

local Stage <const> = require "zwei.builtin.files.stage"
local M = {}
local seq = 0

local function done(out, verb)
  if not out then return end
  zwei.toast((verb or "Created") .. " " .. path.base(out), { icon = "file:" .. out })
end

local function native(op, args)
  local r, err = F.native(op, args)
  if not r then error(err, 0) end
  return r
end

local function sibling(p, suffix, e) return fs.free(p, e, suffix) end

local function read(p, max) return (fs.read(p, { max = max or 10 * 1024 * 1024 })) end

local function apps(p)
  local out, counts, list = {}, {}, F.apps(p)
  for _, a in ipairs(list) do
    counts[a.name] = (counts[a.name] or 0) + 1
  end
  for _, a in ipairs(list) do
    local title = a.name .. (a.default and " (default)" or "")
    if counts[a.name] > 1 then title = title .. " · " .. path.short(path.dir(a.path)) end
    out[#out + 1] = {
      title,
      icon = "app:" .. a.path,
      run = function() assert(zwei.app.open(a.path, { files = { p } })) end,
    }
    if a.default and #out == 1 then out[#out + 1] = "-" end
  end
  if #out == 0 then out[1] = { "No Apps", disabled = "No installed app opens this file" } end
  out[#out + 1] = "-"
  out[#out + 1] = {
    "Other…",
    icon = "symbol:ellipsis.circle",
    run = function()
      local chosen = zwei.fs.choose {
        prompt = "Open",
        message = "Choose an app to open " .. path.base(p),
        types = { "app" },
        at = "/Applications",
      }
      if chosen then assert(zwei.app.open(chosen, { files = { p } })) end
    end,
  }
  return out
end

local function compress(p)
  local out = {}
  for _, f in ipairs(F.formats) do
    local item = {
      f.title,
      icon = f.id == "keka" and "bundle:com.aone.keka" or "symbol:doc.zipper",
      run = function() done(F.compress({ p }, f.id)) end,
    }
    if f.needs then
      local ok, why = zwei.has(f.needs)
      if not ok then
        item.disabled, item.run = why, nil
      end
    end
    out[#out + 1] = item
  end
  return out
end

local function check_name(name)
  if name == "." or name == ".." or name:find("[/%z]") then error("Enter a single file name", 0) end
end

local function rename(p)
  local name = zwei.ask(
    "Rename",
    { title = "Rename " .. path.base(p), default = path.base(p), ok = "Rename", icon = "symbol:pencil" }
  )
  name = name and zwei.str.trim(name)
  if not name or name == "" or name == path.base(p) then return end
  check_name(name)
  local dest = path.join(path.dir(p), name)
  local ok, err, occupied = fs.move(p, dest, { exclusive = true })
  if not ok then error(occupied and ("“" .. name .. "” already exists") or err, 0) end
  zwei.toast("Renamed to " .. name, { icon = "file:" .. dest })
end

local function move(p)
  local dir =
    zwei.fs.choose { folder = true, prompt = "Move", message = "Move " .. path.base(p) .. " to…", at = path.dir(p) }
  if not dir then return end
  local dest = path.join(dir, path.base(p))
  local ok, err, occupied = fs.move(p, dest, { exclusive = true })
  if not ok then error(occupied and ("“" .. path.base(p) .. "” already exists there") or err, 0) end
  zwei.toast("Moved to " .. path.short(dir), { icon = "file:" .. dest })
end

local function duplicate(p)
  local stem, e = zwei.path.split(path.base(p))
  local dest = zwei.fs.free(path.join(path.dir(p), stem .. " copy" .. (e and ("." .. e) or "")))
  done(Stage.create(dest, function(tmp) assert(fs.copy(p, tmp, { clone = true })) end))
end

local function trash(p)
  local n = F.trash({ p })
  if n > 0 then
    zwei.toast(
      "Moved "
        .. path.base(p)
        .. " to Trash"
        .. (F.can_untrash() and " · Put Back with “Undo Move to Trash”" or ""),
      { icon = "symbol:trash" }
    )
  end
end

function M.menu(p, dir)
  local t = F.types(p, dir)
  local folder = t.folder and p or path.dir(p)
  local copy = {
    {
      "Copy Path",
      key = "cmd+shift+c",
      icon = "symbol:doc.on.doc",
      run = function() zwei.clip.copy(p, { toast = "path" }) end,
    },
    {
      "Copy File",
      key = "cmd+c",
      icon = "symbol:doc.on.clipboard",
      run = function() zwei.clip.copy({ files = { p } }, { toast = path.base(p) }) end,
    },
    { "Copy Name", key = "cmd+alt+c", icon = "symbol:textformat", run = function() zwei.clip.copy(path.base(p)) end },
    {
      "Copy as Markdown Link",
      icon = "symbol:link",
      run = function() zwei.clip.copy(zwei.str.mdlink(path.base(p), zwei.url.file(p)), { toast = "Markdown link" }) end,
    },
  }
  if t.text and t.file then
    copy[#copy + 1] = {
      "Copy Contents",
      icon = "symbol:text.alignleft",
      run = function()
        local max = 10 << 20
        local s = read(p, max + 1)
        if not s then error("Can't read " .. path.base(p), 0) end
        if #s > max then error("Choose a text file of 10 MB or less", 0) end
        zwei.clip.copy(s, { toast = zwei.str.bytes(#s) })
      end,
    }
  end
  if t.image then
    copy[#copy + 1] = {
      "Copy Image",
      icon = "symbol:photo.on.rectangle",
      run = function() zwei.clip.copy({ image = p }, { toast = "image" }) end,
    }
  end
  local list = {
    {
      "Reveal in Finder",
      key = "cmd+enter",
      icon = "symbol:folder",
      run = function() zwei.open(p, { reveal = true }) end,
    },
    { "Quick Look", key = "cmd+y", icon = "symbol:eye", keep_open = true, run = function() zwei.quicklook(p) end },
    { "Open With", icon = "symbol:arrow.up.forward.app", _menu_only = true, items = function() return apps(p) end },
    {
      "Get Info",
      key = "cmd+i",
      icon = "symbol:info.circle",
      run = function()
        local r = N.host("files.finder", { verb = "info", paths = { p }, ask = true })
        if type(r) == "table" and r.error then
          error(
            r.error == "denied" and "Allow Zwei to control Finder in Privacy & Security › Automation" or r.error,
            0
          )
        end
      end,
    },
    {
      "Share…",
      key = "cmd+shift+s",
      icon = "symbol:square.and.arrow.up",
      keep_open = true,
      run = function() N.host("files.share", { paths = { p } }) end,
    },
    "-",
    { "Copy", icon = "symbol:doc.on.doc", items = copy },
    { "Rename…", key = "cmd+r", icon = "symbol:pencil", run = function() rename(p) end },
    { "Duplicate", key = "cmd+d", icon = "symbol:plus.square.on.square", run = function() duplicate(p) end },
    { "Move to…", icon = "symbol:folder.badge.plus", run = function() move(p) end },
    { "Compress", icon = "symbol:doc.zipper", _menu_only = true, items = function() return compress(p) end },
  }
  local typed = F.typed(p, dir)
  if #typed > 0 then
    list[#list + 1] = "-"
    for _, a in ipairs(typed) do
      list[#list + 1] = a
    end
  end
  list[#list + 1] = "-"
  list[#list + 1] = {
    "Open in Terminal",
    key = "cmd+t",
    icon = "symbol:terminal",
    run = function() zwei.term(nil, { dir = folder }) end,
  }
  list[#list + 1] = {
    "Open in Editor",
    key = "cmd+e",
    icon = "symbol:chevron.left.forwardslash.chevron.right",
    run = function() zwei.edit(p) end,
  }
  local excluded = zwei.tbl.index(zwei.opt.files.skip, p) ~= nil
  list[#list + 1] = {
    excluded and "Remove Search Exclusion" or "Exclude from File Search",
    icon = excluded and "symbol:eye" or "symbol:eye.slash",
    run = function()
      local hidden = zwei.option.toggle("files.skip", p)
      zwei.toast(hidden and "Excluded from File Search" or "Removed search exclusion")
    end,
  }
  list[#list + 1] = "-"
  list[#list + 1] = { "Move to Trash", key = "cmd+delete", icon = "symbol:trash", run = function() trash(p) end }
  return list
end

for _, f in ipairs { { "PNG", "png" }, { "JPEG", "jpeg" }, { "HEIC", "heic" } } do
  F.action {
    "Convert to " .. f[1],
    types = { "image" },
    group = "Image",
    icon = "symbol:photo",
    when = function(p)
      local e = (path.ext(p) or ""):lower()
      return e ~= f[2] and not (f[2] == "jpeg" and e == "jpg")
    end,
    run = function(p) done(native("files.image", { path = p, format = f[2] }).path) end,
  }
end

F.action {
  "Resize…",
  types = { "image" },
  group = "Image",
  icon = "symbol:arrow.up.left.and.arrow.down.right",
  run = function(p)
    local sizes = {}
    for _, n in ipairs { 512, 1024, 1600, 2048, 3840 } do
      sizes[#sizes + 1] = { title = n .. " px", subtitle = "Longest side", value = n }
    end
    local pick = zwei.pick(sizes, { title = "Resize " .. path.base(p), placeholder = "Longest side…" })
    if pick then done(native("files.image", { path = p, max = pick.value }).path) end
  end,
}

F.action {
  "Set as Wallpaper",
  types = { "image" },
  group = "Image",
  icon = "symbol:menubar.dock.rectangle",
  needs = "host",
  run = function(p)
    if not N.host("files.wallpaper", { path = p }) then error("Couldn't set wallpaper on every display", 0) end
    zwei.toast("Wallpaper set")
  end,
}

F.action {
  "Remove Background",
  types = { "image" },
  group = "Image",
  icon = "symbol:person.crop.rectangle",
  needs = { "host", "os:14.0" },
  run = function(p)
    local hud = F.progress("Removing background")
    hud.set(nil, path.base(p))
    local ok, r = pcall(native, "files.cutout", { path = p })
    hud.done()
    if not ok then error(r, 0) end
    done(r.path)
  end,
}

F.action {
  "Combine with…",
  types = { "pdf" },
  group = "PDF",
  icon = "symbol:doc.on.doc",
  needs = "host",
  run = function(p)
    local more = zwei.fs.choose {
      multiple = true,
      prompt = "Combine",
      message = "Choose PDFs or images to append",
      at = path.dir(p),
    }
    if not more then return end
    local list = { p }
    for _, f in ipairs(type(more) == "table" and more or { more }) do
      list[#list + 1] = f
    end
    local r = native("files.pdf", { op = "combine", paths = list, out = sibling(p, " combined", "pdf") })
    done(r.path)
  end,
}

F.action {
  "Extract Pages…",
  types = { "pdf" },
  group = "PDF",
  icon = "symbol:doc.text",
  needs = "host",
  run = function(p)
    local pages = zwei.ask(
      "Pages",
      { title = "Extract pages from " .. path.base(p), placeholder = "Pages, like 1-3, 5", ok = "Extract" }
    )
    if pages and pages ~= "" then done(native("files.pdf", { op = "extract", paths = { p }, pages = pages }).path) end
  end,
}

F.action {
  "Compress",
  types = { "pdf" },
  group = "PDF",
  icon = "symbol:arrow.down.right.and.arrow.up.left",
  needs = "host",
  run = function(p)
    local r = native("files.pdf", { op = "compress", paths = { p } })
    zwei.toast(
      string.format("Saved %s · %d%% smaller", path.base(r.path), math.floor((1 - r.after / r.before) * 100)),
      { icon = "file:" .. r.path }
    )
  end,
}

local function duration(p)
  local probe = zwei.proc.which("ffprobe")
  if not probe then return nil end
  local r = zwei.proc.run(
    { probe, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p },
    { timeout = 5 }
  )
  return tonumber((r.stdout or ""):match("[%d.]+"))
end

local function ffmpeg(p, args, out, title)
  local total = duration(p)
  local argv = { zwei.proc.which("ffmpeg"), "-hide_banner", "-nostats", "-progress", "pipe:1", "-n", "-i", p }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  argv[#argv + 1] = out
  local ok, err = F.run(argv, {
    title = title,
    detail = "ffmpeg",
    parse = function(line)
      local us = line:match("^out_time_us=(%d+)") or line:match("^out_time_ms=(%d+)")
      if us and total and total > 0 then return tonumber(us) / 1e6 / total end
    end,
  })
  if not ok then error(err, 0) end
end

local function export(p, preset, kind, out, title)
  seq = seq + 1
  local id = "export" .. seq
  local hud = F.progress(title, function() N.host("files.export.cancel", { id = id }) end)
  hud.set(nil, "AVFoundation")
  local off = zwei.on("files.export", function(e)
    if e.id == id then hud.set(e.value, "AVFoundation") end
  end)
  local ok, r = pcall(native, "files.export", { id = id, path = p, preset = preset, type = kind, out = out })
  off()
  hud.done()
  if not ok then error(r, 0) end
  return r.path
end

local function convert(spec)
  return function(p)
    local out = sibling(p, spec.suffix or "", spec.ext)
    local title = "Converting " .. path.base(p)
    done(Stage.create(out, function(tmp)
      if zwei.proc.which("ffmpeg") and spec.ff then
        ffmpeg(p, spec.ff, tmp, title)
      elseif spec.af then
        local argv = { "/usr/bin/afconvert" }
        for _, a in ipairs(spec.af) do
          argv[#argv + 1] = a
        end
        argv[#argv + 1], argv[#argv + 2] = p, tmp
        local ok, err = F.run(argv, { title = title, detail = "afconvert" })
        if not ok then error(err, 0) end
      elseif spec.preset then
        export(p, spec.preset, spec.ext, tmp, title)
      else
        error("Needs ffmpeg (brew install ffmpeg)", 0)
      end
    end))
  end
end

local VIDEO <const> = {
  {
    "Convert to MP4 (H.264)",
    ext = "mp4",
    ff = {
      "-c:v",
      "libx264",
      "-preset",
      "medium",
      "-crf",
      "20",
      "-c:a",
      "aac",
      "-b:a",
      "192k",
      "-movflags",
      "+faststart",
    },
    preset = "AVAssetExportPresetHighestQuality",
  },
  {
    "Convert to HEVC",
    ext = "mov",
    suffix = " HEVC",
    ff = { "-c:v", "hevc_videotoolbox", "-q:v", "65", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "192k" },
    preset = "AVAssetExportPresetHEVCHighestQuality",
  },
  {
    "Compress to 1080p",
    ext = "mp4",
    suffix = " 1080p",
    ff = {
      "-vf",
      "scale='min(1920,iw)':-2",
      "-c:v",
      "h264_videotoolbox",
      "-b:v",
      "6M",
      "-c:a",
      "aac",
      "-b:a",
      "160k",
      "-movflags",
      "+faststart",
    },
    preset = "AVAssetExportPreset1920x1080",
  },
  {
    "Compress to 720p",
    ext = "mp4",
    suffix = " 720p",
    ff = {
      "-vf",
      "scale='min(1280,iw)':-2",
      "-c:v",
      "h264_videotoolbox",
      "-b:v",
      "2500k",
      "-c:a",
      "aac",
      "-b:a",
      "128k",
      "-movflags",
      "+faststart",
    },
    preset = "AVAssetExportPreset1280x720",
  },
  {
    "Extract Audio",
    ext = "m4a",
    ff = { "-vn", "-c:a", "aac", "-b:a", "256k" },
    preset = "AVAssetExportPresetAppleM4A",
  },
}
for _, v in ipairs(VIDEO) do
  F.action {
    v[1],
    types = { "video" },
    group = "Video",
    icon = "symbol:film",
    needs = { any = { "cli:ffmpeg", "host" } },
    run = convert(v),
  }
end

local AUDIO <const> = {
  {
    "Convert to M4A (AAC)",
    ext = "m4a",
    af = { "-f", "m4af", "-d", "aac", "-b", "256000" },
    ff = { "-vn", "-c:a", "aac", "-b:a", "256k" },
  },
  {
    "Convert to Apple Lossless",
    ext = "m4a",
    suffix = " lossless",
    af = { "-f", "m4af", "-d", "alac" },
    ff = { "-vn", "-c:a", "alac" },
  },
  { "Convert to WAV", ext = "wav", af = { "-f", "WAVE", "-d", "LEI16" }, ff = { "-vn", "-c:a", "pcm_s16le" } },
  { "Convert to MP3", ext = "mp3", ff = { "-vn", "-c:a", "libmp3lame", "-q:a", "2" }, needs = "cli:ffmpeg" },
}
for _, a in ipairs(AUDIO) do
  F.action {
    a[1],
    types = { "audio" },
    group = "Audio",
    icon = "symbol:waveform",
    needs = a.needs,
    when = function(p) return (path.ext(p) or ""):lower() ~= a.ext or a.suffix ~= nil end,
    run = convert(a),
  }
end

local function minify(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local q = s:find('"', i, true)
    out[#out + 1] = s:sub(i, (q or n + 1) - 1):gsub("%s+", "")
    if not q then break end
    local j = q + 1
    while j <= n do
      local c = s:sub(j, j)
      if c == "\\" then
        j = j + 2
      elseif c == '"' then
        break
      else
        j = j + 1
      end
    end
    out[#out + 1] = s:sub(q, j)
    i = j + 1
  end
  return table.concat(out)
end

local function rewrite(p, pretty)
  local max = 64 * 1024 * 1024
  local s = read(p, max + 1)
  if s and #s > max then error("Choose a JSON file under 64 MB", 0) end
  if not s then error("Can't read " .. path.base(p), 0) end
  local r = zwei.json.format(s)
  if not r then error(path.base(p) .. " isn't valid JSON", 0) end
  r = pretty and r .. "\n" or minify(s)
  if r == s then return zwei.toast("Already " .. (pretty and "formatted" or "minified")) end
  if not zwei.confirm("Replace " .. path.base(p) .. "?", { ok = pretty and "Format" or "Minify" }) then return end
  if read(p, max + 1) ~= s then error("The file changed. Try again.", 0) end
  local ok, err = fs.write(p, r, { atomic = true })
  if not ok then error(err, 0) end
  zwei.toast((pretty and "Formatted " or "Minified ") .. path.base(p), { icon = "file:" .. p })
end

F.action {
  "Format",
  types = { "json" },
  group = "JSON",
  icon = "symbol:text.alignleft",
  run = function(p) rewrite(p, true) end,
}
F.action {
  "Minify",
  types = { "json" },
  group = "JSON",
  icon = "symbol:arrow.right.and.line.vertical.and.arrow.left",
  run = function(p) rewrite(p, false) end,
}

F.action {
  "Open at Line…",
  types = { "code", "text" },
  icon = "symbol:text.line.first.and.arrowtriangle.forward",
  run = function(p)
    local line =
      zwei.ask("Line", { title = "Open " .. path.base(p) .. " at line", placeholder = "Line number", ok = "Open" })
    if line and tonumber(line) then zwei.edit(p, math.floor(tonumber(line))) end
  end,
}

F.action {
  "Show Package Contents",
  types = { "bundle" },
  group = "App",
  icon = "symbol:shippingbox",
  run = function(p) zwei.open(fs.exists(p .. "/Contents") and (p .. "/Contents") or p, { reveal = true }) end,
}

F.action {
  "Uninstall…",
  types = { "app" },
  group = "App",
  icon = "symbol:trash.slash",
  run = function(p)
    if p:match("^/System/") then error("macOS apps can't be removed", 0) end
    if not zwei.confirm("Move " .. path.base(p) .. " to the Trash?", { ok = "Uninstall", danger = true }) then
      return
    end
    for _, a in ipairs(zwei.app.running()) do
      if a.path == p and not a:quit { wait = 5 } then error(a.name .. " didn't quit", 0) end
    end
    F.trash({ p })
    zwei.toast("Uninstalled " .. path.stem(p), { icon = "symbol:trash" })
  end,
}

F.action {
  "Copy Item Names",
  types = { "folder" },
  group = "Folder",
  icon = "symbol:list.bullet",
  run = function(p)
    local names = {}
    for _, e in ipairs(fs.list(p)) do
      names[#names + 1] = e.name
    end
    zwei.clip.copy(table.concat(names, "\n"), { toast = zwei.str.plural(#names, "name") })
  end,
}

function M.create(dir)
  local ask = not dir
  dir = dir or fs.choose { folder = true, prompt = "Choose Folder", message = "Where should the new file go?" }
  if not dir then return end
  local dest = fs.free(path.join(dir, "untitled.txt"))
  if ask then
    local name = zwei.ask(
      "File Name",
      { title = "New Text File", default = path.base(dest), ok = "Create", icon = "symbol:doc.badge.plus" }
    )
    if not name then return end
    name = zwei.str.trim(name)
    if name == "" then zwei.fail("Enter a file name") end
    check_name(name)
    dest = path.join(dir, name)
  end
  Stage.empty(dest)
  if not zwei.open(dest, { reveal = true }) then zwei.toast("Created " .. path.short(dest)) end
end

F.action { "New Text File", types = { "folder" }, group = "Folder", icon = "symbol:doc.badge.plus", run = M.create }

F.action {
  "Install Font",
  types = { "font" },
  group = "Font",
  icon = "symbol:textformat",
  run = function(p)
    local fonts = path.expand("~/Library/Fonts")
    local dest = path.join(fonts, path.base(p))
    if fs.exists(dest) then return zwei.toast(path.base(p) .. " is already installed") end
    fs.mkdir(fonts)
    Stage.create(dest, function(tmp) assert(fs.copy(p, tmp)) end)
    zwei.toast("Installed " .. path.stem(p), { icon = "symbol:textformat" })
  end,
}

F.action {
  "Open in Font Book",
  types = { "font" },
  group = "Font",
  icon = "bundle:com.apple.FontBook",
  run = function(p) assert(zwei.app.open("com.apple.FontBook", { files = { p } })) end,
}

F.action {
  "Mount",
  types = { "dmg" },
  group = "Disk Image",
  icon = "symbol:externaldrive.badge.plus",
  run = function(p)
    local hud <close> = F.progress("Mounting " .. path.base(p))
    hud.set(nil, "hdiutil")
    local out = zwei.proc.sh({ "/usr/bin/hdiutil", "attach", "-plist", p }, { timeout = 120, check = true })
    local mount = out:match("<key>mount%-point</key>%s*<string>([^<]+)</string>")
    if mount then zwei.open(mount) end
    zwei.toast("Mounted " .. path.base(mount or p))
  end,
}

F.action {
  "Verify",
  types = { "dmg" },
  group = "Disk Image",
  icon = "symbol:checkmark.seal",
  run = function(p)
    local ok, err = F.run(
      { "/usr/bin/hdiutil", "verify", p },
      { title = "Verifying " .. path.base(p), detail = "hdiutil" }
    )
    zwei.toast(ok and (path.base(p) .. " is intact") or err, { kind = not ok and "error" or nil })
  end,
}

F.action {
  "Inspect Contents",
  types = { "pkg" },
  group = "Installer",
  icon = "symbol:list.bullet.rectangle",
  run = function(p)
    local out = zwei.proc.sh({ "/usr/sbin/pkgutil", "--payload-files", p }, { timeout = 30, check = true })
    local items = {}
    for line in out:gmatch("[^\n]+") do
      if line ~= "." and #items < 5000 then
        local f = line:gsub("^%./", "/")
        items[#items + 1] = { title = f, icon = "symbol:doc", text = f }
      end
    end
    zwei.push {
      title = path.base(p),
      placeholder = "Search " .. #items .. " installed files",
      icon = "file:" .. p,
      items = items,
    }
    return false
  end,
}

F.action {
  "Check Signature",
  types = { "pkg" },
  group = "Installer",
  icon = "symbol:checkmark.seal",
  run = function(p)
    local r = zwei.proc.run({ "/usr/sbin/pkgutil", "--check-signature", p }, { timeout = 10 })
    local status = (r.stdout or ""):match("Status: ([^\n]+)") or "unknown"
    zwei.toast("Signature: " .. status, { kind = status:find("no signature") and "warn" or nil })
  end,
}

F.action {
  "Expand to Folder",
  types = { "pkg" },
  group = "Installer",
  icon = "symbol:folder",
  run = function(p)
    local dest = zwei.fs.free(path.join(path.dir(p), path.stem(p)))
    local ok, err = F.run({ "/usr/sbin/pkgutil", "--expand-full", p, dest }, { title = "Expanding " .. path.base(p) })
    if not ok then error(err, 0) end
    done(dest)
  end,
}

F.action {
  "Extract",
  types = { "archive" },
  group = "Archive",
  icon = "symbol:arrow.up.bin",
  key = "cmd+shift+x",
  run = function(p)
    local dest, tool = F.extract(p)
    if dest then
      zwei.toast("Extracted " .. path.base(dest) .. (tool and (" with " .. tool) or ""), { icon = "file:" .. dest })
    end
  end,
}

F.action {
  "Extract to…",
  types = { "archive" },
  group = "Archive",
  icon = "symbol:folder",
  run = function(p)
    local dir = zwei.fs.choose {
      folder = true,
      prompt = "Extract",
      message = "Extract " .. path.base(p) .. " to…",
      at = path.dir(p),
    }
    if not dir then return end
    local dest = F.extract(p, { into = dir })
    if dest then zwei.open(dest, { reveal = true }) end
  end,
}

F.action {
  "Browse Contents",
  types = { "archive" },
  group = "Archive",
  icon = "symbol:list.bullet",
  run = function(p)
    local r = zwei.proc.run({ "/usr/bin/bsdtar", "-tf", p }, { timeout = 10 })
    if not r.ok then
      error(
        "Can't read " .. path.base(p) .. ": " .. zwei.str.trim(r.stderr ~= "" and r.stderr or "it may be damaged"),
        0
      )
    end
    local items = {}
    for line in (r.stdout or ""):gmatch("[^\n]+") do
      if #items < 5000 then
        items[#items + 1] = {
          title = line:match("([^/]+/?)$") or line,
          subtitle = line,
          icon = line:sub(-1) == "/" and "symbol:folder" or "type:" .. (line:match("%.(%w+)$") or "txt"),
          text = line,
        }
      end
    end
    zwei.push {
      title = path.base(p),
      placeholder = "Search " .. (#items == 5000 and "the first 5000" or #items) .. " items",
      icon = "file:" .. p,
      items = items,
    }
    return false
  end,
}

zwei.preview.register {
  name = "package.json",
  run = function(p)
    local ok, t = pcall(zwei.json.decode, read(p) or "")
    if not ok or type(t) ~= "table" or not t.name then return nil end
    local meta = {}
    local function add(k, v)
      if v and v ~= "" then meta[#meta + 1] = { k, tostring(v) } end
    end
    add("Version", t.version)
    add("Description", t.description)
    add("License", t.license)
    add("Type", t.type)
    local deps, dev = 0, 0
    for _ in pairs(type(t.dependencies) == "table" and t.dependencies or {}) do
      deps = deps + 1
    end
    for _ in pairs(type(t.devDependencies) == "table" and t.devDependencies or {}) do
      dev = dev + 1
    end
    add("Dependencies", deps .. " · " .. dev .. " dev")
    add("Engines", type(t.engines) == "table" and t.engines.node and ("node " .. t.engines.node) or nil)
    local rows = {}
    for k, v in pairs(type(t.scripts) == "table" and t.scripts or {}) do
      rows[#rows + 1] = { k, tostring(v) }
    end
    table.sort(rows, function(a, b) return a[1] < b[1] end)
    local base = { title = t.name, subtitle = "npm package", icon = "file:" .. p, meta = meta }
    if #rows == 0 then return zwei.preview.text(read(p), "json", base) end
    return zwei.preview.table({ "Script", "Command" }, rows, base)
  end,
}

zwei.preview.register {
  name = "Cargo.toml",
  run = function(p)
    local s = read(p)
    if not s then return nil end
    local section, pkg, deps = nil, {}, {}
    for line in s:gmatch("[^\n]+") do
      local sec = line:match("^%[([^%]]+)%]")
      if sec then
        section = sec
      else
        local k, v = line:match("^([%w_%-]+)%s*=%s*(.+)$")
        if k and section == "package" then pkg[k] = v:match('^"(.-)"') or v end
        if k and section and section:match("dependencies$") then
          deps[#deps + 1] = {
            title = k,
            detail = (
              v:match('^"(.-)"')
              or v:match('version%s*=%s*"(.-)"')
              or (v:match("path") and "local")
              or (v:match("git") and "git")
              or ""
            )
              .. (
                section ~= "dependencies"
                  and ("  · " .. section:gsub("%-?dependencies$", ""):gsub("^target%..*", "target"))
                or ""
              ),
            icon = "symbol:shippingbox",
          }
        end
      end
    end
    if not pkg.name and #deps == 0 then return nil end
    local meta = {}
    for _, k in ipairs { "version", "edition", "description", "license", "rust-version" } do
      if pkg[k] then meta[#meta + 1] = { k:gsub("^%l", string.upper):gsub("%-", " "), pkg[k] } end
    end
    meta[#meta + 1] = { "Dependencies", tostring(#deps) }
    return zwei.preview.list(deps, {
      title = pkg.name or path.base(path.dir(p)),
      subtitle = pkg.name and "Rust crate" or "Cargo workspace",
      icon = "file:" .. p,
      meta = meta,
    })
  end,
}

return M
