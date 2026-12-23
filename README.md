# drivesync

Backs up a project's large folders (not tracked by git) to a backup folder: Google Drive's folder on disk, an
external disk, any folder. The backup stays a plain copy you can browse, and every file a push or a pull
replaces or deletes is kept, so nothing is lost by mistake.

- `git push` backs them up (`drivesync push`).
- `git clone` restores them (`drivesync pull`). After that, run `drivesync pull` yourself when needed: `git pull`
  and switching branches do not.

One machine uses each project's backup. drivesync does not handle several machines writing or reading the same
backup.

## Install (once per Mac, and again after updating drivesync)

    bash install.sh

It installs the original rsync with Homebrew (Apple's `/usr/bin/rsync` cannot keep versions), asks for the
backup folder the first time, installs the script in `~/bin` and the git hooks in `~/.githooks`, and adds
`.drivesync/` to git's global ignore list.

Settings are in `~/.config/drivesync/config`:
- `DRIVE_ROOT`: the backup folder. For Ora, the folder `Ora/Animations ORA/Développements/backups/apps-resources`
  of the shared drives, on a Mac for example
  `~/Library/CloudStorage/GoogleDrive-<account>/Drive partagés/Ora/Animations ORA/Développements/backups/apps-resources`
  (`Shared drives` instead of `Drive partagés` on a Mac in English).
- `RSYNC`: the rsync drivesync uses.

## Use in a project

1. In the project's folder, run `drivesync init`. It creates `.drivesync-include`, naming the backup folder
   after the project's folder (`@dest <name>`, below `DRIVE_ROOT`) and listing nothing yet.
2. Add the folders and files to back up, one per line below `@dest`. `@dest` can also be changed: relative to
   `DRIVE_ROOT`, absolute, or `~/...`.
3. Commit `.drivesync-include`, and add the listed folders to `.gitignore`.

The project is the folder holding `.drivesync-include`: commands work from any of its subfolders, in a git
repository or not.

## Commands

| Command | What it does |
|---|---|
| `drivesync push` | Makes the backup equal to the project, deletions included. What it replaces or deletes goes to `<backup>/.drivesync/<UTC time>/`. |
| `drivesync pull` | Makes the project equal to the backup. What it replaces or deletes goes to `<project>/.drivesync/<UTC time>/`. |
| `drivesync versions` | Lists the version folders (pushes in the backup, pulls in the project) with their sizes. |
| `drivesync restore <version>` | Brings the project back to a version: a push's (the backup just before that push) or a pull's (your files just before that pull). Your current files go to a new pull version first, so restoring that one undoes the restore. |
| `drivesync undo` | Erases the last push from the backup (asks first). Then `drivesync pull` brings the project back too. |
| `drivesync prune <YYYY-MM-DD or version>` | Deletes the version folders older than that day, or than that version as `versions` prints it (UTC; asks first). |
| `drivesync prune undone` | Deletes the pull versions that can no longer be restored because `undo` erased their base push (asks first). |

An old version of a file can also be opened directly from its version folder. Each version folder holds
`added.txt`, the files that push or pull added; a pull's also holds `base.txt`, the push it is relative to.
After `undo` erases a push, the pull versions based on it can no longer be restored (their files stay, and
`versions` shows them as `undone`). The same holds for a pull version when `prune`, run in another clone or
worktree of the project, deleted pushes it needs: `restore` refuses it and its files stay. Push and pull print each file they replaced, deleted or added
(only a summary when everything is new, as on a clone). `undo` and `prune` delete for good: they list what will
be lost and go on only when you type `yes`.

## Limits

- A deleted empty folder is kept in no version folder.
- A file created during a push, between rsync's dry run and the copy, is copied but missing from `added.txt`.
- Listed paths that are symlinks, or that have a symlinked folder above them, are refused. Names holding a newline
  or bytes that are not UTF-8 are refused.
- A listed name cannot start or end with a space (the spaces around a line are removed).
- Renaming a file by its case only (`a.txt` to `A.txt`) is printed as a deletion; the backup still ends right.
- `undo` of a first push leaves the folders above a nested listed path (`a` for `a/data`) in the backup, empty.
- Removing a line from `.drivesync-include` leaves that path in the backup, unversioned, and `restore` refuses a
  version touching it.
- A tool that rewrites identical files with new dates makes every push copy them and keep a version of each.
- `<project>/.drivesync/` is hidden from git only: bundlers and file watchers that scan the project see it.
- Leaving a branch that has no commit yet (after `git checkout --orphan`) also runs the clone pull: git reports
  that branch's missing commit as zeros, as on a clone. Nothing is lost (your files go to `.drivesync/`).
- git now uses `~/.githooks` for all repositories, so hooks in a repository's own `.git/hooks` no longer run.
  `install.sh` says so when it replaces another global hooks folder, or a hook there that is not drivesync's.
- When the backup folder is missing (Drive not running, disk not plugged in), drivesync says so, but the git push
  still goes through.
