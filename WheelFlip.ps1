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
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace WheelFlip
{
    public static class Program
    {
        [STAThread]
        public static void Main()
        {
            Start();
        }

        /// <summary>
        /// Runs the tray app. Called by Main (exe build) or from PowerShell via Add-Type (script build).
        /// </summary>
        public static void Start()
        {
            Log.Write("start: entered Start()");
            // session-local name on purpose: an instance running in another Windows session
            // (e.g. a service/agent session) must not block the one on the user's desktop.
            bool createdNew = false;
            Mutex mutex = new Mutex(true, "WheelFlipTray_SingleInstance_v2", out createdNew);
            Log.Write("start: mutex acquired, createdNew=" + createdNew);
            if (!createdNew)
            {
                // Do NOT refuse to start: a stale or hung instance (possibly on another desktop)
                // must never be able to stop the user from launching a fresh copy.
                // And never show a dialog: on a headless desktop a modal box just hangs forever.
                Log.Write("start: another instance detected, continuing anyway");
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            // Never let an exception kill the process silently: log it instead.
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e)
            {
                Log.Write("UNHANDLED(UI): " + e.Exception);
            };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs e)
            {
                Log.Write("UNHANDLED(domain): " + e.ExceptionObject + " terminating=" + e.IsTerminating);
            };

            try
            {
                using (TrayApp app = new TrayApp())
                {
                    Application.Run(app);
                }
            }
            catch (Exception ex)
            {
                Log.Write("FATAL " + ex);
            }
            finally
            {
                GC.KeepAlive(mutex);
            }
        }
    }

    public static class AppPaths
    {
        /// <summary>Folder that holds WheelFlip.ini / WheelFlip.log.</summary>
        public static string Home
        {
            get
            {
                string env = Environment.GetEnvironmentVariable("WHEELFLIP_HOME");
                if (!string.IsNullOrEmpty(env)) return env;
                return Path.GetDirectoryName(Application.ExecutablePath);
            }
        }
    }

    // ---------------------------------------------------------------- logging
    public static class Log
    {
        private static readonly object Sync = new object();

        public static string PathFile
        {
            get
            {
                string dir = AppPaths.Home;
                return Path.Combine(dir, "WheelFlip.log");
            }
        }

        public static void Write(string message)
        {
            try
            {
                lock (Sync)
                {
                    string line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "  " + message
                                  + Environment.NewLine;
                    FileInfo fi = new FileInfo(PathFile);
                    if (fi.Exists && fi.Length > 512 * 1024)
                    {
                        File.Delete(PathFile);
                    }
                    File.AppendAllText(PathFile, line, Encoding.UTF8);
                }
            }
            catch
            {
                // logging must never break the app
            }
        }
    }

    // ---------------------------------------------------------------- config
    public sealed class Config
    {
        // 0 = XBUTTON1 (后退键), 1 = XBUTTON2 (前进键), 2 = 中键
        public int TriggerButton = 2;   // 默认中键
        public bool Swallow = true;
        public bool Beep = true;
        public bool Inverted = false;
        public int ComboCount = 2;          // 1 = 按一下即切换；2 = 连按两下；3 = 连按三下
        public int ComboWindowMs = 500;     // 连按判定窗口

        private string _path;

        public static Config Load()
        {
            Config c = new Config();
            c._path = ResolvePath();
            try
            {
                if (!string.IsNullOrEmpty(c._path) && File.Exists(c._path))
                {
                    foreach (string raw in File.ReadAllLines(c._path))
                    {
                        string line = raw.Trim();
                        if (line.Length == 0 || line.StartsWith("#")) continue;
                        int eq = line.IndexOf('=');
                        if (eq <= 0) continue;
                        string key = line.Substring(0, eq).Trim().ToLowerInvariant();
                        string val = line.Substring(eq + 1).Trim();
                        if (key == "triggerbutton") c.TriggerButton = Clamp(ParseInt(val, c.TriggerButton));
                        else if (key == "swallow") c.Swallow = ParseBool(val, c.Swallow);
                        else if (key == "beep") c.Beep = ParseBool(val, c.Beep);
                        else if (key == "inverted") c.Inverted = ParseBool(val, c.Inverted);
                        else if (key == "combocount") c.ComboCount = ClampCombo(ParseInt(val, c.ComboCount));
                        else if (key == "combowindowms") c.ComboWindowMs = ClampWindow(ParseInt(val, c.ComboWindowMs));
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Write("config load failed: " + ex.Message);
            }
            return c;
        }

        public void Save()
        {
            try
            {
                if (string.IsNullOrEmpty(_path)) return;
                string dir = Path.GetDirectoryName(_path);
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                StringBuilder sb = new StringBuilder();
                sb.AppendLine("# WheelFlip settings");
                sb.AppendLine("TriggerButton=" + TriggerButton);
                sb.AppendLine("Swallow=" + (Swallow ? "1" : "0"));
                sb.AppendLine("Beep=" + (Beep ? "1" : "0"));
                sb.AppendLine("Inverted=" + (Inverted ? "1" : "0"));
                sb.AppendLine("ComboCount=" + ComboCount);
                sb.AppendLine("ComboWindowMs=" + ComboWindowMs);
                File.WriteAllText(_path, sb.ToString(), Encoding.UTF8);
            }
            catch (Exception ex)
            {
                Log.Write("config save failed: " + ex.Message);
            }
        }

        private static string ResolvePath()
        {
            // prefer a settings file next to the program; fall back to %APPDATA%
            try
            {
                string dir = AppPaths.Home;
                string probe = Path.Combine(dir, ".writable");
                File.WriteAllText(probe, "x");
                File.Delete(probe);
                return Path.Combine(dir, "WheelFlip.ini");
            }
            catch
            {
                try
                {
                    string dir = Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "WheelFlip");
                    Directory.CreateDirectory(dir);
                    return Path.Combine(dir, "WheelFlip.ini");
                }
                catch
                {
                    return null;
                }
            }
        }

        private static int ParseInt(string s, int fallback)
        {
            int v;
            return int.TryParse(s, out v) ? v : fallback;
        }

        private static bool ParseBool(string s, bool fallback)
        {
            if (s == "1" || s.Equals("true", StringComparison.OrdinalIgnoreCase) || s.Equals("yes", StringComparison.OrdinalIgnoreCase)) return true;
            if (s == "0" || s.Equals("false", StringComparison.OrdinalIgnoreCase) || s.Equals("no", StringComparison.OrdinalIgnoreCase)) return false;
            return fallback;
        }

        private static int Clamp(int v)
        {
            if (v < 0) return 0;
            if (v > 2) return 2;
            return v;
        }

        private static int ClampCombo(int v)
        {
            if (v < 1) return 1;
            if (v > 5) return 5;
            return v;
        }

        private static int ClampWindow(int v)
        {
            if (v < 150) return 150;
            if (v > 2000) return 2000;
            return v;
        }
    }

    // ---------------------------------------------------------------- native
    [StructLayout(LayoutKind.Sequential)]
    internal struct POINT
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MSLLHOOKSTRUCT
    {
        public POINT pt;
        public uint mouseData;
        public uint flags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct MOUSEINPUT
    {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct INPUT
    {
        public uint type;
        public MOUSEINPUT mi;
    }

    internal sealed class HotkeyWindow : NativeWindow
    {
        public const int WM_HOTKEY = 0x0312;
        public event EventHandler HotkeyPressed;

        public HotkeyWindow()
        {
            CreateParams cp = new CreateParams();
            cp.Caption = "WheelFlipHiddenWindow";
            cp.X = 0;
            cp.Y = 0;
            cp.Width = 0;
            cp.Height = 0;
            cp.Style = 0;
            cp.ExStyle = 0;
            CreateHandle(cp);
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_HOTKEY && HotkeyPressed != null)
            {
                HotkeyPressed(this, EventArgs.Empty);
                return;
            }
            base.WndProc(ref m);
        }
    }

    // ---------------------------------------------------------------- app
    public sealed class TrayApp : ApplicationContext
    {
        private const int WH_MOUSE_LL = 14;
        private const int WM_MOUSEWHEEL = 0x020A;
        private const int WM_MBUTTONDOWN = 0x0207;
        private const int WM_MBUTTONUP = 0x0208;
        private const int WM_XBUTTONDOWN = 0x020B;
        private const int WM_XBUTTONUP = 0x020C;

        private const uint XBUTTON1 = 0x0001;
        private const uint XBUTTON2 = 0x0002;
        private const uint LLMHF_INJECTED = 0x00000001;
        private const uint MOUSEEVENTF_WHEEL = 0x0800;

        private const uint MOD_ALT = 0x0001;
        private const uint MOD_CONTROL = 0x0002;
        private const uint MOD_SHIFT = 0x0004;
        private const uint MOD_NOREPEAT = 0x4000;
        private const int HOTKEY_ID = 0x51F1;

        private static readonly IntPtr Marker = new IntPtr(0x5748464C); // 'WHFL'

        private delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr SetWindowsHookEx(int idHook, LowLevelMouseProc lpfn, IntPtr hMod, uint dwThreadId);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool UnhookWindowsHookEx(IntPtr hhk);

        [DllImport("user32.dll")]
        private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

        [DllImport("kernel32.dll", CharSet = CharSet.Auto)]
        private static extern IntPtr GetModuleHandle(string lpModuleName);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint nInputs, ref INPUT pInputs, int cbSize);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        [DllImport("user32.dll")]
        private static extern bool MessageBeep(uint uType);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        private readonly Config _cfg;
        private OsdForm _osd;
        private readonly NotifyIcon _tray;
        private readonly ContextMenuStrip _menu;
        private readonly HotkeyWindow _hotkeyWindow;
        private System.Windows.Forms.Timer _hookRefresh;
        private System.Windows.Forms.Timer _heartbeatTimer;
        private System.Windows.Forms.Timer _toggleTimer;

        private readonly System.Collections.Concurrent.ConcurrentQueue<int> _pending =
            new System.Collections.Concurrent.ConcurrentQueue<int>();
        private readonly System.Threading.AutoResetEvent _wheelSignal =
            new System.Threading.AutoResetEvent(false);
        private Thread _wheelThread;
        private int _traceCount;
        private readonly Stopwatch _clock = Stopwatch.StartNew();
        private long _lastBeatMs;
        private int _beatCount;
        private Thread _watchdog;

        /// <summary>
        /// Debug tracing that is SAFE to call from the mouse hook: limited number of lines,
        /// no per-event file writes once the budget is spent.
        /// </summary>
        private void Trace(string message)
        {
            if (!_debug) return;
            if (Interlocked.Increment(ref _traceCount) > 40) return;
            Log.Write(message);
        }

        private ToolStripMenuItem _headerItem;
        private ToolStripMenuItem _toggleItem;
        private ToolStripMenuItem _swallowItem;
        private ToolStripMenuItem _beepItem;
        private ToolStripMenuItem _autostartItem;
        private ToolStripMenuItem[] _triggerItems;
        private ToolStripMenuItem[] _comboItems;

        private Icon _iconNormal;
        private Icon _iconInverted;

        private LowLevelMouseProc _proc;      // keep delegate alive!
        private IntPtr _hook = IntPtr.Zero;
        private bool _inverted;
        private bool _disposed;
        private readonly bool _invertSynthetic; // test hook: also invert 3rd-party injected wheels
        private int _hotkeyId = -1;
        private string _hotkeyLabel = "";
        private readonly bool _debug = Environment.GetEnvironmentVariable("WHEELFLIP_DEBUG") == "1";
        private readonly bool _blockOnly = Environment.GetEnvironmentVariable("WHEELFLIP_BLOCK_ONLY") == "1";

        public TrayApp()
        {
            try { SetProcessDPIAware(); } catch { }
            Log.Write("ctor: entered");

            _cfg = Config.Load();
Log.Write("step: config loaded");
            _inverted = _cfg.Inverted;
            _invertSynthetic = Environment.GetEnvironmentVariable("WHEELFLIP_TEST") == "1";

            _iconNormal = MakeIcon(false);
Log.Write("step: icons made");
            _iconInverted = MakeIcon(true);

            _menu = new ContextMenuStrip();
Log.Write("step: menu built");
            BuildMenu();

            _tray = new NotifyIcon();
Log.Write("step: notifyicon created");
            _tray.ContextMenuStrip = _menu;
            _tray.DoubleClick += delegate { Toggle(); };
            _tray.Visible = true;
Log.Write("step: tray visible");

            _hotkeyWindow = new HotkeyWindow();
            _hotkeyWindow.HotkeyPressed += delegate { Toggle(); };
            RegisterBestHotkey();
Log.Write("step: hotkey registered");

            UpdateUi(false);
Log.Write("step: ui updated");

            InstallHook();
Log.Write("step: hook installed");

            // Keep our hook at the top of the chain: another program that installs a mouse hook
            // after us would otherwise receive (and possibly swallow) the wheel events we inject.
            _hookRefresh = new System.Windows.Forms.Timer();
            _hookRefresh.Interval = 5000;
            _hookRefresh.Tick += delegate { RefreshHook(); };
            _hookRefresh.Start();

            _wheelThread = new Thread(WheelWorkerLoop);
            _wheelThread.IsBackground = true;
            _wheelThread.Name = "WheelFlip-Inject";
            try { _wheelThread.Priority = ThreadPriority.AboveNormal; } catch { }
            _wheelThread.Start();

            // Heartbeat + watchdog: a stuck hook callback would freeze the input pipeline,
            // and the only way out is for this process to die so the hook is released.
            // Timing uses a MONOTONIC clock (Stopwatch/QPC), never DateTime: a sleep/resume
            // or a system clock jump must not look like a stalled thread.
            _heartbeatTimer = new System.Windows.Forms.Timer();
            _heartbeatTimer.Interval = 500;
            _heartbeatTimer.Tick += delegate { Beat(); };
            _heartbeatTimer.Start();
            Beat();

            // A sleep/resume resets the reference point explicitly as well.
            try
            {
                Microsoft.Win32.SystemEvents.PowerModeChanged += delegate(object s, PowerModeChangedEventArgs e)
                {
                    if (e.Mode == PowerModes.Resume || e.Mode == PowerModes.StatusChange)
                    {
                        _lastBeatMs = _clock.ElapsedMilliseconds;
                        Log.Write("power: " + e.Mode + " -> heartbeat reset");
                    }
                };
            }
            catch (Exception ex)
            {
                Log.Write("power hook failed: " + ex.Message);
            }

            _watchdog = new Thread(WatchdogLoop);
            _watchdog.IsBackground = true;
            _watchdog.Name = "WheelFlip-Watchdog";
            _watchdog.Start();

            // Toggle requests arrive from the input thread; the real UI work happens here.
            _toggleTimer = new System.Windows.Forms.Timer();
            _toggleTimer.Interval = 50;
            _toggleTimer.Tick += delegate
            {
                if (_toggleRequested)
                {
                    _toggleRequested = false;
                    Toggle();
                }
            };
            _toggleTimer.Start();
            Log.Write("started: trigger=" + _cfg.TriggerButton + " swallow=" + _cfg.Swallow
                      + " inverted=" + _inverted + " hook=" + _hook.ToString()
                      + " debug=" + _debug + " blockOnly=" + _blockOnly
                      + " session=" + Process.GetCurrentProcess().SessionId
                      + " user=" + Environment.UserName);

            // Tell the user it is alive (otherwise a silent tray app looks "not running").
            System.Windows.Forms.Timer hello = new System.Windows.Forms.Timer();
            hello.Interval = 1200;
            hello.Tick += delegate
            {
                hello.Stop();
                ShowOsd(_inverted ? "WheelFlip 已启动 · 当前反向" : "WheelFlip 已启动 · 当前正常", _inverted);
            };
            hello.Start();

            // self-test hook: show the toast once so the OSD path can be verified
            if (Environment.GetEnvironmentVariable("WHEELFLIP_OSD_TEST") == "1")
            {
                System.Windows.Forms.Timer t = new System.Windows.Forms.Timer();
                t.Interval = 1500;
                t.Tick += delegate
                {
                    t.Stop();
                    ShowOsd("已切换 · 反向", true);
                };
                t.Start();
            }
        }

        // ------------------------------------------------------------ hook
        private void Beat()
        {
            _lastBeatMs = _clock.ElapsedMilliseconds;
            _beatCount++;
            if (_beatCount % 30 == 0) WriteAliveFile();   // ~every 15 s
        }

        private void WriteAliveFile()
        {
            try
            {
                string path = Path.Combine(AppPaths.Home, "WheelFlip.alive");
                File.WriteAllText(path,
                    DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm:ss") + " UTC"
                    + "  uptimeMs=" + _clock.ElapsedMilliseconds
                    + "  session=" + Process.GetCurrentProcess().SessionId
                    + "  inverted=" + _inverted + Environment.NewLine);
            }
            catch { }
        }

        private void WatchdogLoop()
        {
            long startedAt = _clock.ElapsedMilliseconds;
            while (true)
            {
                Thread.Sleep(1000);
                long now = _clock.ElapsedMilliseconds;
                if (now - startedAt < 15000) continue;     // never judge during startup

                long lagMs = now - Interlocked.Read(ref _lastBeatMs);
                if (lagMs <= 8000) continue;

                // A sleep/resume can suspend the UI thread far longer than the watchdog
                // interval while the monotonic clock keeps advancing. Do not treat a
                // single huge lag as a hang: wait for the UI thread to catch up first.
                // A genuinely stuck thread will never beat, and is still killed below.
                Thread.Sleep(3000);
                now = _clock.ElapsedMilliseconds;
                lagMs = now - Interlocked.Read(ref _lastBeatMs);
                if (lagMs <= 8000)
                {
                    try { Log.Write("watchdog: delayed heartbeat recovered (sleep/resume?)"); }
                    catch { }
                    continue;
                }

                try
                {
                    Log.Write("watchdog: UI/input thread stuck for " + (lagMs / 1000.0).ToString("0.0")
                              + "s - exiting so the mouse hook is released");
                }
                catch { }
                Environment.Exit(1);
            }
        }

        private void WheelWorkerLoop()
        {
            while (true)
            {
                _wheelSignal.WaitOne(500);

                int delta;
                while (_pending.TryDequeue(out delta))
                {
                    bool ok = InjectWheel(delta);
                    Trace("worker: injected " + delta + " ok=" + ok);
                }

                if (_disposed) return;
            }
        }

        private void RegisterBestHotkey()
        {
            string[] labels = new string[] { "Ctrl+Alt+W", "Ctrl+Alt+Shift+W", "Ctrl+Shift+W" };
            uint[] mods = new uint[]
            {
                MOD_CONTROL | MOD_ALT,
                MOD_CONTROL | MOD_ALT | MOD_SHIFT,
                MOD_CONTROL | MOD_SHIFT
            };

            for (int i = 0; i < labels.Length; i++)
            {
                uint registered = RegisterHotKey(_hotkeyWindow.Handle, HOTKEY_ID + i, mods[i] | MOD_NOREPEAT, (uint)Keys.W) ? 1u : 0u;
                if (registered == 1u)
                {
                    _hotkeyId = HOTKEY_ID + i;
                    _hotkeyLabel = labels[i];
                    Log.Write("hotkey: " + _hotkeyLabel);
                    ApplyHotkeyLabel();
                    return;
                }
                Log.Write("RegisterHotKey failed (" + labels[i] + "): " + Marshal.GetLastWin32Error());
            }

            _hotkeyLabel = "";
            ApplyHotkeyLabel();
        }

        private void ApplyHotkeyLabel()
        {
            if (_toggleItem == null) return;
            _toggleItem.Text = string.IsNullOrEmpty(_hotkeyLabel)
                ? "立即切换方向"
                : "立即切换方向 (" + _hotkeyLabel + ")";
        }

        private void RefreshHook()
        {
            if (_hook == IntPtr.Zero || _disposed) return;
            try
            {
                IntPtr fresh = SetWindowsHookEx(WH_MOUSE_LL, _proc, GetModuleHandle(null), 0);
                if (fresh != IntPtr.Zero)
                {
                    IntPtr old = _hook;
                    _hook = fresh;
                    UnhookWindowsHookEx(old);
                }
                else if (_debug)
                {
                    Log.Write("hook refresh failed: " + Marshal.GetLastWin32Error());
                }
            }
            catch { }
        }

        private void InstallHook()
        {
            _proc = HookProc;
            _hook = SetWindowsHookEx(WH_MOUSE_LL, _proc, GetModuleHandle(null), 0);
            if (_hook == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                Log.Write("SetWindowsHookEx failed: " + err);
                MessageBox.Show("无法安装全局鼠标钩子（错误码 " + err + "），程序将退出。",
                    "WheelFlip", MessageBoxButtons.OK, MessageBoxIcon.Error);
                Dispose();
                return;
            }
        }

        private IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode < 0) return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);

            try
            {
                MSLLHOOKSTRUCT ms = (MSLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(MSLLHOOKSTRUCT));
                int msg = wParam.ToInt32();

                // Sampled trace (file I/O must never happen on every wheel event: this runs on
                // the system input thread, and per-event logging stalls the whole input pipeline).
                if (_debug && (msg == WM_MOUSEWHEEL || msg == WM_XBUTTONDOWN || msg == WM_XBUTTONUP
                               || msg == WM_MBUTTONDOWN || msg == WM_MBUTTONUP))
                {
                    int hi = (short)((ms.mouseData >> 16) & 0xFFFF);
                    Trace("evt msg=0x" + msg.ToString("X") + " hi=" + hi + " flags=" + ms.flags
                          + " extra=" + ms.dwExtraInfo.ToInt64() + " inv=" + _inverted);
                }

                // never touch our own injected events
                if (ms.dwExtraInfo == Marker)
                {
                    Trace("  -> own marker, pass through");
                    return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                }
                if ((ms.flags & LLMHF_INJECTED) != 0 && !_invertSynthetic)
                {
                    Trace("  -> foreign injected, pass");
                    return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                }

                if (msg == WM_MOUSEWHEEL)
                {
                    int delta = (short)((ms.mouseData >> 16) & 0xFFFF);

                    if (!_inverted) return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                    if (delta == 0) return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);

                    if (_blockOnly)
                    {
                        Trace("blockOnly: swallowed " + delta);
                        return (IntPtr)1;
                    }

                    // NOTE: a WH_MOUSE_LL hook cannot rewrite the event. The system hands the
                    // original input to the target after the hook returns, so editing
                    // MSLLHOOKSTRUCT has no visible effect (verified against the MS docs:
                    // "the context switches back to the application that generated the event").
                    // The only way to change the direction is to swallow the original event and
                    // re-send a reversed one from a worker thread.
                    // IMPORTANT: never call SendInput from inside a low-level hook - the callback
                    // runs on the input-processing thread and injecting from there can deadlock
                    // the whole input pipeline. Queue it instead.
                    // Safety valve: if the worker cannot keep up, stop swallowing so the wheel
                    // never dies completely (worst case it keeps the original direction).
                    if (_pending.Count >= 8)
                    {
                        Trace("queue full, letting original through");
                        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                    }
                    _pending.Enqueue(-delta);
                    _wheelSignal.Set();
                    Trace("queued inverted " + (-delta));
                    return (IntPtr)1; // swallow the original direction
                }

                if (msg == WM_XBUTTONDOWN || msg == WM_XBUTTONUP)
                {
                    uint xb = (uint)((ms.mouseData >> 16) & 0xFFFF);
                    bool isTrigger = (_cfg.TriggerButton == 0 && xb == XBUTTON1)
                                  || (_cfg.TriggerButton == 1 && xb == XBUTTON2);
                    if (isTrigger)
                    {
                        Trace("side button " + xb + " msg=" + msg);
                        if (_cfg.ComboCount <= 1)
                        {
                            if (msg == WM_XBUTTONDOWN) RequestToggle("side");
                            if (_cfg.Swallow) return (IntPtr)1;
                        }
                        else if (msg == WM_XBUTTONDOWN && CountCombo())
                        {
                            RequestToggle("side-combo");
                        }
                        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                    }
                    return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                }

                if (msg == WM_MBUTTONDOWN || msg == WM_MBUTTONUP)
                {
                    if (_cfg.TriggerButton == 2)
                    {
                        Trace("middle button msg=" + msg);
                        if (_cfg.ComboCount <= 1)
                        {
                            if (msg == WM_MBUTTONDOWN) RequestToggle("middle");
                            if (_cfg.Swallow) return (IntPtr)1;
                        }
                        else if (msg == WM_MBUTTONDOWN && CountCombo())
                        {
                            RequestToggle("middle-combo");
                        }
                        // combo mode never swallows: middle-click keeps working as usual
                        return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                    }
                    return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
                }

                return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
            }
            catch (Exception ex)
            {
                Log.Write("hook exception: " + ex.Message);
                return CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
            }
        }

        // ------------------------------------------------------------ trigger helpers
        private int _comboCount;
        private long _lastComboTicks;
        private volatile bool _toggleRequested;

        /// <summary>Counts trigger presses inside the combo window. True when the combo completed.</summary>
        private bool CountCombo()
        {
            long now = DateTime.UtcNow.Ticks;
            long window = (long)Math.Max(150, _cfg.ComboWindowMs) * TimeSpan.TicksPerMillisecond;
            if (now - _lastComboTicks > window) _comboCount = 0;
            _comboCount++;
            _lastComboTicks = now;
            Trace("combo " + _comboCount + "/" + _cfg.ComboCount);
            if (_comboCount >= Math.Max(1, _cfg.ComboCount))
            {
                _comboCount = 0;
                return true;
            }
            return false;
        }

        /// <summary>
        /// Never run UI work (tray icon, OSD window) on the input thread: just flag it and let
        /// the UI timer do the actual toggle.
        /// </summary>
        private void RequestToggle(string reason)
        {
            _toggleRequested = true;
            Trace("toggle requested (" + reason + ")");
        }

        private static bool InjectWheel(int delta)
        {            INPUT input = new INPUT();
            input.type = 0; // INPUT_MOUSE
            input.mi.dx = 0;
            input.mi.dy = 0;
            input.mi.mouseData = unchecked((uint)delta);
            input.mi.dwFlags = MOUSEEVENTF_WHEEL;
            input.mi.time = 0;
            input.mi.dwExtraInfo = Marker;

            int size = Marshal.SizeOf(typeof(INPUT));
            uint sent = SendInput(1, ref input, size);
            if (sent != 1)
            {
                Log.Write("SendInput failed: " + Marshal.GetLastWin32Error() + " size=" + size);
                return false;
            }
            return true;
        }

        // ------------------------------------------------------------ state
        private void Toggle()
        {
            try
            {
                _inverted = !_inverted;
                _cfg.Inverted = _inverted;
                _cfg.Save();
                UpdateUi(true);
                if (_cfg.Beep) MessageBeep(0xFFFFFFFFu);
            }
            catch (Exception ex)
            {
                Log.Write("toggle failed: " + ex);
            }
        }

        private void UpdateUi(bool notify)
        {
            Icon icon = _inverted ? _iconInverted : _iconNormal;
            _tray.Icon = icon;
            string dirWord = _inverted ? "反向" : "正常";
            string hint = string.IsNullOrEmpty(_hotkeyLabel) ? "" : "（点侧键或 " + _hotkeyLabel + " 切换）";
            _tray.Text = "滚轮方向：" + dirWord + hint;

            if (_headerItem != null)
            {
                _headerItem.Text = _inverted
                    ? "当前：反向（向上滚动 = 页面向下）"
                    : "当前：正常（向上滚动 = 页面上移）";
            }

            if (notify)
            {
                ShowOsd(_inverted ? "已切换 · 反向" : "已切换 · 正常", _inverted);
            }
        }

        private void ShowOsd(string text, bool inverted)
        {
            try
            {
                if (_osd == null) _osd = new OsdForm();
                _osd.ShowText(text, inverted);
            }
            catch (Exception ex)
            {
                Log.Write("osd failed: " + ex.Message);
            }
        }

        // ------------------------------------------------------------ menu
        private void BuildMenu()
        {
            _menu.Items.Clear();

            _headerItem = new ToolStripMenuItem("当前：正常");
            _headerItem.Enabled = false;
            _menu.Items.Add(_headerItem);

            _toggleItem = new ToolStripMenuItem("立即切换方向");
            _toggleItem.Click += delegate { Toggle(); };
            _menu.Items.Add(_toggleItem);

            _menu.Items.Add(new ToolStripSeparator());

            ToolStripMenuItem triggerMenu = new ToolStripMenuItem("触发按键");
            _triggerItems = new ToolStripMenuItem[3];
            string[] names = new string[] { "侧键1（后退键）", "侧键2（前进键）", "中键（滚轮键）" };
            for (int i = 0; i < 3; i++)
            {
                int idx = i;
                ToolStripMenuItem item = new ToolStripMenuItem(names[i]);
                item.Click += delegate
                {
                    _cfg.TriggerButton = idx;
                    _cfg.Save();
                    RefreshMenuState();
                    Log.Write("trigger changed to " + idx);
                };
                _triggerItems[i] = item;
                triggerMenu.DropDownItems.Add(item);
            }
            _menu.Items.Add(triggerMenu);

            ToolStripMenuItem comboMenu = new ToolStripMenuItem("触发方式");
            _comboItems = new ToolStripMenuItem[4];
            string[] comboNames = new string[]
            {
                "按一下即切换",
                "连按两下切换",
                "连按三下切换（不易误触）",
                "连按四下切换"
            };
            for (int i = 0; i < comboNames.Length; i++)
            {
                int count = i + 1;
                ToolStripMenuItem item = new ToolStripMenuItem(comboNames[i]);
                item.Click += delegate
                {
                    _cfg.ComboCount = count;
                    if (count > 1 && _cfg.TriggerButton == 2)
                    {
                        // combo mode no longer needs to swallow: middle-click keeps working
                        Log.Write("combo mode " + count + " with middle button");
                    }
                    _cfg.Save();
                    RefreshMenuState();
                };
                _comboItems[i] = item;
                comboMenu.DropDownItems.Add(item);
            }
            _menu.Items.Add(comboMenu);

            _swallowItem = new ToolStripMenuItem("触发键不再传给其它程序");
            _swallowItem.Click += delegate
            {
                _cfg.Swallow = !_cfg.Swallow;
                _cfg.Save();
                RefreshMenuState();
            };
            _menu.Items.Add(_swallowItem);

            _beepItem = new ToolStripMenuItem("切换时播放提示音");
            _beepItem.Click += delegate
            {
                _cfg.Beep = !_cfg.Beep;
                _cfg.Save();
                RefreshMenuState();
            };
            _menu.Items.Add(_beepItem);

            _menu.Items.Add(new ToolStripSeparator());

            _autostartItem = new ToolStripMenuItem("开机自动启动");
            _autostartItem.Click += delegate
            {
                SetAutoStart(!IsAutoStart());
                RefreshMenuState();
            };
            _menu.Items.Add(_autostartItem);

            ToolStripMenuItem aboutItem = new ToolStripMenuItem("使用说明");
            aboutItem.Click += delegate { ShowHelp(); };
            _menu.Items.Add(aboutItem);

            _menu.Items.Add(new ToolStripSeparator());

            ToolStripMenuItem exitItem = new ToolStripMenuItem("退出");
            exitItem.Click += delegate { ExitThread(); };
            _menu.Items.Add(exitItem);

            _menu.Opening += delegate { RefreshMenuState(); };
            RefreshMenuState();
        }

        private void RefreshMenuState()
        {
            if (_triggerItems != null)
            {
                for (int i = 0; i < _triggerItems.Length; i++)
                {
                    _triggerItems[i].Checked = (_cfg.TriggerButton == i);
                }
            }
            if (_comboItems != null)
            {
                for (int i = 0; i < _comboItems.Length; i++)
                {
                    _comboItems[i].Checked = (_cfg.ComboCount == i + 1);
                }
            }
            if (_swallowItem != null) _swallowItem.Checked = _cfg.Swallow;
            if (_beepItem != null) _beepItem.Checked = _cfg.Beep;
            if (_autostartItem != null) _autostartItem.Checked = IsAutoStart();
        }

        private void ShowHelp()
        {
            MessageBox.Show(
                "1) 点一下鼠标侧键1 或侧键2（在托盘菜单「触发按键」里选），即可切换滚轮正向/反向。\n" +
                "2) 等价的键盘快捷键：默认 Ctrl+Alt+W；若被其它软件占用，会自动换成\n" +
                "   Ctrl+Alt+Shift+W 或 Ctrl+Shift+W，以托盘菜单里显示的为准。\n" +
                "3) 托盘图标颜色：绿色 = 正常方向，橙色 = 反向。\n\n" +
                "说明与限制：\n" +
                "· 反转方式是拦截滚轮消息后注入相反方向的滚轮事件，对绝大多数程序有效。\n" +
                "· 个别以管理员权限运行的程序（如某些安装器、游戏）会收不到注入事件，滚轮方向不受影响。\n" +
                "· 少数用 Raw Input 读滚轮的程序（部分游戏）不经过这里，方向不会反转。\n" +
                "· 触摸板双指滚动、横向滚动（Shift+滚轮 / 左右滚）不反转。\n\n" +
                "设置保存在程序目录下的 WheelFlip.ini。",
                "WheelFlip 使用说明", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        // ------------------------------------------------------------ autostart
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RunValue = "WheelFlip";

        private static bool IsAutoStart()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey, false))
                {
                    if (key == null) return false;
                    object v = key.GetValue(RunValue);
                    return v != null;
                }
            }
            catch
            {
                return false;
            }
        }

        private static void SetAutoStart(bool enable)
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey, true))
                {
                    if (key == null) return;
                    if (enable)
                    {
                        string cmd = Environment.GetEnvironmentVariable("WHEELFLIP_AUTOSTART_CMD");
                        if (string.IsNullOrEmpty(cmd)) cmd = "\"" + Application.ExecutablePath + "\"";
                        key.SetValue(RunValue, cmd);
                    }
                    else if (key.GetValue(RunValue) != null) key.DeleteValue(RunValue, false);
                }
            }
            catch (Exception ex)
            {
                Log.Write("autostart failed: " + ex.Message);
                MessageBox.Show("写入开机自启动失败：" + ex.Message, "WheelFlip",
                    MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        // ------------------------------------------------------------ icon
        private static Icon MakeIcon(bool inverted)
        {
            const int s = 32;
            using (Bitmap bmp = new Bitmap(s, s))
            {
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.Clear(Color.Transparent);

                    Color body = inverted ? Color.FromArgb(214, 92, 40) : Color.FromArgb(46, 150, 78);
                    using (Brush b = new SolidBrush(body))
                    {
                        g.FillEllipse(b, 1, 1, s - 3, s - 3);
                    }
                    using (Pen p = new Pen(Color.FromArgb(70, 0, 0, 0), 1f))
                    {
                        g.DrawEllipse(p, 1, 1, s - 3, s - 3);
                    }

                    using (Brush w = new SolidBrush(Color.White))
                    {
                        g.FillPolygon(w, new Point[] { new Point(10, 13), new Point(16, 6), new Point(22, 13) });
                        g.FillRectangle(w, 13, 11, 6, 6);
                        g.FillPolygon(w, new Point[] { new Point(10, 19), new Point(16, 26), new Point(22, 19) });
                        g.FillRectangle(w, 13, 15, 6, 6);
                    }
                }

                IntPtr h = bmp.GetHicon();
                try
                {
                    using (Icon tmp = Icon.FromHandle(h))
                    {
                        return (Icon)tmp.Clone();
                    }
                }
                finally
                {
                    DestroyIcon(h);
                }
            }
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool DestroyIcon(IntPtr hIcon);

        // ------------------------------------------------------------ lifecycle
        protected override void ExitThreadCore()
        {
            Dispose();
            base.ExitThreadCore();
        }

        protected override void Dispose(bool disposing)
        {
            if (_disposed)
            {
                base.Dispose(disposing);
                return;
            }
            _disposed = true;

            try
            {
                if (_hook != IntPtr.Zero)
                {
                    UnhookWindowsHookEx(_hook);
                    _hook = IntPtr.Zero;
                }
            }
            catch { }

            try
            {
                if (_hotkeyWindow != null && _hotkeyWindow.Handle != IntPtr.Zero)
                {
                    UnregisterHotKey(_hotkeyWindow.Handle, _hotkeyId);
                    _hotkeyWindow.DestroyHandle();
                }
            }
            catch { }

            try
            {
                if (_tray != null)
                {
                    _tray.Visible = false;
                    _tray.Dispose();
                }
            }
            catch { }

            try { _wheelSignal.Set(); } catch { }
            try
            {
                if (_osd != null)
                {
                    _osd.Close();
                    _osd.Dispose();
                    _osd = null;
                }
            }
            catch { }
            Log.Write("stopped");
            base.Dispose(disposing);
        }
    }

    /// <summary>
    /// Small always-on-top toast shown near the cursor when the direction is toggled.
    /// It never takes focus and never appears in the taskbar.
    /// </summary>
    internal sealed class OsdForm : Form
    {
        private const int WS_EX_NOACTIVATE = 0x08000000;
        private const int WS_EX_TOOLWINDOW = 0x00000080;

        private readonly System.Windows.Forms.Timer _hold = new System.Windows.Forms.Timer();
        private readonly System.Windows.Forms.Timer _fade = new System.Windows.Forms.Timer();
        private readonly Label _text = new Label();
        private double _opacity = 0.94;

        public OsdForm()
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            TopMost = true;
            StartPosition = FormStartPosition.Manual;
            Size = new Size(196, 60);
            BackColor = Color.FromArgb(26, 26, 28);
            DoubleBuffered = true;

            _text.Dock = DockStyle.Fill;
            _text.TextAlign = ContentAlignment.MiddleCenter;
            _text.ForeColor = Color.White;
            _text.BackColor = Color.Transparent;
            try { _text.Font = new Font("Microsoft YaHei UI", 12.5f, FontStyle.Bold); }
            catch { _text.Font = new Font(FontFamily.GenericSansSerif, 12f, FontStyle.Bold); }
            Controls.Add(_text);

            _hold.Interval = 700;
            _hold.Tick += delegate { _hold.Stop(); _fade.Start(); };

            _fade.Interval = 30;
            _fade.Tick += delegate
            {
                _opacity -= 0.09;
                if (_opacity <= 0.06)
                {
                    _fade.Stop();
                    Hide();
                }
                else
                {
                    Opacity = _opacity;
                }
            };
        }

        protected override bool ShowWithoutActivation
        {
            get { return true; }
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW;
                return cp;
            }
        }

        public void ShowText(string text, bool inverted)
        {
            _hold.Stop();
            _fade.Stop();

            _opacity = 0.94;
            Opacity = _opacity;
            _text.Text = text;
            _text.ForeColor = Color.White;
            BackColor = inverted ? Color.FromArgb(120, 44, 16) : Color.FromArgb(18, 64, 36);
            ApplyRoundedRegion();

            Rectangle wa = Screen.FromPoint(Cursor.Position).WorkingArea;
            int x = Cursor.Position.X + 18;
            int y = Cursor.Position.Y + 18;
            if (x + Width > wa.Right) x = wa.Right - Width - 8;
            if (y + Height > wa.Bottom) y = wa.Bottom - Height - 8;
            if (x < wa.Left) x = wa.Left + 8;
            if (y < wa.Top) y = wa.Top + 8;
            Location = new Point(x, y);

            if (!Visible) Show();
            BringToFront();
            _hold.Start();
        }

        private void ApplyRoundedRegion()
        {
            using (GraphicsPath path = new GraphicsPath())
            {
                int r = 14;
                path.AddArc(0, 0, r, r, 180, 90);
                path.AddArc(Width - r, 0, r, r, 270, 90);
                path.AddArc(Width - r, Height - r, r, r, 0, 90);
                path.AddArc(0, Height - r, r, r, 90, 90);
                path.CloseAllFigures();
                Region old = Region;
                Region = new Region(path);
                if (old != null) old.Dispose();
            }
        }
    }
}


'@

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