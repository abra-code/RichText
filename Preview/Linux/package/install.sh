#!/bin/bash
#
# Installs MarkdownViewer and its preview for GNOME Files, for this user; --remove takes both out.
# Usage: ./install.sh [--remove]

if [ $# -gt 1 ] || { [ $# -eq 1 ] && [ "$1" != "--remove" ]; }; then
    printf 'usage: %s [--remove]\n' "$0" >&2
    exit 64
fi

folder="$(CDPATH= cd "$(/usr/bin/dirname "$0")" && pwd)"
if [ -z "$folder" ]; then
    printf 'install: cannot find the folder of %s\n' "$0" >&2
    exit 1
fi
/bin/bash "$folder/Preview/Linux/Viewer/install.sh" "$@"
viewer_status=$?
/bin/bash "$folder/Preview/Linux/install.sh" "$@"
preview_status=$?
if [ "$viewer_status" -ne 0 ] || [ "$preview_status" -ne 0 ]; then
    exit 1
fi
