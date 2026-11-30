@echo off
setlocal
cd /d "%~dp0"
if exist "C:\develop\flutter\bin\flutter.bat" set "PATH=C:\develop\flutter\bin;%PATH%"
powershell -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File tool\build_android.ps1 %*
if errorlevel 1 goto :failed
pause
exit /b 0
:failed
echo Build failed. See the message above.
pause
exit /b 1
