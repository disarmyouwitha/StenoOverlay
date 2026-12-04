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

Phase 4 underway on `codex/adaptive-tutor-phase-04` from published Phase 3 commit `842cd15`. Adding pause, skips, assistance and evidence-based progress, with automated coverage of the macOS runtime path.

Phase 4 completed. Continuous practice now supports manual pause and resume, instant focus interruption, restart recovery, skip, requestable full hints and partial hints after an adaptive miss. Steno shortcuts can be disabled. The Practice Progress dashboard reads actual learner evidence and opens the recommended activity. All 16 SwiftPM tests passed. The automated macOS runtime test recovered a wrong answer, pause, corrected answer, skipped prompt and adaptive checkpoint, and verified replay parity and shortcut exclusion. The universal bundle passed strict signature verification.

Physical writer behavior, small-panel layout and focus handoff during a real match still need manual validation. Active time excludes gaps longer than 30 seconds. SPM is only reported for directly measured steno input. Next is Phase 5 on `codex/adaptive-tutor-phase-05` for Lapwing content, personal dictionaries and exercise imports.

Phase 5 underway on `codex/adaptive-tutor-phase-05` from published Phase 4 commit `08cd583`. Extracting Lapwing content into a provider and adding local dictionary and data-only exercise imports.

Phase 5 completed. Lapwing supplies separated theory concepts, skill prerequisites and exercises. Plover dictionaries import locally with priority and conflict handling. TXT, TSV and versioned JSON create exercises through the same runtime as bundled drills. Historical targets retain their dictionary revisions. All 19 SwiftPM tests passed, the native runtime test accepted a shorter alternative with an overlapping prefix and graded a full imported sentence, and the universal bundle passed strict signature verification.

The app's dictionary stack is independent of the writer's active Plover configuration. Formatting and alias conflicts are excluded from standalone reverse lookup. External dictionary priority and writer output still need manual validation. Next is Phase 6 on `codex/adaptive-tutor-phase-06` for built-in connected writing, sequence diagnostics and advanced recommendations.

Phase 6 underway on the cumulative phase-06 branch from published Phase 5 commit 3aa097b. Adding built-in sentence, sequence and dictation activities with a sequence-aware evidence path.

Phase 6 completed. Built-in multistroke words, sentence copying, dictation and programming text are available from the drill picker. The adaptive pool includes multistroke and connected material. The learner records aligned transitions, sequence omissions and reliable direct-input intervals, and withholds ambiguous physical attribution. All 22 SwiftPM tests passed. The native runtime test completed a bundled multistroke exercise and verified response timing after simulated audio delivery. The universal bundle passed strict signature verification.

Actual speaker output, installed speech voices, physical writer behavior and longer sessions remain to be checked manually. Speed bursts, endurance sessions and more specialized content remain optional extensions. Next is Phase 7 on `codex/adaptive-tutor-phase-07` for synthetic learners, persistence hardening and data portability.

Phase 7 underway on the cumulative phase-07 branch from published Phase 6 commit 13c19c7. Adding synthetic scope tests, profile-aware raw-stroke diagnostics, efficient replay and backups.

Phase 7 storage and evaluation checkpoint. All 31 SwiftPM tests passed, including 8,000-event replay, schema v1 migration, WAL backup and deterministic learner simulations. The native runtime verified local profile recovery and adapter regressions. The universal bundle passed strict signature verification. Follow-up hardening will record selection reasons and distinguish a resumed practice episode from the continuous durable session.
