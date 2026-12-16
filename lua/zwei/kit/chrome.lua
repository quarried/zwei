return require("zwei.kit.browser").chromium {
  name = "chrome",
  title = "Google Chrome",
  url = "https://www.google.com/chrome/",
  apps = {
    { "com.google.Chrome", "Google/Chrome" },
    { "com.google.Chrome.beta", "Google/Chrome Beta" },
    { "com.google.Chrome.dev", "Google/Chrome Dev" },
    { "com.google.Chrome.canary", "Google/Chrome Canary" },
  },
}
