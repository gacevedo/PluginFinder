#!/bin/bash
# Packages the Release app as build/PluginFinder-<version>.dmg. Run it with `make dmg` or `make release`, which build first.
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/Build/Products/Release/PluginFinder.app
juce=build/wrapper/_deps/juce-src
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
commit=$(git -C "$juce" rev-parse HEAD)
dmg="build/PluginFinder-$version.dmg"

grep -q "$commit" Wrapper/CMakeLists.txt || { echo "JUCE isn't at the commit pinned in Wrapper/CMakeLists.txt"; exit 1; }

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/PluginFinder.app"
ln -s /Applications "$stage/Applications"
sed -e "s/@VERSION@/$version/g" -e "s/@JUCE_COMMIT@/$commit/g" "Release/Read me first.txt" > "$stage/Read me first.txt"

licenses="$stage/Licenses"
mkdir "$licenses"
cp LICENSE "$licenses/PluginFinder app (Apache 2.0).txt"
cp Wrapper/LICENSE-AGPL-3.0.txt "$licenses/DAW plugin (AGPLv3).txt"
# The libraries inside JUCE ask for their notices to go with the built plugin. The left-out ones aren't in a macOS AU or VST3.
(cd "$juce/modules" && find . -type f \( -iname '*licen[cs]e*' -o -iname 'COPYING*' -o -path '*/jpglib/README' \) \
    -not -path '*/AAX/*' -not -path '*/asio/*' -not -path '*/oboe/*' -not -path './juce_javascript/*' | sort |
while IFS= read -r file; do
    printf '\n======== %s ========\n\n' "${file#./}"
    cat "$file"
done) > "$licenses/Libraries in the DAW plugin.txt"

rm -f "$dmg"
hdiutil create -quiet -volname "PluginFinder $version" -srcfolder "$stage" -fs HFS+ -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
echo "Packaged $dmg"
shasum -a 256 "$dmg"
