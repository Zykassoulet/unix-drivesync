#!/usr/bin/env bash
# Tests for drivesync. Run: bash tests/drivesync.sh   (macOS; needs the original rsync, from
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
  '[ -f .drivesync-include ] && [ "$(grep -v "^#" .drivesync-include | grep -v "^$")" = "@dest app" ] && [ "$(grep -n "@dest" .drivesync-include | cut -d: -f1)" -lt "$(grep -n "Folders and files" .drivesync-include | cut -d: -f1)" ]' "$out"
printf "\n" >> .drivesync-include; out=$(ds push); rc=$?; check "push with nothing listed: says to add paths" '[ $rc -ne 0 ] && [[ "$out" == *"add the folders and files"* ]]' "$out"
out=$(ds init); check "init again is refused" '[[ "$out" == *"already exists"* ]]' "$out"
mkdir -p "$B/other"; mkdir -p "$T/other"; cd "$T/other"
out=$(ds init); check "init when the backup folder exists is refused" '[[ "$out" == *"another @dest"* ]] && [ ! -f .drivesync-include ]' "$out"

# ---- outside a project, usage -----------------------------------------------------------------------------------------
mkdir -p "$T/none"; cd "$T/none"
out=$(ds push); rc=$?; check "push outside a project" '[ $rc -ne 0 ] && [[ "$out" == *"not a drivesync project"* ]]' "$out"
out=$(ds); rc=$?; check "no command: usage, exit 1" '[ $rc -ne 0 ] && [[ "$out" == *"drivesync undo"* ]] && [[ "$out" == *"drivesync prune"* ]] && [[ "$out" != *"see \"restore\" below"* ]]' "$out"
out=$(ds frobnicate); rc=$?; check "unknown command: usage, exit 1" '[ $rc -ne 0 ] && [[ "$out" == *"drivesync push"* ]]' "$out"
echo x > "$T/none/.drivesync"; out=$(ds push); check "old .drivesync file: error naming it" '[[ "$out" == *"rename it to .drivesync-include"* ]]' "$out"

# ---- .drivesync-include validation --------------------------------------------------------------------------------
P="$T/proj"; newproj "$P" proj; cd "$P"
# The paths exist, so a refusal cannot come from the "missing" check instead.
mkdir -p a/data b .drivesync-x; ln -s a lnk; echo x > added.txt; echo x > base.txt
for bad in "." "a/../b" "a/./data" "a//data" "lnk//" "/abs" ".drivesync-x" "added.txt" "base.txt"; do
  printf '%s\n@dest proj\n' "$bad" > .drivesync-include; out=$(ds push); rc=$?
  check "listed path '$bad' refused" '[ $rc -ne 0 ] && [[ "$out" == *"$bad"* ]] && [[ "$out" != *"missing in"* ]] && [ ! -d "$B/proj" ]' "$out"
done
rm -rf a b .drivesync-x lnk added.txt base.txt
printf 'resources/\n' > .drivesync-include; out=$(ds push); check "no @dest: error naming the line" '[[ "$out" == *"add a line"* ]]' "$out"
printf 'resources/\n@dest\n' > .drivesync-include; out=$(ds push); rc=$?; check "empty @dest refused" '[ $rc -ne 0 ]' "$out"
printf 'resources/\n@dest a/../b\n' > .drivesync-include; out=$(ds push); rc=$?; check "@dest with .. refused" '[ $rc -ne 0 ] && [[ "$out" == *".."* ]]' "$out"
printf 'a..b\n@dest proj\n' > .drivesync-include; mkdir -p a..b; out=$(ds push); rc=$?; check "listed path 'a..b' accepted" '[ $rc -eq 0 ]' "$out"
rm -rf a..b "$B/proj"
printf '.config\n@dest proj\n' > .drivesync-include; mkdir -p .config; out=$(ds push); rc=$?; check "listed path '.config' (a name starting with a dot) accepted" '[ $rc -eq 0 ]' "$out"
rm -rf .config "$B/proj"
printf 'resources/\n@destination x\n' > .drivesync-include; out=$(ds push); rc=$?; check "'@destination x' is not read as @dest" '[ $rc -ne 0 ] && [[ "$out" == *"add a line"* ]]' "$out"

