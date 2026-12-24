-- Looking after the machine Neovim runs on: <leader>v…
--
-- Thin wrappers around systemctl, journalctl, dnf/apt, podman/docker and
-- firewall-cmd, each run in a terminal so what you see is the tool's own
-- output. Written for Oracle Linux 9; Debian and Raspberry Pi OS work too.
--
-- Anything that changes the machine asks first, with "No" as the default, and
-- runs through sudo, which asks for the password in that same terminal.

local M = {}

local term = require("config.term")

local function has(cmd)
  return vim.fn.executable(cmd) == 1
end

local function warn(msg)
  vim.notify(msg, vim.log.levels.WARN)
end

local function as_root(cmd)
  if vim.uv.getuid() == 0 then
    return cmd
  end
  return vim.list_extend({ "sudo" }, cmd)
end

local function confirmed(question)
  return vim.fn.confirm(question, "&Yes\n&No", 2) == 1
end

-- Run quietly and hand the output lines to `fn`; complain if it failed
local function lines_of(cmd, fn)
  vim.system(cmd, { text = true, timeout = 15000, env = { LC_ALL = "C" } }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local err = vim.trim(res.stderr or "")
        return warn(cmd[1] .. ": " .. (err ~= "" and err or "exit code " .. res.code))
      end
      fn(vim.split(vim.trim(res.stdout or ""), "\n", { trimempty = true }))
    end)
  end)
end

--------------------------------------------------------------------------
-- Status page
--------------------------------------------------------------------------
-- One shell script, so a refresh costs one process launch. Every part copes
-- with its tool being absent.
local status_script = [[
h() { printf '\n─── %s ───\n' "$1"; }
[ -r /etc/os-release ] && . /etc/os-release
printf '%s — %s, kernel %s\n' "$(uname -n)" "${PRETTY_NAME:-unknown}" "$(uname -r)"
uptime
if [ -f /var/run/reboot-required ]; then
  echo 'REBOOT NEEDED (an installed update is waiting for it)'
elif command -v needs-restarting >/dev/null 2>&1 && needs-restarting -r 2>/dev/null | grep -q 'Reboot is required'; then
  echo 'REBOOT NEEDED (an installed update is waiting for it)'
fi
h MEMORY; free -h 2>/dev/null
h DISK; df -hT -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null
if command -v systemctl >/dev/null 2>&1; then
  h 'FAILED SERVICES'
  failed=$(systemctl list-units --failed --plain --no-legend --no-pager 2>&1)
  echo "${failed:-none}"
fi
h 'LISTENING PORTS'
if command -v ss >/dev/null 2>&1; then ss -tulnH | awk '{ printf "%-5s %s\n", $1, $5 }' | sort -u; else echo 'ss is not installed'; fi
h 'BIGGEST PROCESSES'
ps -eo pid,user:14,%cpu,%mem,rss,comm --sort=-rss 2>/dev/null | head -n 9
exit 0
]]

local function fill_status(buf)
  vim.system({ "sh", "-c", status_script }, { text = true, timeout = 20000, env = { LC_ALL = "C" } }, function(res)
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      local out = res.stdout or ""
      if res.code ~= 0 then
        out = out .. "\n(stopped early: exit code " .. res.code .. ")"
      end
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(vim.trim(out), "\n"))
      vim.bo[buf].modifiable = false
    end)
  end)
end

function M.status()
  if vim.fn.has("linux") == 0 then
    return warn("The machine tools are for Linux only")
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Collecting…" })
  vim.bo[buf].modifiable = false

  local width = math.min(110, vim.o.columns - 4)
  local height = math.max(5, vim.o.lines - 6)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " machine — r refresh, q close ",
    title_pos = "center",
  })
  vim.wo[win].wrap = false
  vim.wo[win].scrolloff = 0
  vim.fn.matchadd("Title", [[^─\{3}.*]])
  vim.fn.matchadd("DiagnosticError", [[REBOOT NEEDED.*\|\<\(9\d\|100\)%\|\<failed\>]])

  vim.keymap.set("n", "r", function()
    fill_status(buf)
  end, { buffer = buf, nowait = true, desc = "Refresh" })
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, "<cmd>close<CR>", { buffer = buf, nowait = true, desc = "Close" })
  end
  fill_status(buf)
end

--------------------------------------------------------------------------
-- Services
--------------------------------------------------------------------------

-- Reading other users' logs needs one of these groups, or sudo
local can_read_journal = nil
local function journalctl(args)
  if can_read_journal == nil then
    local groups = " " .. vim.trim(vim.fn.system({ "id", "-nG" })) .. " "
    can_read_journal = groups:find(" wheel ", 1, true) ~= nil
      or groups:find(" adm ", 1, true) ~= nil
      or groups:find(" systemd-journal ", 1, true) ~= nil
  end
  local cmd = vim.list_extend({ "journalctl" }, args)
  return can_read_journal and cmd or as_root(cmd)
