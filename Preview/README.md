# Markdown previews

RichText in the file manager: select a Markdown file and see it rendered, as text you can select and copy. This folder uses the library and is no part of it; a program that uses RichText builds nothing from here.

| Folder | What it is |
|---|---|
| `Apple` | RichText Viewer, a macOS app that shows Markdown files, and the Quick Look extension inside it |
| `Web` | the page the Linux and Windows previews show, drawn by `web/richtext` |
| `Linux` | a viewer for Sushi, the Space bar preview of GNOME Files |

All of them:

- fetch nothing from the network. A picture on the web shows as a placeholder;
- show the first 2 MB of a larger file, and say so;
- read UTF-8, UTF-16 with a byte order mark, and Windows-1252.

## macOS

```
cd Preview/Apple
xcodegen generate   # only after a change of project.yml
xcodebuild -project RichTextViewer.xcodeproj -scheme RichTextViewer -destination 'platform=macOS' test
```

Building the app itself, in Xcode or with `xcodebuild build` or `archive`, registers it with the system, and with it the extension. macOS then uses the extension once it is on in System Settings, General, Login Items & Extensions, Quick Look. When another app also previews Markdown, turn that one off there.

Quick Look lets the extension read the previewed file only, so pictures beside the file show as placeholders. The viewer app shows them.

## Linux

`Preview/Linux/install.sh` puts the viewer into Sushi for the current user, and `install.sh --remove` takes it out. It needs Sushi with WebKitGTK 4.1.
