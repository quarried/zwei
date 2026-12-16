import AppKit
import Contacts
import EventKit

enum PIM {
    private static let store = EKEventStore()
    private static let contacts = CNContactStore()
    private static let calendarQueue = DispatchQueue(label: "zwei.calendar", qos: .userInitiated)
    private static let calendarStore = EKEventStore()
    private static var calendarCache: (start: Date, end: Date, at: TimeInterval, rows: [[String: Any]])?
    private static var calendarObserver: NSObjectProtocol?
    private static var requests: [String: [[String: Any]]] = [:]
    private static let links = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func install() {
        Host.on("calendar.events") { args in
            guard args["_reply"] != nil else { return ["error": "Load events in a task"] }
            let days = min(90, max(1, args.int("days", 1)))
            let date = Date(timeIntervalSince1970: args.num("start", Date().timeIntervalSince1970))
            return Host.off(args, calendarQueue) { events(days, date) }
        }
        Host.on("calendar.list") { args in
            guard args["_reply"] != nil else { return nil }
            return Host.off(args, calendarQueue) {
                guard status("calendar") == "granted" else { return ["error": "Open Agenda to allow Calendar access"] }
                let preferred = calendarStore.defaultCalendarForNewEvents?.calendarIdentifier
                return [
                    "calendars": calendarStore.calendars(for: .event).map { cal -> [String: Any] in
                        [
                            "name": cal.title, "id": cal.calendarIdentifier, "source": cal.source.title,
                            "writable": cal.allowsContentModifications,
                            "preferred": cal.calendarIdentifier == preferred,
                        ]
                    }
                ]
            }
        }
        Host.on("calendar.add") { args in
            guard args["_reply"] != nil else { return nil }
            return Host.off(args, calendarQueue) { add(args, .event) }
        }
        Host.on("reminders.add") { args in
            guard args["_reply"] != nil else { return nil }
            return Host.off(args, calendarQueue) { add(args, .reminder) }
        }
        Host.on("calendar.access") { args in
            guard args["_reply"] != nil else { return nil }
            let name = args.bool("reminders") ? "reminders" : "calendar"
            let state = status(name)
            guard state == "unknown" else {
                DispatchQueue.main.async { Host.reply(args, ["status": state]) }
                return nil
            }
            requests[name, default: []].append(args)
            guard requests[name]?.count == 1 else { return nil }
            NSApp.activate()
            let done: (Bool, Error?) -> Void = { _, error in
                DispatchQueue.main.async {
                    let pending = requests.removeValue(forKey: name) ?? []
                    var result = ["status": status(name)]
                    if error != nil, result["status"] == "unknown" {
                        result["error"] = "Could not request \(name) access"
                    }
                    pending.forEach { Host.reply($0, result) }
                }
            }
            if name == "reminders" {
                store.requestFullAccessToReminders(completion: done)
            } else {
                store.requestFullAccessToEvents(completion: done)
            }
            return nil
        }
    }

    private static func rule(_ r: [String: Any]) -> EKRecurrenceRule? {
        let interval = r.int("interval", 1)
        guard (1...2).contains(interval) else { return nil }
        let frequency: EKRecurrenceFrequency
        switch r.str("freq") {
        case "day": frequency = .daily
        case "week": frequency = .weekly
        case "month": frequency = .monthly
        case "year": frequency = .yearly
        default: return nil
        }
        guard r["days"] != nil else { return EKRecurrenceRule(recurrenceWith: frequency, interval: interval, end: nil) }
        guard frequency == .weekly, let days = r["days"] as? [Int], !days.isEmpty else { return nil }
        let weekdays = days.compactMap { EKWeekday(rawValue: $0) }.map { EKRecurrenceDayOfWeek($0) }
        guard weekdays.count == days.count else { return nil }
        return EKRecurrenceRule(
            recurrenceWith: frequency, interval: interval, daysOfTheWeek: weekdays,
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
            daysOfTheYear: nil, setPositions: nil, end: nil)
    }

