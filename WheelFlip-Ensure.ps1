# WheelFlip 保活脚本：由计划任务每 5 分钟（以及登录时）调用一次。
# 检查程序是否在运行；没运行就悄悄拉起来。已经在跑则什么都不做。
$ErrorActionPreference = 'SilentlyContinue'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$ps1  = Join-Path $here 'WheelFlip.ps1'
$log  = Join-Path $here 'WheelFlip.ensure.log'
$alive = Join-Path $here 'WheelFlip.alive'

function Note([string]$m) {
    try { Add-Content -Path $log -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $m) -ErrorAction SilentlyContinue } catch { }
    if ((Test-Path $log) -and ((Get-Item $log).Length -gt 256KB)) { Remove-Item $log -Force -ErrorAction SilentlyContinue }
}

if (-not (Test-Path $ps1)) { Note "skip: WheelFlip.ps1 not found"; exit 0 }

# ---- 判断是否已经有实例在跑 ----
# 心跳文件是主判据：程序每 ~15s 刷新一次。
# 只看进程命令行会把别的会话里遗留的僵尸进程当成"还活着"，导致再也不启动。
$running = $false
$heartbeatOk = $false
try {
    if (Test-Path $alive) {
        $age = (Get-Date) - (Get-Item $alive).LastWriteTime
        $heartbeatOk = ($age.TotalSeconds -ge -120) -and ($age.TotalSeconds -le 90)
    }
} catch { }
if ($heartbeatOk) { $running = $true }

if (-not $running) {
    # 心跳过期时，只认当前会话里真正存在的进程；旧会话的遗留进程不算。
    $sessionId = (Get-Process -Id $PID).SessionId
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop
        foreach ($p in $procs) {
            if ($p.SessionId -ne $sessionId) { continue }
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
}

if ($running) {
    if (-not $heartbeatOk) { Note "process found but heartbeat stale - not starting duplicate" }
    exit 0
}

Note "not running -> starting"
# 必须通过 GUI 宿主 WheelFlip.vbs 拉起：直接 Start-Process powershell.exe 会创建控制台，
# 而 Windows 11 的默认终端（Windows Terminal）不理会 -WindowStyle Hidden，于是开机就弹窗口。
$launcher = Join-Path $here 'WheelFlip.vbs'
$host32 = Join-Path $env:SystemRoot 'System32\wscript.exe'
if ((Test-Path $launcher) -and (Test-Path $host32)) {
    Start-Process -FilePath $host32 -ArgumentList ('"' + $launcher + '"') -WindowStyle Hidden
} else {
    Start-Process powershell.exe -ArgumentList @(
        '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $ps1
    ) -WindowStyle Hidden
}
exit 0
