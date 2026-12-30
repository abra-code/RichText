#!/bin/bash
#
# Builds MarkdownViewer and installs it for this user, so Files offers it under Open With for Markdown; --remove takes it out.
# In a release package the built program lies beside this script and is used as it is.
# Usage: Preview/Linux/Viewer/install.sh [--remove]

if [ -n "${1:-}" ] && [ "$1" != "--remove" ]; then
    printf 'usage: %s [--remove]\n' "$0" >&2
    exit 64
fi

package="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -z "$package" ] || [ ! -f "$package/data/com.abracode.markdown-viewer.desktop" ]; then
    printf 'install: cannot find the viewer beside %s\n' "$0" >&2
    exit 1
fi
data="${XDG_DATA_HOME:-$HOME/.local/share}"
programs="$HOME/.local/bin"
program="$programs/markdown-viewer"
entry="$data/applications/com.abracode.markdown-viewer.desktop"
icons="$data/icons/hicolor/scalable/apps"
icon="$icons/com.abracode.markdown-viewer.svg"

# Files reads the list of programs per file type from a cache; without the tool it finds the entry later by itself.
# GTK and GNOME Shell trust an icon-theme.cache in hicolor while it is newer than hicolor itself, which a new file in
# scalable/apps does not change, and they look for new icons when hicolor's time changes: hence the touch (-c: none made).
refresh() {
    if [ -x /usr/bin/update-desktop-database ]; then
        /usr/bin/update-desktop-database "$data/applications"
    fi
    /usr/bin/touch -c "$data/icons/hicolor"
}

if [ "${1:-}" = "--remove" ]; then
    /bin/rm -f "$program" "$entry" "$icon"
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'install: cannot remove %s, %s and %s\n' "$program" "$entry" "$icon" >&2
        exit 1
    fi
    refresh
    printf 'Removed MarkdownViewer.\n'
    exit 0
fi

# The desktop entry runs the program by its full path, since ~/.local/bin may not be in the desktop's PATH. GLib
# looks for that program before it expands field codes, so a path with "%" cannot work, escaped ("%%") or not.
case "$program" in
    *%*)
        printf 'install: %s has a %%, which a desktop entry cannot run\n' "$program" >&2
        exit 1
        ;;
esac
# In double quotes a desktop entry wants a backslash before \ " ` and $, then every backslash doubled once more.
quoted=""
rest="$program"
while [ -n "$rest" ]; do
    char="${rest%"${rest#?}"}"
    rest="${rest#?}"
    case "$char" in
        \\) quoted="$quoted\\\\\\\\" ;;
        \" | \` | \$) quoted="$quoted\\\\$char" ;;
        *) quoted="$quoted$char" ;;
    esac
done

built="$package/markdown-viewer"
if [ -f "$built" ]; then
    # Of a program for another kind of processor ldd says that it is none.
    libraries="$(/usr/bin/ldd "$built" 2>&1)"
    status=$?
    missing="$(printf '%s\n' "$libraries" | /usr/bin/grep 'not found')"
    if [ "$status" -ne 0 ] || [ -n "$missing" ]; then
        printf 'install: %s does not run on this system; it needs GTK 4 and libsoup 3 (see README.txt):\n%s\n' "$built" "${missing:-$libraries}" >&2
        exit 1
    fi
else
    # Swift has no one place on Linux, so it comes from PATH.
    swift="$(command -v swift)"
    if [ -z "$swift" ]; then
        printf 'install: swift is not in PATH (https://www.swift.org/install/linux/)\n' >&2
        exit 1
    fi
    # The Swift runtime goes into the program, which then needs only GTK and libsoup.
    "$swift" build --package-path "$package" -c release --static-swift-stdlib
    status=$?
    if [ "$status" -ne 0 ]; then
        printf 'install: the build failed; it needs the development packages of GTK 4 and libsoup 3 (libgtk-4-dev and libsoup-3.0-dev on Debian and Ubuntu, gtk4-devel and libsoup3-devel on Fedora)\n' >&2
        exit 1
    fi
    products="$("$swift" build --package-path "$package" -c release --static-swift-stdlib --show-bin-path)"
    built="$products/markdown-viewer"
    if [ ! -x "$built" ]; then
        printf 'install: the built program is not in %s\n' "$products" >&2
        exit 1
    fi
fi
/bin/mkdir -p "$programs" "$data/applications" "$icons"
status=$?
if [ "$status" -ne 0 ]; then
    printf 'install: cannot make %s, %s and %s\n' "$programs" "$data/applications" "$icons" >&2
    exit 1
fi
/usr/bin/install -m 755 "$built" "$program"
program_status=$?
/usr/bin/install -m 644 "$package/data/com.abracode.markdown-viewer.svg" "$icon"
icon_status=$?
# Written line by line, not with sed, whose replacement text would take "&", "|" and "\" in the path as its own.
while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
        Exec=markdown-viewer*) printf 'Exec="%s"%s\n' "$quoted" "${line#Exec=markdown-viewer}" ;;
        *) printf '%s\n' "$line" ;;
    esac
done < "$package/data/com.abracode.markdown-viewer.desktop" > "$entry"
entry_status=$?
if [ "$program_status" -ne 0 ] || [ "$icon_status" -ne 0 ] || [ "$entry_status" -ne 0 ]; then
    printf 'install: could not write %s (%d), %s (%d) or %s (%d)\n' "$program" "$program_status" "$icon" "$icon_status" "$entry" "$entry_status" >&2
    exit 1
fi
refresh
printf 'Installed MarkdownViewer. In your file manager, right-click a Markdown file and use Open With MarkdownViewer.\nIn a terminal: %s FILE.md\n\n' "$program"
