# MeetBar - Teams/Outlook day-at-a-glance bar (PowerShell + WPF, no installs).
#
# A slim, draggable, always-on-top dock spanning the full width of the monitor
# it sits on. Meetings are read live from the classic Outlook desktop app on
# this PC (the same calendar Teams uses). Nothing is sent anywhere.
#
#   Drag                 move the bar (drop on any monitor, it snaps to its width)
#   Drag bottom edge     change the height
#   Double-click meeting open it in Outlook
#   Double-click free    create a new meeting at that time
#   Mouse wheel          look at tomorrow / other days
#   Join pill            appears on a live or imminent Teams meeting
#   Right-click          menu, including Settings and Mode (docked / overlay)
#   Tray icon            menu that still works when click-through is on
#
# Everything adjustable lives in Settings (right-click the bar) and is saved
# to meetbar_settings.json next to this file.

$AppVersion   = '2.8.0'
$BlockMinutes = 30
$BlockInset   = 4      # space above and below the pills
$BlockGap     = 2      # space between pills
$BlockRadius  = 4
$MinBarHeight = 24
$MaxBarHeight = 160
$BarOpacity   = 0.96
$IdleOpacity  = 0.40   # bar opacity while dimmed (cursor away)
$PastShrink   = 0.55   # width of past time relative to future time when CompressPast is on
$PastLightenBase = 0.60   # past slots: lighter shade of the same colour...
$ColorWarn    = '#ff6600'
$ColorJoin    = '#5b5fc7'
$ColorOtherDay = '#0078d4'   # date block when another day is shown
$FocusPattern = '^Focus time'
$TeamsPropNames = @(
    'http://schemas.microsoft.com/mapi/string/{00020329-0000-0000-C000-000000000046}/SkypeTeamsMeetingUrl',
    'http://schemas.microsoft.com/mapi/string/{00020329-0000-0000-C000-000000000046}/OnlineMeetingExternalLink'
)
$TeamsLinkPattern = 'https://teams\.microsoft\.com/(?:l/meetup-join|meet)/[^\s<>"]+'

$ScriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$SettingsFile = Join-Path $ScriptDir 'meetbar_settings.json'
$ErrorLog     = Join-Path $ScriptDir 'meetbar_error.log'
$IconFile     = Join-Path $ScriptDir 'meetbar.ico'
$DockLog      = Join-Path $ScriptDir 'meetbar_dock.log'

try {

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# Only one MeetBar per Windows user. The mutex lives as long as this process.
$createdNew = $false
$script:InstanceMutex = New-Object System.Threading.Mutex($true, 'Local\MeetBar.SingleInstance', [ref]$createdNew)
if (-not $createdNew) {
    [void][System.Windows.Forms.MessageBox]::Show('MeetBar is already running. Look for its bar above the taskbar or its icon in the tray.', 'MeetBar', 'OK', 'Information')
    exit
}

# ----------------------------- NATIVE HELPERS -------------------------------
$script:NativeOk = $false
$script:DpiMode  = 'unknown'
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class MeetBarNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);

    // Top edge of the taskbar sitting on the bottom of the monitor (l,t,r,b), or b if none.
    // Read straight from the taskbar window, because the appbar query can place a strip
    // underneath a taskbar on a monitor whose scaling differs from the main one.
    public static int TaskbarTop(int l, int t, int r, int b) {
        int top = b;
        string[] names = new string[] { "Shell_TrayWnd", "Shell_SecondaryTrayWnd" };
        foreach (string n in names) {
            IntPtr h = IntPtr.Zero;
            while ((h = FindWindowEx(IntPtr.Zero, h, n, null)) != IntPtr.Zero) {
                if (!IsWindowVisible(h)) continue;
                RECT rc;
                if (!GetWindowRect(h, out rc)) continue;
                int cx = (rc.Left + rc.Right) / 2, cy = (rc.Top + rc.Bottom) / 2;
                if (cx < l || cx >= r || cy < t || cy >= b) continue;
                if (rc.Bottom < b - 4) continue;                 // not on the bottom edge
                if (rc.Right - rc.Left < (r - l) / 2) continue;  // a side taskbar, not a bottom one
                if (rc.Top < top) top = rc.Top;
            }
        }
        return top;
    }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr h, uint a);
    [DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);

    [StructLayout(LayoutKind.Sequential)]
    public struct APPBARDATA {
        public uint cbSize; public IntPtr hWnd; public uint uCallbackMessage;
        public uint uEdge; public RECT rc; public IntPtr lParam;
    }
    [DllImport("shell32.dll")] public static extern IntPtr SHAppBarMessage(uint msg, ref APPBARDATA d);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint RegisterWindowMessage(string s);
    // ---- taskbar pinning: tell Windows how to relaunch this window (MeetBar.exe, not PowerShell)
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PROPERTYKEY { public Guid fmtid; public uint pid; }
    [StructLayout(LayoutKind.Sequential)]
    struct PROPVARIANT { public ushort vt; public ushort r1; public ushort r2; public ushort r3; public IntPtr p; public IntPtr p2; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        [PreserveSig] int GetCount(out uint c);
        [PreserveSig] int GetAt(uint i, out PROPERTYKEY k);
        [PreserveSig] int GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
        [PreserveSig] int SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
        [PreserveSig] int Commit();
    }
    [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, out IPropertyStore ps);
    static void SetStr(IPropertyStore ps, uint pid, string val) {
        PROPERTYKEY k = new PROPERTYKEY();
        k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        k.pid = pid;
        PROPVARIANT v = new PROPVARIANT();
        v.vt = 31;                                   // VT_LPWSTR
        v.p = Marshal.StringToCoTaskMemUni(val);
        ps.SetValue(ref k, ref v);
        Marshal.FreeCoTaskMem(v.p);
    }
    public static bool SetRelaunch(IntPtr hwnd, string id, string command, string iconPath, string name) {
        try {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore ps;
            if (SHGetPropertyStoreForWindow(hwnd, ref iid, out ps) != 0 || ps == null) return false;
            SetStr(ps, 5, id);                       // AppUserModel.ID
            SetStr(ps, 2, command);                  // RelaunchCommand
            SetStr(ps, 3, iconPath);                 // RelaunchIconResource
            SetStr(ps, 4, name);                     // RelaunchDisplayNameResource
            ps.Commit();
            return true;
        } catch { return false; }
    }

    static bool docked = false;
    static RECT lastRc;
    static bool haveLast = false;

    // Reserve a strip of the screen edge (1 = top, 3 = bottom) like the taskbar does.
    // l,t,r,b = the monitor; height = strip height in pixels. Returns the strip granted.
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
    [StructLayout(LayoutKind.Sequential)]
    struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MONITORINFO mi);

    // The appbar API and the taskbar work in real (physical) pixels, but this process may be
    // seeing scaled ones on a monitor with display scaling. These calls therefore run with the
    // calling thread switched to per-monitor awareness, then put it back.
    static IntPtr EnterPhys() { try { return SetThreadDpiAwarenessContext(new IntPtr(-4)); } catch { return IntPtr.Zero; } }
    static void LeavePhys(IntPtr old) { if (old != IntPtr.Zero) { try { SetThreadDpiAwarenessContext(old); } catch { } } }

    // Physical numbers for the monitor containing the point (vx, vy) as this process sees it:
    // { left, top, right, bottom, dpi, taskbarTop }. Null if unavailable.
    public static int[] PhysInfo(int vx, int vy) {
        IntPtr old = IntPtr.Zero;
        try {
            PT p; p.x = vx; p.y = vy;
            IntPtr hm = MonitorFromPoint(p, 2);
            old = EnterPhys();
            MONITORINFO mi = new MONITORINFO();
            mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            if (!GetMonitorInfo(hm, ref mi)) return null;
            uint dx = 96, dy = 96;
            GetDpiForMonitor(hm, 0, out dx, out dy);
            int tb = TaskbarTop(mi.rcMonitor.Left, mi.rcMonitor.Top, mi.rcMonitor.Right, mi.rcMonitor.Bottom);
            return new int[] { mi.rcMonitor.Left, mi.rcMonitor.Top, mi.rcMonitor.Right, mi.rcMonitor.Bottom, (int)dx, tb };
        } catch { return null; }
        finally { LeavePhys(old); }
    }

    public static RECT Dock(IntPtr h, int edge, int l, int t, int r, int b, int height) {
        IntPtr o = EnterPhys();
        try { return DockCore(h, edge, l, t, r, b, height); } finally { LeavePhys(o); }
    }
    static RECT DockCore(IntPtr h, int edge, int l, int t, int r, int b, int height) {
        APPBARDATA d = new APPBARDATA();
        d.cbSize = (uint)Marshal.SizeOf(typeof(APPBARDATA));
        d.hWnd = h;
        if (!docked) {
            d.uCallbackMessage = RegisterWindowMessage("MeetBarAppBarMessage");
            SHAppBarMessage(0, ref d);          // ABM_NEW
            docked = true;
        }
        d.uEdge = (uint)edge;
        d.rc.Left = l; d.rc.Right = r; d.rc.Top = t; d.rc.Bottom = b;
        if (edge == 1) d.rc.Bottom = t + height; else d.rc.Top = b - height;
        SHAppBarMessage(2, ref d);              // ABM_QUERYPOS
        if (edge == 1) d.rc.Bottom = d.rc.Top + height; else d.rc.Top = d.rc.Bottom - height;
        SHAppBarMessage(3, ref d);              // ABM_SETPOS
        lastRc = d.rc;
        haveLast = true;
        return d.rc;
    }

    // True when Windows would now place the bar somewhere other than where it was last set,
    // for example because another docked bar (such as the PowerToys Dock) appeared or moved.
    // Only asks; changes nothing.
    public static bool NeedsRedock(IntPtr h, int edge, int l, int t, int r, int b, int height) {
        IntPtr o = EnterPhys();
        try { return NeedsRedockCore(h, edge, l, t, r, b, height); } finally { LeavePhys(o); }
    }
    static bool NeedsRedockCore(IntPtr h, int edge, int l, int t, int r, int b, int height) {
        if (!docked || !haveLast) return false;
        APPBARDATA d = new APPBARDATA();
        d.cbSize = (uint)Marshal.SizeOf(typeof(APPBARDATA));
        d.hWnd = h;
        d.uEdge = (uint)edge;
        d.rc.Left = l; d.rc.Right = r; d.rc.Top = t; d.rc.Bottom = b;
        if (edge == 1) d.rc.Bottom = t + height; else d.rc.Top = b - height;
        SHAppBarMessage(2, ref d);              // ABM_QUERYPOS
        if (edge == 1) d.rc.Bottom = d.rc.Top + height; else d.rc.Top = d.rc.Bottom - height;
        return d.rc.Left != lastRc.Left || d.rc.Top != lastRc.Top || d.rc.Right != lastRc.Right || d.rc.Bottom != lastRc.Bottom;
    }
    public static RECT LastRect() { return lastRc; }
    public static void Undock(IntPtr h) {
        if (!docked) return;
        APPBARDATA d = new APPBARDATA();
        d.cbSize = (uint)Marshal.SizeOf(typeof(APPBARDATA));
        d.hWnd = h;
        SHAppBarMessage(1, ref d);              // ABM_REMOVE
        docked = false;
        haveLast = false;
    }

    // ---- DPI: everything is positioned in physical pixels, per monitor ----
    [StructLayout(LayoutKind.Sequential)]
    public struct PT { public int x, y; }
    [DllImport("user32.dll")] static extern IntPtr SetProcessDpiAwarenessContext(IntPtr c);
    [DllImport("user32.dll")] static extern IntPtr GetThreadDpiAwarenessContext();
    [DllImport("user32.dll")] static extern bool AreDpiAwarenessContextsEqual(IntPtr a, IntPtr b);
    [DllImport("shcore.dll")] static extern int SetProcessDpiAwareness(int v);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(PT pt, uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr hmon, int type, out uint dx, out uint dy);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);

    static string Awareness() {
        try {
            IntPtr cur = GetThreadDpiAwarenessContext();
            if (AreDpiAwarenessContextsEqual(cur, new IntPtr(-4))) return "PerMonitorV2";
            if (AreDpiAwarenessContextsEqual(cur, new IntPtr(-3))) return "PerMonitor";
            if (AreDpiAwarenessContextsEqual(cur, new IntPtr(-2))) return "System";
            return "Unaware";
        } catch { return "Unknown"; }
    }
    // Must run before any window exists. Returns the awareness actually in effect.
    public static string EnablePerMonitorDpi() {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        string a = Awareness();
        if (a == "PerMonitorV2") return a;
        try { SetProcessDpiAwareness(2); } catch { }
        return Awareness();
    }
    // Display scale (1.0 = 96 dpi) of the monitor containing the physical point, or 0 if unknown.
    public static double ScaleAt(int x, int y) {
        try {
            PT p; p.x = x; p.y = y;
            IntPtr m = MonitorFromPoint(p, 2);
            uint dx, dy;
            if (GetDpiForMonitor(m, 0, out dx, out dy) == 0 && dx > 0) return dx / 96.0;
        } catch { }
        return 0;
    }
    public static RECT GetRect(IntPtr h) { RECT r; GetWindowRect(h, out r); return r; }
    public static void Place(IntPtr h, int x, int y, int w, int ht) { SetWindowPos(h, IntPtr.Zero, x, y, w, ht, 0x0014); }
    public static void MoveTo(IntPtr h, int x, int y) { SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, 0x0015); }

    [DllImport("user32.dll")] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);
    // True while the lock screen (or another secure desktop) is showing.
    public static bool IsLocked() {
        IntPtr d = OpenInputDesktop(0, false, 0x0100);
        if (d == IntPtr.Zero) return true;
        CloseDesktop(d);
        return false;
    }

    delegate bool EnumProc(IntPtr h, IntPtr lp);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lp);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int val, int size);

    // True when the top-most real window on the monitor (l,t,r,b) is a full-screen one,
    // wherever the keyboard focus is (the monitor can be a different one from the active app).
    // Windows are visited from the front. Small windows, minimised and cloaked ones (other
    // virtual desktops), click-through overlays and the desktop/taskbar are skipped; the first
    // window that covers most of the monitor decides.
    public static bool FullScreenOnMonitor(int l, int t, int r, int b, IntPtr self) {
        bool result = false;
        bool decided = false;
        IntPtr fg = GetForegroundWindow();
        EnumWindows(delegate(IntPtr h, IntPtr lp) {
            if (decided) return false;
            if (h == self || !IsWindowVisible(h) || IsIconic(h)) return true;
            int cloaked = 0;
            try { DwmGetWindowAttribute(h, 14, out cloaked, 4); } catch { }
            if (cloaked != 0) return true;
            StringBuilder sb = new StringBuilder(128);
            GetClassName(h, sb, 128);
            string c = sb.ToString();
            if (c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd") return true;
            int ex = GetWindowLong(h, -20);
            if ((ex & 0x20) != 0 || (ex & 0x08000000) != 0) return true;   // click-through / no-activate overlays
            RECT rc;
            if (!GetWindowRect(h, out rc)) return true;
            long ix = Math.Max(0, Math.Min(rc.Right, r) - Math.Max(rc.Left, l));
            long iy = Math.Max(0, Math.Min(rc.Bottom, b) - Math.Max(rc.Top, t));
            if (ix * iy * 2 < (long)(r - l) * (b - t)) return true;        // small, or on another monitor
            decided = true;
            bool covers = rc.Left <= l && rc.Top <= t && rc.Right >= r && rc.Bottom >= b;
            bool exact = Math.Abs(rc.Left - l) <= 1 && Math.Abs(rc.Top - t) <= 1 && Math.Abs(rc.Right - r) <= 1 && Math.Abs(rc.Bottom - b) <= 1;
            int st = GetWindowLong(h, -16);
            bool caption = (st & 0xC00000) == 0xC00000;
            // A maximised normal window has a caption and spills a few pixels past the monitor;
            // full-screen video and games match the monitor exactly or have no caption.
            if (h == fg) result = covers; else result = exact || (covers && !caption);
            return false;
        }, IntPtr.Zero);
        return result;
    }

    // True when another app's window covers the whole monitor (l,t,r,b).
    public static bool IsFullScreenForeground(int l, int t, int r, int b, IntPtr self) {
        IntPtr fg = GetForegroundWindow();
        if (fg == IntPtr.Zero || fg == self) return false;
        StringBuilder sb = new StringBuilder(128);
        GetClassName(fg, sb, 128);
        string c = sb.ToString();
        if (c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd") return false;
        RECT rc;
        if (!GetWindowRect(fg, out rc)) return false;
        return rc.Left <= l && rc.Top <= t && rc.Right >= r && rc.Bottom >= b;
    }
}
"@
    $script:NativeOk = $true
    # Give the bar its own taskbar identity so it is not shown as PowerShell.
    [void][MeetBarNative]::SetCurrentProcessExplicitAppUserModelID('MeetBar.Overlay')
    # Per-monitor DPI awareness, set before any window exists, so each monitor's
    # real scaling (100%, 125%, 150%...) is detected automatically.
    $script:DpiMode = [MeetBarNative]::EnablePerMonitorDpi()
} catch { }

# Fallback scale, only used if the native helpers are unavailable.
$Scale = 1.0
try {
    $Scale = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width / [System.Windows.SystemParameters]::PrimaryScreenWidth
} catch { }
if (-not $Scale -or $Scale -le 0) { $Scale = 1.0 }

# ----------------------------- SETTINGS -------------------------------------
$S = @{
    LeftPx = -1; TopPx = -1; BarHeight = 40.0
    StartHour = 11; EndHour = 22
    AlertMinutes = 3
    RefreshSeconds = 60
    ShowNames = $true
    ShowFocus = $true
    DimWhenIdle = $true
    ShowTimeInLabel = $false   # time before the meeting name on the bar
    CompressPast = $false      # shrink past time, widen current and future time
    HoverExpand = $false       # widen a meeting smoothly while hovered (not with CompressPast)
    HoverPopup = $false        # list a clash block in a pop-up while hovered
    PopupActiveOnly = $false   # pop-up: leave out meetings that are already over
    SlowWhenHidden = $true     # slow down while the PC is locked or a full-screen app hides the bar
    Theme = 'Windows'          # Windows | Accent | HighContrast | Nord | Sunset
    NowGlow = $false           # soft steady glow around the now line
    NowPulse = $false          # pulse the now line only while a meeting is about to start
    PulseMinutes = 10          # ...starting this many minutes before the meeting
    SmoothNow = $false         # the now line glides to its new place instead of jumping
    FridayMode = $false        # "Weekend loading" pill on Friday afternoons
    FreeStreak = $false        # cheer message inside the first 3 free blocks when a long free stretch begins
    BalanceConfetti = $true    # small confetti along the free edge of the bar when a balance/cheer message appears
    MoodMessages = $false      # balance mode: pick from a pool of lines instead of one fixed line
    BalanceAutoClose = $false  # balance message hides itself after BalanceSeconds (else only the X closes it)
    BalanceSeconds = 30
    FridayAutoClose = $false   # Friday mode: hide the 'Weekend loading' pill by itself after FridaySeconds (a click always hides it)
    FridaySeconds = 60
    ConfettiSeconds = 3        # how long the end-of-Friday confetti lasts (a click stops it)
    Countdown = 'off'          # next-meeting countdown: off | bar | tray | both
    SoundPing = $false         # soft chime one minute before a meeting
    Time24Hour = $true     # false = 12-hour clock with AM/PM
    BalanceMode = $false   # outside the start/end hours, show a message instead of the slots
    IdleSeconds = 5
    HideFullScreen = $true
    HideFromCapture = $false
    ClickThrough = $false
    Docked = $true
    DockEdge = 'bottom'
    ColorFree       = '#2ecc71'
    ColorAccepted   = '#e74c3c'
    ColorTentative  = '#f1c40f'
    ColorNoResponse = '#e67e22'
    ColorOof        = '#9b59b6'
    ColorFocus      = '#3498db'
    PastFade        = 0.55   # ...then faded toward the bar background by this much
}

function Save-Settings {
    try { $S | ConvertTo-Json | Set-Content -Path $SettingsFile -Encoding ASCII } catch { }
}

function Load-Settings {
    if (Test-Path $SettingsFile) {
        try {
            $o = Get-Content $SettingsFile -Raw | ConvertFrom-Json
            foreach ($k in @($S.Keys)) {
                $p = $o.PSObject.Properties[$k]
                if ($null -ne $p -and $null -ne $p.Value) {
                    try { $S[$k] = [Convert]::ChangeType($p.Value, $S[$k].GetType()) } catch { }
                }
            }
        } catch { }
    }
    if ($S.StartHour -lt 0 -or $S.EndHour -gt 24 -or $S.EndHour -le $S.StartHour) { $S.StartHour = 11; $S.EndHour = 22 }
    $S.BarHeight = [Math]::Max($MinBarHeight, [Math]::Min($S.BarHeight, $MaxBarHeight))
    if ($S.RefreshSeconds -lt 15) { $S.RefreshSeconds = 15 }
    if ($S.CompressPast -and $S.HoverExpand) { $S.HoverExpand = $false }   # only one of the two
    if (@('Windows', 'Accent', 'HighContrast', 'Nord', 'Sunset') -notcontains [string]$S.Theme) { $S.Theme = 'Windows' }
    if (@('off', 'bar', 'tray', 'both') -notcontains [string]$S.Countdown) { $S.Countdown = 'off' }
    if ($S.PulseMinutes -lt 1 -or $S.PulseMinutes -gt 60) { $S.PulseMinutes = 10 }
    if ($S.BalanceSeconds -lt 3 -or $S.BalanceSeconds -gt 600) { $S.BalanceSeconds = 30 }
    if ($S.FridaySeconds -lt 3 -or $S.FridaySeconds -gt 3600) { $S.FridaySeconds = 60 }
    if ($S.ConfettiSeconds -lt 1 -or $S.ConfettiSeconds -gt 30) { $S.ConfettiSeconds = 3 }
}
Load-Settings

