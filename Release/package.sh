#!/bin/bash
# Packages the Release app as build/PluginFinder-<version>.dmg. Run it with `make dmg` or `make release`, which build first.
# With NOTARIZE=yes, the DMG is also signed, notarized by Apple and stapled, so macOS opens the app without Open Anyway.
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/Build/Products/Release/PluginFinder.app
juce=build/wrapper/_deps/juce-src
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
commit=$(git -C "$juce" rev-parse HEAD)
dmg="build/PluginFinder-$version.dmg"

grep -q "$commit" Wrapper/CMakeLists.txt || { echo "JUCE isn't at the commit pinned in Wrapper/CMakeLists.txt"; exit 1; }

notarize=${NOTARIZE:-no}
if [ "$notarize" = yes ]; then
    identity=$(Release/check-signing.sh)
    # Apple would turn these down too, but only after the upload.
    for bundle in "$app" "$app"/Contents/PlugIns/*; do
        signature=$(codesign -dvv "$bundle" 2>&1)
        for part in "Authority=$identity" "Timestamp=" "runtime"; do
            grep -qF "$part" <<< "$signature" || { echo "$bundle can't be notarized: its signature has no $part"; exit 1; }
        done
    done
    left_out=ADHOC
else
    left_out=NOTARIZED
fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/PluginFinder.app"
ln -s /Applications "$stage/Applications"
sed -E -e "/^@BEGIN $left_out@/,/^@END $left_out@/d" -e "/^@(BEGIN|END) /d" \
    -e "s/@VERSION@/$version/g" -e "s/@JUCE_COMMIT@/$commit/g" "Release/Read me first.txt" > "$stage/Read me first.txt"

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
if [ "$notarize" = yes ]; then
    codesign --sign "$identity" --timestamp "$dmg"
    echo "Waiting for Apple to notarize it"
    result=$(xcrun notarytool submit "$dmg" --keychain-profile PluginFinder --wait --output-format json)
    # Checked here, since notarytool may not count a rejected DMG as an error.
    if [ "$(plutil -extract status raw - <<< "$result")" != Accepted ]; then
        echo "Apple didn't notarize it, so don't share $dmg: $result"
        xcrun notarytool log "$(plutil -extract id raw - <<< "$result")" --keychain-profile PluginFinder
        exit 1
    fi
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi
hdiutil verify -quiet "$dmg"
echo "Packaged $dmg"
shasum -a 256 "$dmg"
