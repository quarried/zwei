local K = require "zwei.kit"
local C = K.command

local function apple(query)
  local items = {
    {
      title = "Open Passwords",
      subtitle = "Unlock with Touch ID, then search there",
      icon = "bundle:com.apple.Passwords",
      run = function() K.run("passwords", "open") end,
    },
  }
  if query ~= "" then
    items[1].title = "Open Passwords and Copy “" .. query .. "”"
    items[1].run = function()
      if
        not zwei.clip.copy(
          query,
          { concealed = true, toast = false, clear = zwei.option.get("passwords.clear_after", 30) }
        )
      then
        zwei.fail("Could not copy the search term")
      end
      K.run("passwords", "open")
      zwei.toast("Press ⌘F in Passwords and paste")
    end
  end
  items[#items + 1] = {
    title = "AutoFill in Safari and other browsers",
    icon = "symbol:info.circle",
    subtitle = "Passwords fills logins in Safari, and in Chrome, Edge and Firefox with the iCloud Passwords extension",
    disabled = true,
  }
  return items
end

return {
  name = "passwords",
  title = "Passwords",
  icon = "symbol:key",
  order = 30,
  summary = "1Password items and Apple Passwords, without leaving secrets behind",
  options = {
    {
      "clear_after",
      30,
      type = "int",
      min = 0,
      max = 600,
      step = 5,
      unit = "s",
      title = "Clear Copied Secrets After",
      group = "General",
    },
  },
  commands = {
    C("onepassword", "items", {
      title = "Search 1Password",
      icon = "bundle:com.1password.1password",
      keywords = { "password", "login", "otp", "1p" },
    }),
    {
      "Search Apple Passwords",
      icon = "bundle:com.apple.Passwords",
      needs = "app:com.apple.Passwords",
      keywords = { "password", "keychain", "login" },
      view = function() return { title = "Passwords", placeholder = "Site or account", query = apple } end,
    },
    C("passwords", "otp", {
      title = "Add Verification Code to Passwords",
      defaults = { url = zwei.clip._otp },
      keywords = { "2fa", "totp", "otpauth" },
    }),
    {
      "Clear Copied Secret",
      icon = "symbol:lock.slash",
      needs = "host",
      keywords = { "clipboard", "password", "code" },
      subtitle = "Only the last secret copied by Zwei",
      run = function()
        local cleared = _zwei_native.host("clip.clear_secret", {})
        zwei.toast(cleared and "Cleared the copied secret" or "No secret from Zwei on the clipboard")
      end,
    },
  },
}
