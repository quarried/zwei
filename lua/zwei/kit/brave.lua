return require("zwei.kit.browser").chromium {
  name = "brave",
  title = "Brave",
  url = "https://brave.com/download/",
  apps = {
    { "com.brave.Browser", "BraveSoftware/Brave-Browser" },
    { "com.brave.Browser.beta", "BraveSoftware/Brave-Browser-Beta" },
    { "com.brave.Browser.nightly", "BraveSoftware/Brave-Browser-Nightly" },
  },
}
