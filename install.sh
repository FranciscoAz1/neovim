#!/usr/bin/env bash
# One-command installer, updater and uninstaller for this Neovim config.
#
#   curl -fsSL https://raw.githubusercontent.com/FranciscoAz1/neovim/main/install.sh | bash
#
# Run the same command again to update. To take it all off again:
#
#   bash ~/.config/nvim/install.sh uninstall              (--help for options)
#
# Supported: apt-based systems (Debian, Raspberry Pi OS, Ubuntu) and Oracle
# Linux 9, on x86-64 and arm64. Safe to re-run: each step first checks what is
# already in place.
#
# The system-wide parts (packages, /opt/nvim, /usr/local/bin) need root, so
# sudo asks for your password once at the start. `... | sudo bash` works too:
# the config and plugins still go to the user who called sudo, not to root.
#
# Environment overrides (put them before `bash`, e.g. `... | SKIP_PACKAGES=1 bash`,
# or after `sudo`: `... | sudo SKIP_PACKAGES=1 bash`):
#   NVIM_VERSION         Neovim release tag            (default v0.12.4)
#   TREE_SITTER_VERSION  tree-sitter CLI release tag   (default v0.25.10)
#   NODEJS_STREAM        Oracle Linux nodejs module    (default 22)
#   NVIM_CONFIG_REPO     git URL the config is cloned from
#   NVIM_CONFIG_BRANCH   branch to check out           (default: the repo's default)
#   LAZYGIT_VERSION      lazygit release tag           (default v0.68.0)
#   SKIP_PACKAGES=1      leave the system package manager alone
#   SKIP_EXTRAS=1        no lazygit, claude CLI or ~/.tmux.conf
#   SKIP_BOOTSTRAP=1     don't start Neovim to install plugins, parsers,
#                        language servers and formatters

set -euo pipefail

NVIM_VERSION="${NVIM_VERSION:-v0.12.4}"
# v0.26+ needs glibc 2.39; Debian 12 has 2.36 and Oracle Linux 9 has 2.34.
TREE_SITTER_VERSION="${TREE_SITTER_VERSION:-v0.25.10}"
NODEJS_STREAM="${NODEJS_STREAM:-22}"
LAZYGIT_VERSION="${LAZYGIT_VERSION:-v0.68.0}"
NVIM_CONFIG_REPO="${NVIM_CONFIG_REPO:-https://github.com/FranciscoAz1/neovim}"
NVIM_CONFIG_BRANCH="${NVIM_CONFIG_BRANCH:-}"
NVIM_PREFIX=/opt/nvim
BIN_DIR=/usr/local/bin
CLAUDE_PACKAGE=@anthropic-ai/claude-code

say() { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

as_root() {
  if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

# Run a command as the person the config is for. That is the current user,
# except under `sudo bash`, where it is whoever called sudo: their config must
# not end up in /root, nor be left owned by root in their home.
as_user() {
  if [ -n "$TARGET_USER" ]; then
    # sudo resets PATH (on Oracle Linux to one without /usr/local/bin), so
    # hand ours over; start in their home, since ours may be unreadable to them.
    sudo -H -u "$TARGET_USER" env "PATH=$PATH" sh -c 'cd "$HOME" && exec "$@"' sh "$@"
  else
    "$@"
  fi
}

fetch() {
  curl -fSL --retry 3 --connect-timeout 20 "$@"
}

# What this script put on the system, one "key value" per line, so that
# uninstall removes that and nothing else.
record() {
  ! is_recorded "$1" "$2" || return 0
  as_user mkdir -p "$(dirname "$RECORD")"
  printf '%s %s\n' "$1" "$2" | as_user tee -a "$RECORD" >/dev/null
}

recorded() {
  as_user cat "$RECORD" 2>/dev/null | sed -n "s/^$1 //p" || true
}

acquire_root() {
  [ "$(id -u)" -ne 0 ] || return 0
  need sudo
  # Cloud images give their user (opc, ubuntu) sudo without a password, and an
  # account that has none. `sudo -v` can ask for it even so; sudo -n does not.
  if ! sudo -n true 2>/dev/null; then
    say "Root is needed for the system packages, $NVIM_PREFIX and $BIN_DIR — sudo will ask for your password"
    sudo -v || die "Could not get root through sudo. Is $(id -un) allowed to use it?"
  fi
}

is_recorded() {
  grep -qxF -- "$2" <<<"$(recorded "$1")"
}

need() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' is required but not installed."
  done
}

# "https://github.com/Owner/Repo.git" and "git@github.com:owner/repo" → "owner/repo"
repo_slug() {
  local url="${1%/}"
  url="${url%.git}"
  url="${url//://}"
  printf '%s\n' "$url" | awk -F/ '{ print tolower($(NF-1) "/" $NF) }'
}

# Prints the Node.js packages to request from the package manager: nothing
# when node and npm are already here. A node from somewhere else (NodeSource,
# nvm, ...) brings its own npm, and the distro's npm package then cannot be
# installed next to it — it depends on the distro's own nodejs version.
node_packages() {
  local major
  if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
    major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
    say "Node.js $(node --version 2>/dev/null) with npm is already installed — leaving it alone" >&2
    [ "$major" -ge 18 ] ||
      warn "That Node.js is older than 18; some language servers Mason installs may not run on it."
    return
  fi
  echo "nodejs npm"
}

# Remember which of the packages about to be installed were not there before
record_new_packages() {
  local pkg
  for pkg in "$@"; do
    if command -v rpm >/dev/null 2>&1 && ! command -v dpkg >/dev/null 2>&1; then
      rpm -q "$pkg" >/dev/null 2>&1 || NEW_PACKAGES+=("$pkg")
    else
      case "$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true)" in
        *"ok installed"*) ;;
        *) NEW_PACKAGES+=("$pkg") ;;
      esac
    fi
  done
}

# The smallest cloud shapes have 1 GB of RAM. dnf alone can use half of that,
# and the kernel kills whatever is biggest when it runs out.
check_memory() {
  local mb
  mb="$(awk '/^(MemTotal|SwapTotal):/ { kb += $2 } END { print int(kb / 1024) }' /proc/meminfo)"
  [ "$mb" -ge 1800 ] ||
    warn "Only ${mb} MB of memory and swap together. If a step gets \"Killed\", add swap (see the README) and run this again."
}

install_packages_apt() {
  local node_pkgs
  node_pkgs="$(node_packages)"

  say "Installing system packages (apt)"
  # shellcheck disable=SC2206  # node_pkgs is deliberately split into words
  local pkgs=(git build-essential curl unzip ripgrep python3-venv tmux $node_pkgs)
  record_new_packages "${pkgs[@]}"
  as_root apt-get update
  as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}"
}

install_packages_ol() {
  local major="${VERSION_ID%%.*}" node_pkgs
  [ "$major" = 9 ] ||
    warn "Only Oracle Linux 9 has been checked; this is $VERSION_ID."
  node_pkgs="$(node_packages)"

  say "Installing system packages (dnf)"
  # shellcheck disable=SC2206  # node_pkgs is deliberately split into words
  local pkgs=(git gcc gcc-c++ make unzip tar gzip ripgrep python3 python3-pip tmux procps-ng iproute $node_pkgs)
  record_new_packages "oracle-epel-release-el${major}" "${pkgs[@]}"
  # ripgrep is only in EPEL
  as_root dnf install -y "oracle-epel-release-el${major}"
  # The default nodejs is 16, too old for the language servers Mason installs.
  # Leave an existing node alone: switching module streams under it would fail.
  # Oracle Linux 10 has no module streams; its nodejs package is recent enough.
  if [ "$major" -lt 10 ] && [ -n "$node_pkgs" ] && ! command -v node >/dev/null 2>&1; then
    as_root dnf module enable -y "nodejs:${NODEJS_STREAM}" ||
      warn "Could not enable the nodejs:${NODEJS_STREAM} module; using whichever stream is active."
  fi
  # curl is left out on purpose: minimal images ship curl-minimal, which
  # conflicts with the full package. python3 already includes venv.
  as_root dnf install -y "${pkgs[@]}"
}

