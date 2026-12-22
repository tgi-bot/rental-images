' Runs ScanInstalledGames.ps1 with no window (used by the automatic scan task).
Set fso = CreateObject("Scripting.FileSystemObject")
folder = fso.GetParentFolderName(WScript.ScriptFullName)
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & folder & "\ScanInstalledGames.ps1""", 0, False
