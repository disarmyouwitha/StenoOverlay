import Foundation

public struct PracticeClock {
    private var activeSince: TimeInterval?
    private var lastInteraction: TimeInterval?
    private var interrupted = false
    public let idleLimit: TimeInterval

    public init(idleLimit: TimeInterval = 30) { self.idleLimit = idleLimit }

    public mutating func present(at uptime: TimeInterval, active: Bool) {
        activeSince = active ? uptime : nil
        lastInteraction = activeSince
        interrupted = false
    }

    public mutating func pause() {
        if activeSince != nil { interrupted = true }
        activeSince = nil
        lastInteraction = nil
    }

    public mutating func resume(at uptime: TimeInterval, recovering: Bool = false) {
        if recovering { interrupted = true }
        if activeSince == nil {
            activeSince = uptime
            lastInteraction = uptime
        }
    }

    public mutating func interact(at uptime: TimeInterval) -> TimeInterval? {
        guard let lastInteraction else { return nil }
        self.lastInteraction = uptime
        let interval = uptime - lastInteraction
        guard interval >= 0, interval <= idleLimit else {
            interrupted = true
            return nil
        }
        return interval
    }

    public func elapsed(at uptime: TimeInterval) -> TimeInterval? {
        guard !interrupted, let activeSince, uptime >= activeSince else { return nil }
        return uptime - activeSince
    }
}
