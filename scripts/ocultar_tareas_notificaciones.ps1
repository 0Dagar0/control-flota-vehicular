# Evita la ventana CMD de las tres tareas MiFlota-* del Programador de Windows.
# Se comprobó que Hidden=true no basta en Windows 11 (python.exe crea un conhost) y que
# pythonw.exe rompe Django (sys.stdout es None: la tarea terminó con resultado 1).
# La solución es lanzarlas con wscript.exe + ejecutar_tarea_sin_ventana.vbs: la consola
# del proceso hijo se crea oculta, pero Django conserva stdout y stderr.
#
# Idempotente; sirve en este PC y en el otro:
#   powershell -ExecutionPolicy Bypass -File ".\scripts\ocultar_tareas_notificaciones.ps1"
# No pide contraseñas, no borra tareas y no toca la lógica de Django.

$ErrorActionPreference = "Stop"

$lanzador = Join-Path $PSScriptRoot "ejecutar_tarea_sin_ventana.vbs"
if (-not (Test-Path -LiteralPath $lanzador)) {
    throw "No se encontró el lanzador sin ventana: $lanzador"
}

$tareas = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -like 'MiFlota-*' })
if ($tareas.Count -eq 0) {
    Write-Host "No hay tareas MiFlota-* en este equipo. Primero regístralas con registrar_tareas_notificaciones.ps1"
    exit 0
}

foreach ($tarea in $tareas) {
    $nombre = $tarea.TaskName
    $argsActuales = $tarea.Actions[0].Arguments
    if ($argsActuales -notmatch '(enviar_notificaciones(?:\s+--\w+)?)') {
        Write-Host "Omitida ${nombre}: no se reconoce el comando. Revisarla a mano."
        continue
    }
    $parametros = $Matches[1].Trim()

    $xml = Export-ScheduledTask -TaskName $nombre
    if ($xml -match '<Hidden>') {
        $xml = $xml -replace '<Hidden>\s*(true|false)\s*</Hidden>', '<Hidden>true</Hidden>'
    } else {
        $xml = $xml -replace '<Settings>', "<Settings>`r`n    <Hidden>true</Hidden>"
    }
    $xml = $xml -replace '<Command>.*?</Command>', '<Command>wscript.exe</Command>'
    $argumentosNuevos = "`"$lanzador`" $parametros"
    $xml = $xml -replace '(?s)<Arguments>.*?</Arguments>', "<Arguments>$argumentosNuevos</Arguments>"

    Register-ScheduledTask -TaskName $nombre -Xml $xml -Force | Out-Null

    $despues = Get-ScheduledTask -TaskName $nombre
    $info = $despues | Get-ScheduledTaskInfo
    if (-not $despues.Settings.Hidden -or $despues.Actions[0].Execute -notmatch 'wscript\.exe$') {
        throw "No se pudo dejar la tarea $nombre sin consola"
    }
    if ($despues.Actions[0].Arguments -notlike "*$lanzador*" -or $despues.Actions[0].Arguments -notlike "*$parametros*") {
        throw "Los argumentos de $nombre no son los esperados"
    }
    Write-Host ("Sin consola: {0} | Estado: {1} | Próxima: {2}" -f $nombre, $despues.State, $info.NextRunTime)
}

Write-Host ""
Write-Host "Verificación final:"
Get-ScheduledTask -TaskName 'MiFlota-*' |
    Select-Object TaskName, State, @{n='Hidden';e={$_.Settings.Hidden}}, @{n='Ejecuta';e={Split-Path $_.Actions[0].Execute -Leaf}} |
    Format-Table -AutoSize
