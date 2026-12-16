local u = require("zwei.kit").util

local ID <const> = "com.apple.Preview"

local DOCS <const> = [[
var app = Application("com.apple.Preview");
if (!app.running()) return [];
return app.documents().map(function (d) { return { name: d.name(), path: d.path() }; });]]

local COMBINE <const> = [[
ObjC.import("Quartz");
var out = $.PDFDocument.alloc.init;
for (var i = 1; i < argv.length; i++) {
  var doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(argv[i]));
  if (!doc || doc.isNil()) throw new Error("can't read " + argv[i]);
  if (doc.isLocked || !doc.pageCount) throw new Error("unlock the PDF and check its pages: " + argv[i]);
  for (var p = 0; p < doc.pageCount; p++) {
    var page = doc.pageAtIndex(p);
    if (!page || page.isNil()) throw new Error("can't read page " + (p + 1) + " of " + argv[i]);
    out.insertPageAtIndex(page, out.pageCount);
  }
}
if (!out.writeToFile(argv[0])) throw new Error("can't write " + argv[0]);
return argv[0];]]

local PAGES <const> = [[
ObjC.import("Quartz");
var doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(argv[0]));
return doc && !doc.isNil() ? doc.pageCount : null;]]

local TEXT <const> = [[
ObjC.import("Quartz");
var doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(argv[0]));
return doc && !doc.isNil() ? ObjC.unwrap(doc.string) : null;]]

local FORMATS <const> = { "png", "jpeg", "heic", "tiff", "pdf" }

local sibling = u.sibling

local function publish(out, write)
  if zwei.fs.exists(out) then error("File already exists: " .. out, 0) end
  local dir = zwei.path.dir(out)
  if dir:sub(1, 1) ~= "/" then dir = "./" .. dir end
  local temp <close> = assert(zwei.fs._stage(dir))
  local ext = zwei.path.ext(out)
  local stage = zwei.path.join(temp.path, "output" .. (ext and ("." .. ext) or ""))
  write(stage, temp.path)
  local ok, err, collision = zwei.fs.move(stage, out, { exclusive = true })
  if not ok then error(collision and ("File already exists: " .. out) or err, 0) end
  return out
end

local function combine(files, out)
  return publish(out, function(stage, dir)
    local args = { stage }
    for i, f in ipairs(files) do
      local pdf = f
      if (zwei.path.ext(f) or ""):lower() ~= "pdf" then
        pdf = zwei.path.join(dir, "input " .. i .. ".pdf")
        u.sh { "sips", "-s", "format", "pdf", f, "--out", pdf }
      end
      args[#args + 1] = pdf
    end
    u.jxa(COMBINE, table.unpack(args))
  end)
end

local function files(s)
  local out = {}
  for f in tostring(s):gmatch("[^\n]+") do
    out[#out + 1] = zwei.path.expand(f)
  end
  return out
end

return {
  name = "preview",
  title = "Preview",
  app = ID,
  summary = "Open, combine and convert PDFs and images",
  actions = {
    { "open", "Open in Preview", params = { { "file", "file" } }, run = function(p) u.open(ID, p.file) end },
    {
      "combine",
      "Combine into PDF",
      returns = "path of the new PDF",
      params = { { "files", "string", hint = "one path per line; PDFs and images" }, { "out", "file", opt = true } },
      run = function(p)
        local list = files(p.files)
        if #list == 0 then error("no files", 0) end
        return combine(list, p.out or sibling(list[1], "pdf", " combined"))
      end,
    },
    {
      "convert",
      "Convert Image",
      returns = "path of the converted file",
      params = { { "file", "file" }, { "format", "enum", choices = FORMATS } },
      run = function(p)
        local ext = p.format == "jpeg" and "jpg" or p.format
        local out = sibling(p.file, ext)
        return publish(out, function(stage) u.sh { "sips", "-s", "format", p.format, p.file, "--out", stage } end)
      end,
    },
    {
      "resize",
      "Resize Image",
      returns = "path of the resized copy",
      params = { { "file", "file" }, { "size", "number", hint = "longest side in pixels" } },
      run = function(p)
        local ext, size = zwei.path.ext(p.file), math.floor(p.size)
        if size < 1 then error("Enter a positive image size", 0) end
        if not ext then error("The image needs a file extension", 0) end
        local out = sibling(p.file, ext, " " .. size)
        return publish(out, function(stage) u.sh { "sips", "-Z", tostring(size), p.file, "--out", stage } end)
      end,
    },
    {
      "rotate",
      "Rotate Image",
      params = { { "file", "file" }, { "degrees", "enum", choices = { "90", "180", "270" } } },
      summary = "Rotates in place",
      confirm = "Replace the original with the rotated image?",
      run = function(p) u.sh { "sips", "-r", p.degrees, p.file } end,
    },
    {
      "pages",
      "Page Count",
      params = { { "file", "file" } },
      returns = "number of PDF pages",
      run = function(p) return u.jxa(PAGES, p.file) end,
    },
    {
      "text",
      "Extract PDF Text",
      params = { { "file", "file" } },
      returns = "plain text",
      run = function(p) return u.jxa(TEXT, p.file) end,
    },
  },
  sources = {
    {
      "documents",
      "Open Documents",
      returns = "{name, path}",
      ttl = 3,
      run = function() return u.jxa(DOCS) or {} end,
      item = function(d) return { title = d.name, subtitle = zwei.path.short(d.path or ""), file = d.path } end,
    },
  },
}
