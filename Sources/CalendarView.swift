import SwiftUI
import ServiceManagement

struct CalendarDay: Identifiable {
    let id: String
    let dayNumber: Int
    let isCurrentMonth: Bool
    let isToday: Bool
    let weekdayIndex: Int  // 0=Sun, 1=Mon, ..., 6=Sat
}

struct CalendarWeekRow: Identifiable {
    let id: Int
    let weekNumber: Int
    let days: [CalendarDay]
}

// `calendar` and `now` are parameters so Tests/ can pin a time zone and date; the view passes the defaults
func buildWeekRows(for date: Date, firstWeekday: Int = 1,
                   calendar: Calendar = .current, now: Date = Date()) -> [CalendarWeekRow] {
    var cal = calendar
    cal.firstWeekday = firstWeekday
    // Snap to the 1st: every offset below assumes it. Any other day of the month shifts the whole
    // grid (Jan 30, 2027 drew Jan 1 on a Saturday and padded with "25–29" instead of Dec 28–31)
    guard let monthStart = cal.dateInterval(of: .month, for: date)?.start else { return [] }
    // Monday start → ISO 8601 week numbers. A separate calendar, since Calendar.current may be
    // Persian, Hebrew, etc., which number weeks from their own new year
    var weekCal = cal
    if firstWeekday == 2 {
        weekCal = Calendar(identifier: .iso8601)
        weekCal.timeZone = cal.timeZone
    }

    guard let monthRange = cal.range(of: .day, in: .month, for: monthStart) else { return [] }
    let daysInMonth = monthRange.count

    let systemWeekday = cal.component(.weekday, from: monthStart)  // 1=Sun..7=Sat
    let leadingCount = (systemWeekday - firstWeekday + 7) % 7

    var cells: [CalendarDay] = []

    if leadingCount > 0, let prevEnd = cal.date(byAdding: .day, value: -1, to: monthStart) {
        let prevDay = cal.component(.day, from: prevEnd)
        for i in stride(from: leadingCount - 1, through: 0, by: -1) {
            cells.append(.init(id: "p\(prevDay - i)", dayNumber: prevDay - i,
                               isCurrentMonth: false, isToday: false, weekdayIndex: 0))
        }
    }

    for d in 1...daysInMonth {
        guard let date = cal.date(byAdding: .day, value: d - 1, to: monthStart) else { continue }
        cells.append(.init(id: "c\(d)", dayNumber: d, isCurrentMonth: true,
                           isToday: cal.isDate(date, inSameDayAs: now), weekdayIndex: 0))
    }

    var nd = 1
    while cells.count < 42 {
        cells.append(.init(id: "n\(nd)", dayNumber: nd, isCurrentMonth: false, isToday: false, weekdayIndex: 0))
        nd += 1
    }

    return (0..<6).map { row in
        let slice = Array(cells[(row * 7)..<(row * 7 + 7)])
        let days = slice.enumerated().map { col, day in
            CalendarDay(id: day.id, dayNumber: day.dayNumber,
                        isCurrentMonth: day.isCurrentMonth, isToday: day.isToday,
                        weekdayIndex: (firstWeekday - 1 + col) % 7)
        }
        let dayOffset = (row * 7) - leadingCount
        let rowDate = cal.date(byAdding: .day, value: dayOffset, to: monthStart) ?? monthStart
        return CalendarWeekRow(id: row, weekNumber: weekCal.component(.weekOfYear, from: rowDate), days: days)
    }
}

// ── Displayed-month state ─────────────────────────────────────────────────────
// The month on screen is era/year/month components, never a Date. A Date is a fixed instant: open the
// popup in Dubai and travel to Qatar, and "Nov 1 00:00 +04" reads as Oct 31 23:00 +03 — month steps
// then clamp to the 30th and the grid shifts a day (17 Jan 2027 drawn as a Monday). Components are
// re-resolved against the calendar in effect at each render. Internal, not private, so Tests/ run
// exactly this code.

