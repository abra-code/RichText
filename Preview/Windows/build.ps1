# Preview/Windows/build.ps1 - builds the Markdown preview for Explorer and the viewer into Preview\Windows\build\out.
# Usage: powershell -ExecutionPolicy Bypass -File build.ps1 [-Architecture arm64|x64]
# Needs Visual Studio's C++ tools with a Windows SDK. Fetches Microsoft's WebView2 package once, and checks it.
param([string]$Architecture = $(if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }))

$version = "1.0.3719.77"
$sha256 = "2F6BE3A10A1A8D6D1FDE986AF4131DAB344F8181FFFE75590824E0F4B037ED73"
$source = $PSScriptRoot
$repo = (Resolve-Path "$source\..\..").Path
$work = "$source\build"
$out = "$work\out"
$package = "$work\webview2-$version"

function Stop-Build([string]$message) {
    Write-Output "build: $message"
    exit 1
}

New-Item -ItemType Directory -Force -Path $work | Out-Null
if (-not (Test-Path "$package\build\native\include\WebView2.h")) {
    $archive = "$work\webview2-$version.zip"
    if (-not (Test-Path $archive)) {
        $address = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg"
        & curl.exe --fail --silent --show-error --location --output $archive $address
        if ($LASTEXITCODE -ne 0) { Stop-Build "cannot fetch $address" }
    }
    if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne $sha256) { Stop-Build "$archive is not the expected package" }
    Expand-Archive -Force -Path $archive -DestinationPath $package
}

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) { Stop-Build "no Visual Studio (vswhere.exe is missing)" }
$studio = & $vswhere -latest -products * -property installationPath
$variables = "$studio\VC\Auxiliary\Build\vcvarsall.bat"
if (-not (Test-Path $variables)) { Stop-Build "no C++ tools ($variables is missing)" }

if (Test-Path $out) { Remove-Item -Recurse -Force $out }
if (Test-Path $out) { Stop-Build "cannot replace $out (is the preview in use?)" }
New-Item -ItemType Directory -Force -Path "$out\page\Preview\Web", "$out\page\web\richtext" | Out-Null
$common = "/nologo /std:c++17 /EHsc /W4 /WX /O2 /MT /DUNICODE /D_UNICODE /DNOMINMAX /Fo`"$work\\`""
$libraries = "ole32.lib oleaut32.lib runtimeobject.lib shell32.lib shlwapi.lib user32.lib gdi32.lib advapi32.lib crypt32.lib version.lib comdlg32.lib dwmapi.lib"
$script = "$work\compile.cmd"
@(
    "@call `"$variables`" $Architecture >nul",
    "cl $common /LD /external:W0 /external:I `"$package\build\native\include`" `"$source\PreviewHandler.cpp`" /Fe`"$out\MarkdownPreview.dll`" /link /DEF:`"$source\PreviewHandler.def`" /IMPLIB:`"$work\MarkdownPreview.lib`" $libraries `"$package\build\native\$Architecture\WebView2LoaderStatic.lib`"",
    "@if errorlevel 1 exit /b 1",
    "rc /nologo /fo `"$work\Viewer.res`" `"$source\Viewer.rc`"",
    "@if errorlevel 1 exit /b 1",
    "cl $common /external:W0 /external:I `"$package\build\native\include`" `"$source\Viewer.cpp`" `"$work\Viewer.res`" /Fe`"$out\MarkdownViewer.exe`" /link /SUBSYSTEM:WINDOWS $libraries `"$package\build\native\$Architecture\WebView2LoaderStatic.lib`"",
    "@if errorlevel 1 exit /b 1",
    "cl $common `"$source\PreviewCheck.cpp`" /Fe`"$work\PreviewCheck.exe`" /link $libraries"
) | Set-Content -Encoding ascii $script
& cmd.exe /c $script
if ($LASTEXITCODE -ne 0) { Stop-Build "the compiler failed" }

Copy-Item "$repo\Preview\Web\*.html", "$repo\Preview\Web\*.css", "$repo\Preview\Web\*.js" "$out\page\Preview\Web"
Copy-Item -Recurse "$repo\web\richtext\src" "$out\page\web\richtext"
# WebView2's loader is linked in; its license asks for the notice.
Copy-Item "$package\LICENSE.txt" "$out\WebView2-LICENSE.txt"
Copy-Item "$repo\LICENSE" "$out\LICENSE.txt"
if (-not (Test-Path "$out\page\web\richtext\src\richtext.css")) { Stop-Build "the page's files were not copied" }
Write-Output "Built $out"
