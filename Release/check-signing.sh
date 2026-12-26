#!/bin/bash
# Prints the Developer ID certificate that signs a notarized build. Stops if it, or the login saved for Apple's notary, is missing.
set -euo pipefail

identities=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)
[ -n "$identities" ] || { echo "No Developer ID Application certificate in the Keychain. See Release/Notarizing.md" >&2; exit 1; }
[ "$(wc -l <<< "$identities")" -eq 1 ] || { printf 'More than one Developer ID certificate:\n%s\n' "$identities" >&2; exit 1; }
xcrun notarytool history --keychain-profile PluginFinder >/dev/null ||
    { echo "Apple's notary can't be reached with the saved login \"PluginFinder\". See Release/Notarizing.md" >&2; exit 1; }
echo "$identities"
