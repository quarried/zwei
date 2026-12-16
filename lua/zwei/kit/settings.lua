local u = require("zwei.kit").util

local ID <const> = "com.apple.systempreferences"

local PANES <const> = {
  { "wifi", "Wi-Fi", "com.apple.wifi-settings-extension" },
  { "bluetooth", "Bluetooth", "com.apple.BluetoothSettings" },
  { "network", "Network", "com.apple.Network-Settings.extension" },
  { "vpn", "VPN", "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension" },
  { "battery", "Battery", "com.apple.Battery-Settings.extension" },
  { "general", "General", "com.apple.systempreferences.GeneralSettings" },
  { "about", "About", "com.apple.SystemProfiler.AboutExtension" },
  { "update", "Software Update", "com.apple.Software-Update-Settings.extension" },
  { "storage", "Storage", "com.apple.settings.Storage" },
  { "airdrop", "AirDrop & Handoff", "com.apple.AirDrop-Handoff-Settings.extension" },
  { "loginitems", "Login Items & Extensions", "com.apple.LoginItems-Settings.extension" },
  { "language", "Language & Region", "com.apple.Localization-Settings.extension" },
  { "datetime", "Date & Time", "com.apple.Date-Time-Settings.extension" },
  { "sharing", "Sharing", "com.apple.Sharing-Settings.extension" },
  { "timemachine", "Time Machine", "com.apple.Time-Machine-Settings.extension" },
  { "transfer", "Transfer or Reset", "com.apple.Transfer-Reset-Settings.extension" },
  { "startup", "Startup Disk", "com.apple.Startup-Disk-Settings.extension" },
  { "appearance", "Appearance", "com.apple.Appearance-Settings.extension" },
  { "accessibility", "Accessibility", "com.apple.Accessibility-Settings.extension" },
  { "controlcenter", "Control Center", "com.apple.ControlCenter-Settings.extension" },
  { "siri", "Apple Intelligence & Siri", "com.apple.Siri-Settings.extension" },
  { "spotlight", "Spotlight", "com.apple.Spotlight-Settings.extension" },
  { "privacy", "Privacy & Security", "com.apple.settings.PrivacySecurity.extension" },
  { "desktop", "Desktop & Dock", "com.apple.Desktop-Settings.extension" },
  { "displays", "Displays", "com.apple.Displays-Settings.extension" },
  { "wallpaper", "Wallpaper", "com.apple.Wallpaper-Settings.extension" },
  { "screensaver", "Screen Saver", "com.apple.ScreenSaver-Settings.extension" },
  { "notifications", "Notifications", "com.apple.Notifications-Settings.extension" },
  { "sound", "Sound", "com.apple.Sound-Settings.extension" },
  { "focus", "Focus", "com.apple.Focus-Settings.extension" },
  { "screentime", "Screen Time", "com.apple.Screen-Time-Settings.extension" },
  { "lockscreen", "Lock Screen", "com.apple.Lock-Screen-Settings.extension" },
  { "touchid", "Touch ID & Password", "com.apple.Touch-ID-Settings.extension" },
  { "users", "Users & Groups", "com.apple.Users-Groups-Settings.extension" },
  { "passwords", "Passwords", "com.apple.Passwords-Settings.extension" },
  { "accounts", "Internet Accounts", "com.apple.Internet-Accounts-Settings.extension" },
  { "appleid", "Apple Account", "com.apple.systempreferences.AppleIDSettings" },
  { "family", "Family", "com.apple.Family-Settings.extension" },
  { "gamecenter", "Game Center", "com.apple.Game-Center-Settings.extension" },
  { "controllers", "Game Controllers", "com.apple.Game-Controller-Settings.extension" },
  { "wallet", "Wallet & Apple Pay", "com.apple.WalletSettingsExtension" },
  { "keyboard", "Keyboard", "com.apple.Keyboard-Settings.extension" },
  { "mouse", "Mouse", "com.apple.Mouse-Settings.extension" },
  { "trackpad", "Trackpad", "com.apple.Trackpad-Settings.extension" },
  { "printers", "Printers & Scanners", "com.apple.Print-Scan-Settings.extension" },
  { "profiles", "Device Management", "com.apple.Profiles-Settings.extension" },
}

local PRIVACY <const> = {
  accessibility = "Privacy_Accessibility",
  screen = "Privacy_ScreenCapture",
  automation = "Privacy_Automation",
  disk = "Privacy_AllFiles",
  camera = "Privacy_Camera",
  microphone = "Privacy_Microphone",
  location = "Privacy_LocationServices",
  contacts = "Privacy_Contacts",
  calendars = "Privacy_Calendars",
  reminders = "Privacy_Reminders",
  photos = "Privacy_Photos",
  input = "Privacy_ListenEvent",
  files = "Privacy_FilesAndFolders",
  bluetooth = "Privacy_Bluetooth",
  developer = "Privacy_DevTools",
}

local names, privacy = {}, {}
for i, p in ipairs(PANES) do
  names[i] = p[1]
end
for k in pairs(PRIVACY) do
  privacy[#privacy + 1] = k
end
table.sort(privacy)

local function find(key)
  local want = key:lower():gsub("[^%w]", "")
  for _, p in ipairs(PANES) do
    if p[1] == want or p[2]:lower():gsub("[^%w]", "") == want then return p end
  end
end

local function open(id) u.sh { "open", "x-apple.systempreferences:" .. id } end

return {
  name = "settings",
  title = "System Settings",
  app = ID,
  summary = "Open any settings pane or privacy list",
  actions = {
    {
      "open",
      "Open Pane",
      params = { { "pane", "enum", choices = names } },
      run = function(p) open(u.need(find(p.pane), "unknown pane " .. p.pane)[3]) end,
    },
    {
      "privacy",
      "Open Privacy List",
      params = { { "kind", "enum", choices = privacy } },
      run = function(p) open("com.apple.preference.security?" .. PRIVACY[p.kind]) end,
    },
  },
  sources = {
    {
      "panes",
      "Settings Panes",
      returns = "{key, title, id}",
      ttl = 3600,
      run = function()
        local out = {}
        for i, p in ipairs(PANES) do
          out[i] = { key = p[1], title = p[2], id = p[3] }
        end
        return out
      end,
      item = function(p)
        return {
          title = p.title,
          icon = "symbol:gearshape",
          keywords = { p.key },
          run = function() open(p.id) end,
          actions = {
            {
              "Copy Settings Link",
              key = "cmd+shift+c",
              icon = "symbol:link",
              run = function() zwei.clip.copy("x-apple.systempreferences:" .. p.id) end,
            },
          },
        }
      end,
    },
  },
}
