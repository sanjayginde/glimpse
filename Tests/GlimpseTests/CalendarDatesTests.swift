import Foundation
import Testing
@testable import Glimpse

// Calendar correctness suite. Every grid is compared against an oracle written in plain integer
// arithmetic (no Foundation dates), so a bug in the app's date handling can't also hide in the check.
// Run: `swift test` (build-macos-app.sh runs it before every build and stops on any failure).

// ── Oracle: proleptic Gregorian via Howard Hinnant's civil-date algorithms ─────────────────────

private func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
    let y = m <= 2 ? y0 - 1 : y0
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let doy = (153 * ((m + 9) % 12) + 2) / 5 + d - 1
    return era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
}

private func civilFromDays(_ z0: Int) -> (y: Int, m: Int, d: Int) {
    let z = z0 + 719468
    let era = (z >= 0 ? z : z - 146096) / 146097
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let m = mp < 10 ? mp + 3 : mp - 9
    return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
}

private func weekday0(_ y: Int, _ m: Int, _ d: Int) -> Int {  // 0 = Sunday; 1970-01-01 was a Thursday
    ((daysFromCivil(y, m, d) % 7) + 7 + 4) % 7
}

private func isLeap(_ y: Int) -> Bool { (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }

private func weeksInISOYear(_ y: Int) -> Int {
    let jan1 = weekday0(y, 1, 1)
    return jan1 == 4 || (isLeap(y) && jan1 == 3) ? 53 : 52
}

private func isoWeek(_ y: Int, _ m: Int, _ d: Int) -> Int {
    let isoWeekday = (weekday0(y, m, d) + 6) % 7 + 1
    let w = (daysFromCivil(y, m, d) - daysFromCivil(y, 1, 1) + 1 - isoWeekday + 10) / 7
    return w < 1 ? weeksInISOYear(y - 1) : (w > weeksInISOYear(y) ? 1 : w)
}

private struct Cell: Equatable { let day: Int; let inMonth: Bool; let weekday: Int }

private func oracleCells(_ y: Int, _ m: Int, firstWeekday fw: Int) -> [Cell] {
    let lead = (weekday0(y, m, 1) - (fw - 1) + 7) % 7
    let first = daysFromCivil(y, m, 1)
    return (0..<42).map { i in
        let c = civilFromDays(first - lead + i)
        return Cell(day: c.d, inMonth: c.y == y && c.m == m, weekday: (fw - 1 + i % 7) % 7)
    }
}

private let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                          "August", "September", "October", "November", "December"]

// ── Helpers ─────────────────────────────────────────────────────────────────────────────────────

private let english = Locale(identifier: "en_US")

private func gregorian(_ zone: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone)!
    c.locale = english  // fixed, so weekday symbols compare equal on any system language
    return c
}

private func ym(_ y: Int, _ m: Int) -> DateComponents { DateComponents(era: 1, year: y, month: m) }

private func step(_ y: Int, _ m: Int, by delta: Int) -> (Int, Int) {
    let i = y * 12 + (m - 1) + delta
    return (i / 12, i % 12 + 1)
}

