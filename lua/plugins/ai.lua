-- Claude Code inside Neovim. claudecode.nvim speaks the same protocol as the
-- VS Code extension: Claude sees the open file, the selection and the
-- diagnostics, and its edits arrive as a Neovim diff to accept or turn down.
--
-- Needs the `claude` CLI on PATH (install.sh installs it). Prompts sent from
-- elsewhere in the config go through lua/config/ai.lua.
return {
  "coder/claudecode.nvim",
  dependencies = { "folke/snacks.nvim" },
  cmd = {
    "ClaudeCode",
    "ClaudeCodeFocus",
    "ClaudeCodeOpen",
    "ClaudeCodeClose",
    "ClaudeCodeAdd",
    "ClaudeCodeSend",
    "ClaudeCodeSelectModel",
    "ClaudeCodeStatus",
    "ClaudeCodeDiffAccept",
    "ClaudeCodeDiffDeny",
    "ClaudeCodeCloseAllDiffs",
  },
  keys = {
    { "<leader>aa", "<cmd>ClaudeCode<CR>", desc = "Claude (toggle)" },
    { "<C-,>", "<cmd>ClaudeCode<CR>", mode = { "n", "t" }, desc = "Claude (toggle)" },
    { "<leader>af", "<cmd>ClaudeCodeFocus<CR>", desc = "Focus Claude" },
    { "<leader>ac", "<cmd>ClaudeCode --continue<CR>", desc = "Continue last conversation" },
    { "<leader>ar", "<cmd>ClaudeCode --resume<CR>", desc = "Pick a conversation to resume" },
    { "<leader>am", "<cmd>ClaudeCodeSelectModel<CR>", desc = "Choose model" },
    { "<leader>ab", "<cmd>ClaudeCodeAdd %<CR>", desc = "Give Claude this file" },
    { "<leader>as", "<cmd>ClaudeCodeSend<CR>", mode = "x", desc = "Give Claude the selection" },
    { "<leader>as", "<cmd>ClaudeCodeTreeAdd<CR>", ft = "oil", desc = "Give Claude this entry" },
    {
      "<leader>ax",
      function()
        require("config.ai").fix_diagnostics()
      end,
      desc = "Ask Claude to fix diagnostics",
    },
    {
      "<leader>ay",
      function()
        require("config.ai").answer_diff("ClaudeCodeDiffAccept")
      end,
      desc = "Accept Claude's change (yes)",
    },
    {
      "<leader>an",
      function()
        require("config.ai").answer_diff("ClaudeCodeDiffDeny")
      end,
      desc = "Reject Claude's change (no)",
    },

    -- The keys from before the <leader>a group existed
    { "<leader>cc", "<cmd>ClaudeCode<CR>", desc = "Claude (toggle)" },
    { "<leader>cC", "<cmd>ClaudeCode --continue<CR>", desc = "Claude: continue last" },
    { "<leader>cR", "<cmd>ClaudeCode --resume<CR>", desc = "Claude: resume…" },
    { "<leader>cV", "<cmd>ClaudeCode --verbose<CR>", desc = "Claude: verbose" },
  },
  opts = {
    log_level = "warn",
    terminal = {
      provider = "snacks",
      split_width_percentage = 0.40,
      git_repo_cwd = true, -- start at the project root, whichever file is open
    },
    diff_opts = {
      open_in_new_tab = true, -- the whole screen for reviewing, layout untouched
    },
  },
}