# ---- push: first push, replace/delete/add ---------------------------------------------------------------------------
newproj "$P" proj; cd "$P"
echo one > resources/a.txt; echo two > resources/b.txt; mkdir resources/sub; echo s > resources/sub/c.txt
out=$(ds push); check "first push: backup created, summary only" \
  '[ -f "$B/proj/resources/sub/c.txt" ] && [[ "$out" != *"  added"* ]] && [[ "$out" == *"5 added"* ]]' "$out"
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
sleep 1; out=$(ds pull); check "pull with no change: up to date, no new local version" '[[ "$out" == *"already up to date"* ]] && [ $(ls .drivesync | wc -l) -eq 1 ]' "$out"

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
out=$(perl -MPOSIX -e "POSIX::setsid(); exec @ARGV" "$DS" undo </dev/null 2>&1); check "undo without a terminal (own session, no controlling terminal): refused" '[[ "$out" == *"no terminal"* ]] && [ -d "$B/undo/.drivesync/$vu" ]' "$out"
out=$(yes_ds undo)
check "undo: backup back to before the push (file<->folder, .DS_Store, symlink)" 'diff -r "$before" "$B/undo/resources" >/dev/null && [ ! -d "$B/undo/.drivesync/$vu" ]' "$out
$(diff -r "$before" "$B/undo/resources")"
check "undo: project untouched, advice to pull" '[ -d resources/x ] && [[ "$out" == *"drivesync pull"* ]]' "$out"
out=$(ds pull); check "undo then pull: project equals backup" 'diff -r resources "$B/undo/resources" >/dev/null' "$out"
out=$(yes_ds undo); out=$(yes_ds undo); check "undo with no version: nothing to undo" '[[ "$out" == *"nothing to undo"* ]]' "$out"

# ---- restore ------------------------------------------------------------------------------------------------------------
R="$T/rest"; newproj "$R" rest; cd "$R"
snap() { rm -rf "$T/snap$1"; cp -pR resources "$T/snap$1"; }
same_as() { diff -r "$T/snap$1" resources >/dev/null 2>&1; }
echo 1 > resources/a; mkdir resources/d; echo 1 > resources/d/f; snap 0
ds push >/dev/null; sleep 1
echo 2 > resources/a; echo n > resources/n; rm -rf resources/d; echo nowfile > resources/d; snap 1
ds push >/dev/null; sleep 1
rm resources/n; echo 3 > resources/a; rm resources/d; mkdir resources/d; echo again > resources/d/g; snap 2
ds push >/dev/null; sleep 1
vs=($(ls "$B/rest/.drivesync"))
echo "local edit" > resources/a; echo mine > resources/mine; snap 3              # local changes, not pushed
out=$(ds restore "${vs[1]}"); r1=$(ls .drivesync | tail -n1)
check "restore of a push version: project = backup just before that push" 'same_as 0' "$out
$(diff -r "$T/snap0" resources)"
check "restore of a push version: local changes kept in a new pull version" \
  '[ "$(cat ".drivesync/$r1/resources/a")" = "local edit" ] && [ -f ".drivesync/$r1/resources/mine" ]' "$out"
check "restore says where the local changes went" '[[ "$out" == *"$r1"* ]]' "$out"
check "restore leaves the backup untouched" 'diff -r "$T/snap2" "$B/rest/resources" >/dev/null'
sleep 1; out=$(ds restore "$r1"); check "restore of the pull version that restore made: back to the local changes" 'same_as 3' "$out
$(diff -r "$T/snap3" resources)"
sleep 1; out=$(ds restore "${vs[2]}"); check "restore before the 3rd push" 'same_as 1' "$out"
sleep 1; out=$(ds restore "${vs[0]}"); check "restore before the 1st push: listed paths gone" '[ ! -e resources ] || [ -z "$(find resources -type f)" ]' "$out"
out=$(ds restore 2001-01-01_00-00-00); rc=$?; check "restore of an unknown version: refused" '[ $rc -ne 0 ]' "$out"

