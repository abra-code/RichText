# Preview/Windows/setup/install.ps1 - puts the built Markdown preview and the viewer into Explorer for the current user.
# Usage: Install.cmd or Uninstall.cmd in the folder above, which run it under any script policy, or
#        powershell -ExecutionPolicy Bypass -File setup\install.ps1 [-Remove]
param([switch]$Remove)

$target = "$env:LOCALAPPDATA\Programs\MarkdownViewer"
$library = "$target\MarkdownPreview.dll"
# In a release package the built files lie beside the setup folder.
$folder = Split-Path $PSScriptRoot
$built = "$folder\MarkdownViewer"
if (-not (Test-Path $built)) { $built = "$folder\build\out" }
# Explorer lists the programs registered here under Open With.
$entry = "HKCU:\Software\Classes\Applications\MarkdownViewer.exe"

if (-not $Remove -and -not (Test-Path "$built\MarkdownPreview.dll")) {
    Write-Output "install: run build.ps1 first"
    exit 1
}
if (Test-Path $library) {
    $process = Start-Process regsvr32.exe -ArgumentList "/s", "/u", "`"$library`"" -Wait -PassThru
    if ($process.ExitCode -ne 0) { Write-Output "install: unregistering failed ($($process.ExitCode))"; exit 1 }
}
if (Test-Path $target) {
    Remove-Item -Recurse -Force $target -ErrorAction SilentlyContinue
    if (Test-Path $target) { Write-Output "install: $target is in use. Close the viewer and Explorer's preview pane and try again."; exit 1 }
}
if (Test-Path $entry) { Remove-Item -Recurse -Force $entry }
if ($Remove) {
    # The files WebView2 keeps for the preview (at low integrity, under LocalLow) and for the viewer.
    foreach ($data in "$(Split-Path $env:LOCALAPPDATA)\LocalLow\Abracode\MarkdownViewer", "$env:LOCALAPPDATA\Abracode\MarkdownViewer") {
        if (Test-Path $data) { Remove-Item -Recurse -Force $data -ErrorAction SilentlyContinue }
        if (Test-Path $data) { Write-Output "install: $data is in use. Close the viewer and Explorer's preview pane and try again."; exit 1 }
    }
    Write-Output "Removed."
    exit 0
}
# Programs need not be there yet.
New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
Copy-Item -Recurse $built $target
if (-not (Test-Path "$target\page\Preview\Web\preview.html")) { Write-Output "install: cannot copy $built to $target"; exit 1 }
$process = Start-Process regsvr32.exe -ArgumentList "/s", "`"$library`"" -Wait -PassThru
if ($process.ExitCode -ne 0) { Write-Output "install: registering failed ($($process.ExitCode))"; exit 1 }
New-Item -Force -Path "$entry\shell\open\command", "$entry\SupportedTypes" | Out-Null
Set-ItemProperty -Path $entry -Name "FriendlyAppName" -Value "MarkdownViewer"
Set-ItemProperty -Path "$entry\shell\open\command" -Name "(default)" -Value "`"$target\MarkdownViewer.exe`" `"%1`""
foreach ($extension in ".md", ".markdown") { Set-ItemProperty -Path "$entry\SupportedTypes" -Name $extension -Value "" }
Write-Output "Installed. In Explorer, turn on View, Show, Preview pane, and select a Markdown file. The viewer is under Open with."
