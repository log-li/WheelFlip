' WheelFlip keep-alive launcher.
' Task Scheduler and shortcuts start THIS file instead of powershell.exe:
' wscript.exe is a GUI-subsystem host, so no console window is ever created,
' and the PowerShell child is started with a hidden window.
Option Explicit
Dim sh, base, cmd
Set sh = CreateObject("WScript.Shell")
base = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
cmd = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & base & "WheelFlip-Ensure.ps1"""
sh.Run cmd, 0, False
