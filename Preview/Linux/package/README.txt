MarkdownViewer @VERSION@ for Linux (@ARCH@)

Shows Markdown files: in a window of their own, and in GNOME Files when you press Space.

Install it for yourself, without root:   ./install.sh
Take it out again:                       ./install.sh --remove

The viewer goes to ~/.local/bin/markdown-viewer, and Files offers it under Open With. The preview goes to
~/.local/share/sushi and ~/.local/share/markdown-preview. This folder may be deleted afterwards; keep it if you want to
use --remove.

It needs glibc 2.41 or later, as in Debian 13, Ubuntu 26.04 and Fedora 42 or newer, and
  for the viewer:   GTK 4 and libsoup 3 (libgtk-4-1 and libsoup-3.0-0 on Debian and Ubuntu, gtk4 and libsoup3 on Fedora)
  for the preview:  Sushi (gnome-sushi on Debian and Ubuntu, sushi on Fedora) with WebKitGTK 4.1, or 6.0 for Sushi 51 and later

Nothing is fetched from the network. A picture on the web shows as a placeholder.

https://github.com/abra-code/RichText
