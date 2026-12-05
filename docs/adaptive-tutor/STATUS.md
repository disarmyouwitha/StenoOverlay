# Adaptive Tutor status

Baseline was main at `9975d08`. Its universal build passed. There was no pre-existing automated test suite. Physical writer behavior was not measured as part of the baseline.

Last completed phase is Phase 10 on `codex/adaptive-tutor-phase-10`. Phase 9 at `50a071a` added paired chord probes. Phase 10 checks whether the practiced pattern transfers to unexposed vocabulary and schedules delayed verification.

| Phase | Branch | Commit | Checkpoint |
| --- | --- | --- | --- |
| 0 | `codex/adaptive-tutor-phase-00` | `d27a317` | Canonical physical keys and outlines, validation and provenance contracts, independent Swift package |
| 1 | `codex/adaptive-tutor-phase-01` | `a956259` | SQLite event history, transactional drill recovery and aggregate migration |
| 2 | `codex/adaptive-tutor-phase-02` | `7032995` | Replayable learner dimensions, contextual motor fingerprints and omission diagnostics |
| 3 | `codex/adaptive-tutor-phase-03` | `842cd15` | Adaptive Practice overlay, seeded selection, explainable reviews and difficulty hysteresis |
| 4 | `codex/adaptive-tutor-phase-04` | `08cd583` | Interruptions, pause, skip, hint exposure, shortcut opt-out and progress dashboard |
| 5 | `codex/adaptive-tutor-phase-05` | `3aa097b` | Lapwing provider, priority-aware Plover dictionaries and TXT/TSV/JSON exercise imports |
| 6 | `codex/adaptive-tutor-phase-06` | `13c19c7` | Connected writing, multistroke alignment, transitions, local dictation and programming text |
| 7 | `codex/adaptive-tutor-phase-07` | `769995e` | Published intermediate checkpoint with SQLite v2, backups, device-aware diagnostics, local profiles and simulations |

| 8 | `codex/adaptive-tutor-phase-08` | branch tip | One permanent learner, full local history and backup, profile controls removed |

| 9 | `codex/adaptive-tutor-phase-09` | branch tip | Same-device isolation and paired contrast with separate outcomes |

| 10 | `codex/adaptive-tutor-phase-10` | branch tip | Dictionary-aware word transfer and delayed verification |

## Automated validation

- Phase 10 passed 38 SwiftPM tests, the universal macOS build and the native isolation → contrast → unhinted word transfer test. Delayed transfer and dictionary revision behavior use deterministic test clocks.
- Phase 9 passed 35 SwiftPM tests, the universal macOS build, and the native isolation-to-contrast runtime checkpoint.
- Phase 8 passed all 33 SwiftPM tests, the universal build and the native runtime test for mixed historical slots, checkpoint reopening and complete export. Existing event rows and backups retain their original IDs.
- The core checks include schema v1 migration, 8,000-event deterministic replay, WAL backup, rollback and idempotence checks, alternative outlines, timed multistroke evidence and synthetic learners.
- The native runtime test exercised the actual macOS practice session with temporary data and simulated input. Repeated omitted final `-T` selected a `-T` probe, saved its rationale, and sustained correct attempts cleared the device-specific diagnostic. The same suite verified restart recovery, controls, imports, local profiles, input decoders and dictation clock separation.
- Universal arm64 and x86_64 builds passed at each checkpoint, including the final Phase 7 build. The final bundle passed strict signature verification.

## Remaining validation and scope

- Check visual layout and VoiceOver in the floating panel, focus handoff during real matchmaking, real Plover and Javelin writers, and actual audio playback on the owner's machine.
- Individual finger timing is unavailable from completed strokes. The local dictionary library does not read or change the writer's active Plover dictionary stack.
- Scheduler thresholds are provisional. Simulation does not establish learning outcomes. Extended speed and endurance drills, broader curriculum packs and passive learning remain future work.

## Next action

Build the current phase tip and try a short adaptive run with the owner's normal writer. Omit final `-T` in several exact-outline attempts, check **Practice Progress**, then switch focus and relaunch to verify that the actual device and accessibility flow meet expectations.