/// nil if the grid the app draws for `month` (resolved in `cal`) matches the oracle, else what differs
private func mismatch(_ month: DateComponents, _ y: Int, _ m: Int, firstWeekday fw: Int,
                      calendar cal: Calendar, now: Date = Date()) -> String? {
    let rows = buildWeekRows(for: firstDay(of: month, calendar: cal), firstWeekday: fw, calendar: cal, now: now)
    guard rows.count == 6, rows.allSatisfy({ $0.days.count == 7 }) else { return "grid is not 6×7" }
    let got = rows.flatMap(\.days).map { Cell(day: $0.dayNumber, inMonth: $0.isCurrentMonth, weekday: $0.weekdayIndex) }
    let want = oracleCells(y, m, firstWeekday: fw)
    if got != want {
        let i = got.indices.first { got[$0] != want[$0] }!
        return "cell \(i): drew \(got[i]) expected \(want[i])"
    }
    if fw == 2 {  // Monday start shows ISO 8601 week numbers
        let lead = (weekday0(y, m, 1) + 6) % 7
        for (r, row) in rows.enumerated() {
            let c = civilFromDays(daysFromCivil(y, m, 1) + r * 7 - lead)
            if row.weekNumber != isoWeek(c.y, c.m, c.d) { return "row \(r) week \(row.weekNumber), expected \(isoWeek(c.y, c.m, c.d))" }
        }
    }
    let t = cal.dateComponents([.year, .month, .day], from: now)
    let todays = rows.flatMap(\.days).filter(\.isToday)
    if t.year == y && t.month == m {
        if todays.count != 1 || !todays[0].isCurrentMonth || todays[0].dayNumber != t.day! { return "today highlight wrong" }
    } else if !todays.isEmpty { return "today highlighted in another month" }
    if fw == 2 {  // title doesn't depend on week start; once per month keeps the suite fast
        let title = monthTitle(for: month, calendar: cal, locale: english)
        if title != "\(monthNames[m - 1]) \(y)" { return "title \"\(title)\"" }
    }
    return nil
}

private func report(_ failures: [String], of total: Int) -> Comment {
    "\(failures.count) of \(total) wrong; first: \(failures.prefix(5).joined(separator: " | "))"
}

// Zones with extreme offsets (+14 / −11), half/quarter-hour offsets, and DST switching at midnight
private let hardZones = [
    "Asia/Qatar", "Asia/Dubai", "GMT", "Europe/London", "America/Los_Angeles", "America/New_York",
    "Pacific/Kiritimati", "Pacific/Pago_Pago", "Pacific/Apia", "Pacific/Chatham", "Australia/Lord_Howe",
    "Asia/Kolkata", "Asia/Kathmandu", "Asia/Tehran", "America/Santiago", "America/Havana",
    "America/Asuncion", "America/Sao_Paulo", "Asia/Beirut", "Africa/Cairo",
]

// Places that skipped a whole calendar day crossing the date line. The day really doesn't exist there,
// so the proleptic oracle can't apply to those months; the app deliberately follows the real calendar.
private let dateLineSkips: Set<String> = ["Pacific/Kiritimati 1994-12", "Pacific/Kiritimati 1995-1",
                                          "Pacific/Apia 2011-12", "Pacific/Apia 2012-1"]

// ── Tests ───────────────────────────────────────────────────────────────────────────────────────

@Suite("Calendar dates")
struct CalendarDatesTests {

    @Test("Oracle sanity: known weekdays")
    func oracleSanity() {
        #expect(weekday0(2027, 1, 1) == 5)    // Friday
        #expect(weekday0(2027, 1, 17) == 0)   // Sunday
        #expect(weekday0(2000, 1, 1) == 6)    // Saturday
        #expect(weekday0(1970, 1, 1) == 4)    // Thursday
        #expect(isoWeek(2021, 1, 1) == 53)
        #expect(isoWeek(2026, 12, 28) == 53)
    }

    @Test("Regression: opened in Dubai, Mac moves to Qatar time, → → shows the real January 2027")
    func dubaiToQatar() throws {
        let dubai = gregorian("Asia/Dubai"), qatar = gregorian("Asia/Qatar")
        let now = try #require(dubai.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12)))
        var month = currentYearMonth(now: now, calendar: dubai)
        #expect(monthTitle(for: month, calendar: qatar, locale: english) == "November 2026")
        month = shiftedMonth(month, by: 1, calendar: qatar)
        month = shiftedMonth(month, by: 1, calendar: qatar)
        #expect(monthTitle(for: month, calendar: qatar, locale: english) == "January 2027")

        let rows = buildWeekRows(for: firstDay(of: month, calendar: qatar), firstWeekday: 2, calendar: qatar, now: now)
        #expect(rows[0].days.map(\.dayNumber) == [28, 29, 30, 31, 1, 2, 3])  // was 25 26 27 28 29 1 2
        let jan17 = try #require(rows.flatMap(\.days).first { $0.isCurrentMonth && $0.dayNumber == 17 })
        #expect(jan17.weekdayIndex == 0)  // Sunday
        #expect(rotatedWeekdaySymbols(qatar.shortStandaloneWeekdaySymbols, firstWeekday: 2)[6] == "Sun")
        #expect(mismatch(month, 2027, 1, firstWeekday: 2, calendar: qatar, now: now) == nil)
    }

