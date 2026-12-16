local NAME <const> = "example_normalize_tags"
local ICON <const> = "symbol:tag"

local function tags(text)
  local out, seen = {}, {}
  for entry in text:gmatch("[^,\n]+") do
    local tag = zwei.str.slug(entry)
    if tag ~= "" and not seen[tag] then
      seen[tag] = true
      out[#out + 1] = tag
    end
  end
  table.sort(out)
  return out
end

---@type zwei.Package
return {
  name = NAME,
  title = "Normalize Tags",
  icon = ICON,
  commands = {
    {
      "Normalize a Tag List",
      icon = ICON,
      run = function()
        local text = zwei.ask("Normalize Tags", { placeholder = "project name, next step, project-name" })
        if text then zwei.clip.set(table.concat(tags(text), ", ")) end
      end,
    },
  },
  setup = function()
    require("zwei.flow").kind(NAME, {
      title = "Normalize Tags",
      icon = "tag",
      group = "Text",
      keywords = "slug split dedupe",
      summary = "Turns comma- or newline-separated text into a sorted list of unique tags",
      run = function(input) return tags(tostring(input or "")) end,
    })
  end,
}
