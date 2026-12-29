@echo off
setlocal DisableDelayedExpansion
rem Takes MarkdownViewer and its preview out again, for the current user.
if exist "%~dp0Install.cmd" goto run
echo Install.cmd is not beside this file. Extract the whole zip first, then open the file in the extracted folder.
pause
exit /b 1
:run
rem Without call, which would read a percent sign in the folder's name again. It does not return here.
"%~dp0Install.cmd" -Remove
