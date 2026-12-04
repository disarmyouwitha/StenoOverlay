import Foundation

public enum StenoPhysicalKey: String, CaseIterable, Codable, Sendable {
    case number = "#", leftS = "S-", leftT = "T-", leftK = "K-", leftP = "P-",
         leftW = "W-", leftH = "H-", leftR = "R-", a = "A-", o = "O-", star = "*",
         e = "-E", u = "-U", rightF = "-F", rightR = "-R", rightP = "-P",
         rightB = "-B", rightL = "-L", rightG = "-G", rightT = "-T",
         rightS = "-S", rightD = "-D", rightZ = "-Z"

    // Persisted bit positions. New keys must never change the order of existing keys.
    public var bit: UInt32 { 1 << Self.positions[self]! }
    private static let positions = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

    fileprivate var letter: Character { rawValue.first { $0 != "-" }! }
    fileprivate static let digits: [Self: Character] = [
        .leftS: "1", .leftT: "2", .leftP: "3", .leftH: "4", .a: "5", .o: "0",
        .rightF: "6", .rightP: "7", .rightL: "8", .rightT: "9"
    ]
}

public struct Stroke: Hashable, Codable, Sendable {
    public let mask: UInt32
    public var keys: [StenoPhysicalKey] { StenoPhysicalKey.allCases.filter { mask & $0.bit != 0 } }

    public init(keys: some Sequence<StenoPhysicalKey>) {
        mask = keys.reduce(0) { $0 | $1.bit }
    }

    public init?(_ notation: String) {
        let order = StenoPhysicalKey.allCases
        let numbered = notation.utf8.contains { (48...57).contains($0) }
        var found: [StenoPhysicalKey] = numbered ? [.number] : []
        var next = 0
        for character in notation {
            if character == "-" {
                next = max(next, 13)
                continue
            }
            guard let index = order.indices.dropFirst(next).first(where: {
                order[$0].letter == character || (numbered && StenoPhysicalKey.digits[order[$0]] == character)
            }) else { return nil }
            found.append(order[index])
            next = index + 1
        }
        self.init(keys: found)
        guard mask != 0, self.notation(useNumbers: numbered) == notation else { return nil }
    }

    public func notation(useNumbers: Bool = false) -> String {
        let digits = StenoPhysicalKey.digits
        let numbered = useNumbers && mask & StenoPhysicalKey.number.bit != 0 && keys.contains { digits[$0] != nil }
        func bank(_ range: Range<Int>) -> String {
            String(StenoPhysicalKey.allCases[range].compactMap { key in
                guard mask & key.bit != 0, !(numbered && key == .number) else { return nil }
                return (numbered ? digits[key] : nil) ?? key.letter
            })
        }
        let center = bank(8..<13)
        let right = bank(13..<23)
        return bank(0..<8) + (center.isEmpty && !right.isEmpty ? "-" : center) + right
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let bits = try value.decode(UInt32.self)
        guard bits > 0, bits < 1 << StenoPhysicalKey.allCases.count else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid stroke mask")
        }
        mask = bits
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(mask)
    }
}

public struct Outline: Hashable, Codable, Sendable {
    public let strokes: [Stroke]

    public init?(strokes: [Stroke]) {
        guard !strokes.isEmpty, strokes.allSatisfy({ $0.mask != 0 }) else { return nil }
        self.strokes = strokes
    }

    public init?(_ notation: String) {
        let parts = notation.split(separator: "/", omittingEmptySubsequences: false)
        let parsed = parts.compactMap { Stroke(String($0)) }
        guard parts.count == parsed.count else { return nil }
        self.init(strokes: parsed)
    }

    public var notation: String { strokes.map { $0.notation() }.joined(separator: "/") }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        guard let outline = Outline(strokes: try value.decode([Stroke].self)) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Empty outline")
        }
        self = outline
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(strokes)
    }
}
