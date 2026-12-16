local str <const> = zwei.str
local N <const> = _zwei_native
local M = { all = {}, by_id = {} }

local function decode64(s)
  s = s:gsub("[ \t\r\n]", "")
  if s == "" or #s % 4 ~= 0 or not s:match("^[A-Za-z0-9+/]+=?=?$") then
    return nil, "Enter standard Base64 with correct padding"
  end
  local out = str.unb64(s)
  if str.b64(out) ~= s then return nil, "Enter standard Base64 with correct padding" end
  if not utf8.len(out) or out:find("\0", 1, true) then
    return nil, "Decoded data is binary. The clipboard requires UTF-8 text without NUL bytes."
  end
  return out
end

local function lines(op)
  return function(text)
    local sep = text:find("\r\n", 1, true) and "\r\n" or "\n"
    local suffix = text:sub(-1) == "\n" and sep or ""
    local rows = str.lines(text:gsub("\r\n", "\n"))
    if op == "sort" then
      table.sort(rows)
    elseif op == "unique" then
      rows = zwei.tbl.uniq(rows)
    elseif op == "clean" then
      rows = zwei.tbl.filter(rows, function(s) return s:find("%S") end)
    elseif op == "trim" then
      rows = zwei.tbl.map(rows, str.trim)
    elseif op == "number" then
      rows = zwei.tbl.map(rows, function(s, i) return i .. ". " .. s end)
    end
    if #rows == 0 then return "" end
    return table.concat(rows, sep) .. suffix
  end
end

local function case(name)
  return function(s) return str.case(s, name) end
end

M.case = {
  { "Uppercase", "textformat.size.larger", case("upper") },
  { "Lowercase", "textformat.size.smaller", case("lower") },
  { "Title Case", "textformat", case("title") },
  { "Sentence Case", "textformat.abc", case("sentence") },
  { "Trim Whitespace", "scissors", str.trim },
  {
    "Collapse Whitespace",
    "arrow.left.and.right.righttriangle.left.righttriangle.right",
    function(s) return (str.trim(s):gsub("%s+", " ")) end,
  },
  { "Slug", "link", case("slug") },
  { "Snake Case", "character.cursor.ibeam", case("snake") },
  { "Camel Case", "textformat", case("camel") },
  { "Pascal Case", "textformat", case("pascal") },
  { "Kebab Case", "minus", case("kebab") },
  { "Reverse", "arrow.left.arrow.right", str.reverse },
}
M.lines = {
  { "Trim Each Line", "scissors", lines("trim") },
  { "Remove Blank Lines", "line.3.horizontal.decrease", lines("clean") },
  { "Remove Duplicate Lines", "square.on.square", lines("unique") },
  { "Sort Lines", "arrow.up.arrow.down", lines("sort") },
  { "Number Lines", "list.number", lines("number") },
}
M.url = {
  { "URL Encode", "percent", zwei.url.encode },
  { "URL Decode", "percent", zwei.url.unescape },
  { "Escape HTML", "chevron.left.forwardslash.chevron.right", str.html },
  { "Unescape HTML", "chevron.left.forwardslash.chevron.right", str.unhtml },
}
M.base64 = {
  { "Base64 Encode", "lock", str.b64 },
  { "Base64 Decode", "lock.open", decode64 },
}
M.inspect = {
  { "Format JSON", "curlybraces", zwei.json.format },
  { "Minify JSON", "curlybraces", function(s) return N.text_transform("minify", s) end },
  { "SHA-256", "number", str.hash },
  { "Count", "number", function(s) return N.text_transform("count", s) end, show = true },
}

for _, group in ipairs { M.case, M.lines, M.url, M.base64, M.inspect } do
  for _, op in ipairs(group) do
    op.id = str.slug(op[1])
    M.by_id[op.id] = op
    M.all[#M.all + 1] = op
  end
end

function M.apply(op, input)
  if not op then return nil, "Unknown operation" end
  if type(input) ~= "string" or input == "" then return nil, "No text to transform" end
  local ok, out, err = pcall(op[3], input)
  if not ok or not out then return nil, err or ("Could not " .. op[1]:lower() .. " the text") end
  if out == "" then return nil, "The result is empty" end
  if not utf8.len(out) or out:find("\0", 1, true) then return nil, "Result cannot be copied as text" end
  return out
end

function M.work(args)
  local text = args.text
  for i, id in ipairs(args.steps) do
    local op = M.by_id[id]
    local out, why = M.apply(op, text)
    if not out then return { error = i .. ". " .. (op and op[1] or id) .. " · " .. why } end
    if #out > 8 * 1024 * 1024 then return { error = "Step " .. i .. " produced more than 8 MB" } end
    text = out
  end
  return { text = text }
end

return M
