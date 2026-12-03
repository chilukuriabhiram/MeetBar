# Note
If the MeetBar is not launching, or upon executing run.bat if you see below error in CMD, follow the given steps.
Error - "This is a company security setting - Please ask IT whether local scripts can be enabled for you. MeetBar cannot start until then"
Solution"
Open PowerShell (non-admin mode is also fine) and run below 2 commands
- Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
- Get-ChildItem -Recurse "C:\path\to\MeetBar" | Unblock-File
  Replace the "C:\path\to\MeetBar" with the folder path where you extracted the downloaded MeetBar .zip file.

# MeetBar

A slim, always-visible bar for your Windows desktop that shows your day's
meetings at a glance. It reads your calendar from the classic Outlook desktop
app (the same calendar Microsoft Teams uses), so Teams meetings appear
automatically.

- One horizontal bar across the full width of a monitor, split into 30-minute
  blocks (default 11:00-22:00, adjustable).
- MeetBar shows only your **working hours**. The start and end hours you set
  (Settings, or right-click, Timeline) are the whole point: the bar covers just that
  window, so it stays compact and every block is time you can actually use.
- Free time is green, accepted meetings red, tentative yellow. Past time is
  dimmed. A vertical line marks now.
- Dock it above the taskbar so other windows stop at it, or let it float over
  your apps.
- Join a Teams meeting with one click, get a heads-up before meetings start,
  open any meeting in Outlook with a double-click.

Everything runs locally. MeetBar makes no network connections and stores no
credentials; it only talks to the Outlook app already running on your PC.

> Not affiliated with or endorsed by Microsoft. "Microsoft", "Teams" and
> "Outlook" are trademarks of Microsoft Corporation.

## Requirements

- Windows 10 or 11
- **Classic Outlook for Windows** (the "new Outlook" app is not supported; it
  has no local automation interface)
- Windows PowerShell 5.1 (built into Windows). Nothing to install.
- Your organisation must allow local PowerShell scripts to run.

## Install

1. Download the zip from the Releases page and extract it anywhere.
2. Double-click `build_exe.bat` once. It builds `MeetBar.exe` using the C#
   compiler that ships with Windows. (If that is blocked, skip it and use
   `run.bat` instead.)
3. Start `MeetBar.exe` (or `run.bat`).

Keep all the files together in one folder. To start MeetBar with Windows, tick
"Start with Windows" in Settings.

## Using it

| Action | Result |
|---|---|
| Hover a meeting | Name, time and status |
| Double-click a meeting | Opens it in Outlook |
| Double-click free time | New meeting at that time |
| "Join" pill | Appears from 10 minutes before a Teams meeting until it ends; overlapping meetings each get their own, labelled with the start time |
| Mouse wheel over the bar | Next or previous day |
| Click the blue date block | Back to today |
| Drag the bar | Moves it (overlay mode) |
| Drag the bottom edge | Changes the height |
| Right-click | Menu: refresh, timeline, height, mode, settings, exit |
| Tray icon | Settings, refresh, click-through, exit |

**Layout and hover options (all in Settings, all off by default):**

- *Make past time narrower, giving the rest of the day more room:* the past part of the day takes
  less width, so today's remaining meetings get more room. No noticeable load.
- *Widen a meeting when you point at it:* point at a meeting and it grows on both
  sides while the others shrink, with a short animation. Uses a little more CPU while
  animating. Cannot be combined with the option above (switching one on switches the
  other off).
- *Point at overlapping meetings to see them in a list:* point at a block where meetings
  overlap and a list of all of them opens above the bar (below it for a bar at the top),
  with full names and times. If one of them is live or about to start and has a Teams
  link, it has a Join button. The pop-up is a separate window, so it never changes the
  space the bar reserves or moves other apps. Works with either option above.
- *In that list, leave out meetings that are already over:* leaves meetings that are already over
  out of the pop-up list. While the pop-up is open, the Join pills on the bar for that
  block are hidden (the pop-up has its own Join buttons), and return when it closes.
