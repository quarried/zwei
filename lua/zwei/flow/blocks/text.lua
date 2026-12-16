local values <const> = require "zwei.flow.values"

return function(register)
  register("text", {
    title = "Text",
    icon = "text.cursor",
    group = "Text",
    keywords = "template format string compose write",
    summary = "Text with {input}, {var.name}, {input.field|url} and more filled in",
    fields = { { "text", "{input}", type = "text" } },
    run = function(_, cfg, ctx) return ctx.text(cfg[1] or "{input}") end,
  })
  register("format", {
    title = "Format",
    icon = "textformat.123",
    group = "Text",
    keywords = "printf sprintf pad decimals",
    summary = "string.format with the input as arguments",
    fields = { { "pattern", "%s" } },
    run = function(input, cfg) return string.format(cfg[1] or "%s", table.unpack(values.list(input))) end,
  })
  register("match", {
    title = "Match Pattern",
    icon = "text.viewfinder",
    group = "Text",
    ports = { "out", "no" },
    labels = { out = "match", no = "none" },
    keywords = "regex pattern capture extract find lua",
    summary = "Captures from a Lua pattern; All returns every match",
    fields = { { "pattern", "(%d+)" }, { "all", false, key = "all" } },
    run = function(input, cfg, ctx)
      local s, pat = values.show(input), ctx.text(cfg[1] or "(%d+)")
      if cfg.all then
        local out = {}
        local capture = s:gmatch(pat)
        while true do
          local captures <const> = { capture() }
          if #captures == 0 then break end
          out[#out + 1] = #captures == 1 and captures[1] or captures
        end
        if #out == 0 then return input, "no" end
        return out
      end
      local caps = table.pack(s:match(pat))
      if caps.n == 0 or caps[1] == nil then return input, "no" end
      if caps.n == 1 then return caps[1] end
      return { table.unpack(caps, 1, caps.n) }
    end,
  })
  register("replace", {
    title = "Replace",
    icon = "arrow.left.arrow.right",
    group = "Text",
    keywords = "substitute gsub swap",
    summary = "Replaces a Lua pattern, or plain text with Plain",
    fields = { { "find", "", key = "find" }, { "with", "", key = "with" }, { "plain", false, key = "plain" } },
    run = function(input, cfg)
      local s = values.show(input)
      if (cfg.find or "") == "" then return s end
      if cfg.plain then
        local out, at = {}, 1
        while true do
          local a, b = s:find(cfg.find, at, true)
          if not a then break end
          out[#out + 1] = s:sub(at, a - 1) .. (cfg.with or "")
          at = b + 1
        end
        return table.concat(out) .. s:sub(at)
      end
      return (s:gsub(cfg.find, cfg.with or ""))
    end,
  })
  register("split", {
    title = "Split",
    icon = "scissors",
    group = "Text",
    keywords = "separate divide tokens comma",
    summary = "Splits text into a list",
    fields = { { "separator", "," } },
    run = function(input, cfg) return zwei.str.split(values.show(input), cfg[1] or ",", true) end,
  })
  register("join", {
    title = "Join",
    icon = "link",
    group = "Text",
    keywords = "combine concat glue list to text",
    summary = "Joins a list into text",
    fields = { { "separator", "\n" } },
    run = function(input, cfg)
      local out = {}
      for i, v in ipairs(values.list(input)) do
        out[i] = values.show(v)
      end
      return table.concat(out, cfg[1] or "\n")
    end,
  })
  register("lines", {
    title = "Lines",
    icon = "text.justify.left",
    group = "Text",
    keywords = "split newline rows",
    summary = "Splits text into lines",
    fields = { { "blank", false, key = "blank" }, { "trim", true, key = "trim" } },
    run = function(input, cfg)
      local out = {}
      for _, l in ipairs(zwei.str.lines(values.show(input))) do
        if cfg.trim ~= false then l = zwei.str.trim(l) end
        if cfg.blank or l:find("%S") then out[#out + 1] = l end
      end
      return out
    end,
  })
  register("trim", {
    title = "Trim",
    icon = "arrow.right.and.line.vertical.and.arrow.left",
    group = "Text",
    keywords = "whitespace strip spaces",
    summary = "Removes surrounding whitespace",
    run = function(input)
      if type(input) == "table" then
        return zwei.tbl.map(input, function(v) return zwei.str.trim(values.show(v)) end)
      end
      return zwei.str.trim(values.show(input))
    end,
  })
  register("case", {
    title = "Change Case",
    icon = "textformat",
    group = "Text",
    keywords = "upper lower title camel snake slug kebab",
    summary = "UPPER, lower, Title, Sentence, slug, snake_case, kebab-case, camelCase or PascalCase",
    fields = {
      {
        "case",
        "lower",
        choices = { "upper", "lower", "title", "sentence", "slug", "snake", "kebab", "camel", "pascal" },
      },
    },
    presets = {
      { title = "Uppercase", icon = "textformat.size.larger", args = { "upper" } },
      { title = "Slugify", icon = "link.badge.plus", args = { "slug" }, keywords = "url friendly" },
    },
    run = function(input, cfg) return zwei.str.case(values.show(input), cfg[1] or "lower") end,
  })

  local CODECS <const> = { "url", "base64", "html", "hex", "json" }
  local ENC <const> = {
    url = function(s) return zwei.url.encode(s) end,
    base64 = function(s) return zwei.str.b64(s) end,
    html = function(s) return zwei.str.html(s) end,
    hex = function(s) return zwei.str.hex(s) end,
  }
  local DEC <const> = {
    url = function(s) return zwei.url.decode(s) end,
    base64 = function(s) return zwei.str.unb64(s) end,
    html = function(s) return zwei.str.unhtml(s) end,
    hex = function(s) return zwei.str.unhex(s) end,
  }

  register("encode", {
    title = "Encode",
    icon = "lock.doc",
    group = "Text",
    keywords = "url encode base64 escape html hex percent",
    summary = "URL, Base64, HTML, hex or JSON encoding",
    fields = { { "as", "url", choices = CODECS } },
    presets = {
      { title = "URL Encode", icon = "link", args = { "url" }, keywords = "percent escape" },
      { title = "Base64 Encode", icon = "lock.doc", args = { "base64" } },
    },
    run = function(input, cfg)
      if cfg[1] == "json" then return zwei.json.encode(input) end
      return ENC[cfg[1] or "url"](values.show(input))
    end,
  })
  register("decode", {
    title = "Decode",
    icon = "lock.open",
    group = "Text",
    keywords = "url decode base64 unescape html hex",
    summary = "Undoes URL, Base64, HTML, hex or JSON encoding",
    fields = { { "as", "url", choices = CODECS } },
    presets = {
      { title = "URL Decode", icon = "link", args = { "url" }, keywords = "percent unescape" },
      { title = "Base64 Decode", icon = "lock.open", args = { "base64" } },
    },
    run = function(input, cfg)
      if cfg[1] == "json" then return values.decoded(values.show(input)) end
      return DEC[cfg[1] or "url"](values.show(input))
    end,
  })
  register("hash", {
    title = "Hash",
    icon = "number.square",
    group = "Text",
    keywords = "md5 sha1 sha256 checksum digest",
    summary = "Hex digest of the text",
    fields = { { "algorithm", "sha256", choices = { "md5", "sha1", "sha256", "sha512" } } },
    run = function(input, cfg) return zwei.str.hash(values.show(input), cfg[1]) end,
  })
  register("truncate", {
    title = "Truncate",
    icon = "text.badge.minus",
    group = "Text",
    keywords = "shorten limit ellipsis",
    summary = "Cuts text to a length with …",
    fields = { { "length", 80, type = "number" } },
    run = function(input, cfg) return zwei.str.truncate(values.show(input), tonumber(cfg[1]) or 80) end,
  })
  register("extract", {
    title = "Extract",
    icon = "text.magnifyingglass",
    group = "Text",
    keywords = "find urls links emails numbers hashtags mentions words",
    summary = "Every URL, email, number, hashtag, mention or word",
    fields = { { "what", "urls", choices = { "urls", "emails", "numbers", "hashtags", "mentions", "words" } } },
    presets = {
      { title = "Extract URLs", icon = "link", args = { "urls" } },
      { title = "Extract Emails", icon = "at", args = { "emails" } },
    },
    run = function(input, cfg) return zwei.str.extract(values.show(input), cfg[1]) end,
  })
end
