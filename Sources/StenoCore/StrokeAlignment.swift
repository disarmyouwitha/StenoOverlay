import Foundation

public struct StrokeAlignment: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case match(expected: Int, actual: Int)
        case substitute(expected: Int, actual: Int)
        case delete(expected: Int)
        case insert(actual: Int)
    }

    public let steps: [Step]
    public let isAmbiguous: Bool

    private struct Cell {
        let cost: Int
        let matches: Int
        let paths: Int
        let step: Step?

        func adding(_ step: Step, matched: Bool = false) -> Self {
            Cell(cost: cost + (matched ? 0 : 1), matches: matches + (matched ? 1 : 0),
                 paths: paths, step: step)
        }
    }

    public init(expected: Outline, actual: Outline) {
        let wanted = expected.strokes
        let written = actual.strokes
        let lastRow = wanted.count
        let lastColumn = written.count
        let width = lastColumn + 1
        let terminal = Cell(cost: 0, matches: 0, paths: 1, step: nil)
        var cells = Array(repeating: terminal, count: (lastRow + 1) * width)

        for row in (0...lastRow).reversed() {
            for column in (0...lastColumn).reversed() {
                guard row != lastRow || column != lastColumn else { continue }
                var choices: [Cell] = []
                let index = row * width + column
                if row < lastRow && column < lastColumn {
                    let next = cells[index + width + 1]
                    let matched = wanted[row] == written[column]
                    choices.append(next.adding(matched ? .match(expected: row, actual: column)
                                               : .substitute(expected: row, actual: column), matched: matched))
                }
                if row < lastRow { choices.append(cells[index + width].adding(.delete(expected: row))) }
                if column < lastColumn { choices.append(cells[index + 1].adding(.insert(actual: column))) }
                let best = choices.min {
                    $0.cost == $1.cost ? $0.matches > $1.matches : $0.cost < $1.cost
                }!
                let paths = choices.filter { $0.cost == best.cost && $0.matches == best.matches }.reduce(0) { $0 + $1.paths }
                cells[index] = Cell(cost: best.cost, matches: best.matches, paths: min(paths, 2), step: best.step)
            }
        }

        var path: [Step] = []
        var index = 0
        while let step = cells[index].step {
            path.append(step)
            switch step {
            case .match, .substitute: index += width + 1
            case .delete: index += width
            case .insert: index += 1
            }
        }
        steps = path
        isAmbiguous = cells[0].paths > 1
    }
}

public struct StrokeTransition: Hashable, Sendable {
    public let from: Stroke
    public let to: Stroke
}

public struct TransitionEvidence: Equatable, Sendable {
    public fileprivate(set) var opportunities = 0
    public fileprivate(set) var misses = 0

    mutating func observe(correct: Bool) {
        opportunities += 1
        if !correct { misses += 1 }
    }
}
