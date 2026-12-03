import Carbon
import Foundation

struct StenoKey {
    let outline: String
    let legend: String
    let codes: [UInt16]

    var label: String { outline.replacingOccurrences(of: "-", with: "") }

    init(_ outline: String, _ legend: String, _ codes: Int...) {
        self.outline = outline
        self.legend = legend
        self.codes = codes.map(UInt16.init)
    }

    static let rows = [
        [
            StenoKey("#", "1–0, −, =", kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                     kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0,
                     kVK_ANSI_Minus, kVK_ANSI_Equal)
        ],
        [
            StenoKey("S-", "Q", kVK_ANSI_Q), StenoKey("T-", "W", kVK_ANSI_W),
            StenoKey("P-", "E", kVK_ANSI_E), StenoKey("H-", "R", kVK_ANSI_R),
            StenoKey("*", "T Y", kVK_ANSI_T, kVK_ANSI_Y), StenoKey("-F", "U", kVK_ANSI_U),
            StenoKey("-P", "I", kVK_ANSI_I), StenoKey("-L", "O", kVK_ANSI_O),
            StenoKey("-T", "P", kVK_ANSI_P), StenoKey("-D", "[", kVK_ANSI_LeftBracket)
        ],
        [
            StenoKey("S-", "A", kVK_ANSI_A), StenoKey("K-", "S", kVK_ANSI_S),
            StenoKey("W-", "D", kVK_ANSI_D), StenoKey("R-", "F", kVK_ANSI_F),
            StenoKey("*", "G H", kVK_ANSI_G, kVK_ANSI_H), StenoKey("-R", "J", kVK_ANSI_J),
            StenoKey("-B", "K", kVK_ANSI_K), StenoKey("-G", "L", kVK_ANSI_L),
            StenoKey("-S", ";", kVK_ANSI_Semicolon), StenoKey("-Z", "'", kVK_ANSI_Quote)
        ],
        [
            StenoKey("A-", "C", kVK_ANSI_C), StenoKey("O-", "V", kVK_ANSI_V),
            StenoKey("-E", "N", kVK_ANSI_N), StenoKey("-U", "M", kVK_ANSI_M)
        ]
    ]

    static let lapwingRows: [[StenoKey]] = {
        var layout = rows
        // Lapwing uses the upper S key for its number modifier.
        layout[1][0] = StenoKey("#", "Q", kVK_ANSI_Q)
        return layout
    }()

    private static func codes(in rows: [[StenoKey]]) -> [UInt16: String] {
        Dictionary(uniqueKeysWithValues: rows.flatMap { row in
            row.flatMap { key in key.codes.map { ($0, key.outline) } }
        })
    }

    static let outlinesByCode = codes(in: rows)
    static let lapwingOutlinesByCode = codes(in: lapwingRows)

}

struct StenoStroke: Equatable {
    let outline: String
    let keys: Set<String>
}

struct ChordRecorder {
    let lapwing: Bool
    private let outlinesByCode: [UInt16: String]
    private(set) var pressed = Set<UInt16>()
    private var collected = Set<UInt16>()

    init(lapwing: Bool = false) {
        self.lapwing = lapwing
        outlinesByCode = lapwing ? StenoKey.lapwingOutlinesByCode : StenoKey.outlinesByCode
    }

    var keys: Set<String> { Set(collected.compactMap { outlinesByCode[$0] }) }
    var isComplete: Bool { !collected.isEmpty && pressed.isEmpty }

    func contains(_ code: UInt16) -> Bool { collected.contains(code) }

    mutating func press(_ code: UInt16) {
        guard outlinesByCode[code] != nil else { return }
        pressed.insert(code)
        collected.insert(code)
    }

    mutating func release(_ code: UInt16) -> Bool {
        pressed.remove(code) != nil && pressed.isEmpty
    }

    mutating func finish() -> StenoStroke? {
        guard isComplete else { return nil }
        let keys = keys
        collected.removeAll()
        return StenoStroke(outline: StenoNotation.format(keys, useNumbers: !lapwing), keys: keys)
    }

}

enum StenoNotation {
    private static let left = ["#", "S-", "T-", "K-", "P-", "W-", "H-", "R-"]
    private static let middle = ["A-", "O-", "*", "-E", "-U"]
    private static let right = ["-F", "-R", "-P", "-B", "-L", "-G", "-T", "-S", "-D", "-Z"]

    private static let digits = [
        "S-": "1", "T-": "2", "P-": "3", "H-": "4", "A-": "5", "O-": "0",
        "-F": "6", "-P": "7", "-L": "8", "-T": "9"
    ]

    static func format(_ keys: Set<String>, useNumbers: Bool) -> String {
        let useDigits = useNumbers && keys.contains("#") && keys.contains { digits[$0] != nil }

        func bank(_ orderedKeys: [String]) -> String {
            orderedKeys.filter { keys.contains($0) && !(useDigits && $0 == "#") }
                .map { (useDigits ? digits[$0] : nil) ?? $0.replacingOccurrences(of: "-", with: "") }
                .joined()
        }

        let prefix = bank(left)
        let center = bank(middle)
        let suffix = bank(right)
        let separator = center.isEmpty && !suffix.isEmpty ? "-" : center
        return prefix + separator + suffix
    }
    static func parse(_ outline: String) -> StenoStroke? {
        let order = left + middle + right
        let hasDigits = outline.contains { $0.isASCII && $0.isNumber }
        var keys: Set<String> = hasDigits ? ["#"] : []
        var next = 0
        for character in outline {
            if character == "-" {
                next = max(next, left.count + middle.count)
                continue
            }
            let spelling = String(character)
            guard let index = order.indices.dropFirst(next).first(where: {
                order[$0].replacingOccurrences(of: "-", with: "") == spelling
                    || (hasDigits && digits[order[$0]] == spelling)
            }) else { return nil }
            keys.insert(order[index])
            next = index + 1
        }
        guard !keys.isEmpty, format(keys, useNumbers: hasDigits) == outline else { return nil }
        return StenoStroke(outline: outline, keys: keys)
    }

}
