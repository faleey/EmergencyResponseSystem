@echo off
rem Starts Einsatzlage on this computer, for the command post's own network, and opens
rem it in the browser. Phones and tablets in the same network reach it as well.
rem Stop it by closing this window.
rem
rem The data is kept outside this folder, so a new version can simply replace it.
rem Settings: remove "rem" in front of the lines further down and change them.

cd /d "%~dp0"

if not defined EINSATZLAGE_DATA set "EINSATZLAGE_DATA=%USERPROFILE%\Einsatzlage"
if not exist "%EINSATZLAGE_DATA%" mkdir "%EINSATZLAGE_DATA%"

if not defined DATABASE_PATH set "DATABASE_PATH=%EINSATZLAGE_DATA%\einsatzlage.db"
if not defined PORT set PORT=4000
set PUBLIC_PORT=%PORT%
set PUBLIC_SCHEME=http
set PHX_HOST=localhost
set PHX_SERVER=true
set RELEASE_DISTRIBUTION=none

rem Shared PIN every device must enter once:
rem set ACCESS_PIN=4711
rem Backups on a USB stick, an existing folder (default: backups next to the data):
rem set BACKUP_DIR=E:\einsatzlage

echo Einsatzlage: http://localhost:%PORT%
echo Data: %DATABASE_PATH%
echo Stop by closing this window.

if not defined EINSATZLAGE_NO_BROWSER (
  start "" /min powershell -NoProfile -WindowStyle Hidden -Command "for ($i = 0; $i -lt 60; $i++) { try { (New-Object Net.Sockets.TcpClient).Connect('127.0.0.1', %PORT%); Start-Process 'http://localhost:%PORT%'; break } catch { Start-Sleep 1 } }"
)

call bin\emergency_response.bat start
