# 卸载 WheelFlip：结束进程 + 删除开机自启
# 同样要排除本脚本自身（命令行里含 "WheelFlip.ps1"）
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.CommandLine -match 'WheelFlip\.ps1' -and
            $_.CommandLine -notmatch '(Install|Uninstall)-WheelFlip'
        } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Write-Host "已结束 WheelFlip 进程"
} catch {
    Write-Warning "无法枚举进程，请右键托盘图标 → 退出"
}

Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'WheelFlip' -ErrorAction SilentlyContinue
schtasks /Delete /TN "WheelFlip" /F 2>$null | Out-Null
Write-Host "已移除开机自启"
Write-Host "如需彻底删除，直接删掉这个文件夹即可。"
