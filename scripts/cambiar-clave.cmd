@echo off
rem Cambia la contrasena de un usuario de Mi Flota.
rem La clave se escribe dos veces por teclado y nunca se muestra ni se guarda.
setlocal
title Mi Flota - cambiar contrasena
cd /d "%~dp0.."

if "%~1"=="" (
    echo.
    echo   Uso:  cambiar-clave.cmd CEDULA
    echo.
    echo   Ejemplo:  cambiar-clave.cmd 9876543210
    echo.
    echo   La cedula es el usuario con el que se entra al programa.
    echo.
    pause
    exit /b 1
)

".venv\Scripts\python.exe" manage.py changepassword %1
echo.
pause
