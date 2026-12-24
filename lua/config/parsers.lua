-- Which tree-sitter parsers this config wants, and installing the ones that
-- are missing. Used at startup by lua/plugins/treesitter.lua and, waiting for
-- the result, by lua/config/bootstrap.lua.

local M = {}

M.list = {
  "bash",
  "c",
  "cpp",
  "css",
  "diff",
  "git_config",
  "gitcommit",
  "gitignore",
  "html",
  "javascript",
  "json",
  "lua",
  "luadoc",
  "make",
  "markdown",
  "markdown_inline",
  "python",
  "query",
  "regex",
  "toml",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
  "yaml",
}

-- Only compile parsers that are genuinely missing. The runtime-file check
-- also catches the ones Neovim bundles (c, lua, markdown, query, vim,
-- vimdoc), so we never rebuild those. Without this guard a parser that
-- fails to build would be retried on every single startup.
-- `.*` rather than `.so`: on Windows parsers (including the bundled ones)
-- are `.dll`, and a `.so`-only check would try to rebuild all of them.
function M.missing()
  return vim.tbl_filter(function(lang)
    return #vim.api.nvim_get_runtime_file("parser/" .. lang .. ".*", false) == 0
  end, M.list)
end

-- Returns nil if the tree-sitter CLI runs, else a short reason. Being on
-- PATH isn't enough: prebuilt releases need a recent glibc (v0.26+ wants
-- 2.39) and on older distros the binary exists but can't start.
local function cli_problem()
  if vim.fn.executable("tree-sitter") ~= 1 then
    return "not found"
  end
  local ok, res = pcall(function()
    return vim.system({ "tree-sitter", "--version" }, { text = true }):wait(5000)
  end)
  if ok and res.code == 0 then
    return nil
  end
  local err = ok and (res.stderr or "") or tostring(res)
  return "won't run: " .. (vim.split(vim.trim(err), "\n")[1] or "unknown error")
end

local function warn_cli(problem, missing)
  -- Without a working CLI every build fails. Warn once instead of spamming
  -- one error per parser on every startup.
  local hint = "Install it (e.g. :MasonInstall tree-sitter-cli) plus a C compiler, then restart."
  if problem:find("GLIBC", 1, true) then
    hint = "The prebuilt binary needs a newer glibc than this system has. Build it locally"
      .. " with `cargo install --locked tree-sitter-cli` (and remove any Mason copy), then restart."
  end
  vim.notify(
    "tree-sitter CLI " .. problem .. "\nSkipping install of: " .. table.concat(missing, ", ") .. "\n" .. hint,
    vim.log.levels.WARN
  )
end

-- nvim-treesitter starts up to 100 compilers at once unless told otherwise,
-- which is more than a small VM's memory survives.
local function options(extra)
  return vim.tbl_extend("force", { summary = true, max_jobs = require("config.machine").jobs() }, extra or {})
end

-- Returns true unless something is known to have failed; without `wait` the
-- build carries on in the background.
function M.install_missing(opts)
  local missing = M.missing()
  if #missing == 0 then
    return true
  end
  local problem = cli_problem()
  if problem then
    vim.schedule(function()
      warn_cli(problem, missing)
    end)
    return false
  end
  local task = require("nvim-treesitter").install(missing, options())
  if opts and opts.wait then
    task:wait(60 * 60 * 1000) -- a Pi needs a while; an hour means it is stuck
    return #M.missing() == 0
  end
  return true
end

function M.reinstall_all()
  require("nvim-treesitter").install(M.list, options({ force = true }))
end

return M