# ----------------------------- STATE ----------------------------------------
$script:Events      = @()
$script:LoadError   = $null
$script:Outlook     = $null
$script:LastLoad    = [DateTime]::MinValue
$script:DayOffset   = 0
$script:OffsetSetAt = Get-Date
$script:JoinCache   = @{}
$script:Notified    = @{}
$script:Toasts      = New-Object System.Collections.ArrayList
$script:Hwnd        = [IntPtr]::Zero
$script:HiddenFs    = $false
$script:Ui          = @{}
$script:DockDrag    = $false
$script:Dimmed      = $false
$script:LastNear    = Get-Date
$script:StartRecovered = $false
$script:ResizeScale = 1.0
$script:Bg = '#202020'; $script:Fg = '#ffffff'; $script:Edge = '#3a3a3a'
$script:BalanceState = ''; $script:BalanceDismissed = $false; $script:MoodSeed = 0; $script:BalanceShownAt = Get-Date; $script:BalanceShownFor = ''
$script:PopupCluster = -1
$script:Locked = $false; $script:WasSlow = $false; $script:LastTick = Get-Date
$script:Pinged = @{}; $script:ConfettiDay = [DateTime]::MinValue
$script:FridayDay = [DateTime]::MinValue; $script:FridayShownAt = $null; $script:FridayDismissed = $false
$script:ConfettiLayer = $null
$script:EdgePending = $false; $script:StreakKey = ''; $script:StreakStart = [DateTime]::MinValue; $script:StreakEnd = [DateTime]::MinValue; $script:StreakNoteN = 0
$script:EdgeWin = @{}; $script:CheerPick = @{}
$script:LastNowX = $null; $script:LastNowDay = 0; $script:JoinRight = 100.0
$script:Pal = @{}
$script:HoverIdx = -1; $script:HoverKey = ''; $script:PopupOver = $false; $script:Pop = $null
$script:AnimRecs = New-Object System.Collections.ArrayList
$script:WarpOff = @(0.0, 1.0); $script:WarpFrac = @(0.0, 1.0); $script:BarW = 100.0
$script:ViewStart = [DateTime]::Today; $script:ViewTotal = 1.0; $script:ViewWidth = 1.0; $script:ViewLeft = 0.0
$script:ResizeStartY = 0; $script:ResizeStartH = 40.0

# ----------------------------- COLOUR HELPERS -------------------------------
function New-Brush([string]$hex) {
    return [System.Windows.Media.BrushConverter]::new().ConvertFromString($hex)
}

function Get-LightColor([string]$hex) {
    $h  = $hex.TrimStart('#')
    $bg = $script:Bg.TrimStart('#')
    $out = '#'
    for ($i = 0; $i -lt 3; $i++) {
        $c = [Convert]::ToInt32($h.Substring($i * 2, 2), 16)
        $b = [Convert]::ToInt32($bg.Substring($i * 2, 2), 16)
        $l = $c + (255 - $c) * $PastLightenBase
        $v = [int][Math]::Round($l + ($b - $l) * $S.PastFade)
        $out += '{0:x2}' -f $v
    }
    return $out
}

function Get-TextColor([string]$hex) {
    $h = $hex.TrimStart('#')
    $r = [Convert]::ToInt32($h.Substring(0, 2), 16)
    $g = [Convert]::ToInt32($h.Substring(2, 2), 16)
    $b = [Convert]::ToInt32($h.Substring(4, 2), 16)
    if ((0.299 * $r + 0.587 * $g + 0.114 * $b) -gt 150) { return '#111111' }
    return '#ffffff'
}

function New-Fill([string]$hex, [double]$x0, [double]$x1, [double]$nowX) {
    # Lighter shade for the part that is already in the past.
    if ($nowX -ge $x1) { return (New-Brush (Get-LightColor $hex)) }
    if ($nowX -le $x0) { return (New-Brush $hex) }
    $f  = ($nowX - $x0) / ($x1 - $x0)
    $cl = [System.Windows.Media.ColorConverter]::ConvertFromString((Get-LightColor $hex))
    $cf = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $g  = New-Object System.Windows.Media.LinearGradientBrush
    $g.StartPoint = [System.Windows.Point]::new(0, 0)
    $g.EndPoint   = [System.Windows.Point]::new(1, 0)
    $g.GradientStops.Add([System.Windows.Media.GradientStop]::new($cl, 0.0))
    $g.GradientStops.Add([System.Windows.Media.GradientStop]::new($cl, $f))
    $g.GradientStops.Add([System.Windows.Media.GradientStop]::new($cf, $f))
    $g.GradientStops.Add([System.Windows.Media.GradientStop]::new($cf, 1.0))
    return $g
}

function Get-KindColor([string]$kind) {
    switch ($kind) {
        'accepted'   { return (Get-Pal 'ColorAccepted') }
        'tentative'  { return (Get-Pal 'ColorTentative') }
        'noresponse' { return (Get-Pal 'ColorNoResponse') }
        'oof'        { return (Get-Pal 'ColorOof') }
        'focus'      { return (Get-Pal 'ColorFocus') }
    }
    return (Get-Pal 'ColorFree')
}

function Get-KindLabel([string]$kind) {
    switch ($kind) {
        'accepted'   { return 'accepted' }
        'tentative'  { return 'tentative' }
        'noresponse' { return 'not responded' }
        'oof'        { return 'out of office' }
        'focus'      { return 'focus time' }
    }
    return ''
}

$script:ThemeKeys  = @('Windows', 'Accent', 'HighContrast', 'Nord', 'Sunset')
$script:ThemeNames = @('Windows light/dark (default)', 'Windows accent colour', 'High contrast', 'Nord', 'Sunset')

function Get-Pal([string]$key) {
    # A colour from the active theme, or the user's own colour when the theme has none.
    if ($script:Pal.ContainsKey($key)) { return [string]$script:Pal[$key] }
    return [string]$S[$key]
}

function Get-AccentColor {
    try {
        $p = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\DWM' -ErrorAction Stop
        $u = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$p.AccentColor), 0)
        $r = $u -band 255
        $g = ($u -shr 8) -band 255
        $bl = ($u -shr 16) -band 255
        return ('#{0:x2}{1:x2}{2:x2}' -f $r, $g, $bl)
    } catch { return $null }
}

function Update-Theme {
    # Follow the Windows light/dark setting used by the taskbar, then apply the chosen theme on top.
    $light = $false
    try {
        $p = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop
        $light = ($p.SystemUsesLightTheme -ne 0)
    } catch { }
    if ($light) { $script:Bg = '#f3f3f3'; $script:Fg = '#1a1a1a'; $script:Edge = '#d0d0d0' }
    else        { $script:Bg = '#202020'; $script:Fg = '#ffffff'; $script:Edge = '#3a3a3a' }

    $script:Pal = @{}
    $script:ColorJoin = '#5b5fc7'
    $script:ColorOtherDay = '#0078d4'
    switch ([string]$S.Theme) {
        'Accent' {
            $ac = Get-AccentColor
            if ($ac) { $script:Pal['ColorFocus'] = $ac; $script:ColorJoin = $ac; $script:ColorOtherDay = $ac }
        }
        'HighContrast' {
            $script:Bg = '#000000'; $script:Fg = '#ffffff'; $script:Edge = '#ffffff'
            $script:Pal['ColorFree'] = '#00e676'; $script:Pal['ColorAccepted'] = '#ff1744'
            $script:Pal['ColorTentative'] = '#ffff00'; $script:Pal['ColorNoResponse'] = '#ff9100'
            $script:Pal['ColorOof'] = '#d500f9'; $script:Pal['ColorFocus'] = '#00b0ff'
            $script:ColorJoin = '#0000ff'
        }
        'Nord' {
            $script:Bg = '#2e3440'; $script:Fg = '#eceff4'; $script:Edge = '#4c566a'
            $script:Pal['ColorFree'] = '#a3be8c'; $script:Pal['ColorAccepted'] = '#bf616a'
            $script:Pal['ColorTentative'] = '#ebcb8b'; $script:Pal['ColorNoResponse'] = '#d08770'
            $script:Pal['ColorOof'] = '#b48ead'; $script:Pal['ColorFocus'] = '#81a1c1'
            $script:ColorJoin = '#5e81ac'; $script:ColorOtherDay = '#5e81ac'
        }
        'Sunset' {
            $script:Bg = '#2a1a2e'; $script:Fg = '#fff1e6'; $script:Edge = '#523458'
            $script:Pal['ColorFree'] = '#06d6a0'; $script:Pal['ColorAccepted'] = '#ef476f'
            $script:Pal['ColorTentative'] = '#ffd166'; $script:Pal['ColorNoResponse'] = '#ff9f68'
            $script:Pal['ColorOof'] = '#b388eb'; $script:Pal['ColorFocus'] = '#4cc9f0'
            $script:ColorJoin = '#f78c6b'; $script:ColorOtherDay = '#e4572e'
        }
    }
}

# ----------------------------- OUTLOOK --------------------------------------
function Update-Events {
    # Outlook sometimes drops the connection (restart, sleep, busy). Reconnect and retry once.
    Read-Events
    if ($script:LoadError) {
        Start-Sleep -Milliseconds 800
        Read-Events
    }
    if ($script:LoadError) {
        # Try again soon rather than waiting a whole refresh period.
        $script:LastLoad = (Get-Date).AddSeconds(10 - $S.RefreshSeconds)
    }
    # Keep the hovered meeting hovered across a refresh (the list was rebuilt).
    if ($script:HoverIdx -ge 0) {
        $newIdx = -1
        for ($q = 0; $q -lt $script:Events.Count; $q++) { if ($script:Events[$q].Key -eq $script:HoverKey) { $newIdx = $q; break } }
        $script:HoverIdx = $newIdx
    }
}

function Read-Events {
    $script:LastLoad = Get-Date
    try {
        if ($null -eq $script:Outlook) {
            $script:Outlook = New-Object -ComObject Outlook.Application
        }
        $ns    = $script:Outlook.GetNamespace('MAPI')
        $items = $ns.GetDefaultFolder(9).Items      # 9 = default Calendar folder
        $items.Sort('[Start]')
        $items.IncludeRecurrences = $true

        $dayStart = [DateTime]::Today.AddDays($script:DayOffset)
        $dayEnd   = $dayStart.AddDays(1)
        $filter   = "[Start] < '" + $dayEnd.ToString('g') + "' AND [End] > '" + $dayStart.ToString('g') + "'"

        $list  = @()
        $count = 0
        foreach ($a in $items.Restrict($filter)) {
            $count++
            if ($count -gt 200) { break }
            if ($a.AllDayEvent) { continue }
            if ($a.MeetingStatus -eq 5 -or $a.MeetingStatus -eq 7) { continue }   # cancelled

            # ResponseStatus: 0 none, 1 organizer, 2 tentative, 3 accepted, 4 declined, 5 not responded
            # BusyStatus:     0 free, 1 tentative, 2 busy, 3 out of office, 4 working elsewhere
            $rs      = [int]$a.ResponseStatus
            $busy    = [int]$a.BusyStatus
            $subject = [string]$a.Subject
            $kind    = $null
            if ($rs -eq 4) { continue }
            if (($rs -eq 0 -or $rs -eq 1) -and $subject -match $FocusPattern) {
                if (-not $S.ShowFocus) { continue }
                $kind = 'focus'
            }
            elseif ($busy -eq 3)             { $kind = 'oof' }
            elseif ($rs -eq 3 -or $rs -eq 1) { $kind = 'accepted' }
            elseif ($rs -eq 2)               { $kind = 'tentative' }
            elseif ($rs -eq 5)               { $kind = 'noresponse' }
            else {
                if     ($busy -eq 0) { continue }
                elseif ($busy -eq 1) { $kind = 'tentative' }
                else                 { $kind = 'accepted' }
            }

            $st = [DateTime]$a.Start
            $en = [DateTime]$a.End
            if ($en -le $st) { continue }

            $list += [pscustomobject]@{
                Subject = $subject
                Start   = $st
                End     = $en
                Kind    = $kind
                Item    = $a
                Key     = ($subject + '|' + $st.ToString('s'))
                Lane    = 0
                Lanes   = 1
                Cluster = -1
                JoinUrl = $null
            }
        }
        $script:Events    = @($list | Sort-Object Start, End)
        $script:LoadError = $null
    }
    catch {
        $script:Outlook   = $null     # reconnect on the next attempt
        $script:LoadError = "Could not read Outlook: " + $_.Exception.Message
    }
}

function Get-JoinUrl($ev) {
    # Looks for a Teams link in the meeting; result is remembered per meeting.
    if ($script:JoinCache.ContainsKey($ev.Key)) { return $script:JoinCache[$ev.Key] }
    $url = $null
    try {
        # First the stored meeting properties: reading these does not make Outlook show its
        # security prompt. Only if they hold no link, fall back to the location and the body text.
        try {
            $pa = $ev.Item.PropertyAccessor
            foreach ($pn in $TeamsPropNames) {
                try {
                    $pv = [string]$pa.GetProperty($pn)
                    if ($pv -match $TeamsLinkPattern) { $url = $Matches[0]; break }
                } catch { }
            }
        } catch { }
        if (-not $url) {
            $loc = [string]$ev.Item.Location
            if ($loc -match $TeamsLinkPattern) { $url = $Matches[0] }
            else {
                $body = [string]$ev.Item.Body
                if ($body -match $TeamsLinkPattern) { $url = $Matches[0] }
            }
        }
    } catch { }
    $script:JoinCache[$ev.Key] = $url
    return $url
}

function Open-Join([string]$url) {
    if (-not $url -or $url -notmatch '^https://teams\.microsoft\.com/') { return }
    try {
        if ($url -match '^https://teams\.microsoft\.com(/l/meetup-join/.+)$') {
            try { Start-Process ('msteams:' + $Matches[1]); return } catch { }
        }
        Start-Process $url
    } catch { }
}

function Open-Meeting([int]$idx) {
    if ($idx -lt 0 -or $idx -ge $script:Events.Count) { return }
    try {
        $item = $script:Events[$idx].Item
        $item.Display()
        try { $item.GetInspector.Activate() } catch { }
    }
    catch {
        $script:LoadError = "Could not open the meeting: " + $_.Exception.Message
        Draw-Bar
    }
}

function New-MeetingAt([double]$x) {
    if ($script:ViewWidth -le 1) { return }
    $x = $x - $script:ViewLeft
    if ($x -lt 0) { return }
    $secs = Frac-ToOff ($x / $script:ViewWidth)
    $slot = [Math]::Floor($secs / ($BlockMinutes * 60))
    $t    = $script:ViewStart.AddMinutes($slot * $BlockMinutes)
    try {
        if ($null -eq $script:Outlook) { $script:Outlook = New-Object -ComObject Outlook.Application }
        $a = $script:Outlook.CreateItem(1)    # 1 = appointment
        $a.Start = $t
        $a.Duration = $BlockMinutes
        $a.MeetingStatus = 1                  # make it a meeting so attendees can be added
        $a.Display()
        try { $a.GetInspector.Activate() } catch { }
    }
    catch {
        $script:LoadError = "Could not create a meeting: " + $_.Exception.Message
        Draw-Bar
    }
}

# ----------------------------- WINDOW ---------------------------------------
$window = New-Object System.Windows.Window
$window.Title              = 'MeetBar'
$window.WindowStyle        = 'None'
$window.AllowsTransparency = $true
$window.ResizeMode         = 'NoResize'
$window.Topmost            = $true
$window.ShowInTaskbar      = $false   # no taskbar button, not listed in Alt+Tab
$window.Opacity            = $BarOpacity
$window.Height             = $S.BarHeight
$window.WindowStartupLocation = 'Manual'
$window.FontFamily         = New-Object System.Windows.Media.FontFamily('Segoe UI Variable Text, Segoe UI')

$script:WpfIcon = $null
if (Test-Path $IconFile) {
    try {
        $dec = New-Object System.Windows.Media.Imaging.IconBitmapDecoder((New-Object System.Uri($IconFile)), 'None', 'OnLoad')
        $script:WpfIcon = ($dec.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1)
        $window.Icon = $script:WpfIcon
    } catch { }
}

$grid   = New-Object System.Windows.Controls.Grid
$canvas = New-Object System.Windows.Controls.Canvas
$frame  = New-Object System.Windows.Controls.Border
$frame.BorderThickness  = New-Object System.Windows.Thickness(0, 1, 0, 1)
$frame.IsHitTestVisible = $false

# Invisible strip along the bottom edge: drag it to change the bar height.
$grip = New-Object System.Windows.Shapes.Rectangle
$grip.Height = 5
$grip.VerticalAlignment = 'Bottom'
$grip.Fill   = [System.Windows.Media.Brushes]::Transparent
$grip.Cursor = [System.Windows.Input.Cursors]::SizeNS

[void]$grid.Children.Add($canvas)
[void]$grid.Children.Add($frame)
[void]$grid.Children.Add($grip)
$window.Content = $grid

# ----- Geometry: physical pixels throughout; scale is read per monitor -----
function Get-ScaleAt([int]$x, [int]$y) {
    if ($script:NativeOk) {
        try { $v = [MeetBarNative]::ScaleAt($x, $y); if ($v -gt 0.5) { return $v } } catch { }
    }
    return $Scale
}

function Get-BarRectPx {
    # The bar's current rectangle in physical pixels: left, top, right, bottom.
    if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        try {
            $r = [MeetBarNative]::GetRect($script:Hwnd)
            return @([int]$r.Left, [int]$r.Top, [int]$r.Right, [int]$r.Bottom)
        } catch { }
    }
    $pw = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    return @([int]$pw.Left, [int]$pw.Top, [int]$pw.Right, [int]($pw.Top + $S.BarHeight * $Scale))
}

function Get-BarScreen {
    $r  = Get-BarRectPx
    $pt = New-Object System.Drawing.Point(([int](($r[0] + $r[2]) / 2)), ([int](($r[1] + $r[3]) / 2)))
    return [System.Windows.Forms.Screen]::FromPoint($pt)
}

$script:Want = $null
$script:ReTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ReTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$script:ReTimer.Add_Tick({
    $script:ReTimer.Stop()
    # Windows/WPF may resize the window when it lands on a monitor with different
    # scaling; put it back to exactly the rectangle that was asked for.
    if ($script:Want -and $script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        $r = Get-BarRectPx
        $w = $script:Want
        if ($r[0] -ne $w[0] -or $r[1] -ne $w[1] -or ($r[2] - $r[0]) -ne $w[2] -or ($r[3] - $r[1]) -ne $w[3]) {
            try { [MeetBarNative]::Place($script:Hwnd, $w[0], $w[1], $w[2], $w[3]) } catch { }
        }
    }
})

function Place-Bar([int]$x, [int]$y, [int]$wPx, [int]$hPx) {
    $script:Want = @($x, $y, $wPx, $hPx)
    if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        try { [MeetBarNative]::Place($script:Hwnd, $x, $y, $wPx, $hPx) } catch { }
        $script:ReTimer.Stop()
        $script:ReTimer.Start()
    } else {
        $window.Left   = $x / $Scale
        $window.Top    = $y / $Scale
        $window.Width  = $wPx / $Scale
        $window.Height = $hPx / $Scale
    }
}

function Get-StartPoint {
    # Where it was last, if that spot is still on a connected monitor. Otherwise
    # (first run, or the spot is gone) it is "recovered" and docks above the taskbar.
    $pw = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $x = [int]$pw.Left
    $y = [int]$pw.Top
    $ok = $false
    if ($S.LeftPx -ne -1 -or $S.TopPx -ne -1) {
        $pt = New-Object System.Drawing.Point(([int]$S.LeftPx + 10), ([int]$S.TopPx + 5))
        foreach ($sc in [System.Windows.Forms.Screen]::AllScreens) {
            if ($sc.Bounds.Contains($pt)) { $x = [int]$S.LeftPx; $y = [int]$S.TopPx; $ok = $true; break }
        }
    }
    if (-not $ok) { $script:StartRecovered = $true }
    return @($x, $y)
}

$script:DockScreenName = ''
$script:DockFallback = $false
$script:LastVirt = $null
function Get-DockScreen {
    # The monitor the bar is docked to. Remembered by name, because while the window is
    # moving between monitors with different scaling its own rectangle is not reliable.
    if ($script:DockScreenName) {
        foreach ($sc in [System.Windows.Forms.Screen]::AllScreens) {
            if ($sc.DeviceName -eq $script:DockScreenName) { return $sc }
        }
    }
    return (Get-BarScreen)
}

