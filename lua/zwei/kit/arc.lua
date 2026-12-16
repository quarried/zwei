return require("zwei.kit.browser").chromium {
  name = "arc",
  title = "Arc",
  url = "https://arc.net",
  arc = true,
  apps = { { "company.thebrowser.Browser", "Arc/User Data" } },
}
