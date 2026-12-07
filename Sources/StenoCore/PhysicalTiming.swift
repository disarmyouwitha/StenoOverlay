import Foundation

public struct WriterTimingContext: Codable, Hashable, Sendable {
    public let model: String
    public let transport: String
    public let deviceID: String?
    public let reportedRevision: Int?

    public init(model: String, transport: String, deviceID: String?, reportedRevision: Int?) {
        self.model = model
        self.transport = transport
        self.deviceID = deviceID
        self.reportedRevision = reportedRevision
    }

    var comparableAcrossStreams: Bool { deviceID != nil && reportedRevision != nil }
}

public struct PhysicalKeyTiming: Equatable, Sendable {
    public let index: UInt8
    public let pressOffset: UInt32
    public let releaseOffset: UInt32
    public let holdMilliseconds: UInt32
}

public struct PhysicalChordTiming: Equatable, Sendable {
    public let pressSpread: UInt32
    public let releaseSpread: UInt32
    public let duration: UInt32
    public let keys: [PhysicalKeyTiming]

    public init?(_ trace: WriterChordTrace) {
        guard trace.complete, let first = trace.edges.first, first.pressed,
              let last = trace.edges.last, !last.pressed, last.milliseconds == trace.milliseconds,
              trace.sequence == last.sequence &+ 1 else { return nil }
        let duration = last.milliseconds &- first.milliseconds
        guard duration < 0x80000000 else { return nil }
        var press: [UInt8: UInt32] = [:]
        var release: [UInt8: UInt32] = [:]
        var previous: UInt32 = 0
        for (index, edge) in trace.edges.enumerated() {
            let offset = edge.milliseconds &- first.milliseconds
            guard edge.keyIndex < 64, edge.sequence == first.sequence &+ UInt32(index),
                  offset >= previous, offset <= duration else { return nil }
            previous = offset
            if edge.pressed {
                guard press.updateValue(offset, forKey: edge.keyIndex) == nil else { return nil }
            } else {
                guard press[edge.keyIndex] != nil, release.updateValue(offset, forKey: edge.keyIndex) == nil else { return nil }
            }
        }
        guard press.count == release.count, let lastPress = press.values.max(), let firstRelease = release.values.min() else { return nil }
        self.pressSpread = lastPress
        self.releaseSpread = duration - firstRelease
        self.duration = duration
        self.keys = press.keys.sorted().compactMap { index in
            guard let down = press[index], let up = release[index] else { return nil }
            return PhysicalKeyTiming(index: index, pressOffset: down, releaseOffset: up - firstRelease, holdMilliseconds: up - down)
        }
    }
}

public struct TimingDistribution: Equatable, Sendable {
    public let count: Int
    public let median: Double
    public let percentile90: Double

    init?(_ values: [Double]) {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        count = sorted.count
        median = count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        percentile90 = sorted[Int(ceil(0.9 * Double(count))) - 1]
    }
}

public struct PhysicalTimingHistory: Equatable, Sendable {
    public struct Cohort: Hashable, Sendable {
        public let writer: WriterTimingContext
        public let physicalKeyCount: Int
        public let crossesConsonantBanks: Bool
        fileprivate let session: UUID?
        fileprivate let stream: UInt32?
    }

    public struct Summary: Equatable, Sendable {
        public let cohort: Cohort
        public let pressSpread: TimingDistribution
        public let releaseSpread: TimingDistribution
        public let duration: TimingDistribution
        public let withinPromptGap: TimingDistribution?
    }

    public struct ActivationPattern: Equatable, Sendable {
        public let cohort: Cohort
        public let stroke: Stroke
        public let keyIndex: UInt8
        public let lastPresses: Int
        public let samples: Int
    }

    private struct Sample: Equatable, Sendable {
        let stroke: Stroke
        let timing: PhysicalChordTiming
        let gap: UInt32?
    }

    private struct PreviousTrace: Equatable, Sendable {
        let session: UUID
        let episode: UUID?
        let prompt: String?
        let writer: WriterTimingContext
        let trace: WriterChordTrace
    }

