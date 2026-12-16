local N <const> = _zwei_native

local TYPES <const> = {
  bool = "boolean",
  int = "integer",
  number = "number",
  duration = "number",
  list = "string[]",
  map = "table<string, string|number>",
}

local function lua_type(o)
  if (o.type == "enum" or o.type == "multiselect") and #o.choices > 0 then
    local parts = {}
    for _, c in ipairs(o.choices) do
      parts[#parts + 1] = string.format("%q", c)
    end
    local union = table.concat(parts, "|")
    return o.type == "multiselect" and "(" .. union .. ")[]" or union
  end
  if o.type == "multiselect" then return "string[]" end
  return TYPES[o.type] or "string"
end

local keywords <const> = {}
for k in
  ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch(
    "%S+"
  )
do
  keywords[k] = true
end

local function ident(k) return not keywords[k] and k:match("^[A-Za-z_][A-Za-z0-9_]*$") ~= nil end

local function segment(k)
  if ident(k) and not k:match("^_key_") then return k end
  return "_key_" .. k:gsub(".", function(c) return ("%02x"):format(c:byte()) end)
end

return function()
  local tree = {}
  for _, o in ipairs(N.opt_types()) do
    local node = tree
    local leaf
    for p in o.key:gmatch("[^.]+") do
      if leaf then
        node[leaf] = node[leaf] or {}
        node = node[leaf]
      end
      leaf = p
    end
    node[leaf] = { leaf = o }
  end
  local out = { "---@meta", "" }
  local function class(name, node)
    local keys = {}
    for k in pairs(node) do
      keys[#keys + 1] = k
    end
    table.sort(keys)
    local lines = { "---@class " .. name }
    local nested = {}
    for _, k in ipairs(keys) do
      local v = node[k]
      local field = ident(k) and k or string.format("[%q]", k)
      if v.leaf then
        local d = v.leaf.default
        d = (type(d) == "string" and string.format("%q", d))
          or ((type(d) == "number" or type(d) == "boolean") and tostring(d))
        local doc = zwei.str.join(", ", v.leaf.title, d and ("default " .. d) or nil)
        lines[#lines + 1] = string.format("---@field %s %s %s", field, lua_type(v.leaf), doc)
      else
        local child = name .. "." .. segment(k)
        lines[#lines + 1] = string.format("---@field %s %s", field, child)
        nested[#nested + 1] = { child, v }
      end
    end
    out[#out + 1] = table.concat(lines, "\n")
    out[#out + 1] = ""
    for _, n in ipairs(nested) do
      class(n[1], n[2])
    end
  end
  class("zwei.opt", tree)
  out[#out + 1] = "---@type zwei.opt"
  out[#out + 1] = "---@diagnostic disable-next-line: missing-fields"
  out[#out + 1] = "zwei.opt = {}"
  return table.concat(out, "\n") .. "\n"
end
