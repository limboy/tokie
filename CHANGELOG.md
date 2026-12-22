# Changelog

## [Unreleased]

## [0.3.0] - 2026-12-22

- Added a Privacy tab in Settings to see, add and turn off the apps, websites and window titles Tokie leaves out. You can also right-click an app or website in the main window to stop recording it and, if you like, delete its past activity.
- Added search (⌘F) across the apps, websites and window titles of the visible week or month.
- Added a Websites tab next to Apps in summaries, and a way to show the full list instead of the first 12.
- Added a comparison with the same point of the previous week or month, plus the busiest day and peak hour.
- Click the date in the header to jump to any day. Arrow keys move the selected day or hour.
- Pause tracking from the main window, and pause until tomorrow from there or the menu bar.
- The menu bar menu now shows the app being tracked and today's top three apps.
- Summaries show app icons, charts grow to fill taller windows, and hours follow your 12- or 24-hour clock setting.
- Month view shows full app names in narrow windows.
- Reports can be copied to the clipboard.
- Tokie now tells you in the main window when Accessibility access is missing.
- Shortening how long activity is kept now asks before deleting anything.
- Fixed pausing being forgotten when the background helper restarted, for example after a reboot or an update.
- Fixed time being lost while a window whose title is hidden by a privacy rule was in front.
- Fixed charts being an hour off on days when daylight saving starts or ends.
- The `tokie` command now reports invalid dates, day counts and pause lengths instead of ignoring them.

## [0.2.1] - 2026-12-11

- Fixed Tokie's background helper not starting at login after Tokie was updated.

## [0.2.0] - 2026-12-11

- Added a month view to Review, with a picker to switch between week and month.
- Added an optional setting to open Tokie at login.
- Permission status in Settings now refreshes on its own when you return to Tokie.
- Fixed the main window reappearing unexpectedly when Tokie handled a `tokie://` link.

## [0.1.1] - 2026-12-08

- Replaced the menu bar popover with a native macOS menu showing tracking status, today's total, quick pause/resume options, and app actions.
