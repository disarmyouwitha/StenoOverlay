import SwiftUI

struct PracticeProgressView: View {
    @ObservedObject var session: PracticeSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(session.progress.practicedCount) words practiced · \(session.progress.strong.count) strong · \(session.progress.trouble.count) to review")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !session.progress.trouble.isEmpty {
                        wordRecords("Trouble words", records: session.progress.trouble)
                    }
                    if !session.progress.strong.isEmpty {
                        wordRecords("Strong words", records: session.progress.strong)
                    }
                    if !session.progress.rounds.isEmpty {
                        Text("Recent rounds").font(.caption.bold())
                        ForEach(Array(session.progress.rounds.prefix(8).enumerated()), id: \.offset) { _, round in
                            HStack {
                                Text(round.template)
                                Spacer()
                                Text("\(round.accuracy)% first try")
                                    .foregroundStyle(.secondary)
                                Text(round.date, format: .dateTime.month(.abbreviated).day())
                                    .foregroundStyle(.secondary)
                            }.font(.caption)
                        }
                    }
                    if session.progress.rounds.isEmpty && session.progress.practicedCount == 0 {
                        Text("Complete a round to see your progress here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
}
    private func wordRecords(_ title: String, records: [(word: String, record: WordRecord)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold())
            ForEach(Array(records.prefix(12).enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.word)
                    Spacer()
                    Text("\(item.record.firstTry)/\(item.record.completed) first try · \(item.record.misses) misses")
                        .foregroundStyle(.secondary)
                    if item.record.completed > 0 {
                        Text(item.record.usualSeconds, format: .number.precision(.fractionLength(1)))
                            .foregroundStyle(.secondary)
                        Text("s").foregroundStyle(.secondary)
                    }
                }.font(.caption)
            }
        }
    }

}
