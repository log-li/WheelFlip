' WheelFlip launcher (no console window).
' Used by the desktop shortcut and by the logon autostart entry.
Option Explicit
Dim sh, base, cmd
Set sh = CreateObject("WScript.Shell")
base = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
cmd = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & base & "WheelFlip.ps1"""
sh.Run cmd, 0, False
