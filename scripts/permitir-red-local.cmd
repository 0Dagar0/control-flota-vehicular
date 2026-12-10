@echo off
rem Abre el puerto 8020 de Mi Flota para otro PC de la misma red.
rem Este .cmd pide la elevacion solo (ventana de UAC) y ejecuta el .ps1.
rem   doble clic                -> abre el acceso
rem   permitir-red-local.cmd quitar -> lo deshace
setlocal
set PS1=%~dp0permitir-red-local.ps1

net session >nul 2>&1
if errorlevel 1 (
    echo.
    echo   Pidiendo permisos de administrador...
    echo.
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%*' -Verb RunAs"
    exit /b
)

if /i "%~1"=="quitar" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -Quitar
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
)

echo.
pause
