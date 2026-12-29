@echo off
rem Installs MarkdownViewer and its preview for the current user: double-click it, or run it in a terminal.
rem Windows' default script policy refuses every .ps1 file, also for an administrator. This runs setup\install.ps1
rem all the same, for this run only, and changes no setting. -Remove takes both out (Uninstall.cmd). The script is in
rem a folder of its own: with Explorer's hidden extensions, an install.ps1 beside this file would look the same.
setlocal DisableDelayedExpansion
if exist "%~dp0setup\install.ps1" goto run
rem Opened inside the zip, Explorer extracts this file alone.
echo The setup folder is not beside this file. Extract the whole zip first, then open the file in the extracted folder.
set status=1
goto done
:run
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\install.ps1" %*
set status=%errorlevel%
:done
rem Opened by a double-click (cmd /c), the window would close before the result could be read. Delayed expansion,
rem as an ampersand in the folder's name would split the line in two; only from here, as an exclamation mark in
rem the name would be lost above.
setlocal EnableDelayedExpansion
set "line=!cmdcmdline!"
if /i not "!line:/c=!"=="!line!" pause
exit /b %status%
