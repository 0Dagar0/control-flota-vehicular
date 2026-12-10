@echo off
rem Levanta Mi Flota para probarla desde otro equipo de la misma red.
rem Escucha en 0.0.0.0:8020 (todas las tarjetas de red de este PC).
rem Cierra el servidor con Ctrl + C.
setlocal
title Mi Flota - servidor para la red local
cd /d "%~dp0.."

if not exist ".venv\Scripts\python.exe" (
    echo.
    echo   No se encontro .venv en esta carpeta.
    echo   Crea el entorno con: py -3.14 -m venv .venv
    echo   y luego instala: .venv\Scripts\python.exe -m pip install -r requirements.txt
    echo.
    pause
    exit /b 1
)

echo.
echo   ============================================================
echo    Mi Flota - servidor para la red local
echo   ============================================================
echo.
echo    En este equipo:   http://127.0.0.1:8020/
echo.
echo    Desde otro equipo de la misma red:
for /f "delims=" %%a in ('powershell -NoProfile -Command "(Get-NetIPAddress -AddressFamily IPv4 ^| Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254*' } ^| ForEach-Object { 'http://' + $_.IPAddress + ':8020/' }) -join [Environment]::NewLine"') do echo      %%a
echo.
echo    Recuerda: el otro equipo debe estar en la misma red y este
echo    equipo no puede tener el firewall cerrado al puerto 8020.
echo.
echo    Para detener el servidor: Ctrl + C
echo.

".venv\Scripts\python.exe" -m waitress --listen=0.0.0.0:8020 config.wsgi:application
pause
