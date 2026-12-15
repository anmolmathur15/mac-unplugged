import Foundation

/// One uninterrupted stretch of observed external power, regardless of battery flow.
public struct ConnectedSession: Identifiable {
    public let id: String
    public let start: Date
    public let end: Date?
    public let lastObservation: Date
}

public struct ConnectedSnapshot {
    public let session: ConnectedSession
    public let samples: [BatterySample]
    public let summary: DirectionalSummary

    init(session: ConnectedSession, samples: [BatterySample]) {
        self.session = session
        self.samples = samples
        summary = DirectionalSummary(samples: samples)
    }
}
