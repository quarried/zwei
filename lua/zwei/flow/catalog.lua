local N <const> = _zwei_native
local STAMPS <const> = { "datetime", "date", "time", "iso", "long", "short", "rfc", "stamp", "ago", "unix" }

local function kitlib()
  local ok, k = pcall(require, "zwei.kit")
  return ok and k or nil
end

local function kitmeta()
  local k = kitlib()
  if not k or not k.meta then return {} end
  local ok, m = pcall(k.meta)
  if ok and type(m) == "table" then return m end
  N.report("flow", "app actions unavailable: " .. tostring(m))
  return {}
end

return function(M)
  local group_order <const> = {}
  for i, g in ipairs(M.groups) do
    group_order[g[1]] = i
  end

  local function fieldinfo(fd)
    return {
      name = fd[1],
      default = fd[2],
      key = fd.key,
      type = fd.type,
      choices = fd.choices,
      hint = fd.hint,
      suggest = fd.suggest,
      title = fd.title,
    }
  end

  local function argjson(a)
    local out = {}
    for _, v in ipairs(a) do
      if type(v) == "table" and (v.key or v.code or v.value ~= nil) then
        out[#out + 1] = v
      else
        out[#out + 1] = { value = v }
      end
    end
    return out
  end

  local function needs(spec)
    if not spec.needs then return nil end
    local ok, reason = zwei.has(spec.needs)
    return not ok and (reason or "Unavailable") or nil
  end

  local function kitpresets()
    local presets, kits = {}, {}
    for _, s in ipairs(kitmeta()) do
      local acts = {}
      for _, a in ipairs(s.actions or {}) do
        local args = { { code = "zwei.kit." .. s.name .. "." .. a.name } }
        local params = {}
        for i, p in ipairs(a.params or {}) do
          params[i] = {
            name = p.name,
            title = p.title,
            type = p.type,
            default = p.default,
            choices = p.choices,
            optional = p.optional,
            hint = p.hint,
          }
          if not p.optional and p.default == nil and (i > 1 or p.type == "enum" or p.type == "bool") then
            local v = "{input}"
            if p.type == "enum" then
              v = (p.choices or {})[1] or ""
            elseif p.type == "bool" then
              v = true
            end
            args[#args + 1] = { key = p.name, value = v }
          end
        end
        acts[#acts + 1] = {
          name = a.name,
          title = a.title,
          summary = a.summary,
          returns = a.returns,
          list = a.list,
          params = params,
        }
        presets[#presets + 1] = {
          title = a.title,
          icon = s.icon,
          group = "Apps",
          sub = s.title,
          args = args,
          keywords = table.concat({ s.name, s.title, a.name, a.summary or "" }, " "),
          summary = a.summary or ("zwei.kit." .. s.name .. "." .. a.name),
          disabled = not s.available and (s.reason or "Not installed") or nil,
        }
      end
      kits[#kits + 1] = {
        name = s.name,
        title = s.title,
        icon = s.icon,
        group = s.group,
        available = s.available,
        reason = s.reason,
        actions = acts,
      }
    end
    local ready, rest = {}, {}
    for _, p in ipairs(presets) do
      if p.disabled then
        rest[#rest + 1] = p
      else
        ready[#ready + 1] = p
      end
    end
    for _, p in ipairs(rest) do
      ready[#ready + 1] = p
    end
    return ready, kits
  end

  local function catalog()
    if M.catalog then return M.catalog end
    local help <const> = require "zwei.flow.help"
    local out = {}
    for _, name in ipairs(M.order) do
      local k = M.kinds[name]
      if not k.hidden then
        local fields = {}
        for i, fd in ipairs(k.fields or {}) do
          fields[i] = fieldinfo(fd)
        end
        local presets = {}
        for i, p in ipairs(k.presets or {}) do
          presets[i] = {
            title = p.title,
            icon = p.icon or k.icon,
            group = p.group or k.group,
            sub = p.sub,
            keywords = p.keywords,
            summary = p.summary or k.summary,
            args = argjson(p.args or {}),
          }
        end
        local e = {
          kind = name,
          title = k.title,
          icon = k.icon,
          group = k.group,
          keywords = k.keywords,
          summary = k.summary,
          help = k.help or help[name] or k.summary,
          trigger = k.trigger or false,
          passive = k.passive or false,
          ports = k.ports or { "out" },
          labels = k.labels,
          dynamic = k.dynamic,
          fields = fields,
          presets = presets,
          disabled = needs(k),
        }
        if name == "action" then
          local kp, kits = kitpresets()
          for _, p in ipairs(kp) do
            presets[#presets + 1] = p
          end
          e.kits = kits
        end
        out[#out + 1] = e
      end
    end
    local rank = {}
    for i, e in ipairs(out) do
      rank[e] = i
    end
    table.sort(out, function(a, b)
      local ga, gb = group_order[a.group] or 99, group_order[b.group] or 99
      if ga ~= gb then return ga < gb end
      return rank[a] < rank[b]
    end)
    M.catalog = out
    return out
  end

  local SUGGEST <const> = {
    sounds = function() return zwei.audio.sounds() end,
    apps = function()
      local out = {}
      for _, a in ipairs(zwei.app.list()) do
        out[#out + 1] = a.name
      end
      table.sort(out, function(a, b) return a:lower() < b:lower() end)
      return out
    end,
    shortcuts = function() return zwei.auto.shortcuts() end,
    flows = function()
      local out = {}
      for _, e in ipairs(zwei.fs.list(M.dir())) do
        if e.name:match("%.lua$") then out[#out + 1] = zwei.path.stem(e.name) end
      end
      return out
    end,
    voices = function()
      local out = {}
      for line in (zwei.sh { "say", "-v", "?" } or ""):gmatch("[^\n]+") do
        out[#out + 1] = line:match("^(.-)%s%s+%a%a[_-]")
      end
      return out
    end,
    events = function()
      return {
        "sys.wake",
        "sys.sleep",
        "sys.lock",
        "sys.unlock",
        "sys.dark",
        "screen.change",
        "space.change",
        "clip.change",
        "app.launch",
        "app.quit",
        "app.focus",
        "zwei.show",
        "zwei.hide",
        "zwei.ready",
      }
    end,
    dates = function() return STAMPS end,
  }

  local LT <const> = {
    number = "number|string",
    duration = "string|number",
    list = "any[]",
    map = "table<string, any>",
    cases = "{[1]: string, [2]: string|fun(input: any, ctx: zwei.FlowCtx): boolean}[]",
    expr = "string|fun(input: any, ctx: zwei.FlowCtx): any",
    code = "string|fun(input: any, ctx: zwei.FlowCtx): any",
    action = "fun(p: table?): any",
  }

  function M.types()
    local out = {
      "---@meta",
      "",
      "---@class zwei.FlowNode",
      "---@field [string] zwei.FlowPort an output such as `node.no`, `node.done`, `node.err`",
      "",
      "---@class zwei.FlowPort",
      "",
      "---@class zwei.FlowCtx",
      "---@field vars table<string, any> variables of this run",
      "---@field flow zwei.Flow",
      "---@field input any",
      "---@field text fun(s: string, input: any?): string fills in {input}, {var.x}, {input.field|url}",
      '---@field value fun(s: any, input: any?): any like text, but a lone `"{input}"` keeps the raw value',
      "local Ctx = {}",
      "---Runs the blocks wired to an output and returns their result",
      "---@return any",
      "function Ctx:follow(port, value) end",
      "---@return boolean",
      "function Ctx:has(port) end",
      "---@return any",
      "function Ctx:eval(expr, input) end",
      "---A predicate from a function, an expression, a value to compare, or nil for truthy",
      "---@return fun(x: any): boolean",
      "function Ctx:test(t) end",
      "",
      "---@class zwei.Flow",
      "---@field meta {name: string?, icon: string?, disabled: boolean?}",
      "local Flow = {}",
      "---Chains blocks left to right; `node.no`, `node.done`, `node.err`… pick another output",
      "---@param ... zwei.FlowNode|zwei.FlowPort",
      "---@return zwei.Flow",
      "function Flow:wire(...) end",
      "",
    }
    for _, e in ipairs(catalog()) do
      local k = M.kinds[e.kind]
      local shape, pos = {}, 0
      local required = e.kind == "lua" or e.kind == "action"
      for _, fd in ipairs(k.fields or {}) do
        local t = LT[fd.type or ""]
        if not t then
          if fd.choices then
            local cs = {}
            for i, c in ipairs(fd.choices) do
              cs[i] = string.format("%q", c)
            end
            t = table.concat(cs, "|")
          elseif type(fd[2]) == "boolean" then
            t = "boolean"
          elseif type(fd[2]) == "number" then
            t = "number|string"
          else
            t = "string"
          end
        end
        if required then
          t = t:gsub("^string|", "")
        else
          t = (t:find("|", 1, true) or t:find("^fun")) and ("(" .. t .. ")?") or (t .. "?")
        end
        if fd.key then
          shape[#shape + 1] = fd.key .. ": " .. t
        else
          pos = pos + 1
          shape[#shape + 1] = "[" .. pos .. "]: " .. t
        end
      end
      if k.kind == "designer_form" then shape[#shape + 1] = "design: zwei.DesignerNode?" end
      if k.kind == "command" then shape[#shape + 1] = "id: string?" end
      if k.dynamic == "action" then shape[#shape + 1] = "[string]: any" end
      local ports = {}
      for _, p in ipairs(k.ports or { "out" }) do
        if p ~= "out" then
          ports[#ports + 1] = "`." .. p .. "`" .. ((k.labels and k.labels[p]) and (" (" .. k.labels[p] .. ")") or "")
        end
      end
      if k.dynamic and k.dynamic ~= "action" then ports[#ports + 1] = "one per " .. k.dynamic .. " entry" end
      out[#out + 1] = "---"
        .. e.title
        .. ": "
        .. (k.summary or "")
        .. (#ports > 0 and (". Outputs: " .. table.concat(ports, ", ")) or "")
      out[#out + 1] = "---@param cfg {" .. table.concat(shape, ", ") .. "}" .. (required and "" or "?")
      out[#out + 1] = "---@return zwei.FlowNode"
      out[#out + 1] = "function Flow:" .. e.kind .. "(cfg) end"
      out[#out + 1] = ""
    end
    for _, l in ipairs {
      "---@class zwei.flowlib",
      "local M = {}",
      "---@param meta {name: string, icon: string?, disabled: boolean?}",
      "---@return zwei.Flow",
      "function M.new(meta) end",
      "---Defines a block kind for flows and the editor",
      "---@param name string",
      "---@param spec {title: string, icon: string, group: string, keywords: string?, summary: string?, help: string?, fields: table[]?, ports: string[]?, labels: table<string, string>?, run: (fun(input: any, cfg: table, ctx: zwei.FlowCtx): any, (string|false)?)?, start: fun(cfg: table, emit: fun(value: any)): fun()?}",
      "function M.kind(name, spec) end",
      "---@param f zwei.Flow",
      "---@return string[] problems",
      "function M.check(f) end",
      "return M",
    } do
      out[#out + 1] = l
    end
    return table.concat(out, "\n") .. "\n"
  end

  zwei._rpc["flow.kinds"] = function(a)
    if a and a.refresh then M.catalog = nil end
    return catalog()
  end

  zwei._rpc["flow.groups"] = function()
    local out = {}
    for i, g in ipairs(M.groups) do
      out[i] = { name = g[1], icon = g[2] }
    end
    return out
  end

  zwei._rpc["flow.suggest"] = function(a)
    local fn = SUGGEST[(a or {}).name or ""]
    if not fn then return {} end
    local ok, r = pcall(fn)
    return ok and r or {}
  end
end
