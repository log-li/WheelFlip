# WheelFlip 保活脚本：由计划任务每 5 分钟（以及登录时）调用一次。
# 检查程序是否在运行；没运行就悄悄拉起来。已经在跑则什么都不做。
$ErrorActionPreference = 'SilentlyContinue'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$ps1  = Join-Path $here 'WheelFlip.ps1'
$log  = Join-Path $here 'WheelFlip.ensure.log'

function Note([string]$m) {
    try { Add-Content -Path $log -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $m) -ErrorAction SilentlyContinue } catch { }
    if ((Test-Path $log) -and ((Get-Item $log).Length -gt 256KB)) { Remove-Item $log -Force -ErrorAction SilentlyContinue }
}

if (-not (Test-Path $ps1)) { Note "skip: WheelFlip.ps1 not found"; exit 0 }

# ---- 判断是否已经有实例在跑 ----
$running = $false

try {
    $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop
    foreach ($p in $procs) {
        if ($p.CommandLine -match 'WheelFlip\.ps1' -and $p.CommandLine -notmatch '(Install|Uninstall|Ensure)-WheelFlip') {
            $running = $true
            break
        }
    }
} catch {
    # CIM 不可用时退回到单实例互斥体判断
    try {
        $m = New-Object System.Threading.Mutex($false, 'WheelFlipTray_SingleInstance_v2')
        $got = $m.WaitOne(0)
        if (-not $got) { $running = $true } else { $m.ReleaseMutex() }
        $m.Dispose()
    } catch { }
}

if ($running) { exit 0 }

Note "not running -> starting"
Start-Process powershell.exe -ArgumentList @(
    '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $ps1
)
exit 0
