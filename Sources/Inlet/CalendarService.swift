import AppKit
import Combine
import EventKit

struct CalendarItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: NSColor
    let meetingURL: URL?
}

struct CalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let source: String
    let color: NSColor
}

struct MeetingAlert: Equatable {
    enum Phase: Equatable { case soon, now }
    let item: CalendarItem
    let phase: Phase
}

@MainActor
final class CalendarService: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    /// What the expanded panel shows: the next few events.
    @Published private(set) var events: [CalendarItem] = []
    /// Every event calendar, for the settings list.
    @Published private(set) var calendars: [CalendarInfo] = []

    var onMeetingAlert: ((MeetingAlert) -> Void)?

    private let settings: AppSettings
    private let store = EKEventStore()
    /// One wall-clock timer for the next moment anything changes (an alert,
    /// a meeting starting/ending, midnight). Wall-clock deadlines stay correct
    /// across sleep, unlike Timer, whose clock pauses while the Mac sleeps.
    private var wakeTimer: DispatchSourceTimer?
    /// All timed events in the window, used for alert scheduling.
    private var timedEvents: [CalendarItem] = []
    private var firedAlerts = Set<String>()
    private var cancellables = Set<AnyCancellable>()

    init(settings: AppSettings) {
        self.settings = settings
        // Any setting that changes which events show or when alerts fire.
        Publishers.MergeMany(
            settings.$hiddenCalendarIDs.map { _ in () }.eraseToAnyPublisher(),
            settings.$meetingAlerts.map { _ in () }.eraseToAnyPublisher(),
            settings.$meetingLeadMinutes.map { _ in () }.eraseToAnyPublisher(),
            settings.$alertAtStart.map { _ in () }.eraseToAnyPublisher(),
            settings.$alertsOnlyWithLink.map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(5) // each @Published emits its initial value on subscribe
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.refresh() }
        .store(in: &cancellables)
    }

    func start() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: grantAndLoad()
        case .notDetermined: access = .unknown
        default: access = .denied
        }
    }

    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                granted ? self?.grantAndLoad() : (self?.access = .denied)
            }
        }
    }

    func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    /// Opens the meeting link if there is one, otherwise Calendar.
    func open(_ item: CalendarItem) {
        if let url = item.meetingURL { NSWorkspace.shared.open(url) } else { openCalendarApp() }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }

    private func grantAndLoad() {
        guard access != .granted else { return }
        access = .granted
        refresh()
        // Push: EventKit tells us whenever any calendar data changes (including sync).
        let center = NotificationCenter.default
        let refreshNow: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        center.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main, using: refreshNow)
        // The schedule depends on the clock, so recompute if it jumps.
        center.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: refreshNow)
        center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: refreshNow)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main, using: refreshNow)
    }

    /// Upcoming events through the end of tomorrow; timed events before all-day ones.
    func refresh() {
        guard access == .granted else { return }

        let allCalendars = store.calendars(for: .event)
        let infos = allCalendars
            .map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "Other",
                                color: NSColor(cgColor: $0.cgColor) ?? .systemBlue) }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
        if infos != calendars { calendars = infos }

        let visible = allCalendars.filter { !settings.hiddenCalendarIDs.contains($0.calendarIdentifier) }
        guard !visible.isEmpty else {
            events = []; timedEvents = []
            scheduleNextWake()
            return
        }

        let now = Date()
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: visible)
        let all = store.events(matching: predicate)
            .filter { $0.endDate > now && $0.status != .canceled && !Self.isDeclined($0) }
            .sorted { a, b in
                if a.isAllDay != b.isAllDay { return !a.isAllDay }
                return a.startDate < b.startDate
            }
            .map { e in
                CalendarItem(id: e.eventIdentifier ?? UUID().uuidString,
                             title: e.title ?? "Untitled",
                             start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
                             color: NSColor(cgColor: e.calendar.cgColor) ?? .systemBlue,
                             meetingURL: Self.meetingURL(in: e))
            }
        let top = Array(all.prefix(3))
        if top != events { events = top }
        timedEvents = all.filter { !$0.isAllDay }
        checkAlerts()
        scheduleNextWake()
    }

    /// Arms a single timer for the earliest upcoming moment that matters.
    private func scheduleNextWake() {
        wakeTimer?.cancel()
        wakeTimer = nil
        let now = Date()
        let cal = Calendar.current
        var moments: [Date] = []

        // Midnight rolls the "today / tomorrow" window.
        if let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) { moments.append(midnight) }
        for item in timedEvents {
            moments.append(item.start)   // becomes "Now", and the start alert
            moments.append(item.end)     // drops off the list
            if alertsEnabled(for: item) {
                moments.append(item.start.addingTimeInterval(-leadTime))
            }
        }
        guard let next = moments.filter({ $0 > now }).min() else { return }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + next.timeIntervalSince(now), leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.resume()
        wakeTimer = timer
    }

    private var leadTime: TimeInterval { TimeInterval(settings.meetingLeadMinutes * 60) }

    private func alertsEnabled(for item: CalendarItem) -> Bool {
        settings.meetingAlerts && !(settings.alertsOnlyWithLink && item.meetingURL == nil)
    }

    // MARK: Alerts

    private func checkAlerts() {
        guard settings.meetingAlerts, access == .granted else { return }
        let now = Date()
        let lead = leadTime

        for item in timedEvents where alertsEnabled(for: item) {
            let untilStart = item.start.timeIntervalSince(now)
            let key = "\(item.id)|\(item.start.timeIntervalSince1970)"

            // "Starts in N min": within the lead window (0.5 s of slack for timer
            // rounding), unless it's so close the start alert is about to fire.
            if untilStart > 30 && untilStart <= lead + 0.5 && !firedAlerts.contains("soon|" + key) {
                firedAlerts.insert("soon|" + key)
                onMeetingAlert?(MeetingAlert(item: item, phase: .soon))
            }
            // "Starting now": from start until two minutes in.
            if settings.alertAtStart && untilStart <= 0 && untilStart > -120 && !firedAlerts.contains("now|" + key) {
                firedAlerts.insert("now|" + key)
                firedAlerts.insert("soon|" + key)
                onMeetingAlert?(MeetingAlert(item: item, phase: .now))
            }
        }
    }

    // MARK: Helpers

    private static func isDeclined(_ e: EKEvent) -> Bool {
        e.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }

    private static let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com",
                                       "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com"]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Finds a video-call link in the event's URL, location or notes.
    private static func meetingURL(in event: EKEvent) -> URL? {
        let text = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: " ")
        guard !text.isEmpty, let detector else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, range: range) {
            guard let url = match.url, let host = url.host?.lowercased() else { continue }
            if meetingHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
        }
        return nil
    }
}
