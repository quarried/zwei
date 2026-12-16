local values <const> = require "zwei.flow.values"

return function(register)
  register("selection", {
    title = "Selection",
    icon = "selection.pin.in.out",
    group = "Input",
    keywords = "selected text finder files",
    summary = "The selected text, files or URL in the front app",
    ports = { "out", "no" },
    labels = { out = "selection", no = "empty" },
    run = function(_, _, ctx)
      local p = zwei.selection()
      if p then
        if p.files and #p.files > 0 then return p.files end
        if p.text and p.text ~= "" then return p.text end
        if p.url and p.url ~= "" then return p.url end
      end
      if ctx:has("no") then return nil, "no" end
    end,
  })
  register("clipboard", {
    title = "Clipboard",
    icon = "doc.on.clipboard",
    group = "Input",
    keywords = "paste pasteboard image files",
    summary = "What's on the clipboard: text, HTML, URL, files or an image path",
    fields = { { "as", "text", key = "as", choices = { "text", "html", "url", "files", "image" } } },
    presets = {
      {
        title = "Clipboard Image",
        icon = "photo.on.rectangle",
        args = { { key = "as", value = "image" } },
        keywords = "picture png",
      },
      {
        title = "Clipboard Files",
        icon = "doc.on.doc",
        args = { { key = "as", value = "files" } },
        keywords = "finder",
      },
    },
    run = function(_, cfg, ctx)
      local kind = cfg.as or "text"
      local v = zwei.clip.get(kind)
      if v and (zwei.clip.protected() or (kind ~= "image" and kind ~= "files" and not zwei.clip.safe_text())) then
        ctx:_conceal()
      end
      return v
    end,
  })
  register("cliphistory", {
    title = "Clipboard History",
    icon = "clock.arrow.circlepath",
    group = "Input",
    keywords = "recent copies pasteboard",
    summary = "Recently copied texts, newest first",
    fields = { { "limit", 10, type = "number" } },
    run = function(_, cfg)
      local out = {}
      for _, e in ipairs(zwei.store("clipboard").items or {}) do
        if #out >= (tonumber(cfg[1]) or 10) then break end
        out[#out + 1] = e.text
      end
      return out
    end,
  })
  register("ask", {
    title = "Ask",
    icon = "questionmark.bubble",
    group = "Input",
    keywords = "prompt input text question",
    summary = "Asks for a line of text",
    fields = { { "prompt", "Text" }, { "default", "", key = "default" }, { "secret", false, key = "secret" } },
    run = function(_, cfg, ctx)
      return zwei.ask(
        ctx.text(cfg[1] or "Text"),
        { default = cfg.default and ctx.text(cfg.default), secret = cfg.secret }
      )
    end,
  })
  register("pick", {
    title = "Choose from List",
    icon = "list.bullet",
    group = "Input",
    keywords = "pick select menu options multiple",
    summary = "Lets you choose one item, or several with Multi",
    fields = {
      { "title", "Choose" },
      { "items", {}, key = "items", type = "list", hint = "uses the input when empty" },
      { "multi", false, key = "multi" },
    },
    run = function(input, cfg, ctx)
      local items, src = {}, (cfg.items and #cfg.items > 0) and cfg.items or values.list(input)
      for i, v in ipairs(src) do
        items[i] = {
          title = type(v) == "table" and (v.title or v.name or zwei.json.encode(v)) or ctx.text(tostring(v)),
          value = v,
        }
      end
      if cfg.multi then
        local chosen = zwei.pick(items, { title = ctx.text(cfg[1] or "Choose"), multi = true })
        if not chosen or #chosen == 0 then return nil end
        return zwei.tbl.map(chosen, function(it) return it.value end)
      end
      local it = zwei.pick(items, { title = ctx.text(cfg[1] or "Choose") })
      return it and it.value
    end,
  })
  register("confirm", {
    title = "Confirm",
    icon = "checkmark.circle",
    group = "Input",
    ports = { "out", "no" },
    labels = { out = "yes", no = "no" },
    keywords = "yes no question dialog",
    summary = "Asks yes or no",
    fields = { { "text", "Continue?" } },
    run = function(input, cfg, ctx)
      if zwei.confirm(ctx.text(cfg[1] or "Continue?")) then return input, "out" end
      return input, "no"
    end,
  })
  register("form", {
    title = "Form",
    icon = "list.bullet.rectangle",
    group = "Input",
    keywords = "dialog fields several inputs",
    summary = "Asks for several values at once; outputs a table keyed by label. Write `Label: a, b` for choices, `Label: bool`",
    fields = { { "title", "Details" }, { "fields", { "Name", "Notes" }, key = "fields", type = "list" } },
    run = function(_, cfg, ctx)
      local fields = {}
      for i, f in ipairs(cfg.fields or {}) do
        if type(f) == "table" then
          fields[i] = f
        else
          local label, rest = tostring(f):match("^([^:]+):%s*(.*)$")
          if label and rest:find(",") then
            fields[i] = { label, choices = zwei.str.split(rest, "%s*,%s*", false) }
          elseif label and (rest == "bool" or rest == "number") then
            fields[i] = { label, type = rest }
          else
            fields[i] = { label or tostring(f), rest }
          end
        end
      end
      return zwei.form(fields, { title = ctx.text(cfg[1] or "Details") })
    end,
  })
  register("designer_form", {
    title = "Designed Form",
    icon = "list.bullet.rectangle",
    group = "Input",
    ports = { "out", "no" },
    labels = { out = "submit", no = "cancel" },
    keywords = "form designer stage panel layout inputs",
    summary = "Opens the workflow’s designed form and returns its bound values",
    run = function(input, cfg, ctx)
      local result <const> = zwei.designer._run(cfg.design, rawget(ctx.flow, "source"))
      if result then return result end
      return input, "no"
    end,
  })
  register("choosefile", {
    title = "Choose File",
    icon = "doc.badge.plus",
    group = "Input",
    keywords = "open panel pick folder browse",
    summary = "Asks for a file or folder in the open panel",
    fields = {
      { "prompt", "" },
      { "folder", false, key = "folder" },
      { "multiple", false, key = "multiple" },
      { "types", {}, key = "types", type = "list", hint = "extensions, e.g. png" },
    },
    presets = {
      {
        title = "Choose Folder",
        icon = "folder.badge.plus",
        group = "Files",
        args = { "", { key = "folder", value = true } },
      },
    },
    run = function(_, cfg, ctx)
      return zwei.fs.choose {
        prompt = (cfg[1] or "") ~= "" and ctx.text(cfg[1]) or nil,
        folder = cfg.folder,
        multiple = cfg.multiple,
        types = cfg.types,
      }
    end,
  })
end
