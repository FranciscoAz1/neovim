-- Run a command in a terminal and look at what it said: used for lazygit and
-- the machine tools (lua/config/vm.lua). Unlike the <leader>t… terminals in
-- windows.lua these are one-shot and are not remembered.
--
-- A real terminal, rather than capturing output, is what lets sudo ask for its
-- password and dnf for its "[y/N]" in the usual way.

local M = {}

local function float(buf, title)
  local width = math.max(20, math.floor(vim.o.columns * 0.9))
  local height = math.max(5, math.floor(vim.o.lines * 0.85))
  return vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    title = " " .. title .. " ",
    title_pos = "center",
  })
end

local function discard(buf)
  if vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

-- cmd is an argument list, never a shell string.
--   title    window title (default: the command)
--   tab      full-screen tab instead of a float
--   close    "always" | "success": close by itself when the command ends;
--            otherwise the output stays up until q
--   on_exit  function(code)
function M.run(cmd, opts)
  opts = opts or {}
  if vim.fn.executable(cmd[1]) ~= 1 then
    return vim.notify(cmd[1] .. " is not installed", vim.log.levels.WARN)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local title = opts.title or table.concat(cmd, " ")
  if opts.tab then
    vim.cmd("tab split")
    vim.api.nvim_win_set_buf(0, buf)
  else
    float(buf, title .. "  (<Esc><Esc> then q closes)")
  end

  vim.fn.jobstart(cmd, {
    term = true,
    on_exit = function(_, code)
      vim.schedule(function()
        if opts.close == "always" or (opts.close == "success" and code == 0) then
          discard(buf)
        elseif vim.api.nvim_get_current_buf() == buf then
          vim.cmd("stopinsert") -- so that q works right away
        end
        if opts.on_exit then
          opts.on_exit(code)
        end
      end)
    end,
  })
  -- Closing the window ends the command too: nothing is left following a log
  -- in the background.
  vim.keymap.set("n", "q", function()
    discard(buf)
  end, { buffer = buf, nowait = true, desc = "Close" })
  vim.cmd("startinsert")
end

return M
