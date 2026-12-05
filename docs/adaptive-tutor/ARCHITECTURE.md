# Architecture

`Sources/StenoCore` is a Swift package target with no UI dependencies. The existing universal app build compiles the same source files. Carbon key codes, HID transport, Javelin tape, Plover log polling, typed outline input and translated text remain adapter concerns.

The core represents standard steno as ordered physical key bits. Left and right key identities are distinct. An outline is a nonempty stroke sequence. Text spelling can preserve writer conventions at the adapter while canonical comparison uses key masks. Validation, result, assistance and timing quality are independent of each other.

At baseline the overlay owns `DrillRun`, accepts one answer at a time, resets uptime on focus and stores word aggregates in UserDefaults. Both-hands, finger and vowel drills do not update those aggregates. The event contract provides a route for all drills to emit original evidence.

SQLite stores immutable JSON event envelopes under increasing replay sequence numbers. Each attempt and its resulting checkpoint commit together. Event UUIDs prevent duplicate inserts, with secondary indexes for student/date, session and skill. The application uses a single local student and one active checkpoint. Older UserDefaults bytes are snapshotted to a separate legacy table. The current manual progress view still consumes its own aggregate projection from UserDefaults.

The native adapter supplies the actual input origin and a coarse device model where available. Keyboard and direct HID arrivals can carry completed-stroke latency. Plover log and tape polling do not establish that latency. Focus loss invalidates the entire open prompt's latency, including after the prompt is recovered.

The learner consumes attempt events in sequence order. It separates explicit outline recognition, unassisted recall, exact raw-stroke execution, comfortable response time, and delayed recall. Skill profiles use a bounded recent window, a smoothed success estimate and an evidence-dependent confidence estimate. Only the submitted exercise skill receives a proficiency update. Constituent keys can receive physical error observations and diagnostic proposals.

Fingerprints use missing, extra and matched physical bits. A single missing key paired with a single extra key warrants a substitution observation. Across longer sequences only equal-length positions are currently compared. Recent omission priority uses expected opportunities as its denominator. All-time observations retain context and device profiles.

Adaptive Practice appends the completion, next prompt and updated checkpoint as one batch. It selects from versioned exercise definitions shared with the runtime's validation targets. The checkpoint stores one active adaptive prompt, seeded sampler, recent selections and difficulty windows. Review dates are derived from attempt timestamps and opportunity counts at replay. The overlay presents the reason saved with the selection.

The active session hides prompts while the panel is unfocused or paused. Pauses, skips, completions and assistance are recorded explicitly. Conservatively discard latency after interruption and intervals longer than 30 seconds with no practice interaction. The dashboard uses accumulated observed time, recent first-try outcomes and directly measured completed strokes. SPM and recall latency are shown only when supporting evidence exists.

Theory content is supplied through `TheoryProvider`. The Lapwing implementation uses the repo's attributed outline resources and a small original set of key, onset, coda and vowel exercises. Dictionary and custom exercise data live in `library.json` in Application Support. High-priority Plover entries shadow lower entries, including formatting commands. Ambiguous aliases and contextual translations are withheld from standalone lookup. The saved prompt target records the exact outlines and ordered dictionary revision used for scoring. External Plover dictionary configuration is independent of the local library.

Multistroke exercises keep a durable draft and individual stroke events. Completed direct-input strokes supply first-stroke and interstroke durations only while the clock remains valid. Alignment minimizes stroke edits and favors exact anchors. If multiple best alignments remain, the learner retains the event and avoids attributing a key or transition failure. A missing whole stroke is a sequence observation. Connected text exercises validate the whole submission without projecting physical errors. Local dictation records playback separately and starts the response clock when playback finishes.

Schema v2 indexes events that affect the learner projection. Original v1 rows remain eligible for replay without a payload rewrite. SQLite's backup API copies a consistent database snapshot, including committed writes still in WAL. The app replays all observations into one learner and exports the entire practice history. Previous storage identifiers are kept as provenance, and the open checkpoint remains in its last-used slot.

A practice episode represents an active stretch inside a durable session. A delayed result can count after a later episode in the same continuous round. Older events fall back to the session identifier. Adaptive prompt events keep their reason, explanation and scheduler parameter version for later inspection.

After a successful raw isolation probe, recurring key omissions can lead to a paired comparison and focus chord. The pair shares a vowel from an observed error context where available. A repeated, unambiguous substitution can supply the comparison key. Each role has its own observed outcome and the checkpoint carries the queued second prompt.

Successful contrast pairs open unhinted transfer checks on words the tutor has never shown. Every accepted outline must contain the same tested chord pattern. The active local dictionary can replace a bundled outline or suppress a shadowed entry. Replaying old prompts and attempts prevents previously shown words from being counted as fresh. A delayed check requires an independently successful first check and enough time since the most recent exposure.

A missed independent transfer can open a matching Lapwing concept with its outline and teaching note visible. The presentation records hint exposure. Successful transfer can lead to a sentence containing the same word. Its skill evidence covers the full translated sentence. Familiar constituent keys let the tutor offer an unhinted vocabulary introduction, and established recall earns another independent attempt before automatic help.


The opt-in StenoSquid USB source reads complete Javelin paper-tape chords and physical key transitions timestamped by the left controller. It persists edge timings and sequence information alongside graded strokes. Missing edges invalidate the timing trace. Plover is unnecessary for this path, and USB polling delay does not enter the learner's recall latency.
