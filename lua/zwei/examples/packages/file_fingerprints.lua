local ICON <const> = "symbol:number.square"

---@async
---@param payload zwei.Payload
local function fingerprints(payload)
  local items = {}
  for _, path in ipairs(payload.files or {}) do
    local stat = zwei.fs.stat(path)
    if stat and not stat.dir then
      local result = zwei.proc.run { "shasum", "-a", "256", "--", path }
      local hash = result.ok and result.stdout:match("^\\?([0-9a-f]+)") or nil

      if hash and #hash == 64 then
        items[#items + 1] = {
          title = zwei.path.base(path),
          subtitle = hash,
          text = hash,
          action = "Copy SHA-256",
          run = function() zwei.clip.set(hash) end,
        }
      else
        items[#items + 1] = { title = zwei.path.base(path), disabled = "Could not read this file" }
      end
    end
  end
  zwei.push {
    title = "SHA-256 Checksums",
    icon = ICON,
    items = items,
    empty = { icon = ICON, title = "No Files to Check" },
  }
end

---@type zwei.Package
return {
  name = "example_file_fingerprints",
  title = "File Fingerprints",
  icon = ICON,
  actions = {
    {
      "File Fingerprints (SHA-256)",
      accepts = { "files" },
      icon = ICON,
      needs = "cli:shasum",
      run = fingerprints,
    },
  },
}