install_packages() {
  if [ -n "${SKIP_PACKAGES:-}" ]; then
    say "Skipping system packages (SKIP_PACKAGES is set)"
    return
  fi
  [ -r /etc/os-release ] || die "Cannot identify this system: /etc/os-release is missing."
  # shellcheck disable=SC1091
  . /etc/os-release
  case " ${ID:-} ${ID_LIKE:-} " in
    *" debian "* | *" ubuntu "*) install_packages_apt ;;
    *" ol "*) install_packages_ol ;;
    *)
      die "Unsupported distribution '${ID:-unknown}'. Install the packages listed in the README by hand, then re-run with SKIP_PACKAGES=1."
      ;;
  esac
  # Only now that they are really installed
  local pkg
  for pkg in ${NEW_PACKAGES[@]+"${NEW_PACKAGES[@]}"}; do
    record package "$pkg"
  done
}

install_neovim() {
  local want="${NVIM_VERSION#v}" have="" url
  if command -v nvim >/dev/null 2>&1; then
    have="$(nvim --version 2>/dev/null | sed -n '1s/^NVIM v//p' || true)"
  fi
  if [ "$have" = "$want" ]; then
    say "Neovim $NVIM_VERSION is already installed"
    NVIM_BIN="$(command -v nvim)"
    return
  fi

  say "Installing Neovim $NVIM_VERSION to $NVIM_PREFIX${have:+ (found $have)}"
  url="https://github.com/neovim/neovim/releases/download/${NVIM_VERSION}/nvim-linux-${NVIM_ARCH}.tar.gz"
  fetch --progress-bar -o "$TMP/nvim.tar.gz" "$url"

  # Prove the binary runs here before replacing anything
  mkdir "$TMP/nvim"
  tar -C "$TMP/nvim" --strip-components=1 -xzf "$TMP/nvim.tar.gz"
  "$TMP/nvim/bin/nvim" --version >/dev/null ||
    die "The Neovim $NVIM_VERSION build does not run on this system (glibc too old?)."

  # Unpack next to the old one and swap, so a full disk or a dropped connection
  # never leaves you without an editor.
  as_root rm -rf "$NVIM_PREFIX.new"
  as_root mkdir -p "$NVIM_PREFIX.new" "$BIN_DIR"
  as_root tar -C "$NVIM_PREFIX.new" --strip-components=1 --no-same-owner -xzf "$TMP/nvim.tar.gz"
  as_root rm -rf "$NVIM_PREFIX"
  as_root mv "$NVIM_PREFIX.new" "$NVIM_PREFIX"
  record file "$NVIM_PREFIX"
  record file "$BIN_DIR/nvim"
  as_root ln -sfn "$NVIM_PREFIX/bin/nvim" "$BIN_DIR/nvim"
  NVIM_BIN="$BIN_DIR/nvim"
}

install_tree_sitter() {
  local want="${TREE_SITTER_VERSION#v}" have="" url
  if command -v tree-sitter >/dev/null 2>&1; then
    have="$(tree-sitter --version 2>/dev/null || true)"
  fi
  case "$have" in
    *"$want"*)
      say "tree-sitter CLI $TREE_SITTER_VERSION is already installed"
      return
      ;;
  esac

  say "Installing tree-sitter CLI $TREE_SITTER_VERSION to $BIN_DIR"
  url="https://github.com/tree-sitter/tree-sitter/releases/download/${TREE_SITTER_VERSION}/tree-sitter-linux-${TS_ARCH}.gz"
  fetch -sS "$url" | gunzip >"$TMP/tree-sitter"
  chmod +x "$TMP/tree-sitter"
  "$TMP/tree-sitter" --version >/dev/null ||
    die "tree-sitter $TREE_SITTER_VERSION does not run on this system (glibc too old?)."
  as_root mkdir -p "$BIN_DIR"
  as_root install -m 0755 "$TMP/tree-sitter" "$BIN_DIR/tree-sitter"
  record file "$BIN_DIR/tree-sitter"
}