// Era too, or a Japanese system calendar can't tell Reiwa 1 from Heisei 1
func currentYearMonth(now: Date = Date(), calendar: Calendar = .current) -> DateComponents {
    calendar.dateComponents([.era, .year, .month], from: now)
}

func firstDay(of month: DateComponents, calendar: Calendar = .current) -> Date {
    calendar.date(from: month) ?? Date()  // buildWeekRows snaps any date to its month, so the fallback can't skew the grid
}

func shiftedMonth(_ month: DateComponents, by delta: Int, calendar: Calendar = .current) -> DateComponents {
    guard let moved = calendar.date(byAdding: .month, value: delta, to: firstDay(of: month, calendar: calendar))
    else { return month }
    return currentYearMonth(now: moved, calendar: calendar)
}

func monthTitle(for month: DateComponents, calendar: Calendar = .current, locale: Locale = .current) -> String {
    let f = DateFormatter()
    f.locale = locale      // first: setting the locale resets the formatter's calendar
    f.calendar = calendar  // same calendar and zone as the grid, so title and days agree
    f.timeZone = calendar.timeZone
    f.setLocalizedDateFormatFromTemplate("MMMMyyyy")  // locale picks order and form, e.g. "2026年10月"
    return f.string(from: firstDay(of: month, calendar: calendar))
}

// Weekday symbols are always Sunday-first; rotate so column 0 is the chosen first weekday
func rotatedWeekdaySymbols(_ symbols: [String], firstWeekday: Int) -> [String] {
    let offset = firstWeekday - 1
    return Array(symbols[offset...] + symbols[..<offset])
}

struct CalendarView: View {
    // Observed only to re-render on day change, so the today highlight moves while the popup is open
    @ObservedObject var dayProvider: DayProvider
    @State private var displayedMonth: DateComponents = currentYearMonth()  // not a Date — see "Displayed-month state"
    @State private var isTitleHovered = false
    @AppStorage("showWeekNumbers") private var showWeekNumbers: Bool = true
    @AppStorage("showDateInIcon") private var showDateInIcon: Bool = true
    @AppStorage("firstWeekday") private var firstWeekday: Int = 1
    @AppStorage("alwaysDarkMode") private var alwaysDarkMode: Bool = false
    // Mirrors SMAppService rather than @AppStorage — the user can also change it in System Settings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    private let dowMinScale: CGFloat = 0.8

    // Localized abbreviations, or single letters where they won't fit the 34pt column even scaled down
    private var dowLabels: [String] {
        let cal = Calendar.current
        let font = NSFont.systemFont(ofSize: 12, weight: .bold)
        let fits = cal.shortStandaloneWeekdaySymbols.allSatisfy {
            ($0 as NSString).size(withAttributes: [.font: font]).width <= 34 / dowMinScale
        }
        let all = fits ? cal.shortStandaloneWeekdaySymbols : cal.veryShortStandaloneWeekdaySymbols
        return rotatedWeekdaySymbols(all, firstWeekday: firstWeekday)
    }

    var body: some View {
        // One calendar snapshot per render, so the title and the grid always use the same time zone
        let cal = Calendar.current
        let rows = buildWeekRows(for: firstDay(of: displayedMonth, calendar: cal), firstWeekday: firstWeekday, calendar: cal)
        let title = monthTitle(for: displayedMonth, calendar: cal)
        VStack(spacing: 4) {

            // ── Month navigation ──────────────────────────────────────
            HStack {
                navButton(systemImage: "chevron.left") { goMonth(-1) }
                Spacer()
                Button(action: goToToday) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isTitleHovered ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
                .help("Go to Today")
                .onHover { isTitleHovered = $0 }
                Spacer()
                navButton(systemImage: "chevron.right") { goMonth(1) }
            }
            .padding(.horizontal, 6)

            // ── Day-of-week header ────────────────────────────────────
            HStack(spacing: 0) {
                if showWeekNumbers {
                    Text("W#")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .frame(width: 22)
                }
                ForEach(dowLabels.indices, id: \.self) { i in
                    Text(dowLabels[i])
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(dowMinScale)
                        .frame(width: 34)
                }
            }

            Divider().padding(.vertical, 2)

            // ── Calendar grid ─────────────────────────────────────────
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    HStack(spacing: 0) {
                        if showWeekNumbers {
                            Text("\(row.weekNumber)")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                                .frame(width: 22, alignment: .trailing)
                        }
                        ForEach(row.days) { day in DayCellView(day: day) }
                    }
                }
            }
            .background(SwipeGestureView(onSwipe: goMonth))

