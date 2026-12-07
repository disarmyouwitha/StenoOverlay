import SwiftUI

struct PracticeProgressView: View {
    @ObservedObject var session: PracticeSession
    let startPractice: (AdaptiveRecommendation?) -> Void

    private var profile: LearnerModel { session.learner }
    private var metrics: PracticeMetrics { profile.metrics }

    private var dueReviews: Int {
        let scheduler = ReviewScheduler()
        let now = Date()
        return profile.skills.values.filter { history in
            guard let latest = history.latest.last else { return false }
            let comfortable: TimeInterval? = latest.isConnectedText ? nil : (latest.requiresRecall
                ? profile.parameters.comfortableRecallSeconds : profile.parameters.comfortableMotorSeconds)
            return scheduler.state(for: history, comfortableSeconds: comfortable)?
                .isDue(at: now, opportunity: profile.firstAttempts) == true
        }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let recommendation = session.recommendedPractice {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Recommended practice").font(.headline)
                        Text(recommendation.explanation).font(.callout)
                        Button("Open Adaptive Practice") { startPractice(nil) }
                    }
                }
                if let error = session.historyError {
                    Text(error).font(.callout).foregroundStyle(.orange)
                }
                bottlenecks
                summary
                writerTiming
                skills
                if !session.progress.rounds.isEmpty || session.progress.practicedCount > 0 {
                    legacyPractice
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    private var bottlenecks: some View {
        let findings = session.bottlenecks
        return VStack(alignment: .leading, spacing: 10) {
            if !findings.isEmpty {
                Text("What to work on").font(.headline)
                ForEach(findings) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.subheadline.bold())
                        Text(item.finding).font(.callout)
                        Text(item.practice.explanation).font(.callout).foregroundStyle(.secondary)
                        Button("Practice \(item.practice.exercise.cue)") { startPractice(item.practice) }
                    }
                }
            }
        }
    }

    private var writerTiming: some View {
        let timing = profile.physicalTiming
        let summaries = Array(timing.summaries.filter { $0.duration.count >= 6 }.prefix(2))
        return VStack(alignment: .leading, spacing: 5) {
            if timing.validTraceCount > 0 {
                Text("StenoSquid timing").font(.headline)
                metric("Captured chords", "\(timing.validTraceCount) measured · \(timing.excludedTraceCount) excluded")
                ForEach(summaries, id: \.cohort) { observation in
                    let context = observation.cohort
                    let label = context.crossesConsonantBanks ? " · both consonant banks" : ""
                    let press = observation.pressSpread.median.formatted(.number.precision(.fractionLength(0)))
                    let release = observation.releaseSpread.median.formatted(.number.precision(.fractionLength(0)))
                    let spread = observation.pressSpread.percentile90.formatted(.number.precision(.fractionLength(0)))
                    Text("\(context.writer.model) · \(context.writer.transport) · \(context.physicalKeyCount) keys\(label)")
                        .font(.subheadline)
                    Text("For \(observation.duration.count) chords, median press spread was \(press) ms and median release spread was \(release) ms. At least 90% had a press spread of \(spread) ms or less.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let pattern = timing.activationPatterns.first(where: { pattern in
                    summaries.contains { $0.cohort == pattern.cohort }
                }) {
                    Text("On \(pattern.stroke.notation()), physical key \(pattern.keyIndex) was among the last pressed in \(pattern.lastPresses) of \(pattern.samples) matching chords.")
                        .font(.callout)
                }
                Text("Timing uses the writer’s clock. Scan, debounce, and split transport can affect the readings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Progress").font(.headline)
            if let accuracy = metrics.independentAccuracy {
                metric("Unassisted first-try accuracy",
                       "\(accuracy.formatted(.percent.precision(.fractionLength(0)))) across \(metrics.independentAttempts) attempts")
            } else {
                Text("Complete a few prompts to see your first-try accuracy.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let comparison = metrics.recentAccuracyComparison {
                let previous = comparison.previous.formatted(.percent.precision(.fractionLength(0)))
                let recent = comparison.recent.formatted(.percent.precision(.fractionLength(0)))
                metric("Recent accuracy", "\(previous) → \(recent)")
                    .help("Compares adjacent groups of recent unassisted first attempts across all exercises.")
            }
            metric("Active practice", Duration.seconds(metrics.activeSeconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
            if let spm = metrics.strokesPerMinute {
                metric("Direct input speed", "\(spm.formatted(.number.precision(.fractionLength(0)))) SPM")
                    .help("Strokes per minute during measured direct-input response intervals.")
            }
            if let latency = metrics.medianRecallSeconds {
                metric("Recent median unassisted response", "\(latency.formatted(.number.precision(.fractionLength(1)))) s")
                    .help("Includes time to read, prepare, and submit an answer.")
            }
            if let trend = profile.fluency.trends(device: session.diagnosticDevice).first(where: { $0.cohort.assistance == .none }) {
                let earlier = trend.earlier.median.formatted(.number.precision(.fractionLength(1)))
                let recent = trend.recent.median.formatted(.number.precision(.fractionLength(1)))
                metric("Response time for \(trend.cohort.kind.label)", "\(earlier) s → \(recent) s")
                    .help("Compares two groups of \(trend.recent.count) correct unassisted responses with the same exercise and input type.")
            }
            let transfer = profile.transferProgress
            if transfer.independent > 0 {
                metric("Applied a pattern independently", "\(transfer.independent) new words")
                if transfer.delayed > 0 {
                    metric("Recalled after a delay", "\(transfer.retained) of \(transfer.delayed) word checks")
                }
            }
            metric("Practiced skills", "\(profile.skills.count)")
            metric("Due reviews", "\(dueReviews)")
        }
    }

    private var skills: some View {
        VStack(alignment: .leading, spacing: 8) {
            skillGroup("Skills to reinforce", standing: .weak)
            skillGroup("Strong skills", standing: .strong)
            let diagnoses = profile.omissionDiagnostics(device: session.diagnosticDevice)
            if !diagnoses.isEmpty {
                Text("Recent raw-stroke patterns").font(.headline)
                if let device = session.diagnosticDevice { Text(device).font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(diagnoses.prefix(6)), id: \.key) { item in
                    metric(item.key.rawValue, "Omitted in \(item.omissions) of \(item.opportunities) relevant strokes")
                }
            }
            let sequence = profile.diagnosticErrors(device: session.diagnosticDevice)
            if sequence.omittedStrokes + sequence.extraStrokes > 0 {
                metric("Recent stroke sequences", "\(sequence.omittedStrokes) omitted · \(sequence.extraStrokes) extra")
            }
            if !profile.skills.isEmpty {
                Text("Skill confidence grows with repeated observations. Limited evidence can mean a skill is still unknown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func skillGroup(_ title: String, standing: SkillStanding) -> some View {
        let entries = profile.skills.compactMap { (id, history) -> (id: String, estimate: SkillEstimate, dimension: LearningDimension)? in
            for dimension in [LearningDimension.recall, .motor, .recognition] {
                let estimate = history.estimate(dimension)
                if estimate.count > 0 {
                    return estimate.standing(profile.parameters) == standing ? (id, estimate, dimension) : nil
                }
            }
            return nil
        }.sorted { lhs, rhs in
            lhs.estimate.count == rhs.estimate.count ? lhs.id < rhs.id : lhs.estimate.count > rhs.estimate.count
        }
        return VStack(alignment: .leading, spacing: 4) {
            if !entries.isEmpty {
                Text(title).font(.headline)
                ForEach(Array(entries.prefix(8)), id: \.id) { entry in
                    let label = entry.id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? entry.id
                    let confidence = entry.estimate.confidence(profile.parameters) >= 0.55 ? "more evidence" : "early estimate"
                    metric(label, "\(entry.dimension.rawValue.capitalized) · \(entry.estimate.count) attempts · \(confidence)")
                }
            }
        }
    }

    private var legacyPractice: some View {
        DisclosureGroup("Word drill history") {
            VStack(alignment: .leading, spacing: 5) {
                metric("Words practiced", "\(session.progress.practicedCount)")
                ForEach(Array(session.progress.rounds.prefix(8).enumerated()), id: \.offset) { _, round in
                    HStack {
                        Text(round.template)
                        Spacer()
                        Text("\(round.accuracy)% first try")
                        Text(round.date, format: .dateTime.month(.abbreviated).day())
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
