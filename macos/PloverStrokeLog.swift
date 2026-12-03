import Foundation

struct PloverStrokeLog {
    private static let strokePattern = try! NSRegularExpression(
        pattern: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d+ \*?Stroke\((\S+) : \[([^\]]*)\]\)$"#
    )
    private static let knownKeys = Set(StenoKey.outlinesByCode.values)

    let url: URL
    private var inode: UInt64?
    private var offset: UInt64 = 0
    private var pending = Data()

    init(url: URL) {
        self.url = url
        if let file = attributes() {
            inode = file.inode
            offset = file.size
        }
    }

    private func attributes() -> (inode: UInt64, size: UInt64)? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
              values[.type] as? FileAttributeType == .typeRegular,
              let inode = values[.systemFileNumber] as? NSNumber,
              let size = values[.size] as? NSNumber else { return nil }
        return (inode.uint64Value, size.uint64Value)
    }

    mutating func readNewStrokes() -> [StenoStroke] {
        guard let file = attributes() else { return [] }
        if file.inode != inode || file.size < offset {
            inode = file.inode
            offset = 0
            pending.removeAll()
        }
        guard file.size > offset,
              let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            guard let bytes = try handle.read(upToCount: 65536), !bytes.isEmpty else { return [] }
            offset += UInt64(bytes.count)
            pending.append(bytes)
        } catch {
            return []
        }

        guard let end = pending.lastIndex(of: 10) else {
            if pending.count > 65536 { pending.removeAll() }
            return []
        }
        let records = String(decoding: pending[...end], as: UTF8.self).split(whereSeparator: \.isNewline)
        pending.removeSubrange(...end)
        return records.compactMap(Self.parse)
    }

    static func parse(_ line: Substring) -> StenoStroke? {
        let text = String(line)
        guard let match = strokePattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let outline = Range(match.range(at: 1), in: text),
              let keyList = Range(match.range(at: 2), in: text) else { return nil }
        let keys = Set(text[keyList].components(separatedBy: "'").enumerated().compactMap { index, part in
            index.isMultiple(of: 2) ? nil : part
        })
        guard !keys.isEmpty, keys.isSubset(of: knownKeys) else { return nil }
        return StenoStroke(outline: String(text[outline]), keys: keys)
    }
}
