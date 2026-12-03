# Changelog

Versions are kept as separate zips (see `MeetBar-releases` if you build your own); every release
is a full package, so you can go back to any earlier one.

Numbering is MAJOR.MINOR.PATCH: a new batch of features or a big change raises MAJOR (2.0.0, 3.0.0),
small additions raise MINOR (2.1.0, 2.2.0), bug fixes only raise PATCH (2.1.1).

## 2.8.0
- Settings, Colours: each colour now has a colour square next to the hex box. It shows the colour
  (and follows what you type) and opens the Windows colour picker; the chosen colour is written
  into the hex box. Typing a hex code still works.

## 2.7.1
- Fix: the balance message's auto-hide time now counts from the moment the message is really on screen
  (after the 2-second start-up hold), so it is shown for the full auto-hide seconds, together with
  the confetti. The timer is re-armed on every redraw.

## 2.7.0
- Message and confetti now start together and last the same time. At launch the balance message waits
  about 2 seconds (the bar shows the calendar meanwhile) so both appear at once.
- The confetti keeps going for as long as the message is shown (the auto-hide seconds, at most 15; 10
  seconds when auto-hide is off) and stops when the message hides or you click its X. The free-time
  cheer keeps its short burst.
- If "Small confetti" is off, the message appears immediately as before.

## 2.6.4
- Confetti now starts right with the message: about 1 second after launch (once the bar has settled)
  instead of 4, and 0.1 second after a message appears while running (was 0.7).

## 2.6.3
- A balance message or cheer that is already showing when MeetBar starts now gets its confetti about
  4 seconds after launch, once the bar has settled (2.6.2 skipped it to be safe).

## 2.6.2
- Fix: when MeetBar started outside working hours, the bar could stay invisible until the balance
  message timed out. The edge confetti no longer runs during start-up (the message already showing at
  launch is not a "new" message) and is always started from its own timer, never from inside a redraw.
  If it ever happens again, send `meetbar_error.log`.

## 2.6.1
- Free-streak cheer now appears wherever 3 or more free blocks follow each other (not only right after
  one begins), inside a 3-block range of that free time. A stretch already running starts at the
  current time; past ones are skipped.
- Short versions of the text: "Yay! Free time!" or "No Distractions" (picked at random for each free
  stretch), used when "Free time - treat yourself!" does not fit.
- The confetti still plays once, when such a free stretch begins.

## 2.6.0
- Settings window: long texts wrap instead of being cut off (wider window, wrapping labels and checkboxes).
- Free-streak cheer is no longer a pill at the right end. It is a short text ("Free time - treat
  yourself!", shortened to fit) inside the first 3 free blocks only, shown during the first 15 minutes
  of a free stretch of 3 or more blocks.
- Small confetti along the free edge of the bar when a balance message (full bar) or the cheer appears:
  top edge when docked above the taskbar, bottom edge when docked at the top, both edges when floating.
  It runs in separate click-through windows, so the dock space and other windows are not affected.
  New option `BalanceConfetti` (on by default).

## 2.5.0
- New `texts.ini` next to the script: every text in the Settings window (labels, section headings,
  title, buttons, colour names) can be edited there. Missing file or lines fall back to the built-in
  text. `upgrade.bat` keeps your own copy.
- Friday mode: the "Weekend loading" bar can hide itself after a number of seconds (new option, default
  off, 60 s); clicking it always hides it for the rest of the day.
- Confetti: lasts a set number of seconds (default 3) and a click on the bar stops it. It now runs in
  its own layer, so redraws no longer cut it short.
- New settings keys `FridayAutoClose`, `FridaySeconds`, `ConfettiSeconds`.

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
