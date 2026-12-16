local N <const> = _zwei_native

local M = {}
local by_name, by_ext, by_kind = {}, {}, {}

local function list(v) return type(v) == "table" and v or { v } end

function M.register(spec)
  local e = { run = zwei._task.bind(spec.run), spec = spec }
  for _, n in ipairs(list(spec.name)) do
    local k = n:lower()
    by_name[k] = by_name[k] or {}
    table.insert(by_name[k], 1, e)
  end
  for _, x in ipairs(list(spec.ext)) do
    local k = x:lower():gsub("^%.", "")
    by_ext[k] = by_ext[k] or {}
    table.insert(by_ext[k], 1, e)
  end
  if spec.kind then table.insert(by_kind, 1, { spec.kind, e }) end
  return spec
end

function M.unregister(spec)
  for _, t in ipairs { by_name, by_ext } do
    for k, l in pairs(t) do
      for i = #l, 1, -1 do
        if l[i].spec == spec then table.remove(l, i) end
      end
      if #l == 0 then t[k] = nil end
    end
  end
  for i = #by_kind, 1, -1 do
    if by_kind[i][2].spec == spec then table.remove(by_kind, i) end
  end
end

local BODY <const> = { "text", "markdown", "table", "list", "image", "quicklook", "dictionary" }

local function partial(r)
  for _, k in ipairs(BODY) do
    if r[k] ~= nil then return false end
  end
  return r.file == nil
end

local function candidates(path)
  local out, seen = {}, {}
  local function add(e)
    if not seen[e] then
      seen[e], out[#out + 1] = true, e
    end
  end
  local base = zwei.path.base(path):lower()
  for _, e in ipairs(by_name[base] or {}) do
    add(e)
  end
  local ext = base:match("%.([^.]+)$")
  for _, e in ipairs(ext and by_ext[ext] or {}) do
    add(e)
  end
  if #by_kind > 0 then
    local kinds = {}
    for i, k in ipairs(by_kind) do
      kinds[i] = k[1]
    end
    local matches = N.host("fs.kind", { path = path, matches = kinds }) or {}
    for i, k in ipairs(by_kind) do
      if matches[i] then add(k[2]) end
    end
  end
  return out
end

function M.file(path)
  path = N.expand(path)
  local extra
  for _, e in ipairs(candidates(path)) do
    local ok, r = pcall(e.run, path)
    if ok and r then
      if type(r) == "string" then return { text = r } end
      if type(r) ~= "table" then
        zwei.log("preview: expected a preview or text, got " .. type(r))
      elseif partial(r) then
        extra = extra or r
      else
        return r
      end
    elseif not ok then
      zwei.log("preview: " .. tostring(r))
    end
  end
  local out = { file = path }
  if extra then
    for k, v in pairs(extra) do
      out[k] = v
    end
  end
  return out
end

function M.text(s, lang, o) return M.with({ text = s, lang = lang }, o) end
function M.dictionary(word, o) return M.with({ dictionary = word }, o) end
function M.markdown(s, o) return M.with({ markdown = s }, o) end
function M.table(columns, rows, o) return M.with({ table = { columns = columns, rows = rows } }, o) end
function M.list(items, o) return M.with({ list = items }, o) end
function M.image(p, o) return M.with({ image = p }, o) end
function M.quicklook(p, o) return M.with({ quicklook = p }, o) end

function M.with(t, o)
  for k, v in pairs(o or {}) do
    t[k] = v
  end
  return t
end

return M