end

local function change_service(verb, unit)
  local warning = ""
  if verb ~= "start" and verb ~= "enable --now" and unit:match("^sshd?%.service$") then
    warning = "\n\nThis is the SSH server. You could lose your way into this machine."
  elseif verb ~= "start" and (unit:match("^NetworkManager") or unit:match("^firewalld")) then
    warning = "\n\nThis can cut your connection to this machine."
  end
  if not confirmed(("%s %s?%s"):format(verb, unit, warning)) then
    return
  end
  local cmd = vim.list_extend({ "systemctl" }, vim.split(verb, " "))
  -- "--" because a unit name could start with a dash
  term.run(as_root(vim.list_extend(cmd, { "--", unit })), {
    title = verb .. " " .. unit,
    close = "success",
    on_exit = function(code)
      if code == 0 then
        vim.notify(unit .. ": " .. verb .. " done")
      end
    end,
  })
end

local function service_menu(service)
  local unit = service.unit
  local items = {
    { "Status", function() term.run({ "systemctl", "status", "--no-pager", "--full", "--", unit }, { title = unit }) end },
    { "Follow log", function() term.run(journalctl({ "-n", "200", "-f", "-u", unit }), { title = unit }) end },
    { "Show unit file", function() term.run({ "systemctl", "cat", "--no-pager", "--", unit }, { title = unit }) end },
    { "Ask Claude about it", function()
      require("config.ai").ask(
        ("Look into the systemd service %s on this machine (%s now). Check `systemctl status %s` and `journalctl -u %s -n 200`, "
          .. "explain what you find, and ask me before changing anything."):format(unit, service.sub, unit, unit)
      )
    end },
  }
  for _, verb in ipairs({ "restart", "start", "stop", "enable --now", "disable --now" }) do
    table.insert(items, { verb:sub(1, 1):upper() .. verb:sub(2) .. "…", function() change_service(verb, unit) end })
  end
  vim.ui.select(items, {
    prompt = unit,
    format_item = function(item) return item[1] end,
  }, function(item)
    if item then
      item[2]()
    end
  end)
end

-- "unit load active sub description…" and "unit state preset" → one list,
-- failed first, then running, then the rest
function M.parse_services(loaded, files)
  local order = { failed = 0, running = 1 }
  local services, seen = {}, {}
  for _, line in ipairs(loaded) do
    local unit, load, _, sub, desc = line:gsub("^%W*%s+", ""):match("^(%S+%.service)%s+(%S+)%s+(%S+)%s+(%S+)%s*(.*)$")
    if unit and load ~= "not-found" then
      seen[unit] = true
      table.insert(services, { unit = unit, sub = sub, desc = desc })
    end
  end
  -- Installed but never started since boot: the first list leaves those out
  for _, line in ipairs(files) do
    local unit, state = line:match("^(%S+%.service)%s+(%S+)")
    if unit and not seen[unit] and not unit:find("@.", 1, true) and state ~= "alias" then
      table.insert(services, { unit = unit, sub = state, desc = "(not loaded)" })
    end
  end
  table.sort(services, function(a, b)
    local x, y = order[a.sub] or 2, order[b.sub] or 2
    if x ~= y then
      return x < y
    end
    return a.unit < b.unit
  end)
  return services
end

function M.services()
  if not has("systemctl") then
    return warn("systemctl is not installed")
  end
  local flags = { "--type=service", "--all", "--plain", "--no-legend", "--no-pager" }
  lines_of(vim.list_extend({ "systemctl", "list-units" }, flags), function(loaded)
    lines_of(vim.list_extend({ "systemctl", "list-unit-files" }, flags), function(files)
      vim.ui.select(M.parse_services(loaded, files), {
        prompt = "Services",
        format_item = function(s)
          return ("%-9s %-38s %s"):format(s.sub, (s.unit:gsub("%.service$", "")), s.desc)
        end,
      }, function(service)
        if service then
          service_menu(service)
        end
      end)
    end)
  end)
end

function M.logs()
  term.run(journalctl({ "-n", "200", "-f" }), { title = "system log" })
end

-- Only what went wrong since boot
function M.errors()
  term.run(journalctl({ "-b", "-p", "err", "-n", "300", "--no-pager" }), { title = "errors since boot" })
end

--------------------------------------------------------------------------
-- Containers
--------------------------------------------------------------------------

