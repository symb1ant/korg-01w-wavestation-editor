#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds a Release "01W FD and Wavestation SR Editor.app" that runs without Xcode.
#
#   Tools/build-release.sh                 ad-hoc signed: runs on this Mac only
#   Tools/build-release.sh --sign          signed with your Developer ID certificate
#   Tools/build-release.sh --notarise      signed, notarised by Apple and stapled: runs on any Mac
#   Add --zip to any of them to also make build/dist/01W FD and Wavestation SR Editor <version>.zip, with a short
#   "how to open it" note, ready to copy to another Mac. (--notarise always makes the zip.)
#   Add --install to any of them to copy the app to ~/Applications afterwards.
#
# Signing finds the first "Developer ID Application" certificate in your keychain; set
# SIGN_IDENTITY to pick another. Notarising uses a keychain profile created once with
#
#   xcrun notarytool store-credentials korg01w --apple-id <your Apple ID> --team-id <your team ID>
#
# (it asks for an app-specific password from appleid.apple.com). Set NOTARY_PROFILE to use another
# profile name. No account details or passwords are kept in this repository.
set -euo pipefail
cd "${0:A:h}/.."

install=false sign=false notarise=false zip=false
for arg in "$@"; do
    case "$arg" in
        --install) install=true ;;
        --zip) zip=true ;;
        --sign) sign=true ;;
        --notarise) sign=true; notarise=true; zip=true ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

name="01W FD and Wavestation SR Editor"      # the file name (no slash or ampersand)
shown="01/W FD & Wavestation SR Editor"      # the name as people read it
profile="${NOTARY_PROFILE:-korg01w}"
derived="build/release"
build_args=()

if $sign; then
    identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)}"
    if [[ -z "$identity" ]]; then
        echo "No \"Developer ID Application\" certificate found in your keychain." >&2
        echo "Create one in Xcode (Settings > Accounts > Manage Certificates), or set SIGN_IDENTITY." >&2
        exit 1
    fi
    team="${identity##*\(}"; team="${team%\)}"
    derived="build/signed"
    # Manual signing with the hardened runtime and a secure timestamp, which notarisation requires.
    build_args=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$identity" "DEVELOPMENT_TEAM=$team"
                ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp
                # A plain build adds the debugging entitlement get-task-allow, which Apple's notary
                # service rejects. A release build must not carry it.
                CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
    echo "Signing as: $identity"
fi

built="$derived/Build/Products/Release/$name.app"

xcodegen generate >/dev/null
echo "Building Release…"
xcodebuild -scheme Korg01WEditor -configuration Release -destination 'platform=macOS' \
    -derivedDataPath "$derived" "${build_args[@]}" build 2>&1 | grep -E "error:|warning: .*\.swift|BUILD (SUCCEEDED|FAILED)" || true

if [[ ! -d "$built" ]]; then
    echo "The build failed: $built was not produced." >&2
    exit 1
fi
codesign --verify --deep --strict "$built"
echo "Built: $PWD/$built"
echo "Version: $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$built/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$built/Contents/Info.plist"))"

if $sign; then
    echo "Signature:"
    codesign -dvv "$built" 2>&1 | grep -E "^(Authority|TeamIdentifier|Timestamp|Runtime Version|flags=|CodeDirectory)" | sed 's/^/  /'
fi

if $notarise; then
    submission="build/notarise/$name.zip"
    mkdir -p build/notarise
    rm -f "$submission"
    ditto -c -k --keepParent "$built" "$submission"
    echo "Submitting to Apple for notarisation (this usually takes a few minutes)…"
    result="$(xcrun notarytool submit "$submission" --keychain-profile "$profile" --wait 2>&1)" || true
    echo "$result" | sed 's/^/  /'
    if ! echo "$result" | grep -q "status: Accepted"; then
        id="$(echo "$result" | sed -n 's/^ *id: //p' | head -1)"
        echo "Notarisation did not succeed." >&2
        [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$profile" >&2 || true
        exit 1
    fi
    xcrun stapler staple "$built"
    xcrun stapler validate "$built"
    echo "Gatekeeper check:"
    spctl -a -vv -t exec "$built" 2>&1 | sed 's/^/  /'
fi

if $zip; then
    version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$built/Contents/Info.plist")"
    stem="$name $version"
    rm -rf build/dist
    mkdir -p "build/dist/stage/$stem"
    ditto "$built" "build/dist/stage/$stem/$name.app"
    if $notarise; then
        opening="Open it by double-clicking. It is signed and notarised by Apple, so macOS needs no workaround.
   The first time, macOS may ask \"are you sure you want to open it?\" because it came from another
   place; click Open."
    else
        opening="macOS may say it cannot be opened, because the app is not notarised by Apple. If so:
   - Open System Settings > Privacy & Security, scroll down, and click \"Open Anyway\" next to the
     message about $name, then open it again; or
   - In Terminal, run:  xattr -dr com.apple.quarantine \"/Applications/$name.app\"
   (Copying the app from a USB drive or a shared folder usually avoids the warning.)"
    fi
    cat > "build/dist/stage/$stem/How to open.txt" <<NOTE
$shown $version

1. Drag "$name.app" into your Applications folder.
2. $opening
3. In the app, open MIDI Setup (the top-left module) to choose each synth's MIDI interface.

Needs macOS 14 or newer. Only connect one Mac to the synth at a time.

Your saved setups live in ~/Library/Application Support/Korg01WEditor/. To bring them to this
Mac, copy that folder from the old Mac into the same place here.

Back up your synths' memory before first use (a SysEx dump from your DAW or the synth). The app
writes to the 01/W's songs and the Wavestation SR's Multisets; it saves a copy of what it replaced
in the Backups folder, but keep a dump of your own too.

This app is free software (GNU GPL v3 or later), provided as is, with no warranty and no technical support. See LICENSE.txt.
Source code: https://github.com/symb1ant/korg-01w-wavestation-editor
Korg, 01/W and Wavestation are trademarks of Korg Inc. This app is not affiliated with or supported by Korg.
NOTE
    cp Tools/release/LICENSE.txt "build/dist/stage/$stem/"
    cp LICENSE "build/dist/stage/$stem/LICENSE"
    cp "Tools/release/Third-party notices.txt" "build/dist/stage/$stem/"
    mkdir -p "build/dist/stage/$stem/Font licences"
    cp App/Fonts/OFL-*.txt "build/dist/stage/$stem/Font licences/"
    zipfile="build/dist/$stem.zip"
    ditto -c -k --keepParent "build/dist/stage/$stem" "$zipfile"
    rm -rf build/dist/stage
    echo "Zip: $PWD/$zipfile ($(du -h "$zipfile" | cut -f1))"
fi

if $install; then
    if pgrep -x "$name" >/dev/null; then
        echo "\"$name\" is running. Quit it, then run this again." >&2
        exit 1
    fi
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/$name.app"
    cp -R "$built" "$HOME/Applications/"
    echo "Installed: $HOME/Applications/$name.app"
    echo "Open it with:  open \"$HOME/Applications/$name.app\""
else
    echo "Open it with:  open \"$built\""
fi
