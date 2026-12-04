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

Phase 2 underway on `codex/adaptive-tutor-phase-02` from published Phase 1 commit `a956259`. The learner projection consumes stored events in replay order and keeps physical error diagnostics independent of vocabulary scoring.

Phase 2 completed. The macOS app rebuilds the learner on launch and advances it after durable submissions. The core tracks separate evidence for recognition, recall, motor execution, automaticity and delayed recall. It ranks repeated raw-stroke key omissions and keeps device/context breakdowns. Ten SwiftPM tests passed and the universal macOS build passed strict signature verification.

Runtime hardware validation remains pending. Current diagnostics suggest probes from recent omissions. More nuanced sequence alignment, curriculum graphs and richer diagnosis will come in later phases. Next is Phase 3 on `codex/adaptive-tutor-phase-03` to select and present the next exercise.

Phase 3 underway on `codex/adaptive-tutor-phase-03` from published Phase 2 commit `7032995`. The scheduler prioritizes diagnostic probes and due reviews while rotating among new and familiar exercises.

Phase 3 implementation includes continuous Adaptive Practice, bundled key/chord and one-stroke vocabulary exercises, spaced review reconstructed from events, weighted seeded selection, prompt reasons, and hysteretic difficulty. Four scheduler tests cover targeted selection, deterministic recovery and variety, review intervals, and advancement. The next checkpoint is Phase 4 with explicit pause, skip and hint controls, an expanded Practice Progress dashboard, and an automated native-runtime exercise.

Phase 3 completed. All 14 SwiftPM tests passed and the final universal bundle passed strict signature verification. The app opens in Adaptive Practice when there is no unfinished session. The original drill picker and writer integrations remain available. Manual validation is still pending. A dedicated contrast curriculum and generalization probes beyond the initial key isolation and chord pool remain future work.
