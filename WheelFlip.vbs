' WheelFlip launcher (no console window).
' Shortcuts and the Run key start THIS file via wscript.exe, so no terminal
' window is ever created and there is nothing for the user to accidentally close.
Option Explicit
Dim sh, base, cmd
Set sh = CreateObject("WScript.Shell")
base = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
cmd = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & base & "WheelFlip.ps1"""
sh.Run cmd, 0, False