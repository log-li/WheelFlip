# WheelFlip

[![build](https://github.com/log-li/WheelFlip/actions/workflows/build.yml/badge.svg)](https://github.com/log-li/WheelFlip/actions/workflows/build.yml)

Toggle the mouse wheel direction on Windows with a mouse button — **no driver, no reboot, no admin**.

Press the middle mouse button twice within 500 ms and the wheel flips between normal and inverted
scrolling. A small toast appears next to the cursor, and the tray icon changes colour (green = normal,
orange = inverted).

> 中文说明在下面。目标是：**不装驱动、不改注册表、不重启**，按两下中键就把滚轮方向翻过来。

---

## Why this exists / 为什么做这个

Windows has no built-in "reverse wheel" switch, and vendor drivers only do it per-device. WheelFlip
hooks `WH_MOUSE_LL`, swallows `WM_MOUSEWHEEL` when inverted, and re-injects the opposite delta.

Three non-obvious traps were hit while building it, and the code is written around them:

1. **Never call `SendInput` inside a low-level hook.** The hook runs on the input-processing thread;
   injecting input from there stalls the whole input pipeline (dead wheel, unresponsive tray menu).
   The hook only enqueues; a dedicated worker thread injects.
2. **Never write logs from the hook.** One file append per wheel event (13–20 ms) is enough to break
   input. The hook path does zero I/O; debug tracing is sampled (max 40 lines).
3. **Always have an escape hatch.** If the injection queue backs up, original events are let through
   (wrong direction beats dead wheel). A watchdog exits the process if the UI/input thread stalls for
   more than 3 s, which releases the hook.

## Install / 安装

Requires Windows 10/11 and the built-in .NET Framework 4.8 (no SDK needed).

```powershell
git clone https://github.com/log-li/WheelFlip.git
cd WheelFlip
powershell -ExecutionPolicy Bypass -File .\build.ps1      # generates WheelFlip.ps1 + exe-build\WheelFlip.exe
powershell -ExecutionPolicy Bypass -File .\Install-WheelFlip.ps1
```

`Install-WheelFlip.ps1` stops any running copy, registers a logon autostart entry
(`HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, falls back to a scheduled task), creates a
desktop shortcut, and registers a **5-minute keep-alive task** (`WheelFlip-Ensure`) that restarts the
app if it is not running. It then starts the app in the background — no console window stays open.

Why keep-alive: the process can be killed by external things (Task Manager, security software) and the
logon autostart only fires at logon, not when the machine resumes from sleep. The scheduled task also
covers resume, and recovers within 5 minutes.

Liveness is easy to check: `WheelFlip.alive` (refreshed every 15 s) holds the last heartbeat;
`WheelFlip.ensure.log` records every time the keep-alive had to restart the app; `WheelFlip.log` records
boot-stage markers (`boot: script start`, `boot: compiled ok`, `UNHANDLED`, `watchdog`, `power:`) so a
silent death is diagnosable.

## Usage / 用法

| Action | Effect |
| --- | --- |
| **Double-press middle mouse button** (default) | Toggle direction, toast appears near the cursor |
| Tray → 立即切换方向 | Same |
| Tray → 触发按键 | Use side button 1 / side button 2 / middle button |
| Tray → 触发方式 | 1 press / 2 presses / 3 / 4 |
| Tray → 开机自动启动 | Toggle logon autostart |
| Tray → 退出 | Remove the hook, wheel returns to system default |

`WheelFlip.ini` (next to the script):

```ini
TriggerButton=2      # 0=side1 1=side2 2=middle
ComboCount=2         # 1=single press, 2/3/4=N presses
ComboWindowMs=500
Swallow=1            # only for ComboCount=1: swallow the trigger click
Beep=1
Inverted=0           # current direction
```

Combo mode deliberately **does not swallow** the clicks, so middle-click keeps working (new tab,
autoscroll). The only side effect: double-pressing a link quickly may open two tabs.

## Limitations / 限制

- Windows with Smart App Control **enabled** will refuse to launch the unsigned `WheelFlip.exe`
  (`Smart App Control Block`, event ID 3118) and also blocks opening `.lnk` / `.ps1` / `.cmd` / `.vbs`
  from Explorer. The script edition is the workaround: run `powershell -File WheelFlip.ps1`
  (a terminal launch is not a shell "open file" and is not blocked).
- Apps running elevated (some installers, games) do not receive injected input, so the direction is
  not flipped there.
- Programs reading the wheel through Raw Input (some games, remote-desktop clients) bypass the hook.
- Touchpad two-finger scrolling and horizontal scrolling are untouched — only the vertical wheel.
- The tray icon requires Explorer's notification area; on a headless/service desktop it cannot appear.

## Build / 构建

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

`Program.cs` is the only source. `build.ps1` embeds it into `WheelFlip.ps1` (compiled in memory via
`Add-Type`, so nothing unsigned lands on disk), generates the `.lnk` / `.cmd` launchers and the icon,
and compiles `exe-build\WheelFlip.exe` with the bundled .NET Framework `csc.exe`.

## License

MIT — see [LICENSE](LICENSE).
