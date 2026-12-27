#!/bin/bash
#
# Puts the Markdown preview into Sushi, the Space bar preview of GNOME Files, for this user; --remove takes it out.
# Usage: Preview/Linux/install.sh [--remove]

if [ -n "${1:-}" ] && [ "$1" != "--remove" ]; then
    printf 'usage: %s [--remove]\n' "$0" >&2
    exit 64
fi

repo="$(CDPATH= cd "$(/usr/bin/dirname "$0")/../.." && pwd)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
# Sushi up to 50 loads the first, Sushi 51 and later the second. Both are installed, so an upgrade keeps the preview.
old_viewer="sushi/viewers/markdown-preview.js"
viewer="sushi/plugins-1/markdown-preview.js"
page="$data/markdown-preview"
if [ "${1:-}" != "--remove" ] && [ ! -f "$repo/Preview/Web/preview.html" ]; then
    printf 'install: cannot find %s/Preview/Web/preview.html\n' "$repo" >&2
    exit 1
fi

# A Sushi that runs has the old viewers. It ends by itself soon after its window closes, and Files starts it again.
/bin/rm -rf "$page"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'install: cannot remove %s\n' "$page" >&2
    exit 1
fi
/bin/rm -f "$data/$old_viewer" "$data/$viewer"
if [ "${1:-}" = "--remove" ]; then
    printf 'Removed. Close an open preview for it to take effect.\n'
    exit 0
fi

/bin/mkdir -p "$data/sushi/viewers" "$data/sushi/plugins-1" "$page/Preview/Web" "$page/web/richtext"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'install: cannot make the folders in %s\n' "$data" >&2
    exit 1
fi
/bin/cp "$repo"/Preview/Web/*.html "$repo"/Preview/Web/*.css "$repo"/Preview/Web/*.js "$page/Preview/Web/"
page_status=$?
/bin/cp -R "$repo/web/richtext/src" "$page/web/richtext/"
library_status=$?
/bin/cp "$repo/Preview/Linux/$old_viewer" "$data/$old_viewer"
old_viewer_status=$?
/bin/cp "$repo/Preview/Linux/$viewer" "$data/$viewer"
viewer_status=$?
if [ "$page_status" -ne 0 ] || [ "$library_status" -ne 0 ] || [ "$old_viewer_status" -ne 0 ] || [ "$viewer_status" -ne 0 ]; then
    printf 'install: a file could not be copied (page %d, RichText %d, viewers %d and %d)\n' "$page_status" "$library_status" "$old_viewer_status" "$viewer_status" >&2
    exit 1
fi
printf 'Installed. In Files, select a Markdown file and press Space. Close an open preview first.\n'
if [ ! -d /usr/share/sushi ] && [ ! -e /usr/share/dbus-1/services/org.gnome.NautilusPreviewer.service ]; then
    printf 'Sushi does not seem to be installed (the package is gnome-sushi on Debian and Ubuntu, sushi on Fedora).\n'
fi
