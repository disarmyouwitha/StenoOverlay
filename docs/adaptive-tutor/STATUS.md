# Adaptive Tutor status

Baseline was main at `9975d08`. Its universal build passed. There was no pre-existing automated test suite. Physical writer behavior was not measured as part of the baseline.

Phases 14–20 extend the personal tutor from skill-specific progression through the Practice Progress report. In the report, start a suggested exercise directly from a finding.

| Phase | Branch | Commit | Checkpoint |
| --- | --- | --- | --- |
| 0 | `codex/adaptive-tutor-phase-00` | `d27a317` | Canonical physical keys and outlines, validation and provenance contracts, independent Swift package |
| 1 | `codex/adaptive-tutor-phase-01` | `a956259` | SQLite event history, transactional drill recovery and aggregate migration |
| 2 | `codex/adaptive-tutor-phase-02` | `7032995` | Replayable learner dimensions, contextual motor fingerprints and omission diagnostics |
| 3 | `codex/adaptive-tutor-phase-03` | `842cd15` | Adaptive Practice overlay, seeded selection, explainable reviews and difficulty hysteresis |
| 4 | `codex/adaptive-tutor-phase-04` | `08cd583` | Interruptions, pause, skip, hint exposure, shortcut opt-out and progress dashboard |
| 5 | `codex/adaptive-tutor-phase-05` | `3aa097b` | Lapwing provider, priority-aware Plover dictionaries and TXT/TSV/JSON exercise imports |
| 6 | `codex/adaptive-tutor-phase-06` | `13c19c7` | Connected writing, multistroke alignment, transitions, local dictation and programming text |
| 7 | `codex/adaptive-tutor-phase-07` | `4d009cc` | SQLite backup, device-specific diagnostics, deterministic simulation and adaptive loop validation |
| 8 | `codex/adaptive-tutor-phase-08` | `72d986b` | One permanent learner, full local history and backup, profile controls removed |
| 9 | `codex/adaptive-tutor-phase-09` | `50a071a` | Same-device isolation and paired contrast with separate outcomes |
| 10 | `codex/adaptive-tutor-phase-10` | `a9d8161` | Dictionary-aware word transfer and delayed verification |
| 11 | `codex/adaptive-tutor-phase-11` | branch tip | Targeted theory instruction, connected application and adaptive assistance |
| 12 | `codex/adaptive-tutor-phase-12` | branch tip | Persistent full-outline checkbox with recorded assistance |
| 13 | `codex/adaptive-tutor-phase-13` | branch tip | Beginner progression and typed-echo protection |
| 14 | `codex/adaptive-tutor-phase-14` | branch tip | Skill-specific readiness and targeted foundational correction |
| 15 | `codex/adaptive-tutor-phase-15` | branch tip | Guided introduction, independent practice, and restored hints after repeated misses |
| 16 | `codex/adaptive-tutor-phase-16` | branch tip | Repeated same-device contrast checks and guided diagnosis after transfer misses |
| 17 | `codex/adaptive-tutor-phase-17` | branch tip | Replayable physical timing baselines and recurring activation order for comparable chords |
| 18 | `codex/adaptive-tutor-phase-18` | branch tip | Personal response-time baselines and accurate-but-hesitant reinforcement |
| 19 | `codex/adaptive-tutor-phase-19` | branch tip | Verified Lapwing lessons with independent practice and delayed application |
| 20 | `codex/adaptive-tutor-phase-20` | branch tip | Actionable bottleneck findings and separate StenoSquid timing observations |

## Automated validation

- The cumulative Phase 20 SwiftPM suite passed all 52 tests. Coverage includes independent progression, assisted and unassisted responses, repeated contrast checks, malformed telemetry, writer-specific response timing, dictionary-aware theory application, and the sample counts in the bottleneck report. The native runtime verified that a finding opens the exact recommended exercise and saves its rationale.
- Phase 13 passed all 43 SwiftPM tests, including new-learner progression and a return to single keys after recent letter misses. The native runtime check confirmed the saved-prompt step-back, ignored a fast previous-stroke echo, retained a later wrong answer, and accepted consecutive expected identical strokes.
- Phase 12 passed all 41 SwiftPM tests. The native test verified that the checkbox shows the full outline on a resumed prompt, preserves assistance when unchecked, remembers the setting, and retains the one-off Hint button.
- Phase 11 passed all 41 SwiftPM tests, the universal macOS build, and the native isolation → contrast → unhinted word transfer → connected sentence test. Core tests also verified guided theory after a miss and assistance timing for established recall.
- Phase 10 passed 38 SwiftPM tests, the universal macOS build and the native isolation → contrast → unhinted word transfer test. Delayed transfer and dictionary revision behavior use deterministic test clocks.
- Phase 9 passed 35 SwiftPM tests, the universal macOS build, and the native isolation-to-contrast runtime checkpoint.
- Phase 8 passed all 33 SwiftPM tests, the universal build and the native runtime test for mixed historical slots, checkpoint reopening and complete export. Existing event rows and backups retain their original IDs.
- The core checks include schema v1 migration, 8,000-event deterministic replay, WAL backup, rollback and idempotence checks, alternative outlines, timed multistroke evidence and synthetic learners.
- The native runtime test exercised the actual macOS practice session with temporary data and simulated input. Repeated omitted final `-T` selected a `-T` probe, saved its rationale, and sustained correct attempts cleared the device-specific diagnostic. The same suite verified restart recovery, controls, imports, preserved legacy slots, input decoders and dictation clock separation.
- Universal arm64 and x86_64 builds passed at each checkpoint, through Phase 13. The final bundle passed strict signature verification.

Lapwing lesson explanations are original. The mappings were checked against the [Lapwing theory guide](https://lapwing.aerick.ca/Appendix-D.html) and [suffix key chapter](https://lapwing.aerick.ca/Chapter-14.html). Application outlines come from the bundled MIT-licensed dictionary.

## Remaining validation and scope

- Check visual layout and VoiceOver in the floating panel, focus handoff during real matchmaking, real Plover and Javelin writers, and actual audio playback on the owner's machine.
- StenoSquid physical timing comes from device-side edges. Host arrival, split-link latency, scan and debounce effects cannot be isolated with the current data. Records without a confirmed device identity and reported revision are grouped within one practice session and telemetry stream. Plover and ordinary Javelin strokes continue to work without physical timing.
- The local dictionary library does not read or change the writer's active Plover dictionary stack.
- Scheduler thresholds are provisional. Simulation does not establish learning outcomes. Extended speed and endurance drills, broader curriculum packs and passive learning remain future work.

## Next action

In Practice Progress, open an exercise from What to work on and try it with the normal writer. Compare the guidance with how the error feels in actual practice. With StenoSquid connected, check the timing observations over both USB and Bluetooth. Return after a day to see which learned patterns are offered for delayed review.
