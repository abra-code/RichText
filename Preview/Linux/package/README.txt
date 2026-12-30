MarkdownViewer @VERSION@ for Linux (@ARCH@)

Shows Markdown files: in a window of their own, and in GNOME Files when you press Space.

Install it for yourself, without root:   ./install.sh
Take it out again:                       ./install.sh --remove

Two ways to look at a file
--------------------------
- In a window: right-click the file and use Open With MarkdownViewer. If the menu shows another program there, choose
  Open With... and then MarkdownViewer. This works in GNOME Files and in other file managers.
- As a preview: select the file and press Space. This works in GNOME Files only, the file manager of Debian, Ubuntu and
  Fedora with the GNOME desktop, and it needs Sushi. Dolphin (KDE), Thunar (Xfce), Nemo (Cinnamon) and others do not use
  Sushi: use Open With there.

Sushi
-----
Sushi is the GNOME program that shows a file when you press Space in Files. Many systems do not install it by default,
and without it Space does nothing. If it is missing, install.sh offers to install it. That changes the system, so it
asks for your password. To install it yourself:

  Debian, Ubuntu:   sudo apt-get update && sudo apt-get install gnome-sushi
  Fedora:           sudo dnf install sushi
  openSUSE:         sudo zypper install sushi
  Arch Linux:       sudo pacman -S --needed sushi webkitgtk-6.0

You can do this before or after install.sh; there is no need to run install.sh again.

If Space does not show the preview
----------------------------------
- Nothing happens: Sushi is not installed, see above. Right after you install it, the first press may do nothing. Press
  Space again.
- The text shows with its # and * signs: close the preview, wait half a minute and try again. If it stays so, WebKitGTK
  is missing, with which Sushi draws the preview. Up to Sushi 50 that is version 4.1 (gir1.2-webkit2-4.1 on Debian and
  Ubuntu, webkit2gtk4.1 on Fedora). From Sushi 51 on it is version 6.0 (webkitgtk6.0 on Fedora, webkitgtk-6.0 on Arch).

What it needs
-------------
- glibc 2.41 or later, as in Debian 13, Ubuntu 26.04 and Fedora 42 or newer.
- GTK 4 and libsoup 3 for the viewer: libgtk-4-1 and libsoup-3.0-0 on Debian and Ubuntu, gtk4 and libsoup3 on Fedora.

The viewer goes to ~/.local/bin/markdown-viewer, and the preview to ~/.local/share/sushi and
~/.local/share/markdown-preview. This folder may be deleted afterwards; keep it if you want to use --remove.

MarkdownViewer and the preview fetch nothing from the network. A picture on the web shows as a placeholder.

https://github.com/abra-code/RichText
