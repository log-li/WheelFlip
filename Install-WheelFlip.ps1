# 一键安装 / 修复 WheelFlip
#   [1/4] 结束正在运行的旧实例
#   [2/4] 开机自启（HKCU\...\Run，失败则退回计划任务）
#   [3/4] 桌面快捷方式（一键启动）
#   [4/4] 保活计划任务（每 5 分钟自检；经 wscript 启动，不闪窗）+ 立即后台启动
# 任何一步失败都不会中断，会明确告诉你哪一步没成。
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$ps1  = Join-Path $here 'WheelFlip.ps1'
$ensure = Join-Path $here 'WheelFlip-Ensure.ps1'
$ensureVbs = Join-Path $here 'WheelFlip-Ensure.vbs'
$launchVbs = Join-Path $here 'WheelFlip.vbs'
# wscript.exe 是 GUI 子系统宿主：不会创建控制台/终端窗口。
# 直接用 powershell.exe 启动时，Windows 11 的 Windows Terminal 会弹出一个终端，
# 用户关掉它就会杀掉宿主进程，程序随之停止。
$command = '"' + (Join-Path $env:SystemRoot 'System32\wscript.exe') + '" "' + $launchVbs + '"'
$log = Join-Path $here 'WheelFlip.log'

Write-Host "=============================================="
Write-Host " WheelFlip 安装 / 修复"
Write-Host "=============================================="

# ---------------------------------------------------------------- 1) 结束旧实例
# 本脚本自身命令行里也含 "WheelFlip.ps1"，必须排除 $PID 和 Install/Uninstall/Ensure 脚本
Write-Host ""
Write-Host "[1/4] 结束正在运行的旧实例 ..."
$killed = 0
try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.CommandLine -match 'WheelFlip\.ps1' -and
            $_.CommandLine -notmatch '(Install|Uninstall|Ensure)-WheelFlip'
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
Write-Host "[2/4] 设置开机自启 ..."
$autoOk = $false
try {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path $runKey)) { New-Item -Path $runKey -Force -ErrorAction Stop | Out-Null }
    New-ItemProperty -Path $runKey -Name 'WheelFlip' -Value $command -PropertyType String -Force -ErrorAction Stop | Out-Null
    Write-Host "      已写入注册表启动项 (HKCU\...\Run\WheelFlip)"
    $autoOk = $true
} catch {
    Write-Host "      [失败] 注册表写入被拒: $($_.Exception.Message)"
}
if (-not $autoOk) {
    $out = schtasks /Create /TN "WheelFlip" /SC ONLOGON /F /TR $command 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Host "      已改用计划任务 (WheelFlip, 登录时运行)"
        $autoOk = $true
    } else {
        Write-Host "      [失败] 计划任务: $out"
    }
}

# ---------------------------------------------------------------- 3) 桌面快捷方式
Write-Host ""
Write-Host "[3/4] 创建桌面快捷方式 ..."
try {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnk = Join-Path $desktop 'WheelFlip.lnk'
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $sc.Arguments = '"' + $launchVbs + '"'
    $sc.WorkingDirectory = $here
    $sc.WindowStyle = 7
    $sc.Description = 'WheelFlip - 一键启动（连按两下中键切换滚轮方向）'
    $ico = Join-Path $here 'WheelFlip.ico'
    if (Test-Path $ico) { $sc.IconLocation = $ico + ',0' }
    $sc.Save()
    Write-Host "      已创建: $lnk"
} catch {
    Write-Host "      [失败] 快捷方式: $($_.Exception.Message)"
}

# ---------------------------------------------------------------- 4) 保活任务 + 启动
Write-Host ""
Write-Host "[4/4] 设置保活检查并启动 ..."
$keepOk = $false

if (Test-Path $ensure) {
    # 关键：用 wscript.exe 启动，而不是 powershell.exe。
    # wscript 是 GUI 子系统宿主，任务运行时不会创建控制台窗口
    # （powershell.exe -WindowStyle Hidden 仍会闪一下黑窗口）。
    $useVbs = Test-Path $ensureVbs
    $exe = if ($useVbs) { 'wscript.exe' } else { 'powershell.exe' }
    $argLine = if ($useVbs) {
        '"' + $ensureVbs + '"'
    } else {
        '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $ensure + '"'
    }

    $created = $false
    try {
        $action = New-ScheduledTaskAction -Execute $exe -Argument $argLine
        $trigRepeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
            -RepetitionInterval (New-TimeSpan -Minutes 5)
        $trigLogon = New-ScheduledTaskTrigger -AtLogOn
        $principal = New-ScheduledTaskPrincipal -UserId "$env:USERNAME" -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        Register-ScheduledTask -TaskName 'WheelFlip-Ensure' -Action $action `
            -Trigger @($trigRepeat, $trigLogon) -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
        Write-Host "      已创建计划任务 WheelFlip-Ensure（每 5 分钟自检，经 wscript 启动，不弹窗）"
        $created = $true
        $keepOk = $true
    } catch {
        Write-Host "      [回退] 计划任务模块不可用: $($_.Exception.Message)"
    }

    if (-not $created) {
        $out = schtasks /Create /TN "WheelFlip-Ensure" /SC MINUTE /MO 5 /RU "$env:USERNAME" /IT /F /TR ('wscript.exe "' + $ensureVbs + '"') 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host "      已用 schtasks 创建 WheelFlip-Ensure（每 5 分钟）"
            $keepOk = $true
        } else {
            Write-Host "      [失败] 保活任务: $out"
        }
    }
} else {
    Write-Host "      [跳过] 找不到 WheelFlip-Ensure.ps1"
}

if (Test-Path $log) { Remove-Item $log -Force -ErrorAction SilentlyContinue }
try {
    if (Test-Path $launchVbs) {
        # 通过 wscript 启动，避免弹出终端窗口
        Start-Process wscript.exe -ArgumentList ('"' + $launchVbs + '"')
    } else {
        Start-Process powershell.exe -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $ps1)
    }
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
    Write-Host " 安装完成"
    Write-Host "   托盘：绿色 = 正常方向，橙色 = 反向"
    Write-Host "   切换：连按两下中键；启动时鼠标旁会弹出提示"
    Write-Host "   一键启动：桌面 WheelFlip.lnk"
    Write-Host "   开机自启：$(if ($autoOk) { '已设置' } else { '未设置' })"
    Write-Host "   保活检查：$(if ($keepOk) { '每 5 分钟（经 wscript，不弹窗）' } else { '未设置' })"
    Write-Host ""
    Write-Host "   最近日志："
    Get-Content $log -Tail 4 | ForEach-Object { "     $_" }
} else {
    Write-Host " 启动失败"
    Write-Host "   下面这段发给我："
    if (Test-Path $log) { Get-Content $log -Tail 12 | ForEach-Object { "     $_" } }
    else { Write-Host "     （没有生成 $log）" }
}
Write-Host "=============================================="
