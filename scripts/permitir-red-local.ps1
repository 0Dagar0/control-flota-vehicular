<#
    Abre (o cierra) el acceso al programa Mi Flota desde otro PC de la misma red.

    Qué hace cuando se ejecuta sin parámetros:
      1. Marca la tarjeta de red "Ethernet" como red PRIVADA (hoy está en Pública,
         y en Pública Windows bloquea las conexiones que llegan de otros equipos).
      2. Crea una regla de entrada: TCP 8020, solo desde el mismo segmento de red.
      3. Muestra el resultado.

    Con -Quitar deshace las dos cosas.

    Necesita permisos de administrador. Ejecutar con:
      scripts\permitir-red-local.cmd              (se eleva solo, pide UAC)
      scripts\permitir-red-local.cmd quitar
#>
param(
    [switch]$Quitar
)

$ErrorActionPreference = 'Continue'
$nombre = 'Mi Flota 8020 (red local)'

function Escribir-Ok($texto)    { Write-Host "  OK: $texto" -ForegroundColor Green }
function Escribir-Aviso($texto) { Write-Host "  AVISO: $texto" -ForegroundColor Yellow }
function Escribir-Error($texto) { Write-Host "  ERROR: $texto" -ForegroundColor Red }

$administrador = ([Security.Principal.WindowsPrincipal] `
    [Security.Principal.WindowsIdentity]::GetCurrent()
).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $administrador) {
    Escribir-Error 'Este script necesita permisos de administrador.'
    Write-Host '  Usa scripts\permitir-red-local.cmd, que pide la elevacion solo.' -ForegroundColor Yellow
    exit 1
}

if ($Quitar) {
    Write-Host 'Quitando el acceso desde la red local...'
    $regla = Get-NetFirewallRule -DisplayName $nombre -ErrorAction SilentlyContinue
    if ($regla) {
        $regla | Remove-NetFirewallRule
        Escribir-Ok "regla '$nombre' eliminada"
    } else {
        Escribir-Aviso 'la regla no existia'
    }
    Escribir-Aviso 'la red Ethernet sigue marcada como Privada; eso no estorba y no se toca'
    exit 0
}

Write-Host 'Preparando el acceso desde otro PC de la red local...'

# 1. Perfil de red privado
try {
    Set-NetConnectionProfile -InterfaceAlias 'Ethernet' -NetworkCategory Private -ErrorAction Stop
    Escribir-Ok 'red "Ethernet" marcada como Privada'
} catch {
    Escribir-Aviso "no se pudo cambiar el perfil de red: $($_.Exception.Message)"
}

# 2. Regla de firewall (se recrea para que quede con los valores actuales)
Get-NetFirewallRule -DisplayName $nombre -ErrorAction SilentlyContinue | Remove-NetFirewallRule
try {
    New-NetFirewallRule -DisplayName $nombre `
        -Description 'Permite abrir Mi Flota desde otro PC de la red local (puerto 8020).' `
        -Direction Inbound -Protocol TCP -LocalPort 8020 `
        -RemoteAddress LocalSubnet -Action Allow -Profile Private -ErrorAction Stop | Out-Null
    Escribir-Ok 'regla de entrada creada (TCP 8020, solo red local)'
} catch {
    Escribir-Error "no se pudo crear la regla: $($_.Exception.Message)"
}

# 3. Comprobacion
Write-Host ''
Write-Host 'Comprobacion de la configuracion:'
Get-NetConnectionProfile | Select-Object Name, InterfaceAlias, NetworkCategory |
    Format-Table -AutoSize
Get-NetFirewallRule -DisplayName $nombre -ErrorAction SilentlyContinue |
    Select-Object DisplayName, Enabled, Direction, Action, Profile |
    Format-Table -AutoSize

Write-Host 'Desde el otro PC abre:  http://IP-DE-ESTE-PC:8020/'
Write-Host 'La IP la muestra scripts\servidor-lan.cmd.'
Write-Host 'Para deshacerlo:  scripts\permitir-red-local.cmd quitar'