install_config() {
  local dir="$CONFIG_HOME/nvim" origin backup

  if [ -d "$dir/.git" ]; then
    origin="$(as_user git -C "$dir" remote get-url origin 2>/dev/null || true)"
    if [ -n "$origin" ] && [ "$(repo_slug "$origin")" = "$(repo_slug "$NVIM_CONFIG_REPO")" ]; then
      say "Config already cloned at $dir — updating"
      as_user git -C "$dir" pull --ff-only ||
        warn "Could not fast-forward $dir (local changes?). Left as it is."
      return
    fi
  fi

  if [ -e "$dir" ] || [ -L "$dir" ]; then
    backup="$dir.bak.$(date +%Y%m%d-%H%M%S)"
    say "Moving the existing config to $backup"
    as_user mv "$dir" "$backup"
    record backup "$backup"
  fi

  say "Cloning the config to $dir"
  as_user mkdir -p "$(dirname "$dir")"
  if [ -n "$NVIM_CONFIG_BRANCH" ]; then
    as_user git clone --branch "$NVIM_CONFIG_BRANCH" "$NVIM_CONFIG_REPO" "$dir"
  else
    as_user git clone "$NVIM_CONFIG_REPO" "$dir"
  fi
}

# The extras are conveniences: when one fails, say so and carry on.

install_lazygit() {
  local want="${LAZYGIT_VERSION#v}" have="" arch="$TS_ARCH"
  if command -v lazygit >/dev/null 2>&1; then
    have="$(lazygit --version 2>/dev/null || true)"
    case "$have" in
      *"version=$want,"*)
        say "lazygit $LAZYGIT_VERSION is already installed"
        return
        ;;
    esac
    if ! is_recorded file "$BIN_DIR/lazygit"; then
      say "lazygit is already installed by other means — leaving it alone"
      return
    fi
  fi

  say "Installing lazygit $LAZYGIT_VERSION to $BIN_DIR"
  [ "$arch" = arm64 ] || arch=x86_64
  mkdir -p "$TMP/lazygit" &&
    fetch -sS -o "$TMP/lazygit.tar.gz" \
      "https://github.com/jesseduffield/lazygit/releases/download/${LAZYGIT_VERSION}/lazygit_${want}_linux_${arch}.tar.gz" &&
    tar -C "$TMP/lazygit" -xzf "$TMP/lazygit.tar.gz" lazygit &&
    "$TMP/lazygit/lazygit" --version >/dev/null &&
    as_root install -m 0755 "$TMP/lazygit/lazygit" "$BIN_DIR/lazygit" &&
    record file "$BIN_DIR/lazygit"
}

# Into the user's own ~/.local, so it can update itself without root
install_claude() {
  if as_user sh -c 'command -v claude || [ -e "$HOME/.local/bin/claude" ]' >/dev/null 2>&1; then
    say "The claude CLI is already installed"
    return
  fi
  say "Installing the claude CLI to $USER_HOME/.local"
  command -v npm >/dev/null 2>&1 || return
  as_user npm install -g --no-fund --no-audit --prefix "$USER_HOME/.local" "$CLAUDE_PACKAGE" &&
    record claude "$USER_HOME/.local"
}

