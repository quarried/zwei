local u = require("zwei.kit").util

local ID <const> = "com.apple.Passwords"

return {
  name = "passwords",
  title = "Passwords",
  app = ID,
  summary = "Open Passwords or add a verification code",
  actions = {
    { "open", "Open Passwords", run = function() u.open(ID) end },
    {
      "otp",
      "Add Verification Code",
      params = { { "url", "url", hint = "otpauth:// link", secret = true } },
      run = function(p)
        local url = zwei.url._verification(p.url)
        local kind = url and url:lower():match("^otpauth://([ht]otp)/[^%s?#]+%?")
        if not kind or url:find("[%s%c]") then zwei.fail("Enter an otpauth://totp/ or otpauth://hotp/ link") end
        local secret = zwei.url.parse(url).query.secret
        if not secret or not secret:find("%S") then zwei.fail("Enter a verification link containing a secret") end
        if zwei.headless or not zwei._task.current() then
          zwei.fail("Add verification codes from the Zwei app in a task")
        end
        if not zwei.win._host("passwords.otp", { url = url }) then
          zwei.fail("Could not open the verification link. Check that Passwords is installed.")
        end
      end,
    },
  },
}
