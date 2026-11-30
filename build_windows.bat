@echo off
setlocal
cd /d "%~dp0"
if exist "C:\develop\flutter\bin\flutter.bat" set "PATH=C:\develop\flutter\bin;%PATH%"
where flutter >nul 2>nul
if errorlevel 1 goto :missing
call dart tool\bootstrap.dart windows
if errorlevel 1 goto :failed
call flutter pub get
if errorlevel 1 goto :failed
call flutter analyze --no-fatal-infos
if errorlevel 1 goto :failed
call flutter test
if errorlevel 1 goto :failed
call flutter build windows --release
if errorlevel 1 goto :failed
explorer "build\windows\x64\runner\Release"
echo Build complete. Keep the entire Release folder together.
pause
exit /b 0
:missing
echo Flutter was not found. Use the existing Flutter SDK in PATH.
:failed
echo Build failed. See the message above.
pause
exit /b 1
