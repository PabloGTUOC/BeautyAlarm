import Foundation

/// The file the web app's Settings screen exports (`frontend/src/export.ts`, G53).
public struct WebExport: Decodable {
    public struct Product: Decodable {
        public var name: String
        public var brand: String?
    }

    public struct Routine: Decodable {
        public var id: Int
        public var name: String
        var kind: RoutineKind
        var daysOfWeek: [Int]?
        var timePeriod: TimePeriod?
        var targetIntervalDays: Int?
        var startDate: String?
        var endDate: String?
        var notificationTime: String?
        var isActive: Bool
        /// In application order.
        public var products: [Product]

        /// Dates are taken as they are, so streaks match what the web app showed.
        public var info: RoutineInfo {
            RoutineInfo(
                id: WebExport.uuid(id), name: name, kind: kind,
                daysOfWeek: Set(daysOfWeek ?? []).intersection(1...7),
                period: timePeriod ?? .morning, targetInterval: targetIntervalDays ?? 35,
                startDay: startDate.flatMap(LocalDay.init(iso:)),
                endDay: endDate.flatMap(LocalDay.init(iso:)),
                reminderMinute: notificationTime.flatMap(WebExport.minute), isActive: isActive)
        }
    }

    public struct Log: Decodable {
        var routineId: Int
        var logDate: String
        var timestamp: String
        var status: LogStatus

        public var info: LogInfo? {
            LocalDay(iso: logDate).map {
                LogInfo(routineID: WebExport.uuid(routineId), day: $0, status: status)
            }
        }

        /// The API sends UTC without saying so, sometimes with fractions.
        public var date: Date? { ISO8601DateFormatter().date(from: timestamp.prefix(19) + "Z") }
    }

    public var products: [Product]
    public var routines: [Routine]
    public var logs: [Log]

    private struct Header: Decodable {
        var format: String
        var version: Int
    }

    public init(json: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let header = try? decoder.decode(Header.self, from: json),
            header.format == "beautyalarm-web", header.version == 1
        else { throw NotAnExport() }
        self = try decoder.decode(WebExport.self, from: json)
    }

    public struct NotAnExport: LocalizedError {
        public var errorDescription: String? {
            "That file is not a BeautyAlarm export. Export it from Settings in the web app."
        }
    }

    /// The same routine always gets the same id, so importing a newer export adds
    /// to what is there instead of duplicating it.
    static func uuid(_ id: Int) -> UUID {
        UUID(uuidString: "BEA07A1A-0000-4000-8000-" + String(format: "%012lX", id))!
    }

    /// "22:00:00" to minutes after midnight.
    private static func minute(_ time: String) -> Int? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return parts.count >= 2 ? parts[0] * 60 + parts[1] : nil
    }
}

extension LocalDay {
    /// "2026-09-21"
    public init?(iso: String) {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }
}
