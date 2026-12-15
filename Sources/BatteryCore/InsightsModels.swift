import Foundation

/// Context is sampled independently from power. A nil field means no reliable observation.
public struct ActivityContext: Sendable, Equatable {
    public let screenOn: Bool?
    public let foreground: String?
    public let idle: Bool?

    public init(screenOn: Bool? = nil, foreground: String? = nil, idle: Bool? = nil) {
        self.screenOn = screenOn
        self.foreground = foreground
        self.idle = idle
    }
}

public struct BatteryObservation: Sendable {
    public let sessionID: String
    public let date: Date
    public let reading: BatteryReadingValue
    public let context: ActivityContext

    public init(sessionID: String, date: Date, reading: BatteryReadingValue, context: ActivityContext = .init()) {
        self.sessionID = sessionID
        self.date = date
        self.reading = reading
        self.context = context
    }
}

public struct SleepRecord: Identifiable, Sendable {
    public var id: Date { start }
    public let start: Date
    public let end: Date?
    public let before: Double?
    public let after: Double?

    public init(start: Date, end: Date?, before: Double?, after: Double?) {
        self.start = start
        self.end = end
        self.before = before
        self.after = after
    }

    public var loss: Double? {
        guard let before, let after, let end, end > start else { return nil }
        return before - after
    }
}