install_tmux_conf() {
  local conf="$USER_HOME/.tmux.conf" ours="$CONFIG_HOME/nvim/tmux.conf"
  [ -e "$ours" ] || return 0
  if [ -L "$conf" ] && [ "$(readlink "$conf")" = "$ours" ]; then
    return
  fi
  if [ -e "$conf" ] || [ -L "$conf" ] || [ -e "$CONFIG_HOME/tmux/tmux.conf" ]; then
    say "You have a tmux config already — leaving it alone (this repo's is $ours)"
    return
  fi
  say "Linking $conf to this config's tmux.conf"
  as_user ln -s "$ours" "$conf"
}

install_extras() {
  if [ -n "${SKIP_EXTRAS:-}" ]; then
    say "Skipping lazygit, claude and tmux.conf (SKIP_EXTRAS is set)"
    return
  fi
  install_lazygit || warn "lazygit was not installed; <leader>gg needs it."
  install_claude || warn "The claude CLI was not installed; <leader>a… needs it."
  install_tmux_conf || warn "Could not link ~/.tmux.conf."
}

bootstrap() {
  if [ -n "${SKIP_BOOTSTRAP:-}" ]; then
    say "Skipping plugin install (SKIP_BOOTSTRAP is set)"
    return
  fi

  # A failure in here is reported and skipped rather than fatal: everything
  # these steps do can be repeated from inside Neovim.
  local status

  say "Installing plugins at the commits pinned in lazy-lock.json"
  status=0
  as_user "$NVIM_BIN" --headless "+Lazy! restore" +qa >"$TMP/plugins.log" 2>&1 || status=$?
  if [ "$status" -ne 0 ] || grep -q 'Error' "$TMP/plugins.log"; then
    tail -n 30 "$TMP/plugins.log"
    warn "Plugin install did not finish cleanly — run :Lazy restore inside Neovim."
  fi

  # A second start, so that it runs with the plugins in place
  say "Installing tree-sitter parsers, language servers and formatters (minutes; longer on a Pi)"
  status=0
  as_user "$NVIM_BIN" --headless "+lua require('config.bootstrap').run()" +qa || status=$?
  echo # headless Neovim does not end its output with a newline
  [ "$status" -eq 0 ] ||
    warn "Some of these are missing. Neovim retries parsers and language servers by itself; for formatters run :MasonInstall prettier stylua ruff."
}

do_install() {
  acquire_root

  check_memory
  install_packages
  need curl git tar gunzip
  install_neovim
  install_tree_sitter
  install_config
  install_extras
  bootstrap

  say "Done"
  [ -z "$TARGET_USER" ] || echo "Installed for $TARGET_USER, in $CONFIG_HOME/nvim."
  cat <<EOF
Start it with:   nvim          (check the setup with :checkhealth config)
Update:          run this installer again
Uninstall:       bash $CONFIG_HOME/nvim/install.sh uninstall

Claude Code (<leader>aa) asks you to log in the first time. Icons need a Nerd
Font in the terminal you type at, or set have_nerd_font = false in init.lua.
EOF
}

uninstall_usage() {
  cat <<'EOF'
usage: install.sh uninstall [--dry-run] [--yes] [--purge]

Removes what the installer put on this machine and restores the config you had
before, if there was one. Lists everything and asks before touching anything.

  --dry-run  only list it
  --yes      don't ask
  --purge    also remove your undo history, sessions of recent files and
             harpoon lists (~/.local/state/nvim and all of ~/.local/share/nvim)

System packages are never removed; the ones the installer added are listed.
EOF
}

# True when the config clone holds something that exists nowhere else
has_local_work() {
  [ -n "$(as_user git -C "$1" status --porcelain 2>/dev/null || echo unknown)" ] ||
    [ -n "$(as_user git -C "$1" stash list 2>/dev/null)" ] ||
    [ -n "$(as_user git -C "$1" log --branches HEAD --not --remotes --oneline -n 1 2>/dev/null)" ]
}

