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
- Explorer previews no file that carries the mark of the web. For a downloaded file, choose Unblock in its Properties.
- If PowerToys previews Markdown, turn that off in its settings, under File Explorer add-ons.

If Windows warns about the programs or stops them
-------------------------------------------------
They are not code-signed, so Windows cannot tell who made them. What to do depends on what it shows:

- "Windows protected your PC": click More info, then Run anyway.
- "The publisher could not be verified": click Run.
- To avoid both, unblock the zip before you extract it: right-click it, Properties, check Unblock, OK. If it is
  already extracted, delete the extracted folder, unblock the zip and extract it again.
- Smart App Control blocked it: Windows has no exception for a single program. The programs run only with Smart App
  Control off, for the whole PC (Windows Security, App & browser control). That lowers the PC's protection, so decide
  whether it is worth it for you.
- On a PC managed by a company or school, unsigned programs may be blocked. Ask its administrator.
- "Running scripts is disabled on this system": a .ps1 file was started by itself. Double-click Install.cmd instead.

Nothing is fetched from the network. A picture shows as a placeholder.

https://github.com/abra-code/RichText