    @Test("Every month 1900–2200, Sun/Mon/Sat week start", arguments: hardZones)
    func everyMonth(zone: String) {
        let cal = gregorian(zone)
        var failures: [String] = [], total = 0
        for y in 1900...2200 { for m in 1...12 where !dateLineSkips.contains("\(zone) \(y)-\(m)") {
            for fw in [1, 2, 7] {
                total += 1
                if let e = mismatch(ym(y, m), y, m, firstWeekday: fw, calendar: cal) { failures.append("\(y)-\(m) fw\(fw): \(e)") }
            }
        }}
        #expect(failures.isEmpty, report(failures, of: total))
    }

    @Test("Every time zone on this Mac, 2024–2032")
    func everyZone() {
        var failures: [String] = [], total = 0
        for zone in TimeZone.knownTimeZoneIdentifiers {
            let cal = gregorian(zone)
            for y in 2024...2032 { for m in 1...12 { for fw in [1, 2, 7] {
                total += 1
                if let e = mismatch(ym(y, m), y, m, firstWeekday: fw, calendar: cal) { failures.append("\(zone) \(y)-\(m) fw\(fw): \(e)") }
            }}}
        }
        #expect(total > 3000)
        #expect(failures.isEmpty, report(failures, of: total))
    }

    @Test("Month saved in one zone, shown and navigated in another — every pair of zones")
    func zoneChangeWhileOpen() {
        var failures: [String] = [], total = 0
        for from in hardZones { for to in hardZones {
            let a = gregorian(from), b = gregorian(to)
            for y in 2026...2027 { for m in 1...12 {
                // The popup was opened mid-month in zone A, then the Mac's zone became B
                let opened = a.date(from: DateComponents(year: y, month: m, day: 15, hour: 12))!
                let saved = currentYearMonth(now: opened, calendar: a)
                for delta in [0, 1, -1, 2, 12, -12] {
                    let (ey, em) = step(y, m, by: delta)
                    total += 1
                    let shown = delta == 0 ? saved : shiftedMonth(saved, by: delta, calendar: b)
                    if let e = mismatch(shown, ey, em, firstWeekday: 2, calendar: b, now: opened) {
                        failures.append("\(from)→\(to) \(y)-\(m) \(delta >= 0 ? "+" : "")\(delta): \(e)")
                    }
                }
            }}
        }}
        #expect(failures.isEmpty, report(failures, of: total))
    }

    @Test("Random ←/→ clicks with the time zone changing between clicks")
    func randomNavigation() {
        var rng = SplitMix64(seed: 2027_01_17)
        var failures: [String] = [], total = 0
        for _ in 0..<150 {
            var cal = gregorian(hardZones.randomElement(using: &rng)!)
            let now = Date(timeIntervalSince1970: Double.random(in: 0...4_102_444_800, using: &rng))  // 1970–2100
            var month = currentYearMonth(now: now, calendar: cal)
            let t = cal.dateComponents([.year, .month], from: now)
            var (ey, em) = (t.year!, t.month!)
            for _ in 0..<40 {
                cal = gregorian(hardZones.randomElement(using: &rng)!)  // the Mac changed zone
                let delta = [-1, 1, 1, -1, 12, -12].randomElement(using: &rng)!
                month = shiftedMonth(month, by: delta, calendar: cal)
                (ey, em) = step(ey, em, by: delta)
                for fw in [1, 2, 7] where !dateLineSkips.contains("\(cal.timeZone.identifier) \(ey)-\(em)") {
                    total += 1
                    if let e = mismatch(month, ey, em, firstWeekday: fw, calendar: cal, now: now) {
                        failures.append("\(cal.timeZone.identifier) \(ey)-\(em) fw\(fw): \(e)")
                    }
                }
            }
        }
        #expect(failures.isEmpty, report(failures, of: total))
    }

