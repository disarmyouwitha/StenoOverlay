import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PracticeLibraryView: View {
    @ObservedObject var session: PracticeSession
    let openPractice: (String?) -> Void
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Import Plover Dictionary…") { pick(dictionary: true) }
                Button("Import Exercises…") { pick(dictionary: false) }
            }
            if let message = error ?? session.libraryError {
                Text(message).font(.callout).foregroundStyle(.orange)
            }
            List {
                Section("Plover dictionaries") {
                    if session.library.dictionaries.isEmpty {
                        Text("Import a Plover JSON dictionary to practice its plain-text translations.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(session.library.dictionaries.enumerated()), id: \.element.id) { index, dictionary in
                            HStack {
                                Text(dictionary.name).lineLimit(1)
                                Spacer()
                                Button { changePriority(dictionary.id, by: -1) } label: { Image(systemName: "arrow.up") }
                                    .disabled(index == 0)
                                    .accessibilityLabel("Increase priority for \(dictionary.name)")
                                    .help("Increase priority")
                                Button { changePriority(dictionary.id, by: 1) } label: { Image(systemName: "arrow.down") }
                                    .disabled(index == session.library.dictionaries.count - 1)
                                    .accessibilityLabel("Decrease priority for \(dictionary.name)")
                                    .help("Decrease priority")
                            }
                            .buttonStyle(.borderless)
                        }
                        Text(session.dictionaryContentDescription).font(.caption).foregroundStyle(.secondary)
                        Button("Practice Dictionary Words") { openPractice(nil) }
                    }
                }
                Section("Exercise sets") {
                    if session.library.imports.isEmpty {
                        Text("Import TXT, TSV or versioned JSON exercises.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(session.library.imports) { set in
                            HStack {
                                Text(set.name).lineLimit(1)
                                Spacer()
                                Text("\(set.exercises.count) prompts").foregroundStyle(.secondary)
                                Button("Practice") { openPractice(set.id) }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Practice \(set.name)")
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(14)
    }

    private func changePriority(_ id: String, by delta: Int) {
        do {
            try session.moveDictionary(id, by: delta)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func pick(dictionary: Bool) {
        let dialog = NSOpenPanel()
        dialog.title = dictionary ? "Import Plover Dictionary" : "Import Practice Exercises"
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.allowedContentTypes = dictionary ? [.json] : [.json, .plainText, .tabSeparatedText]
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do {
            if dictionary {
                try session.importDictionary(from: url)
            } else {
                try session.importExercises(from: url)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