function M.containers()
  local engine = has("podman") and "podman" or has("docker") and "docker"
  if not engine then
    return warn("Neither podman nor docker is installed")
  end
  lines_of({ engine, "ps", "-a", "--format", "{{.Names}}\t{{.Status}}\t{{.Image}}" }, function(lines)
    if #lines == 0 then
      return vim.notify("No containers (" .. engine .. ")")
    end
    vim.ui.select(lines, {
      prompt = "Containers (" .. engine .. ")",
      format_item = function(line)
        local name, status, image = unpack(vim.split(line, "\t"))
        return ("%-28s %-28s %s"):format(name, status or "", image or "")
      end,
    }, function(line)
      if not line then
        return
      end
      local name = vim.split(line, "\t")[1]
      local function run(...)
        local args = { ... }
        return function() term.run(vim.list_extend({ engine }, args), { title = name }) end
      end
      local function change(verb)
        return function()
          if confirmed(verb .. " container " .. name .. "?") then
            run(verb, name)()
          end
        end
      end
      local items = {
        { "Follow log", run("logs", "--tail", "200", "-f", name) },
        { "Shell inside", run("exec", "-it", name, "sh") },
        { "Restart…", change("restart") },
        { "Start…", change("start") },
        { "Stop…", change("stop") },
      }
      vim.ui.select(items, {
        prompt = name,
        format_item = function(item) return item[1] end,
      }, function(item)
        if item then
          item[2]()
        end
      end)
    end)
  end)
end

--------------------------------------------------------------------------
-- The rest
--------------------------------------------------------------------------

function M.top()
  for _, tool in ipairs({ "btop", "htop", "top" }) do
    if has(tool) then
      return term.run({ tool }, { title = tool, close = "always" })
    end
  end
  warn("None of btop, htop and top is installed")
end

function M.update()
  local cmd
  if has("dnf") then
    cmd = { "dnf", "upgrade", "--refresh" }
  elseif has("apt-get") then
    cmd = { "sh", "-c", "apt-get update && apt-get upgrade" }
  else
    return warn("Neither dnf nor apt-get is installed")
  end
  local question = "Look for system updates? The package manager lists them and asks before installing."
  if not vim.env.TMUX then
    -- A transaction killed half-way can leave the package database broken
    question = question .. "\n\nYou are not inside tmux: if the connection drops, a running update dies with it."
  end
  if confirmed(question) then
    term.run(as_root(cmd), { title = "system updates" })
  end
end

function M.firewall()
  if has("firewall-cmd") then
    term.run(as_root({ "firewall-cmd", "--list-all" }), { title = "firewall" })
  elseif has("ufw") then
    term.run(as_root({ "ufw", "status", "verbose" }), { title = "firewall" })
  else
    warn("Neither firewall-cmd nor ufw is installed")
  end
end

-- Save a file you could open but not write, such as something in /etc.
-- The text goes to a private temporary file, then `cat` as root puts it in
-- place, which keeps the target's owner, mode and SELinux label.
function M.sudo_write()
  local buf = vim.api.nvim_get_current_buf()
  local target = vim.api.nvim_buf_get_name(buf)
  if vim.bo[buf].buftype ~= "" or target == "" then
    return warn("This buffer is not a file")
  end
  if not confirmed("Write " .. target .. " as root?") then
    return
  end
  local tmp = vim.fn.tempname() -- in Neovim's own 0700 directory
  vim.cmd("silent keepalt noautocmd write! " .. vim.fn.fnameescape(tmp))
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  term.run(as_root({ "sh", "-c", 'cat -- "$1" > "$2"', "sh", tmp, target }), {
    title = "write " .. target,
    close = "success",
    on_exit = function(code)
      vim.fn.delete(tmp)
      if code ~= 0 then
        return warn("Not written: " .. target)
      end
      if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_changedtick(buf) == tick then
        -- Reread it, so Neovim knows the new timestamp and :w stays quiet
        vim.api.nvim_buf_call(buf, function()
          vim.cmd(vim.fn.filereadable(target) == 1 and "silent edit!" or "setlocal nomodified")
        end)
      end
      vim.notify("Written as root: " .. target)
    end,
  })
end

vim.api.nvim_create_user_command("SudoWrite", M.sudo_write, { desc = "Write this file as root" })

local map = vim.keymap.set
map("n", "<leader>vv", M.status, { desc = "Machine status" })
map("n", "<leader>vs", M.services, { desc = "Services" })
map("n", "<leader>vl", M.logs, { desc = "Follow system log" })
map("n", "<leader>ve", M.errors, { desc = "Errors since boot" })
map("n", "<leader>vc", M.containers, { desc = "Containers" })
map("n", "<leader>vt", M.top, { desc = "Processes (top)" })
map("n", "<leader>vu", M.update, { desc = "System updates" })
map("n", "<leader>vf", M.firewall, { desc = "Firewall rules" })
map("n", "<leader>vw", M.sudo_write, { desc = "Write this file as root" })

return M
