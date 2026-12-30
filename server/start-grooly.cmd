@echo off
rem Starts Grooly and opens it. Close this window to stop it.
cd /d "%~dp0"
start "" http://localhost:1971
bin\grooly.exe
pause
