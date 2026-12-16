local K <const> = require "zwei.kit"
local pv <const> = K.preview

local ICON <const> = "symbol:photo.on.rectangle"
local IMAGE <const> = {
  png = true,
  jpg = true,
  jpeg = true,
  heic = true,
  tif = true,
  tiff = true,
  gif = true,
  bmp = true,
  webp = true,
}

local function files(filter, what)
  local list = K.finder.selection()
  if #list == 0 then
    local p = zwei.selection()
    list = p and p.files or {}
  end
  local out = {}
  for _, f in ipairs(list) do
    local ext = (zwei.path.ext(f) or ""):lower()
    if not filter or filter(ext) then out[#out + 1] = f end
  end
  if #out == 0 then error("Select " .. (what or "files") .. " in Finder first", 0) end
  return out
end

local function image(ext) return IMAGE[ext] end
local function pdf(ext) return ext == "pdf" end
local function either(ext) return IMAGE[ext] or ext == "pdf" end

local function done(paths)
  zwei.toast(
    #paths == 1 and ("Saved " .. zwei.path.base(paths[1])) or ("Saved " .. zwei.str.plural(#paths, "file")),
    { icon = ICON }
  )
  if paths[1] then K.finder.reveal(paths[1]) end
end

local function batch(list, fn, verb)
  local out = {}
  for i, f in ipairs(list) do
    local ok, r = pcall(fn, f)
    if not ok then
      local count = i > 1 and (("%s %d of %d. "):format(verb or "Saved", i - 1, #list)) or ""
      error(count .. zwei.path.base(f) .. ": " .. tostring(r), 0)
    end
    out[i] = r
  end
  if verb then
    zwei.toast(verb .. " " .. zwei.str.plural(#list, "image"), { icon = ICON })
  else
    done(out)
  end
end

local function each(filter, fn)
  return function() batch(files(filter), fn) end
end

local function rotate(degrees)
  return function()
    local list = files(image, "images")
    local target = #list == 1 and ("“" .. zwei.path.base(list[1]) .. "”") or zwei.str.plural(#list, "image")
    if
      not zwei.confirm(
        "Rotate " .. target .. " and replace the original" .. (#list == 1 and "?" or "s?"),
        { ok = "Rotate", danger = true, default = "cancel" }
      )
    then
      return
    end
    batch(list, function(f) pv.rotate { file = f, degrees = degrees } end, "Rotated")
  end
end

local function save_pdf(op, paths, pages, out)
  local result, err = zwei.files.native("files.pdf", { op = op, paths = paths, pages = pages, out = out })
  if not result then error(err or "Couldn't save the PDF", 0) end
  return result.path
end

return {
  name = "preview",
  title = "Preview",
  icon = ICON,
  order = 66,
  needs = { "kit:preview", "kit:finder" },
  options = {
    { "format", "png", choices = { "png", "jpeg", "heic", "tiff", "pdf" }, title = "Convert To", group = "Images" },
    { "size", 1600, type = "int", min = 64, max = 8192, title = "Resize Longest Side", unit = "px", group = "Images" },
  },
  commands = {
    {
      "Preview: Combine Selection into PDF",
      icon = "symbol:doc.on.doc",
      keywords = { "merge", "pdf", "join" },
      run = function()
        local list = files(either)
        table.sort(list, function(a, b)
          local x, y = zwei.path.base(a):lower(), zwei.path.base(b):lower()
          return x < y or (x == y and a < b)
        end)
        if not zwei.headless then
          done { save_pdf("combine", list, nil, K.util.sibling(list[1], "pdf", " combined")) }
        else
          for _, f in ipairs(list) do
            if f:find("\n") then error("Use the Zwei app to combine paths containing newlines", 0) end
          end
          done { pv.combine { files = table.concat(list, "\n") } }
        end
      end,
    },
    {
      "Preview: Convert Selected Images",
      icon = "symbol:photo.on.rectangle",
      keywords = { "png", "jpeg", "heic", "format" },
      run = each(image, function(f) return pv.convert { file = f, format = zwei.opt.preview.format } end),
    },
    {
      "Preview: Convert Selected Images To…",
      icon = "symbol:photo.on.rectangle",
      run = function()
        local list = files(image, "images")
        local pick = zwei.pick({ "png", "jpeg", "heic", "tiff", "pdf" }, { title = "Convert To", icon = ICON })
        if not pick then return end
        local format = type(pick) == "table" and pick.title or pick
        batch(list, function(f) return pv.convert { file = f, format = format } end)
      end,
    },
    {
      "Preview: Resize Selected Images",
      icon = "symbol:arrow.down.right.and.arrow.up.left",
      keywords = { "scale", "shrink" },
      run = each(image, function(f) return pv.resize { file = f, size = zwei.opt.preview.size } end),
    },
    {
      "Preview: Rotate Selected Images",
      icon = "symbol:rotate.right",
      keywords = { "clockwise", "right" },
      run = rotate("90"),
    },
    {
      "Preview: Rotate Selected Images Left",
      icon = "symbol:rotate.left",
      keywords = { "counterclockwise" },
      run = rotate("270"),
    },
    { "Preview: Rotate Selected Images 180°", icon = "symbol:arrow.uturn.down", run = rotate("180") },
    {
      "Preview: Compress Selected PDFs",
      icon = "symbol:arrow.down.right.and.arrow.up.left",
      needs = "host",
      keywords = { "shrink", "reduce", "size" },
      run = each(pdf, function(f) return save_pdf("compress", { f }) end),
    },
    {
      "Preview: Extract PDF Pages…",
      icon = "symbol:doc.on.doc",
      needs = "host",
      keywords = { "split", "range" },
      run = function()
        local list = files(pdf, "PDFs")
        local pages =
          zwei.ask("Pages", { title = "Extract PDF Pages", placeholder = "Pages, like 1-3, 5", ok = "Extract" })
        if pages and pages ~= "" then batch(list, function(f) return save_pdf("extract", { f }, pages) end) end
      end,
    },
    {
      "Preview: PDF Page Count",
      icon = "symbol:number",
      run = function()
        local parts = {}
        for _, f in ipairs(files(pdf, "PDFs")) do
          parts[#parts + 1] = zwei.path.base(f) .. ": " .. tostring(pv.pages(f) or "?")
        end
        zwei.toast(table.concat(parts, "\n"), { icon = ICON })
      end,
    },
    {
      "Preview: Copy PDF Text",
      icon = "symbol:text.quote",
      keywords = { "extract" },
      run = function()
        local parts = {}
        for _, f in ipairs(files(pdf, "PDFs")) do
          local text = pv.text(f)
          if not text or not text:find("%S") then error("No text to copy in " .. zwei.path.base(f), 0) end
          parts[#parts + 1] = text
        end
        zwei.clip.copy(table.concat(parts, "\n\n"), { toast = "PDF text", icon = ICON })
      end,
    },
    {
      "Preview: Open Selection",
      icon = ICON,
      run = function()
        for _, f in ipairs(files(either)) do
          pv.open(f)
        end
      end,
    },
    {
      "Preview: Open Documents",
      icon = ICON,
      view = {
        title = "Preview Documents",
        icon = ICON,
        placeholder = "Search open documents",
        items = function() return K.items("preview", "documents") end,
        empty = { icon = "doc", title = "No Open Documents", subtitle = "Documents open in Preview appear here." },
      },
    },
  },
}
