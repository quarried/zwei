local values <const> = require "zwei.flow.values"

return function(register)
  register("notify", {
    title = "Notification",
    icon = "bell",
    group = "Output",
    ports = { "out", "click" },
    dynamic = "actions",
    keywords = "alert banner notification center actions buttons",
    summary = "Posts a notification; click and each action button continue separately",
    fields = {
      { "text", "{input}" },
      { "title", "", key = "title" },
      { "subtitle", "", key = "subtitle" },
      { "sound", false, key = "sound" },
      { "actions", {}, key = "actions", type = "list" },
    },
    run = function(input, cfg, ctx)
      local activation = rawget(ctx.flow, "activation")
      local function clicked(action)
        if activation ~= rawget(ctx.flow, "activation") then return end
        local path = rawget(ctx.flow, "path")
        if path and zwei.fs.read(path) ~= ctx.flow.source then return end
        ctx:_resume(action or "click", input)
      end
      local wired = ctx:has("click")
      for _, action in ipairs(cfg.actions or {}) do
        wired = wired or ctx:has(action)
      end
      zwei.notify {
        title = ctx.text((cfg.title or "") ~= "" and cfg.title or ctx.flow.meta.name or "Zwei"),
        body = ctx.text(cfg[1] or "{input}"),
        subtitle = (cfg.subtitle or "") ~= "" and ctx.text(cfg.subtitle) or nil,
        sound = cfg.sound and "default" or nil,
        actions = cfg.actions and #cfg.actions > 0 and cfg.actions or nil,
        click = wired and clicked or nil,
      }
      return input, "out"
    end,
  })
  register("toast", {
    title = "Toast",
    icon = "text.bubble",
    group = "Output",
    keywords = "hud message popup",
    summary = "A short message on screen",
    fields = { { "text", "{input}" } },
    run = values.pass(function(_, cfg, ctx) zwei.toast(ctx.text(cfg[1] or "{input}")) end),
  })
  register("largetype", {
    title = "Large Type",
    icon = "textformat.size",
    group = "Output",
    keywords = "big text display fullscreen",
    summary = "Shows text in huge letters",
    fields = { { "text", "{input}" } },
    run = values.pass(function(_, cfg, ctx) zwei.largetype(ctx.text(cfg[1] or "{input}")) end),
  })
  register("copy", {
    title = "Copy",
    icon = "doc.on.doc",
    group = "Output",
    keywords = "clipboard pasteboard set image files",
    summary = "Puts text, files or an image on the clipboard",
    fields = { { "text", "{input}" }, { "as", "text", key = "as", choices = { "text", "files", "image" } } },
    presets = {
      {
        title = "Copy Image",
        icon = "photo",
        args = { "{input}", { key = "as", value = "image" } },
        keywords = "picture png",
      },
      { title = "Copy Files", icon = "doc.on.doc", args = { "{input}", { key = "as", value = "files" } } },
    },
    run = values.pass(function(_, cfg, ctx)
      local text, v = cfg[1] or "{input}", nil
      if cfg.as == "files" then
        v = { files = values.paths(ctx.value(text)) }
      elseif cfg.as == "image" then
        v = { image = zwei.path.expand(values.show(values.one(ctx.value(text)))) }
      else
        v = ctx.text(text)
      end
      assert(zwei.clip.set(v, ctx:_clip_options()), "Could not copy to the clipboard")
    end),
  })
  register("show", {
    title = "Show Results",
    icon = "list.bullet.rectangle",
    group = "Output",
    keywords = "list display launcher view",
    summary = "Lists the results in the launcher; choosing one copies it",
    fields = { { "title", "Results" } },
    run = values.pass(function(input, cfg, ctx)
      local items, opts = {}, ctx:_clip_options()
      for i, v in ipairs(values.list(type(input) == "string" and zwei.str.lines(input) or input)) do
        local s = type(v) == "table" and (v.title or v.name or zwei.json.encode(v)) or tostring(v)
        items[i] = { title = s, text = not opts and s or nil, run = function() zwei.clip.set(s, opts) end }
      end
      zwei.push { title = ctx.text(cfg[1] or "Results"), items = items }
      zwei.show()
    end),
  })
  register("say", {
    title = "Speak",
    icon = "waveform",
    group = "Output",
    keywords = "voice tts say read aloud",
    summary = "Reads text aloud",
    fields = { { "text", "{input}" }, { "voice", "", key = "voice", suggest = "voices" } },
    run = values.pass(
      function(_, cfg, ctx)
        zwei.audio.say(ctx.text(cfg[1] or "{input}"), { voice = (cfg.voice or "") ~= "" and cfg.voice or nil })
      end
    ),
  })
  register("sound", {
    title = "Play Sound",
    icon = "speaker.wave.2",
    group = "Output",
    keywords = "beep chime alert audio",
    summary = "Plays a system sound",
    fields = { { "sound", "Glass", type = "sound", suggest = "sounds" } },
    run = values.pass(function(_, cfg) zwei.audio.play(cfg[1]) end),
  })
  register("menubar", {
    title = "Menu Bar Title",
    icon = "menubar.rectangle",
    group = "Output",
    keywords = "status item live indicator",
    summary = "Shows text in the menu bar, updated on every run",
    fields = { { "text", "{input}" }, { "icon", "", key = "icon", type = "symbol" } },
    run = values.pass(function(_, cfg, ctx)
      local n = ctx.node
      local m = rawget(n, "_menu")
      local title = ctx.text(cfg[1] or "{input}")
      local icon = (cfg.icon or "") ~= "" and cfg.icon or nil
      if m then
        m:set { title = title, icon = icon }
      else
        local f = ctx.flow
        m = zwei.menu.add {
          title = title,
          icon = icon,
          tooltip = f.meta.name,
          items = {
            { "Run Again", icon = "symbol:play", run = function() f:_run() end },
            {
              "Hide",
              icon = "symbol:eye.slash",
              run = function()
                m:remove()
                rawset(n, "_menu", nil)
              end,
            },
          },
        }
        rawset(n, "_menu", m)
      end
    end),
    cleanup = function(n)
      local m = rawget(n, "_menu")
      if m then
        rawset(n, "_menu", nil)
        m:remove()
      end
    end,
  })
  register("quicklook", {
    title = "Quick Look",
    icon = "eye",
    group = "Output",
    keywords = "preview file",
    summary = "Previews the input file",
    run = values.pass(function(input) zwei.quicklook(values.show(values.one(input))) end),
  })
  register("emit", {
    title = "Send Event",
    icon = "dot.radiowaves.right",
    group = "Output",
    keywords = "broadcast signal trigger",
    summary = "Sends an event that Event triggers and packages can listen for",
    fields = { { "event", "my.event" } },
    run = values.pass(function(input, cfg) zwei.emit(cfg[1], input) end),
  })
  register("log", {
    title = "Log",
    icon = "text.alignleft",
    group = "Output",
    keywords = "debug print console",
    summary = "Writes to the Zwei log",
    fields = { { "text", "{input}" } },
    run = values.pass(function(_, cfg, ctx) zwei.log(ctx.text(cfg[1] or "{input}")) end),
  })
end
