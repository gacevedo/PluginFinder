#!/bin/bash
# Makes this Mac look as if PluginFinder was never installed, to test a download as a new user would.
# Everything is moved to a dated backup, not deleted. The Claude key in the Keychain stays.
# Usage: Release/reset-install.sh [--dry-run]
set -euo pipefail

app_id=com.gabrielacevedo.pluginfinder
wrapper_id=$app_id.wrapper
# Hidden, so Spotlight doesn't offer the backed-up app.
backup="$HOME/.pluginfinder-backups/$(date +%Y-%m-%d-%H%M%S)"

dry_run=
case "${1:-}" in
    "") ;;
    --dry-run) dry_run=1 ;;
    *) echo "Usage: $0 [--dry-run]"; exit 2 ;;
esac

if [ -z "$dry_run" ] && pgrep -x PluginFinder >/dev/null; then
    echo "PluginFinder is running and would write its files again. Quit it first."
    exit 1
fi

found=

# Moves $1 to the same path inside the backup, under $2.
set_aside() {
    [ -e "$1" ] || return 0
    found=1
    echo "  $1"
    [ -z "$dry_run" ] || return 0
    mkdir -p "$(dirname "$backup/$2")"
    mv "$1" "$backup/$2"
}

# The same, only for a bundle with the identifier $3: another product could have the name.
set_aside_bundle() {
    [ -e "$1" ] || return 0
    local id
    id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null || true)
    if [ "$id" = "$3" ]; then set_aside "$1" "$2"; else echo "  Skipped $1: it isn't ours (${id:-no identifier})"; fi
}

if [ -n "$dry_run" ]; then echo "Would set aside:"; else echo "Setting aside:"; fi

set_aside_bundle /Applications/PluginFinder.app Applications/PluginFinder.app "$app_id"
for path in Audio/Plug-Ins/VST3/PluginFinder.vst3 Audio/Plug-Ins/Components/PluginFinder.component; do
    set_aside_bundle "$HOME/Library/$path" "Library/$path" "$wrapper_id"
done
for path in "Application Support/PluginFinder" "Caches/$app_id" "HTTPStorages/$app_id" "Saved Application State/$app_id.savedState"; do
    set_aside "$HOME/Library/$path" "Library/$path"
done

# Through `defaults`: macOS keeps settings in memory and would bring back a file that was only moved.
# Deleted settings can still read as an empty list, "{\n}".
settings=$(defaults read "$app_id" 2>/dev/null | tr -d '[:space:]' || true)
if [ -n "$settings" ] && [ "$settings" != "{}" ]; then
    found=1
    echo "  Settings ($app_id)"
    if [ -z "$dry_run" ]; then
        mkdir -p "$backup"
        defaults export "$app_id" "$backup/settings.plist"
        defaults delete "$app_id"
    fi
fi

if [ -z "$found" ]; then echo "  Nothing: this Mac is already clean."; exit 0; fi
[ -z "$dry_run" ] || exit 0

echo
echo "Backup: $backup"
echo "To put it back, quit PluginFinder, then run:"
[ ! -d "$backup/Applications" ] || echo "  ditto \"$backup/Applications\" /Applications"
[ ! -d "$backup/Library" ] || echo "  ditto \"$backup/Library\" \"$HOME/Library\""
[ ! -f "$backup/settings.plist" ] || echo "  defaults import $app_id \"$backup/settings.plist\""
echo
echo "Not changed: the Claude key in the Keychain, Login Items, and your DAW's plugin list (rescan there)."
