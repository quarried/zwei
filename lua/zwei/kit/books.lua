local u = require("zwei.kit").util

local ID <const> = "com.apple.iBooksX"

return {
  name = "books",
  title = "Books",
  app = ID,
  summary = "Open Books and add EPUB or PDF files",
  actions = {
    { "open", "Open Books", run = function() u.open(ID) end },
    {
      "add",
      "Add to Library",
      params = { { "file", "file", hint = "EPUB or PDF" } },
      run = function(p) u.open(ID, p.file) end,
    },
    { "store", "Open Book Store", run = function() u.open(ID, "ibooks://") end },
  },
}
