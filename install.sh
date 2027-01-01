#!/bin/sh
# Installs or updates the journal on Linux, from the latest build on GitHub:
#
#     curl -fsSL https://raw.githubusercontent.com/andrewblodgett/minimalist_journal/main/install.sh | sh
#
# The app goes in ~/.local/share/minimalist-journal/app, beside (never over) your
# journal in ~/.local/share/minimalist-journal/vault. A launcher entry and an icon
# put it among your applications. Nothing needs root.
set -eu

repo=andrewblodgett/minimalist_journal
id=dev.minimalistjournal.journal
data=${XDG_DATA_HOME:-$HOME/.local/share}
app=$data/minimalist-journal/app

temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT

echo "Downloading the journal..."
curl -fsSL "https://github.com/$repo/releases/download/latest/journal-linux-x64.tar.gz" \
  -o "$temp/journal.tar.gz"
tar -xzf "$temp/journal.tar.gz" -C "$temp"

# Copy the new app beside the old one, then swap them, so that neither a failed
# download nor a full disk leaves half of one.
mkdir -p "$(dirname "$app")"
rm -rf "$app.old" "$app.new"
mv "$temp/journal" "$app.new"
if [ -d "$app" ]; then mv "$app" "$app.old"; fi
mv "$app.new" "$app"
rm -rf "$app.old"

# The launcher entry's name is also how the desktop's location service knows
# the app, so it must be the app's id.
mkdir -p "$data/icons/hicolor/512x512/apps" "$data/applications"
cp "$app/journal.png" "$data/icons/hicolor/512x512/apps/$id.png"
cat > "$data/applications/$id.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Journal
Comment=A private, encrypted journal
Exec="$app/journal"
Icon=$id
Terminal=false
Categories=Office;
StartupWMClass=$id
DESKTOP
update-desktop-database "$data/applications" 2>/dev/null || true

echo "Installed. Open Journal from your applications."
