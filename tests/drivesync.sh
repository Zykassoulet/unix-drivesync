#!/usr/bin/env bash
# Tests for drivesync (plan.md step 13). Run: bash tests/drivesync.sh   (macOS; needs the original rsync, from
# Homebrew by default, or set RSYNC). Works in a temporary folder with its own HOME; touches nothing else.
# Prints PASS or FAIL per case, then the counts; exits 1 when a case failed.
DS="$(cd "$(dirname "$0")/.." && pwd)/drivesync"
RSYNC="${RSYNC:-/opt/homebrew/bin/rsync}"
T="$(mktemp -d)"
mkdir -p "$T/home/.config/drivesync" "$T/backups"
export HOME="$T/home"
printf 'DRIVE_ROOT=%q\nRSYNC=%q\n' "$T/backups" "$RSYNC" > "$HOME/.config/drivesync/config"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "PASS  $1"; }
ko()  { FAIL=$((FAIL+1)); echo "FAIL  $1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }
check() { if eval "$2"; then ok "$1"; else ko "$1" "${3:-}"; fi; }
ds()  { "$DS" "$@" 2>&1; }
yes_ds() { { sleep 1; printf "yes\n"; sleep 1; } | script -q /dev/null "$DS" "$@" 2>&1 | tr -d '\r'; }   # with a terminal answering yes
no_ds()  { { sleep 1; printf "no\n"; sleep 1; } | script -q /dev/null "$DS" "$@" 2>&1 | tr -d '\r'; }
newproj() {  # $1 = folder; creates a project with resources/ and @dest $2
  rm -rf "$1"; mkdir -p "$1/resources"; printf 'resources/\n@dest %s\n' "$2" > "$1/.drivesync-include"
}
B="$T/backups"

# ---- init ---------------------------------------------------------------------------------------------------------
mkdir -p "$T/app"; cd "$T/app"
out=$(ds init); check "init outside a project creates the file" \
  '[ -f .drivesync-include ] && grep -qx "resources/" .drivesync-include && grep -qx "@dest app" .drivesync-include' "$out"
out=$(ds init); check "init again is refused" '[[ "$out" == *"already exists"* ]]' "$out"
mkdir -p "$B/other"; mkdir -p "$T/other"; cd "$T/other"
out=$(ds init); check "init when the backup folder exists is refused" '[[ "$out" == *"another @dest"* ]] && [ ! -f .drivesync-include ]' "$out"

# ---- outside a project, usage -----------------------------------------------------------------------------------------
mkdir -p "$T/none"; cd "$T/none"
out=$(ds push); rc=$?; check "push outside a project" '[ $rc -ne 0 ] && [[ "$out" == *"not a drivesync project"* ]]' "$out"
out=$(ds); rc=$?; check "no command: usage, exit 1" '[ $rc -ne 0 ] && [[ "$out" == *"drivesync undo"* ]]' "$out"
out=$(ds frobnicate); rc=$?; check "unknown command: usage, exit 1" '[ $rc -ne 0 ] && [[ "$out" == *"drivesync push"* ]]' "$out"
echo x > "$T/none/.drivesync"; out=$(ds push); check "old .drivesync file: error naming it" '[[ "$out" == *"rename it to .drivesync-include"* ]]' "$out"

# ---- .drivesync-include validation --------------------------------------------------------------------------------
P="$T/proj"; newproj "$P" proj; cd "$P"
for bad in "." "a/../b" "/abs" ".drivesync" ".drivesync-include" "added.txt"; do
  printf '%s\n@dest proj\n' "$bad" > .drivesync-include; out=$(ds push); rc=$?
  check "listed path '$bad' refused" '[ $rc -ne 0 ]' "$out"
done
printf 'resources/\n' > .drivesync-include; out=$(ds push); check "no @dest: error naming the line" '[[ "$out" == *"add a line"* ]]' "$out"
printf 'resources/\n@dest\n' > .drivesync-include; out=$(ds push); rc=$?; check "empty @dest refused" '[ $rc -ne 0 ]' "$out"
printf 'resources/\n@dest a/../b\n' > .drivesync-include; out=$(ds push); rc=$?; check "@dest with .. refused" '[ $rc -ne 0 ] && [[ "$out" == *".."* ]]' "$out"
printf 'a..b\n@dest proj\n' > .drivesync-include; mkdir -p a..b; out=$(ds push); rc=$?; check "listed path 'a..b' accepted" '[ $rc -eq 0 ]' "$out"
rm -rf a..b "$B/proj"

# ---- push: first push, replace/delete/add ---------------------------------------------------------------------------
newproj "$P" proj; cd "$P"
echo one > resources/a.txt; echo two > resources/b.txt; mkdir resources/sub; echo s > resources/sub/c.txt
out=$(ds push); check "first push: backup created, summary only" \
  '[ -f "$B/proj/resources/sub/c.txt" ] && [[ "$out" != *"  added"* ]] && [[ "$out" == *"3 added"* || "$out" == *"added,"* ]]' "$out"
v1=$(ls "$B/proj/.drivesync"); check "first push: added.txt has no ./ line" '! grep -qx "\./\|\." "$B/proj/.drivesync/$v1/added.txt"' "$(cat "$B/proj/.drivesync/$v1/added.txt")"
out=$(ds push); check "push with no change: up to date, no version folder" \
  '[[ "$out" == *"already up to date"* ]] && [ $(ls "$B/proj/.drivesync" | wc -l) -eq 1 ]' "$out"
sleep 1
echo "one, changed" > resources/a.txt; rm resources/b.txt; echo new > resources/new.txt
out=$(ds push); v2=$(ls "$B/proj/.drivesync" | tail -n1)
check "push replace/delete/add: old versions kept" \
  '[ "$(cat "$B/proj/.drivesync/$v2/resources/a.txt")" = one ] && [ "$(cat "$B/proj/.drivesync/$v2/resources/b.txt")" = two ] && [ "$(cat "$B/proj/.drivesync/$v2/added.txt")" = resources/new.txt ]' "$out"
check "push replace/delete/add: names printed" '[[ "$out" == *"replaced resources/a.txt"* && "$out" == *"deleted  resources/b.txt"* && "$out" == *"added    resources/new.txt"* ]]' "$out"
check "push replace/delete/add: backup equals project" 'diff -r resources "$B/proj/resources" >/dev/null'

# ---- missing listed path, symlinks ---------------------------------------------------------------------------------
printf 'resources/\nmissing/\n@dest proj\n' > .drivesync-include
out=$(ds push); rc=$?; check "listed path missing in the project: error, side named" '[ $rc -ne 0 ] && [[ "$out" == *"missing in the project"* && "$out" == *missing* ]]' "$out"
out=$(ds pull); rc=$?; check "listed path missing in the backup: error, side named" '[ $rc -ne 0 ] && [[ "$out" == *"missing in the backup"* ]]' "$out"
mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" linked; printf 'linked\n@dest proj\n' > .drivesync-include
out=$(ds push); rc=$?; check "listed symlink in the project: refused" '[ $rc -ne 0 ] && [[ "$out" == *symlink* ]]' "$out"
rm linked; mkdir linked; ln -s "$T/elsewhere" "$B/proj/linked"
out=$(ds push); rc=$?; check "listed symlink in the backup: refused" '[ $rc -ne 0 ] && [[ "$out" == *"in the backup"* ]]' "$out"
rm -rf linked "$B/proj/linked"; printf 'resources/\n@dest proj\n' > .drivesync-include

# ---- pull ---------------------------------------------------------------------------------------------------------------
sleep 1
echo "backup side" > "$B/proj/resources/a.txt"; touch -t 203001010000 "$B/proj/resources/a.txt"
rm "$B/proj/resources/new.txt"; echo fromb > "$B/proj/resources/fromb.txt"
echo "local only" > resources/local.txt
out=$(ds pull); pv=$(ls "$P/.drivesync" | tail -n1)
check "pull: project equals backup" 'diff -r resources "$B/proj/resources" >/dev/null' "$out"
check "pull: old local versions kept in the project" \
  '[ "$(cat ".drivesync/$pv/resources/a.txt")" = "one, changed" ] && [ -f ".drivesync/$pv/resources/new.txt" ] && [ -f ".drivesync/$pv/resources/local.txt" ]' "$(ls -R .drivesync)"

# ---- subfolder, non-git -----------------------------------------------------------------------------------------------
cd resources/sub; out=$(ds push); check "command from a subfolder works on the project" '[[ "$out" == *"already up to date"* ]]' "$out"; cd "$P"
check "project is not a git repository" '! git -C "$P" rev-parse 2>/dev/null'

# ---- nested listed paths, single file, spaces, accents, newline ---------------------------------------------------
N="$T/nested"; rm -rf "$N"; mkdir -p "$N/a/data" "$N/b/data"; cd "$N"
printf 'a/data\nb/data/\nsingle.json\n@dest nested\n' > .drivesync-include
echo a1 > a/data/x.json; echo b1 > b/data/x.json; echo s1 > single.json; echo sp > "a/data/sp ace "; echo e > a/data/$'caf\xc3\xa9.txt'
ds push >/dev/null; sleep 1
echo a2 > a/data/x.json; echo b2 > b/data/x.json; echo s2 > single.json
out=$(ds push); vn=$(ls "$B/nested/.drivesync" | tail -n1)
check "a/data and b/data: both old versions kept" \
  '[ "$(cat "$B/nested/.drivesync/$vn/a/data/x.json")" = a1 ] && [ "$(cat "$B/nested/.drivesync/$vn/b/data/x.json")" = b1 ]' "$out"
check "listed single file: old version kept" '[ "$(cat "$B/nested/.drivesync/$vn/single.json")" = s1 ]' "$out"
check "names with a trailing space and an accent copied" '[ -f "$B/nested/a/data/sp ace " ] && [ -f "$B/nested/a/data/$(printf "caf\xc3\xa9.txt")" ]'
touch a/data/$'new\nline'; out=$(ds push); rc=$?
check "name with a newline: refused before any change" '[ $rc -ne 0 ] && [ $(ls "$B/nested/.drivesync" | wc -l) -eq 2 ] && [ ! -e "$B/nested/a/data/$(printf "new\nline")" ]' "$out"
rm a/data/$'new\nline'

# ---- .DS_Store, file<->folder, symlink, undo ------------------------------------------------------------------------
U="$T/undo"; newproj "$U" undo; cd "$U"
echo f > resources/x; mkdir -p resources/dir/inner; echo d > resources/dir/inner/f; echo keep > resources/keep
ds push >/dev/null; sleep 1
before="$T/before-undo"; rm -rf "$before"; cp -pR "$B/undo/resources" "$before"
rm resources/x; mkdir resources/x; echo inx > resources/x/f          # file -> folder
rm -rf resources/dir; echo nowfile > resources/dir                   # folder -> file
ln -s keep resources/lnk                                              # added symlink
echo changed > resources/keep
out=$(ds push); vu=$(ls "$B/undo/.drivesync" | tail -n1)
check "added symlink listed in added.txt" 'grep -qx resources/lnk "$B/undo/.drivesync/$vu/added.txt"' "$(cat "$B/undo/.drivesync/$vu/added.txt")"
touch "$B/undo/resources/x/.DS_Store"                                 # the Finder browsing the backup
out=$(no_ds undo); check "undo answered no: nothing changed" '[ -d "$B/undo/.drivesync/$vu" ] && [ -f "$B/undo/resources/x/f" ]' "$out"
out=$("$DS" undo </dev/null 2>&1 | cat); check "undo without a terminal: refused" '[[ "$out" == *"no terminal"* ]] && [ -d "$B/undo/.drivesync/$vu" ]' "$out"
out=$(yes_ds undo)
check "undo: backup back to before the push (file<->folder, .DS_Store, symlink)" 'diff -r "$before" "$B/undo/resources" >/dev/null && [ ! -d "$B/undo/.drivesync/$vu" ]' "$out
$(diff -r "$before" "$B/undo/resources")"
check "undo: project untouched, advice to pull" '[ -d resources/x ] && [[ "$out" == *"drivesync pull"* ]]' "$out"
out=$(ds pull); check "undo then pull: project equals backup" 'diff -r resources "$B/undo/resources" >/dev/null' "$out"
out=$(yes_ds undo); out=$(yes_ds undo); check "undo with no version: nothing to undo" '[[ "$out" == *"nothing to undo"* ]]' "$out"

# ---- restore ------------------------------------------------------------------------------------------------------------
R="$T/rest"; newproj "$R" rest; cd "$R"
snap() { rm -rf "$T/snap$1"; cp -pR resources "$T/snap$1"; }
echo 1 > resources/a; mkdir resources/d; echo 1 > resources/d/f; snap 0
ds push >/dev/null; sleep 1
echo 2 > resources/a; echo n > resources/n; rm -rf resources/d; echo nowfile > resources/d; snap 1
ds push >/dev/null; sleep 1
rm resources/n; echo 3 > resources/a; rm resources/d; mkdir resources/d; echo again > resources/d/g
ds push >/dev/null
vs=($(ls "$B/rest/.drivesync"))
out=$(ds restore "${vs[1]}" "$T/r1"); check "restore before the 2nd push equals the state then" 'diff -r "$T/snap0" "$T/r1/resources" >/dev/null' "$out
$(diff -r "$T/snap0" "$T/r1/resources")"
out=$(ds restore "${vs[2]}" "$T/r2"); check "restore before the 3rd push equals the state then" 'diff -r "$T/snap1" "$T/r2/resources" >/dev/null' "$out
$(diff -r "$T/snap1" "$T/r2/resources")"
check "restore printed a summary" '[[ "$out" == *"file(s)"* ]]' "$out"
out=$(ds restore "${vs[1]}" "$T/r1"); rc=$?; check "restore into a non-empty folder: refused" '[ $rc -ne 0 ]' "$out"
out=$(ds restore "$(ls "$P/.drivesync" | tail -n1)" "$T/r3"); rc=$?; check "restore with a pull's version: refused" '[ $rc -ne 0 ]' "$out"

# ---- versions, prune -----------------------------------------------------------------------------------------------------
cd "$P"; out=$(ds versions); check "versions: both sections, sizes, totals" '[[ "$out" == *"pushes (backup)"* && "$out" == *"pulls (project)"* && "$out" == *"version(s)"* ]]' "$out"
mkdir -p "$B/proj/.drivesync/2020-01-01_00-00-00" "$P/.drivesync/2020-01-02_00-00-00" "$B/proj/.drivesync/not-a-version"
: > "$B/proj/.drivesync/2020-01-01_00-00-00/added.txt"
out=$(ds prune foo); rc=$?; check "prune foo refused" '[ $rc -ne 0 ]' "$out"
out=$(ds prune 23-12-2026); rc=$?; check "prune 23-12-2026 refused" '[ $rc -ne 0 ]' "$out"
out=$(yes_ds prune 2021-01-01)
check "prune: only older folders deleted, in both places" \
  '[ ! -d "$B/proj/.drivesync/2020-01-01_00-00-00" ] && [ ! -d "$P/.drivesync/2020-01-02_00-00-00" ] && [ -d "$B/proj/.drivesync/not-a-version" ] && [ $(ls "$B/proj/.drivesync" | wc -l) -ge 3 ]' "$out"

# ---- interrupted push, rsync failure, same second ----------------------------------------------------------------------
I="$T/intr"; newproj "$I" intr; cd "$I"
for i in 1 2 3 4 5; do dd if=/dev/zero of=resources/big$i bs=1m count=60 2>/dev/null; done
"$DS" push >/dev/null 2>&1 & pid=$!; sleep 0.5; pkill -P $pid rsync 2>/dev/null; kill $pid 2>/dev/null; wait $pid 2>/dev/null
vi=$(ls "$B/intr/.drivesync" 2>/dev/null | tail -n1)
check "interrupted push: version folder with complete added.txt" '[ -n "$vi" ] && [ $(wc -l < "$B/intr/.drivesync/$vi/added.txt") -eq 6 ]' "$(ls "$B/intr/resources" 2>&1)"
sleep 1; out=$(ds push); check "retry after the interruption completes the push" 'diff -r resources "$B/intr/resources" >/dev/null' "$out"
out=$(yes_ds undo); out=$(yes_ds undo); check "two undos after interrupted+retry: backup emptied of the pushes" '[ -z "$(ls -A "$B/intr/resources" 2>/dev/null)" ]' "$out"
F="$T/fail"; newproj "$F" fail; cd "$F"; echo x > resources/ok; echo y > resources/secret; chmod 000 resources/secret
out=$(ds push); rc=$?; check "rsync failing (unreadable file): error, exit 1" '[ $rc -ne 0 ] && [[ "$out" == *"rsync"* ]]' "$out"
chmod 644 resources/secret
S="$T/same"; newproj "$S" same; cd "$S"; echo 1 > resources/a; ds push >/dev/null
mkdir -p "$T/fakebin"; printf '#!/bin/sh\necho 2030-01-01_00-00-00\n' > "$T/fakebin/date"; chmod +x "$T/fakebin/date"
mkdir -p "$B/same/.drivesync/2030-01-01_00-00-00"; echo 22 > resources/a
out=$(PATH="$T/fakebin:$PATH" "$DS" push 2>&1); rc=$?
check "two runs in the same second: the second stops, nothing changed" '[ $rc -ne 0 ] && [ "$(cat "$B/same/resources/a")" = 1 ]' "$out"

# ---- base missing --------------------------------------------------------------------------------------------------------
M="$T/basemissing"; newproj "$M" "/nonexistent/where/x"; cd "$M"
out=$(ds push); rc=$?; check "backup location missing: error, nothing created" '[ $rc -ne 0 ] && [[ "$out" == *"not found"* ]]' "$out"
newproj "$M" "~/tildedest"; cd "$M"; echo t > resources/t; out=$(ds push); check "@dest ~/x goes to \$HOME/x" '[ -f "$HOME/tildedest/resources/t" ]' "$out"

echo; echo "$PASS passed, $FAIL failed"
rm -rf "$T"
[ $FAIL -eq 0 ]
