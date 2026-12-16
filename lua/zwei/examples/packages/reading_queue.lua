local NAME <const> = "example_reading_queue"
local ICON <const> = "symbol:bookmark"

local function queue() return zwei.store(NAME).links or {} end

local function remember(url, title)
  local parsed = zwei.url.parse(url)
  local scheme = parsed and parsed.scheme:lower()
  if
    (scheme ~= "http" and scheme ~= "https")
    or parsed.host == ""
    or not url:match("^[%a]+://[^/%s?#]")
    or url:find("%s")
  then
    zwei.toast("Enter an HTTP or HTTPS link", { kind = "warn" })
    return
  end
  local links = queue()
  for _, link in ipairs(links) do
    if link.url == url then return zwei.toast("Already in Reading Queue") end
  end
  links[#links + 1] = { url = url, title = title ~= "" and title or parsed.host }
  zwei.store(NAME).links = links
  zwei.toast("Saved to Reading Queue")
end

local function remove(url)
  zwei.store(NAME).links = zwei.tbl.filter(queue(), function(link) return link.url ~= url end)
end

local function items()
  local out = {}
  for _, link in ipairs(queue()) do
    out[#out + 1] = {
      id = link.url,
      title = link.title,
      subtitle = link.url,
      url = link.url,
      icon = ICON,
      action = "Open",
      keywords = { link.url },
      run = function() zwei.open(link.url) end,
      actions = {
        { "Copy Link", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(link.url) end },
        { "Remove from Queue", icon = "symbol:minus.circle", run = function() remove(link.url) end },
      },
    }
  end
  return out
end

---@type zwei.Package
return {
  name = NAME,
  title = "Reading Queue",
  icon = ICON,
  commands = {
    {
      "Browse Reading Queue",
      icon = ICON,
      view = {
        title = "Reading Queue",
        items = items,
        empty = {
          icon = ICON,
          title = "Reading Queue is Empty",
          subtitle = "Use Save Link to Reading Queue to add a link.",
        },
      },
    },
    {
      "Save Link to Reading Queue",
      icon = ICON,
      run = function()
        local v = zwei.form({ "URL", "Title" }, { title = "Save Link", ok = "Save" })
        if v then remember(zwei.str.trim(v.URL), zwei.str.trim(v.Title)) end
      end,
    },
  },
  actions = {
    {
      "Save Link to Reading Queue",
      accepts = { "url" },
      icon = ICON,
      run = function(p) remember(p.url, p.title or "") end,
    },
  },
}
