# drivesync: keep the versions a push or a pull replaces or deletes

Status: implemented on 2026-12-23, uncommitted. Tests of step 13: 58 cases for drivesync and 17 for install.sh and
the hooks, all passing (scratch scripts, not in the repo).

## Scope

- **drivesync works in any folder, git repository or not.** A project is the folder holding a
  `.drivesync-include` file: drivesync looks for it in the current folder, then in each parent, and works from
  there (`$ROOT`). drivesync itself never calls git. git only matters for the hooks and for ignoring
  `.drivesync/` folders.
- **One machine uses each project's backup.** Several machines writing or reading the same backup is out of
  scope: nothing in drivesync handles it or checks for it.
- The backup stays a browsable copy: folders and files under their own paths, never storage by content hash.
- Push makes the backup equal to the project, deletions included; pull makes the project equal to the backup.
  Each keeps what it replaces or deletes in a version folder: push in the backup's `.drivesync/`, pull in the
  project's `.drivesync/`. An old version is opened directly from these folders. (The `MIRROR` setting is
  removed: with versions, a deletion on push is recoverable.)
- drivesync uses the original rsync (3.x), installed by `install.sh` through Homebrew on macOS. Apple's
  `/usr/bin/rsync` is openrsync: with `--backup`, its `--delete` silently does nothing (run on 2026-12-22).
  Homebrew rsync 3.5.2 keeps both replaced and deleted files (run on 2026-12-22).
