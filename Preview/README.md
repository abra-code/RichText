# Markdown previews

RichText in the file manager: select a Markdown file and see it rendered, as text you can select and copy. This folder uses the library and is no part of it; a program that uses RichText builds nothing from here.

| Folder | What it is |
|---|---|
| `Apple` | MarkdownViewer, a macOS app that shows Markdown files, and the Quick Look extension inside it |
| `Web` | the page the Linux and Windows previews show, drawn by `web/richtext` |
| `Linux` | a viewer for Sushi, the Space bar preview of GNOME Files, and `Linux/Viewer`, MarkdownViewer as a GTK 4 app |
| `Windows` | a preview handler for Explorer's preview pane, and MarkdownViewer for Windows |
| `Icon` | MarkdownViewer's icon, made with Icon Composer, and `make_icons.py`, which makes the Linux and the Windows icon from it after a change |

All of them:

- fetch nothing from the network. A picture on the web shows as a placeholder;
- show the first 2 MB of a larger file, and say so;
- read UTF-8, UTF-16 with a byte order mark, and Windows-1252.

## macOS

```
cd Preview/Apple
xcodegen generate   # only after a change of project.yml
xcodebuild -project MarkdownViewer.xcodeproj -scheme MarkdownViewer -destination 'platform=macOS' test
```

Building the app itself, in Xcode or with `xcodebuild build` or `archive`, registers it with the system, and with it the extension. macOS then uses the extension once it is on in System Settings, General, Login Items & Extensions, Quick Look. When another app also previews Markdown, turn that one off there.

`release.sh --identity NAME --notary-profile PROFILE` builds, signs, notarizes and zips the app.

Quick Look lets the extension read the previewed file only, so pictures beside the file show as placeholders. The viewer app shows them.

## Linux

The preview on Space works in GNOME Files only, and it needs [Sushi](https://gitlab.gnome.org/GNOME/sushi), the GNOME program that shows a file when you press Space there. Many systems do not install Sushi by default, and without it Space does nothing. In other file managers, such as Dolphin, Thunar and Nemo, right-click the file and use Open With MarkdownViewer.

`Preview/Linux/install.sh` puts the viewer into Sushi for the current user, and `install.sh --remove` takes it out. When Sushi is missing, the script offers to install it. By hand:

| System | Command |
|---|---|
| Debian, Ubuntu | `sudo apt-get update && sudo apt-get install gnome-sushi` |
| Fedora | `sudo dnf install sushi` |
| openSUSE | `sudo zypper install sushi` |
| Arch Linux | `sudo pacman -S --needed sushi webkitgtk-6.0` |

Sushi up to 50 needs WebKitGTK 4.1 for the preview, and Sushi 51 or later WebKitGTK 6.0; without it the file shows as plain text. `Preview/Linux/sushi` has a viewer for each.

`Preview/Linux/Viewer/install.sh` builds MarkdownViewer and adds it to Open With in Files, also for the current user; `--remove` takes it out. It needs Swift and the development packages of GTK 4 and libsoup 3, and draws with RichText's own GTK view. The viewer shows pictures beside the file; the preview does not.

## Windows

```
powershell -ExecutionPolicy Bypass -File Preview\Windows\build.ps1
Preview\Windows\Install.cmd
```

The first builds with Visual Studio's C++ tools and fetches Microsoft's WebView2 package from nuget.org once. The second installs for the current user, without an administrator, and `Uninstall.cmd` takes everything out. Both run `setup\install.ps1`, which Windows' default script policy refuses to start by itself. The release zip has them for a double-click. In Explorer, turn on View, Show, Preview pane. MarkdownViewer is under Open with.

- The WebView2 Runtime must be there, as it is on Windows 11.
- Since the updates of October 2025, Explorer previews no file that carries the mark of the web, whatever the handler. For a downloaded file, choose Unblock in its Properties.
- One handler previews a kind of file. If PowerToys previews Markdown, turn that off in its settings, under File Explorer add-ons.
- Explorer hands over the file's contents without its place, so pictures beside the file show as placeholders. In this version the viewer shows placeholders too.
- In the preview pane, the find field takes no text from an input method, such as those for Chinese and Japanese. The viewer's does.

## Releases

MarkdownViewer has the version of the RichText library, whose release tags are the plain version, such as `0.7.5`. It is `MARKETING_VERSION` in `Apple/project.yml`, for all three systems.

1. Set `MARKETING_VERSION` to the version of the coming tag, run `xcodegen generate` in `Apple`, and commit. Then tag that commit, and make a GitHub release of the tag, a draft if it is not to be seen yet.
2. In Actions, run MarkdownViewer Release with the tag and "attach". It makes the Linux and Windows packages, for Intel and Arm, and adds them to the release. Run it with a branch and without "attach" for a trial.
3. On a Mac, run `Apple/release.sh` as above, and add its zip to the release by hand. `SHA256SUMS` lists the Linux and Windows packages only.

`Linux/package.sh` and `Windows/package.ps1` make the packages. They run by hand too.
