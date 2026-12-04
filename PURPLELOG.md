# purpleLog page in Elastic

Elastic has a built-in **purpleLog** page: click the purple **purpleLog** button in the
top bar (next to Add Widget). Click **Dashboard** to go back. Both pages stay open, so
switching is instant.

The page is purpleLog itself (pit-check reports, competitions, games, battery serials,
notes, videos, competition files, Batteries tab, `.purplelog` export/import). Elastic runs
`purpleLog.exe` in the background with `--no-open` and shows its page in an embedded
browser (Microsoft Edge WebView2, part of Windows 11). Everything stays offline.

## Finding purpleLog

Elastic finds purpleLog by itself, in this order, and remembers what it found:

1. The folder of the purpleLog it used last time
2. A `purpleLog` folder next to `elastic_dashboard.exe`, or right next to it
3. Your Desktop, Documents, Downloads and OneDrive folders (3 folders deep)

In a folder it always runs the **newest** `purpleLog*.exe`. That way a rebuild saved as
`purpleLog-new.exe` (because `purpleLog.exe` was running) is used automatically. Every
build in a folder shares the same `games` folder, so the games are the same.

If nothing is found, the page asks **Where is purpleLog.exe?**. Change it any time with the
gear button on the purple bar. If purpleLog is already open on its own for the same games
folder, Elastic uses that one instead of starting a second copy.

> **Running Elastic from source:** the page needs a native plugin, so after pulling this
> branch, stop Elastic and `flutter run` again. A hot reload or restart isn't enough.

## Shipping it with Elastic

Put `purpleLog.exe` in a `purpleLog` folder next to `elastic_dashboard.exe`:

```
elastic_dashboard.exe
purpleLog/purpleLog.exe     <- found automatically, games go in purpleLog/games
```

## Dropping files

Drop files anywhere on the page. Elastic sends each one where purpleLog's own drop
boxes would:

| Dropped | Where it goes |
| --- | --- |
| `.purplelog` | Imported (merged into an existing competition with the same name) |
| `.wpilog` on the home page | New game, sorted into the competition named inside the log |
| `.wpilog` on a competition | New game in that competition |
| one `.wpilog` on a game | That game's log |
| video on a game | That game's video |
| any other file on a competition | Attached to the competition |

Folders work too. Files with nowhere to go are skipped with a message.

## Downloads

**Export for a teammate**, and the log/report/video/file download buttons, open a normal
Windows "Save as" dialog. Links that open in a new window open in your browser.

## Keyboard

Dashboard shortcuts (Ctrl+S, Ctrl+Tab, Ctrl+arrows...) are off while the purpleLog page
is showing, so typing there doesn't change the dashboard.

## Code

- `lib/pages/purplelog/` — the page (`_io` for desktop, `_stub` for the web build)
- `lib/services/purplelog/purplelog_server.dart` — starts, reuses and stops purpleLog.exe
- `lib/services/purplelog/purplelog_routes.dart` — drop routing and link handling

Tests: `test/services/purplelog/`. To also run the real exe (copied to a temp folder):

```powershell
$env:PURPLELOG_EXE = "C:\path\to\purpleLog.exe"; flutter test test/services/purplelog
```