function Dock-Bar([string]$edge, $scr) {
    # Docked mode: reserve the strip so other windows stop at the bar.
    # The bar only ever sits on the top or bottom edge of a monitor.
    # Windows wants real (physical) pixels for the reservation; the window itself is placed in
    # the pixels this process sees. On a scaled monitor the two differ by kx / ky.
    if ($null -eq $scr) { $scr = Get-DockScreen }
    $script:DockScreenName = [string]$scr.DeviceName
    $b = $scr.Bounds
    if ($edge -ne 'top' -and $edge -ne 'bottom') { $edge = [string]$S.DockEdge }
    if ($edge -ne 'top') { $edge = 'bottom' }
    $code = 3
    if ($edge -eq 'top') { $code = 1 }
    $script:DockFallback = $false

    $sv  = Get-ScaleAt ($b.Left + 1) ($b.Top + 1)
    $pxV = [int][Math]::Round($S.BarHeight * $sv)          # height in the pixels this process sees
    $pL = $b.Left; $pT = $b.Top; $pR = $b.Right; $pB = $b.Bottom; $dpi = [int][Math]::Round($sv * 96); $tbTop = $b.Bottom
    $pi = $null
    try { $pi = [MeetBarNative]::PhysInfo($b.Left + 1, $b.Top + 1) } catch { }
    if ($pi -and $pi.Length -ge 6 -and ($pi[2] - $pi[0]) -gt 0 -and ($pi[3] - $pi[1]) -gt 0) {
        $pL = $pi[0]; $pT = $pi[1]; $pR = $pi[2]; $pB = $pi[3]; $dpi = $pi[4]; $tbTop = $pi[5]
    }
    $kx = ($pR - $pL) / [double][Math]::Max($b.Width, 1)
    $ky = ($pB - $pT) / [double][Math]::Max($b.Height, 1)
    $px = [int][Math]::Round($S.BarHeight * $dpi / 96.0)    # physical height
    $limitBottom = $pB
    if ($edge -ne 'top') {
        if ($tbTop -ge ($pB - ($pB - $pT) * 0.25) -and $tbTop -le $pB) { $limitBottom = $tbTop }
    }
    $rc = [MeetBarNative]::Dock($script:Hwnd, $code, $pL, $pT, $pR, $limitBottom, $px)

    try {
        $wa0 = $scr.WorkingArea
        $line = (Get-Date).ToString('s') + ' dock ' + $edge + ' on ' + $scr.DeviceName + ' primary=' + $scr.Primary +
            ' seen=' + $b.Left + ',' + $b.Top + ',' + $b.Right + ',' + $b.Bottom +
            ' phys=' + $pL + ',' + $pT + ',' + $pR + ',' + $pB + ' k=' + [Math]::Round($kx, 3) + ',' + [Math]::Round($ky, 3) +
            ' work=' + $wa0.Left + ',' + $wa0.Top + ',' + $wa0.Right + ',' + $wa0.Bottom +
            ' dpi=' + $dpi + ' height=' + $px + ' taskbarTop=' + $limitBottom +
            ' got=' + $rc.Left + ',' + $rc.Top + ',' + $rc.Right + ',' + $rc.Bottom + ' awareness=' + $script:DpiMode
        if ((Test-Path $DockLog) -and (New-Object System.IO.FileInfo($DockLog)).Length -gt 60000) { Remove-Item $DockLog -Force }
        Add-Content -Path $DockLog -Value $line
    } catch { }

    # Sanity check, in physical pixels. Never use a strip that is the wrong height or off the monitor.
    $rw = $rc.Right - $rc.Left
    $rh = $rc.Bottom - $rc.Top
    $sane = ($rc.Left -ge ($pL - 2) -and $rc.Right -le ($pR + 2) -and
             $rc.Top -ge ($pT - 2) -and $rc.Bottom -le ($pB + 2) -and
             [Math]::Abs($rh - $px) -le 2 -and $rw -ge (($pR - $pL) * 0.5))
    if (-not $sane) {
        try {
            Add-Content -Path $ErrorLog -Value ((Get-Date).ToString('s') + ' dock fallback: monitor ' + $b.ToString() + ' wanted height ' + $px + ' got ' + $rc.Left + ',' + $rc.Top + ',' + $rc.Right + ',' + $rc.Bottom)
        } catch { }
        try { [MeetBarNative]::Undock($script:Hwnd) } catch { }
        $wa = $scr.WorkingArea
        if ($wa.Height -lt ($b.Height * 0.5)) { $wa = $b }
        if ($edge -eq 'top') { $top = $wa.Top } else { $top = $wa.Bottom - $pxV }
        $script:DockFallback = $true
        Place-Bar $b.Left $top $b.Width $pxV
        $S.DockEdge = $edge
        $S.LeftPx = [int]$b.Left
        $S.TopPx  = [int]$top
        Save-Settings
        return
    }
    # Back to the pixels this process uses for placing the window.
    $vL = [int][Math]::Round($b.Left + ($rc.Left - $pL) / $kx)
    $vT = [int][Math]::Round($b.Top  + ($rc.Top  - $pT) / $ky)
    $vW = [int][Math]::Round(($rc.Right  - $rc.Left) / $kx)
    $vH = [int][Math]::Round(($rc.Bottom - $rc.Top)  / $ky)
    $script:LastVirt = @($vL, $vT, ($vL + $vW), ($vT + $vH))
    Place-Bar $vL $vT $vW $vH
    $S.DockEdge = $edge
    $S.LeftPx = [int]$vL
    $S.TopPx  = [int]$vT
    Save-Settings
}

function Move-DockedTo($target) {
    # Moving a docked bar to another monitor: release the old strip, put the window on the
    # new monitor first (so Windows applies that monitor's scaling), then dock there, and
    # once more after things have settled.
    $edge = [string]$S.DockEdge
    try { [MeetBarNative]::Undock($script:Hwnd) } catch { }
    $b  = $target.Bounds
    $sc = Get-ScaleAt ($b.Left + 1) ($b.Top + 1)
    $hPx = [int][Math]::Round($S.BarHeight * $sc)
    if ($edge -eq 'top') { $y = $b.Top } else { $y = $b.Bottom - $hPx }
    Place-Bar $b.Left $y $b.Width $hPx
    Dock-Bar $edge $target
    Draw-Bar
    $script:SettleTimer.Stop()
    $script:SettleTimer.Start()
}

function Reset-Position {
    # Put the bar back: docked above the taskbar on the main monitor.
    $S.Docked = $true
    $S.DockEdge = 'bottom'
    $S.LeftPx = -1
    $S.TopPx  = -1
    $window.Topmost = $true
    if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        try { Move-DockedTo ([System.Windows.Forms.Screen]::PrimaryScreen) }
        catch {
            $S.Docked = $false
            try { [MeetBarNative]::Undock($script:Hwnd) } catch { }
            $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
            $sc = Get-ScaleAt ($wa.Left + 1) ($wa.Top + 1)
            $hPx = [int][Math]::Round($S.BarHeight * $sc)
            Place-Bar $wa.Left ($wa.Bottom - $hPx) $wa.Width $hPx
        }
    }
    Save-Settings
    Update-ModeChecks
    Draw-Bar
}

$script:SettleTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:SettleTimer.Interval = [TimeSpan]::FromMilliseconds(800)
$script:SettleTimer.Add_Tick({
    $script:SettleTimer.Stop()
    try { if ($S.Docked) { Move-ToScreen ([string]$S.DockEdge); Draw-Bar } } catch { }
})

function Apply-Mode {
    # Switch between docked (reserves screen space) and overlay (floats on top).
    if ($S.Docked -and $script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        $window.Topmost = $true     # stays visible even if the dock position is wrong
        Move-ToScreen ([string]$S.DockEdge)
    } else {
        if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) { try { [MeetBarNative]::Undock($script:Hwnd) } catch { } }
        $window.Topmost = $true
        $script:DockScreenName = ''
        Move-ToScreen ''
    }
    Update-ModeChecks
    Draw-Bar
}

function Move-ToScreen([string]$edge) {
    if ($S.Docked -and $script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        try { Dock-Bar $edge $null; return }
        catch {
            # Docking failed: give the space back and float instead, so the bar is never lost.
            try { [MeetBarNative]::Undock($script:Hwnd) } catch { }
            $S.Docked = $false
            $window.Topmost = $true
            $script:LoadError = "Docking failed, switched to overlay: " + $_.Exception.Message
        }
    }
    # Fit the bar to the full width of the monitor it is on.
    $wa  = (Get-BarScreen).WorkingArea
    $sc  = Get-ScaleAt ($wa.Left + 1) ($wa.Top + 1)
    $hPx = [int][Math]::Round($S.BarHeight * $sc)
    $r   = Get-BarRectPx
    if     ($edge -eq 'top')    { $y = $wa.Top }
    elseif ($edge -eq 'bottom') { $y = $wa.Bottom - $hPx }
    else   { $y = [Math]::Max($wa.Top, [Math]::Min($r[1], $wa.Bottom - $hPx)) }
    Place-Bar $wa.Left $y $wa.Width $hPx
    $S.LeftPx = [int]$wa.Left
    $S.TopPx  = [int]$y
    if ($script:Hwnd -ne [IntPtr]::Zero) { Save-Settings }
}

function Apply-Opacity {
    if ($script:HiddenFs)                           { $window.Opacity = 0 }
    elseif ($S.DimWhenIdle -and $script:Dimmed)     { $window.Opacity = $IdleOpacity }
    else                                            { $window.Opacity = $BarOpacity }
}

function Wake-Bar {
    $script:LastNear = Get-Date
    if ($script:Dimmed) { $script:Dimmed = $false; Apply-Opacity }
}

function Check-Idle {
    if ($script:Locked -or $script:HiddenFs) { return }
    # Dim the bar once the cursor has been away from it for IdleSeconds;
    # bring it back as soon as the cursor is on it or very close to it.
    if (-not $S.DimWhenIdle) { if ($script:Dimmed) { $script:Dimmed = $false; Apply-Opacity }; return }
    $near = $false
    try {
        $c  = [System.Windows.Forms.Cursor]::Position
        $r  = Get-BarRectPx
        $sc = Get-ScaleAt ([int]$r[0] + 1) ([int]$r[1] + 1)
        $m  = [int](24 * $sc)      # "very close": about 24 px around the bar
        if ($c.X -ge ($r[0] - $m) -and $c.X -le ($r[2] + $m) -and $c.Y -ge ($r[1] - $m) -and $c.Y -le ($r[3] + $m)) { $near = $true }
    } catch { }
    if ($window.ContextMenu -and $window.ContextMenu.IsOpen) { $near = $true }
    if ($near) { Wake-Bar }
    elseif (-not $script:Dimmed -and ((Get-Date) - $script:LastNear).TotalSeconds -ge $S.IdleSeconds) {
        $script:Dimmed = $true
        Apply-Opacity
    }
}

function Apply-WindowFlags {
    if (-not $script:NativeOk -or $script:Hwnd -eq [IntPtr]::Zero) { return }
    try {
        $ex = [MeetBarNative]::GetWindowLong($script:Hwnd, -20)
        $ex = ($ex -bor 0x80) -band (-bnot 0x40000)     # tool window: hidden from Alt+Tab
        if ($S.ClickThrough -or $script:HiddenFs) { $ex = $ex -bor 0x20 } else { $ex = $ex -band (-bnot 0x20) }
        [void][MeetBarNative]::SetWindowLong($script:Hwnd, -20, $ex)
        $aff = [uint32]0
        if ($S.HideFromCapture) { $aff = [uint32]0x11 }
        [void][MeetBarNative]::SetWindowDisplayAffinity($script:Hwnd, $aff)
    } catch { }
}

function Fmt-Time([DateTime]$t) {
    # 14:30 or 2:30 PM, depending on the Time24Hour setting.
    if ($S.Time24Hour) { return $t.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) }
    return $t.ToString('h:mm tt', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Fmt-HourShort([int]$h) {
    # The small hour number on the free-time blocks: 14, or 2 in 12-hour mode.
    if ($S.Time24Hour) { return [string]$h }
    $h12 = $h % 12
    if ($h12 -eq 0) { $h12 = 12 }
    return [string]$h12
}

function Fmt-Hour([int]$h) {
    # An hour of the day (0 to 24) as 14:00 or 2 PM.
    if ($S.Time24Hour) { return ('{0:00}:00' -f $h) }
    $hh = $h % 24
    $suffix = 'AM'
    if ($hh -ge 12) { $suffix = 'PM' }
    $h12 = $hh % 12
    if ($h12 -eq 0) { $h12 = 12 }
    return ('{0} {1}' -f $h12, $suffix)
}

function Fmt-TimeShort([DateTime]$t) {
    # As short as possible: 6PM, 6:30PM (12-hour) or 18:00 (24-hour).
    if ($S.Time24Hour) { return $t.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) }
    if ($t.Minute -eq 0) { return $t.ToString('%h', [System.Globalization.CultureInfo]::InvariantCulture) + $t.ToString('tt', [System.Globalization.CultureInfo]::InvariantCulture) }
    return $t.ToString('h:mm', [System.Globalization.CultureInfo]::InvariantCulture) + $t.ToString('tt', [System.Globalization.CultureInfo]::InvariantCulture)
}

# ---- Time to horizontal position. Normally linear; with "shrink past time" or a hovered
# ---- meeting, some stretches get more width than others (piecewise linear).
function Set-Warp($pieces) {
    $off = New-Object System.Collections.ArrayList
    $fr  = New-Object System.Collections.ArrayList
    [void]$off.Add(0.0); [void]$fr.Add(0.0)
    $cum = 0.0
    foreach ($pc in $pieces) {
        $len = [double]$pc[1] - [double]$pc[0]
        if ($len -le 0) { continue }
        $cum += $len * [double]$pc[2]
        [void]$off.Add([double]$pc[1]); [void]$fr.Add($cum)
    }
    if ($cum -le 0 -or $off.Count -lt 2) { $script:WarpOff = @(0.0, [double]$script:ViewTotal); $script:WarpFrac = @(0.0, 1.0); return }
    for ($q = 0; $q -lt $fr.Count; $q++) { $fr[$q] = [double]$fr[$q] / $cum }
    $script:WarpOff  = @($off)
    $script:WarpFrac = @($fr)
}

function Off-ToFrac([double]$o) {
    $tot = [double]$script:ViewTotal
    if ($o -le 0) { return $o / $tot }
    if ($o -ge $tot) { return 1.0 + ($o - $tot) / $tot }
    $n = $script:WarpOff.Count
    for ($q = 1; $q -lt $n; $q++) {
        if ($script:WarpOff[$q] -ge $o) {
            $d = $script:WarpOff[$q] - $script:WarpOff[$q - 1]
            if ($d -le 0) { return $script:WarpFrac[$q] }
            return $script:WarpFrac[$q - 1] + ($o - $script:WarpOff[$q - 1]) / $d * ($script:WarpFrac[$q] - $script:WarpFrac[$q - 1])
        }
    }
    return 1.0
}

function Frac-ToOff([double]$f) {
    $tot = [double]$script:ViewTotal
    if ($f -le 0) { return $f * $tot }
    if ($f -ge 1) { return $tot + ($f - 1.0) * $tot }
    $n = $script:WarpFrac.Count
    for ($q = 1; $q -lt $n; $q++) {
        if ($script:WarpFrac[$q] -ge $f) {
            $d = $script:WarpFrac[$q] - $script:WarpFrac[$q - 1]
            if ($d -le 0) { return $script:WarpOff[$q] }
            return $script:WarpOff[$q - 1] + ($f - $script:WarpFrac[$q - 1]) / $d * ($script:WarpOff[$q] - $script:WarpOff[$q - 1])
        }
    }
    return $tot
}

function TimeToXRaw([DateTime]$t) {
    # May lie outside the bar (for a time before or after the visible hours).
    return $script:ViewLeft + (Off-ToFrac (($t - $script:ViewStart).TotalSeconds)) * $script:ViewWidth
}

function TimeToX([DateTime]$t) {
    $o = [Math]::Max(0.0, [Math]::Min(($t - $script:ViewStart).TotalSeconds, [double]$script:ViewTotal))
    return $script:ViewLeft + (Off-ToFrac $o) * $script:ViewWidth
}

function Compute-Warp {
    $tot = [double]$script:ViewTotal
    $pieces = @(, @(0.0, $tot, 1.0))
    $hv = $script:HoverIdx
    if ($S.HoverExpand -and $hv -ge 0 -and $hv -lt $script:Events.Count) {
        $he = $script:Events[$hv]
        $o0 = [Math]::Max(0.0, ($he.Start - $script:ViewStart).TotalSeconds)
        $o1 = [Math]::Min($tot, ($he.End - $script:ViewStart).TotalSeconds)
        if (($o1 - $o0) -gt 60) {
            $frac = ($o1 - $o0) / $tot
            $hw = 2.4
            if ($frac -ge 0.9) { $hw = 1.0 }
            else {
                $cap = 0.45 * (1.0 - $frac) / ($frac * 0.55)    # never take more than ~45% of the bar
                if ($cap -lt $hw) { $hw = $cap }
            }
            if ($hw -lt 1.0) { $hw = 1.0 }
            $pieces = @()
            if ($o0 -gt 0) { $pieces += , @(0.0, $o0, 1.0) }
            $pieces += , @($o0, $o1, $hw)
            if ($o1 -lt $tot) { $pieces += , @($o1, $tot, 1.0) }
        }
    }
    elseif ($S.CompressPast -and $script:DayOffset -eq 0) {
        $no = ((Get-Date) - $script:ViewStart).TotalSeconds
        if ($no -gt 0 -and $no -lt $tot) { $pieces = @(@(0.0, $no, $PastShrink), @($no, $tot, 1.0)) }
    }
    Set-Warp $pieces
}

function Get-JoinX($ev, [double]$jw, [double]$nowX, [double]$prevEnd, [double]$barW) {
    # Keep the pill inside its own meeting. Normally it sits just right of the now line; when
    # the now line is close to the end of the meeting it moves to the left of the line instead,
    # so it never covers the next meeting.
    $mx0 = TimeToX $ev.Start
    $mx1 = TimeToX $ev.End
    if ($nowX -le $mx0) { $jx = $mx0 + 6 }
    else {
        $jx = $nowX + 6
        if (($jx + $jw) -gt ($mx1 - 2)) { $jx = $nowX - 6 - $jw }
    }
    $jx = [Math]::Max($jx, $mx0 + 2)
    $jx = [Math]::Max($jx, $prevEnd)
    $jx = [Math]::Min($jx, [Math]::Max($barW - $jw - 4, $script:ViewLeft + 2))
    return $jx
}

function Move-Anim($el, [double]$left, $width, $dur, $ease) {
    $cl = [System.Windows.Controls.Canvas]::GetLeft($el)
    if ([double]::IsNaN($cl)) { $cl = $left }
    $a = [System.Windows.Media.Animation.DoubleAnimation]::new($cl, $left, $dur)
    $a.EasingFunction = $ease
    $el.BeginAnimation([System.Windows.Controls.Canvas]::LeftProperty, $a)
    if ($null -ne $width) {
        $cw = $el.Width
        if ([double]::IsNaN($cw)) { $cw = [double]$width }
        $b = [System.Windows.Media.Animation.DoubleAnimation]::new($cw, [double]$width, $dur)
        $b.EasingFunction = $ease
        $el.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $b)
    }
}

function Animate-Layout {
    # Slide and stretch the existing blocks to the layout for the current hover, without redrawing.
    Compute-Warp
    $dur  = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(190))
    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $nowX = TimeToXRaw (Get-Date)
    $prevEnd = $script:ViewLeft + 2
    foreach ($r in $script:AnimRecs) {
        $el = $r.El
        if ($r.Kind -eq 'span') {
            $x0 = TimeToX $r.T0
            $x1 = TimeToX $r.T1
            $nw = [Math]::Max($x1 - $x0 - $BlockGap, $r.MinW)
            Move-Anim $el ($x0 + $BlockGap / 2) $nw $dur $ease
            if ($r.Lbl) { if ($nw -ge 46) { $r.Lbl.Visibility = 'Visible' } else { $r.Lbl.Visibility = 'Collapsed' } }
        }
        elseif ($r.Kind -eq 'now') {
            Move-Anim $el ($nowX - $r.Half) $null $dur $ease
        }
        elseif ($r.Kind -eq 'join') {
            $jx = Get-JoinX $r.Ev $r.Jw $nowX $prevEnd $script:JoinRight
            Move-Anim $el $jx $null $dur $ease
            $prevEnd = $jx + $r.Jw + 4
        }
    }
}

function Add-Pill([double]$x, [double]$y, [double]$w, [double]$h, $fill, [string]$tag, [string]$tip) {
    $b = New-Object System.Windows.Controls.Border
    $b.Width  = [Math]::Max($w, 1)
    $b.Height = [Math]::Max($h, 1)
    $rad = [Math]::Min($BlockRadius, $h / 2)
    $b.CornerRadius = New-Object System.Windows.CornerRadius($rad)
    $b.Background   = $fill
    if ($tag) { $b.Tag = $tag }
    if ($tip) { $b.ToolTip = $tip }
    [System.Windows.Controls.Canvas]::SetLeft($b, $x)
    [System.Windows.Controls.Canvas]::SetTop($b, $y)
    [void]$canvas.Children.Add($b)
    return $b
}

