local task <const> = zwei._task
local N <const> = _zwei_native
local values <const> = require "zwei.flow.values"

return function(register, message)
  register("when", {
    title = "If",
    icon = "arrow.triangle.branch",
    group = "Logic",
    ports = { "out", "no" },
    labels = { out = "then", no = "else" },
    keywords = "condition test check compare if then else",
    summary = "Continues on then or else. The test is a Lua expression using input",
    fields = { { "test", "input ~= nil", type = "expr" } },
    run = function(input, cfg, ctx) return input, ctx:test(cfg[1])(input) and "out" or "no" end,
  })
  register("branch", {
    title = "If / Else If",
    icon = "arrow.triangle.branch",
    group = "Logic",
    ports = { "no" },
    dynamic = "cases",
    labels = { no = "else" },
    keywords = "condition multiple elseif cases route",
    summary = "Tries each test in order and continues on the first that passes",
    fields = {
      { "cases", { { "big", "num and num > 100" }, { "small", "num and num < 10" } }, key = "cases", type = "cases" },
    },
    run = function(input, cfg, ctx)
      for _, c in ipairs(cfg.cases or {}) do
        if ctx:test(c[2])(input) then return input, c[1] end
      end
      return input, "no"
    end,
  })
  register("switch", {
    title = "Switch",
    icon = "switch.2",
    group = "Logic",
    ports = { "no" },
    dynamic = "cases",
    labels = { no = "default" },
    keywords = "case match value route equals",
    summary = "Continues on the output named like the value",
    fields = {
      { "cases", { "red", "green", "blue" }, key = "cases", type = "list" },
      { "on", "", key = "on", type = "expr", hint = "input" },
    },
    run = function(input, cfg, ctx)
      local v = input
      if cfg.on and cfg.on ~= "" then v = ctx:eval(cfg.on) end
      v = tostring(v)
      for _, c in ipairs(cfg.cases or {}) do
        if tostring(c) == v then return input, tostring(c) end
      end
      return input, "no"
    end,
  })
  register("each", {
    title = "For Each",
    icon = "arrow.triangle.2.circlepath",
    group = "Logic",
    ports = { "out", "done" },
    labels = { out = "each", done = "done" },
    keywords = "loop iterate every item list map",
    summary = "Runs the each branch once per item; done gets the list of results",
    fields = { { "parallel", false, key = "parallel" } },
    run = function(input, cfg, ctx)
      local items, out = values.list(input), {}
      if cfg.parallel then
        local spawn = ctx:_iterator()
        for start = 1, #items, 16 do
          local ts = {}
          for i = start, math.min(start + 15, #items) do
            values.yield_round(i)
            ts[#ts + 1] = spawn(i, items[i])
          end
          for _, t in ipairs(ts) do
            local ok, r = t:join()
            if not ok then
              for _, other in ipairs(ts) do
                other:cancel()
              end
              error(r, 0)
            end
            if r ~= nil then out[#out + 1] = r end
          end
        end
      else
        for i, v in ipairs(items) do
          values.yield_round(i)
          ctx.vars.index = i
          local r = ctx:follow("out", v)
          if r ~= nil then out[#out + 1] = r end
        end
      end
      return out, "done"
    end,
  })
  register("times", {
    title = "Repeat",
    icon = "repeat",
    group = "Logic",
    ports = { "out", "done" },
    labels = { out = "body", done = "done" },
    keywords = "loop n times count",
    summary = "Runs the body a number of times, passing each result to the next round",
    fields = { { "count", 3, type = "number" } },
    run = function(input, cfg, ctx)
      local v = input
      local count = math.floor(tonumber(ctx.value(cfg[1])) or 3)
      if count == math.huge then error("Repeat needs a finite count", 0) end
      for i = 1, count do
        values.yield_round(i)
        ctx.vars.index = i
        local r = ctx:follow("out", v)
        if r ~= nil then v = r end
      end
      return v, "done"
    end,
  })
  register("loop", {
    title = "While",
    icon = "arrow.clockwise",
    group = "Logic",
    ports = { "out", "done" },
    labels = { out = "body", done = "done" },
    keywords = "loop until condition repeat",
    summary = "Runs the body while the test passes, feeding each result back in; stops at max rounds",
    fields = { { "test", "num and num < 10", type = "expr" }, { "max", 1000, key = "max", type = "number" } },
    run = function(input, cfg, ctx)
      local test, v, n, cap = ctx:test(cfg[1]), input, 0, tonumber(cfg.max) or 1000
      while test(v) do
        n = n + 1
        values.yield_round(n)
        if n > cap then error("While stopped after " .. cap .. " rounds", 0) end
        ctx.vars.index = n
        local r = ctx:follow("out", v)
        if r == nil then break end
        v = r
      end
      return v, "done"
    end,
  })
  register("try", {
    title = "Try",
    icon = "shield.lefthalf.filled",
    group = "Logic",
    ports = { "out", "err" },
    labels = { out = "try", err = "catch" },
    keywords = "error catch handle fail recover",
    summary = "Runs the try branch; if anything in it fails, catch gets the error message",
    fields = {},
    run = function(input, _, ctx)
      local ok, r = pcall(ctx.follow, ctx, "out", input)
      if ok then return r, false end
      ctx.vars.error = message(r)
      return ctx.vars.error, "err"
    end,
  })
  register("all", {
    title = "Run in Parallel",
    icon = "arrow.triangle.branch",
    group = "Logic",
    ports = { "out", "done" },
    labels = { out = "branches", done = "all done" },
    keywords = "concurrent together wait all join",
    summary = "Runs every branch at once; done gets the list of their results",
    fields = {},
    run = function(input, _, ctx)
      local ts, out = ctx:_branches(input), {}
      for _, t in ipairs(ts) do
        local ok, r = t:join()
        if not ok then error(r, 0) end
        if r ~= nil then out[#out + 1] = r end
      end
      return out, "done"
    end,
  })
  register("race", {
    title = "First to Finish",
    icon = "flag.checkered",
    group = "Logic",
    ports = { "out", "done" },
    labels = { out = "branches", done = "first" },
    keywords = "race fastest timeout any",
    summary = "Runs every branch at once and continues with the first result",
    fields = {},
    run = function(input, _, ctx)
      local ts = ctx:_branches(input)
      if #ts == 0 then return input, "done" end
      local won = task.suspend(function(done)
        for i, t in ipairs(ts) do
          if t:done() then return done(i) end
          t.waiters[#t.waiters + 1] = function() done(i) end
        end
      end)
      for i, t in ipairs(ts) do
        if i ~= won then t:cancel() end
      end
      local ok, r = ts[won]:join()
      if not ok then error(r, 0) end
      return r, "done"
    end,
  })
  register("delay", {
    title = "Wait",
    icon = "hourglass",
    group = "Logic",
    keywords = "sleep pause delay seconds",
    summary = "Waits, then continues",
    fields = { { "seconds", 1, type = "duration" } },
    run = function(input, cfg)
      zwei.wait(zwei.time.parse(cfg[1]) or 1)
      return input, "out"
    end,
  })
  register("debounce", {
    title = "Debounce",
    icon = "timer",
    group = "Logic",
    keywords = "quiet settle latest burst",
    summary = "Lets only the latest of a burst through, once things are quiet",
    fields = { { "quiet", "1s", type = "duration" } },
    run = function(input, cfg, ctx)
      local n = ctx.node
      local gen = (rawget(n, "_gen") or 0) + 1
      rawset(n, "_gen", gen)
      zwei.wait(zwei.time.parse(cfg[1]) or 1)
      if rawget(n, "_gen") ~= gen then return nil end
      return input, "out"
    end,
  })
  register("throttle", {
    title = "Throttle",
    icon = "speedometer",
    group = "Logic",
    keywords = "rate limit at most once",
    summary = "Lets one through, then drops the rest for a while",
    fields = { { "every", "1s", type = "duration" } },
    run = function(input, cfg, ctx)
      local n, now = ctx.node, N.now()
      local last = rawget(n, "_last")
      if last and now - last < (zwei.time.parse(cfg[1]) or 1) then return nil end
      rawset(n, "_last", now)
      return input, "out"
    end,
  })
  register("set", {
    title = "Set Variable",
    icon = "character.textbox",
    group = "Logic",
    keywords = "variable store remember assign",
    summary = "Remembers a value for later blocks as {var.name}",
    fields = { { "name", "value" }, { "value", "{input}", key = "value" } },
    run = function(input, cfg, ctx)
      ctx.vars[cfg[1] or "value"] = ctx.value(values.fallback(cfg.value, "{input}"))
      return input, "out"
    end,
  })
  register("get", {
    title = "Get Variable",
    icon = "character.cursor.ibeam",
    group = "Logic",
    keywords = "variable read recall",
    summary = "Continues with a variable's value",
    fields = { { "name", "value" }, { "default", "", key = "default" } },
    run = function(_, cfg, ctx)
      local v = zwei.tbl.get(ctx.vars, cfg[1] or "value")
      if v == nil then return ctx.value(cfg.default or "") end
      return v
    end,
  })
  register("push", {
    title = "Append to Variable",
    icon = "text.append",
    group = "Logic",
    keywords = "variable list add collect accumulate",
    summary = "Adds the input to a list variable",
    fields = { { "name", "items" }, { "value", "{input}", key = "value" } },
    run = function(input, cfg, ctx)
      local key = cfg[1] or "items"
      local t = ctx.vars[key]
      if type(t) ~= "table" then
        t = {}
        ctx.vars[key] = t
      end
      t[#t + 1] = ctx.value(values.fallback(cfg.value, "{input}"))
      return input, "out"
    end,
  })

  register("call", {
    title = "Run Workflow",
    icon = "point.3.connected.trianglepath.dotted",
    group = "Logic",
    keywords = "subflow call function reuse another workflow",
    summary = "Runs another workflow with this input and continues with its result",
    fields = {
      { "workflow", "", suggest = "flows" },
      { "args", {}, key = "args", type = "map", hint = "variables for it" },
    },
    run = function(input, cfg, ctx) return ctx:_workflow(cfg) end,
  })
  register("stop", {
    title = "Return",
    icon = "return",
    group = "Logic",
    keywords = "stop end exit result done halt",
    summary = "Ends this path; its value becomes the result",
    fields = { { "value", "{input}" } },
    run = function(_, cfg, ctx) return ctx.value(cfg[1] or "{input}"), false end,
  })
  register("lua", {
    title = "Lua",
    icon = "chevron.left.forwardslash.chevron.right",
    group = "Logic",
    keywords = "code script function custom",
    summary = "Runs a Lua function with the input",
    fields = { { "run", "function(input, ctx)\n  return input\nend", type = "code" } },
    run = function(input, cfg, ctx) return (cfg[1](input, ctx)) end,
  })
  register("note", {
    title = "Note",
    icon = "note.text",
    group = "Logic",
    passive = true,
    keywords = "comment annotation docs sticky",
    summary = "A note on the canvas; does nothing",
    fields = { { "text", "Note", type = "text" } },
  })
  register("frame", {
    title = "Group",
    icon = "rectangle.dashed",
    group = "Logic",
    passive = true,
    keywords = "frame box section region",
    summary = "A labelled frame behind blocks",
    fields = {
      { "title", "Group" },
      { "w", 600, key = "w", type = "number" },
      { "h", 300, key = "h", type = "number" },
    },
  })
end
