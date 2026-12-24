-- What this machine can take. Small VMs (Oracle Cloud's free shape has 1 GB of
-- RAM) die from the same parallel builds a bigger one shrugs off: the kernel's
-- OOM killer takes out gcc, npm or Neovim itself.

local M = {}

-- How many heavy jobs (compilers, npm installs) to run at once: one per
-- 768 MB of memory that is free right now, at most one per CPU, at least one.
function M.jobs()
  local cpus = vim.uv.available_parallelism()
  local by_memory = math.floor(vim.uv.get_free_memory() / (768 * 1024 * 1024))
  return math.max(1, math.min(cpus, by_memory))
end

-- True when an interactive UI is attached, false under `nvim --headless`
function M.has_ui()
  return #vim.api.nvim_list_uis() > 0
end

return M
