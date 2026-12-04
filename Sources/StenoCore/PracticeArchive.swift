import Foundation

public struct PracticeArchive: Codable, Sendable {
    public var version = 1
    public let studentID: String?
    public let events: [PracticeEvent]
}
