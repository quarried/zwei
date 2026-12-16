local u = require("zwei.kit").util

return {
  name = "jq",
  title = "jq",
  cli = "jq",
  icon = "symbol:curlybraces",
  url = "https://jqlang.org",
  summary = "Query and reshape JSON",
  actions = {
    {
      "query",
      "Query JSON",
      params = {
        { "filter", "string", hint = ".items[].name" },
        { "json", "string", "Input" },
        { "raw", "bool", "Raw Strings", default = true },
      },
      returns = "jq output",
      run = function(p) return u.exec({ "jq", p.raw and "-r" or "-c", p.filter }, { stdin = p.json }) end,
    },
    {
      "file",
      "Query File",
      params = { { "filter", "string" }, { "path", "file" }, { "raw", "bool", "Raw Strings", default = true } },
      returns = "jq output",
      run = function(p) return u.exec { "jq", p.raw and "-r" or "-c", p.filter, p.path } end,
    },
    {
      "format",
      "Pretty Print",
      params = { { "json", "string", "Input" } },
      returns = "formatted JSON",
      run = function(p) return u.exec({ "jq", "." }, { stdin = p.json }) end,
    },
  },
}