do_uninstall() {
  local yes="" dry="" purge="" arg
  for arg in "$@"; do
    case "$arg" in
      --yes | -y) yes=1 ;;
      --dry-run | -n) dry=1 ;;
      --purge) purge=1 ;;
      *)
        uninstall_usage
        [ "$arg" = --help ] || [ "$arg" = -h ] || die "Unknown option '$arg'."
        return
        ;;
    esac
  done

  local config="$CONFIG_HOME/nvim" origin="" keep_config="" config_action="" backup="" path
  local system=() user=() packages claude_prefix conf="$USER_HOME/.tmux.conf"

  # System-wide files: only what was recorded, plus /opt/nvim when the nvim
  # command points into it (installed before this script kept a record).
  while IFS= read -r path; do
    case "$path" in
      "$NVIM_PREFIX" | "$BIN_DIR"/nvim | "$BIN_DIR"/tree-sitter | "$BIN_DIR"/lazygit) ;;
      *) continue ;; # never trust the record further than that
    esac
    if [ -e "$path" ] || [ -L "$path" ]; then system+=("$path"); fi
  done < <(recorded file)
  if [ "${#system[@]}" -eq 0 ] && [ "$(readlink "$BIN_DIR/nvim" 2>/dev/null)" = "$NVIM_PREFIX/bin/nvim" ]; then
    system=("$NVIM_PREFIX" "$BIN_DIR/nvim")
  fi

  # The config itself, if it is this repo
  if as_user test -d "$config/.git"; then
    origin="$(as_user git -C "$config" remote get-url origin 2>/dev/null || true)"
  fi
  if [ -n "$origin" ] && [ "$(repo_slug "$origin")" = "$(repo_slug "$NVIM_CONFIG_REPO")" ]; then
    if has_local_work "$config"; then
      keep_config="$config.removed.$(date +%Y%m%d-%H%M%S)"
      config_action="move   $config -> $keep_config (it has changes that are not on GitHub)"
    else
      config_action="delete $config"
    fi
    if [ -L "$conf" ] && [ "$(readlink "$conf")" = "$config/tmux.conf" ]; then
      user+=("$conf")
    fi
    while IFS= read -r path; do
      if as_user test -e "$path"; then backup="$path"; fi
    done < <(recorded backup)
  elif as_user test -e "$config"; then
    say "$config is not a clone of $NVIM_CONFIG_REPO — leaving it alone"
  fi

  # Plugins, parsers and language servers. Undo history and the like are the
  # user's own and stay, unless asked.
  if [ -n "$config_action" ] || [ -n "$purge" ]; then
    local candidates=("$DATA_HOME/nvim/lazy" "$DATA_HOME/nvim/mason" "$DATA_HOME/nvim/site/parser"
      "$DATA_HOME/nvim/site/parser-info" "$DATA_HOME/nvim/site/queries" "$CACHE_HOME/nvim")
    [ -z "$purge" ] || candidates=("$DATA_HOME/nvim" "$STATE_HOME/nvim" "$CACHE_HOME/nvim")
    for path in "${candidates[@]}"; do
      if as_user test -e "$path"; then user+=("$path"); fi
    done
  fi

  claude_prefix="$(recorded claude | tail -n 1)"
  packages="$(recorded package | tr '\n' ' ')"

  if [ -z "$config_action$claude_prefix" ] && [ "${#system[@]}" -eq 0 ] && [ "${#user[@]}" -eq 0 ]; then
    say "Nothing to uninstall"
    return
  fi

  say "This will:"
  [ -z "$config_action" ] || echo "  $config_action"
  [ -z "$backup" ] || echo "  move   $backup -> $config (your config from before)"
  for path in ${user[@]+"${user[@]}"}; do echo "  delete $path"; done
  for path in ${system[@]+"${system[@]}"}; do echo "  delete $path (system-wide)"; done
  [ -z "$claude_prefix" ] || echo "  remove the claude CLI from $claude_prefix (your ~/.claude settings stay)"
  [ -n "$purge" ] || echo "Kept: undo history and lists of recent files (--purge removes them too)"

  [ -z "$dry" ] || return 0
  if [ -z "$yes" ]; then
    local answer=""
    # stdin is not the keyboard here (see the last line), so ask the terminal
    { exec 3</dev/tty; } 2>/dev/null || die "No terminal to ask on. Add --yes to go ahead."
    printf '\nGo ahead? [y/N] '
    read -r answer <&3 || true
    exec 3<&-
    case "$answer" in
      y | Y | yes) ;;
      *) die "Nothing was changed." ;;
    esac
  fi

  # Get root before the first change, so a wrong password leaves all in place
  [ "${#system[@]}" -eq 0 ] || acquire_root

  if [ -n "$claude_prefix" ]; then
    as_user npm uninstall -g --prefix "$claude_prefix" "$CLAUDE_PACKAGE" >/dev/null ||
      warn "Could not remove the claude CLI from $claude_prefix."
  fi
  if [ -n "$keep_config" ]; then
    as_user mv "$config" "$keep_config"
  elif [ -n "$config_action" ]; then
    as_user rm -rf "$config"
  fi
  [ -z "$backup" ] || as_user mv "$backup" "$config"
  [ "${#user[@]}" -eq 0 ] || as_user rm -rf "${user[@]}"
  [ "${#system[@]}" -eq 0 ] || as_root rm -rf "${system[@]}"
  as_user rm -f "$RECORD"
  as_user rmdir "$(dirname "$RECORD")" 2>/dev/null || true

  say "Uninstalled"
  if [ -n "$packages" ]; then
    echo "The installer had added these system packages. Other things may use them by"
    echo "now, so they stay; remove the ones you don't want yourself:"
    echo "  $packages"
  fi
}