function New-Label([string]$text, [double]$size, [string]$color) {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text       = $text
    $t.FontSize   = $size
    $t.Foreground = New-Brush $color
    $t.IsHitTestVisible  = $false
    $t.VerticalAlignment = 'Center'
    $t.TextTrimming      = 'CharacterEllipsis'
    return $t
}

function New-DateBlock([DateTime]$day, [double]$blockH) {
    # Which day the bar shows. Sized to its text only, to save space.
    $isToday = ($script:DayOffset -eq 0)
    $db  = New-Object System.Windows.Controls.Border
    $db.Height = $blockH
    $db.Padding = New-Object System.Windows.Thickness(3, 0, 3, 0)
    $db.CornerRadius    = New-Object System.Windows.CornerRadius(2)
    $db.BorderThickness = New-Object System.Windows.Thickness(1)
    $dsp = New-Object System.Windows.Controls.StackPanel
    $dsp.Orientation = 'Horizontal'
    $dsp.VerticalAlignment = 'Center'
    $dsp.IsHitTestVisible  = $false
    $dfs = [Math]::Max(8, [Math]::Min(12, $blockH - 4))
    if ($isToday) {
        $db.Background  = New-Brush $script:Edge
        $db.BorderBrush = New-Brush $script:Fg
        $db.Tag     = 'date'
        $db.ToolTip = $day.ToString('D')
        $dl = New-Label ($day.ToString('dd') + '/' + $day.ToString('MM')) $dfs $script:Fg
        $dl.FontWeight = [System.Windows.FontWeights]::Bold
        [void]$dsp.Children.Add($dl)
    } else {
        $db.Background  = New-Brush $ColorOtherDay
        $db.BorderBrush = New-Brush '#ffffff'
        $db.Cursor  = [System.Windows.Input.Cursors]::Hand
        $db.Tag     = 'today'
        $db.ToolTip = 'Click here to return to current day calendar'
        # Return arrow (Segoe MDL2 "Back" glyph), then the day number.
        $dg = New-Label ([string][char]0xE72B) ([Math]::Max(8, $dfs - 1)) '#ffffff'
        $dg.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe MDL2 Assets')
        $dg.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
        $dl = New-Label ($day.ToString('dd')) $dfs '#ffffff'
        $dl.FontWeight = [System.Windows.FontWeights]::Bold
        [void]$dsp.Children.Add($dg)
        [void]$dsp.Children.Add($dl)
    }
    $db.Child = $dsp
    return $db
}

$script:BalanceTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:BalanceTimer.Add_Tick({ $script:BalanceTimer.Stop(); Draw-Bar })

function Get-BalanceConfettiSeconds {
    # The confetti lasts as long as the message (auto-hide time), at most 15 seconds.
    if ($S.BalanceAutoClose) { return [double][Math]::Min(15, [Math]::Max(2, $S.BalanceSeconds)) }
    return 10.0
}

function Get-BalanceState {
    # '' (normal), 'early' or 'late'. Closing the message hides it until the state changes.
    $st = ''
    # With confetti on, the very first message waits for the start-up timer, so both begin together.
    if ($S.BalanceMode -and ($script:EdgeArmed -or -not $S.BalanceConfetti)) {
        $n = Get-Date
        $d = [DateTime]::Today
        if ($n -lt $d.AddHours($S.StartHour)) { $st = 'early' }
        elseif ($n -ge $d.AddHours($S.EndHour)) { $st = 'late' }
    }
    if ($st -ne $script:BalanceState) { $script:BalanceState = $st; $script:BalanceDismissed = $false; $script:MoodSeed = Get-Random -Maximum 1000; $script:BalanceShownAt = Get-Date; if ($st -ne '') { $script:EdgePending = $true; $script:EdgeSecs = Get-BalanceConfettiSeconds } }
    if ($script:BalanceDismissed -or $script:DayOffset -ne 0 -or $st -eq '') { $script:BalanceShownFor = ''; return '' }
    # The auto-hide time counts from the moment the message is first really on screen.
    if ($script:BalanceShownFor -ne $st) { $script:BalanceShownFor = $st; $script:BalanceShownAt = Get-Date }
    if ($S.BalanceAutoClose -and ((Get-Date) - $script:BalanceShownAt).TotalSeconds -ge $S.BalanceSeconds) {
        $script:BalanceDismissed = $true; $script:BalanceShownFor = ''
        Stop-EdgeConfetti
        return ''
    }
    return $st
}

function Get-MoodMessage([string]$st) {
    # One line from a pool that fits the time of day. The pick changes only when the state changes,
    # so the text does not flicker at every redraw.
    $h = (Get-Date).Hour
    if ($st -eq 'early') {
        if ($h -lt 6) { $pool = @('Go back to sleep. Seriously.', 'Even the sun is not up yet', 'You are too early to work', 'The laptop can wait until daylight') }
        else          { $pool = @('You are too early to work', 'Coffee first, calendar later', 'The day has not started yet. Enjoy it.', 'Breakfast is a meeting you should not skip') }
    }
    else {
        if ($h -ge 21) { $pool = @('It is late. Log off.', 'Go to bed. The meetings will still be there tomorrow.', 'Nothing good happens in a calendar after nine', 'Sleep is a productivity tool') }
        else           { $pool = @('Been a long day! Time to go!', 'Go touch grass', 'The inbox will survive', 'Coffee break? Or just go home.', 'Your couch misses you') }
    }
    return [string]$pool[$script:MoodSeed % $pool.Count]
}

function Draw-Balance([string]$st, [double]$blockH) {
    if ($st -eq 'early') { $msg = 'You are too early to work'; $accent = (Get-Pal 'ColorFocus') }
    else { $msg = 'Been a long day! Time to go!'; $accent = (Get-Pal 'ColorNoResponse') }
    if ($S.MoodMessages) { $msg = Get-MoodMessage $st }
    $cw = [Math]::Max($blockH, 18)
    $w  = [Math]::Max($script:ViewWidth - $cw - 3, 10)
    $m = New-Object System.Windows.Controls.Border
    $m.Width = $w
    $m.Height = $blockH
    $m.CornerRadius    = New-Object System.Windows.CornerRadius(3)
    $m.BorderThickness = New-Object System.Windows.Thickness(1)
    $m.Background  = New-Brush $script:Edge
    $m.BorderBrush = New-Brush $accent
    $m.Tag = 'balance'
    $m.ToolTip = 'Work-life balance mode (turn it off in Settings)'
    $fs = [Math]::Max(9, [Math]::Min(18, $blockH - 8))
    $tb = New-Label $msg $fs $script:Fg
    $tb.FontWeight = [System.Windows.FontWeights]::SemiBold
    $tb.HorizontalAlignment = 'Center'
    $m.Child = $tb
    [System.Windows.Controls.Canvas]::SetLeft($m, $script:ViewLeft)
    [System.Windows.Controls.Canvas]::SetTop($m, $BlockInset)
    [void]$canvas.Children.Add($m)

    $c = New-Object System.Windows.Controls.Border
    $c.Width = $cw
    $c.Height = $blockH
    $c.CornerRadius = New-Object System.Windows.CornerRadius(3)
    $c.Background = New-Brush $script:Edge
    $c.BorderBrush = New-Brush $script:Fg
    $c.BorderThickness = New-Object System.Windows.Thickness(1)
    $c.Cursor = [System.Windows.Input.Cursors]::Hand
    $c.Tag = 'balance-close'
    $c.ToolTip = 'Close this message and show the calendar'
    $x = New-Label ([string][char]0xE711) ([Math]::Max(8, [Math]::Min(12, $blockH - 8))) $script:Fg
    $x.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe MDL2 Assets')
    $x.HorizontalAlignment = 'Center'
    $c.Child = $x
    [System.Windows.Controls.Canvas]::SetLeft($c, $script:ViewLeft + $w + 3)
    [System.Windows.Controls.Canvas]::SetTop($c, $BlockInset)
    [void]$canvas.Children.Add($c)
}

function New-InfoPill([string]$text, [string]$accent, [double]$frac, [double]$h, [string]$tip) {
    # A small label at the right end of the bar; frac >= 0 fills it like a progress bar.
    $b = New-Object System.Windows.Controls.Border
    $b.Height = $h
    $b.CornerRadius = New-Object System.Windows.CornerRadius(3)
    $b.BorderThickness = New-Object System.Windows.Thickness(1)
    $b.BorderBrush = New-Brush $accent
    $b.Background  = New-Brush $script:Edge
    $b.Tag = 'info'
    if ($tip) { $b.ToolTip = $tip }
    $lbl = New-Label $text ([Math]::Max(8, [Math]::Min(11, $h - 6))) $script:Fg
    $lbl.Margin = New-Object System.Windows.Thickness(6, 0, 6, 0)
    $lbl.TextTrimming = 'None'
    $lbl.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
    $tw = $lbl.DesiredSize.Width + 2
    $b.Width = $tw
    $grid = New-Object System.Windows.Controls.Grid
    if ($frac -ge 0) {
        $pf = New-Object System.Windows.Controls.Border
        $pf.Width = [Math]::Max(1.0, $tw * [Math]::Min($frac, 1.0))
        $pf.HorizontalAlignment = 'Left'
        $pf.CornerRadius = New-Object System.Windows.CornerRadius(2)
        $pf.Background = New-Brush $accent
        $pf.Opacity = 0.4
        $pf.IsHitTestVisible = $false
        [void]$grid.Children.Add($pf)
    }
    [void]$grid.Children.Add($lbl)
    $b.Child = $grid
    return $b
}

$script:FridayTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:FridayTimer.Add_Tick({ $script:FridayTimer.Stop(); Draw-Bar })

function Get-FridayPill([DateTime]$now, [DateTime]$day) {
    # "Weekend loading..." on Friday afternoons, from 12:00 to the end of the working day.
    if (-not $S.FridayMode -or $now.DayOfWeek -ne 'Friday') { return $null }
    $from = $day.AddHours(12)
    $to   = $day.AddHours($S.EndHour)
    if ($to -le $from -or $now -lt $from -or $now -ge $to) { return $null }
    if ($script:FridayDay -ne $day.Date) { $script:FridayDay = $day.Date; $script:FridayShownAt = $null; $script:FridayDismissed = $false }
    if ($script:FridayDismissed) { return $null }
    if ($null -eq $script:FridayShownAt) { $script:FridayShownAt = $now }
    if ($S.FridayAutoClose -and ($now - $script:FridayShownAt).TotalSeconds -ge $S.FridaySeconds) { $script:FridayDismissed = $true; return $null }
    if ($S.FridayAutoClose -and -not $script:FridayTimer.IsEnabled) {
        $script:FridayTimer.Interval = [TimeSpan]::FromSeconds([Math]::Max(0.5, $S.FridaySeconds - ($now - $script:FridayShownAt).TotalSeconds))
        $script:FridayTimer.Start()
    }
    $frac = ($now - $from).TotalSeconds / ($to - $from).TotalSeconds
    $pct  = [int][Math]::Min(99, [Math]::Floor($frac * 100))
    return @{ Text = ('Weekend loading... ' + $pct + '%'); Frac = $frac }
}

function Get-FreeGaps([DateTime]$now, [DateTime]$vs, [DateTime]$ve) {
    # Free stretches of 3 or more blocks inside the visible hours that are not over yet. A stretch
    # that is already running starts at the current time.
    $need = 3 * $BlockMinutes
    $out = @()
    $cur = $vs
    $evs = @($script:Events | Where-Object { $_.End -gt $vs -and $_.Start -lt $ve } | Sort-Object Start)
    $edges = @()
    foreach ($e in $evs) { $edges += ,@($e.Start, $e.End) }
    $edges += ,@($ve, $ve)
    foreach ($ed in $edges) {
        $gs = $cur
        if ($gs -lt $now) { $gs = $now }
        $ge = $ed[0]
        if (($ge - $gs).TotalMinutes -ge $need) { $out += @{ Start = $gs; End = $ge } }
        if ($ed[1] -gt $cur) { $cur = $ed[1] }
    }
    return $out
}

function Get-StreakBlocks([DateTime]$now, [DateTime]$ve) {
    # Number of free half-hour blocks ahead when a long free stretch has just begun (3 or more), else 0.
    if (-not $S.FreeStreak) { return 0 }
    $gapStart = [DateTime]::Today.AddHours($S.StartHour)
    $gapEnd   = $ve
    foreach ($evx in $script:Events) {
        if ($evx.Start -le $now -and $evx.End -gt $now) { return 0 }
        if ($evx.End -le $now -and $evx.End -gt $gapStart) { $gapStart = $evx.End }
        if ($evx.Start -gt $now -and $evx.Start -lt $gapEnd) { $gapEnd = $evx.Start }
    }
    if (($now - $gapStart).TotalMinutes -gt 15) { return 0 }
    $n = [int][Math]::Floor(($gapEnd - $now).TotalMinutes / $BlockMinutes)
    if ($n -ge 3) { $script:StreakStart = $gapStart; $script:StreakEnd = $gapEnd; return $n }
    return 0
}

function Get-NextMeeting([DateTime]$now) {
    # The next meeting that has not started yet (Focus time does not count), or null.
    $best = $null
    foreach ($evx in $script:Events) {
        if ($evx.Kind -eq 'focus' -or $evx.Start -le $now) { continue }
        if ($null -eq $best -or $evx.Start -lt $best.Start) { $best = $evx }
    }
    return $best
}

function Format-Countdown([double]$mins) {
    if ($mins -lt 1) { return 'under 1 min' }
    if ($mins -lt 60) { return ([string][int][Math]::Ceiling($mins) + ' min') }
    $hh = [int][Math]::Floor($mins / 60)
    $mm = [int][Math]::Round($mins - $hh * 60)
    if ($mm -ge 60) { $hh++; $mm = 0 }
    return ([string]$hh + 'h ' + ('{0:00}' -f $mm) + 'm')
}

function Update-TrayText {
    # The tray tooltip: version and DPI mode, or the countdown to the next meeting.
    if (-not $script:Tray) { return }
    try {
        $t = 'MeetBar ' + $AppVersion + ' (DPI: ' + $script:DpiMode + ')'
        if (($S.Countdown -eq 'tray' -or $S.Countdown -eq 'both') -and $script:DayOffset -eq 0) {
            $nm = Get-NextMeeting (Get-Date)
            if ($nm) {
                $subj = [string]$nm.Subject
                if ($subj.Length -gt 28) { $subj = $subj.Substring(0, 27) + '.' }
                $t = 'Next in ' + (Format-Countdown (($nm.Start - (Get-Date)).TotalMinutes)) + ': ' + $subj
            }
        }
        if ($t.Length -gt 63) { $t = $t.Substring(0, 63) }
        $script:Tray.Text = $t
    } catch { }
}

function Get-MinutesToNext([DateTime]$now) {
    $best = 999.0
    foreach ($evx in $script:Events) {
        if ($evx.Kind -eq 'focus') { continue }
        $m = ($evx.Start - $now).TotalMinutes
        if ($m -gt 0 -and $m -lt $best) { $best = $m }
    }
    return $best
}

function Apply-Glide($el, [double]$half, [double]$nowX) {
    # SmoothNow: slide the element from where the now line was last drawn to where it is now.
    if (-not $S.SmoothNow -or $null -eq $script:LastNowX -or $script:LastNowDay -ne $script:DayOffset) { return }
    $d = $nowX - [double]$script:LastNowX
    if ([Math]::Abs($d) -lt 0.5 -or [Math]::Abs($d) -gt 150) { return }
    $a = [System.Windows.Media.Animation.DoubleAnimation]::new(([double]$script:LastNowX - $half), ($nowX - $half), [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(1200)))
    $el.BeginAnimation([System.Windows.Controls.Canvas]::LeftProperty, $a)
}

function Stop-Confetti {
    try {
        $script:ConfettiTimer.Stop()
        if ($script:ConfettiLayer) { [void]$canvas.Children.Remove($script:ConfettiLayer) }
    } catch { }
    $script:ConfettiLayer = $null
}

$script:ConfettiTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ConfettiTimer.Add_Tick({ Stop-Confetti })

function Start-Confetti {
    # A burst of confetti across the bar (Friday mode, once, when the working day ends).
    # It lasts ConfettiSeconds; a click on the bar stops it. It lives in its own layer so the
    # regular redraws do not wipe it.
    try {
        Stop-Confetti
        $ms = [double]$S.ConfettiSeconds * 1000.0
        $cols = @('#e74c3c', '#f1c40f', '#2ecc71', '#3498db', '#9b59b6', '#e67e22')
        $rnd = New-Object System.Random
        $w = $window.ActualWidth
        $h = [double]$S.BarHeight
        $layer = New-Object System.Windows.Controls.Canvas
        $layer.IsHitTestVisible = $false
        $layer.Width = $w; $layer.Height = $h
        [System.Windows.Controls.Panel]::SetZIndex($layer, 9000)
        for ($i = 0; $i -lt 40; $i++) {
            $r = New-Object System.Windows.Shapes.Rectangle
            $r.Width = 5; $r.Height = 5
            $r.Fill = New-Brush $cols[$rnd.Next(0, $cols.Count)]
            $r.IsHitTestVisible = $false
            [System.Windows.Controls.Canvas]::SetLeft($r, $rnd.NextDouble() * $w)
            [System.Windows.Controls.Canvas]::SetTop($r, -6)
            $tt = New-Object System.Windows.Media.TranslateTransform
            $r.RenderTransform = $tt
            $dur = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms * (0.4 + 0.4 * $rnd.NextDouble())))
            $ay = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, ($h + 8), $dur)
            $ay.BeginTime = [TimeSpan]::FromMilliseconds($ms * 0.2 * $rnd.NextDouble())
            $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $ay)
            $ao = [System.Windows.Media.Animation.DoubleAnimation]::new(1.0, 0.0, $dur)
            $ao.BeginTime = $ay.BeginTime
            $r.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $ao)
            [void]$layer.Children.Add($r)
        }
        $script:ConfettiLayer = $layer
        [void]$canvas.Children.Add($layer)
        $script:ConfettiTimer.Interval = [TimeSpan]::FromMilliseconds($ms + 300)
        $script:ConfettiTimer.Start()
    } catch { }
}

function Play-Ping {
    # One short, soft chime. The Windows calendar sound if present, else the standard notification beep.
    try {
        $wav = Join-Path $env:WINDIR 'Media\Windows Notify Calendar.wav'
        if (Test-Path $wav) { $sp = New-Object System.Media.SoundPlayer($wav); $sp.Play() }
        else { [System.Media.SystemSounds]::Asterisk.Play() }
    } catch { }
}

function Log-Error([string]$where, $err) {
    try {
        if ((Test-Path $ErrorLog) -and (New-Object System.IO.FileInfo($ErrorLog)).Length -gt 100000) { return }
        Add-Content -Path $ErrorLog -Value ((Get-Date).ToString('s') + '  ' + $where + ': ' + $err.Exception.Message + "`r`n" + $err.ScriptStackTrace)
    } catch { }
}

function Draw-Bar {
    try { Draw-BarCore } catch { Log-Error 'Draw-Bar' $_ }
    if ($script:EdgePending) {
        $script:EdgePending = $false
        # Never during start-up and never inside the draw itself: a launch-time message waits for
        # the short start-up timer; later ones play from a short one-shot timer.
        if ($script:EdgeArmed) { $script:EdgeKick.Stop(); $script:EdgeKick.Start() } else { $script:EdgeDeferred = $true }
    }
}

$script:EdgeArmed = $false; $script:EdgeDeferred = $false; $script:EdgeSecs = 3.3
$script:EdgeArm = New-Object System.Windows.Threading.DispatcherTimer
$script:EdgeArm.Interval = [TimeSpan]::FromMilliseconds(2000)
$script:EdgeArm.Add_Tick({
    $script:EdgeArm.Stop()
    $script:EdgeArmed = $true
    # The held-back start-up message appears now (its Draw-Bar starts the confetti with it); a cheer
    # that was already showing at launch gets its confetti now too.
    $dfr = $script:EdgeDeferred
    $script:EdgeDeferred = $false
    Draw-Bar
    if ($dfr -and $window.IsVisible) { $script:EdgeSecs = 3.3; $script:EdgeKick.Stop(); $script:EdgeKick.Start() }
})
$script:EdgeKick = New-Object System.Windows.Threading.DispatcherTimer
$script:EdgeKick.Interval = [TimeSpan]::FromMilliseconds(120)
$script:EdgeKick.Add_Tick({ $script:EdgeKick.Stop(); Start-EdgeConfetti })

$script:EdgeTimer = New-Object System.Windows.Threading.DispatcherTimer
function Stop-EdgeConfetti {
    $script:EdgeTimer.Stop()
    foreach ($k in @($script:EdgeWin.Keys)) { try { $script:EdgeWin[$k].Hide() } catch { } }
}
$script:EdgeTimer.Add_Tick({ Stop-EdgeConfetti })

