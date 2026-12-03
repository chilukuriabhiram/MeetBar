# Changelog

Versions are kept as separate zips (see `MeetBar-releases` if you build your own); every release
is a full package, so you can go back to any earlier one.

Numbering is MAJOR.MINOR.PATCH: a new batch of features or a big change raises MAJOR (2.0.0, 3.0.0),
small additions raise MINOR (2.1.0, 2.2.0), bug fixes only raise PATCH (2.1.1).

## 2.4.0
- Balance message: new option to hide itself after a number of seconds (default 30); otherwise
  only the X closes it. New settings keys `BalanceAutoClose`, `BalanceSeconds`.
- Settings: "Vary the message" is now second in Work-life balance, indented under the balance
  option (greyed out when that is off), followed by the auto-hide options.
- All minutes/seconds dropdowns are now whole-number boxes (anything else is ignored). Heads-up
  before start: enter 0 to switch the reminder off.
- Labels: "Heads-up before start (minutes)", "Start pulsing before (minutes)".

## 2.3.0
- You choose how many minutes before a meeting the now line starts pulsing (1 to 20, default 10).
- Settings: the "leave out past meetings" pop-up option is indented under the pop-up option and
  greyed out when that is off; the same for the pulse timing under the pulse option.
- Settings wording: "Heads-up before start", "Click-through" and "Not responded" are back to
  their original names; "(very light)" removed from the smooth now-line option.

## 2.2.2
- Clearer wording throughout the Settings window (plain-language labels and section names).

## 2.2.1
- Release packages no longer contain the icon options folder or `choose_icon.bat` (only the
  default `meetbar.ico`). Nothing else changed.

## 2.2.0
- The now-line glow is now steady. Pulsing is a separate option: the now line pulses only while a
  meeting is about to start (within 10 minutes), faster as it nears. Both are off by default.

## 2.1.0
- Optional next-meeting countdown ("next in 12 min") on the bar, in the tray tooltip, or both.
- Optional mood messages for work-life balance mode: a varied line that fits the time of day.

## 2.0.0
- Link detection tries Outlook's stored meeting properties first, which avoids Outlook's
  security prompt; falls back to the old method.
- Saves resources while the PC is locked or a full-screen app hides the bar (Outlook is read
  every 3 minutes, nothing is drawn). Catches up at once after unlock or wake from sleep.
- Themes: Windows light/dark, Windows accent colour, High contrast, Nord, Sunset.
- Optional soft glow around the now line, pulsing faster as a meeting nears.
- Optional smooth gliding of the now line.
- Friday mode: "Weekend loading..." bar from lunch, confetti when the day ends.
- Free-streak nudge when 3 or more free blocks in a row begin.
- Optional soft chime one minute before a meeting.
- Settings window scrolls on small screens; work-life balance options have their own section.
- `upgrade.bat` and `restore_backup.bat` for upgrading an existing folder and rolling back.

## 1.0.2
- 12/24-hour time format (including the hour numbers on the bar and in menus).
- Join pill stays inside its meeting; compact Join text.
- Optional layout and hover features: shrink past time, smooth hover widening, pop-up list for
  clashing meetings (with Join buttons, optional "only current and upcoming").
- Start time before meeting names is optional.
- Now line always on top. Hides for full-screen apps on its own monitor wherever the focus is.
- Docking fixes for scaled monitors, other docked bars and moving between monitors.
- Single instance, hidden from Alt+Tab, reset-position tool, diagnostics tool.

## 1.0.1
- Re-fits itself beside other docked bars (such as the PowerToys Dock).

## 1.0.0
- First release: day bar from the classic Outlook calendar, docked above the taskbar or floating.