    @Test("Any instant inside a month draws that month", arguments: ["Asia/Qatar", "Asia/Dubai", "America/Santiago", "Pacific/Kiritimati", "Pacific/Pago_Pago"])
    func anyInstantSnapsToMonth(zone: String) {
        let cal = gregorian(zone)
        var failures: [String] = [], total = 0
        for y in 2025...2028 { for m in 1...12 {
            let days = cal.range(of: .day, in: .month, for: cal.date(from: DateComponents(year: y, month: m, day: 1, hour: 12))!)!
            for d in days { for (h, mi, s) in [(0, 0, 0), (12, 0, 0), (23, 59, 59)] {
                guard let instant = cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi, second: s)) else { continue }
                for fw in [1, 2, 7] {
                    total += 1
                    let rows = buildWeekRows(for: instant, firstWeekday: fw, calendar: cal)
                    let got = rows.flatMap(\.days).map { Cell(day: $0.dayNumber, inMonth: $0.isCurrentMonth, weekday: $0.weekdayIndex) }
                    if got != oracleCells(y, m, firstWeekday: fw) { failures.append("\(y)-\(m)-\(d) \(h):\(mi) fw\(fw)") }
                }
            }}
        }}
        #expect(failures.isEmpty, report(failures, of: total))
    }

    @Test("The weekday label above each date is that date's real weekday", arguments: ["Asia/Qatar", "Asia/Dubai", "Pacific/Kiritimati", "Pacific/Pago_Pago"])
    func labelsMatchRealWeekdays(zone: String) {
        let cal = gregorian(zone)
        let f = DateFormatter()
        f.locale = english; f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "ccc"
        var failures: [String] = [], total = 0
        for y in 2026...2028 { for m in 1...12 { for fw in [1, 2, 7] {
            let start = firstDay(of: ym(y, m), calendar: cal)
            let labels = rotatedWeekdaySymbols(cal.shortStandaloneWeekdaySymbols, firstWeekday: fw)
            for row in buildWeekRows(for: start, firstWeekday: fw, calendar: cal) {
                for (col, day) in row.days.enumerated() where day.isCurrentMonth {
                    total += 1
                    let date = cal.date(byAdding: .day, value: day.dayNumber - 1, to: start)!
                    if labels[col] != f.string(from: date) { failures.append("\(y)-\(m)-\(day.dayNumber) fw\(fw): under \(labels[col]), is \(f.string(from: date))") }
                }
            }
        }}}
        #expect(failures.isEmpty, report(failures, of: total))
    }

    @Test("This Mac's own calendar and time zone, current month ±24")
    func systemSettings() {
        let cal = Calendar.current
        guard cal.identifier == .gregorian else { return }  // the oracle is Gregorian-only
        let today = currentYearMonth(calendar: cal)
        var failures: [String] = []
        for delta in -24...24 { for fw in [1, 2, 7] {
            let (y, m) = step(today.year!, today.month!, by: delta)
            let month = shiftedMonth(today, by: delta, calendar: cal)
            let rows = buildWeekRows(for: firstDay(of: month, calendar: cal), firstWeekday: fw, calendar: cal)
            let got = rows.flatMap(\.days).map { Cell(day: $0.dayNumber, inMonth: $0.isCurrentMonth, weekday: $0.weekdayIndex) }
            if got != oracleCells(y, m, firstWeekday: fw) { failures.append("\(y)-\(m) fw\(fw)") }
        }}
        #expect(failures.isEmpty, report(failures, of: 49 * 3))
    }
}

// Deterministic RNG so a failure reproduces on every run
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
