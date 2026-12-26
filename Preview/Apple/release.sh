#!/bin/bash
#
# Builds MarkdownViewer for macOS with its Quick Look extension, signs it, has Apple notarize it, and zips it.
# Usage: Preview/Apple/release.sh --identity NAME [--notary-profile PROFILE] [--archive FILE.xcarchive] [--output FOLDER]
#   --identity        a "Developer ID Application" identity in the keychain, its name or team ID; "-" signs for this Mac only
#   --notary-profile  a profile stored with `xcrun notarytool store-credentials`; without it the app is not notarized
#   --archive         an archive made before, instead of a new one (Xcode registers a new one's extension with this Mac)
#   --output          where the zip goes (default: Preview/Apple/build)

usage() {
    /usr/bin/sed -n 's/^# \{0,1\}//; 4,8p' "$0" >&2
    exit 64
}

fail() {
    printf 'release: %s\n' "$1" >&2
    exit 1
}

folder="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd)"
identity=""
profile=""
archive=""
output="$folder/build"
while [ $# -gt 0 ]; do
    # An empty value too: `--archive ""` would build a new archive.
    if [ $# -lt 2 ] || [ -z "$2" ]; then
        usage
    fi
    case "$1" in
        --identity) identity="$2" ;;
        --notary-profile) profile="$2" ;;
        --archive) archive="$2" ;;
        --output) output="$2" ;;
        *) usage ;;
    esac
    shift 2
done
if [ -z "$identity" ]; then
    usage
fi
if [ "$identity" = "-" ] && [ -n "$profile" ]; then
    fail 'Apple notarizes only what a Developer ID signed; leave --notary-profile out'
fi

/bin/mkdir -p "$output"
status=$?
if [ "$status" -ne 0 ]; then
    fail "cannot make $output"
fi
work="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/markdown-viewer.XXXXXX")"
if [ -z "$work" ]; then
    fail 'cannot make a temporary folder'
fi
trap '/bin/rm -rf "$work"' EXIT

if [ -z "$archive" ]; then
    archive="$work/viewer.xcarchive"
    /usr/bin/xcodebuild -project "$folder/MarkdownViewer.xcodeproj" -scheme MarkdownViewer -configuration Release \
        -destination 'generic/platform=macOS' -archivePath "$archive" -derivedDataPath "$work/derived" -quiet archive
    status=$?
    if [ "$status" -ne 0 ]; then
        fail 'the build failed'
    fi
fi
built="$archive/Products/Applications/MarkdownViewer.app"
if [ ! -d "$built" ]; then
    fail "no app in $archive"
fi
app="$work/MarkdownViewer.app"
/usr/bin/ditto --noqtn "$built" "$app"
status=$?
if [ "$status" -ne 0 ]; then
    fail "cannot copy $built"
fi

# The extension first: the app's signature covers it. A secure timestamp needs a real identity.
timestamp="--timestamp"
if [ "$identity" = "-" ]; then
    timestamp="--timestamp=none"
fi
/usr/bin/codesign --force --options runtime "$timestamp" --sign "$identity" \
    --entitlements "$folder/Extension/Preview.entitlements" "$app/Contents/PlugIns/MarkdownPreview.appex"
status=$?
if [ "$status" -ne 0 ]; then
    fail 'cannot sign the extension'
fi
/usr/bin/codesign --force --options runtime "$timestamp" --sign "$identity" "$app"
status=$?
if [ "$status" -ne 0 ]; then
    fail 'cannot sign the app'
fi
/usr/bin/codesign --verify --deep --strict "$app"
status=$?
if [ "$status" -ne 0 ]; then
    fail 'the signature is not valid'
fi

version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
status=$?
if [ "$status" -ne 0 ] || [ -z "$version" ]; then
    fail 'the app has no version'
fi
zip="$output/MarkdownViewer-$version-macos.zip"

make_zip() {
    /bin/rm -f "$1"
    /usr/bin/ditto -c -k --keepParent "$app" "$1"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail "cannot write $1"
    fi
}

if [ -n "$profile" ]; then
    # The zip sent to Apple stays in the temporary folder: a refused app must not lie at the release path.
    submitted="$work/notarize.zip"
    make_zip "$submitted"
    result="$(/usr/bin/xcrun notarytool submit "$submitted" --keychain-profile "$profile" --wait 2>&1)"
    status=$?
    printf '%s\n' "$result"
    # notarytool also ends with 0 when Apple refuses the app.
    case "$result" in
        *"status: Accepted"*) ;;
        *) status=1 ;;
    esac
    if [ "$status" -ne 0 ]; then
        fail "Apple did not accept the app; see \`xcrun notarytool log ID --keychain-profile $profile\`"
    fi
    /usr/bin/xcrun stapler staple "$app"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail 'cannot attach the notarization to the app'
    fi
    /usr/sbin/spctl --assess --type execute "$app"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail 'macOS would refuse to open the app'
    fi
else
    printf 'Not notarized: macOS warns about this app on other Macs.\n'
fi
make_zip "$zip"
printf 'Wrote %s\n' "$zip"
