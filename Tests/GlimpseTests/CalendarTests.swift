import Foundation
import Testing
@testable import Glimpse

// ── Oracle ──────────────────────────────────────────────────────────────────
// Proleptic Gregorian arithmetic on plain integers, with no Foundation dates, so a Foundation
// mistake can't hide in both the app and the expected values. Day 0 = 1970-01-01.

private func daysFromCivil(_ y: Int, _ m: Int, _ d: Int) -> Int {
    let y = m <= 2 ? y - 1 : y
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146097 + doe - 719468
}

private func civilFromDays(_ z: Int) -> (y: Int, m: Int, d: Int) {
    let z = z + 719468
    let era = (z >= 0 ? z : z - 146096) / 146097
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp < 10 ? mp + 3 : mp - 9
    return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
}

private func weekday0(_ day: Int) -> Int { ((day % 7) + 7 + 4) % 7 }  // 0 = Sunday; 1970-01-01 was a Thursday
private func isLeap(_ y: Int) -> Bool { (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }
private func daysInMonth(_ y: Int, _ m: Int) -> Int {
    m == 2 ? (isLeap(y) ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31
}

private func isoWeek(_ day: Int) -> Int {
    func weeksInYear(_ y: Int) -> Int {
        let jan1 = weekday0(daysFromCivil(y, 1, 1))
        return jan1 == 4 || (isLeap(y) && jan1 == 3) ? 53 : 52
    }
    let (y, _, _) = civilFromDays(day)
    let ordinal = day - daysFromCivil(y, 1, 1) + 1
    let isoWeekday = (weekday0(day) + 6) % 7 + 1  // Mon = 1 … Sun = 7
    let w = (ordinal - isoWeekday + 10) / 7
    if w < 1 { return weeksInYear(y - 1) }
    return w > weeksInYear(y) ? 1 : w
}

// Week 1 contains 1 Jan, weeks start on `start` (0 = Sunday): Calendar's rule with minimumDaysInFirstWeek = 1
private func simpleWeek(rowStart day: Int, start: Int) -> Int {
    if civilFromDays(day + 6).y != civilFromDays(day).y { return 1 }  // this row holds next year's 1 Jan
    let y = civilFromDays(day).y
    let jan1 = daysFromCivil(y, 1, 1)
    let offset = (weekday0(jan1) - start + 7) % 7
    return (day - jan1 + offset) / 7 + 1
}

private struct Cell: Equatable, CustomStringConvertible {
    let day: Int, inMonth: Bool, weekday: Int
    var description: String { inMonth ? "\(day)" : "(\(day))" }
}

private func expectedRows(_ y: Int, _ m: Int, firstWeekday fw: Int) -> (cells: [[Cell]], weeks: [Int]) {
    let first = daysFromCivil(y, m, 1)
    let leading = (weekday0(first) - (fw - 1) + 7) % 7
    let gridStart = first - leading
    var rows: [[Cell]] = [], weeks: [Int] = []
    for r in 0..<6 {
        let rowStart = gridStart + r * 7
        rows.append((0..<7).map { c in
            let day = rowStart + c, (cy, cm, cd) = civilFromDays(day)
            return Cell(day: cd, inMonth: cy == y && cm == m, weekday: weekday0(day))
        })
        weeks.append(fw == 2 ? isoWeek(rowStart) : simpleWeek(rowStart: rowStart, start: fw - 1))
    }
    return (rows, weeks)
}

// ── Helpers ─────────────────────────────────────────────────────────────────

// Hard zones: the extreme offsets, half- and quarter-hour offsets, DST switching at midnight (Santiago),
// and the pair from the #22 report. 2020–2040 avoids the two zones' historic skipped days.
private let zones = ["Pacific/Kiritimati", "Pacific/Pago_Pago", "Asia/Kolkata", "Asia/Kathmandu",
                     "America/Santiago", "Asia/Dubai", "Asia/Qatar"]
private let years = 2020...2040
private let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                          "August", "September", "October", "November", "December"]

private func gregorian(_ zone: String) -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: zone)!
    cal.locale = Locale(identifier: "en_US_POSIX")
    cal.minimumDaysInFirstWeek = 1
    return cal
}

