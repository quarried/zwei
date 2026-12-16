local u = require("zwei.kit").util

local ID <const> = "com.apple.stocks"

return {
  name = "stocks",
  title = "Stocks",
  app = ID,
  summary = "Look up a ticker in Stocks",
  actions = {
    { "open", "Open Stocks", run = function() u.open(ID) end },
    {
      "show",
      "Show Symbol",
      params = { { "symbol", "string", hint = "AAPL" } },
      run = function(p) u.open(ID, "stocks://?symbol=" .. zwei.url.encode(p.symbol:upper())) end,
    },
  },
}