- *Show the start time before each meeting name:* off by default, so more of the name fits.

The now line is always drawn on top of the meetings and the Join pills (only tooltips
and pop-ups appear above it). Join pills are short: `Join`, or `Join 6PM` when several are
shown.

**Time format:** Settings, "Use 24-hour clock" switches every time shown (tooltips,
meeting labels, Join pills, menus) between 14:30 and 2:30 PM.

**Join pill position:** it sits just right of the now line, and moves to the left of
the line when the meeting is nearly over, so it always stays inside its own meeting
and never covers the next one.

**Colours:** green = free, red = accepted or organised by you, yellow =
tentative, orange = not yet responded, purple = out of office, blue = Focus
time. Overlapping meetings are stacked in lanes.

**Docked vs overlay:** In docked mode the bar reserves its strip of screen like
the taskbar does (above the taskbar, or at the top), and can only be moved to
the same edge of another monitor by dragging it there. In overlay mode it floats
on top of everything and can be dragged anywhere. Switch under right-click, Mode.

When another docked bar is added or moves later (the PowerToys Dock, for
example), MeetBar notices within a couple of seconds and re-fits itself, so the
two stack above the taskbar without a gap.

MeetBar does not show a taskbar button or appear in Alt+Tab; use its tray icon.
To start it from the taskbar, pin `MeetBar.exe` itself (right-click the file, Show more
options, Pin to taskbar).

**Work-life balance mode (optional):** in Settings, tick "Show a message instead of the calendar outside your day".
Outside your start and end hours, the timeline is replaced by a message: "You are
too early to work" before the start hour, "Been a long day! Time to go!" after the
end hour. Click the X at the right end of the message to close it and see the
slots and calendar again. It comes back at the next change (for example when the
working day starts or ends). It only applies to today; browsing other days always
shows the calendar.

**Full-screen apps:** while a full-screen video or game is the front window on the
bar's monitor, the bar stays hidden, even if you are working on another monitor.

**Themes (Settings, Look):** Windows light/dark (default), Windows accent colour, High
contrast, Nord, Sunset. Optional soft steady glow around the now line, an optional pulse of
the now line that runs only while a meeting is about to start (from a number of minutes you choose, default 10, faster as it
nears; works with or without the glow), and optional smooth gliding of the now line.

**Work-life balance (Settings):** the balance-mode message, plus optional *Friday mode* (a
"Weekend loading..." bar at the right end of the bar from lunch on Fridays and a short
confetti burst when the day ends) and a *free-streak nudge* (a small label when 3 or more
free blocks in a row begin). *Mood messages* replaces the fixed balance-mode message with a
varied line that fits the time of day (a sub-option of balance mode). The message stays until you click its X, or
tick *Hide the message by itself* and set the seconds. The free-streak cheer is a short text inside a 3-block range of any free time of 3 or more blocks in a row ("Free time - treat yourself!", or "Yay! Free time!" / "No Distractions" when narrow); *Small confetti along the free edge of the bar* (on by default) plays briefly whenever a balance message or the cheer appears, in separate click-through windows that never move other apps. *Friday mode* has the same choices: the "Weekend loading" bar can hide itself after a number of seconds (or click it to hide), and the confetti length is set in seconds (click the bar to stop it). Colours can be typed as hex codes or picked with the colour square next to each box (Windows colour picker). To reword the Settings window, edit `texts.ini` (keep the names left of the `=`), then restart. Minute/second settings are whole-number boxes; for
*Heads-up before start* enter 0 to turn the reminder off.

**Next-meeting countdown (Settings, Meetings and alerts; "Show time until the next meeting"):** "next in 12 min" as a small label at the
right end of the bar, in the tray tooltip, or both.

**Sound:** optionally one soft chime a minute before a meeting (the Windows calendar sound).
It stays quiet while the bar is hidden behind a full-screen app.

**Saving resources:** while the PC is locked or a full-screen app hides the bar, MeetBar
stops drawing and reads Outlook only every 3 minutes; it catches up at once afterwards.

