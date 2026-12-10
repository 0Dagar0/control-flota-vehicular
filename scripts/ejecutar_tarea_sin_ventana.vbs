' Ejecuta un comando de Django sin dejar ver la ventana CMD.
' Lo llama el Programador de tareas así:
'   wscript.exe "<ruta>\App\scripts\ejecutar_tarea_sin_ventana.vbs" enviar_notificaciones [--resumen|--mediodia]
' La ruta de App se calcula desde este archivo, así sirve en cualquier PC.
' Se usa python.exe (no pythonw.exe) para que Django conserve stdout y stderr.

Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")

app = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName))
python = fso.BuildPath(app, ".venv\Scripts\python.exe")
manage = fso.BuildPath(app, "manage.py")

parametros = ""
For i = 0 To WScript.Arguments.Count - 1
    parametros = parametros & " " & WScript.Arguments(i)
Next

comando = """" & python & """ """ & manage & """" & parametros
ret = sh.Run(comando, 0, True)
WScript.Quit ret
