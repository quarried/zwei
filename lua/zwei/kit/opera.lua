return require("zwei.kit.browser").chromium {
  name = "opera",
  title = "Opera",
  url = "https://www.opera.com/download",
  apps = {
    { "com.operasoftware.Opera", "com.operasoftware.Opera" },
    { "com.operasoftware.OperaNext", "com.operasoftware.OperaNext" },
    { "com.operasoftware.OperaDeveloper", "com.operasoftware.OperaDeveloper" },
  },
}