            Divider().padding(.vertical, 2)

            // ── Footer ───────────────────────────────────────────────
            FooterToggleRow(title: "Show Week Numbers", isOn: $showWeekNumbers)
            FooterToggleRow(title: "Show Date in Menu Icon", isOn: $showDateInIcon)
            FooterToggleRow(title: "Always Use Dark Mode", isOn: $alwaysDarkMode)
            FooterToggleRow(title: "Launch at Login", isOn: launchAtLoginBinding)

            HStack {
                Text("First Day of Week")
                    .font(.system(size: 13))
                Spacer()
                Picker("", selection: $firstWeekday) {
                    Text("Sunday").tag(1)
                    Text("Monday").tag(2)
                    Text("Saturday").tag(7)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 8)

            Divider()

            FooterActionRow(title: "About Glimpse", action: showAboutPanel)
            FooterActionRow(title: "Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(8)
        .frame(width: showWeekNumbers ? 274 : 254)
        .onAppear {
            displayedMonth = currentYearMonth()
            applyAppearance(alwaysDark: alwaysDarkMode)
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        .onChange(of: alwaysDarkMode) { applyAppearance(alwaysDark: $0) }
    }

    // ── Navigation button — .glass on Tahoe, .plain on older ─────────
    @ViewBuilder
    private func navButton(systemImage: String, action: @escaping () -> Void) -> some View {
        if #available(macOS 26, *) {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.glass)
        } else {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
        }
    }

    // Re-reads the real status after each change, so a failed or unapproved registration unchecks the box
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { enable in
                let service = SMAppService.mainApp
                do {
                    if enable { try service.register() } else { try service.unregister() }
                } catch {
                    NSLog("Glimpse: launch at login \(enable ? "register" : "unregister") failed: \(error)")
                }
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
                launchAtLogin = service.status == .enabled
            }
        )
    }

    // .preferredColorScheme doesn't reach the MenuBarExtra panel, so set it app-wide
    private func applyAppearance(alwaysDark: Bool) {
        NSApp.appearance = alwaysDark ? NSAppearance(named: .darkAqua) : nil
    }

    // Standard AppKit panel: icon, name, and version come from the bundle's Info.plist
    private func showAboutPanel() {
        // The panel always draws its copyright line last, so render it here to keep the link below it
        let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""
        let credits = NSMutableAttributedString(
            string: "Inspired by Quick View Calendar by Jeffery Morgan\n\n",
            attributes: [.foregroundColor: NSColor.secondaryLabelColor]
        )
        credits.append(NSAttributedString(string: "\(copyright)\n", attributes: [.foregroundColor: NSColor.labelColor]))
        let repo = "https://github.com/sanjayginde/glimpse"
        credits.append(NSAttributedString(string: "github.com/sanjayginde/glimpse", attributes: [.link: URL(string: repo)!]))
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        credits.addAttributes([.paragraphStyle: centered, .font: NSFont.systemFont(ofSize: 11)],
                              range: NSRange(location: 0, length: credits.length))

        // LSUIElement apps aren't frontmost, so activate or the panel opens behind other windows
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "",  // already shown in credits
            .version: "",  // CFBundleVersion matches the short version; skip the "(1.0.x)" suffix
        ])
    }

    private func goMonth(_ delta: Int) {
        displayedMonth = shiftedMonth(displayedMonth, by: delta)
    }

    private func goToToday() {
        displayedMonth = currentYearMonth()
    }
}

