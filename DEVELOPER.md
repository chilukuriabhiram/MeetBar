# MeetBar - developer and handoff notes

Read this first if you are changing MeetBar, or if you are an AI assistant
asked to help change it.

## What it is

A Windows desktop bar (WPF, driven by one PowerShell script) that draws the
current day's calendar as a horizontal strip of 30-minute blocks. Data comes
from the classic Outlook desktop app through its COM interface. It can dock
like the taskbar (an "appbar") or float as an overlay.

## Hard constraints (why it looks the way it does)

- Must run on a locked-down corporate Windows PC: no installs, no admin, no
  network calls, no stored credentials. Hence PowerShell + WPF + COM only.
- The "new Outlook" has no COM interface; only classic Outlook works.
- Must work on multi-monitor setups with different display scaling per monitor.
- MeetBar.ps1 must stay **ASCII only**. Windows PowerShell 5.1 reads a script
  without a byte-order mark as the legacy ANSI code page and garbles other
  characters. Use `[char]0xE72B` style escapes for symbols.

## Files

| File | Purpose |
|---|---|
| `MeetBar.ps1` | The whole app (about 1,400 lines). |
| `MeetBar.cs` | Tiny launcher; starts `MeetBar.ps1` hidden so no console window shows. |
| `build_exe.bat` | Builds `MeetBar.exe` from `MeetBar.cs` with the .NET Framework compiler shipped in Windows. |
| `reset_position.bat` | Emergency reset of the saved position; restarts MeetBar docked on the main monitor. |
| `run.bat` | Fallback launcher (checks PowerShell execution policy first). |
| `meetbar.ico` | App icon. The alternative icons (`icons\`) and `choose_icon.bat` stay in the source folder and are not part of release zips. |
| `meetbar_settings.json` | User settings, created at runtime. Not in git. |
| `meetbar_error.log` | Written only if the script crashes. Not in git. |
| `package.bat` | Makes a distributable zip. |

## Layout of MeetBar.ps1 (top to bottom)

1. **Constants and paths.**
2. **Native helpers** - a C# class `MeetBarNative` compiled with `Add-Type`:
   per-monitor DPI awareness, `SHAppBarMessage` docking, `SetWindowPos`,
   `GetWindowRect`, per-monitor scale lookup, full-screen detection, taskbar
   identity (AppUserModelID).
3. **Settings** - the `$S` hashtable of defaults, `Load-Settings`, `Save-Settings`.
4. **State and colour helpers** - `Get-LightColor` (dimmed past colours),
   `New-Fill` (gradient for a meeting that is partly in the past), theme.
5. **Outlook** - `Update-Events` reads today's items; `Get-JoinUrl`, `Open-Meeting`,
   `New-MeetingAt`.
6. **Window and geometry** - `Get-BarRectPx`, `Place-Bar`, `Dock-Bar`,
   `Move-ToScreen`, `Apply-Mode`, `Apply-Opacity`, `Check-Idle`.
7. **Drawing** - `Draw-Bar` renders everything into a WPF Canvas: date block,
   free-time pills, meeting pills (with lanes for overlaps), now line, Join pills.
8. **Alerts** - heads-up toast and pulse.
9. **Settings window, mouse handlers, right-click menu, tray icon.**
10. **Start-up** - creates timers, shows the window.

## Key design decisions

- **Geometry is in physical pixels.** The process is made per-monitor DPI aware
  before any window exists; the bar is positioned with `SetWindowPos` and the
  scale of each monitor is read with `GetDpiForMonitor`. Saved position is
  `LeftPx`/`TopPx`. Do not go back to WPF `Left`/`Top` for placement: it
  misplaces the bar on monitors with different scaling.
- **Docked mode** uses the appbar API (`ABM_NEW`, `QUERYPOS`, `SETPOS`, `REMOVE`).
  The bar is only ever on the top or bottom edge of a monitor, and is removed
  from the appbar list on exit.
- **Docked re-check.** Every 2 seconds `Check-Dock` asks Windows (`ABM_QUERYPOS`,
  without applying it) where the bar would now go, and re-docks if that differs from
  the last reserved strip. This handles another appbar (such as the PowerToys Dock)
  appearing or moving after MeetBar started. Re-docking only happens on a difference,
  so two appbars do not keep nudging each other.
- **Single instance:** a named mutex `Local\\MeetBar.SingleInstance` (held by the
  script; also checked by the launcher) stops a second copy and shows a message.
- **Taskbar pinning:** the window gets `RelaunchCommand`, `RelaunchIconResource`,
  `RelaunchDisplayNameResource` and the AppUserModelID via `SHGetPropertyStoreForWindow`,
  so a pinned icon starts MeetBar.exe with the MeetBar icon, not PowerShell.
- **Work-life balance mode:** `Get-BalanceState` returns '', 'early' or 'late' from the
  clock and `StartHour`/`EndHour`; `Draw-Balance` replaces the timeline (the date block stays).
  The X (tag `balance-close`) sets `BalanceDismissed`, reset whenever the state changes.
- **Dock monitor is remembered by name** (`Get-DockScreen`), not derived from the window
  rectangle: when a window lands on a monitor with different scaling, WPF briefly resizes
  it, so its centre can fall on the wrong monitor.
- **Dock sanity check:** `Dock-Bar` rejects a strip from `ABM_SETPOS` that is the wrong
  height or off the monitor (seen on a monitor with different scaling), logs it to
  `meetbar_error.log` as `dock fallback`, and places the bar from the monitor's work area
  instead (not reserving space, but visible and aligned).
- **Taskbar on other monitors:** for a bottom dock the strip is requested above the real
  taskbar window (`TaskbarTop`), since the appbar query can return a strip under the
  taskbar on a monitor with different scaling.
- **Outlook reconnect:** `Update-Events` retries once after a COM error (RPC unavailable
  etc.) and retries again after about 10 s.
- **Physical vs seen pixels.** On a scaled monitor this process can see scaled coordinates
  (`Screen.Bounds` smaller than the real panel) while `SHAppBarMessage` and the taskbar use
  real pixels. `PhysInfo` returns the monitor's physical rectangle, DPI and taskbar top
  (thread switched to per-monitor awareness); `Dock-Bar` reserves in physical pixels and
  converts the result back (factors kx, ky) before placing the window. `meetbar_dock.log`
  records both. Symptom of getting this wrong: apps stop far above the bar.
- **Time format:** all displayed times go through `Fmt-Time` / `Fmt-Hour` (setting `Time24Hour`), including the hour numbers on the free-time blocks (`Fmt-HourShort`) and the Start/End hour lists in Settings (stored by index).
- **Join pill placement:** right of the now line; flips left when it would pass the end of
  its meeting; always clamped inside the meeting's start and end.
- **Full-screen hiding** (`FullScreenOnMonitor`, checked every second): looks at the top-most real
  window on the bar's monitor, not at the focused window, so a full-screen video on this
  monitor keeps the bar hidden even while you work on another monitor. Maximised windows
  (caption, spill past the edge) do not count.
- **Time to x is a piecewise-linear "warp"** (`Set-Warp`, `Compute-Warp`, `Off-ToFrac`,
  `Frac-ToOff`, `TimeToX`). Plain linear normally; with `CompressPast` the past gets weight
  `$PastShrink`; with `HoverExpand` the hovered meeting gets up to 2.4x (capped at ~45% of
  the bar). Always use `TimeToX` / `TimeToXRaw` / `Frac-ToOff`, never raw proportions.
- **Hover animation** does not redraw. `Draw-Bar` records every positioned element in
  `$script:AnimRecs` (kinds `span`, `now`, `join`); `Animate-Layout` recomputes the warp and
  runs WPF `DoubleAnimation`s on Canvas.Left / Width, which are cheap (composition thread).
  A full `Draw-Bar` per frame would be far too slow in PowerShell. Hover state is
  `$script:HoverIdx` (kept across refreshes by event key); `Pointer-Over` has a 160 ms release
  delay so the pointer can travel to the pop-up.
- **Clash pop-up** (`Show-Popup`): a separate no-activate, tool-window `Window` listing the
  events with the same `Cluster` id (assigned in `Draw-Bar`'s lane loop), placed with
  `MoveTo` in the same pixel space as the toast. It is not an appbar and reserves nothing.
- **Pop-up and Join pills:** `$script:PopupCluster` holds the cluster id of the open pop-up;
  `Sync-JoinPills` collapses the bar's Join pills of that cluster while it is open.
- **Z-order of the now line:** added to the canvas last, so it is above meetings and Join
  pills. Tooltips and the clash pop-up are separate windows and stay above it.
- **Error safety:** `Draw-Bar` is a try/catch wrapper around `Draw-BarCore`; the start-up
  handler, hover and pointer code also catch and call `Log-Error` (writes
  `meetbar_error.log`, capped). An exception in a WPF event handler otherwise closes the
  app silently. Do not use a single-letter .NET date format such as 'h' (needs '%h').
- **Themes:** `Update-Theme` sets Bg/Fg/Edge, `$script:Pal` (kind colours) and the Join and
  other-day colours; draw code reads kind colours through `Get-Pal`, never `$S.Color*` directly.
- **Slow mode:** `Test-Slow` (locked via `IsLocked` or hidden by a full-screen app): `On-Tick` does
  not draw and only reads Outlook every 180 s; a gap over 90 s between ticks means the PC slept.
- **Right-end pills** (Friday mode, free-streak) subtract their width from `$script:ViewWidth`;
  `$script:JoinRight` is the right limit for Join pills.
- **Glow / pulse / glide:** glow layers are plain translucent rectangles (steady); `NowPulse` adds
  an opacity animation to the line (and glow layers) only when the next meeting is within `PulseMinutes`;
  `Apply-Glide` animates the now line from `$script:LastNowX`.
- **Countdown and mood:** `Get-NextMeeting` / `Format-Countdown` feed a right-end pill and
  `Update-TrayText` (tooltip, 63 characters max). `Get-MoodMessage` picks from pools by time of
  day using `$script:MoodSeed`, which changes only when the balance state changes.
- **Releases:** `package.bat` writes `..\MeetBar-releases\MeetBar-<VER>.zip` and refuses to
  overwrite. `upgrade.bat` backs up, copies, keeps settings and icon, rebuilds the exe.
  Keep settings forward compatible: only add keys, rename a key if its meaning changes.
- **Recovery:** if the saved position is not on a connected monitor, or on first
  run, the bar docks above the taskbar on the main monitor.
- **Colour logic:** each meeting gets a "kind" (accepted, tentative, noresponse,
  oof, focus) from Outlook's `ResponseStatus` and `BusyStatus`. Declined,
  cancelled and all-day items are skipped.
- **Past dimming:** past colours are a lighter shade of the same colour, faded
  toward the bar background by `PastFade`.
- **Idle dimming:** a 250 ms timer compares the cursor position with the bar
  rectangle plus a 24 px margin.

## Settings keys (meetbar_settings.json)

`StartHour`, `EndHour`, `BarHeight`, `AlertMinutes`, `RefreshSeconds`,
`ShowNames`, `ShowFocus`, `DimWhenIdle`, `BalanceMode`, `Time24Hour`, `ShowTimeInLabel`, `CompressPast`, `HoverExpand`, `HoverPopup`, `PopupActiveOnly`, `SlowWhenHidden`, `Theme`, `NowGlow`, `SmoothNow`, `NowPulse`, `PulseMinutes`, `FridayMode`, `FreeStreak`, `SoundPing`, `MoodMessages`, `Countdown`, `IdleSeconds`, `PastFade`,
`HideFullScreen`, `HideFromCapture`, `ClickThrough`, `Docked`, `DockEdge`,
`LeftPx`, `TopPx`, and the six `Color*` values.

## Pitfalls that already cost time

- **PowerShell variables are case-insensitive.** `$s` and `$S` are the same
  variable. An event handler written as `param($s, $e)` once overwrote the
  settings table `$S` and blanked the bar. Handlers use `param($snd, $ea)`.
- **Script blocks used as event handlers** run later, so state they touch must
  be in `$script:` scope or a global-ish hashtable like `$S`.
- **`Add-Type` source is compiled once per process;** change the C# helper and
  restart the app.
- **Click-through** makes the bar ignore the mouse, so the tray icon is the only
  way to turn it off. Idle dimming therefore polls the cursor instead of using
  mouse events.

## Not yet verified on real hardware

The development environment for this project could not run Windows or Outlook,
so everything was written and statically checked, then tested by the author on
their own PC. Areas most likely to hide bugs: docking on mixed-scaling
multi-monitor setups, per-monitor DPI behaviour of the WPF window, the Teams
link detection, and Outlook security prompts.

## Roadmap: support for non-classic Outlook

Classic Outlook is the only supported source because it has a local COM
interface. To support the new Outlook, Outlook on the web or other platforms, add
a second data provider that calls Microsoft Graph (`GET /me/calendarView`) and
produces the same event objects (`Subject`, `Start`, `End`, `Kind`, `JoinUrl`)
that `Update-Events` produces today. Drawing, docking, alerts and settings do not
need to change. Graph needs an Entra app registration and consent, which many
organisations restrict, so keep the COM provider as the default.

## Test checklist after any change

1. Starts with `run.bat` and with `MeetBar.exe`; no console window.
2. Colours match Outlook for accepted, tentative and not-responded invites.
3. Dock above taskbar: maximise an app, it stops at the bar. Exit MeetBar: the
   space is released.
4. Overlay: drag to the other monitor; it snaps to that monitor's full width.
5. Docked: drag attempt in the middle of the screen does nothing.
6. With two overlapping Teams meetings, both get a Join pill (labelled with start times).
7. Double-click a meeting opens it in Outlook; double-click free time opens a
   new meeting at that slot.
7. Mouse wheel changes day; the blue date block returns to today.
8. Idle dimming after the set seconds; restores when the cursor is near.
9. Hover the tray icon: shows `PerMonitorV2`.
10. Delete `meetbar_settings.json`: starts docked above the taskbar.

## How to ask an AI assistant for changes

Give it: (1) the whole MeetBar folder, or at least `MeetBar.ps1` and this file;
(2) what you want changed or what is going wrong, in plain words;
(3) your setup: Windows version, classic or new Outlook, number of monitors and
their scaling, docked or overlay mode; (4) for bugs: what you did, what you
expected, what happened, a screenshot, and the contents of `meetbar_error.log`
if it exists; (5) whether the change must keep working with no installs.

Suggested opening message:

> This is MeetBar, a PowerShell/WPF desktop calendar bar for classic Outlook.
> Read DEVELOPER.md and MeetBar.ps1 first. Keep the script ASCII-only and keep
> the no-install, no-network constraints. I want to change: ...
