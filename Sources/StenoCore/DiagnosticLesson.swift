import Foundation

public struct ChordContrast: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case comparison, focus }

    public let key: StenoPhysicalKey
    public let base: StenoPhysicalKey
    public let comparison: Outline
    public let focus: Outline
    public let role: Role

    var groupID: String { "contrast:\(key.rawValue):\(comparison.notation):\(focus.notation)" }
    var skillID: String { "\(groupID):\(role.rawValue)" }

    var matchedRole: Self {
        Self(key: key, base: base, comparison: comparison, focus: focus, role: role == .focus ? .comparison : .focus)
    }

    func recommendation(observation: KeyDiagnostic, substitution: StenoPhysicalKey?) -> AdaptiveRecommendation {
        let target = role == .comparison ? comparison : focus
        let skill = SkillDefinition(id: skillID, label: target.notation, domain: .chord,
                                    prerequisites: [SkillDefinition.key(key).id])
        var exercise = ExerciseDefinition(id: skillID, cue: target.notation,
                                          target: PracticeTarget(mode: .exactOutline, outlines: [target]),
                                          skills: [skill], source: "Chord contrast", difficulty: 2, utility: 0.8)
        exercise.contrast = self
        let reason: String
        if let substitution {
            reason = "Compare \(comparison.notation) and \(focus.notation). Your recent strokes sometimes used \(substitution.rawValue) where \(key.rawValue) was expected."
        } else {
            reason = "Compare \(comparison.notation) and \(focus.notation). \(observation.omissions) of \(observation.opportunities) recent strokes omitted \(key.rawValue)."
        }
        return AdaptiveRecommendation(exercise: exercise, reason: .keyContrast, explanation: reason, showInitialHint: false)
    }
}

extension LearnerModel {
    func hasRepeatedContrastSuccess(_ contrast: ChordContrast, device: String?) -> Bool {
        let roles = [contrast, contrast.matchedRole].map { role in
            skills[role.skillID]?.estimate(.motor).recent ?? []
        }
        let devices = device.map { [Optional($0)] } ?? Array(Set(roles.flatMap { $0.map(\.deviceProfile) }))
        return devices.contains { profile in
            roles.allSatisfy { observations in
                let recent = observations.filter { $0.deviceProfile == profile }.suffix(2)
                return recent.count == 2 && recent.allSatisfy { $0.correct && $0.assistance == .none }
            }
        }
    }

    func contrasts(device: String?) -> [(pair: ChordContrast, observation: KeyDiagnostic, substitution: StenoPhysicalKey?)] {
        let recent = diagnosticErrors(device: device)
        return omissionDiagnostics(device: device).compactMap { observation in
            let key = observation.key
            guard key != .number, key != .star,
                  let isolated = skills[SkillDefinition.key(key).id]?.estimate(.motor).recent.last(where: {
                      device == nil || $0.deviceProfile == device
                  }), isolated.correct, firstAttempts - isolated.opportunity < parameters.recentWindow else { return nil }

            let omissions = recent.omissionsByChord[key] ?? [:]
            let preferred = omissions.keys.sorted {
                let lhs = omissions[$0, default: 0], rhs = omissions[$1, default: 0]
                return lhs == rhs ? $0.notation() < $1.notation() : lhs > rhs
            }
            let possible: [StenoPhysicalKey] = [.a, .o, .e, .u]
            let bases = possible.filter { $0 != key }
            let base = preferred.lazy.flatMap(\.keys).first(where: bases.contains) ?? bases[0]
            let substitutions = recent.substitutions.filter {
                $0.key.expected == key && $0.key.performed != base && $0.value >= 2
            }.sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key.performed.rawValue < rhs.key.performed.rawValue : lhs.value > rhs.value
            }
            let alternative = substitutions.first?.key.performed
            let controlKeys = [base] + (alternative.map { [$0] } ?? [])
            guard let compare = Outline(strokes: [Stroke(keys: controlKeys)]),
                  let focus = Outline(strokes: [Stroke(keys: [base, key])]) else { return nil }
            let pair = ChordContrast(key: key, base: base, comparison: compare, focus: focus, role: .comparison)
            return (pair, observation, alternative)
        }
    }
}