main() {
  [ "$(uname -s)" = Linux ] || die "This installer only supports Linux."

  case "$(uname -m)" in
    x86_64 | amd64)
      NVIM_ARCH=x86_64
      TS_ARCH=x64
      ;;
    aarch64 | arm64)
      NVIM_ARCH=arm64
      TS_ARCH=arm64
      ;;
    *) die "Unsupported CPU architecture '$(uname -m)': Neovim publishes no release build for it." ;;
  esac

  # Who the config is for, and where it goes
  TARGET_USER=""
  USER_HOME="$HOME"
  CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
  DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
  STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
  CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
  if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    # Started as `sudo bash`: root for the system parts, the caller for the rest
    TARGET_USER="$SUDO_USER"
    USER_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
    [ -n "$USER_HOME" ] || die "Cannot find the home directory of '$TARGET_USER'."
    CONFIG_HOME="$USER_HOME/.config"
    DATA_HOME="$USER_HOME/.local/share"
    STATE_HOME="$USER_HOME/.local/state"
    CACHE_HOME="$USER_HOME/.cache"
    say "Running under sudo: this is about $TARGET_USER's config and plugins, not root's"
  fi
  # Not under $STATE_HOME/nvim: `uninstall --purge` deletes that
  RECORD="$STATE_HOME/nvim-config-install/record"
  NEW_PACKAGES=()

  # A root shell's PATH can lack $BIN_DIR (sudo's secure_path on Oracle Linux
  # does), which would hide the nvim and tree-sitter this script installs.
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) PATH="$BIN_DIR:$PATH" ;;
  esac
  export PATH

  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  cd / # uninstall may be started from inside the directory it deletes

  case "${1:-install}" in
    install) do_install ;;
    uninstall)
      shift
      do_uninstall "$@"
      ;;
    *) die "Unknown command '$1'. Use 'install' (the default) or 'uninstall'." ;;
  esac
}

# Nothing runs until the whole file has been read, so a download that is cut
# off part-way cannot execute half a script. stdin is detached so no command
# can swallow the rest of the script when it arrives through a pipe.
main "$@" </dev/null
