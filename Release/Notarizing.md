# Notarizing releases

Off until there is an Apple Developer membership: builds are signed ad hoc and users need "Open Anyway".

## Set up, once
1. Join the Apple Developer Program. A free account can't notarize.
2. Create a "Developer ID Application" certificate: Xcode › Settings › Accounts › Manage Certificates › +. Back up its private key.
3. Create an app-specific password at https://account.apple.com and save it in the Keychain (the command asks for it):
   `xcrun notarytool store-credentials PluginFinder --apple-id <Apple ID> --team-id <team ID>`
4. Run `Release/check-signing.sh`. It prints the certificate when everything is ready.
5. Try it with `make dmg NOTARIZE=yes`. This uploads the DMG to Apple, but publishes nothing.

## Turn it on
1. In the `Makefile`, change `release: NOTARIZE := no` to `yes`. `make release` then stops rather than make a DMG that isn't notarized.
2. In the README, remove the "Open Anyway" and `xattr` steps and the note about the Claude key. Do this when the first notarized version
   is out. The DMG's own instructions change by themselves.
3. Update what `CLAUDE.md` and `PLAN.md` say about ad hoc signing.
4. Raise the version in `project.yml` and release as usual. Don't replace a DMG that is already out.
5. Test the download as a new user, after `make reset-install`. `spctl -a -vv /Applications/PluginFinder.app` should say
   `source=Notarized Developer ID`.

macOS may ask once more about the saved Claude key when updating from an ad hoc version.
