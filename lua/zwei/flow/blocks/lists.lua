local values <const> = require "zwei.flow.values"

return function(register)
  register("list", {
    title = "List",
    icon = "list.bullet",
    group = "Lists",
    keywords = "array items literal values",
    summary = "A fixed list of values",
    fields = { { "items", { "one", "two", "three" }, key = "items", type = "list" } },
    run = function(_, cfg, ctx)
      local out = {}
      for i, v in ipairs(cfg.items or {}) do
        out[i] = ctx.value(v)
      end
      return out
    end,
  })
  register("range", {
    title = "Range",
    icon = "number",
    group = "Lists",
    keywords = "numbers sequence count from to step",
    summary = "Numbers from one value to another",
    fields = {
      { "from", 1, type = "number" },
      { "to", 10, type = "number" },
      { "step", 1, key = "step", type = "number" },
    },
    run = function(_, cfg, ctx)
      return zwei.tbl.range(
        tonumber(ctx.value(cfg[1])) or 1,
        tonumber(ctx.value(cfg[2])) or 10,
        tonumber(ctx.value(cfg.step))
      )
    end,
  })
  register("len", {
    title = "Length",
    icon = "ruler",
    group = "Lists",
    keywords = "count size characters items how many",
    summary = "Number of items in a list, or characters in text",
    presets = {
      { title = "Text Length", icon = "character.cursor.ibeam", group = "Text", args = {}, keywords = "characters" },
    },
    run = function(input)
      if type(input) == "table" then return #input end
      if input == nil then return 0 end
      return zwei.str.len(tostring(input))
    end,
  })
  register("nth", {
    title = "Item at Index",
    icon = "number.square",
    group = "Lists",
    keywords = "element position index get",
    summary = "One item by position; negative counts from the end",
    fields = { { "index", 1, type = "number" } },
    presets = {
      { title = "First Item", icon = "arrow.up.to.line", args = { 1 }, keywords = "head" },
      { title = "Last Item", icon = "arrow.down.to.line", args = { -1 }, keywords = "tail end" },
    },
    run = function(input, cfg)
      local t, i = values.list(input), math.floor(tonumber(cfg[1]) or 1)
      if i < 0 then i = #t + i + 1 end
      return t[i]
    end,
  })
  register("slice", {
    title = "Slice",
    icon = "scissors",
    group = "Lists",
    keywords = "sublist range take skip first n substring",
    summary = "Items (or characters) from one position to another; negative counts from the end",
    fields = { { "from", 1, type = "number" }, { "to", -1, type = "number" } },
    run = function(input, cfg)
      local a, b = math.floor(tonumber(cfg[1]) or 1), math.floor(tonumber(cfg[2]) or -1)
      local text = type(input) == "string"
      local t = text and input or values.list(input)
      local n = text and utf8.len(t) or #t
      if a < 0 then a = n + a + 1 end
      if b < 0 then b = n + b + 1 end
      a, b = math.max(1, a), math.min(n, b)
      if text then
        if a > b then return "" end
        if n == #t then return t:sub(a, b) end
        return t:sub(utf8.offset(t, a), utf8.offset(t, b + 1) - 1)
      end
      return zwei.tbl.slice(t, a, b)
    end,
  })
  register("field", {
    title = "Get Field",
    icon = "text.magnifyingglass",
    group = "Lists",
    keywords = "property key path pluck json path attribute",
    summary = "A value inside a table: a.b.1, $.a[0] or items.*.name",
    fields = { { "path", "name" } },
    presets = {
      {
        title = "JSON Path",
        icon = "curlybraces.square",
        group = "Data",
        args = { "$.items[0].name" },
        keywords = "jsonpath query extract",
      },
    },
    run = function(input, cfg, ctx) return zwei.tbl.get(input, ctx.text(cfg[1] or "")) end,
  })
  register("put", {
    title = "Set Field",
    icon = "square.and.pencil",
    group = "Lists",
    keywords = "property key assign update table",
    summary = "A copy of the input table with one field changed",
    fields = { { "path", "name" }, { "value", "" } },
    run = function(input, cfg, ctx)
      local t = type(input) == "table" and zwei.tbl.copy(input, true) or {}
      return zwei.tbl.set(t, ctx.text(cfg[1]), ctx.value(cfg[2]))
    end,
  })

  local function key_of(by)
    if by == nil or by == "" then
      return function(v) return v end
    end
    return function(v) return zwei.tbl.get(v, by) end
  end

  local function less(a, b)
    local ta, tb = type(a), type(b)
    if ta == "number" and tb == "number" then return a < b end
    if ta == "number" then return true end
    if tb == "number" then return false end
    return tostring(a):lower() < tostring(b):lower()
  end

  register("sort", {
    title = "Sort",
    icon = "arrow.up.arrow.down",
    group = "Lists",
    keywords = "order arrange ascending descending",
    summary = "Sorts numbers before text, case-insensitive; optionally by a field",
    fields = { { "by", "", key = "by", hint = "field path" }, { "desc", false, key = "desc" } },
    run = function(input, cfg)
      local t, key = { table.unpack(values.list(input)) }, key_of(cfg.by)
      table.sort(t, function(a, b)
        if cfg.desc then return less(key(b), key(a)) end
        return less(key(a), key(b))
      end)
      return t
    end,
  })
  register("unique", {
    title = "Unique",
    icon = "rectangle.on.rectangle.slash",
    group = "Lists",
    keywords = "dedupe distinct duplicates",
    summary = "Drops repeated items",
    fields = { { "by", "", key = "by", hint = "field path" } },
    run = function(input, cfg)
      local seen, out, key = {}, {}, key_of(cfg.by)
      for _, v in ipairs(values.list(input)) do
        local k = key(v)
        k = type(k) == "table" and zwei.json.encode(k) or k
        if k ~= nil and not seen[k] then
          seen[k] = true
          out[#out + 1] = v
        end
      end
      return out
    end,
  })
  register("reverse", {
    title = "Reverse",
    icon = "arrow.left.arrow.right",
    group = "Lists",
    keywords = "backwards flip invert",
    summary = "Reverses a list or text",
    run = function(input)
      if type(input) == "string" then return zwei.str.reverse(input) end
      return zwei.tbl.reverse(values.list(input))
    end,
  })
  register("flatten", {
    title = "Flatten",
    icon = "square.stack.3d.down.right",
    group = "Lists",
    keywords = "nested merge concat",
    summary = "Joins nested lists into one",
    fields = { { "deep", false, key = "deep" } },
    run = function(input, cfg) return zwei.tbl.flatten(values.list(input), cfg.deep) end,
  })
  register("shuffle", {
    title = "Shuffle",
    icon = "shuffle",
    group = "Lists",
    keywords = "random order mix",
    summary = "Random order",
    run = function(input) return zwei.tbl.shuffle(values.list(input)) end,
  })
  register("filter", {
    title = "Filter",
    icon = "line.3.horizontal.decrease",
    group = "Lists",
    ports = { "out", "no" },
    labels = { out = "kept", no = "dropped" },
    keywords = "keep where select remove matching",
    summary = "Keeps items that pass the test; the rest go to dropped",
    fields = { { "test", 'input ~= ""', type = "expr" } },
    run = function(input, cfg, ctx)
      local test, keep, drop = ctx:test(cfg[1]), {}, {}
      for _, v in ipairs(values.list(input)) do
        if test(v) then
          keep[#keep + 1] = v
        else
          drop[#drop + 1] = v
        end
      end
      if #keep == 0 then return drop, "no" end
      if #drop > 0 and ctx:has("no") then ctx:follow("no", drop) end
      return keep
    end,
  })
  register("map", {
    title = "Transform",
    icon = "wand.and.stars",
    group = "Lists",
    keywords = "map each convert template",
    summary = "Rewrites each item with a template or function",
    fields = { { "with", "{input}", type = "code" } },
    run = function(input, cfg, ctx)
      local f = type(cfg[1]) == "function" and cfg[1] or function(v) return ctx.value(cfg[1] or "{input}", v) end
      if type(input) == "table" then
        local out = {}
        for i, v in ipairs(input) do
          out[i] = f(v, ctx)
        end
        return out
      end
      return f(input, ctx)
    end,
  })
  register("find", {
    title = "Find Item",
    icon = "magnifyingglass",
    group = "Lists",
    ports = { "out", "no" },
    labels = { out = "found", no = "none" },
    keywords = "search first matching lookup",
    summary = "The first item that passes the test",
    fields = { { "test", 'input ~= ""', type = "expr" } },
    run = function(input, cfg, ctx)
      local test = ctx:test(cfg[1])
      for _, v in ipairs(values.list(input)) do
        if test(v) then return v end
      end
      return input, "no"
    end,
  })
  register("count", {
    title = "Count Matching",
    icon = "number.circle",
    group = "Lists",
    keywords = "how many tally",
    summary = "How many items pass the test",
    fields = { { "test", 'input ~= ""', type = "expr" } },
    run = function(input, cfg, ctx) return zwei.tbl.count(values.list(input), ctx:test(cfg[1])) end,
  })

  local function numbers(input, by)
    local key, out = key_of(by), {}
    for _, v in ipairs(values.list(input)) do
      local n = tonumber(key(v))
      if n then out[#out + 1] = n end
    end
    return out
  end

  register("sum", {
    title = "Sum",
    icon = "sum",
    group = "Lists",
    keywords = "total add numbers",
    summary = "Adds up the numbers",
    fields = { { "by", "", key = "by", hint = "field path" } },
    run = function(input, cfg) return zwei.tbl.sum(numbers(input, cfg.by)) end,
  })
  register("avg", {
    title = "Average",
    icon = "divide",
    group = "Lists",
    keywords = "mean numbers",
    summary = "Average of the numbers",
    fields = { { "by", "", key = "by", hint = "field path" } },
    run = function(input, cfg)
      local ns = numbers(input, cfg.by)
      if #ns == 0 then return nil end
      return zwei.tbl.sum(ns) / #ns
    end,
  })
  register("min", {
    title = "Minimum",
    icon = "arrow.down.to.line.compact",
    group = "Lists",
    keywords = "smallest lowest least",
    summary = "The smallest item, optionally by a field",
    fields = { { "by", "", key = "by", hint = "field path" } },
    run = function(input, cfg) return (zwei.tbl.min(values.list(input), (cfg.by or "") ~= "" and cfg.by or nil)) end,
  })
  register("max", {
    title = "Maximum",
    icon = "arrow.up.to.line.compact",
    group = "Lists",
    keywords = "largest highest most",
    summary = "The largest item, optionally by a field",
    fields = { { "by", "", key = "by", hint = "field path" } },
    run = function(input, cfg) return (zwei.tbl.max(values.list(input), (cfg.by or "") ~= "" and cfg.by or nil)) end,
  })
  register("tablekeys", {
    title = "Keys",
    icon = "key",
    group = "Lists",
    keywords = "table fields names properties",
    summary = "The field names of a table, sorted",
    run = function(input) return zwei.tbl.keys(type(input) == "table" and input or {}) end,
  })
  register("values", {
    title = "Values",
    icon = "tablecells",
    group = "Lists",
    keywords = "table fields",
    summary = "The values of a table, ordered by key",
    run = function(input) return zwei.tbl.values(type(input) == "table" and input or {}) end,
  })
  register("groupby", {
    title = "Group By",
    icon = "square.grid.3x1.below.line.grid.1x2",
    group = "Lists",
    keywords = "bucket categorize partition",
    summary = "A table of lists keyed by a field",
    fields = { { "by", "kind" } },
    run = function(input, cfg) return zwei.tbl.group(values.list(input), cfg[1]) end,
  })
end