function Get-EdgeWindow([string]$side) {
    if ($script:EdgeWin.ContainsKey($side)) { return $script:EdgeWin[$side] }
    $t = New-Object System.Windows.Window
    $t.WindowStyle = 'None'
    $t.AllowsTransparency = $true
    $t.ResizeMode = 'NoResize'
    $t.Topmost = $true
    $t.ShowInTaskbar = $false
    $t.ShowActivated = $false
    $t.Focusable = $false
    $t.IsHitTestVisible = $false
    $t.Background = [System.Windows.Media.Brushes]::Transparent
    $t.WindowStartupLocation = 'Manual'
    $script:EdgeWin[$side] = $t
    return $t
}

function Start-EdgeConfetti {
    # A few pieces of confetti drifting away from the free edge of the bar (the top edge when docked
    # above the taskbar, the bottom edge when docked at the top, both when floating). Each strip is a
    # separate, click-through window that never takes focus, so the bar's reserved space and the
    # other windows are untouched.
    if (-not $S.BalanceConfetti -or $script:HiddenFs -or -not $script:NativeOk) { return }
    try {
        $secs = [double]$script:EdgeSecs
        $loop = ($secs -gt 4)
        $br  = Get-BarRectPx
        $tsc = Get-ScaleAt ([int]$br[0] + 1) ([int]$br[1] + 1)
        if ($S.Docked) { if ($S.DockEdge -eq 'top') { $sides = @('below') } else { $sides = @('above') } }
        else { $sides = @('above', 'below') }
        $h = 28.0
        $wd = ($br[2] - $br[0]) / $tsc
        $cols = @('#e74c3c', '#f1c40f', '#2ecc71', '#3498db', '#9b59b6', '#e67e22')
        $rnd = New-Object System.Random
        foreach ($side in $sides) {
            $t = Get-EdgeWindow $side
            $cv = New-Object System.Windows.Controls.Canvas
            $cv.Width = $wd; $cv.Height = $h
            $cv.IsHitTestVisible = $false
            for ($i = 0; $i -lt 22; $i++) {
                if ($i % 3 -eq 0) { $r = New-Object System.Windows.Shapes.Ellipse } else { $r = New-Object System.Windows.Shapes.Rectangle }
                $r.Width = 4 + $rnd.Next(0, 3); $r.Height = $r.Width
                $r.Fill = New-Brush $cols[$rnd.Next(0, $cols.Count)]
                $r.IsHitTestVisible = $false
                $r.Opacity = 0
                [System.Windows.Controls.Canvas]::SetLeft($r, $rnd.NextDouble() * ($wd - 8))
                if ($side -eq 'above') { [System.Windows.Controls.Canvas]::SetTop($r, $h - 6); $dir = -1.0 }
                else { [System.Windows.Controls.Canvas]::SetTop($r, 1); $dir = 1.0 }
                $ty = New-Object System.Windows.Media.TranslateTransform
                $r.RenderTransform = $ty
                $dur = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(900 + $rnd.Next(0, 800)))
                $bt  = [TimeSpan]::FromMilliseconds($rnd.Next(0, 1100))
                $ay = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, ($dir * (8 + $rnd.NextDouble() * ($h - 14))), $dur)
                $ay.BeginTime = $bt
                if ($loop) { $ay.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever }
                $ty.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $ay)
                $kf = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
                $kf.BeginTime = $bt
                $kf.Duration = $dur
                if ($loop) { $kf.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever }
                [void]$kf.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.0, [System.Windows.Media.Animation.KeyTime]::FromPercent(0.0))))
                [void]$kf.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.9, [System.Windows.Media.Animation.KeyTime]::FromPercent(0.15))))
                [void]$kf.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.0, [System.Windows.Media.Animation.KeyTime]::FromPercent(1.0))))
                $r.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $kf)
                [void]$cv.Children.Add($r)
            }
            $t.Content = $cv
            $t.Width = $wd; $t.Height = $h
            if ($side -eq 'above') { $yPx = $br[1] - $h * $tsc } else { $yPx = $br[3] }
            $xPx = $br[0]
            $t.Left = $xPx / $tsc
            $t.Top  = $yPx / $tsc
            $first = -not $t.IsVisible
            if ($first) { $t.Show() }
            $hw = (New-Object System.Windows.Interop.WindowInteropHelper($t)).Handle
            if ($hw -ne [IntPtr]::Zero) {
                if ($first) {
                    # Click-through, never focused, out of Alt+Tab.
                    $ex = [MeetBarNative]::GetWindowLong($hw, -20)
                    [void][MeetBarNative]::SetWindowLong($hw, -20, ($ex -bor 0x08000000 -bor 0x80 -bor 0x20))
                }
                [MeetBarNative]::MoveTo($hw, [int]$xPx, [int]$yPx)
            }
        }
        $script:EdgeTimer.Interval = [TimeSpan]::FromMilliseconds($secs * 1000.0)
        $script:EdgeTimer.Stop()
        $script:EdgeTimer.Start()
    } catch { Log-Error 'EdgeConfetti' $_ }
}

function Draw-BarCore {
    $canvas.Children.Clear()
    if ($script:ConfettiLayer) { [void]$canvas.Children.Add($script:ConfettiLayer) }
    $script:AnimRecs.Clear()
    $width  = $window.ActualWidth
    if (-not $width -or $width -le 1) { $width = $window.Width }
    $height = $S.BarHeight
    if (-not $width -or $width -le 1) { return }

    $window.Background = New-Brush $script:Bg
    $canvas.Background = New-Brush $script:Bg
    $frame.BorderBrush = New-Brush $script:Edge

    $day = [DateTime]::Today.AddDays($script:DayOffset)
    $vs  = $day.AddHours($S.StartHour)
    $ve  = $day.AddHours($S.EndHour)
    $script:ViewStart = $vs
    $script:ViewTotal = ($ve - $vs).TotalSeconds
    $blockH = [Math]::Max($height - 2 * $BlockInset, 6)

    # The date block takes the left end, exactly as wide as its text; the timeline uses the rest.
    $db = New-DateBlock $day $blockH
    $db.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
    $script:ViewLeft  = 2 + $db.DesiredSize.Width + 3
    $script:ViewWidth = [Math]::Max($width - $script:ViewLeft, 10)
    [System.Windows.Controls.Canvas]::SetLeft($db, 2)
    [System.Windows.Controls.Canvas]::SetTop($db, $BlockInset)
    [void]$canvas.Children.Add($db)
    $bal = Get-BalanceState
    if ($bal -ne '') {
        Draw-Balance $bal $blockH
        if ($S.BalanceAutoClose) {
            # Redraw exactly when the message is due to disappear, not only at the next refresh.
            $left = [Math]::Max(0.5, $S.BalanceSeconds - ((Get-Date) - $script:BalanceShownAt).TotalSeconds)
            $script:BalanceTimer.Stop()
            $script:BalanceTimer.Interval = [TimeSpan]::FromSeconds($left)
            $script:BalanceTimer.Start()
        }
        return
    }
    $now    = Get-Date
    $script:BarW = $width

    # Small pills at the right end (Friday mode, free-streak nudge). They take width from the
    # timeline, so the meetings never end up underneath them.
    $infoPills = @()
    if ($script:DayOffset -eq 0) {
        if ($S.Countdown -eq 'bar' -or $S.Countdown -eq 'both') {
            $nm = Get-NextMeeting $now
            if ($nm) { $infoPills += (New-InfoPill ('next in ' + (Format-Countdown (($nm.Start - $now).TotalMinutes))) $script:ColorJoin -1.0 $blockH ('Next meeting: ' + $nm.Subject + ' at ' + (Fmt-Time $nm.Start))) }
        }
        $nb = Get-StreakBlocks $now $ve
        $script:StreakNoteN = 0
        if ($nb -ge 3) {
            $script:StreakNoteN = $nb
            $skey = [string]$script:StreakStart.Ticks
            if ($skey -ne $script:StreakKey) { $script:StreakKey = $skey; $script:EdgePending = $true; $script:EdgeSecs = 3.3 }
        }
        $fp = Get-FridayPill $now $day
        if ($fp) { $fpill = New-InfoPill $fp.Text (Get-Pal 'ColorAccepted') $fp.Frac $blockH 'Friday: the weekend is loading (click to hide)'; $fpill.Tag = 'friday-close'; $infoPills += $fpill }
    }
    $pillTotal = 0.0
    foreach ($ip in $infoPills) { $pillTotal += $ip.Width + 4 }
    if ($pillTotal -gt 0 -and ($script:ViewWidth - $pillTotal) -ge 300) {
        $script:ViewWidth = $script:ViewWidth - $pillTotal
        $px = $script:ViewLeft + $script:ViewWidth + 4
        foreach ($ip in $infoPills) {
            [System.Windows.Controls.Canvas]::SetLeft($ip, $px)
            [System.Windows.Controls.Canvas]::SetTop($ip, $BlockInset)
            [void]$canvas.Children.Add($ip)
            $px += $ip.Width + 4
        }
    }
    $script:JoinRight = $script:ViewLeft + $script:ViewWidth + 4
    Compute-Warp
    $nowX   = TimeToXRaw $now    # may be off either end

    # Meetings that fall inside the visible hours.
    $vis = @()
    for ($i = 0; $i -lt $script:Events.Count; $i++) {
        $ev = $script:Events[$i]
        if ($ev.End -gt $vs -and $ev.Start -lt $ve) { $vis += $i }
    }

    # Clashing meetings share the height: give each a lane.
    foreach ($e0 in $script:Events) { $e0.Cluster = -1 }
    $cid = 0
    $cluster = @(); $laneEnds = @(); $clusterEnd = [DateTime]::MinValue
    foreach ($idx in $vis) {
        $ev = $script:Events[$idx]
        if ($cluster.Count -gt 0 -and $ev.Start -ge $clusterEnd) {
            foreach ($c in $cluster) { $script:Events[$c].Lanes = $laneEnds.Count }
            $cluster = @(); $laneEnds = @()
            $cid++
        }
        $ev.Cluster = $cid
        $lane = -1
        for ($k = 0; $k -lt $laneEnds.Count; $k++) {
            if ($laneEnds[$k] -le $ev.Start) { $lane = $k; break }
        }
        if ($lane -lt 0) { $laneEnds += $ev.End; $lane = $laneEnds.Count - 1 } else { $laneEnds[$lane] = $ev.End }
        $ev.Lane = $lane
        $cluster += $idx
        if ($ev.End -gt $clusterEnd) { $clusterEnd = $ev.End }
    }
    foreach ($c in $cluster) { $script:Events[$c].Lanes = $laneEnds.Count }

    # Busy stretches, merged, so free time is only drawn where nothing is booked.
    $busy = New-Object System.Collections.ArrayList
    foreach ($idx in $vis) {
        $ev = $script:Events[$idx]
        if ($busy.Count -gt 0 -and $ev.Start -le $busy[$busy.Count - 1].E) {
            if ($ev.End -gt $busy[$busy.Count - 1].E) { $busy[$busy.Count - 1].E = $ev.End }
        } else {
            [void]$busy.Add([pscustomobject]@{ S = $ev.Start; E = $ev.End })
        }
    }

    # Free time, in 30-minute pills.
    $blocks = [int](($ve - $vs).TotalMinutes / $BlockMinutes)
    for ($i = 0; $i -lt $blocks; $i++) {
        $bs = $vs.AddMinutes($i * $BlockMinutes)
        $be = $bs.AddMinutes($BlockMinutes)
        $gaps = @()
        $cursor = $bs
        foreach ($b in $busy) {
            if ($b.E -le $cursor) { continue }
            if ($b.S -ge $be) { break }
            if ($b.S -gt $cursor) { $gaps += [pscustomobject]@{ S = $cursor; E = $b.S } }
            if ($b.E -gt $cursor) { $cursor = $b.E }
            if ($cursor -ge $be) { break }
        }
        if ($cursor -lt $be) { $gaps += [pscustomobject]@{ S = $cursor; E = $be } }

        foreach ($g in $gaps) {
            $x0 = TimeToX $g.S
            $x1 = TimeToX $g.E
            $w  = $x1 - $x0 - $BlockGap
            if ($w -lt 1.5) { continue }
            $fill = New-Fill (Get-Pal 'ColorFree') $x0 $x1 $nowX
            $pill = Add-Pill ($x0 + $BlockGap / 2) $BlockInset $w $blockH $fill '' ''
            if ($S.HoverExpand) { $pill.ClipToBounds = $true }
            [void]$script:AnimRecs.Add([pscustomobject]@{ Kind = 'span'; El = $pill; T0 = $g.S; T1 = $g.E; MinW = 1.5; Lbl = $null })
            if ($g.S -eq $bs -and $bs.Minute -eq 0 -and $w -ge 18 -and $blockH -ge 13) {
                $lc = Get-Pal 'ColorFree'
                if ($nowX -ge $x1) { $lc = Get-LightColor (Get-Pal 'ColorFree') }
                $lbl = New-Label (Fmt-HourShort $bs.Hour) 11 (Get-TextColor $lc)
                $lbl.Margin = New-Object System.Windows.Thickness(5, 0, 0, 0)
                $pill.Child = $lbl
            }
        }
    }

    # Meetings, at their real start and end.
    $joinable = @()
    foreach ($idx in $vis) {
        $ev   = $script:Events[$idx]
        $x0   = TimeToX $ev.Start
        $x1   = TimeToX $ev.End
        $w    = [Math]::Max($x1 - $x0 - $BlockGap, 3)
        $lanes = [Math]::Max($ev.Lanes, 1)
        $laneH = ($blockH - ($lanes - 1)) / $lanes
        $y     = $BlockInset + $ev.Lane * ($laneH + 1)
        $color = Get-KindColor $ev.Kind
        $fill  = New-Fill $color $x0 $x1 $nowX
        $tip   = ("{0}`n{1} - {2}  ({3})`nDouble-click to open in Outlook" -f $ev.Subject, (Fmt-Time $ev.Start), (Fmt-Time $ev.End), (Get-KindLabel $ev.Kind))
        if ($S.HoverPopup -and $ev.Lanes -gt 1) { $tip = '' }     # the pop-up shows the details
        $pill  = Add-Pill ($x0 + $BlockGap / 2) $y $w $laneH $fill ("ev:" + $idx) $tip
        if ($S.HoverExpand) { $pill.ClipToBounds = $true }
        $recLbl = $null

        if ($S.ShowNames -and ($w -ge 46 -or $S.HoverExpand) -and $laneH -ge 12) {
            $txt = $ev.Subject
            if ($S.ShowTimeInLabel -and $w -ge 110) { $txt = ((Fmt-Time $ev.Start) + '  ' + $ev.Subject) }
            $base = $color
            if ($nowX -gt $x0) { $base = Get-LightColor $color }
            $tc = Get-TextColor $base
            $lbl = New-Label $txt ([Math]::Min(11, $laneH - 2)) $tc
            $lbl.Margin = New-Object System.Windows.Thickness(5, 0, 4, 0)
            if ($w -lt 46) { $lbl.Visibility = 'Collapsed' }
            $pill.Child = $lbl
            $recLbl = $lbl
        }
        [void]$script:AnimRecs.Add([pscustomobject]@{ Kind = 'span'; El = $pill; T0 = $ev.Start; T1 = $ev.End; MinW = 3; Lbl = $recLbl })

        if ($script:DayOffset -eq 0 -and $ev.Kind -ne 'focus') {
            $toStart = ($ev.Start - $now).TotalMinutes
            # Pulse a meeting that is about to start.
            if ($S.AlertMinutes -gt 0 -and $toStart -gt 0 -and $toStart -le $S.AlertMinutes) {
                $anim = [System.Windows.Media.Animation.DoubleAnimation]::new(1.0, 0.4, [System.Windows.Duration]::new([TimeSpan]::FromSeconds(0.7)))
                $anim.AutoReverse    = $true
                $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
                $pill.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $anim)
            }
            # Join pill for a live or imminent Teams meeting.
            if ($toStart -le 10 -and $now -lt $ev.End) {
                $ev.JoinUrl = Get-JoinUrl $ev
                if ($ev.JoinUrl) { $joinable += $idx }
            }
        }
    }

    # "Now" line (added to the canvas after the Join pills, below).
    $nowEl = $null
    if ($now -ge $vs -and $now -le $ve) {
        $nowEl = New-Object System.Windows.Shapes.Rectangle
        $nowEl.Width   = 3
        $nowEl.Height  = $height - 2
        $nowEl.RadiusX = 1.5
        $nowEl.RadiusY = 1.5
        $nowEl.Fill    = New-Brush $script:Fg
        $nowEl.Stroke  = New-Brush $script:Bg
        $nowEl.StrokeThickness = 0.5
        $nowEl.IsHitTestVisible = $false
        [System.Windows.Controls.Canvas]::SetLeft($nowEl, $nowX - 1.5)
        [System.Windows.Controls.Canvas]::SetTop($nowEl, 1)
        [void]$script:AnimRecs.Add([pscustomobject]@{ Kind = 'now'; El = $nowEl; Half = 1.5 })
    }

    # Join pills: as small as possible, inside their own meeting. When several meetings are
    # joinable at once each gets its own pill, labelled with the start time.
    $jh = [Math]::Min(18, $height - 6)
    $joinSorted = @($joinable | Sort-Object { $script:Events[$_].Start })
    $prevEnd = $script:ViewLeft + 2
    foreach ($idx in $joinSorted) {
        $ev = $script:Events[$idx]
        $jb = New-Object System.Windows.Controls.Border
        $jb.Height = $jh
        $jb.CornerRadius = New-Object System.Windows.CornerRadius($jh / 2)
        $jb.Background   = New-Brush $ColorJoin
        $jb.BorderBrush  = New-Brush '#ffffff'
        $jb.BorderThickness = New-Object System.Windows.Thickness(1)
        $jb.Cursor  = [System.Windows.Input.Cursors]::Hand
        $jb.Tag     = "join:" + $idx
        $jb.ToolTip = ("Join: {0}  ({1} - {2})" -f $ev.Subject, (Fmt-Time $ev.Start), (Fmt-Time $ev.End))
        $jtext = 'Join'
        if ($joinSorted.Count -gt 1) { $jtext = 'Join ' + (Fmt-TimeShort $ev.Start) }
        $jl = New-Label $jtext ([Math]::Min(11, $jh - 5)) '#ffffff'
        $jl.FontWeight = [System.Windows.FontWeights]::SemiBold
        $jl.Margin = New-Object System.Windows.Thickness(5, 0, 5, 0)
        $jb.Child = $jl
        $jb.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
        $jw = $jb.DesiredSize.Width
        if ($script:PopupCluster -ge 0 -and $ev.Cluster -eq $script:PopupCluster) { $jb.Visibility = 'Collapsed' }
        $jx = Get-JoinX $ev $jw $nowX $prevEnd $script:JoinRight
        [System.Windows.Controls.Canvas]::SetLeft($jb, $jx)
        [System.Windows.Controls.Canvas]::SetTop($jb, ($height - $jh) / 2)
        [void]$canvas.Children.Add($jb)
        [void]$script:AnimRecs.Add([pscustomobject]@{ Kind = 'join'; El = $jb; Ev = $ev; Jw = $jw })
        $prevEnd = $jx + $jw + 4
    }
    # Free-streak cheer: wherever 3 or more free blocks follow each other (still ahead of now), a
    # short text sits inside a 3-block range of that free stretch.
    if ($S.FreeStreak -and $script:DayOffset -eq 0) {
        $fsz = [Math]::Max(8, [Math]::Min(11, $blockH - 6))
        foreach ($gp in (Get-FreeGaps $now $vs $ve)) {
            $g0 = $gp.Start
            $g1 = $g0.AddMinutes(3 * $BlockMinutes)
            $sx0 = TimeToX $g0
            $sw  = (TimeToX $g1) - $sx0 - 4
            $gk = [string]$gp.Start.Ticks
            if (-not $script:CheerPick.ContainsKey($gk)) { $script:CheerPick[$gk] = Get-Random -Maximum 2 }
            $short = @('Yay! Free time!', 'No Distractions')[$script:CheerPick[$gk]]
            $cheer = $null
            foreach ($cand in @('Free time - treat yourself!', $short)) {
                if ($sw -ge ($cand.Length * $fsz * 0.62 + 14)) { $cheer = $cand; break }
            }
            if (-not $cheer) { continue }
            $nb2 = New-Object System.Windows.Controls.Border
            $nb2.Height = $blockH
            $nb2.Width = $sw
            $nb2.CornerRadius = New-Object System.Windows.CornerRadius(3)
            $nb2.BorderThickness = New-Object System.Windows.Thickness(1)
            $nb2.BorderBrush = New-Brush (Get-Pal 'ColorFree')
            $nb2.Background  = New-Brush $script:Edge
            $nb2.Opacity = 0.92
            $nb2.IsHitTestVisible = $false
            $nb2.Tag = 'cheer'
            $cl = New-Label $cheer $fsz $script:Fg
            $cl.HorizontalAlignment = 'Center'
            $cl.TextTrimming = 'None'
            $nb2.Child = $cl
            [System.Windows.Controls.Canvas]::SetLeft($nb2, $sx0 + 2)
            [System.Windows.Controls.Canvas]::SetTop($nb2, $BlockInset)
            [void]$canvas.Children.Add($nb2)
        }
    }
    # The now line goes on last: on top of the meetings and the Join pills.
    if ($nowEl) {
        # Steady glow (optional) and, separately, a pulse that runs only while a meeting is about
        # to start (within PulseMinutes) and speeds up as it nears.
        $mtn = Get-MinutesToNext $now
        $lead = [double][Math]::Max(1, $S.PulseMinutes)
        $pulse = ($S.NowPulse -and $mtn -le $lead)
        $period = [Math]::Max(0.5, [Math]::Min(1.6, 0.5 + 1.1 * $mtn / $lead))
        if ($S.NowGlow) {
            $levels = @(@(15.0, 0.16), @(9.0, 0.26))
            foreach ($lv in $levels) {
                $gl = New-Object System.Windows.Shapes.Rectangle
                $gl.Width = $lv[0]
                $gl.Height = $height - 2
                $gl.RadiusX = 4
                $gl.RadiusY = 4
                $gl.Fill = New-Brush $script:Fg
                $gl.Opacity = $lv[1]
                $gl.IsHitTestVisible = $false
                [System.Windows.Controls.Canvas]::SetLeft($gl, $nowX - $lv[0] / 2)
                [System.Windows.Controls.Canvas]::SetTop($gl, 1)
                if ($pulse) {
                    $pa = [System.Windows.Media.Animation.DoubleAnimation]::new($lv[1], ($lv[1] * 0.2), [System.Windows.Duration]::new([TimeSpan]::FromSeconds($period / 2)))
                    $pa.AutoReverse = $true
                    $pa.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
                    $gl.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $pa)
                }
                Apply-Glide $gl ($lv[0] / 2) $nowX
                [void]$canvas.Children.Add($gl)
                [void]$script:AnimRecs.Add([pscustomobject]@{ Kind = 'now'; El = $gl; Half = ($lv[0] / 2) })
            }
        }
        if ($pulse) {
            $pl = [System.Windows.Media.Animation.DoubleAnimation]::new(1.0, 0.45, [System.Windows.Duration]::new([TimeSpan]::FromSeconds($period / 2)))
            $pl.AutoReverse = $true
            $pl.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
            $nowEl.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $pl)
        }
        Apply-Glide $nowEl 1.5 $nowX
        [void]$canvas.Children.Add($nowEl)
    }
    $script:LastNowX = $nowX
    $script:LastNowDay = $script:DayOffset

    if ($script:LoadError) {
        $d = New-Object System.Windows.Shapes.Ellipse
        $d.Width   = 10
        $d.Height  = 10
        $d.Fill    = New-Brush $ColorWarn
        $d.Stroke  = New-Brush $script:Bg
        $d.ToolTip = $script:LoadError
        [System.Windows.Controls.Canvas]::SetLeft($d, $width - 14)
        [System.Windows.Controls.Canvas]::SetTop($d, 2)
        [void]$canvas.Children.Add($d)
    }
}