# Pull versions: base.txt, restore after a later push and after its base was pruned, undo marks them.
Q="$T/pullbase"; newproj "$Q" pullbase; cd "$Q"
echo 0 > resources/a; ds push >/dev/null; sleep 1; X=$(ls "$B/pullbase/.drivesync" | tail -n1)
echo local > resources/a; echo extra > resources/x; snap q1                    # local changes, not pushed
ds pull >/dev/null; L=$(ls .drivesync | tail -n1)
check "a pull version records its base (the newest push)" '[ "$(cat ".drivesync/$L/base.txt")" = "$X" ]' "$(cat ".drivesync/$L/base.txt")"
out=$(ds versions); check "versions shows a pull version's base" '[[ "$out" == *"(base: $X)"* ]]' "$out"
sleep 1; echo 2 > resources/a; echo y > resources/y; ds push >/dev/null; sleep 1   # a later push
out=$(ds restore "$L"); check "restore of a pull version after a later push: files from just before that pull" 'same_as q1' "$out
$(diff -r "$T/snapq1" resources)"
out=$(yes_ds prune "$L"); sleep 1                                              # deletes X, keeps L
check "prune by version name: the base X is deleted, L kept" '[ ! -e "$B/pullbase/.drivesync/$X" ] && [ -d ".drivesync/$L" ]' "$out"
check "prune records the newest push it deleted" '[ "$(cat "$B/pullbase/.drivesync/pruned.txt")" = "$X" ]' "$out"
echo changed > resources/a
out=$(ds restore "$L"); check "restore of a pull version whose base was pruned" 'same_as q1' "$out
$(diff -r "$T/snapq1" resources)"

