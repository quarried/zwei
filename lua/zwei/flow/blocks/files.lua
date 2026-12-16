local N <const> = _zwei_native
local expand <const> = require("zwei.flow.expression").expand
local values <const> = require "zwei.flow.values"

return function(register)
  local function target(input, cfg, ctx)
    local v = cfg[1]
    if v ~= nil and v ~= "" then return zwei.path.expand(ctx.text(v)) end
    return zwei.path.expand(values.show(values.one(input)))
  end

  register("read", {
    title = "Read File",
    icon = "doc.text",
    group = "Files",
    keywords = "open contents load text",
    summary = "The contents of a file",
    fields = { { "path", "", type = "path", hint = "the input when empty" } },
    run = function(input, cfg, ctx) return assert(zwei.fs.read(target(input, cfg, ctx))) end,
  })
  register("write", {
    title = "Write File",
    icon = "square.and.arrow.down",
    group = "Files",
    keywords = "save output create append",
    summary = "Saves the input to a file",
    fields = { { "path", "~/Desktop/out.txt", type = "path" }, { "append", false, key = "append" } },
    presets = {
      {
        title = "Append to File",
        icon = "text.append",
        args = { "~/Desktop/log.txt", { key = "append", value = true } },
        keywords = "log add line",
      },
    },
    run = function(input, cfg, ctx)
      local p = zwei.path.expand(ctx.text(cfg[1]))
      local s = values.show(input)
      if cfg.append and s:sub(-1) ~= "\n" then s = s .. "\n" end
      assert(zwei.fs.write(p, s, { append = cfg.append }))
      return input, "out"
    end,
  })
  register("ls", {
    title = "List Folder",
    icon = "folder",
    group = "Files",
    keywords = "directory contents files ls",
    summary = "Paths in a folder",
    fields = {
      { "path", "~/Downloads", type = "folder" },
      { "sort", "name", key = "sort", choices = { "name", "newest", "oldest", "largest" } },
      { "hidden", false, key = "hidden" },
    },
    run = function(input, cfg, ctx)
      local entries, err = zwei.fs.list(target(input, cfg, ctx), { hidden = cfg.hidden })
      if err then error(err, 0) end
      local mode = cfg.sort or "name"
      if mode ~= "name" then
        for i, e in ipairs(entries) do
          values.yield_round(i)
          e.stat = zwei.fs.stat(e.path) or { mtime = 0, size = 0 }
        end
        table.sort(entries, function(a, b)
          if mode == "newest" then return a.stat.mtime > b.stat.mtime end
          if mode == "oldest" then return a.stat.mtime < b.stat.mtime end
          return a.stat.size > b.stat.size
        end)
      else
        for _, e in ipairs(entries) do
          e.key = e.name:lower()
        end
        table.sort(entries, function(a, b) return a.key < b.key end)
      end
      return zwei.tbl.map(entries, function(e) return e.path end)
    end,
  })
  register("glob", {
    title = "Match Files",
    icon = "doc.on.doc",
    group = "Files",
    keywords = "glob wildcard pattern find *.png",
    summary = "Paths matching a wildcard pattern",
    fields = { { "pattern", "~/Downloads/*.png", type = "path" } },
    run = function(_, cfg, ctx) return zwei.fs.glob(zwei.path.expand(ctx.text(cfg[1]))) end,
  })
  register("spotlight", {
    title = "Find Files",
    icon = "magnifyingglass.circle",
    group = "Files",
    keywords = "spotlight search mdfind name",
    summary = "Spotlight search by name",
    fields = {
      { "name", "{input}" },
      { "within", "", key = "within", type = "folder" },
      { "limit", 50, key = "limit", type = "number" },
    },
    run = function(_, cfg, ctx)
      local hits, err = zwei.fs.search {
        name = ctx.text(cfg[1] or "{input}"),
        within = (cfg.within or "") ~= "" and { cfg.within } or nil,
        limit = tonumber(cfg.limit),
      }
      if err then error(err, 0) end
      return hits
    end,
  })

  local function relocate(input, cfg, ctx, moving)
    local out = assert(N.fs_relocate(values.paths(input), ctx.text(cfg[1]), moving))
    return type(input) == "table" and out or out[1]
  end

  register("move", {
    title = "Move Files",
    icon = "folder.badge.minus",
    group = "Files",
    keywords = "mv relocate organize",
    summary = "Moves the input paths into a folder (or to a path)",
    fields = { { "to", "~/Documents", type = "folder" } },
    run = function(input, cfg, ctx) return relocate(input, cfg, ctx, true) end,
  })
  register("copyfile", {
    title = "Copy Files",
    icon = "plus.rectangle.on.folder",
    group = "Files",
    keywords = "cp duplicate backup",
    summary = "Copies the input paths into a folder (or to a path)",
    fields = { { "to", "~/Documents", type = "folder" } },
    run = function(input, cfg, ctx) return relocate(input, cfg, ctx, false) end,
  })
  register("rename", {
    title = "Rename Files",
    icon = "pencil",
    group = "Files",
    keywords = "rename batch name extension",
    summary = "Renames in place with {name}, {stem}, {ext}, {index} and {date}",
    fields = { { "name", "{stem}-{date}.{ext}" } },
    run = function(input, cfg, ctx)
      local files, out, seen, sources = values.paths(input), {}, {}, {}
      for i, p in ipairs(files) do
        assert(N.fs_target(p, true))
        local parts = { name = zwei.path.base(p), stem = zwei.path.stem(p), ext = zwei.path.ext(p) or "", index = i }
        local name = expand(cfg[1], p, ctx, parts)
        if name == "" or name == "." or name == ".." or name:find("/", 1, true) then
          error(("Rename Files: “%s” is not a file name. Use a name without “/”."):format(name), 0)
        end
        local to = zwei.path.join(zwei.path.dir(p), name)
        assert(N.fs_target(to))
        if sources[p] then error("Rename Files: repeated input " .. p, 0) end
        sources[p] = true
        if not zwei.fs.exists(p) then error("Rename Files: missing " .. p, 0) end
        if seen[to] or (to ~= p and zwei.fs.exists(to)) then
          error(("Rename Files: %s already exists. Add {index} to the name."):format(name), 0)
        end
        seen[to], out[i] = true, to
      end
      local count = 0
      for i, p in ipairs(files) do
        if out[i] ~= p then
          local ok, err = N.fs_move_exclusive(p, out[i])
          if not ok then error(("Rename Files: %d renamed before %s failed (%s)"):format(count, p, err), 0) end
          count = count + 1
        end
      end
      return type(input) == "table" and out or out[1]
    end,
  })
  register("trash", {
    title = "Move to Trash",
    icon = "trash",
    group = "Files",
    keywords = "delete remove bin",
    summary = "Moves the input paths to the Trash",
    run = function(input)
      local files = values.paths(input)
      for _, p in ipairs(files) do
        assert(N.fs_target(p, true))
      end
      for _, p in ipairs(files) do
        assert(zwei.fs.trash(p))
      end
      return input, "out"
    end,
  })
  register("stat", {
    title = "File Info",
    icon = "info.circle",
    group = "Files",
    keywords = "stat size date modified metadata",
    summary = "{path, name, ext, size, dir, mtime}",
    run = function(input)
      local function info(p)
        local s = zwei.fs.stat(p)
        if not s then return nil end
        return {
          path = p,
          name = zwei.path.base(p),
          ext = zwei.path.ext(p) or "",
          size = s.size,
          dir = s.dir,
          mtime = s.mtime,
        }
      end
      if type(input) == "table" then
        local out = {}
        for i, p in ipairs(values.paths(input)) do
          values.yield_round(i)
          out[#out + 1] = info(p)
        end
        return out
      end
      return info(zwei.path.expand(values.show(input)))
    end,
  })
  register("exists", {
    title = "File Exists",
    icon = "questionmark.folder",
    group = "Files",
    ports = { "out", "no" },
    labels = { out = "yes", no = "no" },
    keywords = "check present missing",
    summary = "Checks a path exists",
    fields = { { "path", "", type = "path", hint = "the input when empty" } },
    run = function(input, cfg, ctx) return input, zwei.fs.exists(target(input, cfg, ctx)) and "out" or "no" end,
  })
  register("tmpfile", {
    title = "Temporary File",
    icon = "doc.badge.clock",
    group = "Files",
    keywords = "temp scratch tmp",
    summary = "A new temporary file holding the input",
    fields = { { "ext", "txt" } },
    run = function(input, cfg)
      local p =
        zwei.fs.tmp("zwei-" .. os.time() .. "-" .. math.random(1e6) .. ((cfg[1] or "") ~= "" and ("." .. cfg[1]) or ""))
      assert(zwei.fs.write(p, input ~= nil and values.show(input) or ""))
      return p
    end,
  })
  register("mkdir", {
    title = "New Folder",
    icon = "folder.badge.plus",
    group = "Files",
    keywords = "create directory mkdir",
    summary = "Creates a folder (and its parents)",
    fields = { { "path", "~/Desktop/New Folder", type = "folder" } },
    run = function(_, cfg, ctx)
      local p = zwei.path.expand(ctx.text(cfg[1]))
      assert(zwei.fs.mkdir(p))
      return p
    end,
  })
  register("path", {
    title = "Path Part",
    icon = "point.topleft.down.to.point.bottomright.curvepath",
    group = "Files",
    keywords = "dirname basename extension stem folder name",
    summary = "Folder, name, stem, extension, full or short form",
    fields = { { "part", "name", choices = { "folder", "name", "stem", "ext", "full", "short" } } },
    run = function(input, cfg)
      local fn = ({
        folder = zwei.path.dir,
        name = zwei.path.base,
        stem = zwei.path.stem,
        ext = function(p) return zwei.path.ext(p) or "" end,
        full = zwei.path.expand,
        short = zwei.path.short,
      })[cfg[1] or "name"]
      if type(input) == "table" then
        return zwei.tbl.map(input, function(p) return fn(tostring(p)) end)
      end
      return fn(values.show(input))
    end,
  })
  register("reveal", {
    title = "Reveal in Finder",
    icon = "folder",
    group = "Files",
    keywords = "show finder locate",
    summary = "Shows the input path in Finder",
    run = values.pass(
      function(input) zwei.open(zwei.path.expand(values.show(values.one(input))), { reveal = true }) end
    ),
  })
end
