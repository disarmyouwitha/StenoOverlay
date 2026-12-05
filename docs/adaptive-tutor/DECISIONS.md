# Decisions

- Adaptive-first practice uses a deterministic learner, structured curriculum and Lapwing as its first provider.
- Versioned local SQLite events are the replay source. Keep derived estimates rebuildable.
- Preserve native macOS adapters and overlay. Compile shared source in the existing universal bundle script and run independent core tests through SwiftPM.
- Canonical key positions are stable. Number notation and explicit number-bar forms can refer to the same stroke.
- Raw completed strokes provide chord identity. They provide no individual finger timing. Typed outline tokens can validate outline tasks and carry their own provenance.
- Initial learner defaults use a 24-opportunity window, a two-success/two-failure prior, four observations before assigning strength, and a 20-hour cross-session gate for delayed recall. Comfortable completed-chord and recall times start at two and three seconds. These are versioned engineering defaults in `LearnerParameters`.
- Physical fingerprints identify differences between required and observed chords. An isolated probe can test whether a missing key pattern transfers across words and devices.
- Initial scheduling uses the requested weights and reserves rotating opportunities for recent omissions, due reviews and unpracticed material. A three-item cooldown limits repeats. Difficulty moves after two independent eight-response windows agree and uses available timing to support advancement.
- Early reviews use intervening prompt counts with a ten-minute fallback. Comfortable attempts can progress from one hour to twenty hours. An observed successful delayed recall supports a three-day review. These intervals are provisional engineering defaults.
- Dictionary imports use ordered snapshots with newest first by default. Among effective plain-text alternatives, dictionary priority wins before stroke count and canonical spelling. An external writer's active dictionary revision is only known when the tutor itself supplies the exercise content.
- Imported exercises are declarative. A translated text file uses whole-prompt confirmation. TSV and JSON outline activities use explicit canonical target outlines. An accepted outline that is also a longer alternative's prefix can be confirmed without adding another stroke.
- Connected text is graded as a whole. Programming prompts preserve case. The initial scheduler uses accuracy and review evidence for longer connected material because a single-word latency threshold would misclassify those responses.
- Dictation uses the selected local macOS speech voice and explicitly starts playback on request. Replaying an already delivered prompt is assisted exposure. Speech time and response time remain separate. No fixed WPM target is applied.
- Use separate active-episode and durable-session identifiers. This lets the learner recognize delayed recall across interruptions without resetting a continuous drill.
- StenoOverlay serves one person. Prior storage slots contribute to the same learner, with the last-used checkpoint and legacy aggregates intact. Retain SQLite backup and JSON export. Remove profile creation and switching.

- A transfer prompt measures whether the learner can apply a practised chord pattern to new vocabulary. If a valid local alternative avoids the pattern, choose a different word. Give that alternative ordinary vocabulary credit when applicable.
- The transfer retest uses the active dictionary revision, an unassisted first result and the existing 20-hour interval measured from the learner's latest exposure.

- Keep each educational stage interpretable. The tutor can follow an isolation result with a chord contrast, test the pattern in a fresh word, offer theory after a miss, and ask for the successful word in a sentence. A pattern match is a teaching signal. The actual sentence assessment stays grounded in translated text.

- Adaptive Practice defaults to showing full outlines when available. The persistent checkbox lets the learner turn off this extra help, while ordinary teaching hints and the one-off Hint button remain available. Outline exposure remains in the attempt evidence if the learner hides it before answering.


- Pace beginner Adaptive Practice using up to twelve first attempts and a minimum of eight at each step. Require 80% first-try success and success across several distinct exercises before expanding the pool. A drop at a previously passed step closes harder choices. Manual drills remain available.
- Within 450 ms, a typed copy of a just-completed stroke can be dropped at the next prompt when that prompt does not expect it. This also covers echoes shared with a raw feed. A repeat that the next prompt expects remains valid.