    private static func add(_ args: [String: Any], _ type: EKEntityType) -> [String: Any] {
        let event = type == .event
        let app = event ? "calendar" : "reminders"
        guard status(app) == "granted" else { return ["error": "Allow full \(app) access in System Settings"] }
        let name = args.str(event ? "calendar" : "list")
        let calendar: EKCalendar?
        if event && !args.str("calendar_id").isEmpty {
            calendar = calendarStore.calendar(withIdentifier: args.str("calendar_id"))
        } else if name.isEmpty {
            calendar =
                event ? calendarStore.defaultCalendarForNewEvents : calendarStore.defaultCalendarForNewReminders()
        } else {
            let matches = calendarStore.calendars(for: type).filter {
                $0.title == name && $0.allowsContentModifications
            }
            guard matches.count == 1 else { return ["error": "Choose a unique writable calendar or list"] }
            calendar = matches.first
        }
        guard let calendar, calendar.allowsContentModifications,
            calendar.allowedEntityTypes.contains(event ? .event : .reminder)
        else {
            return ["error": "Choose a writable calendar or list"]
        }
        guard !args.str("title").isEmpty else { return ["error": "Enter a title"] }
        let item: EKCalendarItem
        if event {
            guard args.num("stop") > args.num("start") else { return ["error": "Check the event dates"] }
            let e = EKEvent(eventStore: calendarStore)
            e.isAllDay = args.bool("allday")
            e.startDate = Date(timeIntervalSince1970: args.num("start"))
            e.endDate = Date(timeIntervalSince1970: args.num("stop"))
            e.location = args["location"] as? String
            item = e
        } else {
            guard args["due"] != nil else { return ["error": "Enter a first due date"] }
            let reminder = EKReminder(eventStore: calendarStore)
            let gregorian = Calendar(identifier: .gregorian)
            let due = Date(timeIntervalSince1970: args.num("due"))
            var fields: Set<Calendar.Component> = [.year, .month, .day]
            if !args.bool("allday") { fields.formUnion([.hour, .minute, .second, .timeZone]) }
            var parts = gregorian.dateComponents(fields, from: due)
            parts.calendar = gregorian
            reminder.startDateComponents = parts
            reminder.dueDateComponents = parts
            reminder.priority = args.int("priority")
            if !args.bool("allday") { reminder.addAlarm(EKAlarm(relativeOffset: 0)) }
            item = reminder
        }
        item.calendar = calendar
        item.title = args.str("title")
        item.notes = args["notes"] as? String
        if args["recurrence"] != nil {
            guard let recurrence = rule(args.dict("recurrence")) else { return ["error": "Check the repeat schedule"] }
            item.addRecurrenceRule(recurrence)
        }
        do {
            if let e = item as? EKEvent {
                try calendarStore.save(e, span: .thisEvent)
            } else if let r = item as? EKReminder {
                try calendarStore.save(r, commit: true)
            }
            calendarCache = nil
            return ["id": item.calendarItemExternalIdentifier ?? item.calendarItemIdentifier]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    private static func events(_ days: Int, _ date: Date) -> [String: Any] {
        let state = status("calendar")
        guard state == "granted" else {
            calendarCache = nil
            return ["status": state]
        }
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        guard let end = cal.date(byAdding: .day, value: days, to: start) else {
            return ["error": "Could not calculate the agenda date range"]
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let cache = calendarCache, cache.start == start, cache.end >= end, now - cache.at < 30 {
            return [
                "status": state,
                "events": cache.rows.filter {
                    ($0["start"] as? TimeInterval ?? 0) < end.timeIntervalSince1970
                },
            ]
        }
        if calendarObserver == nil {
            calendarObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: nil, queue: nil
            ) { _ in
                calendarQueue.async {
                    calendarCache = nil
                    DispatchQueue.main.async { Host.emit("calendar.changed") }
                }
            }
        }
        let predicate = calendarStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let rows = calendarStore.events(matching: predicate).compactMap { event -> [String: Any]? in
            guard event.status != .canceled, let from = event.startDate, let to = event.endDate, from < end,
                to > start || from == start
            else { return nil }
            let id = event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? ""
            let location = event.location ?? ""
            let eventURL = webURL(event.url)
            let meeting =
                eventURL.flatMap { isMeeting($0) ? $0 : nil }
                ?? meetingURL(in: location) ?? meetingURL(in: event.notes ?? "")
            var row: [String: Any] = [
                "title": event.title ?? "", "start": from.timeIntervalSince1970, "stop": to.timeIntervalSince1970,
                "calendar": event.calendar.title, "calendar_id": event.calendar.calendarIdentifier,
                "id": id, "occurrence": (event.occurrenceDate ?? from).timeIntervalSince1970,
                "allday": event.isAllDay, "location": location, "free": event.availability == .free,
            ]
            if let eventURL { row["url"] = eventURL.absoluteString }
            if let meeting { row["meeting_url"] = meeting.absoluteString }
            return row
        }
        let current = status("calendar")
        guard current == "granted" else {
            calendarCache = nil
            return ["status": current]
        }
        calendarCache = (start, end, now, rows)
        return ["status": state, "events": rows]
    }

    private static func webURL(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(), !host.isEmpty, url.user == nil, url.password == nil
        else { return nil }
        return url
    }

    private static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        let path = url.path.lowercased()
        if host == "meet.google.com" { return path.count > 1 }
        if host == "teams.microsoft.com" || host == "teams.live.com" || host == "teams.cloud.microsoft" {
            return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/")
        }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoomgov.com" || host.hasSuffix(".zoomgov.com") {
            return path.hasPrefix("/j/") || path.hasPrefix("/my/") || path.hasPrefix("/wc/") || path.hasPrefix("/s/")
        }
        if host == "webex.com" || host.hasSuffix(".webex.com") {
            return path.hasPrefix("/meet/") || path.hasPrefix("/join/") || path.hasPrefix("/j.php")
        }
        return host == "facetime.apple.com" && path.hasPrefix("/join")
    }

    private static func meetingURL(in text: String) -> URL? {
        guard !text.isEmpty else { return nil }
        return links.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .lazy.compactMap { webURL($0.url) }.first(where: isMeeting)
    }

    static func status(_ name: String, distinguishLimited: Bool = false) -> String {
        switch name {
        case "calendar", "reminders":
            switch EKEventStore.authorizationStatus(for: name == "calendar" ? .event : .reminder) {
            case .fullAccess: return "granted"
            case .notDetermined: return "unknown"
            case .writeOnly: return "limited"
            default: return "denied"
            }
        case "contacts":
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized: return "granted"
            case .limited: return distinguishLimited ? "limited" : "granted"
            case .notDetermined: return "unknown"
            default: return "denied"
            }
        default: return "unknown"
        }
    }

    static func ask(_ name: String) -> Bool {
        guard status(name) == "unknown" else { return false }
        NSApp.activate()
        switch name {
        case "calendar": store.requestFullAccessToEvents { _, _ in }
        case "reminders": store.requestFullAccessToReminders { _, _ in }
        case "contacts": contacts.requestAccess(for: .contacts) { _, _ in }
        default: return false
        }
        return true
    }
}
