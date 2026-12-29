# Preview/Windows/package.ps1 - builds the viewer and the preview with build.ps1 and packs them with their installer:
# MarkdownViewer-<version>-windows-<arch>.zip.
# Usage: powershell -ExecutionPolicy Bypass -File package.ps1 [-Architecture arm64|x64] [-Output FOLDER]
param(
    [ValidateSet("arm64", "x64")][string]$Architecture = $(if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }),
    [string]$Output = "$PSScriptRoot\build"
)

function Stop-Package([string]$message) {
    Write-Output "package: $message"
    exit 1
}

$repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$found = Select-String -Path "$repo\Preview\Apple\project.yml" -Pattern '^ *MARKETING_VERSION: "([0-9][0-9.]*)"$'
if (@($found).Count -ne 1) { Stop-Package "cannot read the version from Preview\Apple\project.yml" }
$version = $found.Matches[0].Groups[1].Value
$name = "MarkdownViewer-$version-windows-$Architecture"

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\build.ps1" -Architecture $Architecture
if ($LASTEXITCODE -ne 0) { Stop-Package "the build failed" }

$stage = "$PSScriptRoot\build\$name"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
if (Test-Path $stage) { Stop-Package "cannot replace $stage" }
New-Item -ItemType Directory -Force -Path $stage, "$stage\setup", $Output | Out-Null
Copy-Item -Recurse "$PSScriptRoot\build\out" "$stage\MarkdownViewer"
Copy-Item "$PSScriptRoot\Install.cmd", "$PSScriptRoot\Uninstall.cmd" $stage
Copy-Item "$PSScriptRoot\setup\install.ps1" "$stage\setup"
(Get-Content "$PSScriptRoot\README.txt") -replace "@VERSION@", $version -replace "@ARCH@", $Architecture | Set-Content -Encoding ascii "$stage\README.txt"
foreach ($file in "setup\install.ps1", "Install.cmd", "Uninstall.cmd", "README.txt", "MarkdownViewer\MarkdownViewer.exe", "MarkdownViewer\MarkdownPreview.dll", "MarkdownViewer\page\web\richtext\src\richtext.css") {
    if (-not (Test-Path "$stage\$file")) { Stop-Package "$file was not copied" }
}
$zip = "$Output\$name.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path $stage -DestinationPath $zip
if (-not (Test-Path $zip)) { Stop-Package "cannot write $zip" }
Write-Output "Wrote $zip"
