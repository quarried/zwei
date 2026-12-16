return require("zwei.kit.browser").chromium {
  name = "edge",
  title = "Microsoft Edge",
  url = "https://www.microsoft.com/edge",
  apps = {
    { "com.microsoft.edgemac", "Microsoft Edge" },
    { "com.microsoft.edgemac.Beta", "Microsoft Edge Beta" },
    { "com.microsoft.edgemac.Dev", "Microsoft Edge Dev" },
    { "com.microsoft.edgemac.Canary", "Microsoft Edge Canary" },
  },
}
