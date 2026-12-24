-- Handing Claude Code a prompt from elsewhere in the config. The plugin and
-- its keymaps are in lua/plugins/ai.lua.

local M = {}

-- Put `text` in Claude's input box, opening Claude if needed. It is not
-- submitted: you read it, edit it and press Enter yourself.
function M.ask(text)
  if vim.fn.executable("claude") ~= 1 then
    return vim.notify("The claude CLI is not on PATH — see the README", vim.log.levels.WARN)
  end
  local claude = require("claudecode")
  local terminal = require("claudecode.terminal")

  local function send()
    terminal.send_to_terminal(text, { submit = false })
  end

  if terminal.get_active_terminal_bufnr() and claude.is_claude_connected() then
    vim.cmd("ClaudeCodeFocus")
    return send()
  end

  -- Claude connects back once it is up; text typed before that gets lost.
  vim.cmd("ClaudeCodeOpen")
  local waited, step, limit = 0, 250, 30000
  local timer = assert(vim.uv.new_timer())
  timer:start(step, step, vim.schedule_wrap(function()
    if timer:is_closing() then
      return
    end
    waited = waited + step
    if claude.is_claude_connected() then
      timer:close()
      send()
    elseif waited >= limit then
      timer:close()
      vim.fn.setreg("+", text)
      vim.notify("Claude has not connected yet (first login?). The prompt is in the clipboard register.", vim.log.levels.WARN)
    end
  end))
end

-- Answer the diff on screen from any of its windows. The plugin's own commands
-- only work with the cursor in the proposed text, not in the original next to
-- it. `command` is ClaudeCodeDiffAccept or ClaudeCodeDiffDeny.
function M.answer_diff(command)
  local wins = vim.api.nvim_tabpage_list_wins(0)
  table.insert(wins, 1, vim.api.nvim_get_current_win())
  for _, win in ipairs(wins) do
    if vim.b[vim.api.nvim_win_get_buf(win)].claudecode_diff_tab_name then
      return vim.api.nvim_win_call(win, function()
        vim.cmd(command)
      end)
    end
  end
  vim.notify("No change from Claude to answer in this tab")
end

-- Ask about the diagnostics in the current buffer
function M.fix_diagnostics()
  local file = vim.fn.expand("%:.")
  local found = vim.diagnostic.get(0)
  if #found == 0 then
    return vim.notify("No diagnostics in this buffer")
  end
  table.sort(found, function(a, b)
    return a.severity == b.severity and a.lnum < b.lnum or a.severity < b.severity
  end)
  local parts = {}
  for i, d in ipairs(found) do
    if i > 20 then
      table.insert(parts, ("and %d more"):format(#found - 20))
      break
    end
    table.insert(parts, ("line %d: %s"):format(d.lnum + 1, (d.message:gsub("%s+", " "))))
  end
  M.ask(("Fix these diagnostics in %s — %s"):format(file, table.concat(parts, "; ")))
end

return M
