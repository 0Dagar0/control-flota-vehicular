# Registra en el Programador de tareas de Windows los tres trabajos de la v1.0.
# Se ejecuta una sola vez por equipo. No guarda contraseñas: usa la sesión del usuario actual.
#
# Uso (desde cualquier carpeta):
#   powershell -ExecutionPolicy Bypass -File "P:\...\App\scripts\registrar_tareas_notificaciones.ps1"
#
# Las tareas se llaman MiFlota-* y se pueden revisar con:
#   Get-ScheduledTask -TaskName 'MiFlota-*' | Select TaskName,State,@{n='Hidden';e={$_.Settings.Hidden}}
# Van ocultas (-Hidden) y se lanzan con wscript.exe + ejecutar_tarea_sin_ventana.vbs:
# Hidden=true no basta en Windows 11 y pythonw.exe rompe Django (no tiene stdout).

$ErrorActionPreference = "Stop"

$app = Split-Path -Parent $PSScriptRoot
$python = Join-Path $app ".venv\Scripts\python.exe"
$manage = Join-Path $app "manage.py"
$wscript = "wscript.exe"
$lanzador = Join-Path $PSScriptRoot "ejecutar_tarea_sin_ventana.vbs"

if (-not (Test-Path -LiteralPath $python)) {
    throw "No se encontró el Python del entorno virtual: $python"
}
if (-not (Test-Path -LiteralPath $manage)) {
    throw "No se encontró manage.py en: $app"
}
if (-not (Test-Path -LiteralPath $lanzador)) {
    throw "No se encontró el lanzador sin ventana: $lanzador"
}

$usuario = "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $usuario -LogonType Interactive -RunLevel Limited
$ajustes = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -Hidden -ExecutionTimeLimit (New-TimeSpan -Minutes 10)

function Register-MiFlotaTarea {
    param(
        [string]$Nombre,
        [string]$Parametros,
        [object]$Disparador,
        [string]$Descripcion
    )
    # El lanzador VBS oculta la consola pero conserva stdout/stderr para Django.
    $argumentos = "`"$lanzador`" $Parametros"
    $accion = New-ScheduledTaskAction -Execute $wscript -Argument $argumentos -WorkingDirectory $app
    Register-ScheduledTask `
        -TaskName $Nombre `
        -Action $accion `
        -Trigger $Disparador `
        -Principal $principal `
        -Settings $ajustes `
        -Description $Descripcion `
        -Force | Out-Null
    Write-Host "Registrada: $Nombre"
}

# 1) Cola de envíos: reintenta, escala críticos y envía lo pendiente cada minuto.
$cadaminuto = New-ScheduledTaskTrigger `
    -Once -At (Get-Date).Date `
    -RepetitionInterval (New-TimeSpan -Minutes 1) `
    -RepetitionDuration (New-TimeSpan -Days 3650)
Register-MiFlotaTarea -Nombre "MiFlota-Cola-Notificaciones" `
    -Parametros "enviar_notificaciones" `
    -Disparador $cadaminuto `
    -Descripcion "Procesa la cola de notificaciones cada minuto (v1.0)."

# 2) Resumen diario de las 07:00.
$las7 = New-ScheduledTaskTrigger -Daily -At "07:00"
Register-MiFlotaTarea -Nombre "MiFlota-Resumen-Diario" `
    -Parametros "enviar_notificaciones --resumen" `
    -Disparador $las7 `
    -Descripcion "Genera y envía el resumen diario de documentos y mantenimientos."

# 3) Inspecciones pendientes al mediodía.
$mediodia = New-ScheduledTaskTrigger -Daily -At "12:00"
Register-MiFlotaTarea -Nombre "MiFlota-Inspecciones-Mediodia" `
    -Parametros "enviar_notificaciones --mediodia" `
    -Disparador $mediodia `
    -Descripcion "Avisa de las inspecciones que siguen en progreso al mediodía."

Write-Host ""
Get-ScheduledTask -TaskName "MiFlota-*" | Select-Object TaskName,State | Format-Table -AutoSize
Write-Host "Las tareas se ejecutan con la sesión de $usuario iniciada."
