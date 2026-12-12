@echo off
rem Lanzador Windows para kali wsl rootfs (delega en el .ps1 de esta carpeta)
setlocal
powershell -ExecutionPolicy Bypass -File "%~dp0kali-wsl-rootfs.ps1" %*
exit /b %ERRORLEVEL%
