# drivesync: design decisions

The decisions behind drivesync, each with its reason, so that none is undone without knowing why it was made.
Usage is in README.md; the tests are in `tests/`. Where a fact was established by running something, the date is
given; "inferred" marks a reason not recorded at the time.

## Scope

- **One machine uses each project's backup.** Several machines writing or reading the same backup is out of
  scope: nothing handles or detects it. No lock file is used (inferred: with one writer there is nothing to
  serve). Other decisions rely on this scope: no `--iconv` (see "Copy"), and `undo` erasing a push.
- **Any folder is a project, git repository or not.** The project (`$ROOT`) is the nearest folder holding
  `.drivesync-include`, from the current folder up. drivesync itself never calls git; git only matters for the
  hooks and for ignoring `.drivesync/`.
- **The backup is any folder** (a sync client's folder on disk, an external disk, a network mount) **and stays a
  browsable copy**: files under their own paths, never storage by content hash, so an old version is opened
  directly from its version folder.
- **Push makes the backup equal to the project, deletions included; pull makes the project equal to the
  backup.** Each keeps what it replaces or deletes in a version folder. A change of permissions only is copied
  too, with no version (nothing was replaced); folder dates are not copied on their own. The former `MIRROR` setting (whether a
  push deletes) is gone: with versions, a deletion on push is recoverable.
- **Pull has no `--update`: dates do not decide.** The project becomes exactly the backup; the local files it
  replaces are kept in a version.
- **The original rsync (3.x) is required.** Apple's `/usr/bin/rsync` is openrsync: with `--backup`, its
  `--delete` silently does nothing (run 2026-12-22). Homebrew rsync 3.5.2 keeps both replaced and deleted files
  (run 2026-12-22). drivesync refuses to run when `RSYNC` is unset, not executable, or openrsync.
- **Bash 3.2 compatible** (macOS's bash).
- Not recorded: who pushed.

## The project file: `.drivesync-include`

- **`@dest` is required**, with no default. The file is committed, so every clone and worktree, whatever its
  folder is named, points to the same backup (a default from the folder name would differ between worktrees).
  `@dest` is relative to `DRIVE_ROOT`, absolute, or `~/...`. A missing `@dest` is an error naming the line to
  add. Refused: an empty `@dest`, a second `@dest`, and below the absolute or `~/` prefix, a `..`, `.` or empty
  component, or none at all (`@dest .`, `@dest ~/`, `@dest /`): each would make the backup root, or a folder
  outside it, this project's backup. A trailing `/` is accepted. `@destination x` is not read as `@dest`.
- **Leading and trailing spaces of a line are removed**: a listed name cannot start or end with a space.
- **Refused listed paths**, each for a reason:
  - absolute, `.` (the whole project), any `..` component: the path must stay inside the project;
  - an empty or `.` component (`a//b`, `a/./b`): `lnk//` got past the symlink check, and rsync `-R` reads `/./`
    as where the copied path starts, so `a/./data` landed as `data`. A name starting with a dot (`.config`) is
    accepted;
  - anything starting with `.drivesync`: drivesync's own names;
  - `added.txt`, `base.txt`: the names of a version folder's own files;
  - a symlink, in the project or in the backup (checked at each push and pull): rsync would replace the other
    side's folder with a link, or copy its content, depending on a trailing slash (run 2026-12-23). The folders
    above a listed path are checked too: with `a -> ../shared` and `a/data` listed, pull replaced the link `a`
    with a real folder (run).
- **A listed path missing in the source stops push or pull before any change**, naming the path and the side.
  To stop backing up a path, remove its line (its copy then stays in the backup, unversioned: a stated limit).
- **A file that lists nothing stops push and pull** ("lists nothing to back up"); `versions`, `undo` and `prune`
  still work, so old versions can be listed and pruned after unlisting everything. `restore` refuses every
  version then, as it refuses any version touching a path no longer listed (see "Restore").
- **The former name `.drivesync` is an error naming the file to rename; there is no fallback.** A file named
  `.drivesync` would also block creating the `.drivesync/` folder.
- **`.drivesync.example` was deleted**: `drivesync init` writes the same commented file, and the example would
  be a second way to start a project.
- **`drivesync` with no command, or an unknown one, prints the commands and exits 1.** No command used to mean
  push; the hooks name their command, so nothing relies on a default.

## `init`

- **Creates `.drivesync-include` in the current folder with `@dest <current folder name>` and no listed path.**
  The user lists what to back up; until then push and pull stop with "lists nothing to back up" (no path is
  guessed; the reason for not listing a default is not recorded).
- **Never overwrites**: refused when `.drivesync-include` exists in this folder.
- **Refused when `$DRIVE_ROOT/<folder name>` already exists**: another project in a folder of the same name
  would share that backup. The error says to write the file by hand with another `@dest`.
- Runs without looking for an enclosing project, by definition.

## Versions and their layout

```
<DEST>/                        the project's backup (@dest)
  resources/                   current state
  .drivesync/                  versions kept by pushes
    2026-12-22_17-42-05/       one folder per push that changed something (UTC)
      added.txt                paths this push added
      resources/x.webm         what this push replaced or deleted, at its own path
    pruned.txt                 the newest push version prune deleted
<ROOT>/.drivesync/             versions kept by pulls, same layout, plus base.txt
```

- **A version folder holds what its operation replaced or deleted, at its own path, plus `added.txt` listing
  what it added.** An added file has no old version; without the list, `restore` and `undo` could not remove it.
  `added.txt` lists listed paths and what is inside them only: rsync `-R` also creates the folders above a
  listed path (`a` for `a/data`), and listing them made `restore` refuse the version (a path not listed) and
  would make it remove the project's own folder `a` (run). `undo` of a first push therefore leaves those
  folders, empty, in the backup.
- **`added.txt` is plain text, one path per line**: bash reads it with `while read`. JSON would need `jq`, which
  macOS ships only since 15, for a single field.
- **`added.txt` is written from a dry run, before anything is copied**, so it is complete even when the copy is
  interrupted: the version is usable as is (deleting a listed file that was never copied does nothing). An
  interrupted run leaves no half-written file, and a retry lists only the rest (run 2026-12-23). A failed write
  (a full disk) stops before the real run: a short list would make `restore` and `undo` leave added files in
  place, silently.
- **A pull's version also holds `base.txt`**: the name of the newest push at the time of the pull: the newest
  push version, or when prune has deleted them all, the newest one it deleted (`pruned.txt`); `none` before any
  push. Why: see "Restore".
- **A version folder is created only when something changed**, after the dry run. Its name is the UTC
  second; a name already used in either versions folder (the backup's or the project's) makes it wait for the
  next second, three tries at most, then stop: two versions with one name would mix into one folder, and a push
  and a pull with the same name (a restore's pull followed by a push) could not be told apart by `restore`. A
  stop before that leaves nothing behind.
- **Only folders named `YYYY-MM-DD_HH-MM-SS` are versions**; every command ignores anything else in
  `.drivesync/` (`pruned.txt`, a `.erasing-…` folder left by a failed delete). Names are UTC, and `versions` and
  `prune` say so.
- **A version folder is deleted by renaming it first** (to `.erasing-<name>`), by `undo` and `prune`: it stops
  being a version at once, where an interrupted `rm -rf` could leave a version without its `added.txt`, which
  `undo` and `restore` refuse.
- **`<ROOT>/.drivesync/` is never committed: `install.sh` adds `.drivesync/` to git's global ignore list**, so no
  project has to remember it. Checked in a scratch repo (run, git 2.39.5): `.drivesync/` at the root and in a
  subfolder is ignored, `.drivesync-include` is still shown. It is hidden from git only: bundlers and file
  watchers see it (a stated limit).
- **`.DS_Store` files the Finder leaves in a version folder are never put back** by `restore` or `undo`.

## Copy: one primitive for push and pull

`copy push|pull` derives source, destination and versions folder from the direction; push and pull are the
same code.

- **`-R` from the project root**, so every path stays relative to the project in the copy, the version folder
  and the output. With the former `rsync a/data dest/a/`, `a/data/x.json` and `b/data/x.json` were both saved
  as `data/x.json` (run 2026-12-22). With `-R`, `--delete` on `./a/data` leaves `a/other` alone (run).
- **One rsync call for all listed paths.**
- **`--filter='-p .DS_Store'`, not `--exclude=.DS_Store`**: Finder files are never copied, but `--delete` still
  removes them with their folder. With `--exclude`, a deleted folder holding one stays, with no error (run).
- **Dry run (`-n`, `--out-format='%i %l %n'`) before the real run**: it gives `added.txt` before any copy, the
  per-file output, the size, and "already up to date" without creating a version folder. A failed dry run
  changes nothing.
- **The dry run's output goes to a temp file, read after rsync ends**: in bash 3.2 a loop on the right of a pipe
  loses its variables, and `< <(…)` loses rsync's exit status. Lines are cut at fixed width (flags, length,
  name), so names keep leading and trailing spaces. Lines for `./` and attribute-only lines (flags starting with
  `.`) are ignored, except a change of permissions (`p` in the flags). Added = flags ending in `+++++++++`.
  Lines for the folders above a listed path are ignored (see "Versions").
- **rsync runs with `LC_ALL=en_US.UTF-8`**: it escapes in its output what the locale says is not printable, and
  with no locale (a git GUI started from the Dock runs hooks with none) that is every NFD accent and `É` (run
  with `LC_ALL=C`). `-8` does not stop it for the bytes 0x80-0x9F (run).
- **A name rsync still prints escaped (`\#ooo`) stops the run before any change**: a newline, bytes that are not
  UTF-8, or the characters `\#` themselves. The escaped form cannot be mapped back. A backslash otherwise, or a
  tab, goes through (run).
- **The destination is created before the dry run**, otherwise rsync prints an unformatted "created directory"
  line; any stop before the real run removes it again, so "nothing changed" holds and a later `init` of that
  name is not refused.
- **Nothing is created when the backup location is missing** (Drive not running, disk not plugged in): for a
  relative `@dest`, `DRIVE_ROOT` must exist; for an absolute or `~/` one, its parent folder.
- **Real run = the same command plus `--backup --backup-dir=<version folder>`.** If it fails, the version folder
  is kept (its `added.txt` is complete) and drivesync exits 1.
- **No `--iconv`.** Without it, a name stored NFC in the project and NFD in the destination is deleted and
  copied again at every push (run, local disk, rsync 3.5.2). Google Drive keeps names byte for byte (run
  2026-12-23 in a throwaway folder of the real Drive), so with one machine per backup every name in the backup
  is as that machine wrote it. The same Drive run found modification dates kept (otherwise every push would copy
  and version every file), `-a` not failing on permissions, and `.drivesync/` and moving files into it working.
- **A file replaced by a folder, and the reverse, work**, with both old versions saved (run). The replaced item
  gets no output line of its own, so it is not printed as `replaced`.

## Restore

`restore <version>` brings the project's listed paths back to a version, in the project itself:
a push's version gives the backup's state just before that push; a pull's version gives the project's state
just before that pull.

- **It works in the project, not into a separate empty folder, and loses nothing**: it first pulls, so the
  project's current files go to a new pull version; everything it then removes or overwrites is the backup's
  content, still in the backup. It downloads only what differs, as a pull does.
- **That first pull's version is based on the newest push, so it can itself be restored: restoring it undoes
  the restore.**
- **After the pull, it reverts in the project, newest first, the push versions** down to the requested one
  included (a push's version), or those newer than the base (a pull's version), copying from the backup's
  version folders; then, for a pull's version, applies it (removes what its `added.txt` lists, copies back its
  files). The version folders are kept.
- **Why `base.txt`**: a pull's version is a reverse diff from the state that pull produced, which was the
  backup's state right after the newest push at that moment. Without the base name, that state could not be
  rebuilt once later pushes exist.
- **Restoring a pull version needs every push made after its base**, not the base's folder, only its name. Run
  in the same folder, `prune` deletes those pushes only together with the pull version: they are newer than the
  pull version. Run in another clone or worktree, it cannot delete this folder's pull versions, so it records
  in `<backup>/.drivesync/pruned.txt` the newest push it deletes, before deleting any; `restore` refuses a pull
  version whose base is older than that, or is `none` when anything was pruned. Found by a review: the earlier
  rule ("a missing base older than every push left was pruned") restored a wrong file with no error (run).
- **Everything to apply is checked before any change**: each version has `added.txt`; a pull version's
  `base.txt` holds a version name or `none` (anything else is refused: an empty base would select every push);
  its base is not marked undone; and every path the versions would touch is inside today's listed paths. The
  pull of step 1 covers only the listed paths, so a file under a path no longer listed would be overwritten or
  deleted with no version kept.
- **A base whose folder is gone, and that is not the one `pruned.txt` names, was undone**, by `undo` run from
  another clone or worktree, which cannot mark this folder's versions: refused. A backup pruned by a drivesync
  older than `pruned.txt` has none, so its pull versions with a pruned base are refused too (they can still be
  opened directly).
- **Once its pull has saved your files, restore names that version**, at once and in any later error: a restore
  stopped halfway and rerun would otherwise save the half-restored state and name that one.
- **Refused**: a name not shaped like a version; a name in neither versions folder; a name in both (ambiguous:
  open them directly).

## Undo

`undo` erases the newest push from the backup, as if it never happened; run again, it erases the one before.

- **Lossy, so it asks** (see "Guard"), listing the files the push added and the backup's current version of the
  files it replaced.
- **The project is not touched.** It then says that the project still holds the change: `drivesync pull` brings
  the project to the backup (keeping the local files in a version), otherwise the next push puts it back.
- **Removes what `added.txt` lists, files and links first, then folders deepest first**, each after deleting
  the `.DS_Store` the Finder may have put in it. A folder still not empty stops `undo`, naming it.
- **Puts saved files back one by one, removing what stands at the place first**: moving a file onto a folder
  would put it inside, silently, so a real folder at a file's place stops `undo`; a symlink to a folder would
  make `mv`/`cp` write inside its target, and `cp` cannot overwrite a read-only file, so the old entry is
  removed first (`restore` uses the same code, with copy instead of move).
- **A file that cannot be removed stops `undo` and `restore`**, naming it and saying to rerun once it is fixed:
  going on would put a saved file back beside it, or report the backup or project restored while it is not.
- **A version folder without `added.txt` is refused** (by `undo` and `restore`), instead of being erased after
  removing nothing.
- **Pull versions based on the undone push are marked, not deleted**: `base.txt` becomes `undone <push>`. The
  state right after that push is erased, so they can no longer be restored; but their files are the only copy of
  what the project held before those pulls, so they stay. The confirmation lists them; `versions` shows the mark.
- **Only the newest push can be undone; deleting a single push version is not offered**: restoring an older
  state needs every newer push version.

## Prune

- **`prune <YYYY-MM-DD>` or `prune <version name>` deletes the version folders older than that day or that
  version (UTC), in the backup and the project.** Version names sort in time order, so both are one text
  comparison; a day alone sorts before that day's names, so it means "before that day". A version name allows a
  cut inside a day. Anything else is refused: compared as text, `prune foo` would select every folder.
- **Pull versions are deleted first, then pushes, oldest first**, so a prune that stops halfway leaves no pull
  version whose pushes are gone; `pruned.txt` is written before any push is deleted, for the other folders.
- **`prune undone` deletes the pull versions marked undone**, which `restore` refuses. Deleting a pull version
  never breaks another restore: pull versions do not depend on each other.
- **Lossy, so it asks**, listing each folder and its size. It reports how many folders it actually deleted and
  exits 1 if any could not be.
- **Space grows until `prune` is run by hand** (no automatic pruning).

## Guard and output

- **Every deletion that keeps no version goes through one function, `confirm_loss`**: it lists what is lost,
  says it cannot be recovered, and goes on only when the user types `yes`. Lossy: `undo` and `prune`. Not
  lossy: push, pull, `restore` (their replaced files go to a version), `init` (creates a missing file only).
- **The answer is read from `/dev/tty`, and failing to open it refuses (exit 1)**: hooks run with stdin from
  `/dev/null` while a terminal exists, and `[ -r /dev/tty ]` says readable even without a terminal (run), so the
  open itself is the test.
- **No option skips the question.**
- **Calling `confirm_loss` before every such deletion is a rule of the code, checked in review**: bash cannot
  forbid an `rm` written elsewhere.
- **Every command that changes something prints one line per item, then a summary.** Push and pull print
  `replaced`/`deleted`/`added` lines, except when every item is added (a first push or a clone: thousands of
  lines), then only the summary (counts, size copied, version folder). The size adds up `%l` of `>f` lines only:
  folders report a size too. `undo` prints `removed`/`put back`; `prune` prints `deleted <folder>`.
- **`versions` changes nothing**: pushes (backup) and pulls (project), newest first, with sizes (from `du`, an
  approximation), totals, and each pull version's base.

## Hooks

- **Both hooks start by checking for `.drivesync-include` and exit silently without it**: `core.hooksPath` is
  global, so they run in every repository, and git runs them from the repository's root. A repository still
  holding only the former `.drivesync` is skipped without a message (owner's choice). A `.drivesync-include` in
  a subfolder of a repository is not seen by the hooks (drivesync typed by hand there still finds it).
- **Hooks always exit 0: drivesync never blocks git.** A failed backup (backup folder missing included) is
  printed, but the git push goes through.
- **`pre-push` runs `drivesync push` with stdin from `/dev/null`** (inferred: git feeds the hook's stdin with
  the refs being pushed, which are not for drivesync).
- **`post-checkout` pulls only on a clone** (or `git worktree add`): git then passes a previous HEAD made only of
  zeros (40, or 64 in a SHA-256 repository). A branch switch runs nothing. Leaving a branch with no commit yet
  (after `git checkout --orphan`) also looks like a clone and pulls (a stated limit; nothing is lost).
- **No `post-merge` hook** (it used to pull after every `git pull`), and no pull on a branch switch: the user runs
  `drivesync pull` when needed. Inferred reason: pull now makes the project exactly the backup, replacing and
  deleting local files (no `--update`), so running it on every git pull or checkout would replace unpushed work
  without being asked for. `install.sh` removes a `post-merge` installed by an earlier version.

## install.sh

- **macOS: rsync comes from Homebrew**; without `brew` it stops and says to install Homebrew. Any system: stop
  on openrsync.
- **The config stores `RSYNC` as `$(brew --prefix)/bin/rsync`, not a Cellar path**, which changes at each
  upgrade. drivesync calls `"$RSYNC"` because hooks started by a git GUI may not have `/opt/homebrew/bin` in
  `PATH` (tested with `PATH=/usr/bin:/bin`).
- **Rerunning keeps the existing `DRIVE_ROOT` without asking while it is still a folder** (every Mac reruns
  `install.sh` after an update); otherwise it asks. The config is rewritten whole, which drops `MIRROR`.
- **`DRIVE_ROOT` is typed, not guessed**: where Drive keeps its files differs between systems and the Mac's
  language. Read with `read -e` without `-r`, because a path dragged from the Finder escapes spaces with `\`;
  trailing spaces and surrounding quotes are removed, `~/` is expanded. **A relative path is refused**: drivesync
  runs from any folder, so it would mean a different folder each time.
- **It says what it replaces**: a global `core.hooksPath` naming another folder (its hooks stop running), and a
  hook in `~/.githooks` of the same name that is not drivesync's (it does not mention drivesync).
- **Config values are written with `printf %q`**, so a path holding `"`, `$` or a backquote still loads.
- **The global ignore file is the one git reads**: `git config --global --type=path --get core.excludesFile`
  (`--type=path` expands `~`), else `${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore` (git's default). The line
  `.drivesync/` is added once (the trailing `/` matches folders only), after a newline when the file does not
  end with one.

## Limits (stated in README.md)

- A deleted empty folder is kept in no version folder.
- A file created between the dry run and the real run is copied but missing from `added.txt`.
- Symlinks in listed paths are refused, and names rsync prints escaped (a newline, bytes that are not UTF-8,
  `\#`).
- A case-only rename (`a.txt` to `A.txt`, on a case-insensitive disk) is printed as one deletion; the backup ends
  with `A.txt` and `undo` puts `a.txt` back (run).
- `undo` of a first push leaves the folders above a nested listed path, empty, in the backup.
- Removing a line from `.drivesync-include` leaves that path in the backup, unversioned, and `restore` refuses a
  version touching it (it would change files no version keeps).
- A tool that rewrites identical files with new dates makes every push copy them and keep a version of each.
- `<ROOT>/.drivesync/` is hidden from git only.
- An orphan branch's checkout runs the clone pull.
- `core.hooksPath` is global: a repository's own `.git/hooks` no longer run.
- Backup folder missing: drivesync says so and changes nothing, but the git push goes through.

## Open findings

1. Backup folder unreachable during `git push`: drivesync fails, the hook exits 0, and the push succeeds with
   no backup made.
2. `core.hooksPath` is global: repositories' own `.git/hooks` do not run.
3. Space grows until `prune` is run by hand.
4. `legacy/chromeapp-loreal/.drivesync` (committed) still has the former name, so its hooks skip it silently.
   `legacy/` is frozen per Ora's CLAUDE.md; renaming it is the owner's call.