# ----------------------------- HOVER ----------------------------------------
function Sync-JoinPills {
    # While the clash pop-up is open it has its own Join buttons, so the ones on the bar for
    # that block are hidden; they come back when the pop-up closes.
    foreach ($r in $script:AnimRecs) {
        if ($r.Kind -eq 'join') {
            if ($script:PopupCluster -ge 0 -and $r.Ev.Cluster -eq $script:PopupCluster) { $r.El.Visibility = 'Collapsed' }
            else { $r.El.Visibility = 'Visible' }
        }
    }
}

function Hide-Popup {
    $script:PopupOver = $false
    if ($script:PopupCluster -ge 0) { $script:PopupCluster = -1; Sync-JoinPills }
    if ($script:Pop) { try { $script:Pop.Hide() } catch { } }
}

function Get-PopWindow {
    if ($script:Pop) { return $script:Pop }
    $t = New-Object System.Windows.Window
    $t.WindowStyle = 'None'
    $t.AllowsTransparency = $true
    $t.ResizeMode = 'NoResize'
    $t.Topmost = $true
    $t.ShowInTaskbar = $false
    $t.ShowActivated = $false
    $t.Background = [System.Windows.Media.Brushes]::Transparent
    $t.WindowStartupLocation = 'Manual'
    $t.FontFamily = $window.FontFamily
    $t.Add_MouseEnter({ $script:PopupOver = $true; $script:HoverTimer.Stop(); Wake-Bar })
    $t.Add_MouseLeave({ $script:PopupOver = $false; if ($script:HoverIdx -ge 0 -and -not $script:HoverTimer.IsEnabled) { $script:HoverTimer.Start() } })
    $script:Pop = $t
    return $t
}

function Show-Popup([int]$idx) {
    # A block of clashing meetings, opened upwards (or downwards for a bar at the top) as a list.
    # It is a separate window: it never changes the space the bar reserves.
    if ($idx -lt 0 -or $idx -ge $script:Events.Count -or $script:HiddenFs) { Hide-Popup; return }
    $ev0 = $script:Events[$idx]
    if ($ev0.Lanes -le 1 -or $ev0.Cluster -lt 0) { Hide-Popup; return }
    $members = @()
    for ($q = 0; $q -lt $script:Events.Count; $q++) { if ($script:Events[$q].Cluster -eq $ev0.Cluster) { $members += $q } }
    $members = @($members | Sort-Object { $script:Events[$_].Lane }, { $script:Events[$_].Start })
    $now = Get-Date
    if ($S.PopupActiveOnly) { $members = @($members | Where-Object { $script:Events[$_].End -gt $now }) }
    if ($members.Count -eq 0) { Hide-Popup; return }

    $x0c = 1e9; $x1c = -1e9
    foreach ($m in $members) {
        $me = $script:Events[$m]
        $x0c = [Math]::Min($x0c, (TimeToX $me.Start))
        $x1c = [Math]::Max($x1c, (TimeToX $me.End))
    }
    $pw = [Math]::Max(300.0, ($x1c - $x0c))
    $pw = [Math]::Min($pw, [Math]::Max($script:BarW - 8, 200.0))
    $cx = [Math]::Max(2.0, [Math]::Min($x0c, $script:BarW - $pw - 2))

    $card = New-Object System.Windows.Controls.Border
    $card.CornerRadius = New-Object System.Windows.CornerRadius(6)
    $card.Background   = New-Brush $script:Bg
    $card.BorderBrush  = New-Brush $script:Edge
    $card.BorderThickness = New-Object System.Windows.Thickness(1)
    $card.Padding = New-Object System.Windows.Thickness(4, 4, 4, 2)
    $stack = New-Object System.Windows.Controls.StackPanel
    foreach ($m in $members) {
        $me = $script:Events[$m]
        $color = Get-KindColor $me.Kind
        if ($me.End -lt $now) { $color = Get-LightColor $color }
        $row = New-Object System.Windows.Controls.Border
        $row.Height = 24
        $row.CornerRadius = New-Object System.Windows.CornerRadius(4)
        $row.Background = New-Brush $color
        $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 2)
        $row.Tag = [string]$m
        $row.ToolTip = ("{0}`n{1} - {2}  ({3})`nDouble-click to open in Outlook" -f $me.Subject, (Fmt-Time $me.Start), (Fmt-Time $me.End), (Get-KindLabel $me.Kind))
        $row.Add_MouseLeftButtonDown({ param($snd, $ea) if ($ea.ClickCount -ge 2) { Open-Meeting ([int]$snd.Tag) } })
        $grid = New-Object System.Windows.Controls.Grid
        $c1 = New-Object System.Windows.Controls.ColumnDefinition
        $c2 = New-Object System.Windows.Controls.ColumnDefinition
        $c2.Width = [System.Windows.GridLength]::Auto
        [void]$grid.ColumnDefinitions.Add($c1)
        [void]$grid.ColumnDefinitions.Add($c2)
        $tc = Get-TextColor $color
        $lbl = New-Label ($me.Subject + '   ' + (Fmt-TimeShort $me.Start) + '-' + (Fmt-TimeShort $me.End)) 12 $tc
        $lbl.Margin = New-Object System.Windows.Thickness(8, 0, 6, 0)
        [System.Windows.Controls.Grid]::SetColumn($lbl, 0)
        [void]$grid.Children.Add($lbl)
        if ($script:DayOffset -eq 0 -and $me.Kind -ne 'focus' -and $now -lt $me.End -and (($me.Start - $now).TotalMinutes -le 10)) {
            $url = Get-JoinUrl $me
            if ($url) {
                $me.JoinUrl = $url
                $jb = New-Object System.Windows.Controls.Border
                $jb.Height = 18
                $jb.CornerRadius = New-Object System.Windows.CornerRadius(9)
                $jb.Background = New-Brush $ColorJoin
                $jb.BorderBrush = New-Brush '#ffffff'
                $jb.BorderThickness = New-Object System.Windows.Thickness(1)
                $jb.Cursor = [System.Windows.Input.Cursors]::Hand
                $jb.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
                $jb.Tag = [string]$m
                $jl = New-Label 'Join' 11 '#ffffff'
                $jl.FontWeight = [System.Windows.FontWeights]::SemiBold
                $jl.Margin = New-Object System.Windows.Thickness(6, 0, 6, 0)
                $jb.Child = $jl
                $jb.Add_MouseLeftButtonDown({ param($snd, $ea) $ea.Handled = $true; Open-Join ([string]$script:Events[[int]$snd.Tag].JoinUrl) })
                [System.Windows.Controls.Grid]::SetColumn($jb, 1)
                [void]$grid.Children.Add($jb)
            }
        }
        $row.Child = $grid
        [void]$stack.Children.Add($row)
    }
    $card.Child = $stack
    $card.Measure((New-Object System.Windows.Size($pw, [double]::PositiveInfinity)))
    $ph = $card.DesiredSize.Height

    $pop = Get-PopWindow
    $pop.Content = $card
    $pop.Width  = $pw
    $pop.Height = $ph

    $br  = Get-BarRectPx
    $tsc = Get-ScaleAt ([int]$br[0] + 1) ([int]$br[1] + 1)
    $xPx = $br[0] + $cx * $tsc
    $wa  = (Get-BarScreen).WorkingArea
    if ($br[1] -lt ($wa.Top + $wa.Height / 2)) { $yPx = $br[3] } else { $yPx = $br[1] - $ph * $tsc }
    $pop.Left = $xPx / $tsc
    $pop.Top  = $yPx / $tsc
    $script:PopupCluster = $ev0.Cluster
    Sync-JoinPills
    $first = -not $pop.IsVisible
    if ($first) { $pop.Show() }
    try {
        $ph2 = (New-Object System.Windows.Interop.WindowInteropHelper($pop)).Handle
        if ($script:NativeOk -and $ph2 -ne [IntPtr]::Zero) {
            if ($first) {
                # Never take the keyboard focus from the app being used; keep it out of Alt+Tab.
                $ex = [MeetBarNative]::GetWindowLong($ph2, -20)
                [void][MeetBarNative]::SetWindowLong($ph2, -20, ($ex -bor 0x08000000 -bor 0x80))
            }
            [MeetBarNative]::MoveTo($ph2, [int]$xPx, [int]$yPx)
        }
    } catch { }
}

function Apply-Hover([int]$idx) {
    try { Apply-HoverCore $idx } catch { Log-Error 'Hover' $_ }
}

function Apply-HoverCore([int]$idx) {
    if ($idx -eq $script:HoverIdx) { return }
    $script:HoverIdx = $idx
    if ($idx -ge 0) { $script:HoverKey = [string]$script:Events[$idx].Key }
    if ($S.HoverExpand) { Animate-Layout }
    if ($S.HoverPopup) {
        if ($idx -ge 0) { Show-Popup $idx } else { Hide-Popup }
    }
}

function Pointer-Over([int]$idx) {
    # Called as the pointer moves over the bar. idx is the hovered meeting, or -1 for none.
    if ($idx -ge 0) {
        $script:HoverTimer.Stop()
        Apply-Hover $idx
    }
    elseif ($script:HoverIdx -ge 0 -and -not $script:HoverTimer.IsEnabled) {
        $script:HoverTimer.Start()      # let go after a short moment, so moving to the pop-up is fine
    }
}

$script:HoverTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:HoverTimer.Interval = [TimeSpan]::FromMilliseconds(160)
$script:HoverTimer.Add_Tick({
    $script:HoverTimer.Stop()
    if ($script:PopupOver) { return }
    Apply-Hover -1
})

# ----------------------------- ALERTS ---------------------------------------
function Show-Toast($ev) {
    Wake-Bar
    try {
        $t = New-Object System.Windows.Window
        $t.WindowStyle = 'None'
        $t.AllowsTransparency = $true
        $t.ResizeMode = 'NoResize'
        $t.Topmost = $true
        $t.ShowInTaskbar = $false
        $t.ShowActivated = $false
        $t.Width = 300
        $t.SizeToContent = 'Height'
        $t.Background = [System.Windows.Media.Brushes]::Transparent
        $t.WindowStartupLocation = 'Manual'
        $t.FontFamily = $window.FontFamily

        $card = New-Object System.Windows.Controls.Border
        $card.CornerRadius = New-Object System.Windows.CornerRadius(8)
        $card.Background   = New-Brush $script:Bg
        $card.BorderBrush  = New-Brush (Get-KindColor $ev.Kind)
        $card.BorderThickness = New-Object System.Windows.Thickness(1.5)
        $card.Padding = New-Object System.Windows.Thickness(12, 9, 12, 10)

        $sp = New-Object System.Windows.Controls.StackPanel
        $l1 = New-Label ("Starts at " + (Fmt-Time $ev.Start)) 11 $script:Fg
        $l2 = New-Label $ev.Subject 13 $script:Fg
        $l2.FontWeight = [System.Windows.FontWeights]::SemiBold
        $l2.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        [void]$sp.Children.Add($l1)
        [void]$sp.Children.Add($l2)

        $url = Get-JoinUrl $ev
        if ($url) {
            $btn = New-Object System.Windows.Controls.Button
            $btn.Content = 'Join'
            $btn.Tag     = $url
            $btn.Width   = 70
            $btn.HorizontalAlignment = 'Left'
            $btn.Margin  = New-Object System.Windows.Thickness(0, 7, 0, 0)
            $btn.Add_Click({ param($snd, $ea) Open-Join ([string]$snd.Tag); try { [System.Windows.Window]::GetWindow($snd).Close() } catch { } })
            [void]$sp.Children.Add($btn)
        }
        $card.Child = $sp
        $t.Content  = $card
        $t.Add_MouseLeftButtonDown({ param($snd, $ea) try { $snd.Close() } catch { } })

        # Next to the meeting on the bar, on whichever side has room.
        $br   = Get-BarRectPx
        $tsc  = Get-ScaleAt ([int]$br[0] + 1) ([int]$br[1] + 1)
        $xPx  = $br[0] + ((TimeToX $ev.Start) - 20) * $tsc
        $xPx  = [Math]::Max($br[0] + 8 * $tsc, [Math]::Min($xPx, $br[2] - 308 * $tsc))
        $wa   = (Get-BarScreen).WorkingArea
        if ($br[1] -lt ($wa.Top + $wa.Height / 2)) { $yPx = $br[3] + 6 * $tsc } else { $yPx = $br[1] - 96 * $tsc }
        $t.Left = $xPx / $tsc
        $t.Top  = $yPx / $tsc

        $tm = New-Object System.Windows.Threading.DispatcherTimer
        $tm.Interval = [TimeSpan]::FromSeconds(15)
        $tm.Tag = $t
        $tm.Add_Tick({ param($snd, $ea) $snd.Stop(); try { $snd.Tag.Close() } catch { } })
        [void]$script:Toasts.Add($tm)
        $t.Show()
        # Exact placement in physical pixels (also correct on a secondary monitor).
        try {
            $th = (New-Object System.Windows.Interop.WindowInteropHelper($t)).Handle
            if ($script:NativeOk -and $th -ne [IntPtr]::Zero) { [MeetBarNative]::MoveTo($th, [int]$xPx, [int]$yPx) }
        } catch { }
        $tm.Start()
    } catch { }
}

function Check-Alerts {
    if ($script:DayOffset -ne 0 -or $script:HiddenFs -or $script:Locked) { return }
    $now = Get-Date
    foreach ($ev in $script:Events) {
        if ($ev.Kind -eq 'focus') { continue }
        $mins = ($ev.Start - $now).TotalMinutes
        if ($S.AlertMinutes -gt 0 -and $mins -gt 0 -and $mins -le $S.AlertMinutes -and -not $script:Notified.ContainsKey($ev.Key)) {
            $script:Notified[$ev.Key] = $true
            Show-Toast $ev
        }
        if ($S.SoundPing -and $mins -gt 0 -and $mins -le 1 -and -not $script:Pinged.ContainsKey($ev.Key)) {
            $script:Pinged[$ev.Key] = $true
            Play-Ping
        }
    }
}

# ----------------------------- REFRESH --------------------------------------
function Set-BarHeight([double]$h) {
    $h = [Math]::Round([Math]::Max($MinBarHeight, [Math]::Min($h, $MaxBarHeight)))
    $S.BarHeight = [double]$h
    if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
        $r  = Get-BarRectPx
        $sc = Get-ScaleAt ([int]$r[0] + 1) ([int]$r[1] + 1)
        Place-Bar $r[0] $r[1] ($r[2] - $r[0]) ([int][Math]::Round($h * $sc))
    } else {
        $window.Height = $h
    }
    Draw-Bar
}

function Refresh-All {
    $script:DockDrag = $false
    if ($S.Docked -and $script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) { try { Move-ToScreen ([string]$S.DockEdge) } catch { } }
    Update-Theme
    Update-Events
    Draw-Bar
    Check-Alerts
}

function Set-DayOffset([int]$o) {
    $o = [Math]::Max(-14, [Math]::Min($o, 30))
    $script:DayOffset   = $o
    $script:OffsetSetAt = Get-Date
    Update-Events
    Draw-Bar
}

function Test-Slow {
    return ($S.SlowWhenHidden -and ($script:HiddenFs -or $script:Locked))
}

function On-Tick {
    $nowT = Get-Date
    $gapSec = ($nowT - $script:LastTick).TotalSeconds
    $script:LastTick = $nowT
    # Timers stand still while the PC sleeps; a long gap means we just woke up.
    $woke = ($gapSec -gt 90)

    if (Test-Slow) {
        # Locked or hidden behind a full-screen app: no drawing, and Outlook is only read now and then.
        $script:WasSlow = $true
        if (($nowT - $script:LastLoad).TotalSeconds -ge 180) { Update-Events }
        return
    }
    if ($script:WasSlow -or $woke) {
        $script:WasSlow = $false
        $script:LastLoad = [DateTime]::MinValue
    }

    # Drift back to today if another day has been left on screen.
    if ($script:DayOffset -ne 0 -and ((Get-Date) - $script:OffsetSetAt).TotalSeconds -gt 120) {
        $script:DayOffset = 0
        $script:LastLoad  = [DateTime]::MinValue
    }
    if (((Get-Date) - $script:LastLoad).TotalSeconds -ge $S.RefreshSeconds) {
        Update-Theme
        Update-Events
    }
    Draw-Bar
    Check-Alerts
    Update-TrayText

    # Friday mode: a little confetti, once, as the working day ends.
    if ($S.FridayMode -and $script:DayOffset -eq 0 -and $nowT.DayOfWeek -eq 'Friday') {
        $endT = $nowT.Date.AddHours($S.EndHour)
        if ($nowT -ge $endT -and ($nowT - $endT).TotalMinutes -le 10 -and $script:ConfettiDay -ne $nowT.Date) {
            $script:ConfettiDay = $nowT.Date
            Start-Confetti
        }
    }
}

function Check-Dock {
    # While docked, make sure the bar still sits where Windows would put it. Another docked
    # bar (the PowerToys Dock, for instance) can appear or move after this one is running.
    if (-not $S.Docked -or -not $script:NativeOk -or $script:Hwnd -eq [IntPtr]::Zero) { return }
    if ($script:DockFallback -or $script:Locked) { return }
    if ($script:DockDrag -and -not $window.IsMouseCaptured) { $script:DockDrag = $false }   # drag ended without us seeing it
    if ($script:DockDrag -or $grip.IsMouseCaptured) { return }
    try {
        $b = (Get-DockScreen).Bounds
        $code = 3
        if ($S.DockEdge -eq 'top') { $code = 1 }
        $pi = [MeetBarNative]::PhysInfo($b.Left + 1, $b.Top + 1)
        if (-not $pi) { return }
        $px = [int][Math]::Round($S.BarHeight * $pi[4] / 96.0)
        $lb = $pi[3]
        if ($code -eq 3 -and $pi[5] -ge ($pi[3] - ($pi[3] - $pi[1]) * 0.25) -and $pi[5] -le $pi[3]) { $lb = $pi[5] }
        $stale = [MeetBarNative]::NeedsRedock($script:Hwnd, $code, $pi[0], $pi[1], $pi[2], $lb, $px)
        if (-not $stale -and $script:LastVirt) {
            # Or the window itself drifted away from the strip that was reserved for it.
            $r = Get-BarRectPx
            $lv = $script:LastVirt
            if ([Math]::Abs($r[0] - $lv[0]) -gt 3 -or [Math]::Abs($r[1] - $lv[1]) -gt 3 -or
                [Math]::Abs($r[2] - $lv[2]) -gt 3 -or [Math]::Abs($r[3] - $lv[3]) -gt 3) { $stale = $true }
        }
        if ($stale) { Move-ToScreen ([string]$S.DockEdge); Draw-Bar }
    } catch { }
}

