#!/bin/bash
#
# Builds MarkdownViewer for Linux and packs it with the preview for GNOME Files and an installer:
# MarkdownViewer-<version>-linux-<arch>.tar.gz. The program needs at least the C library of the system it is built on.
# Usage: Preview/Linux/package.sh [OUTPUT FOLDER]   (default: Preview/Linux/build)

fail() {
    printf 'package: %s\n' "$1" >&2
    exit 1
}

if [ $# -gt 1 ]; then
    printf 'usage: %s [OUTPUT FOLDER]\n' "$0" >&2
    exit 64
fi
repo="$(CDPATH= cd "$(/usr/bin/dirname "$0")/../.." && pwd)"
if [ -z "$repo" ] || [ ! -f "$repo/Preview/Apple/project.yml" ]; then
    fail "cannot find the repository of $0"
fi
viewer="$repo/Preview/Linux/Viewer"
output="${1:-$repo/Preview/Linux/build}"

version="$(/usr/bin/sed -n 's/^ *MARKETING_VERSION: "\([0-9][0-9.]*\)"$/\1/p' "$repo/Preview/Apple/project.yml")"
arch="$(/usr/bin/uname -m)"
if [ -z "$version" ] || [ -z "$arch" ]; then
    fail "cannot read the version ('$version') or the processor ('$arch')"
fi
name="MarkdownViewer-$version-linux-$arch"

swift="$(command -v swift)"
if [ -z "$swift" ]; then
    fail 'swift is not in PATH (https://www.swift.org/install/linux/)'
fi
# -s: without the symbols, which make up much of the program's size.
"$swift" build --package-path "$viewer" -c release --static-swift-stdlib -Xlinker -s
status=$?
if [ "$status" -ne 0 ]; then
    fail 'the build failed; it needs the development packages of GTK 4 and libsoup 3'
fi
products="$("$swift" build --package-path "$viewer" -c release --static-swift-stdlib -Xlinker -s --show-bin-path)"
if [ ! -x "$products/markdown-viewer" ]; then
    fail "the built program is not in $products"
fi
libraries="$(/usr/bin/ldd "$products/markdown-viewer")"
case "$libraries" in
    *libswift*|*libFoundation*|*libdispatch*) fail "the program needs Swift's libraries, which users do not have" ;;
esac
# One file that imports Foundation, not FoundationEssentials, brings ICU and its data back: 30 MB, and a license to add.
icu="$(/usr/bin/grep -a -c icudt "$products/markdown-viewer")"
if [ "$icu" != 0 ]; then
    fail 'the program carries ICU; a source file imports Foundation instead of FoundationEssentials'
fi

/bin/mkdir -p "$output"
work="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/markdown-viewer.XXXXXX")"
if [ -z "$work" ] || [ ! -d "$output" ]; then
    fail "cannot make $output or a temporary folder"
fi
trap '/bin/rm -rf "$work"' EXIT
stage="$work/$name"

# The repository's own layout, in which both install scripts find their files.
copy() {
    /bin/mkdir -p "$stage/$2" && /bin/cp -R "$repo/$1" "$stage/$2/"
    status=$?
    if [ "$status" -ne 0 ]; then
        fail "cannot copy $1"
    fi
}
copy Preview/Linux/package/install.sh .
copy Preview/Linux/package/LICENSE-Swift.txt .
copy LICENSE .
copy Preview/Linux/install.sh Preview/Linux
copy Preview/Linux/sushi Preview/Linux
copy Preview/Linux/Viewer/install.sh Preview/Linux/Viewer
copy Preview/Linux/Viewer/data Preview/Linux/Viewer
for file in "$repo"/Preview/Web/*.html "$repo"/Preview/Web/*.css "$repo"/Preview/Web/*.js; do
    copy "${file#"$repo/"}" Preview/Web
done
copy web/richtext/src web/richtext
/bin/cp "$viewer/.build/checkouts/AsyncImageCache/LICENSE" "$stage/LICENSE-AsyncImageCache"
license_status=$?
/usr/bin/sed -e "s/@VERSION@/$version/" -e "s/@ARCH@/$arch/" "$repo/Preview/Linux/package/README.txt" > "$stage/README.txt"
readme_status=$?
/bin/cp "$products/markdown-viewer" "$stage/Preview/Linux/Viewer/markdown-viewer"
program_status=$?
if [ "$license_status" -ne 0 ] || [ "$readme_status" -ne 0 ] || [ "$program_status" -ne 0 ]; then
    fail "cannot write the license ($license_status), the README ($readme_status) or the program ($program_status)"
fi
/bin/chmod 755 "$stage/install.sh" "$stage/Preview/Linux/Viewer/markdown-viewer"

/bin/tar -czf "$output/$name.tar.gz" --owner=0 --group=0 --numeric-owner --mode=u+rwX,go+rX,go-w -C "$work" "$name"
status=$?
if [ "$status" -ne 0 ]; then
    fail "cannot write $output/$name.tar.gz"
fi
printf 'Wrote %s\n' "$output/$name.tar.gz"
