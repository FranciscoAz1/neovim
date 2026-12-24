-- Everything that would otherwise happen in the background on the first
-- launches, done up front and waited for. install.sh runs it headless:
--
--   nvim --headless "+lua require('config.bootstrap').run()" +qa
--
-- Exits non-zero when something could not be installed. Safe to repeat: only
-- what is missing gets installed.

local M = {}

-- Formatters used by lua/plugins/format.lua. The language servers are listed
-- in lua/plugins/lsp.lua; both sets are installed from here.
M.formatters = { "prettier", "stylua", "ruff" }

local function say(msg)
  io.stdout:write(msg .. "\n")
end

local function install_parsers()
  if vim.fn.exists(":TSInstallMissing") ~= 2 then
    say("nvim-treesitter is not loaded; skipping parsers")
    return false
  end
  return require("config.parsers").install_missing({ wait = true })
end

local function missing_mason_packages()
  require("lazy").load({ plugins = { "nvim-lspconfig" } }) -- brings in mason + mason-lspconfig
  local registry = require("mason-registry")
  registry.refresh()

  local names = vim.list_extend({}, M.formatters)
  local to_package = require("mason-lspconfig").get_mappings().lspconfig_to_package
  for _, server in ipairs(require("mason-lspconfig.settings").current.ensure_installed) do
    table.insert(names, to_package[server] or server)
  end
  return vim.tbl_filter(function(name)
    return not registry.is_installed(name)
  end, names)
end

function M.run()
  local ok, parsers = pcall(install_parsers)
  if not ok then
    say("tree-sitter parsers: " .. tostring(parsers))
  end
  local failed = not (ok and parsers)

  local ok_mason, names = pcall(missing_mason_packages)
  if not ok_mason then
    say("mason: " .. tostring(names))
    failed = true
  elseif #names > 0 then
    say("\nInstalling with Mason: " .. table.concat(names, ", "))
    -- Headless, :MasonInstall blocks until done and exits 1 itself on failure
    vim.cmd("MasonInstall " .. table.concat(names, " "))
  end

  if failed then
    vim.cmd("cquit 1")
  end
end

return M