M2="$T/mark"; newproj "$M2" mark; cd "$M2"
echo 0 > resources/a; ds push >/dev/null; sleep 1; echo 11 > resources/a; ds push >/dev/null; sleep 1
Y=$(ls "$B/mark/.drivesync" | tail -n1)
echo local > resources/a; ds pull >/dev/null; L=$(ls .drivesync | tail -n1); sleep 1
out=$(yes_ds undo)
check "undo lists the pull versions based on the push" '[[ "$out" == *"restoring pull version $L"* ]]' "$out"
check "undo marks them and keeps their files" '[ "$(cat ".drivesync/$L/base.txt")" = "undone $Y" ] && [ "$(cat ".drivesync/$L/resources/a")" = local ]' "$(cat ".drivesync/$L/base.txt")"
out=$(ds restore "$L"); rc=$?
check "restore of a marked pull version: refused before any change" '[ $rc -ne 0 ] && [[ "$out" == *"undo erased"* ]] && [ $(ls .drivesync | wc -l) -eq 1 ]' "$out"
sleep 1; echo other > resources/a; ds pull >/dev/null; K=$(ls .drivesync | tail -n1)   # an unmarked pull version
out=$(no_ds prune undone); check "prune undone answered no: nothing deleted" '[ -d ".drivesync/$L" ]' "$out"
out=$(yes_ds prune undone)
check "prune undone: deletes the marked pull versions only" '[ ! -d ".drivesync/$L" ] && [ -d ".drivesync/$K" ] && [[ "$out" == *"$L"* ]]' "$out"
out=$(ds prune undone); check "prune undone with none marked: says so" '[[ "$out" == *"no pull versions that can no longer be restored"* ]]' "$out"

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
# Kill the copying rsync itself (drivesync's child), as soon as the real run (the one with --backup-dir) starts.
"$DS" push >/dev/null 2>&1 & pid=$!
for i in $(seq 1 500); do pkill -f -- "--backup-dir=$B/intr" && break; sleep 0.01; done
wait $pid; rc=$?
vi=$(ls "$B/intr/.drivesync" 2>/dev/null | tail -n1)
check "interrupted push: drivesync fails, copy incomplete" '[ $rc -ne 0 ] && ! diff -r resources "$B/intr/resources" >/dev/null 2>&1'
check "interrupted push: version folder with complete added.txt" '[ -n "$vi" ] && [ $(wc -l < "$B/intr/.drivesync/$vi/added.txt") -eq 6 ]' "$(ls "$B/intr/resources" 2>&1)"
sleep 1; out=$(ds push)
check "retry after the interruption completes the push, in a second version folder" 'diff -r resources "$B/intr/resources" >/dev/null && [ $(ls "$B/intr/.drivesync" | wc -l) -eq 2 ]' "$out"
out=$(yes_ds undo); out=$(yes_ds undo); check "two undos after interrupted+retry: backup emptied of the pushes" '[ -z "$(ls -A "$B/intr/resources" 2>/dev/null)" ]' "$out"
F="$T/fail"; newproj "$F" fail; cd "$F"; echo x > resources/ok; echo y > resources/secret; chmod 000 resources/secret
out=$(ds push); rc=$?; check "rsync failing (unreadable file): error, exit 1" '[ $rc -ne 0 ] && [[ "$out" == *"rsync"* ]]' "$out"
chmod 644 resources/secret
S="$T/same"; newproj "$S" same; cd "$S"; echo 1 > resources/a; ds push >/dev/null
mkdir -p "$T/fakebin"; printf '#!/bin/sh\necho 2030-01-01_00-00-00\n' > "$T/fakebin/date"; chmod +x "$T/fakebin/date"
mkdir -p "$B/same/.drivesync/2030-01-01_00-00-00"; echo 22 > resources/a
out=$(PATH="$T/fakebin:$PATH" "$DS" push 2>&1); rc=$?
check "two runs in the same second: the second stops, nothing changed" '[ $rc -ne 0 ] && [ "$(cat "$B/same/resources/a")" = 1 ]' "$out"

# ---- dry run failing; symlink retargeted; read-only file; .DS_Store in a version; version without added.txt ----------
DF="$T/dryfail"; newproj "$DF" dryfail; cd "$DF"; echo 1 > resources/a; ds push >/dev/null; sleep 1
echo 22 > resources/a; chmod 000 "$B/dryfail/resources"
out=$(ds push); rc=$?; chmod 755 "$B/dryfail/resources"
check "dry run failing: error, nothing changed, no version folder" '[ $rc -ne 0 ] && [[ "$out" == *"dry run failed"* ]] && [ $(ls "$B/dryfail/.drivesync" | wc -l) -eq 1 ]' "$out"

L="$T/link"; newproj "$L" link; cd "$L"; mkdir resources/A resources/B; echo a > resources/A/f; ln -s A resources/d
ds push >/dev/null; sleep 1; rm resources/d; ln -s B resources/d; ds push >/dev/null
vl=($(ls "$B/link/.drivesync"))
out=$(ds restore "${vl[1]}")
check "restore of a retargeted folder symlink: old link back, nothing put inside its target" '[ "$(readlink resources/d)" = A ] && [ -z "$(ls resources/B)" ]' "$out"
out=$(yes_ds undo)
check "undo of a retargeted folder symlink: old link back, nothing put inside its target" '[ "$(readlink "$B/link/resources/d")" = A ] && [ -z "$(ls "$B/link/resources/B")" ]' "$out"

