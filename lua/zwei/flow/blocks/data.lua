local values <const> = require "zwei.flow.values"

return function(register)
  register("json", {
    title = "JSON",
    icon = "curlybraces",
    group = "Data",
    keywords = "parse decode encode serialize",
    summary = "Parses JSON text, or writes a value as JSON",
    fields = {
      { "mode", "decode", key = "mode", choices = { "decode", "encode" } },
      { "pretty", true, key = "pretty" },
    },
    presets = { { title = "To JSON", icon = "curlybraces.square", args = { { key = "mode", value = "encode" } } } },
    run = function(input, cfg)
      if cfg.mode == "encode" then return zwei.json.encode(input, cfg.pretty ~= false) end
      return values.decoded(values.show(input))
    end,
  })
  register("csv", {
    title = "CSV",
    icon = "tablecells",
    group = "Data",
    keywords = "spreadsheet comma tsv parse rows table",
    summary = "Parses CSV into rows (keyed by the header row), or writes rows as CSV",
    fields = {
      { "mode", "parse", key = "mode", choices = { "parse", "write" } },
      { "header", true, key = "header" },
      { "sep", ",", key = "sep" },
    },
    run = function(input, cfg)
      if cfg.mode == "write" then return zwei.str.tocsv(values.list(input), { sep = cfg.sep }) end
      return zwei.str.csv(values.show(input), { header = cfg.header ~= false, sep = cfg.sep })
    end,
  })
  register("math", {
    title = "Calculate",
    icon = "function",
    group = "Data",
    keywords = "math expression arithmetic formula number",
    summary = "A Lua expression: num * 2, floor(num / 3), #input, vars.total + 1",
    fields = { { "expr", "num * 2", type = "expr" } },
    run = function(_, cfg, ctx) return (ctx:eval(cfg[1] or "num * 2")) end,
  })

  local function grouped(s)
    local sign, int, frac = s:match("^(-?)(%d+)(.*)$")
    if not int then return s end
    return sign .. int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. frac
  end

  local NUMBER <const> = {
    decimal = function(n, d) return grouped(string.format("%." .. d .. "f", n)) end,
    plain = function(n, d) return string.format("%." .. d .. "f", n) end,
    percent = function(n, d) return string.format("%." .. d .. "f%%", n * 100) end,
    currency = function(n, d, sym)
      return (n < 0 and "-" or "") .. sym .. grouped(string.format("%." .. d .. "f", math.abs(n)))
    end,
    bytes = function(n, d)
      local units, i = { "B", "KB", "MB", "GB", "TB", "PB" }, 1
      while math.abs(n) >= 1000 and i < #units do
        n, i = n / 1000, i + 1
      end
      if i == 1 then return string.format("%d B", math.floor(n)) end
      return string.format("%." .. d .. "f %s", n, units[i])
    end,
    duration = function(n) return zwei.time.fmt(n, "long") end,
    ordinal = function(n)
      n = math.floor(n)
      local s = ({ "st", "nd", "rd" })[n % 10]
      if not s or (n % 100 >= 11 and n % 100 <= 13) then s = "th" end
      return n .. s
    end,
  }

  register("number", {
    title = "Format Number",
    icon = "number",
    group = "Data",
    keywords = "decimals currency percent bytes round",
    summary = "Decimal, plain, percent, currency, bytes, duration or ordinal",
    fields = {
      { "style", "decimal", choices = { "decimal", "plain", "percent", "currency", "bytes", "duration", "ordinal" } },
      { "decimals", 2, key = "decimals", type = "number" },
      { "symbol", "$", key = "symbol" },
    },
    run = function(input, cfg)
      local n = tonumber(input)
      if not n then error("Format Number needs a number, got " .. values.show(input), 0) end
      local style = NUMBER[cfg[1] or "decimal"]
      if not style then error("Unknown number style " .. tostring(cfg[1]), 0) end
      return style(n, math.max(0, math.min(20, math.floor(tonumber(cfg.decimals) or 2))), cfg.symbol or "$")
    end,
  })
  register("now", {
    title = "Current Date",
    icon = "calendar",
    group = "Data",
    keywords = "today time timestamp clock",
    summary = "The current time: unix seconds, or text with a format",
    fields = { { "format", "", hint = "iso, date, %H:%M…" } },
    run = function(_, cfg) return (cfg[1] or "") ~= "" and zwei.time.stamp(os.time(), cfg[1]) or os.time() end,
  })

  register("datefmt", {
    title = "Format Date",
    icon = "calendar.badge.clock",
    group = "Data",
    keywords = "date time strftime display relative ago",
    summary = "A date as text: a preset or a strftime pattern",
    fields = { { "format", "datetime", suggest = "dates" } },
    presets = { { title = "Time Ago", icon = "clock.arrow.circlepath", args = { "ago" }, keywords = "relative" } },
    run = function(input, cfg)
      local t = zwei.time.date(input) or error("can't read date " .. values.show(input), 0)
      return zwei.time.stamp(t, (cfg[1] or "") ~= "" and cfg[1] or "datetime")
    end,
  })
  register("dateparse", {
    title = "Parse Date",
    icon = "calendar.badge.plus",
    group = "Data",
    keywords = "read date natural language unix",
    summary = "Unix time from text like 2026-12-07 14:00, tomorrow 9am, in 2h or Dec 25",
    run = function(input)
      return zwei.time.date(values.one(input)) or error("can't read date " .. values.show(input), 0)
    end,
  })
  register("dateadd", {
    title = "Add to Date",
    icon = "calendar.badge.plus",
    group = "Data",
    keywords = "later earlier offset shift",
    summary = "Moves a date by a duration such as 1d, 2h30m or -1w",
    fields = { { "amount", "1d", type = "duration" } },
    run = function(input, cfg)
      local s = tostring(cfg[1] or "0")
      local sign = s:sub(1, 1) == "-" and -1 or 1
      local d = zwei.time.parse((s:gsub("^[+-]", ""))) or error("can't read duration " .. s, 0)
      local date = (input == nil or input == "") and os.time() or zwei.time.date(input)
      if not date then error("can't read date " .. values.show(input), 0) end
      return date + sign * d
    end,
  })
  register("datediff", {
    title = "Date Difference",
    icon = "calendar.day.timeline.left",
    group = "Data",
    keywords = "between until since days",
    summary = "How long from another date to the input, in a unit",
    fields = {
      { "since", "now" },
      { "unit", "days", key = "unit", choices = { "seconds", "minutes", "hours", "days", "weeks" } },
    },
    run = function(input, cfg, ctx)
      local a = zwei.time.date(input) or error("can't read date " .. values.show(input), 0)
      local b = zwei.time.date(ctx.text(cfg[1] or "now")) or error("can't read date " .. tostring(cfg[1]), 0)
      local per = ({ seconds = 1, minutes = 60, hours = 3600, days = 86400, weeks = 604800 })[cfg.unit or "days"]
      local d = (a - b) / per
      return d == math.floor(d) and math.floor(d) or d
    end,
  })
  register("random", {
    title = "Random",
    icon = "dice",
    group = "Data",
    keywords = "pick choice number uuid chance",
    summary = "A random item from the input list, a number, or a UUID",
    fields = {
      { "mode", "item", choices = { "item", "number", "uuid" } },
      { "min", 1, key = "min", type = "number" },
      { "max", 100, key = "max", type = "number" },
    },
    presets = { { title = "UUID", icon = "number", args = { "uuid" } } },
    run = function(input, cfg)
      if cfg[1] == "number" then return math.random(math.floor(cfg.min or 1), math.floor(cfg.max or 100)) end
      if cfg[1] == "uuid" then return zwei.str.uuid() end
      local t = values.list(input)
      if #t > 0 then return t[math.random(#t)] end
    end,
  })

  local function store(ctx)
    return zwei.store("flow." .. zwei.str.slug(ctx.flow.meta.name or zwei.path.stem(ctx.flow.path or "flow")))
  end

  register("store", {
    title = "Stored Value",
    icon = "externaldrive",
    group = "Data",
    keywords = "persist save remember counter database key value",
    summary = "Keeps values between runs of this workflow: get, set, add, append or delete",
    fields = {
      { "key", "count" },
      { "mode", "get", key = "mode", choices = { "get", "set", "add", "append", "delete" } },
      { "value", "", key = "value", hint = "the input when empty" },
    },
    presets = {
      { title = "Save Value", icon = "square.and.arrow.down", args = { "last", { key = "mode", value = "set" } } },
      {
        title = "Increment Counter",
        icon = "plus.circle",
        args = { "count", { key = "mode", value = "add" }, { key = "value", value = 1 } },
      },
    },
    run = function(input, cfg, ctx)
      local s, k = store(ctx), ctx.text(cfg[1] or "count")
      local v = input
      if cfg.value ~= nil and cfg.value ~= "" then v = ctx.value(cfg.value) end
      local mode = cfg.mode or "get"
      if mode == "get" then return s[k] end
      if mode == "set" then
        if v == nil then error("Provide a value to store, or choose delete", 0) end
        s[k] = values.plain(v)
        return input, "out"
      end
      if mode == "add" then
        s[k] = (tonumber(s[k]) or 0) + (tonumber(v) or 1)
        return s[k]
      end
      if mode == "append" then
        local t = type(s[k]) == "table" and s[k] or {}
        t[#t + 1] = values.plain(v)
        s[k] = t
        return t
      end
      if mode ~= "delete" then error("Choose a stored value action", 0) end
      s[k] = nil
      return input, "out"
    end,
  })
  register("env", {
    title = "Environment Variable",
    icon = "dollarsign.square",
    group = "Data",
    keywords = "env path home shell",
    summary = "A variable from the environment",
    fields = { { "name", "HOME" } },
    run = function(_, cfg) return os.getenv(cfg[1] or "") end,
  })
  register("secret", {
    title = "Secret",
    icon = "key.horizontal",
    group = "Data",
    keywords = "keychain password token api key credential",
    summary = "Reads a secret from the Keychain, or saves the input with Save",
    fields = { { "name", "api-token" }, { "save", false, key = "save" } },
    run = function(input, cfg)
      if cfg.save then
        assert(zwei.store.secret(cfg[1], values.show(input)), "could not save to the Keychain")
        return input, "out"
      end
      return zwei.store.secret(cfg[1]) or error("no secret named " .. tostring(cfg[1]) .. " in the Keychain", 0)
    end,
  })
end