private func month(_ y: Int, _ m: Int) -> DateComponents { DateComponents(era: 1, year: y, month: m) }

private func noon(_ y: Int, _ m: Int, _ d: Int, _ cal: Calendar) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

private func drawn(_ rows: [CalendarWeekRow]) -> (cells: [[Cell]], weeks: [Int]) {
    (rows.map { $0.days.map { Cell(day: $0.dayNumber, inMonth: $0.isCurrentMonth, weekday: $0.weekdayIndex) } },
     rows.map(\.weekNumber))
}

/// Checks the grid drawn for `date` against the oracle for y/m. Returns a failure line, or nil.
private func check(_ date: Date, _ cal: Calendar, _ y: Int, _ m: Int, fw: Int) -> String? {
    let got = drawn(buildWeekRows(for: date, firstWeekday: fw, calendar: cal))
    let want = expectedRows(y, m, firstWeekday: fw)
    if got.cells == want.cells && got.weeks == want.weeks { return nil }
    return "\(cal.timeZone.identifier) \(y)-\(m) fw=\(fw): got \(got.cells) wk \(got.weeks), want \(want.cells) wk \(want.weeks)"
}

private func expectNoFailures(_ failures: [String], sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(failures.isEmpty, "\(failures.count) failures, first: \(failures.prefix(3).joined(separator: "\n"))",
            sourceLocation: sourceLocation)
}

// ── Tests ───────────────────────────────────────────────────────────────────

@Suite("Calendar")
struct CalendarTests {

    @Test("Oracle agrees with known dates")
    func oracleSanity() {
        #expect(weekday0(daysFromCivil(2027, 1, 1)) == 5)  // Friday
        #expect(weekday0(daysFromCivil(2000, 2, 29)) == 2)  // Tuesday
        #expect(isoWeek(daysFromCivil(2021, 1, 1)) == 53)
        #expect(isoWeek(daysFromCivil(2026, 12, 31)) == 53)
        #expect(isoWeek(daysFromCivil(2027, 1, 4)) == 1)
        #expect(civilFromDays(daysFromCivil(2024, 2, 29)) == (2024, 2, 29))
    }

