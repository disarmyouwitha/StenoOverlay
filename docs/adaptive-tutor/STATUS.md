# Implementation status

- Baseline is main at `9975d08` with a clean tree and no pre-existing test suite.
- Current checkpoint is Phase 0 on `codex/adaptive-tutor-phase-00`, based on the baseline.
- The baseline universal build passed. Canonical strokes, outlines, validation, input provenance, and practice event contracts have been extracted with independent SwiftPM tests.
- Manual validation remains for every writer and the floating overlay. No baseline hardware behavior was exercised.
- Next is Phase 1 SQLite storage and integration with all existing drills.

Phase 0 completed. Two SwiftPM tests passed and the universal app built and passed strict signature verification. The managed shell denied the default Swift compiler cache, so tests ran using the approved Swift test execution. No application baseline regression was identified by automated checks.

Phase 1 underway on `codex/adaptive-tutor-phase-01` from completed Phase 0 commit `d27a317`. Implementing the SQLite event log, transactional session checkpoints and drill integration.

Phase 1 completed. All existing drills now persist attempts and actual input provenance, including key and chord attempts that have no associated word. Failed attempts and the open round are recoverable. Existing defaults remain available and their first observed aggregate snapshot is imported without inventing individual attempts. Six SwiftPM tests passed and the universal macOS build passed signature verification. SwiftPM located the macOS SDK SQLite header even though pkg-config had no local SQLite entry.

Physical writer and translated-text interactions still need manual verification. Completed-stroke latency measures receipt of a completed chord and applies only to direct inputs. Translated submissions preserve the full submitted draft and are graded using the existing last-word behavior. Detailed multistroke timing, explicit skip controls and an abandonment reason for restarted rounds are pending.

Next is Phase 2 on `codex/adaptive-tutor-phase-02`. Rebuild the student profile from persisted events.