O="$T/ro"; newproj "$O" ro; cd "$O"; echo 1 > resources/a; chmod 444 resources/a; ds push >/dev/null; sleep 1
chmod 644 resources/a; echo 22 > resources/a; chmod 444 resources/a; ds push >/dev/null
vo=($(ls "$B/ro/.drivesync")); touch "$B/ro/.drivesync/${vo[1]}/.DS_Store" "$B/ro/.drivesync/${vo[1]}/resources/.DS_Store"
out=$(ds restore "${vo[1]}")
check "restore over a read-only file" '[ "$(cat resources/a)" = 1 ]' "$out"
check ".DS_Store left in a version folder is not put back" '[ ! -e .DS_Store ] && [ ! -e resources/.DS_Store ]'

rm "$B/ro/.drivesync/${vo[1]}/added.txt"
out=$(yes_ds undo); check "undo of a version without added.txt: refused, version kept" '[[ "$out" == *"no added.txt"* ]] && [ -d "$B/ro/.drivesync/${vo[1]}" ]' "$out"
out=$(ds restore "${vo[0]}"); rc=$?; check "restore across a version without added.txt: refused before any change" '[ $rc -ne 0 ] && [[ "$out" == *"no added.txt"* ]] && [ ! -d .drivesync ]' "$out"

AB="$T/absproj"; newproj "$AB" "$T/absdest"; cd "$AB"; echo z > resources/z
out=$(ds push); check "absolute @dest: backup in that folder" '[ -f "$T/absdest/resources/z" ]' "$out"

# ---- second review: restore safety, base checks, rm failures, nothing listed, version names ---------------------------
# A path no longer listed: restore must not touch it.
UL="$T/unlisted"; rm -rf "$UL"; mkdir -p "$UL/resources" "$UL/other"; cd "$UL"
printf '@dest unlisted\nresources/\nother/\n' > .drivesync-include; echo r > resources/r; echo v1 > other/doc
ds push >/dev/null; sleep 1; echo v2-longer > other/doc; echo n > other/new; ds push >/dev/null; sleep 1
vu2=$(ls "$B/unlisted/.drivesync" | tail -n1)
printf '@dest unlisted\nresources/\n' > .drivesync-include; echo precious > other/doc
out=$(ds restore "$vu2"); rc=$?
check "restore touching a path no longer listed: refused, nothing changed" \
  '[ $rc -ne 0 ] && [[ "$out" == *"no longer listed"* && "$out" == *"other/doc"* ]] && [ "$(cat other/doc)" = precious ] && [ -f other/new ] && [ ! -d .drivesync ]' "$out"

# A pull version whose base was undone from another folder of the same project (unmarked here).
UA="$T/undoneA"; newproj "$UA" undoneshared; cd "$UA"
echo 0 > resources/a; ds push >/dev/null; sleep 1; echo one > resources/one; ds push >/dev/null; sleep 1
echo local > resources/a; ds pull >/dev/null; L=$(ls .drivesync | tail -n1); sleep 1
UW="$T/undoneW"; rm -rf "$UW"; mkdir -p "$UW"; cp .drivesync-include "$UW/"; cd "$UW"; out=$(yes_ds undo); cd "$UA"
out=$(ds restore "$L"); rc=$?
check "restore of a pull version whose base was undone elsewhere: refused before any change" \
  '[ $rc -ne 0 ] && [[ "$out" == *"undo erased"* ]] && [ $(ls .drivesync | wc -l) -eq 1 ] && [ "$(cat resources/a)" = 0 ]' "$out"

# Malformed base.txt.
echo garbage > ".drivesync/$L/base.txt"; out=$(ds restore "$L"); rc=$?
check "restore with a malformed base.txt: refused" '[ $rc -ne 0 ] && [[ "$out" == *"not a version name"* ]]' "$out"
: > ".drivesync/$L/base.txt"; out=$(ds restore "$L"); rc=$?
check "restore with an empty base.txt: refused" '[ $rc -ne 0 ] && [[ "$out" == *"not a version name"* ]]' "$out"

