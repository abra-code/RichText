MarkdownViewer @VERSION@ for Windows (@ARCH@)

Shows Markdown files: in a window of their own, and in the preview pane of Explorer.

1. Before you extract the zip, open its Properties and choose Unblock if it is there.
2. Extract the whole zip.
3. In the extracted folder, double-click Install.cmd. It installs for you only, without an administrator.

In Explorer, turn on View, Show, Preview pane, and select a Markdown file. The viewer is under Open with.
To take both out again, double-click Uninstall.cmd in this folder.

They go to AppData\Local\Programs\MarkdownViewer in your user folder. The extracted folder may be deleted afterwards;
keep it if you want to use Uninstall.cmd.

- The WebView2 Runtime must be there, as it is on Windows 11.
- The programs are not signed, so Windows may warn about them: choose More info, then Run anyway.
- "Running scripts is disabled on this system" means that install.ps1 was started by itself. Use Install.cmd: Windows
  refuses .ps1 files unless its settings are changed.
- Explorer previews no file that carries the mark of the web. For a downloaded file, choose Unblock in its Properties.
- If PowerToys previews Markdown, turn that off in its settings, under File Explorer add-ons.

Nothing is fetched from the network. A picture shows as a placeholder.

https://github.com/abra-code/RichText
