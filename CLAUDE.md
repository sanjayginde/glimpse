# CLAUDE.md

Glimpse is a macOS menu bar app that shows a monthly calendar popup.
Targets macOS 13+, Swift 6 strict concurrency, zero external dependencies.

## Build & Development Commands

```bash
# Compile check (fast, no .app bundle)
swift build

# Calendar correctness suite (~30 s). build-macos-app.sh runs it first and stops on any failure.
# With Command Line Tools, add: -Xswiftc -plugin-path -Xswiftc "$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
swift test

# Clean build → produces "Glimpse.app"
./build-macos-app.sh

# Incremental build (skip clean, faster for dev)
./build-macos-app.sh --skip-clean

# Build and install to /Applications (required for SMAppService login item)
./build-macos-app.sh --install

# Build and install to ~/Applications (no sudo/admin needed)
./build-macos-app.sh --install-user

# Developer ID sign + notarize (needs "glimpse-notary" notarytool keychain profile)
SIGN_IDENTITY="Developer ID Application: …" ./build-macos-app.sh --notarize

# Run after building
open "Glimpse.app"
```

## Architecture

SwiftUI-native `MenuBarExtra` with `.window` style — no AppDelegate or NSStatusItem.
- `@main GlimpseApp` owns `DayProvider` (day-change observer) and the `MenuBarExtra` scene
- `CalendarView` is pure SwiftUI, self-contained state via `@State` / `@AppStorage`
- `MenuBarExtra.behavior = .window` — popup closes on outside click, stays open for internal clicks
- `LSUIElement = true` — no Dock icon

## Key Files

- `Sources/GlimpseApp.swift` — entry point, `DayProvider`, `MenuBarExtra` label
- `Sources/CalendarView.swift` — SwiftUI calendar grid, week-row computation, all settings via `@AppStorage`
- `Tests/GlimpseTests/CalendarDatesTests.swift` — every grid checked against an integer-arithmetic oracle (no Foundation dates): 1900–2200, all time zones, time zone changes mid-navigation, labels vs real weekdays

## AppStorage Keys

| Key | Type | Default | Purpose |
|-----|------|---------|---------|
| `showWeekNumbers` | Bool | true | Week number column |
| `showDateInIcon` | Bool | true | Day number in menu bar icon |
| `firstWeekday` | Int | 1 | First day of week (1=Sun, 2=Mon, 7=Sat) |
| `alwaysDarkMode` | Bool | false | Force dark appearance for the popup |

## Concurrency

Swift 6 strict concurrency. `DayProvider` is `@MainActor`. Notification callbacks use `Task { @MainActor in ... }`.

## Gotchas

- `cal.firstWeekday` set explicitly in `buildWeekRows` — locale default may be Monday, breaking the Sun–Sat grid
- The displayed month is stored as era/year/month `DateComponents`, never a `Date` — a stored `Date` is a fixed instant, so after a time zone change (e.g. Dubai → Qatar) it reads as the last day of the previous month, `byAdding: .month` then clamps to the 30th, and the grid draws a month shifted by a day (17 Jan 2027 shown as Monday). `buildWeekRows` also snaps its input to the 1st. The month helpers (`currentYearMonth`, `firstDay`, `shiftedMonth`, `monthTitle`, `rotatedWeekdaySymbols`) and `buildWeekRows` take `calendar:`/`now:` so tests pin zones without touching global state — keep date logic in them, not in the view
- Swift Testing's macro plugin ships with Command Line Tools but in `usr/lib/swift/host/plugins/testing/`, which SwiftPM doesn't search — hence the `-plugin-path` flag in `build-macos-app.sh`
- Monday start computes week numbers with `Calendar(identifier: .iso8601)` — not just `minimumDaysInFirstWeek = 4` on `Calendar.current`, which is wrong for Persian/Hebrew/Islamic system calendars; Sunday/Saturday keep the current calendar's rule
- Dates and weekday labels follow the system locale only because `Info.plist` has no `CFBundleDevelopmentRegion` — adding it (with no `.lproj` folders) makes `Locale.current` resolve to `en_<region>` and the calendar turns English
- `SMAppService.mainApp.register()` silently fails when run outside `/Applications`; use `--install` flag for testing login item
- Launch at Login is opt-in and not stored in `@AppStorage` — the footer checkbox reads `SMAppService.mainApp.status` (refreshed on popup open), since the user can also change it in System Settings → Login Items
- Day rollover uses `NSCalendarDayChanged` (plus wake as a backstop), not a `Timer` — a timer's countdown is thrown off by sleep, leaving a stale date after the Mac sleeps through midnight
- `.buttonStyle(.glass)` on nav buttons gated behind `#available(macOS 26, *)` — falls back to `.plain` on older systems
- Releases are built by `.github/workflows/release.yml` (pushes to `main` touching `Sources/`, `Resources/`, `Package.swift`); the `update-tap` job then bumps `Casks/glimpse.rb` in `sanjayginde/homebrew-tap` using the `HOMEBREW_TAP_TOKEN` secret
- CI signs + notarizes when `MACOS_CERT_P12` / `MACOS_CERT_PASSWORD` / `NOTARY_KEY_P8` / `NOTARY_KEY_ID` / `NOTARY_ISSUER` secrets exist; a partial set fails, and with none only PR builds fall back to ad-hoc (releases fail rather than ship un-notarized)
- Local builds with Command Line Tools fail (`SwiftUIMacros` plugin not found) — select full Xcode via `xcode-select`