# A deletion that fails stops restore, and the error says where the local files went.
RF="$T/rmfail"; newproj "$RF" rmfail; cd "$RF"
mkdir resources/ro; echo a > resources/ro/a; echo x > resources/x; ds push >/dev/null; sleep 1
echo b > resources/ro/b; chmod 555 resources/ro; ds push >/dev/null; sleep 1; vr=$(ls "$B/rmfail/.drivesync" | tail -n1)   # the backup holds ro/ read-only too
echo "local edit" > resources/x
out=$(ds restore "$vr"); rc=$?; chmod 755 resources/ro "$B/rmfail/resources/ro"
check "restore whose deletion fails: stops with an error, not reported as restored" \
  '[ $rc -ne 0 ] && [[ "$out" == *"could not remove"* ]] && [[ "$out" != *"restored the backup"* ]]' "$out"
check "restore stopped halfway: the error says where the local files went" \
  '[[ "$out" == *"could not remove"*"your files from before this restore are in"* ]] && [ "$(cat .drivesync/$(ls .drivesync | tail -n1)/resources/x)" = "local edit" ]' "$out"

# Nothing listed: push says so, the other commands still work.
NL="$T/nolist"; newproj "$NL" nolist; cd "$NL"; echo z > resources/z; ds push >/dev/null
printf '@dest nolist\n' > .drivesync-include
out=$(ds versions); rc=$?; check "nothing listed: versions still works" '[ $rc -eq 0 ] && [[ "$out" == *"pushes (backup)"* ]]' "$out"
out=$(ds push); rc=$?; check "nothing listed: push says to add paths" '[ $rc -ne 0 ] && [[ "$out" == *"lists nothing"* ]]' "$out"

# A version name already used in the other versions folder (restore's pull then a push in the same second).
SS="$T/samename"; newproj "$SS" samename; cd "$SS"; echo 1 > resources/a; ds push >/dev/null
mkdir -p ".drivesync/2030-01-01_00-00-00"; echo 22 > resources/a
out=$(PATH="$T/fakebin:$PATH" "$DS" push 2>&1); rc=$?
check "version name used in the project's folder: the push waits, then stops; backup unchanged" \
  '[ $rc -ne 0 ] && [[ "$out" == *"already used"* ]] && [ "$(cat "$B/samename/resources/a")" = 1 ]' "$out"

# prune by version name.
PV="$T/prunename"; newproj "$PV" prunename; cd "$PV"
echo 1 > resources/a; ds push >/dev/null; sleep 1; echo 22 > resources/a; ds push >/dev/null; sleep 1; echo 333 > resources/a; ds push >/dev/null
pv=($(ls "$B/prunename/.drivesync"))
out=$(yes_ds prune "${pv[1]}")
check "prune <version name>: deletes the older versions only" \
  '[ ! -d "$B/prunename/.drivesync/${pv[0]}" ] && [ -d "$B/prunename/.drivesync/${pv[1]}" ] && [ -d "$B/prunename/.drivesync/${pv[2]}" ]' "$out"
out=$(ds prune 2026-12-23_1); rc=$?; check "prune with a malformed version name: refused" '[ $rc -ne 0 ]' "$out"

# ---- third review: prune across folders, symlinked parents, nested paths, locale, permissions, @dest -------------
# prune run in another folder of the project (a clone, a worktree) deletes pushes a pull version here needs.
CA="$T/crossA"; CB="$T/crossB"; newproj "$CA" cross; newproj "$CB" cross
cd "$CA"; echo a1 > resources/a; echo b1 > resources/b; ds push >/dev/null; sleep 1
cd "$CB"; ds pull >/dev/null; sleep 1; echo mine > resources/a; ds pull >/dev/null; X=$(ls .drivesync | tail -n1); sleep 1
cd "$CA"; echo b2-longer > resources/b; ds push >/dev/null; sleep 1; echo a3-longer > resources/a; ds push >/dev/null
p3=$(ls "$B/cross/.drivesync" | tail -n1); yes_ds prune "$p3" >/dev/null
cd "$CB"; out=$(ds restore "$X"); rc=$?
check "restore of a pull version whose needed pushes were pruned from another folder: refused, nothing changed" \
  '[ $rc -ne 0 ] && [[ "$out" == *"prune deleted"* ]] && [ "$(cat resources/a)" = a1 ] && [ "$(cat resources/b)" = b1 ]' "$out"