// ── Two-finger trackpad swipe → month navigation ────────────────────────────
// SwiftUI has no swipe gesture for trackpad scroll events, so this wraps an
// NSView that reads NSEvent scroll-wheel deltas directly.

private struct SwipeGestureView: NSViewRepresentable {
    let onSwipe: (Int) -> Void

    func makeNSView(context: Context) -> SwipeCatcherNSView {
        let view = SwipeCatcherNSView()
        view.onSwipe = onSwipe
        return view
    }

    func updateNSView(_ nsView: SwipeCatcherNSView, context: Context) {
        nsView.onSwipe = onSwipe
    }
}

private final class SwipeCatcherNSView: NSView {
    var onSwipe: ((Int) -> Void)?

    // Only fire once per continuous gesture, no matter how far the fingers travel.
    private var accumulatedX: CGFloat = 0
    private var accumulatedY: CGFloat = 0
    private var hasFiredForGesture = false
    private let triggerThreshold: CGFloat = 50

    override func scrollWheel(with event: NSEvent) {
        // hasPreciseScrollingDeltas is true for trackpad/Magic Mouse gestures,
        // false for a traditional mouse wheel — filters out non-swipe input.
        guard event.hasPreciseScrollingDeltas else {
            super.scrollWheel(with: event)
            return
        }

        switch event.phase {
        case .began:
            accumulatedX = 0
            accumulatedY = 0
            hasFiredForGesture = false

        case .changed:
            accumulatedX += event.scrollingDeltaX
            accumulatedY += event.scrollingDeltaY

            guard !hasFiredForGesture,
                  abs(accumulatedX) > abs(accumulatedY),
                  abs(accumulatedX) > triggerThreshold else { return }

            hasFiredForGesture = true
            // Swipe left (negative deltaX) advances to next month, matching
            // the page-forward convention used by Calendar/Preview.
            onSwipe?(accumulatedX < 0 ? 1 : -1)

        case .ended, .cancelled:
            accumulatedX = 0
            accumulatedY = 0
            hasFiredForGesture = false

        default:
            break
        }
    }
}

// ── Day cell ──────────────────────────────────────────────────────────────────

struct DayCellView: View {
    let day: CalendarDay

    private var isWeekend: Bool { day.weekdayIndex == 0 || day.weekdayIndex == 6 }

    private var dayFont: Font {
        let weight: Font.Weight = day.isToday ? .semibold : (isWeekend ? .bold : .regular)
        let f = Font.system(size: 13, weight: weight)
        return day.isCurrentMonth ? f : f.italic()
    }

    var body: some View {
        ZStack {
            if day.isToday {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 22, height: 22)
            }
            Text("\(day.dayNumber)")
                .font(dayFont)
                .foregroundStyle(textColor)
        }
        .frame(width: 34, height: 22)
    }

    private var textColor: Color {
        if day.isToday { return .white }
        if day.isCurrentMonth { return .primary }
        return Color.secondary.opacity(0.5)
    }
}

// ── Footer rows ───────────────────────────────────────────────────────────────

private struct FooterToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    @State private var isHovered = false

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: 13))
            .foregroundStyle(isHovered ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .background(hoverBackground)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }

    private var hoverBackground: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(isHovered ? Color.accentColor : Color.clear)
    }
}

private struct FooterActionRow: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isHovered ? Color.white : Color.secondary)
        .padding(.vertical, 3)
        .padding(.horizontal, 8)
        .background(hoverBackground)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var hoverBackground: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(isHovered ? Color.accentColor : Color.clear)
    }
}
