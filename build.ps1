# Builds WheelFlip.
#
#   本机（开启 Smart App Control）可用的形态：
#     WheelFlip.lnk  ->  powershell.exe（系统签名进程）静默启动 WheelFlip.ps1
#     WheelFlip.cmd  ->  同上，命令行兜底
#     WheelFlip.ps1  ->  真正的程序：Add-Type 在内存里编译并运行 C#（不落地 exe）
#
#   其它机器 / 关闭 SAC 后：
#     exe-build\WheelFlip.exe
#
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcPath = Join-Path $here "Program.cs"
$src = [System.IO.File]::ReadAllText($srcPath)
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
$psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$ps1Path = Join-Path $here "WheelFlip.ps1"

# ---------------------------------------------------------------- 1) 核心脚本
if ($src -match "(?m)^'@") { throw "Program.cs 里出现了行首 '@，无法嵌入 here-string" }

# 模板里唯一的 "__CLOSE__" 占位符稍后替换成 here-string 结束符，
# 这样模板自身只含一个行首 '@（即最后那个）。
$template = @'
# WheelFlip - 鼠标滚轮方向一键切换（脚本版）
# 由 build.ps1 从 Program.cs 自动生成，请不要手工编辑；
# 想改代码请改 Program.cs 后重新运行 build.ps1。
#
# 启动方式：双击 WheelFlip.lnk（推荐）或 WheelFlip.cmd，或
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File WheelFlip.ps1

$ErrorActionPreference = 'Stop'

$here = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$env:WHEELFLIP_HOME = $here

