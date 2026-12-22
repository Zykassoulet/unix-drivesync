# drivesync

Backs up a repo's large folders (not tracked by git) to Google Drive, or any other folder.

- `git push` copies them to the backup.
- `git clone` / `git pull` copy them back.

## Install (once)

    bash install.sh

Settings are in `~/.config/drivesync/config`:
- `DRIVE_ROOT`: default backup folder (`Drive partagés/Ora/Animations ORA/Développements/backups/apps-resources`)
- `MIRROR=1`: files deleted locally are also deleted in the backup on push (set to 0 to keep them)

## Use in a repo

1. Create a `.drivesync` file at the repo root (see `drivesync.example`) and commit it.
2. Add the same folders to `.gitignore`.

Manual commands, inside a repo: `drivesync push`, `drivesync pull`.

Note: git now uses `~/.githooks` for all repos, so hooks in a repo's own `.git/hooks` no longer run.