**Dimming:** after a few seconds with the cursor away, the bar dims; it returns
to full strength when the cursor is on or near it.

## Upgrading and going back

Your settings live in `meetbar_settings.json`, which is never part of a release zip, and new
versions only add options, so upgrading keeps everything.

1. Download and unzip the new release anywhere.
2. Double-click `upgrade.bat` in the new folder and type the path of your current MeetBar folder.
   It stops MeetBar, saves the old files to a `backup-<version>` folder inside your folder,
   copies the new version in, keeps your settings and icon, and rebuilds `MeetBar.exe`.
3. To go back, close MeetBar and run `restore.bat` inside that backup folder.

Or simply unzip the new release over the old folder and run `build_exe.bat` again.
Every release stays available as its own zip, so any version can be installed again.
See [CHANGELOG.md](CHANGELOG.md) for what changed and [ROADMAP.md](ROADMAP.md) for ideas.

## Settings

Right-click the bar, then Settings. Hours shown, refresh interval, heads-up
lead time, meeting names, Focus time, past-meeting dimming, idle dimming,
hide behind full-screen apps, hide from screen sharing, click-through, start
with Windows, and all colours. Saved to `meetbar_settings.json`.

## Multiple monitors and display scaling

MeetBar detects each monitor's scaling (100%, 125%, 150%...) automatically.
Hover the tray icon to see the detected mode; "PerMonitorV2" is expected. If the
bar ends up somewhere that no longer exists, it docks above the taskbar on the
main monitor at the next start.

## Troubleshooting

- **Bar invisible, off-screen or misplaced:** right-click the tray icon, choose
  "Reset position". If that is not possible, double-click `reset_position.bat`;
  it restarts MeetBar docked above the taskbar on the main monitor and keeps your
  other settings.
- **Orange dot at the right end of the bar:** Outlook could not be read. Hover
  it for the reason.
- **Outlook asks to allow access:** finding the Teams link reads the meeting
  text, which Outlook can prompt for. Allow it, or ignore the Join pill.
- **Nothing appears:** look for `meetbar_error.log` in the MeetBar folder.
- **"Scripts are not allowed":** your PowerShell execution policy blocks local
  scripts; an administrator has to change that.
- **Antivirus flags MeetBar.exe:** it is a tiny launcher you build yourself from
  `MeetBar.cs`; you can read the source and skip it by using `run.bat`.

## For developers

See [DEVELOPER.md](DEVELOPER.md) for the architecture, design decisions and
known pitfalls.

## Status

Early version, built for personal use. Tested on Windows 11 with classic
Outlook. Bug reports and pull requests are welcome.

## License

MIT. See [LICENSE](LICENSE).

## Screenshots

> The images below are illustrations drawn from MeetBar's own layout and colours, with made-up meetings
> ("Stand-up", "Sprint planning", ...). They contain no real calendar data. The generator is
> `docs/make_images.py`.

| | |
|---|---|
| ![Overview, dark](docs/images/01-overview-dark.png) | ![Overview, light](docs/images/02-overview-light.png) |
| ![Clash pop-up](docs/images/03-hover-popup.png) | ![Compress past, times in labels](docs/images/04-compress-past-and-times.png) |
| ![Free-time cheer](docs/images/05-free-time-cheer.png) | ![Friday mode](docs/images/06-friday-mode.png) |
| ![Balance message, late](docs/images/07-balance-message-late.png) | ![Balance message, early](docs/images/08-balance-message-early.png) |
| ![High contrast theme](docs/images/09-theme-high-contrast.png) | ![Accent theme](docs/images/10-theme-accent.png) |

Animations: ![Balance message with confetti](docs/images/wlb-message-confetti.gif)
![Friday mode confetti](docs/images/friday-mode-confetti.gif)
![Free-time cheer](docs/images/free-time-cheer.gif)
![Now line pulse](docs/images/now-line-pulse.gif)

Settings window: ![Settings 1](docs/images/settings-part1.png) ![Settings 2](docs/images/settings-part2.png) ![Settings 3](docs/images/settings-part3.png)
