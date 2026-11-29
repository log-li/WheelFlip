# 一键安装 / 重启 WheelFlip
#   - 结束正在运行的旧实例（不会误杀本脚本自己）
#   - 设置开机自启（优先 HKCU\...\Run；失败则退回计划任务）
#   - 后台启动（无窗口）
# 任何一步失败都不会中断，会明确告诉你哪一步没成。
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$ps1  = Join-Path $here 'WheelFlip.ps1'
$command = 'powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $ps1 + '"'
$log = Join-Path $here 'WheelFlip.log'

Write-Host "=============================================="
Write-Host " WheelFlip 安装"
Write-Host "=============================================="

# ---------------------------------------------------------------- 1) 结束旧实例
# 注意：本脚本自身的命令行里也含 "WheelFlip.ps1"，必须排除 $PID 和 Install/Uninstall 脚本，
# 否则脚本会把自己杀掉（这正是之前卡在 [1/3] 的原因）。
Write-Host ""
Write-Host "[1/3] 结束正在运行的旧实例 ..."
$killed = 0
try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.CommandLine -match 'WheelFlip\.ps1' -and
            $_.CommandLine -notmatch '(Install|Uninstall)-WheelFlip'
        } |
        ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            $killed++
        }
    Write-Host "      已结束 $killed 个实例"
} catch {
    Write-Host "      [跳过] 无法枚举进程（不影响安装）"
}
Start-Sleep -Milliseconds 900

# ---------------------------------------------------------------- 2) 开机自启
Write-Host ""
Write-Host "[2/3] 设置开机自启 ..."
$autoOk = $false

# 2a) 注册表 Run 键
try {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path $runKey)) { New-Item -Path $runKey -Force -ErrorAction Stop | Out-Null }
    New-ItemProperty -Path $runKey -Name 'WheelFlip' -Value $command -PropertyType String -Force -ErrorAction Stop | Out-Null
    Write-Host "      已写入注册表启动项 (HKCU\...\Run\WheelFlip)"
    $autoOk = $true
} catch {
    Write-Host "      [失败] 注册表写入被拒: $($_.Exception.Message)"
}

# 2b) 退回计划任务
if (-not $autoOk) {
    try {
        $out = schtasks /Create /TN "WheelFlip" /SC ONLOGON /F /TR $command 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host "      已改用计划任务 (WheelFlip, 登录时运行)"
            $autoOk = $true
        } else {
            Write-Host "      [失败] 计划任务: $out"
        }
    } catch {
        Write-Host "      [失败] 计划任务: $($_.Exception.Message)"
    }
}

if (-not $autoOk) {
    Write-Host "      [提示] 自启没设置成功，可以启动后在托盘右键 → 勾选「开机自动启动」再试"
}

# ---------------------------------------------------------------- 3) 启动
Write-Host ""
Write-Host "[3/3] 后台启动（无窗口）..."
if (Test-Path $log) { Remove-Item $log -Force -ErrorAction SilentlyContinue }
try {
    Start-Process powershell.exe -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $ps1)
} catch {
    Write-Host "      [失败] 启动进程出错: $($_.Exception.Message)"
}

$started = $false
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 400
    if ((Test-Path $log) -and (Select-String -Path $log -Pattern 'started' -Quiet)) { $started = $true; break }
}

Write-Host ""
Write-Host "=============================================="
if ($started) {
    Write-Host " 启动成功 ✅"
    Write-Host "   托盘：绿色 = 正常方向，橙色 = 反向"
    Write-Host "   切换：连按两下鼠标中键（鼠标旁会弹出提示），也可用 Ctrl+Alt+W"
    Write-Host "   自启：$(if ($autoOk) { '已设置' } else { '未设置' })"
    Write-Host ""
    Write-Host "   最近日志："
    Get-Content $log -Tail 3 | ForEach-Object { "     $_" }
} else {
    Write-Host " 启动失败 ❌"
    Write-Host "   请把下面这一段发给我："
    if (Test-Path $log) {
        Get-Content $log -Tail 10 | ForEach-Object { "     $_" }
    } else {
        Write-Host "     （没有生成日志文件 $log）"
    }
}
Write-Host "=============================================="
