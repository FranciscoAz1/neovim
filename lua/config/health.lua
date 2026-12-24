-- :checkhealth config — is everything this setup leans on in place?

local M = {}

local function version(cmd)
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true }):wait(5000)
  end)
  if not ok or res.code ~= 0 then
    return nil
  end
  return vim.split(vim.trim(res.stdout), "\n")[1]
end

local tools = {
  { "git", "plugin installs", required = true },
  { "rg", "<leader>fg, <leader>fw and <leader>fR", required = true },
  { "tree-sitter", "building parsers", required = true },
  { "cc", "building parsers", required = true },
  { "node", "most language servers and prettier" },
  { "npm", "installing them" },
  { "claude", "<leader>a… (AI)" },
  { "lazygit", "<leader>gg" },
  { "tmux", "sessions that survive a dropped connection", args = "-V" },
}

function M.check()
  local health = vim.health

  health.start("Tools")
  for _, tool in ipairs(tools) do
    local name, use = tool[1], tool[2]
    if vim.fn.executable(name) ~= 1 then
      health[tool.required and "error" or "warn"](name .. " not found — needed for " .. use, "Run install.sh again")
    else
      local v = version({ name, tool.args or "--version" })
      if v then
        health.ok(name .. ": " .. v:sub(1, 80))
      else
        health.error(name .. " is installed but does not run")
      end
    end
  end

  health.start("Tree-sitter parsers")
  local missing = require("config.parsers").missing()
  if #missing == 0 then
    health.ok("All installed")
  else
    health.warn("Missing: " .. table.concat(missing, ", "), ":TSInstallMissing")
  end

  health.start("Machine")
  local gb = 1024 ^ 3
  local total, free = vim.uv.get_total_memory() / gb, vim.uv.get_free_memory() / gb
  local text = ("%.1f GB of memory, %.1f GB free — building with %d job(s) at a time"):format(
    total, free, require("config.machine").jobs())
  if total < 1.8 then
    health.warn(text, "Language servers may get killed. Add swap — see the README's Oracle Linux notes.")
  else
    health.ok(text)
  end
  local stat = vim.uv.fs_statfs(vim.fn.stdpath("data"))
  if stat then
    local free_gb = stat.bavail * stat.bsize / gb
    health[free_gb < 1 and "warn" or "ok"](("%.1f GB of disk free for plugins and language servers"):format(free_gb))
  end
  if (vim.env.SSH_CONNECTION or "") ~= "" and not vim.env.TMUX then
    health.warn("Connected over SSH without tmux", "Start tmux first: work then survives a dropped connection")
  end
end

return M
