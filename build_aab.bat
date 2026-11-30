@echo off
call "%~dp0build_android.bat" aab
exit /b %errorlevel%
