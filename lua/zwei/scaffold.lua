local name <const> = "{name}"
local title <const> = "{title}" ~= "" and "{title}" or name

---@type zwei.Package
return {
  name = name,
  title = title,
  icon = "symbol:sparkles",
  options = {
    { "greeting", "Hello", title = "Greeting" },
  },
  commands = {
    {
      title .. ": Say Hello",
      icon = "symbol:hand.wave",
      run = function()
        local greeting = zwei.opt[name].greeting
        zwei.log(greeting)
        zwei.toast(greeting)
      end,
    },
  },
}