    public private(set) var validTraceCount = 0
    public private(set) var excludedTraceCount = 0
    private var samples: [Cohort: [Sample]] = [:]
    private var previous: PreviousTrace?

    mutating func observe(_ event: PracticeEvent) {
        guard event.kind == .strokeReceived, event.input?.origin == .stenoSquidTelemetry,
              let trace = event.writerChordTrace else { return }
        guard let timing = PhysicalChordTiming(trace), let stroke = event.outline?.strokes.first,
              event.outline?.strokes.count == 1 else {
            excludedTraceCount += 1
            return
        }
        let writer = trace.timingContext ?? .init(model: event.input?.deviceProfile ?? "StenoSquid",
                                                   transport: "Unknown transport", deviceID: nil, reportedRevision: nil)
        let prior = previous
        let sameStream = prior.map {
            $0.session == event.sessionID && $0.writer == writer && $0.trace.stream == trace.stream
        } == true
        if sameStream, let prior, trace.sequence &- prior.trace.sequence >= 0x80000000 || trace.sequence == prior.trace.sequence {
            excludedTraceCount += 1
            return
        }
        let hands = Set(stroke.keys.map(\.hand))
        let cohort = Cohort(writer: writer, physicalKeyCount: timing.keys.count,
                            crossesConsonantBanks: hands.contains(.left) && hands.contains(.right),
                            session: writer.comparableAcrossStreams ? nil : event.sessionID,
                            stream: writer.comparableAcrossStreams ? nil : trace.stream)
        var gap: UInt32?
        if sameStream, let prior, let first = trace.edges.first,
           prior.episode == event.practiceEpisodeID, let prompt = event.promptID, prompt == prior.prompt,
           first.sequence == prior.trace.sequence &+ 1 {
            let interval = first.milliseconds &- prior.trace.milliseconds
            if interval < 0x80000000 { gap = interval }
        }
        previous = PreviousTrace(session: event.sessionID, episode: event.practiceEpisodeID, prompt: event.promptID,
                                 writer: writer, trace: trace)
        validTraceCount += 1
        samples[cohort, default: []].append(Sample(stroke: stroke, timing: timing, gap: gap))
        if samples[cohort, default: []].count > 80 { samples[cohort]?.removeFirst() }
    }

    public var summaries: [Summary] {
        samples.compactMap { cohort, sample in
            guard let press = TimingDistribution(sample.map { Double($0.timing.pressSpread) }),
                  let release = TimingDistribution(sample.map { Double($0.timing.releaseSpread) }),
                  let duration = TimingDistribution(sample.map { Double($0.timing.duration) }) else { return nil }
            return Summary(cohort: cohort, pressSpread: press, releaseSpread: release, duration: duration,
                           withinPromptGap: TimingDistribution(sample.compactMap { $0.gap.map(Double.init) }))
        }.sorted { $0.duration.count > $1.duration.count }
    }

    public var activationPatterns: [ActivationPattern] {
        samples.flatMap { cohort, sample in
            Dictionary(grouping: sample, by: { $0.stroke }).flatMap { stroke, instances in
                Dictionary(grouping: instances, by: { $0.timing.keys.map(\.index) }).compactMap { keys, comparable in
                    guard keys.count > 1, comparable.count >= 6 else { return nil as ActivationPattern? }
                    let counts = comparable.flatMap { item in
                        item.timing.keys.filter { item.timing.pressSpread > 0 && $0.pressOffset == item.timing.pressSpread }.map(\.index)
                    }
                    guard let lastKey = keys.first(where: { key in counts.filter { $0 == key }.count * 4 >= comparable.count * 3 }) else { return nil }
                    return ActivationPattern(cohort: cohort, stroke: stroke, keyIndex: lastKey,
                                             lastPresses: counts.filter { $0 == lastKey }.count, samples: comparable.count)
                }
            }
        }.sorted { $0.samples > $1.samples }
    }
}
