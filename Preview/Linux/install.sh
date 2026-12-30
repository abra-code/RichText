#!/bin/bash
#
# Puts the Markdown preview into Sushi, the Space bar preview of GNOME Files, for this user; --remove takes it out.
# Sushi is a package of the system: when it is missing, the script says so and, in a terminal, offers to install it.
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

# Files starts Sushi by this name; true when a package, or a build of one's own, has put it there.
sushi_is_installed() {
    [ -e /usr/share/dbus-1/services/org.gnome.NautilusPreviewer.service ] || [ -e /usr/local/share/dbus-1/services/org.gnome.NautilusPreviewer.service ]
}

# Sets install_command to what installs Sushi here, or to nothing on a system this script does not know, and
# refresh_command to what must run before it: apt asks for the versions in its list of packages, and with an old list
# those are gone from the server ("404 Not Found"). dnf and zypper bring their lists up to date by themselves.
# Sushi draws the preview with WebKitGTK, which its package brings along, except on Arch, where it is optional.
find_install_command() {
    install_command=()
    refresh_command=()
    if [ -e /run/ostree-booted ]; then
        return   # such as Fedora Silverblue, whose system is changed in another way
    fi
    if [ -x /usr/bin/apt-get ]; then
        refresh_command=(/usr/bin/apt-get update)
        install_command=(/usr/bin/apt-get install gnome-sushi)
    elif [ -x /usr/bin/dnf ]; then
        install_command=(/usr/bin/dnf install sushi)
    elif [ -x /usr/bin/zypper ]; then
        install_command=(/usr/bin/zypper install sushi)
    elif [ -x /usr/bin/pacman ]; then
        install_command=(/usr/bin/pacman -S --needed sushi webkitgtk-6.0)
    fi
}

# Explains what is missing, and installs it if the user says so. The package manager lists what it adds and asks again.
offer_sushi() {
    printf 'The preview for GNOME Files is in place, but it needs Sushi, which is not installed.\n'
    printf 'Sushi is the GNOME program that shows a file when you press Space in Files.\n'
    find_install_command
    if [ "${#install_command[@]}" -eq 0 ]; then
        printf 'Install it with your system'"'"'s software tool. The package is named sushi or gnome-sushi.\n'
        return
    fi
    # Shown as one would type it, without the folder of the tool.
    local sudo=""
    if [ -x /usr/bin/sudo ]; then
        sudo="sudo "
    fi
    local shown="${install_command[*]}"
    shown="$sudo${shown#/usr/bin/}"
    if [ "${#refresh_command[@]}" -gt 0 ]; then
        local refresh="${refresh_command[*]}"
        shown="$sudo${refresh#/usr/bin/} && $shown"
    fi
    if [ -z "$sudo" ]; then
        printf 'To install it, run this as root:\n    %s\n' "$shown"
        return
    fi
    if [ ! -t 0 ] || [ ! -t 1 ]; then
        printf 'To install it, run:\n    %s\n' "$shown"
        return
    fi
    local answer=""
    printf 'Install it now, with "%s"? [y/N] ' "$shown"
    read -r answer || printf '\n'   # at the end of input the cursor is still behind the question
    case "$answer" in
        [Yy]|[Yy][Ee][Ss]) ;;
        *)
            printf 'Not installed. To install it later, run:\n    %s\n' "$shown"
            return
            ;;
    esac
    if [ "${#refresh_command[@]}" -gt 0 ]; then
        # Its failure is no reason to stop: one source of packages that does not answer, perhaps not the one with Sushi,
        # makes it fail.
        /usr/bin/sudo "${refresh_command[@]}"
    fi
    /usr/bin/sudo "${install_command[@]}"
    local status=$?
    printf '\n'
    if [ "$status" -ne 0 ] || ! sushi_is_installed; then
        printf 'Sushi was not installed (status %d). To try again, run:\n    %s\n' "$status" "$shown"
    fi
}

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
    printf 'Removed the preview for Files. Close an open preview for it to take effect.\n'
    if sushi_is_installed; then
        printf 'Sushi, the program that shows previews in Files, stays installed.\n'
    fi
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

if [ ! -x /usr/bin/nautilus ]; then
    printf 'The preview on Space works in GNOME Files only, which is not installed here. In other file managers, use Open With.\n'
    exit 0
fi
if ! sushi_is_installed; then
    offer_sushi
fi
if sushi_is_installed; then
    printf 'The preview for GNOME Files is ready: select a Markdown file and press Space. Close an open preview first.\n'
    printf 'If it shows the text with its # and * signs, WebKitGTK is missing; see the README.\n'
elif [ -x "$HOME/.local/bin/markdown-viewer" ]; then
    printf 'Until then, right-click a Markdown file and use Open With MarkdownViewer.\n'
fi
