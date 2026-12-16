local u = require("zwei.kit").util

local ID <const> = "com.apple.Maps"

local MODES <const> = { driving = "d", walking = "w", transit = "r", cycling = "c" }

return {
  name = "maps",
  title = "Maps",
  app = ID,
  summary = "Search places and get directions",
  actions = {
    {
      "search",
      "Search Maps",
      params = { { "query", "string" } },
      run = function(p) u.open(ID, zwei.url.build("maps://", { q = p.query })) end,
    },
    {
      "directions",
      "Directions",
      params = {
        { "to", "string", "Destination" },
        { "from", "string", opt = true, hint = "blank for here" },
        { "mode", "enum", choices = { "driving", "walking", "transit", "cycling" }, default = "driving" },
      },
      run = function(p) u.open(ID, zwei.url.build("maps://", { daddr = p.to, saddr = p.from, dirflg = MODES[p.mode] })) end,
    },
    {
      "show",
      "Show Location",
      params = { { "lat", "number" }, { "lon", "number" }, { "label", "string", opt = true } },
      run = function(p)
        if math.abs(p.lat + 0.0) > 90 or math.abs(p.lon + 0.0) > 180 then
          error("Check the latitude and longitude", 0)
        end
        u.open(ID, zwei.url.build("maps://", { ll = p.lat .. "," .. p.lon, q = p.label }))
      end,
    },
  },
}
