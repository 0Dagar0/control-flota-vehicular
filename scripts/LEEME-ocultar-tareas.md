# LEEME — Evitar la ventana CMD de las tareas MiFlota

**Archivos:**
- `App\scripts\ejecutar_tarea_sin_ventana.vbs` (lanzador)
- `App\scripts\ocultar_tareas_notificaciones.ps1` (aplica el cambio a las tareas existentes)
- `App\scripts\registrar_tareas_notificaciones.ps1` (crea tareas nuevas ya corregidas)

**Fecha:** 29/11/2026 (corregido el mismo día tras comprobarlo en el PC)

## Qué pasaba

La cola corre cada minuto y se veía un CMD que aparecía y desaparecía. **No era un error**:
`LastTaskResult = 0`. Se probaron dos soluciones que **no funcionan**:

1. Marcar `Hidden = True` en el Programador: en Windows 11 el interprete `python.exe` sigue
   creando una consola (`conhost`) visible.
2. Usar `pythonw.exe`: la ventana desaparece, pero Django necesita `stdout` y no lo tiene;
   la tarea terminó con **resultado 1**.

## Solución aplicada

Un lanzador VBScript ejecuta el `python.exe` del entorno con la ventana oculta (`WshShell.Run`,
estilo `0`) y espera a que termine. Así Django conserva `stdout`/`stderr` y no se ve ninguna
ventana. El código de salida del lanzador es el del propio comando, para que el Programador siga
mostrando `LastTaskResult`.

Las tres tareas quedaron:

| Tarea | Ejecuta | Oculto | Resultado |
|---|---|---|---|
| `MiFlota-Cola-Notificaciones` | `wscript.exe` + lanzador VBS | True | 0 |
| `MiFlota-Resumen-Diario` | `wscript.exe` + lanzador VBS | True | 0 |
| `MiFlota-Inspecciones-Mediodia` | `wscript.exe` + lanzador VBS | True | 0 |

## Cómo usarlo en el otro PC

Copiar los tres archivos anteriores a la carpeta `App\scripts\` de ese equipo y ejecutar:

```powershell
powershell -ExecutionPolicy Bypass -File ".\scripts\ocultar_tareas_notificaciones.ps1"
```

Se puede repetir las veces que quiera. El lanzador calcula la ruta de `App` desde su propia
ubicación, así que no depende de la unidad `P:`.

## Verificación

```powershell
Get-ScheduledTask -TaskName 'MiFlota-*' |
  Select-Object TaskName,State,@{n='Hidden';e={$_.Settings.Hidden}},@{n='Ejecuta';e={Split-Path $_.Actions[0].Execute -Leaf}}
```

Debe mostrar `wscript.exe` en `Ejecuta`, `Hidden=True` y `State=Ready`. Para probar una tarea:

```powershell
Start-ScheduledTask -TaskName 'MiFlota-Cola-Notificaciones'
(Get-ScheduledTaskInfo -TaskName 'MiFlota-Cola-Notificaciones').LastTaskResult
```

El resultado debe ser `0` y no debe aparecer ninguna ventana.

## Qué NO hace

- No borra ni desactiva tareas, no pide contraseñas y no guarda secretos.
- No cambia los comandos `enviar_notificaciones`, `--resumen` ni `--mediodia`.
- No modifica el código de Django.