echo none > ".drivesync/$X/base.txt"; out=$(ds restore "$X"); rc=$?
check "restore of a pull version based on no push, after a prune: refused" '[ $rc -ne 0 ] && [[ "$out" == *"prune deleted"* ]]' "$out"

# Every push pruned, then a pull: its base is the newest push pruned, and it can be restored.
AP="$T/allpruned"; newproj "$AP" allpruned; cd "$AP"
echo 1 > resources/a; ds push >/dev/null; sleep 1; echo 22 > resources/a; ds push >/dev/null; p2=$(ls "$B/allpruned/.drivesync" | tail -n1)
yes_ds prune 2099-01-01 >/dev/null; echo "local edit" > resources/a; ds pull >/dev/null; L=$(ls .drivesync | tail -n1)
check "a pull with no push version left: base is the newest push pruned" '[ "$(cat ".drivesync/$L/base.txt")" = "$p2" ]' "$(cat ".drivesync/$L/base.txt")"
sleep 1; out=$(ds restore "$L"); check "and it can be restored" '[ "$(cat resources/a)" = "local edit" ]' "$out"

# A symlinked folder above a listed path, on either side: refused before any change.
SL="$T/symparent"; rm -rf "$SL" "$T/shared"; mkdir -p "$SL" "$T/shared/data" "$T/shared/code"; cd "$SL"
ln -s ../shared a; echo d > a/data/x; printf 'a/data\n@dest symparent\n' > .drivesync-include
out=$(ds push); rc=$?
check "symlinked parent of a listed path in the project: push refused" '[ $rc -ne 0 ] && [[ "$out" == *"symlinks in listed paths"*"a (in the project)"* ]] && [ ! -d "$B/symparent" ]' "$out"
out=$(ds pull); rc=$?
check "symlinked parent of a listed path in the project: pull refused, link kept" '[ $rc -ne 0 ] && [ -L a ] && [ -d "$T/shared/code" ]' "$out"
rm a; mkdir -p a/data "$B/symparent"; echo d > a/data/x; ln -s "$T/shared" "$B/symparent/a"
out=$(ds push); rc=$?
check "symlinked parent of a listed path in the backup: push refused" '[ $rc -ne 0 ] && [[ "$out" == *"a (in the backup)"* ]] && [ -L "$B/symparent/a" ]' "$out"

# A nested listed path: folders above it are not in added.txt, so the first push can be restored and leaves
# the project's other files there.
NP="$T/nestedfirst"; rm -rf "$NP"; mkdir -p "$NP/a/data"; cd "$NP"
printf 'a/data\n@dest nestedfirst\n' > .drivesync-include; echo x > a/data/x; echo keep > a/keep
ds push >/dev/null; n1=$(ls "$B/nestedfirst/.drivesync" | tail -n1); sleep 1; echo xx > a/data/x; ds push >/dev/null
check "first push of a nested path: the folder above it is not in added.txt" '! grep -qx a "$B/nestedfirst/.drivesync/$n1/added.txt" && grep -qx a/data/x "$B/nestedfirst/.drivesync/$n1/added.txt"'
sleep 1; out=$(ds restore "$n1"); rc=$?
check "restore of that first push: listed path gone, the project's other file kept" '[ $rc -eq 0 ] && [ ! -e a/data/x ] && [ "$(cat a/keep)" = keep ]' "$out"

