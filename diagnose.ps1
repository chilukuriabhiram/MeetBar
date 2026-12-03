# Prints what MeetBar needs to know about your monitors and taskbars.
# Run diagnose.bat, then send meetbar_diagnostics.txt.
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class Dg {
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string t);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr m, int t, out uint x, out uint y);
  [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, int f);
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rr, B; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct AB { public uint cb; public IntPtr h; public uint msg; public uint edge; public R rc; public IntPtr lp; }
  [DllImport("shell32.dll")] public static extern IntPtr SHAppBarMessage(uint m, ref AB d);
}
"@
[void][Dg]::SetProcessDpiAwarenessContext([IntPtr](-4))
$o = @()
$o += 'MeetBar diagnostics ' + (Get-Date).ToString('s')
$o += 'Windows: ' + [Environment]::OSVersion.Version
$ab = New-Object Dg+AB
$ab.cb = [System.Runtime.InteropServices.Marshal]::SizeOf($ab)
$st = [int][Dg]::SHAppBarMessage(4, [ref]$ab)
$o += 'Taskbar state flags (1 = auto-hide, 2 = always on top): ' + $st
$o += ''
foreach ($sc in [System.Windows.Forms.Screen]::AllScreens) {
    $pt = New-Object Dg+POINT; $pt.X = $sc.Bounds.Left + 1; $pt.Y = $sc.Bounds.Top + 1
    $m = [Dg]::MonitorFromPoint($pt, 2)
    $dx = [uint32]0; $dy = [uint32]0
    [void][Dg]::GetDpiForMonitor($m, 0, [ref]$dx, [ref]$dy)
    $o += ('Monitor ' + $sc.DeviceName + ' primary=' + $sc.Primary + ' scale=' + [Math]::Round($dx / 96 * 100) + '%')
    $o += ('   bounds=' + $sc.Bounds.Left + ',' + $sc.Bounds.Top + ',' + $sc.Bounds.Right + ',' + $sc.Bounds.Bottom)
    $o += ('   work  =' + $sc.WorkingArea.Left + ',' + $sc.WorkingArea.Top + ',' + $sc.WorkingArea.Right + ',' + $sc.WorkingArea.Bottom)
}
$o += ''
foreach ($n in @('Shell_TrayWnd', 'Shell_SecondaryTrayWnd')) {
    $h = [IntPtr]::Zero
    while (($h = [Dg]::FindWindowEx([IntPtr]::Zero, $h, $n, $null)) -ne [IntPtr]::Zero) {
        $r = New-Object Dg+R
        [void][Dg]::GetWindowRect($h, [ref]$r)
        $o += ($n + ' visible=' + [Dg]::IsWindowVisible($h) + ' rect=' + $r.L + ',' + $r.T + ',' + $r.Rr + ',' + $r.B)
    }
}
$dl = Join-Path $PSScriptRoot 'meetbar_dock.log'
if (Test-Path $dl) { $o += ''; $o += 'Last MeetBar dock log lines:'; $o += (Get-Content $dl -Tail 12) }
$out = Join-Path $PSScriptRoot 'meetbar_diagnostics.txt'
$o | Set-Content -Path $out -Encoding ASCII
$o
