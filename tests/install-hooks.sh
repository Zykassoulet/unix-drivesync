#!/usr/bin/env bash
# Tests for install.sh and the hooks. Run: bash tests/install-hooks.sh   (macOS with Homebrew rsync installed: install.sh
# installs it otherwise). Each case uses its own HOME and git config in a temporary folder; your own HOME, ~/bin,
# ~/.githooks and global git config are not touched. Prints PASS or FAIL per case; exits 1 when a case failed.
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
PASS=0; FAIL=0
check() { if eval "$2"; then PASS=$((PASS+1)); echo "PASS  $1"; else FAIL=$((FAIL+1)); echo "FAIL  $1"; [ -n "${3:-}" ] && printf '      %s\n' "$3"; fi; }
fresh() {  # $1 = name: a scratch HOME with its own git config
  export HOME="$T/$1"; export GIT_CONFIG_GLOBAL="$HOME/gitconfig"; unset XDG_CONFIG_HOME
  mkdir -p "$HOME"; : > "$GIT_CONFIG_GLOBAL"
  git config --global user.name t; git config --global user.email t@t
}

# ---- install: new Mac, old config, excludesFile, special characters -------------------------------------------------
fresh new; mkdir -p "$HOME/backups"
out=$(echo "$HOME/backups" | SHELL=/bin/zsh bash "$REPO/install.sh" 2>&1); rc=$?
. "$HOME/.config/drivesync/config"
check "install on a new Mac: config with DRIVE_ROOT and Homebrew RSYNC" '[ $rc -eq 0 ] && [ "$DRIVE_ROOT" = "$HOME/backups" ] && [ "$RSYNC" = /opt/homebrew/bin/rsync ]' "$out"
check "install: .drivesync/ in ~/.config/git/ignore" 'grep -qx ".drivesync/" "$HOME/.config/git/ignore"'
check "install: hooks and script copied, no post-merge" '[ -x "$HOME/bin/drivesync" ] && [ -x "$HOME/.githooks/pre-push" ] && [ ! -e "$HOME/.githooks/post-merge" ]'
out=$(bash "$REPO/install.sh" </dev/null 2>&1); rc=$?
check "install again: keeps the folder without asking, ignore line once" '[ $rc -eq 0 ] && [[ "$out" == *"Keeping the backup folder"* ]] && [ $(grep -cx ".drivesync/" "$HOME/.config/git/ignore") -eq 1 ]' "$out"

fresh old; mkdir -p "$HOME/backups" "$HOME/.config/drivesync" "$HOME/.githooks"
printf '# old\nDRIVE_ROOT="%s"\nMIRROR=1\n' "$HOME/backups" > "$HOME/.config/drivesync/config"; echo old > "$HOME/.githooks/post-merge"
out=$(bash "$REPO/install.sh" </dev/null 2>&1); rc=$?
check "install over an old config: DRIVE_ROOT kept, RSYNC added, MIRROR gone, post-merge removed" \
  '[ $rc -eq 0 ] && ! grep -q MIRROR "$HOME/.config/drivesync/config" && grep -q "^RSYNC=" "$HOME/.config/drivesync/config" && [ ! -e "$HOME/.githooks/post-merge" ]' "$out"
rm -rf "$HOME/backups"; mkdir -p "$HOME/new-backups"
out=$(echo "$HOME/new-backups" | bash "$REPO/install.sh" 2>&1)
check "install when the kept folder no longer exists: asks again" '. "$HOME/.config/drivesync/config"; [ "$DRIVE_ROOT" = "$HOME/new-backups" ]' "$out"

fresh replace; mkdir -p "$HOME/backups" "$HOME/.githooks"; git config --global core.hooksPath "$HOME/myhooks"
printf '#!/bin/sh\necho mine\n' > "$HOME/.githooks/pre-push"
out=$(echo "$HOME/backups" | bash "$REPO/install.sh" 2>&1); rc=$?
check "install says what it replaces: another global hooks folder, a hook that is not drivesync's" \
  '[ $rc -eq 0 ] && [[ "$out" == *"core.hooksPath ($HOME/myhooks)"* ]] && [[ "$out" == *"Replacing $HOME/.githooks/pre-push"* ]]' "$out"
out=$(bash "$REPO/install.sh" </dev/null 2>&1)
check "install again: nothing reported replaced" '[[ "$out" != *"Replacing"* ]]' "$out"