# boot markers: written BEFORE Add-Type so a failure here is still visible next time
$bootLog = Join-Path $here 'WheelFlip.log'
function Write-Boot([string]$m) {
    try { Add-Content -Path $bootLog -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') + '  boot: ' + $m) -ErrorAction SilentlyContinue } catch { }
}
Write-Boot ('script start (ps ' + $PSVersionTable.PSVersion + ', pid ' + $PID + ')')
$env:WHEELFLIP_AUTOSTART_CMD = 'powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + (Join-Path $here 'WheelFlip.ps1') + '"'

$source = @'
__CSHARP_SOURCE__
__CLOSE__

try {
    Add-Type -TypeDefinition $source -Language CSharp `
        -ReferencedAssemblies System.dll, System.Drawing.dll, System.Windows.Forms.dll
    Write-Boot 'compiled ok'
    [WheelFlip.Program]::Start()
}
catch {
    $msg = $_.Exception.Message
    Write-Boot ('FAILED: ' + $msg)
    try {
        Add-Type -AssemblyName System.Windows.Forms | Out-Null
        [System.Windows.Forms.MessageBox]::Show("WheelFlip 启动失败：`r`n`r`n$msg", "WheelFlip",
            'OK', 'Error') | Out-Null
    } catch { }
    Write-Error $msg
    exit 1
}
'@

$ps1 = $template.Replace("__CSHARP_SOURCE__", $src).Replace("__CLOSE__", "'@")
[System.IO.File]::WriteAllText($ps1Path, $ps1, $utf8Bom)

# ---------------------------------------------------------------- 2) cmd 兜底启动器
$cmdText = @'
@echo off
start "" powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0WheelFlip.ps1"
'@
[System.IO.File]::WriteAllText((Join-Path $here "WheelFlip.cmd"), $cmdText, [System.Text.Encoding]::ASCII)

# ---------------------------------------------------------------- 2b) VBS 无窗口启动器
# Windows 11 默认用 Windows Terminal 托管控制台，powershell.exe -WindowStyle Hidden
# 对 Terminal 不生效，会弹出一个终端窗口；关掉它等于杀掉宿主进程，程序就停了。
# wscript.exe 是 GUI 子系统宿主，不会创建任何控制台，再由它静默拉起 PowerShell。
$vbsText = @'
' WheelFlip launcher (no console window).
' Shortcuts and the Run key start THIS file via wscript.exe, so no terminal
' window is ever created and there is nothing for the user to accidentally close.
Option Explicit
Dim sh, base, cmd
Set sh = CreateObject("WScript.Shell")
base = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
cmd = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & base & "WheelFlip.ps1"""
sh.Run cmd, 0, False
'@
[System.IO.File]::WriteAllText((Join-Path $here "WheelFlip.vbs"), $vbsText, [System.Text.Encoding]::ASCII)

# ---------------------------------------------------------------- 3) 图标
$icoPath = Join-Path $here "WheelFlip.ico"
try {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $brushBody = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(46, 150, 78))
    $penEdge = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(70, 0, 0, 0)), 1
    $brushWhite = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $g.FillEllipse($brushBody, 1, 1, 29, 29)
    $g.DrawEllipse($penEdge, 1, 1, 29, 29)

    $up = @([System.Drawing.Point]::new(10, 13), [System.Drawing.Point]::new(16, 6), [System.Drawing.Point]::new(22, 13))
    $down = @([System.Drawing.Point]::new(10, 19), [System.Drawing.Point]::new(16, 26), [System.Drawing.Point]::new(22, 19))
    $g.FillPolygon($brushWhite, $up)
    $g.FillRectangle($brushWhite, 13, 11, 6, 6)
    $g.FillPolygon($brushWhite, $down)
    $g.FillRectangle($brushWhite, 13, 15, 6, 6)

    $hIcon = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($hIcon)
    $fs = [System.IO.File]::Create($icoPath)
    $icon.Save($fs)
    $fs.Close()
    $icon.Dispose()

    # .NET writes planes=0 / bitCount=0 into the ICO directory entry. Some
    # Explorer versions then refuse to render the icon on a shortcut. Patch
    # the entry to the actual 4-bpp format described by the embedded DIB.
    $icoBytes = [System.IO.File]::ReadAllBytes($icoPath)
    if ($icoBytes.Length -gt 22) {
        $icoBytes[10] = 1   # planes
        $icoBytes[11] = 0
        $icoBytes[12] = 4   # bit count
        $icoBytes[13] = 0
        [System.IO.File]::WriteAllBytes($icoPath, $icoBytes)
    }
    $g.Dispose()
    $bmp.Dispose()
    "icon ok: $icoPath"
}
catch {
    Write-Warning ("图标生成失败，快捷方式将用默认图标: " + $_.Exception.Message)
    $icoPath = $null
}

# ---------------------------------------------------------------- 4) 快捷方式
try {
    $ws = New-Object -ComObject WScript.Shell
    $lnkPath = Join-Path $here "WheelFlip.lnk"
    $vbsPath = Join-Path $here "WheelFlip.vbs"
    $sc = $ws.CreateShortcut($lnkPath)
    # Launch through wscript.exe so no console/terminal window is created.
    $sc.TargetPath = Join-Path $env:SystemRoot "System32\wscript.exe"
    $sc.Arguments = '"' + $vbsPath + '"'
    $sc.WorkingDirectory = $here
    $sc.WindowStyle = 7
    $sc.Description = 'WheelFlip - 鼠标滚轮方向一键切换'
    if ($icoPath) { $sc.IconLocation = $icoPath + ",0" }
    $sc.Save()
    "lnk ok: $lnkPath"
}
catch {
    Write-Warning ("快捷方式创建失败: " + $_.Exception.Message)
}

# ---------------------------------------------------------------- 5) 独立 exe（SAC 关闭时用）
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
if (Test-Path $csc) {
    $exeDir = Join-Path $here "exe-build"
    if (-not (Test-Path $exeDir)) { New-Item -ItemType Directory -Path $exeDir | Out-Null }
    $exePath = Join-Path $exeDir "WheelFlip.exe"
    Remove-Item $exePath -Force -ErrorAction SilentlyContinue
    $exeArgs = @("/nologo", "/target:winexe", "/optimize+", "/platform:anycpu", "/warn:4",
                 ("/out:" + $exePath),
                 "/r:System.dll", "/r:System.Drawing.dll", "/r:System.Windows.Forms.dll", $srcPath)
    Start-Process -FilePath $csc -ArgumentList $exeArgs -Wait -NoNewWindow -PassThru | Out-Null
    if (-not (Test-Path $exePath)) { Write-Warning "exe 编译失败，仅生成脚本版" }
}

Write-Host ""
Write-Host "构建完成 -> $here"
Get-ChildItem $here -File | Sort-Object Name | Select-Object Name, Length | Format-Table -AutoSize
