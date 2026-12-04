import Foundation

struct TypedOutlineStream {
    private var token = ""
    private var discarded = false
    private static let maxTokenLength = 192

    var hasPendingInput: Bool { !token.isEmpty || discarded }

    static func startsOutline(_ input: String) -> Bool {
        guard let first = input.first(where: { !$0.isWhitespace }) else { return false }
        return first.isASCII && (first.isUppercase || "#*-".contains(first))
    }

    mutating func append(_ characters: String, allowLowercase: Bool) -> [StenoStroke] {
        var strokes: [StenoStroke] = []
        for character in characters {
            if character.isWhitespace {
                strokes += finish(allowLowercase: allowLowercase)
            } else if token.count < Self.maxTokenLength {
                token.append(character)
            } else {
                discarded = true
            }
        }
        return strokes
    }

    mutating func deleteLastCharacter() {
        if !token.isEmpty { token.removeLast() }
    }

    mutating func finish(allowLowercase: Bool) -> [StenoStroke] {
        defer {
            token.removeAll(keepingCapacity: true)
            discarded = false
        }
        guard !discarded, allowLowercase || !token.contains(where: \.isLowercase) else { return [] }
        let spelling = allowLowercase ? token.uppercased() : token
        let parts = spelling.split(separator: "/", omittingEmptySubsequences: false)
        let strokes = parts.compactMap { StenoNotation.parse(String($0)) }
        return parts.count == strokes.count ? strokes : []
    }
}