fresh rel; mkdir -p "$HOME/backups"
out=$(echo "tests" | bash "$REPO/install.sh" 2>&1); rc=$?
check "install with a relative backup folder: refused" '[ $rc -ne 0 ] && [[ "$out" == *"full path"* ]] && [ ! -f "$HOME/.config/drivesync/config" ]' "$out"
out=$(bash "$REPO/install.sh" </dev/null 2>&1); rc=$?
check "install with no input: says no folder was given" '[ $rc -ne 0 ] && [[ "$out" == *"No backup folder given"* ]]' "$out"

fresh excl; mkdir -p "$HOME/backups"; printf 'node_modules/' > "$HOME/myignore"   # no final newline
git config --global core.excludesFile "~/myignore"
out=$(echo "$HOME/backups" | bash "$REPO/install.sh" 2>&1)
check "install with core.excludesFile (~ expanded): line added on its own line" '[ "$(cat "$HOME/myignore")" = "node_modules/
.drivesync/" ] && [ ! -e "$HOME/.config/git/ignore" ]' "$(cat "$HOME/myignore")"

fresh special; odd="$HOME/back \"up\" \$x \`y\` café"; mkdir -p "$odd"
out=$(printf '%s\n' "'$odd'" | bash "$REPO/install.sh" 2>&1)
check "backup path holding \" \$ backquote and accent: config still loads" '( . "$HOME/.config/drivesync/config"; [ "$DRIVE_ROOT" = "$odd" ] )' "$out
$(cat "$HOME/.config/drivesync/config")"

# ---- hooks: git push / clone / worktree -------------------------------------------------------------------------------
fresh hooks; mkdir -p "$HOME/backups"; echo "$HOME/backups" | bash "$REPO/install.sh" >/dev/null 2>&1
git init -q --bare "$T/origin.git"
git clone -q "$T/origin.git" "$T/work" 2>/dev/null; cd "$T/work"
mkdir -p resources; echo r > resources/r.txt; echo resources/ > .gitignore
printf 'resources/\n@dest work\n' > .drivesync-include
git add .gitignore .drivesync-include; git commit -q -m one
out=$(git push -q origin HEAD:main 2>&1)
check "git push in a project: backup made" '[ -f "$HOME/backups/work/resources/r.txt" ]' "$out"
mkdir -p .drivesync/2020-01-01_00-00-00
check "git status does not show .drivesync/" '[ -z "$(git status --porcelain | grep drivesync/)" ]' "$(git status --porcelain)"
rm -rf .drivesync
out=$(git clone -q "$T/origin.git" "$T/clone" 2>&1)
check "git clone of a project: resources pulled, summary only" '[ -f "$T/clone/resources/r.txt" ] && [[ "$out" != *"  added"* ]]' "$out"
out=$(git worktree add -q "$T/wt" -b wt 2>&1)
check "git worktree add: resources pulled from @dest" '[ -f "$T/wt/resources/r.txt" ]' "$out"
cd "$T/clone"; out=$(git checkout -q -b other 2>&1)
check "branch switch: no pull" '[ -z "$out" ]' "$out"

git init -q --bare "$T/plain.git"; git clone -q "$T/plain.git" "$T/plain" 2>/dev/null; cd "$T/plain"
echo x > f; git add f; git commit -q -m one
out=$(git push -q origin HEAD:main 2>&1); check "git push in a repository without .drivesync-include: no output" '[ -z "$out" ]' "$out"
out=$(git clone -q "$T/plain.git" "$T/plain2" 2>&1); check "git clone of a repository without .drivesync-include: no output" '[ -z "$out" ]' "$out"

cd "$T/work"; echo more > resources/m.txt
out=$(PATH=/usr/bin:/bin git push -q origin HEAD:main 2>&1)
check "hook with PATH=/usr/bin:/bin: uses RSYNC from the config" '[ -f "$HOME/backups/work/resources/m.txt" ]' "$out"

# ---- deleted folder holding a .DS_Store in the backup ----------------------------------------------------------------
sleep 1; mkdir -p resources/gone; echo g > resources/gone/f; "$HOME/bin/drivesync" push >/dev/null 2>&1
touch "$HOME/backups/work/resources/gone/.DS_Store"; rm -rf resources/gone; sleep 1
out=$("$HOME/bin/drivesync" push 2>&1)
check "deleted folder holding a .DS_Store in the backup: deleted" '[ ! -e "$HOME/backups/work/resources/gone" ]' "$out"

echo; echo "$PASS passed, $FAIL failed"
rm -rf "$T"
[ $FAIL -eq 0 ]