# Without a UTF-8 locale (a git GUI started from the Dock): accented names still go through.
LO="$T/locale"; newproj "$LO" locale; cd "$LO"
echo e > resources/$'e\xcc\x81t\xc3\xa9.txt'; echo E > resources/$'\xc3\x89t\xc3\xa9.txt'
out=$(env -u LANG -u LC_CTYPE LC_ALL=C "$DS" push 2>&1); rc=$?
check "push with the C locale: NFD and accented capital names copied" \
  '[ $rc -eq 0 ] && [ -f "$B/locale/resources/$(printf "e\xcc\x81t\xc3\xa9.txt")" ] && [ -f "$B/locale/resources/$(printf "\xc3\x89t\xc3\xa9.txt")" ]' "$out"

# A first push refused for a name leaves no backup folder (init of that name would then be refused).
FN="$T/firstname"; newproj "$FN" firstname; cd "$FN"; touch resources/$'new\nline'
out=$(ds push); rc=$?; check "first push refused for a name: says why, no backup folder left" '[ $rc -ne 0 ] && [[ "$out" == *"a newline"* ]] && [ ! -e "$B/firstname" ]' "$out"

# A change of permissions only is copied, with no version kept.
PM="$T/perms"; newproj "$PM" perms; cd "$PM"; echo p > resources/p; chmod 644 resources/p; ds push >/dev/null; sleep 1
chmod 600 resources/p; out=$(ds push)
check "permissions-only change: copied and reported, no version" \
  '[ "$(stat -f %Lp "$B/perms/resources/p")" = 600 ] && [[ "$out" == *"permissions resources/p"* ]] && [[ "$out" == *"no version kept"* ]] && [ $(ls "$B/perms/.drivesync" | wc -l) -eq 1 ]' "$out"

# @dest naming the folder of every backup, or with "." parts: refused. A trailing slash is fine.
DD="$T/destdot"; newproj "$DD" x; cd "$DD"; echo d > resources/d
for bad in "." "~/" "/" "a/./b" "a//b"; do
  printf 'resources/\n@dest %s\n' "$bad" > .drivesync-include; out=$(ds push); rc=$?
  check "@dest '$bad' refused" '[ $rc -ne 0 ] && [[ "$out" == *"path components"* ]] && [ ! -e "$B/resources" ]' "$out"
done
printf 'resources/\n@dest destdot/\n' > .drivesync-include; out=$(ds push); rc=$?
check "@dest with a trailing slash accepted" '[ $rc -eq 0 ] && [ -f "$B/destdot/resources/d" ]' "$out"

# Leading spaces of a listed path are removed, like trailing ones.
printf '  resources/  \n@dest destdot\n' > .drivesync-include; out=$(ds push); rc=$?
check "listed path with leading and trailing spaces: read without them" '[ $rc -eq 0 ] && [[ "$out" != *"missing"* ]]' "$out"

# undo whose version folder cannot be deleted: says so and fails (the folder stays a usable version).
UF="$T/undofail"; newproj "$UF" undofail; cd "$UF"; echo 1 > resources/a; ds push >/dev/null; sleep 1; echo 22 > resources/a; ds push >/dev/null
chmod 555 "$B/undofail/.drivesync"; out=$(yes_ds undo); chmod 755 "$B/undofail/.drivesync"
check "undo whose version folder cannot be deleted: error, not reported as erased" '[[ "$out" == *"could not delete"* ]] && [[ "$out" != *"erased the push"* ]]' "$out"
check "a deleted version leaves no hidden folder behind" '! ls -a "$B/prunename/.drivesync" | grep -q erasing'

# ---- base missing --------------------------------------------------------------------------------------------------------
M="$T/basemissing"; newproj "$M" "/nonexistent/where/x"; cd "$M"
out=$(ds push); rc=$?; check "backup location missing: error, nothing created" '[ $rc -ne 0 ] && [[ "$out" == *"not found"* ]]' "$out"
newproj "$M" "~/tildedest"; cd "$M"; echo t > resources/t; out=$(ds push); check "@dest ~/x goes to \$HOME/x" '[ -f "$HOME/tildedest/resources/t" ]' "$out"

echo; echo "$PASS passed, $FAIL failed"
rm -rf "$T"
[ $FAIL -eq 0 ]