- The backup folder is any folder (a sync client's folder, an external disk, a network mount).
- Every command that can lose data asks first (see "Guard"); every command that changes something says what it
  changed (see "Output").

Not required: recording who pushed.

## The project file: `.drivesync-include`

```
# Folders and files to back up, one per line, relative to this file's folder. Git-ignore them too.
resources/

# Required: the backup folder, relative to DRIVE_ROOT (the folder install.sh asked for), absolute, or ~/...
@dest Globe
```

- `@dest` is required. The file is committed, so every clone and worktree, whatever its folder is named, points
  to the same backup. A file without `@dest` is an error naming the line to add. Refused: an empty `@dest`, and
  one with a `..` component (it would point at the backup root or outside it).
- Refused listed paths: absolute; `.`; any `..` component; an empty or `.` component (`a//b`, `a/./b`: a name
  starting with a dot, like `.config`, is accepted); anything starting with `.drivesync`; `added.txt`
  (the name of the version folders' own file); a symlink, in the project or in the backup (rsync would replace
  the other side's folder with a link, or copy its content, depending on a trailing slash: run on 2026-12-23).
- No `.drivesync-include` in the current folder or any parent: every command except `init` says "not a
  drivesync project: no .drivesync-include in <folder> or its parents" and exits 1.
- `drivesync` with no command, or an unknown command, prints the list of commands and exits 1. (Today, no
  command means push; the hooks name their command.)
- Removing a line from `.drivesync-include` leaves that path's copy in the backup, unversioned, and `restore`
  no longer covers it (stated in the README).
- A folder holding a file named `.drivesync` (the former name) gets an error naming the file to rename. There is
  no fallback to the old name. (That file would also block creating the `.drivesync/` folder.)

## Layout

```
<DEST>/                                    the project's backup folder (@dest)
  resources/                               current state
  .drivesync/                              versions kept by pushes
    2026-12-22_17-42-05/                   one folder per push that changed something (UTC time of the push)
      added.txt                            paths this push added, one per line
      resources/videos/intro.webm          the version this push replaced or deleted, at its own path

<ROOT>/.drivesync/                         versions kept by pulls, same layout
  2026-12-23_09-10-00/
    added.txt
    resources/videos/intro.webm            the local version this pull replaced or deleted
```

- A version folder holds what its operation replaced or deleted; `added.txt` lists what it added. An added file
  has no old version, and without the list `restore` and `undo` could not remove it. The pull's `added.txt` is
  read by no command: it is there for the user, and because push and pull share one code path.
- `added.txt` is written from a dry run (rsync `-n`: it lists what it would do and changes nothing), before
  anything is copied, so it is complete even when the copy is interrupted: an interrupted version is usable as
  it is (deleting a listed file that was never copied does nothing). An interrupted run leaves no half-written
  file, and a retry lists only the rest (run on 2026-12-23).
- Only folders named like a version (`YYYY-MM-DD_HH-MM-SS`) are versions: `versions`, `restore`, `undo` and
  `prune` ignore anything else. Names and dates are UTC, and `versions` and `prune` say so.
- `added.txt` is plain text, one path per line: bash reads it with `while read` and needs nothing else. JSON
  would need `jq`, which macOS ships only since 15, for a single field.
- `<ROOT>/.drivesync/` is never committed: `install.sh` adds `.drivesync/` to git's global ignore list (step 1).
  Checked in a scratch repo (run, git 2.39.5): `.drivesync/` at the root and in a subfolder are ignored,
  `.drivesync-include` is still shown. It is hidden from git only: bundlers and file watchers that scan the
  project see it (README says so).

## Guard on lossy operations

A deletion or overwrite that keeps no version is lossy. drivesync asks before each of them through one
function, `confirm_loss`, which lists what will be lost, says it cannot be recovered, and goes on only when the user types `yes`.
It reads the answer by opening `/dev/tty`; when that open fails (no terminal), it refuses and exits 1. The open
itself is the test: `[ -r /dev/tty ]` says readable even without a terminal (run). No option skips the
question. Calling `confirm_loss` before every such deletion is a rule of the code, checked in review: bash cannot forbid an
`rm` written elsewhere.

| Operation | Lossy? |
|---|---|
| push | no: old versions go to the backup's `.drivesync/` |
| pull | no: old local versions go to the project's `.drivesync/` |
| `init`, `restore` | no: they only create (a missing file, an empty folder's content) |
| `undo` | yes: the files the undone push wrote to the backup |
| `prune` | yes: the versions it deletes |

## Output

Every command that changes something prints one line per item, then a summary line:

| Command | Lines | Summary |
|---|---|---|
| push, pull | `replaced <path>`, `deleted <path>`, `added <path>`; none when every item is added (a first push, a clone: thousands of lines) | counts, size copied, and the version folder holding the old versions (or "already up to date") |
| `init` | — | the file created, its `@dest`, and what to do next: commit it, git-ignore the listed paths, create them before the first push |
| `restore` | — | files written, size, the folder |
| `undo` | `removed <path>` (files the push added), `put back <path>` (files it replaced or deleted) | the version folder erased |
| `prune` | `deleted <version folder> (<size>)` | folders deleted, space freed |

`versions` changes nothing and only lists.

## Steps

### 1. install.sh

- **Original rsync.** macOS: if `brew` is missing, stop and say to install Homebrew; otherwise
  `brew install rsync` when the formula is not installed. Any system: stop if `rsync --version` says
  `openrsync`. Write the path in the config as `RSYNC=...` (`$(brew --prefix)/bin/rsync` on macOS, not a
  Cellar path, which changes on upgrade). drivesync calls `"$RSYNC"`, because hooks started by a git GUI may
  not have `/opt/homebrew/bin` in `PATH`, and stops with an error when `RSYNC` is unset or points to openrsync.
- **Keep an existing config.** Every Mac reruns `install.sh` for this version. When the config exists and its
  `DRIVE_ROOT` is still a folder, keep it without asking again (otherwise ask); write `RSYNC`; drop the `MIRROR`
  line. Values are written with `printf %q`, so a path holding `"`, `$` or a backquote does not break the config.
- **Global ignore.** Add the line `.drivesync/` once to the file git reads as its global ignore list:
  `git config --global --type=path --get core.excludesFile` (expands `~`), or
  `${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore` when that is unset (git's default). Create its folder if
  missing; add a newline first when the file does not end with one. The trailing `/` matches folders only.

### 2. Rename to `.drivesync-include`, find the project without git, require `@dest`, check in hooks

One change, because each part breaks the others when alone (hooks checking `.drivesync-include` in front of a
drivesync reading `.drivesync` would stop every backup; a `.drivesync` file blocks the `.drivesync/` folder):

- drivesync finds `$ROOT` by walking up from the current folder (replaces `git rev-parse --show-toplevel`).
- It reads `.drivesync-include`, requires `@dest`, refuses the listed paths and the old file name as described
  in "The project file".
- `pre-push` and `post-checkout` start with `[ -f .drivesync-include ] || exit 0`: `core.hooksPath` is global,
  and git runs hooks from the repository's root, so a repository without that file never runs drivesync and
  shows nothing. A `.drivesync-include` in a subfolder of a repository is not seen by the hooks; drivesync typed
  by hand from that subfolder still finds it. A repository still holding only `.drivesync` is skipped without a
  message (owner's choice).
- `.drivesync.example` is deleted: `drivesync init` (step 3) writes the same commented file, so the example
  would be a second way to start a project.
- Repos to migrate: on this Mac, only `legacy/chromeapp-loreal/.drivesync` (committed). `legacy/` is frozen per
  Ora's CLAUDE.md; renaming it there is the owner's call.

### 3. drivesync init

Creates `.drivesync-include` in the current folder: the listed path `resources/` and `@dest <name of the current
folder>`, with the comments shown in "The project file". Refuses when `.drivesync-include` already exists in
this folder (it never overwrites), and when `$DRIVE_ROOT/<name of the current folder>` already exists (another
project with the same folder name would share that backup): it then says to write the file with another
`@dest`. The user then edits the file if the defaults do not fit. Runs outside a project, by definition.

### 4. Test the real backup folder (before step 5)

On the local disk (run, rsync 3.5.2), a file stored NFC in the project and NFD in the destination is deleted
and copied again at every push without `--iconv`, and also with `--iconv=utf-8-mac,utf-8`; with
`--iconv=utf-8,utf-8-mac` the push is up to date. The reviewer found the opposite order needed for pull. On a
throwaway folder of the real shared drive, push twice then pull, for a name created NFC and one created NFD in
the project; expect "up to date" every time.

**Result (run on 2026-12-23, in a throwaway folder of `Mon Drive`, same Drive filesystem, then deleted):** Drive
keeps names byte for byte (an NFC name stays NFC, an NFD name stays NFD), so the second push is up to date with
no `--iconv`. With one machine per backup, every name in the backup comes from that machine as written: no
`--iconv`. Dates, a symlink, `.drivesync/` and moving files into it all work; a pull into a fresh folder gives an
identical copy, and a second pull is up to date. drivesync never
renames files.

On the same throwaway folder, also check: modification dates survive (otherwise every push copies and versions
every file again); `-a` does not fail on permissions; a `.drivesync/` folder is accepted; moving a file into it
(what `--backup-dir` does) works. The README states that a tool rewriting identical files with new dates makes
every push copy and version them.

### 5. One copy primitive, used by push and pull

`copy <direction: push|pull>` derives the source, the destination and the versions folder from the direction:
push copies `$ROOT` to `$DEST` with versions in `$DEST/.drivesync/`; pull the reverse, with versions in
`$ROOT/.drivesync/`. In order:

1. **Check the listed paths.** Every one must exist in the source and be a symlink on neither side. Otherwise
   change nothing; name the paths, the cause (missing, symlink) and the side (project or backup); exit 1. To
   stop backing up a path, remove its line from `.drivesync-include`.
2. **Create the destination and its versions folder** with `mkdir -p` (`$DEST` does not exist before the first
   push of a project). The base check stays: when the folder holding `$DEST` is missing (Drive not running, disk
   not plugged in), nothing is created ("Not in this plan" 1).
3. **Dry run**, one rsync call for all listed paths, output into a `mktemp` file:
   ```
   cd "<source>" && "$RSYNC" -naR --delete --filter='-p .DS_Store' --out-format='%i %l %n' \
     "./<path 1>" "./<path 2>" … "<destination>/"
   ```
   rsync exiting non-zero: print its error, change nothing, exit 1. The file is read after rsync ends (bash 3.2:
   a loop on the right of a pipe loses its variables; `< <(…)` loses rsync's exit status), line by line with
   `IFS= read -r`, cutting the fixed-width flags, then the length, then the rest as the name (names keep
   leading and trailing spaces). A name printed with an escape (`\#`, e.g. a newline) cannot be mapped back:
   stop and name it. A line for `./` (the destination itself) is ignored. Lines starting with `.` are
   attribute-only changes and ignored.
4. **Nothing changed** (no other line): print "already up to date", exit 0. No version folder was created.
5. **Version folder** `<versions>/$(date -u +%Y-%m-%d_%H-%M-%S)`, created now with `mkdir` without `-p`; stop
   if it exists (two runs in the same second). Write `added.txt`: each line whose flags end in `+++++++++`
   (file, folder, link).
6. **Real run**: the same command without `-n`, plus `--backup --backup-dir="<version folder>"`. Its output is
   not parsed. rsync exiting non-zero: print its error, keep the version folder (usable: `added.txt` is
   complete), exit 1.
7. **Print** from the dry-run file: each replaced, deleted and added path (none when every item is added),
   then the summary. Sizes add up `%l` of `>f` lines only (folders report a size too).

Notes:

- `-R` from the root keeps every path relative to the project, in the copy, in the version folder and in the
  output. With plain `rsync a/data dest/a/` (today's form), `a/data/x.json` and `b/data/x.json` are both saved
  as `data/x.json` (run on 2026-12-22). With `-R`, `--delete` on `./a/data` leaves `a/other` alone (run).
- `--filter='-p .DS_Store'` excludes Finder's `.DS_Store` files but lets `--delete` remove them with their
  folder. With `--exclude=.DS_Store`, a deleted folder holding one stays, with no error (run).
- A file replaced by a folder, and the reverse, work with `--delete` and both old versions are saved (run); the
  replaced item gets no output line of its own, so it is not printed as `replaced`.
- Limits, stated in the README: a deleted empty folder is kept in no version folder; a file created between the
  dry run and the real run is copied but missing from `added.txt`.

### 6. drivesync push

`copy push`.

### 7. drivesync pull

`copy pull`: the project becomes the backup's current state, and every local file the pull replaces or deletes
is kept in `$ROOT/.drivesync/<stamp>/`. No `--update`: dates do not decide.

### 8. drivesync versions

Two sections, "pushes (backup)" and "pulls (project)": version folders newest first (UTC), each with its size,
then the total.

### 9. drivesync restore <push version> <empty folder>

Writes into `<empty folder>` the state of the listed paths just before that push:

1. copy the current state of each listed path from `$DEST`, with the same `.DS_Store` filter;
2. for each version folder of the backup from the newest down to `<push version>` included: delete what its
   `added.txt` lists (files and links, then folders deepest first), then copy its saved files over.

Refuses a non-empty folder, and a name that is not one of the backup's version folders (a pull's version is
opened directly instead).

### 10. drivesync undo

Erases the newest push from the backup, as if it had never happened. The project is not touched. With V the
newest version folder of the backup:

0. No version folder in the backup: say "nothing to undo", exit 1.
1. Ask through `confirm_loss`, listing what is lost: the files V added, and the backup's current version of the files V
   replaced.
2. Delete what V's `added.txt` lists: files and links first, then folders deepest first, each after deleting
   the `.DS_Store` the Finder may have put in it. A folder that is still not empty stops `undo` with an error
   naming it.
3. Move V's saved files back to their place one by one, overwriting a file; a folder standing at a file's place
   stops `undo` with an error naming it (moving a file onto a folder would put it inside, silently).
4. Delete V.
5. Print that the project still holds the undone change: `drivesync pull` brings the project to the backup's
   state (keeping the local versions in the project's `.drivesync/`), otherwise the next push puts the change
   back.

`undo` run again erases the push before.

### 11. drivesync prune <date>

Deletes, after `confirm_loss`, the version folders older than `<date>` (YYYY-MM-DD, UTC), in the backup's and the
project's `.drivesync/`. A `<date>` not in that format is refused (compared as text, `prune foo` would select
every folder).

### 12. README.md

The project file and `init`, the version folders, the commands, the guard, the output, the Homebrew
requirement, one machine per backup, any backup folder, the limits of step 5, and that `.drivesync/` is
visible to bundlers and file watchers. Also: removing a line from `.drivesync-include` leaves that path in the
backup, unversioned; a tool rewriting identical files with new dates makes every push copy and version them;
leaving a branch that has no commit yet (after `git checkout --orphan`) runs the clone pull too, since git
reports that branch's missing commit as zeros, like a clone. "Use in a repo" points to `drivesync init` instead of the example file
(which README misnames `drivesync.example`).

### 13. Tests (scratch folders only, never the real backup folder)

| Scenario | Expected |
|---|---|
| push with one file replaced, one deleted, one added | old versions in the backup's version folder, `added.txt` = the added file, names printed |
| pull after the backup changed (one replaced, one deleted, one added) | project equals the backup; old local versions in the project's `.drivesync/<stamp>/` |
| push or pull with no change | no version folder, "already up to date" |
| listed path missing in the project (push) / in the backup (pull) | nothing changed, error naming the path and the side, exit 1 |
| listed `a/data` and `b/data`, one file replaced in each | both old versions kept, at `a/data/...` and `b/data/...` |
| listed single file | pushed, replaced and restored like a folder's file |
| a file replaced by a folder, and the reverse | `restore` and `undo` give back the earlier state |
| added symlink | in `added.txt`; removed by `undo` |
| deleted folder holding a `.DS_Store` in the destination | folder deleted |
| name with a space, with an accent | handled; name with a newline: refused before any change |
| push interrupted (kill rsync), retried, then `undo` twice | version folder with a complete `added.txt`; the retry lists only the rest; backup back to before the first attempt |
| rsync failing (a source file unreadable, `chmod 000`) | error printed, exit 1 (a read-only destination folder does not fail: rsync, as owner, changes its mode) |
| dry run failing | nothing changed, no version folder, exit 1 |
| first push of a new project (`$DEST` missing) | `$DEST` created; `added.txt` has no `./` line; every item added, summary only |
| `git clone` of a project | summary only, no line per file |
| listed path that is a symlink, in the project / in the backup | refused, nothing changed |
| `undo` of a push that replaced a file by a folder, after a `.DS_Store` was put in that folder | folder removed, file back |
| `undo` with no version | "nothing to undo", exit 1 |
| `prune foo`, `prune 23-12-2026` | refused |
| `drivesync` with no command / an unknown command | list of commands, exit 1 |
| two runs in the same second | the second stops |
| `restore` before the 1st of 3 pushes | equals a copy taken by hand before that push |
| `restore` into a non-empty folder / with a pull's version | refused |
| `undo` after a push that replaced, deleted and added | backup equal to before that push, version folder gone, project untouched |
| `undo` then pull | project equal to the backup, undone files in the project's `.drivesync/` |
| `undo` or `prune`, answer other than `yes` / no terminal | nothing changed / refused, exit 1 |
| `prune` | only older folders deleted, in both places; `restore` of a kept version still works |
| `versions` | both sections, sizes, totals |
| `init` outside a project / `init` again / `init` when `$DRIVE_ROOT/<folder>` exists | file created with `resources/` and `@dest <folder>` / refused / refused, asks for another `@dest` |
| `.drivesync-include` without `@dest`; with an absolute `@dest`; with `@dest ~/x`; with an empty `@dest` or `@dest a/../b` | error naming the line / backup in that folder / in `$HOME/x` / refused |
| listed path `.`, `a/../b`, absolute, `.drivesync`, `added.txt` | refused (`a..b` accepted) |
| folder with a `.drivesync` file | error naming the file to rename |
| any command but `init` outside a project | "not a drivesync project…", exit 1 |
| command run from a subfolder of the project | works from the folder holding `.drivesync-include` |
| project that is not a git repository | same results as in a repository |
| `git push` / `git clone` in a repository without `.drivesync-include` | drivesync not run, no output |
| `git clone`, `git worktree add` of a project | pull fills the listed paths from `@dest` |
| hook run with `PATH=/usr/bin:/bin` | uses `$RSYNC` from the config |
| `install.sh` on a Mac with an existing config | `DRIVE_ROOT` kept without asking, `RSYNC` added, `MIRROR` gone; asked again when `DRIVE_ROOT` is no longer a folder |
| backup folder path holding `"`, `$`, a backquote | config still loads |
| `install.sh` twice, with and without `core.excludesFile` set | `.drivesync/` once in the right ignore file; `git status` does not show `.drivesync/` |

## Not in this plan (findings still open)

1. Backup folder unreachable: drivesync says "skipped" and lets the git push succeed.
2. `core.hooksPath` is global: repos' own `.git/hooks` do not run.
3. Space grows until `prune` is run by hand.