function Check-FullScreen {
    try { $script:Locked = [MeetBarNative]::IsLocked() } catch { $script:Locked = $false }
    if ($script:Locked) { return }
    $hide = $false
    if ($S.HideFullScreen -and $script:NativeOk) {
        try {
            $b = (Get-BarScreen).Bounds
            $hide = [MeetBarNative]::FullScreenOnMonitor($b.Left, $b.Top, $b.Right, $b.Bottom, $script:Hwnd)
        } catch { }
    }
    if ($hide -ne $script:HiddenFs) {
        $script:HiddenFs = $hide
        Apply-WindowFlags
        Apply-Opacity
    }
}

# ----------------------------- STARTUP SHORTCUT -----------------------------
$StartupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'MeetBar.lnk'

function Set-Startup([bool]$on) {
    try {
        if ($on) {
            $target = Join-Path $ScriptDir 'MeetBar.exe'
            if (-not (Test-Path $target)) { $target = Join-Path $ScriptDir 'run.bat' }
            $sh  = New-Object -ComObject WScript.Shell
            $lnk = $sh.CreateShortcut($StartupLink)
            $lnk.TargetPath       = $target
            $lnk.WorkingDirectory = $ScriptDir
            if (Test-Path $IconFile) { $lnk.IconLocation = $IconFile }
            $lnk.Save()
        }
        elseif (Test-Path $StartupLink) {
            Remove-Item $StartupLink -Force
        }
    } catch {
        [void][System.Windows.MessageBox]::Show("Could not change the start-with-Windows setting:`n" + $_.Exception.Message, 'MeetBar')
    }
}

# Upgrade from the earlier "Day bar" name: swap its startup shortcut for the new one.
$OldStartupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'Day bar.lnk'
if (Test-Path $OldStartupLink) {
    try { Remove-Item $OldStartupLink -Force } catch { }
    Set-Startup $true
}

# ----------------------------- SETTINGS WINDOW ------------------------------
# Settings texts come from texts.ini (next to this script). A missing file or key just falls back
# to the built-in English text, so the file can be edited, shortened or deleted safely.
$script:Texts = @{}
try {
    $tf = Join-Path $ScriptDir 'texts.ini'
    if (Test-Path $tf) {
        foreach ($ln in [System.IO.File]::ReadAllLines($tf, [System.Text.Encoding]::UTF8)) {
            $t0 = $ln.Trim()
            if ($t0 -eq '' -or $t0.StartsWith('#') -or $t0.StartsWith(';')) { continue }
            $eq = $t0.IndexOf('=')
            if ($eq -lt 1) { continue }
            $v0 = $t0.Substring($eq + 1).Trim()
            if ($v0 -ne '') { $script:Texts[$t0.Substring(0, $eq).Trim()] = $v0 }
        }
    }
} catch { }
function T([string]$key, [string]$default) {
    if ($script:Texts.ContainsKey($key)) { return [string]$script:Texts[$key] }
    return $default
}

function Add-SettingRow([string]$label, $control) {
    $row = New-Object System.Windows.Controls.DockPanel
    $row.Margin = New-Object System.Windows.Thickness(0, 3, 0, 3)
    $l = New-Object System.Windows.Controls.TextBlock
    $l.Text  = $label
    $l.Width = 250
    $l.TextWrapping = 'Wrap'
    $l.VerticalAlignment = 'Center'
    [void]$row.Children.Add($l)
    [void]$row.Children.Add($control)
    [void]$script:Ui.Panel.Children.Add($row)
    $script:Ui['LastRow'] = $row
}

function Add-SettingCombo([string]$key, [string]$label, $values, $selected) {
    $c = New-Object System.Windows.Controls.ComboBox
    $c.Width = 110
    $c.HorizontalAlignment = 'Left'
    foreach ($v in $values) { [void]$c.Items.Add($v) }
    $c.SelectedItem = $selected
    if ($c.SelectedIndex -lt 0) { $c.SelectedIndex = 0 }
    $script:Ui[$key] = $c
    Add-SettingRow $label $c
}

function Add-SettingNumber([string]$key, [string]$label, $value) {
    # A box that only takes whole numbers (anything else, including pasted text, is removed).
    $t = New-Object System.Windows.Controls.TextBox
    $t.Width = 70
    $t.MaxLength = 4
    $t.HorizontalAlignment = 'Left'
    $t.Text = [string]$value
    $t.Add_TextChanged({
        param($snd, $ea)
        $clean = ($snd.Text -replace '[^0-9]', '')
        if ($clean -ne $snd.Text) { $snd.Text = $clean; $snd.CaretIndex = $snd.Text.Length }
    })
    $script:Ui[$key] = $t
    Add-SettingRow $label $t
}

function Read-IntBox($box, [int]$current, [int]$min, [int]$max) {
    $v = 0
    if ([int]::TryParse([string]$box.Text, [ref]$v)) { return [Math]::Max($min, [Math]::Min($v, $max)) }
    return $current
}

function Add-SettingText([string]$key, [string]$label, [string]$value) {
    $t = New-Object System.Windows.Controls.TextBox
    $t.Width = 110
    $t.HorizontalAlignment = 'Left'
    $t.Text = $value
    $script:Ui[$key] = $t
    Add-SettingRow $label $t
}

function Add-SettingColor([string]$key, [string]$label, [string]$value) {
    # A hex box plus a small colour square: the square shows the colour and opens the Windows colour picker.
    $t = New-Object System.Windows.Controls.TextBox
    $t.Width = 90
    $t.Text = $value
    $sw = New-Object System.Windows.Controls.Button
    $sw.Width = 30
    $sw.Height = 22
    $sw.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $sw.ToolTip = 'Pick a colour'
    $sw.Tag = $t
    $t.Tag = $sw
    if ($value -match '^#[0-9a-fA-F]{6}$') { $sw.Background = New-Brush $value }
    $t.Add_TextChanged({
        param($snd, $ea)
        $v = $snd.Text.Trim()
        if ($v -match '^#[0-9a-fA-F]{6}$') { $snd.Tag.Background = New-Brush $v }
    })
    $sw.Add_Click({
        param($snd, $ea)
        try {
            $box = $snd.Tag
            $cd = New-Object System.Windows.Forms.ColorDialog
            $cd.FullOpen = $true
            $cd.AnyColor = $true
            $cur = $box.Text.Trim()
            if ($cur -match '^#([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$') {
                $cd.Color = [System.Drawing.Color]::FromArgb([Convert]::ToInt32($matches[1], 16), [Convert]::ToInt32($matches[2], 16), [Convert]::ToInt32($matches[3], 16))
            }
            # Owned by the settings window, so the picker does not open behind it.
            $nw = New-Object System.Windows.Forms.NativeWindow
            $nw.AssignHandle((New-Object System.Windows.Interop.WindowInteropHelper($script:Ui.Dialog)).Handle)
            $res = $cd.ShowDialog($nw)
            $nw.ReleaseHandle()
            if ($res -eq [System.Windows.Forms.DialogResult]::OK) {
                $c = $cd.Color
                $box.Text = ('#{0:x2}{1:x2}{2:x2}' -f $c.R, $c.G, $c.B)
            }
        } catch { Log-Error 'ColorPicker' $_ }
    })
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    [void]$sp.Children.Add($t)
    [void]$sp.Children.Add($sw)
    $script:Ui[$key] = $t
    Add-SettingRow $label $sp
}

function Add-SettingCheck([string]$key, [string]$label, [bool]$value) {
    $c = New-Object System.Windows.Controls.CheckBox
    $lt = New-Object System.Windows.Controls.TextBlock
    $lt.Text = $label
    $lt.TextWrapping = 'Wrap'
    $c.Content   = $lt
    $c.IsChecked = $value
    $c.Margin    = New-Object System.Windows.Thickness(0, 4, 0, 4)
    $script:Ui[$key] = $c
    [void]$script:Ui.Panel.Children.Add($c)
}

function Add-SettingHeading([string]$text) {
    $h = New-Object System.Windows.Controls.TextBlock
    $h.Text = $text
    $h.TextWrapping = 'Wrap'
    $h.FontWeight = [System.Windows.FontWeights]::SemiBold
    $h.Margin = New-Object System.Windows.Thickness(0, 12, 0, 4)
    [void]$script:Ui.Panel.Children.Add($h)
}

$ColorKeys = @(
    @('ColorFree', 'Free'), @('ColorAccepted', 'Accepted'), @('ColorTentative', 'Tentative'),
    @('ColorNoResponse', 'Not responded'), @('ColorOof', 'Out of office'), @('ColorFocus', 'Focus time')
)

function Save-FromSettingsWindow {
    $u  = $script:Ui
    $sh = [int]$u.StartHour.SelectedIndex          # items are hours 0..23
    $eh = [int]$u.EndHour.SelectedIndex + 1        # items are hours 1..24
    if ($eh -le $sh) { $eh = [Math]::Min($sh + 1, 24) }
    $S.StartHour      = $sh
    $S.EndHour        = $eh
    $S.AlertMinutes   = Read-IntBox $u.AlertMinutes $S.AlertMinutes 0 120
    $S.RefreshSeconds = Read-IntBox $u.RefreshSeconds $S.RefreshSeconds 15 3600
    $S.ShowNames       = [bool]$u.ShowNames.IsChecked
    $S.ShowFocus       = [bool]$u.ShowFocus.IsChecked
    $S.ShowTimeInLabel = [bool]$u.ShowTimeInLabel.IsChecked
    $S.CompressPast    = [bool]$u.CompressPast.IsChecked
    $S.HoverExpand     = [bool]$u.HoverExpand.IsChecked
    $S.HoverPopup      = [bool]$u.HoverPopup.IsChecked
    $S.PopupActiveOnly = [bool]$u.PopupActiveOnly.IsChecked
    $S.SoundPing       = [bool]$u.SoundPing.IsChecked
    $S.MoodMessages    = [bool]$u.MoodMessages.IsChecked
    $S.BalanceAutoClose = [bool]$u.BalanceAutoClose.IsChecked
    $S.BalanceSeconds  = Read-IntBox $u.BalanceSeconds $S.BalanceSeconds 3 600
    $cdSel = [int]$u.Countdown.SelectedIndex
    $cdKeys2 = @('off', 'bar', 'tray', 'both')
    if ($cdSel -ge 0 -and $cdSel -lt 4) { $S.Countdown = $cdKeys2[$cdSel] }
    $S.NowGlow         = [bool]$u.NowGlow.IsChecked
    $S.NowPulse        = [bool]$u.NowPulse.IsChecked
    $S.PulseMinutes    = Read-IntBox $u.PulseMinutes $S.PulseMinutes 1 60
    $S.SmoothNow       = [bool]$u.SmoothNow.IsChecked
    $S.FridayMode      = [bool]$u.FridayMode.IsChecked
    $S.FridayAutoClose = [bool]$u.FridayAutoClose.IsChecked
    $S.FridaySeconds   = Read-IntBox $u.FridaySeconds $S.FridaySeconds 3 3600
    $S.ConfettiSeconds = Read-IntBox $u.ConfettiSeconds $S.ConfettiSeconds 1 30
    $script:FridayDismissed = $false; $script:FridayShownAt = $null
    $S.FreeStreak      = [bool]$u.FreeStreak.IsChecked
    $S.BalanceConfetti = [bool]$u.BalanceConfetti.IsChecked
    $S.SlowWhenHidden  = [bool]$u.SlowWhenHidden.IsChecked
    $tix = [int]$u.Theme.SelectedIndex
    if ($tix -ge 0 -and $tix -lt $script:ThemeKeys.Count) { $S.Theme = $script:ThemeKeys[$tix] }
    if ($S.CompressPast -and $S.HoverExpand) { $S.HoverExpand = $false }
    $script:HoverIdx = -1
    Hide-Popup
    $S.DimWhenIdle     = [bool]$u.DimWhenIdle.IsChecked
    $S.BalanceMode     = [bool]$u.BalanceMode.IsChecked
    $S.Time24Hour      = [bool]$u.Time24Hour.IsChecked
    $S.IdleSeconds     = Read-IntBox $u.IdleSeconds $S.IdleSeconds 1 600
    $S.PastFade        = [double]([int]$u.PastFade.SelectedItem) / 100.0
    $S.HideFullScreen  = [bool]$u.HideFullScreen.IsChecked
    $S.HideFromCapture = [bool]$u.HideFromCapture.IsChecked
    $S.ClickThrough    = [bool]$u.ClickThrough.IsChecked
    $mode = [string]$u.Mode.SelectedItem
    $S.Docked = ($mode -like 'Docked*')
    if ($mode -eq 'Docked at top') { $S.DockEdge = 'top' } elseif ($S.Docked) { $S.DockEdge = 'bottom' }
    foreach ($pair in $ColorKeys) {
        $v = $u[$pair[0]].Text.Trim()
        if ($v -match '^#[0-9a-fA-F]{6}$') { $S[$pair[0]] = $v }
    }
    Set-Startup ([bool]$u.Startup.IsChecked)
    Save-Settings
    Update-TimelineChecks
    Update-TrayChecks
    Apply-WindowFlags
    Wake-Bar
    Apply-Opacity
    Apply-Mode
    Refresh-All
}

function Show-Settings {
    $dlg = New-Object System.Windows.Window
    $dlg.Title = (T 'WindowTitle' 'MeetBar settings')
    $dlg.SizeToContent = 'Height'
    $dlg.Width = 640
    $dlg.ResizeMode = 'NoResize'
    $dlg.Topmost = $true
    $dlg.WindowStartupLocation = 'CenterScreen'
    if ($script:WpfIcon) { $dlg.Icon = $script:WpfIcon }

    $panel = New-Object System.Windows.Controls.StackPanel
    $panel.Margin = New-Object System.Windows.Thickness(18, 10, 18, 16)
    $script:Ui = @{ Panel = $panel; Dialog = $dlg }

    Add-SettingHeading (T 'HeadingHoursShownOnTheBar' 'Hours shown on the bar')
    Add-SettingCheck 'Time24Hour' (T 'Time24Hour' 'Use 24-hour clock (untick for AM/PM)') $S.Time24Hour
    Add-SettingCombo 'StartHour' (T 'StartHour' 'Day starts at') @(0..23 | ForEach-Object { Fmt-Hour $_ }) (Fmt-Hour ([int]$S.StartHour))
    Add-SettingCombo 'EndHour' (T 'EndHour' 'Day ends at') @(1..24 | ForEach-Object { Fmt-Hour $_ }) (Fmt-Hour ([int]$S.EndHour))
    $script:Ui.Time24Hour.Add_Click({
        # Relabel the hour lists at once when the format is switched.
        $u = $script:Ui
        $si = $u.StartHour.SelectedIndex
        $ei = $u.EndHour.SelectedIndex
        $S.Time24Hour = [bool]$u.Time24Hour.IsChecked
        $u.StartHour.Items.Clear()
        foreach ($h in 0..23) { [void]$u.StartHour.Items.Add((Fmt-Hour $h)) }
        $u.EndHour.Items.Clear()
        foreach ($h in 1..24) { [void]$u.EndHour.Items.Add((Fmt-Hour $h)) }
        $u.StartHour.SelectedIndex = $si
        $u.EndHour.SelectedIndex   = $ei
    })
    Add-SettingNumber 'RefreshSeconds' (T 'RefreshSeconds' 'Check Outlook every (seconds)') $S.RefreshSeconds

    Add-SettingHeading (T 'HeadingMeetingsAndAlerts' 'Meetings and alerts')
    Add-SettingNumber 'AlertMinutes' (T 'AlertMinutes' 'Heads-up before start (minutes)') $S.AlertMinutes
    Add-SettingCheck 'SoundPing' (T 'SoundPing' 'Play a soft chime 1 minute before a meeting') $S.SoundPing
    $cdKeys  = @('off', 'bar', 'tray', 'both')
    $cdNames = @('Off', 'On the bar', 'In the tray icon tooltip', 'On the bar and tray')
    $cdi = [Array]::IndexOf($cdKeys, [string]$S.Countdown)
    if ($cdi -lt 0) { $cdi = 0 }
    Add-SettingCombo 'Countdown' (T 'Countdown' 'Show time until the next meeting') $cdNames $cdNames[$cdi]
    $script:Ui.Countdown.Width = 170
    Add-SettingCheck 'ShowNames' (T 'ShowNames' 'Show meeting names on the bar') $S.ShowNames
    Add-SettingCheck 'ShowTimeInLabel' (T 'ShowTimeInLabel' 'Show the start time before each meeting name') $S.ShowTimeInLabel
    Add-SettingCheck 'ShowFocus' (T 'ShowFocus' 'Show Focus time blocks') $S.ShowFocus
    Add-SettingCombo 'PastFade' (T 'PastFade' 'Fade past meetings (%)') @(0, 25, 40, 55, 70, 85) ([int][Math]::Round($S.PastFade * 100))

    Add-SettingHeading (T 'HeadingHoverAndLayout' 'Hover and layout')
    Add-SettingCheck 'CompressPast' (T 'CompressPast' 'Make past time narrower, giving the rest of the day more room') $S.CompressPast
    Add-SettingCheck 'HoverExpand' (T 'HoverExpand' 'Widen a meeting when you point at it (smooth, uses a little more CPU; not together with the option above)') $S.HoverExpand
    Add-SettingCheck 'HoverPopup' (T 'HoverPopup' 'Point at overlapping meetings to see them in a list (uses a little more CPU and memory)') $S.HoverPopup
    Add-SettingCheck 'PopupActiveOnly' (T 'PopupActiveOnly' 'In that list, leave out meetings that are already over') $S.PopupActiveOnly
    $script:Ui.PopupActiveOnly.Margin = New-Object System.Windows.Thickness(24, 4, 0, 4)
    $script:Ui.PopupActiveOnly.IsEnabled = [bool]$S.HoverPopup
    $script:Ui.HoverPopup.Add_Click({ $script:Ui.PopupActiveOnly.IsEnabled = [bool]$script:Ui.HoverPopup.IsChecked })
    $script:Ui.CompressPast.Add_Click({ if ($script:Ui.CompressPast.IsChecked) { $script:Ui.HoverExpand.IsChecked = $false } })
    $script:Ui.HoverExpand.Add_Click({ if ($script:Ui.HoverExpand.IsChecked) { $script:Ui.CompressPast.IsChecked = $false } })

    Add-SettingHeading (T 'HeadingLook' 'Look')
    $themeNow = $script:ThemeNames[0]
    $ti = [Array]::IndexOf($script:ThemeKeys, [string]$S.Theme)
    if ($ti -ge 0) { $themeNow = $script:ThemeNames[$ti] }
    Add-SettingCombo 'Theme' (T 'Theme' 'Colour theme') $script:ThemeNames $themeNow
    $script:Ui.Theme.Width = 200
    Add-SettingCheck 'NowGlow' (T 'NowGlow' 'Soft glow around the "Now" line (slight extra CPU)') $S.NowGlow
    Add-SettingCheck 'NowPulse' (T 'NowPulse' 'Pulse the "Now" line shortly before a meeting') $S.NowPulse
    Add-SettingNumber 'PulseMinutes' (T 'PulseMinutes' 'Start pulsing before (minutes)') $S.PulseMinutes
    $script:Ui['PulseRow'] = $script:Ui['LastRow']
    $script:Ui.PulseRow.Margin = New-Object System.Windows.Thickness(24, 3, 0, 3)
    $script:Ui.PulseRow.IsEnabled = [bool]$S.NowPulse
    $script:Ui.NowPulse.Add_Click({ $script:Ui.PulseRow.IsEnabled = [bool]$script:Ui.NowPulse.IsChecked })
    Add-SettingCheck 'SmoothNow' (T 'SmoothNow' 'Move the "Now" line smoothly instead of in steps') $S.SmoothNow

    Add-SettingHeading (T 'HeadingWorkLifeBalance' 'Work-life balance')
    Add-SettingCheck 'BalanceMode' (T 'BalanceMode' 'Show a fun text message instead of the calendar when you are outside your selected day time') $S.BalanceMode
    Add-SettingCheck 'MoodMessages' (T 'MoodMessages' 'Randomize the fun text message everytime') $S.MoodMessages
    $script:Ui.MoodMessages.Margin = New-Object System.Windows.Thickness(24, 4, 0, 4)
    Add-SettingCheck 'BalanceAutoClose' (T 'BalanceAutoClose' 'Auto-hide the text message (otherwise only clicking the X closes it)') $S.BalanceAutoClose
    $script:Ui.BalanceAutoClose.Margin = New-Object System.Windows.Thickness(24, 4, 0, 4)
    Add-SettingNumber 'BalanceSeconds' (T 'BalanceSeconds' 'Auto-hide after (seconds)') $S.BalanceSeconds
    $script:Ui['SecondsRow'] = $script:Ui['LastRow']
    $script:Ui.SecondsRow.Margin = New-Object System.Windows.Thickness(48, 3, 0, 3)
    # The sub-options only apply while the message option is ticked.
    $script:Ui.MoodMessages.IsEnabled = [bool]$S.BalanceMode
    $script:Ui.BalanceAutoClose.IsEnabled = [bool]$S.BalanceMode
    $script:Ui.SecondsRow.IsEnabled = ([bool]$S.BalanceMode -and [bool]$S.BalanceAutoClose)
    $script:Ui.BalanceMode.Add_Click({
        $on = [bool]$script:Ui.BalanceMode.IsChecked
        $script:Ui.MoodMessages.IsEnabled = $on
        $script:Ui.BalanceAutoClose.IsEnabled = $on
        $script:Ui.SecondsRow.IsEnabled = ($on -and [bool]$script:Ui.BalanceAutoClose.IsChecked)
    })
    $script:Ui.BalanceAutoClose.Add_Click({
        $script:Ui.SecondsRow.IsEnabled = ([bool]$script:Ui.BalanceMode.IsChecked -and [bool]$script:Ui.BalanceAutoClose.IsChecked)
    })
    Add-SettingCheck 'FridayMode' (T 'FridayMode' 'Friday mode: "Weekend loading" bar after lunch and confetti at the end of the day') $S.FridayMode
    Add-SettingCheck 'FridayAutoClose' (T 'FridayAutoClose' 'Auto-hide the "Weekend loading" bar (otherwise it stays until the day ends; click it to hide)') $S.FridayAutoClose
    $script:Ui.FridayAutoClose.Margin = New-Object System.Windows.Thickness(24, 4, 0, 4)
    Add-SettingNumber 'FridaySeconds' (T 'FridaySeconds' 'Auto-hide after (seconds)') $S.FridaySeconds
    $script:Ui['FridaySecRow'] = $script:Ui['LastRow']
    $script:Ui.FridaySecRow.Margin = New-Object System.Windows.Thickness(48, 3, 0, 3)
    Add-SettingNumber 'ConfettiSeconds' (T 'ConfettiSeconds' 'Confetti lasts (seconds; click the bar to stop it)') $S.ConfettiSeconds
    $script:Ui['ConfettiRow'] = $script:Ui['LastRow']
    $script:Ui.ConfettiRow.Margin = New-Object System.Windows.Thickness(24, 3, 0, 3)
    $script:Ui.FridayAutoClose.IsEnabled = [bool]$S.FridayMode
    $script:Ui.ConfettiRow.IsEnabled = [bool]$S.FridayMode
    $script:Ui.FridaySecRow.IsEnabled = ([bool]$S.FridayMode -and [bool]$S.FridayAutoClose)
    $script:Ui.FridayMode.Add_Click({
        $on = [bool]$script:Ui.FridayMode.IsChecked
        $script:Ui.FridayAutoClose.IsEnabled = $on
        $script:Ui.ConfettiRow.IsEnabled = $on
        $script:Ui.FridaySecRow.IsEnabled = ($on -and [bool]$script:Ui.FridayAutoClose.IsChecked)
    })
    $script:Ui.FridayAutoClose.Add_Click({
        $script:Ui.FridaySecRow.IsEnabled = ([bool]$script:Ui.FridayMode.IsChecked -and [bool]$script:Ui.FridayAutoClose.IsChecked)
    })
    Add-SettingCheck 'FreeStreak' (T 'FreeStreak' 'Cheer message wherever 3 or more free blocks follow each other (shown inside a 3-block range of that free time only)') $S.FreeStreak
    Add-SettingCheck 'BalanceConfetti' (T 'BalanceConfetti' 'Small confetti along the free edge of the bar when a balance or cheer message appears') $S.BalanceConfetti

    Add-SettingHeading (T 'HeadingWindowAndBehaviour' 'Window and behaviour')
    $modeNow = 'Overlay (floats on top)'
    if ($S.Docked) { if ($S.DockEdge -eq 'top') { $modeNow = 'Docked at top' } else { $modeNow = 'Docked above taskbar' } }
    Add-SettingCombo 'Mode' (T 'Mode' 'Position') @('Overlay (floats on top)', 'Docked above taskbar', 'Docked at top') $modeNow
    $script:Ui.Mode.Width = 170
    Add-SettingCheck 'SlowWhenHidden' (T 'SlowWhenHidden' 'Use less CPU while the PC is locked or a full-screen app covers the bar') $S.SlowWhenHidden
    Add-SettingCheck 'DimWhenIdle' (T 'DimWhenIdle' 'Dim the bar when the mouse is away') $S.DimWhenIdle
    Add-SettingNumber 'IdleSeconds' (T 'IdleSeconds' 'Dim after (seconds)') $S.IdleSeconds
    Add-SettingCheck 'HideFullScreen' (T 'HideFullScreen' 'Hide the bar while a full-screen app or video is showing') $S.HideFullScreen
    Add-SettingCheck 'HideFromCapture' (T 'HideFromCapture' 'Hide the bar from screen sharing and screenshots') $S.HideFromCapture
    Add-SettingCheck 'ClickThrough' (T 'ClickThrough' 'Click-through (turn off again from the tray icon)') $S.ClickThrough
    Add-SettingCheck 'Startup' (T 'Startup' 'Start MeetBar with Windows') (Test-Path $StartupLink)

    Add-SettingHeading (T 'HeadingColours' 'Colours (type a hex code such as #2ecc71, or click the colour square; only used by the first two themes)')
    foreach ($pair in $ColorKeys) { Add-SettingColor $pair[0] (T $pair[0] $pair[1]) ([string]$S[$pair[0]]) }

    $buttons = New-Object System.Windows.Controls.StackPanel
    $buttons.Orientation = 'Horizontal'
    $buttons.HorizontalAlignment = 'Right'
    $buttons.Margin = New-Object System.Windows.Thickness(0, 16, 0, 0)
    $ok = New-Object System.Windows.Controls.Button
    $ok.Content = (T 'ButtonSave' 'Save')
    $ok.Width = 80
    $ok.IsDefault = $true
    $ok.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $ok.Add_Click({ Save-FromSettingsWindow; $script:Ui.Dialog.Close() })
    $cancel = New-Object System.Windows.Controls.Button
    $cancel.Content = (T 'ButtonCancel' 'Cancel')
    $cancel.Width = 80
    $cancel.IsCancel = $true
    $cancel.Add_Click({ $script:Ui.Dialog.Close() })
    [void]$buttons.Children.Add($ok)
    [void]$buttons.Children.Add($cancel)
    [void]$panel.Children.Add($buttons)

    # Scrolls if the window would be taller than the screen.
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.VerticalScrollBarVisibility = 'Auto'
    $sv.HorizontalScrollBarVisibility = 'Disabled'
    $sv.Content = $panel
    $dlg.MaxHeight = [Math]::Max(400.0, [System.Windows.SystemParameters]::WorkArea.Height * 0.92)
    $dlg.Content = $sv
    [void]$dlg.ShowDialog()
}