    @Test("January 2027, Monday start, matches a hand-written grid")
    func handWrittenGrid() {
        let cal = gregorian("Asia/Qatar")
        let rows = buildWeekRows(for: noon(2027, 1, 1, cal), firstWeekday: 2, calendar: cal)
        #expect(rows.map { $0.days.map(\.dayNumber) } == [
            [28, 29, 30, 31, 1, 2, 3],
            [4, 5, 6, 7, 8, 9, 10],
            [11, 12, 13, 14, 15, 16, 17],
            [18, 19, 20, 21, 22, 23, 24],
            [25, 26, 27, 28, 29, 30, 31],
            [1, 2, 3, 4, 5, 6, 7],
        ])
        #expect(rows.map(\.weekNumber) == [53, 1, 2, 3, 4, 5])  // ISO: 2026 has 53 weeks
    }

    @Test("Every month 2020–2040, Sun/Mon/Sat start", arguments: zones)
    func everyMonth(zone: String) {
        let cal = gregorian(zone)
        var failures: [String] = []
        for y in years { for m in 1...12 { for fw in [1, 2, 7] {
            if let f = check(firstDay(of: month(y, m), calendar: cal), cal, y, m, fw: fw) { failures.append(f) }
        } } }
        expectNoFailures(failures)
    }

    @Test("Any instant inside a month draws that month", arguments: zones)
    func anyInstantSnaps(zone: String) {
        let cal = gregorian(zone)
        var failures: [String] = []
        for y in 2026...2028 { for m in 1...12 {
            let last = daysInMonth(y, m)
            let instants = [noon(y, m, 15, cal), noon(y, m, last, cal),
                            cal.date(from: DateComponents(year: y, month: m, day: last, hour: 23, minute: 59))!]
            for date in instants {
                if let f = check(date, cal, y, m, fw: 2) { failures.append(f) }
            }
        } }
        expectNoFailures(failures)
    }

    // PR #22: a month opened in Dubai and navigated after the Mac moved to Qatar time drew January 2027
    // a day late. Every pair of zones, every starting month in 2026, stepping up to a year either way.
    @Test("Month kept across a time zone change navigates correctly")
    func zoneChangeWhileOpen() {
        var failures: [String] = []
        for from in zones { for to in zones where to != from {
            let a = gregorian(from), b = gregorian(to)
            for m in 1...12 {
                let opened = currentYearMonth(now: firstDay(of: month(2026, m), calendar: a), calendar: a)
                for delta in [-12, -1, 1, 2, 12] {
                    let shown = shiftedMonth(opened, by: delta, calendar: b)
                    let total = 2026 * 12 + (m - 1) + delta
                    let (y, wm) = (total / 12, total % 12 + 1)
                    if let f = check(firstDay(of: shown, calendar: b), b, y, wm, fw: 2) { failures.append("\(from)→ " + f) }
                    let title = monthTitle(for: shown, calendar: b, locale: Locale(identifier: "en_US_POSIX"))
                    if title != "\(monthNames[wm - 1]) \(y)" { failures.append("\(from)→\(to) title \(title), want \(y)-\(wm)") }
                }
            }
        } }
        expectNoFailures(failures)
    }

    @Test("Today highlights exactly one cell, only in its own month")
    func todayHighlight() {
        let cal = gregorian("America/Santiago")
        let now = noon(2027, 3, 31, cal)
        let march = buildWeekRows(for: noon(2027, 3, 1, cal), calendar: cal, now: now).flatMap(\.days)
        #expect(march.filter(\.isToday).map(\.dayNumber) == [31])
        let april = buildWeekRows(for: noon(2027, 4, 1, cal), calendar: cal, now: now).flatMap(\.days)
        #expect(april.filter(\.isToday).isEmpty)  // 31 Mar shows as padding in April, but isn't highlighted
    }

    // PR #21: Monday-start week numbers must be ISO even when the system calendar isn't Gregorian
    @Test("Monday-start week numbers are ISO under non-Gregorian calendars",
          arguments: [Calendar.Identifier.persian, .hebrew, .islamicUmmAlQura])
    func isoUnderOtherCalendars(id: Calendar.Identifier) {
        var cal = Calendar(identifier: id)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai")!
        let g = gregorian("Asia/Dubai")
        var failures: [String] = []
        for day in stride(from: daysFromCivil(2024, 1, 1), to: daysFromCivil(2030, 1, 1), by: 17) {
            let (y, m, d) = civilFromDays(day)
            let rows = buildWeekRows(for: noon(y, m, d, g), firstWeekday: 2, calendar: cal)
            // The grid's first cell, as a Gregorian day number: the (non-Gregorian) month's 1st minus padding
            let first = g.dateComponents([.year, .month, .day], from: cal.dateInterval(of: .month, for: noon(y, m, d, g))!.start)
            let leading = rows[0].days.prefix { !$0.isCurrentMonth }.count
            let gridStart = daysFromCivil(first.year!, first.month!, first.day!) - leading
            let want = (0..<6).map { isoWeek(gridStart + $0 * 7) }
            if rows.map(\.weekNumber) != want || rows[0].days[0].weekdayIndex != 1 {
                failures.append("\(id) \(y)-\(m)-\(d): \(rows.map(\.weekNumber)) vs \(want)")
            }
        }
        expectNoFailures(failures)
    }

    @Test("Weekday labels rotate to the chosen first weekday")
    func rotatedLabels() {
        let s = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
        #expect(rotatedWeekdaySymbols(s, firstWeekday: 1) == s)
        #expect(rotatedWeekdaySymbols(s, firstWeekday: 2) == ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"])
        #expect(rotatedWeekdaySymbols(s, firstWeekday: 7) == ["Sa", "Su", "Mo", "Tu", "We", "Th", "Fr"])
    }
}
