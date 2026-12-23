#!/usr/bin/env bash
# Installs drivesync (any Unix with bash, git and the original rsync; on macOS, rsync comes from Homebrew).
# Run it again after updating drivesync: it keeps the backup folder already configured.
set -e
cd "$(dirname "$0")"
CONFIG="$HOME/.config/drivesync/config"

# ---- The original rsync (3.x). Apple's /usr/bin/rsync is openrsync, which silently ignores --delete when
# --backup is given, so drivesync could not keep versions with it.
if [ "$(uname)" = "Darwin" ]; then
  BREW="$(command -v brew || ls /opt/homebrew/bin/brew /usr/local/bin/brew 2>/dev/null | head -n1 || true)"
  [ -n "$BREW" ] || { echo "Homebrew is needed to install rsync: install it from https://brew.sh, then run install.sh again."; exit 1; }
  "$BREW" list --formula rsync >/dev/null 2>&1 || "$BREW" install rsync
  # The brew prefix's link, not the Cellar path, which changes at each upgrade
  RSYNC="$("$BREW" --prefix)/bin/rsync"
else
  RSYNC="$(command -v rsync || true)"
fi
[ -n "$RSYNC" ] && [ -x "$RSYNC" ] || { echo "rsync not found."; exit 1; }
if "$RSYNC" --version | head -n1 | grep -q openrsync; then
  echo "$RSYNC is openrsync, which cannot keep versions: install the original rsync (3.x)."; exit 1
fi

# ---- Backup folder: kept from an existing config while it is still a folder, otherwise asked.
DRIVE_ROOT=""
[ -f "$CONFIG" ] && DRIVE_ROOT="$(source "$CONFIG" >/dev/null 2>&1; printf '%s' "${DRIVE_ROOT:-}")"
if [ -n "$DRIVE_ROOT" ] && [ -d "$DRIVE_ROOT" ]; then
  echo "Keeping the backup folder: $DRIVE_ROOT"
else
  # Typed by the user: where Google Drive (or another sync tool) keeps its files on disk differs between
  # systems and the Mac's language, so it is not guessed.
  # No -r: a path dragged from the Finder or completed with Tab escapes spaces with "\".
  read -e -p "Backup folder (a project's @dest is relative to it): " DRIVE_ROOT || true   # end of input: empty
  DRIVE_ROOT="${DRIVE_ROOT%"${DRIVE_ROOT##*[![:space:]]}"}"   # trailing spaces (the Finder adds one)
  case "$DRIVE_ROOT" in
    \'*\' | \"*\") DRIVE_ROOT="${DRIVE_ROOT:1:${#DRIVE_ROOT}-2}" ;;   # pasted between quotes
  esac
  case "$DRIVE_ROOT" in "~/"*) DRIVE_ROOT="$HOME/${DRIVE_ROOT#\~/}" ;; esac
  [ -n "$DRIVE_ROOT" ] || { echo "No backup folder given."; exit 1; }
  # drivesync runs from any folder, so a relative path would mean a different folder each time.
  case "$DRIVE_ROOT" in /*) ;; *) echo "Give the backup folder as a full path (starting with / or ~/): $DRIVE_ROOT"; exit 1 ;; esac
  [ -d "$DRIVE_ROOT" ] || { echo "Folder not found: $DRIVE_ROOT"; exit 1; }
fi

# ---- Config. %q quotes for the shell, so a path holding " $ or a backquote still loads.
mkdir -p "$HOME/bin" "$HOME/.githooks" "$(dirname "$CONFIG")"
{
  echo "# Backup folder: a project's relative @dest is below it"
  printf 'DRIVE_ROOT=%q\n' "$DRIVE_ROOT"
  echo "# The original rsync (3.x); Apple's /usr/bin/rsync cannot keep versions"
  printf 'RSYNC=%q\n' "$RSYNC"
} > "$CONFIG"

cp drivesync "$HOME/bin/"
# What this replaces is said: hooks of the same name that are not drivesync's, and a global hooks folder
# elsewhere, whose hooks stop running in every repository.
for h in hooks/*; do
  f="$HOME/.githooks/$(basename "$h")"
  if [ -f "$f" ] && ! grep -q drivesync "$f"; then echo "Replacing $f (not drivesync's) with drivesync's"; fi
done
cp hooks/* "$HOME/.githooks/"
# Earlier versions also installed a post-merge hook (a pull after every git pull)
rm -f "$HOME/.githooks/post-merge"
chmod +x "$HOME/bin/drivesync" "$HOME/.githooks/"*
OLD_HOOKS="$(git config --global --get core.hooksPath || true)"
if [ -n "$OLD_HOOKS" ] && [ "$OLD_HOOKS" != "$HOME/.githooks" ]; then
  echo "Replacing git's global core.hooksPath ($OLD_HOOKS): its hooks stop running; git now runs those in $HOME/.githooks"
fi
git config --global core.hooksPath "$HOME/.githooks"

# ---- Hide every project's .drivesync/ (the versions kept by pulls) from git: git's global ignore list is the
# file core.excludesFile names, or ~/.config/git/ignore when it names none.
IGNORE="$(git config --global --type=path --get core.excludesFile || true)"
[ -n "$IGNORE" ] || IGNORE="${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore"
mkdir -p "$(dirname "$IGNORE")"
if ! grep -qxF '.drivesync/' "$IGNORE" 2>/dev/null; then
  [ -s "$IGNORE" ] && [ -n "$(tail -c1 "$IGNORE")" ] && echo >> "$IGNORE"   # file not ending with a newline
  echo '.drivesync/' >> "$IGNORE"
fi

# So you can type "drivesync pull" in the terminal. zsh (the macOS default) reads ~/.zprofile;
# other login shells read ~/.profile (bash only when there is no ~/.bash_profile).
case "$(basename "${SHELL:-}")" in zsh) PROFILE="$HOME/.zprofile" ;; *) PROFILE="$HOME/.profile" ;; esac
grep -qs 'HOME/bin' "$PROFILE" || echo 'export PATH="$HOME/bin:$PATH"' >> "$PROFILE"

echo "drivesync installed. Backups go below: $DRIVE_ROOT"
