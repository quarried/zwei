local u = require("zwei.kit").util

local FIELDS <const> = "number,title,url,repository,updatedAt,isDraft"

local function gh(args, o)
  table.insert(args, 1, "gh")
  return u.json(args, o or { timeout = 30 })
end

local function stamp(iso) return zwei.time.date(iso) or 0 end

local function text(s) return type(s) == "string" and s or nil end

local function issue(x)
  local r = type(x.repository) == "table" and x.repository or {}
  local repo = text(r.nameWithOwner) or text(r.name) or ""
  return {
    title = x.title,
    subtitle = repo .. "#" .. x.number .. " · " .. zwei.time.ago(stamp(x.updatedAt)),
    badge = x.isDraft and "draft" or nil,
    url = x.url,
    text = x.url,
    icon = "symbol:arrow.triangle.pull",
    run = function() zwei.open(x.url) end,
    actions = { { "Copy URL", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(x.url) end } },
  }
end

local function search(kind, flag)
  return function()
    return gh {
      "search",
      kind,
      flag,
      "--state=open",
      "--json",
      kind == "prs" and FIELDS or "number,title,url,repository,updatedAt",
      "--limit",
      "50",
    }
  end
end

local function html(api)
  return (text(api) or "")
    :gsub("^https://api%.github%.com/repos/", "https://github.com/")
    :gsub("/pulls/(%d+)$", "/pull/%1")
end

return {
  name = "gh",
  title = "GitHub CLI",
  cli = "gh",
  icon = "symbol:chevron.left.forwardslash.chevron.right",
  url = "https://cli.github.com",
  summary = "Pull requests, reviews, issues, repos and notifications",
  actions = {
    {
      "browse",
      "Open Repository",
      params = { { "dir", "file", "Repository", dir = true } },
      run = function(p) u.exec({ "gh", "browse" }, { cwd = p.dir }) end,
    },
    {
      "pr",
      "Create Pull Request",
      params = { { "dir", "file", "Repository", dir = true } },
      summary = "Opens the web form",
      run = function(p) u.exec({ "gh", "pr", "create", "--web" }, { cwd = p.dir, timeout = 60 }) end,
    },
    {
      "clone",
      "Clone",
      params = { { "repo", "string", hint = "owner/name" }, { "dir", "file", "Into", dir = true, default = "~" } },
      returns = "path of the clone",
      run = function(p)
        local dest = zwei.path.join(p.dir, p.repo:match("([^/]+)$"))
        u.exec({ "gh", "repo", "clone", p.repo, dest }, { timeout = 600 })
        return dest
      end,
    },
    { "user", "Signed-in User", returns = "login", run = function() return gh({ "api", "user" }).login end },
  },
  sources = {
    {
      "prs",
      "My Pull Requests",
      returns = "{number, title, url, repository, updatedAt, isDraft}",
      ttl = 120,
      run = search("prs", "--author=@me"),
      item = issue,
    },
    {
      "reviews",
      "Review Requests",
      returns = "{number, title, url, repository, updatedAt, isDraft}",
      ttl = 120,
      run = search("prs", "--review-requested=@me"),
      item = issue,
    },
    {
      "issues",
      "My Issues",
      returns = "{number, title, url, repository, updatedAt}",
      ttl = 120,
      run = search("issues", "--assignee=@me"),
      item = function(x)
        local it = issue(x)
        it.icon = "symbol:smallcircle.filled.circle"
        return it
      end,
    },
    {
      "repos",
      "Repositories",
      params = { { "owner", "string", opt = true } },
      returns = "{name, nameWithOwner, url, description}",
      ttl = 600,
      run = function(p)
        local args =
          { "repo", "list", "--limit", "200", "--json", "name,nameWithOwner,url,description,isPrivate,updatedAt" }
        if p.owner then table.insert(args, 3, p.owner) end
        return gh(args)
      end,
      item = function(r)
        return {
          title = r.nameWithOwner,
          subtitle = text(r.description),
          url = r.url,
          text = r.url,
          badge = r.isPrivate and "private" or nil,
          icon = "symbol:book.closed",
          run = function() zwei.open(r.url) end,
        }
      end,
    },
    {
      "notifications",
      "Notifications",
      returns = "{title, url, repo, reason, type}",
      ttl = 120,
      run = function()
        local out = {}
        for _, n in ipairs(gh { "api", "notifications" }) do
          local sub = type(n.subject) == "table" and n.subject or {}
          local repo = type(n.repository) == "table" and n.repository or {}
          local url = html(sub.url)
          out[#out + 1] = {
            title = text(sub.title) or "Notification",
            type = text(sub.type),
            reason = text(n.reason),
            repo = text(repo.full_name),
            url = url ~= "" and url or text(repo.html_url) or "https://github.com/notifications",
          }
        end
        return out
      end,
      item = function(n)
        return {
          title = n.title,
          subtitle = zwei.str.join(" · ", n.repo, n.reason),
          badge = n.type,
          url = n.url,
          icon = "symbol:bell",
          run = function() zwei.open(n.url) end,
        }
      end,
    },
  },
}
