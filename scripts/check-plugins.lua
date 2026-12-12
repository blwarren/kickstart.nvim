-- Run with nvim -l from the checkout, before accepting updates and again before committing.
local function run(...)
  local result = vim.system({ ... }, { text = true }):wait()
  assert(result.code == 0, result.stderr)
  return vim.trim(result.stdout)
end

local function github(path, filter) return run('gh', 'api', '--hostname', 'github.com', 'repos/' .. path, '--jq', filter) end

-- Gitlinks pin dependencies outside the vim.pack lockfile. GitHub resolves relative submodule URLs.
local function submodules(repo, rev)
  local modules = {}
  if not rev then return modules end
  local tree = github(repo .. '/git/trees/' .. rev .. '?recursive=1', '{truncated, links: [.tree[] | select(.mode == "160000")]}')
  local data = vim.json.decode(tree)
  assert(data.truncated == false, 'Incomplete Git tree for ' .. repo)
  for _, link in ipairs(data.links) do
    local path = vim.uri_encode(link.path, 'rfc3986')
    local url = github(repo .. '/contents/' .. path .. '?ref=' .. rev, '.git_url')
    local source = url:match('^https://api%.github%.com/repos/([^/]+/[^/]+)/git/trees/' .. link.sha .. '$')
    modules[link.path] = { repo = assert(source, 'Unknown submodule source for ' .. link.path), rev = link.sha }
  end
  return modules
end

local function check(repo, rev, base)
  assert(repo:match '^[%w_.-]+/[%w_.-]+$' and #rev == 40 and rev:match '^%x+$', 'Expected a GitHub owner/repo and full commit SHA')
  if rev == base then return end

  -- Use the hosting service's publication time. Git allows authors to set commit dates.
  local filter = ('[.[] | select(.after == "%s") | .timestamp | fromdateiso8601] | min'):format(rev)
  local published = tonumber(github(repo .. '/activity?per_page=100', filter))
  assert(published, 'No publication time in recent GitHub activity for ' .. repo .. '@' .. rev)
  assert(os.time() - published >= 168 * 3600, repo .. '@' .. rev .. ' is less than seven days old')

  local before = submodules(repo, base)
  for path, child in pairs(submodules(repo, rev)) do
    local old = before[path]
    check(child.repo, child.rev, old and old.repo == child.repo and old.rev)
  end
  print('Verified ' .. repo .. '@' .. rev)
end

local lock = 'nvim-pack-lock.json'
local function read(path) return vim.json.decode(table.concat(vim.fn.readfile(path), '\n')).plugins end
local current = read(lock)
if arg[2] then
  local previous
  for _, plugin in pairs(current) do
    if plugin.src == 'https://github.com/' .. arg[1] then previous = plugin.rev end
  end
  check(arg[1], arg[2], previous)
else
  local baseline = arg[1] and read(arg[1]) or vim.json.decode(run('git', 'show', 'HEAD:' .. lock)).plugins
  for name, plugin in pairs(current) do
    local repo = assert(plugin.src:match '^https://github%.com/(.+)$', 'Expected GitHub source for ' .. name)
    local old = baseline[name]
    check(repo, plugin.rev, old and old.src == plugin.src and old.rev)
  end
end
print 'Plugin age check passed'