# ----------------------------- MOUSE ----------------------------------------
$window.Add_MouseLeftButtonDown({
    param($snd, $ea)
    $tag = ''
    $src = $ea.OriginalSource
    if ($src -is [System.Windows.FrameworkElement] -and $src.Tag) { $tag = [string]$src.Tag }

    if ($tag -eq 'today') { Set-DayOffset 0; return }
    if ($ea.ClickCount -ge 1 -and $script:ConfettiLayer) { Stop-Confetti; return }
    if ($tag -eq 'friday-close') { $script:FridayDismissed = $true; Draw-Bar; return }
    if ($tag -eq 'balance-close') { $script:BalanceDismissed = $true; Stop-EdgeConfetti; Draw-Bar; return }
    if ($tag -like 'join:*') {
        $i = [int]$tag.Substring(5)
        if ($i -ge 0 -and $i -lt $script:Events.Count) { Open-Join ([string]$script:Events[$i].JoinUrl) }
        return
    }
    if ($ea.ClickCount -ge 2 -and $tag -eq 'balance') { return }
    if ($ea.ClickCount -ge 2) {
        if ($tag -like 'ev:*') { Open-Meeting ([int]$tag.Substring(3)) }
        else { New-MeetingAt ($ea.GetPosition($canvas).X) }
        return
    }
    if ($S.Docked) {
        # Docked: the bar cannot be dragged freely. Hold and release on another
        # monitor to move it to the same edge there.
        $script:DockDrag = $true
        $window.Cursor = [System.Windows.Input.Cursors]::SizeAll
        [void]$window.CaptureMouse()
        return
    }
    try { $window.DragMove() } catch { }
    Move-ToScreen ''
    Draw-Bar
})

$window.Add_MouseLeftButtonUp({
    if (-not $script:DockDrag) { return }
    $script:DockDrag = $false
    $window.ReleaseMouseCapture()
    $window.Cursor = $null
    if (-not $S.Docked) { return }
    try {
        $target = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
        if ($target.DeviceName -ne (Get-DockScreen).DeviceName) { Move-DockedTo $target }
    } catch { }
})

# Mouse wheel: look at the next / previous day.
$window.Add_MouseWheel({
    param($snd, $ea)
    if ($ea.Delta -lt 0) { Set-DayOffset ($script:DayOffset + 1) } else { Set-DayOffset ($script:DayOffset - 1) }
})

$window.Add_MouseEnter({ Wake-Bar })
$window.Add_MouseMove({
    param($snd, $ea)
    if (-not ($S.HoverExpand -or $S.HoverPopup)) { return }
    if ($script:DockDrag -or $script:HiddenFs -or $grip.IsMouseCaptured) { return }
    $idx = -1
    $src = $ea.OriginalSource
    if ($src -is [System.Windows.FrameworkElement] -and $src.Tag) {
        $tg = [string]$src.Tag
        if ($tg -like 'ev:*') { $idx = [int]$tg.Substring(3) }
        elseif ($tg -like 'join:*') { return }       # on a Join pill: keep things as they are
    }
    try { Pointer-Over $idx } catch { Log-Error 'Pointer' $_ }
})
$window.Add_MouseLeave({ Pointer-Over -1 })

# Drag the bottom edge to resize vertically.
$grip.Add_MouseLeftButtonDown({
    param($snd, $ea)
    $script:ResizeStartY = [System.Windows.Forms.Cursor]::Position.Y
    $script:ResizeStartH = $S.BarHeight
    $gr = Get-BarRectPx
    $script:ResizeScale = Get-ScaleAt ([int]$gr[0] + 1) ([int]$gr[1] + 1)
    [void]$grip.CaptureMouse()
    $ea.Handled = $true
})
$grip.Add_MouseMove({
    if ($grip.IsMouseCaptured) {
        $dy = ([System.Windows.Forms.Cursor]::Position.Y - $script:ResizeStartY) / $script:ResizeScale
        Set-BarHeight ($script:ResizeStartH + $dy)
    }
})
$grip.Add_MouseLeftButtonUp({
    param($snd, $ea)
    if ($grip.IsMouseCaptured) {
        $grip.ReleaseMouseCapture()
        Move-ToScreen ''
        Draw-Bar
    }
    $ea.Handled = $true
})

# ----------------------------- RIGHT-CLICK MENU -----------------------------
function New-MenuItem([string]$header, [scriptblock]$action) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = $header
    if ($action) { $mi.Add_Click($action) }
    return $mi
}
$menu = New-Object System.Windows.Controls.ContextMenu

$miHeight = New-MenuItem 'Height' $null
[void]$miHeight.Items.Add((New-MenuItem 'Thin'       { Set-BarHeight 28; Move-ToScreen '' }))
[void]$miHeight.Items.Add((New-MenuItem 'Medium'     { Set-BarHeight 40; Move-ToScreen '' }))
[void]$miHeight.Items.Add((New-MenuItem 'Tall'       { Set-BarHeight 64; Move-ToScreen '' }))
[void]$miHeight.Items.Add((New-MenuItem 'Extra tall' { Set-BarHeight 96; Move-ToScreen '' }))

$miStart    = New-MenuItem 'Start time' $null
$miEnd      = New-MenuItem 'End time' $null
$miTimeline = New-MenuItem 'Timeline' $null

function Update-TimelineChecks {
    foreach ($mi in $miStart.Items) { $mi.IsChecked = ([int]$mi.Tag -eq $S.StartHour) }
    foreach ($mi in $miEnd.Items)   { $mi.IsChecked = ([int]$mi.Tag -eq $S.EndHour) }
    foreach ($mi in $miStart.Items) { $mi.Header = Fmt-Hour ([int]$mi.Tag) }
    foreach ($mi in $miEnd.Items)   { $mi.Header = Fmt-Hour ([int]$mi.Tag) }
    $miTimeline.Header = ("Timeline (" + (Fmt-Hour ([int]$S.StartHour)) + " - " + (Fmt-Hour ([int]$S.EndHour)) + ")")
}

function Set-Timeline([int]$start, [int]$end, [string]$changed) {
    # Keep at least one hour on the bar: the other end moves if needed.
    if ($end -le $start) {
        if ($changed -eq 'start') { $end = [Math]::Min($start + 1, 24) } else { $start = [Math]::Max($end - 1, 0) }
    }
    $S.StartHour = $start
    $S.EndHour   = $end
    Update-TimelineChecks
    Save-Settings
    Draw-Bar
}

for ($h = 0; $h -le 23; $h++) {
    $mi = New-MenuItem (Fmt-Hour $h) { param($snd, $ea) Set-Timeline ([int]$snd.Tag) ([int]$S.EndHour) 'start' }
    $mi.Tag = $h
    [void]$miStart.Items.Add($mi)
}
for ($h = 1; $h -le 24; $h++) {
    $mi = New-MenuItem (Fmt-Hour $h) { param($snd, $ea) Set-Timeline ([int]$S.StartHour) ([int]$snd.Tag) 'end' }
    $mi.Tag = $h
    [void]$miEnd.Items.Add($mi)
}
[void]$miTimeline.Items.Add($miStart)
[void]$miTimeline.Items.Add($miEnd)
Update-TimelineChecks

[void]$menu.Items.Add((New-MenuItem 'Refresh now' { Refresh-All }))
[void]$menu.Items.Add((New-MenuItem 'Back to today' { Set-DayOffset 0 }))
[void]$menu.Items.Add((New-MenuItem 'Next day' { Set-DayOffset ($script:DayOffset + 1) }))
[void]$menu.Items.Add((New-Object System.Windows.Controls.Separator))
$miMode    = New-MenuItem 'Mode' $null
$miDockBot = New-MenuItem 'Docked above taskbar (apps stop at the bar)' { $S.Docked = $true; $S.DockEdge = 'bottom'; Save-Settings; Apply-Mode }
$miDockTop = New-MenuItem 'Docked at top (apps stop at the bar)' { $S.Docked = $true; $S.DockEdge = 'top'; Save-Settings; Apply-Mode }
$miOverlay = New-MenuItem 'Overlay (floats on top of apps)' { $S.Docked = $false; Save-Settings; Apply-Mode }
[void]$miMode.Items.Add($miDockBot)
[void]$miMode.Items.Add($miDockTop)
[void]$miMode.Items.Add($miOverlay)
function Update-ModeChecks {
    $miDockBot.IsChecked = ($S.Docked -and $S.DockEdge -ne 'top')
    $miDockTop.IsChecked = ($S.Docked -and $S.DockEdge -eq 'top')
    $miOverlay.IsChecked = (-not $S.Docked)
}
Update-ModeChecks

[void]$menu.Items.Add($miMode)
[void]$menu.Items.Add($miTimeline)
[void]$menu.Items.Add($miHeight)
[void]$menu.Items.Add((New-MenuItem 'Reset position (dock above taskbar, main monitor)' { Reset-Position }))
[void]$menu.Items.Add((New-MenuItem 'Snap to top of this monitor'    { Move-ToScreen 'top'; Draw-Bar }))
[void]$menu.Items.Add((New-MenuItem 'Snap to bottom of this monitor' { Move-ToScreen 'bottom'; Draw-Bar }))
[void]$menu.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$menu.Items.Add((New-MenuItem 'Settings...' { Show-Settings }))
[void]$menu.Items.Add((New-MenuItem 'Exit' { $window.Close() }))
$window.ContextMenu = $menu

# ----------------------------- TRAY ICON ------------------------------------
$script:Tray = $null
$script:TrayClickThrough = $null
function Update-TrayChecks {
    if ($script:TrayClickThrough) { $script:TrayClickThrough.Checked = [bool]$S.ClickThrough }
}
try {
    $script:Tray = New-Object System.Windows.Forms.NotifyIcon
    if (Test-Path $IconFile) { $script:Tray.Icon = New-Object System.Drawing.Icon($IconFile) }
    else { $script:Tray.Icon = [System.Drawing.SystemIcons]::Application }
    $script:Tray.Text = ('MeetBar ' + $AppVersion + ' (DPI: ' + $script:DpiMode + ')')
    $cms = New-Object System.Windows.Forms.ContextMenuStrip
    $script:TrayClickThrough = $cms.Items.Add('Click-through')
    $script:TrayClickThrough.Add_Click({
        $S.ClickThrough = -not $S.ClickThrough
        Update-TrayChecks
        Save-Settings
        Apply-WindowFlags
    })
    $tiSettings = $cms.Items.Add('Settings...')
    $tiSettings.Add_Click({ Show-Settings })
    $tiReset = $cms.Items.Add('Reset position (dock above taskbar)')
    $tiReset.Add_Click({ Reset-Position })
    $tiRefresh = $cms.Items.Add('Refresh now')
    $tiRefresh.Add_Click({ Refresh-All })
    $tiExit = $cms.Items.Add('Exit')
    $tiExit.Add_Click({ $window.Close() })
    $script:Tray.ContextMenuStrip = $cms
    Update-TrayChecks
    $script:Tray.Visible = $true
} catch { }

# ----------------------------- START ----------------------------------------
# Rough starting geometry; the exact, per-monitor placement happens once the window exists.
$primary = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$window.Left  = $primary.Left / $Scale
$window.Top   = $primary.Top / $Scale
$window.Width = $primary.Width / $Scale
Update-Theme

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(15)
$timer.Add_Tick({ On-Tick })

$fsTimer = New-Object System.Windows.Threading.DispatcherTimer
$fsTimer.Interval = [TimeSpan]::FromSeconds(1)
$fsTimer.Add_Tick({ Check-FullScreen })

$dockTimer = New-Object System.Windows.Threading.DispatcherTimer
$dockTimer.Interval = [TimeSpan]::FromSeconds(2)
$dockTimer.Add_Tick({ Check-Dock })

$idleTimer = New-Object System.Windows.Threading.DispatcherTimer
$idleTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$idleTimer.Add_Tick({ Check-Idle })

$window.Add_Loaded({
  try {
    try { $script:Hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle } catch { }
    # Pinning to the taskbar should pin MeetBar (and its icon), not PowerShell.
    try {
        if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) {
            $exe = Join-Path $ScriptDir 'MeetBar.exe'
            if (Test-Path $exe) { $rel = '"' + $exe + '"' }
            else { $rel = 'powershell.exe -NoProfile -STA -WindowStyle Hidden -File "' + $PSCommandPath + '"' }
            $ico = $exe
            if (Test-Path $IconFile) { $ico = $IconFile }
            [void][MeetBarNative]::SetRelaunch($script:Hwnd, 'MeetBar.Overlay', $rel, ($ico + ',0'), 'MeetBar')
        }
    } catch { }
    # Start where it was last (if that spot still exists), otherwise top of the main monitor.
    $pt  = Get-StartPoint
    if ($script:StartRecovered) { $S.Docked = $true; $S.DockEdge = 'bottom' }
    $sc0 = Get-ScaleAt ($pt[0] + 1) ($pt[1] + 1)
    Place-Bar $pt[0] $pt[1] 400 ([int][Math]::Round($S.BarHeight * $sc0))
    Apply-WindowFlags
    Apply-Opacity
    Apply-Mode
    Refresh-All
    # Re-check the placement shortly after start, once Windows has settled the scaling.
    $script:SettleTimer.Start()
    $script:EdgeArm.Start()
    # Never start somewhere that is not on any monitor.
    try {
        $rr = Get-BarRectPx; $onScreen = $false
        foreach ($sc2 in [System.Windows.Forms.Screen]::AllScreens) {
            $ib = $sc2.Bounds
            if ($rr[0] -lt $ib.Right -and $rr[2] -gt $ib.Left -and $rr[1] -lt $ib.Bottom -and $rr[3] -gt $ib.Top) { $onScreen = $true }
        }
        if (-not $onScreen) { Reset-Position }
    } catch { }
    $timer.Start()
    $fsTimer.Start()
    $idleTimer.Start()
    $dockTimer.Start()
  } catch { Log-Error 'Start-up' $_ }
})
$window.Add_SizeChanged({ Draw-Bar })
$window.Add_Closing({
    # Give the reserved screen space back.
    if ($script:NativeOk -and $script:Hwnd -ne [IntPtr]::Zero) { try { [MeetBarNative]::Undock($script:Hwnd) } catch { } }
})
$window.Add_Closed({
    $timer.Stop()
    $fsTimer.Stop()
    $idleTimer.Stop()
    $dockTimer.Stop()
    foreach ($tm in $script:Toasts) { try { $tm.Stop(); $tm.Tag.Close() } catch { } }
    if ($script:Tray) { try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch { } }
})

[void]$window.ShowDialog()

}
catch {
    $msg = (Get-Date).ToString('s') + '  ' + $_.Exception.Message + "`r`n" + $_.ScriptStackTrace
    try { Add-Content -Path $ErrorLog -Value $msg } catch { }
    throw
}
