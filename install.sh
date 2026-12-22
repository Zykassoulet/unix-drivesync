#!/usr/bin/env bash
# Installs drivesync. Requires Google Drive for desktop, signed in.
set -e
cd "$(dirname "$0")"

# Backup folder inside the Google Drive account (each repo goes in a subfolder named after it)
SUBFOLDER="Drive partagés/Ora/Animations ORA/Développements/backups/apps-resources"

read -r -p "Google Drive account email: " EMAIL

# Find the account folder, ignoring upper/lower case in the email
EMAIL_LC="$(printf '%s' "$EMAIL" | tr '[:upper:]' '[:lower:]')"
ACCOUNT=""
for d in "$HOME"/Library/CloudStorage/GoogleDrive-*; do
  name="$(basename "$d" | tr '[:upper:]' '[:lower:]')"
  [ "$name" = "googledrive-$EMAIL_LC" ] && ACCOUNT="$d"
done
[ -n "$ACCOUNT" ] || { echo "No Google Drive folder found for $EMAIL. Is Google Drive for desktop running and signed in?"; exit 1; }

DRIVE_ROOT="$ACCOUNT/$SUBFOLDER"
[ -d "$DRIVE_ROOT" ] || { echo "Folder not found: $DRIVE_ROOT"; exit 1; }

mkdir -p "$HOME/bin" "$HOME/.githooks" "$HOME/.config/drivesync"
cat > "$HOME/.config/drivesync/config" <<EOF
# Default backup folder (a repo's @dest can point elsewhere)
DRIVE_ROOT="$DRIVE_ROOT"
# 1 = when you push, files you deleted locally are also deleted in the backup
MIRROR=1
EOF

cp drivesync "$HOME/bin/"
cp hooks/* "$HOME/.githooks/"
chmod +x "$HOME/bin/drivesync" "$HOME/.githooks/"*
git config --global core.hooksPath "$HOME/.githooks"

# So you can type "drivesync pull" in the terminal
grep -qs 'HOME/bin' "$HOME/.zprofile" || echo 'export PATH="$HOME/bin:$PATH"' >> "$HOME/.zprofile"

echo "drivesync installed. Backups go to: $DRIVE_ROOT"
