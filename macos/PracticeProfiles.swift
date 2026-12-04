import Foundation

struct PracticeProfiles: Codable {
    static let defaultsKey = "localPracticeProfiles.v1"

    struct Profile: Codable, Identifiable {
        let id: String
        let name: String
    }

    var activeID = EventStore.localStudent
    private(set) var profiles = [Profile(id: EventStore.localStudent, name: "Original profile")]

    mutating func create() {
        let profile = Profile(id: UUID().uuidString, name: "Practice profile \(profiles.count + 1)")
        profiles.append(profile)
        activeID = profile.id
    }

    mutating func discover(_ storedIDs: [String]) -> Bool {
        var known = Set(profiles.map(\.id))
        let additional = storedIDs.filter { known.insert($0).inserted }
        for id in additional {
            profiles.append(Profile(id: id, name: "Practice profile \(profiles.count + 1)"))
        }
        return !additional.isEmpty
    }

    mutating func select(_ id: String) {
        if profiles.contains(where: { $0.id == id }) { activeID = id }
    }

    static func load(defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(Self.self, from: data),
              decoded.profiles.contains(where: { $0.id == decoded.activeID }) else { return Self() }
        return decoded
    }
}
