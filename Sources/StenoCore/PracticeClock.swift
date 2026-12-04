import Foundation

public struct PracticeClock {
    private var activeSince: TimeInterval?
    private var interrupted = false

    public init() {}

    public mutating func present(at uptime: TimeInterval, active: Bool) {
        activeSince = active ? uptime : nil
        interrupted = false
    }

    public mutating func pause() {
        if activeSince != nil { interrupted = true }
        activeSince = nil
    }

    public mutating func resume(at uptime: TimeInterval, recovering: Bool = false) {
        if recovering { interrupted = true }
        if activeSince == nil { activeSince = uptime }
    }

    public func elapsed(at uptime: TimeInterval) -> TimeInterval? {
        guard !interrupted, let activeSince, uptime >= activeSince else { return nil }
        return uptime - activeSince
    }
}
