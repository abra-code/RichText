MarkdownViewer @VERSION@ for Windows (@ARCH@)

Shows Markdown files: in a window of their own, and in the preview pane of Explorer.

Before you extract the zip, open its Properties and choose Unblock if it is there. Then, in the extracted folder,
install it for yourself, without an administrator:

    powershell -ExecutionPolicy Bypass -File install.ps1

In Explorer, turn on View, Show, Preview pane, and select a Markdown file. The viewer is under Open with.
Take both out again:

    powershell -ExecutionPolicy Bypass -File install.ps1 -Remove

They go to AppData\Local\Programs\MarkdownViewer in your user folder. This folder may be deleted afterwards; keep it if
you want to use -Remove.

- The WebView2 Runtime must be there, as it is on Windows 11.
- The programs are not signed, so Windows may warn about them.
- Explorer previews no file that carries the mark of the web. For a downloaded file, choose Unblock in its Properties.
- If PowerToys previews Markdown, turn that off in its settings, under File Explorer add-ons.

Nothing is fetched from the network. A picture shows as a placeholder.

https://github.com/abra-code/RichText
