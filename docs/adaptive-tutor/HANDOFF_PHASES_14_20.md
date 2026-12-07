# StenoOverlay: Personal Tutor Intelligence and Refinement

## 1. Project direction

Excellent progress over the weekend. StenoOverlay has evolved substantially beyond its original implementation, and the foundations of an adaptive stenography tutor are now in place.

Continue development from the latest main branch. The most recent architecture review was based on commit `abbecded`. Inspect the current repository before implementing changes, as additional work may have occurred.

Our objective remains to build an exceptionally capable personal stenography tutor for exactly one permanent student: Joshua.

We are not building a commercial educational platform. We want sophisticated educational intelligence, not sophisticated administrative infrastructure.

The tutor should continuously improve its understanding of the student and use that understanding to provide increasingly effective instruction throughout his stenography learning journey.

## 2. Development instructions

- Continue incrementally from the existing implementation.
- Preserve the working application, practice history, writer integrations, and completed features.
- Inspect existing functionality before implementing anything proposed below.
- Work autonomously and make reasonable, reversible engineering decisions.
- Create a new cumulative development branch for each phase.
- Commit and push completed phases remotely before continuing.
- Do not wait for owner approval between phases.
- Keep main stable and leave completed branches available for review.
- Use targeted regression tests rather than excessively expanding the test suite.
- Keep documentation concise. Maintain an accurate implementation status and document significant decisions.
- Do not introduce unnecessary dependencies or infrastructure.

Prioritize actual improvements to the student's learning experience.

## 3. Phase 14: Improve adaptive curriculum progression

### Problem

The current foundational pacing system provides a useful beginner progression:

- Individual keys.
- Short chords.
- Starter words.
- Open adaptive practice.

However, this progression is relatively global. Difficulty in one foundational area could potentially restrict progress in other areas where the student is already proficient.

We want the tutor to recognize uneven skill development.

### Objectives

Move toward independent, evidence-based skill progression while preserving the benefits of structured beginner pacing.

For example, a student may have:

- Excellent left-hand consonant proficiency.
- Developing vowel proficiency.
- Weak right-hand consonant combinations.
- Strong recall of several common briefs.

The tutor should reinforce the weaker areas without unnecessarily preventing advancement in stronger ones.

### Implementation priorities

- Identify how existing foundational gates interact with individual skill estimates.
- Prefer skill-specific progression and soft prerequisites over global restrictions.
- Preserve introductory pacing for genuinely unfamiliar material.
- Allow vocabulary expansion using already established constituent skills.
- Reintroduce foundational exercises when relevant evidence indicates regression.
- Avoid repeatedly drilling individual keys that are already sufficiently established.
- Keep unfamiliar skills distinct from demonstrated weaknesses.
- Preserve access to more advanced manual exercises.

### Acceptance criteria

A weakness in one skill domain should increase relevant corrective practice without unnecessarily suppressing unrelated learning opportunities.

The tutor should be able to explain both why it is reinforcing a skill and why it considers the student ready for new material.

## 4. Phase 15: Adaptive assistance and independent recall

### Problem

The existing Always Show Outlines setting is useful for a beginner, but permanently displayed outlines limit the tutor's ability to measure independent recall.

A student who can accurately copy a chord does not necessarily know how to construct or recall that chord independently.

### Objectives

Make assistance an intelligent instructional decision rather than a purely global setting.

Preserve the existing manual outline visibility control, but introduce an adaptive assistance policy.

### Proposed behavior

| Student evidence | Suggested assistance |
|---|---|
| Completely unfamiliar concept | Full outline and relevant explanation |
| Recently introduced material | Full or partial outline |
| Developing recall | Hidden outline with readily available assistance |
| Established independent recall | No initial hint |
| Repeated difficulty | Restore appropriate assistance |
| Delayed retention check | No initial hint |

These are starting policies, not rigid requirements.

### Implementation priorities

- Select assistance according to the student's evidence for the particular skill or word.
- Distinguish recognition, assisted execution, independent recall, and retained recall.
- Avoid permanently hiding outlines for material the student has never learned.
- Allow the student to request assistance immediately.
- Consider partial hints that expose the relevant portion of an outline rather than the entire answer.
- Record actual assistance exposure.
- Preserve manual overrides.
- Ensure that an assisted success does not inflate independent recall estimates.
- Ensure the scheduler creates genuine opportunities for unassisted practice.

The tutor should teach unfamiliar material before repeatedly testing the student's ability to recall it.

### Acceptance criteria

The same word can naturally progress from guided instruction to independent recall as the student demonstrates proficiency.

The tutor can restore assistance when necessary without permanently resetting unrelated skills.

## 5. Phase 16: Improve diagnostics and skill transfer

### Existing foundation

StenoOverlay already implements a promising instructional pathway:

1. Observe recurring raw-stroke errors.
2. Isolate a suspected weak key.
3. Generate paired chord contrasts.
4. Test transfer to an unfamiliar word.
5. Provide relevant theory instruction when needed.
6. Introduce connected writing.
7. Revisit the material after a delay.

Continue developing this pathway.

### Important refinement

Successfully performing each member of a contrast pair once is useful diagnostic evidence, but it is not sufficient to establish mastery.

Similarly, failing to write an unfamiliar word does not automatically demonstrate a theory weakness.

### Objectives

Improve the tutor's ability to distinguish between:

- Physical execution difficulty.
- Chord coordination difficulty.
- Outline recall difficulty.
- Unfamiliar vocabulary.
- Theory misunderstanding.
- Insufficient automaticity.
- Weak retention.
- Context-dependent performance.

Treat these as hypotheses supported by evidence, not definitive psychological conclusions.

### Implementation priorities

- Strengthen the evidence required for declaring a contrast or underlying pattern established.
- Use unfamiliar words as diagnostic opportunities without automatically penalizing unrelated skills.
- Compare performance on isolated keys, complete chords, hinted words, and unassisted words.
- Generate additional diagnostic exercises when the cause of a recurring error remains uncertain.
- Verify whether improvement generalizes to unfamiliar material.
- Verify whether improvement survives time away from practice.
- Avoid treating repeated immediate successes as long-term retention.
- Preserve dictionary and theory context throughout these activities.
- Expand relevant explanations of why an exercise was selected.

### Example

If the student repeatedly omits final `-T` in words such as `KAT`, `RAT`, and `HAT`:

- Test isolated `-T`.
- Test simple chords containing `-T`.
- Contrast `-T` with frequently observed substitutions.
- Compare hinted and unassisted word performance.
- Introduce unfamiliar words using the same pattern.
- Revisit the pattern later.

The tutor should use the results to refine its understanding of the weakness rather than blindly increasing repetition.

### Acceptance criteria

A recurring error produces a meaningful instructional response.

The tutor gathers additional evidence when multiple explanations are plausible, and measures whether corrective instruction produces independent transfer and delayed retention.

## 6. Phase 17: StenoSquid physical technique analysis

### Existing foundation

The latest StenoOverlay implementation receives physical key press and release events from compatible StenoSquid firmware over USB and Bluetooth.

The existing decoder provides device-side timestamps, physical key identities, completed chord masks, sequence information, and trace completeness.

This is a particularly valuable capability that differentiates StenoOverlay from conventional stenography tutors.

### Objective

Turn physical stroke telemetry into useful observations about the student's writing technique.

Do not collect timing information merely because it is available. Analyze it in ways that can eventually improve instruction.

### Metrics to investigate

For complete, valid chord traces:

- First-to-last key press spread.
- First-to-last key release spread.
- Total chord formation duration.
- Total chord duration.
- Individual key hold durations.
- Relative activation timing of individual keys.
- Left-hand versus right-hand activation timing.
- Frequently late keys within comparable chords.
- Frequently early or late releases.
- Consistency across repeated executions.
- Interstroke intervals where reliable.

Prefer robust statistics such as medians, percentiles, and variability over simple averages alone.

### Evidence quality

Timing analysis must account for:

- Incomplete traces.
- Missing or duplicated telemetry events.
- Device differences.
- Firmware behavior.
- Split-keyboard transport.
- Scan and debounce timing.
- Host transport latency.
- Differences in chord complexity.

Do not combine incompatible device timing measurements as though they were directly comparable.

Inspect the existing StenoSquid telemetry contracts before assuming what timestamps represent.

Do not modify StenoSquid firmware during this development cycle unless the owner separately authorizes firmware changes.

### Personalized physical baselines

The tutor should gradually learn how the student physically executes different categories of strokes.

Compare performance against the student's own historical behavior rather than arbitrary universal timing targets.

For example:

- Typical single-key execution.
- Typical two-key chord execution.
- Typical three-key chord execution.
- Same-hand versus cross-hand combinations.
- Previously established versus unfamiliar chords.

### Diagnostic opportunities

Suppose the student's final `-T` omissions frequently occur in chords where the right hand activates substantially later than usual.

This could support a hypothesis that coordination deserves further investigation.

The tutor could then recommend an appropriate isolation or coordination exercise and compare subsequent performance.

However, a late key is not inherently an error. Correct, comfortable, consistent writing should not be penalized merely for failing to meet an arbitrary synchronization threshold.

### Acceptance criteria

- Valid physical timing observations are available for analysis.
- Incomplete traces do not contaminate timing statistics.
- Timing measurements retain their device context.
- The tutor can identify recurring physical timing patterns when sufficient evidence exists.
- Existing practice remains functional without telemetry-capable hardware.
- Physical timing does not influence mastery or recommendations without appropriate evidence.

Prioritize trustworthy measurements before automatic technique coaching.

## 7. Phase 18: Personal fluency and automaticity

### Problem

Correctness alone does not establish fluency.

A student who needs four seconds to construct an outline has a different learning need from a student who can produce the same outline immediately.

However, response latency includes more than cognitive recall. It can include reading the prompt, physical chord formation, application processing, and input transport.

### Objectives

Develop personalized fluency measurements that become more meaningful as the student accumulates practice history.

### Implementation priorities

- Review existing comfortable-response thresholds.
- Establish personal latency baselines for comparable exercises.
- Separate single-key, chord, word, and multistroke measurements.
- Distinguish assisted and unassisted responses.
- Exclude interruptions and unreliable timing.
- Track changes in median response time and consistency.
- Identify correct but persistently hesitant material.
- Compare current performance with the student's historical performance.
- Use fluency evidence when recommending reinforcement or advancement.
- Preserve accuracy as the primary constraint when encouraging speed.

### Telemetry integration

Where sufficiently reliable timing information is available, investigate separating:

- Prompt-to-stroke initiation latency.
- Physical chord execution duration.
- Interstroke hesitation.
- Correction overhead.

Device and host clocks may require correlation before these intervals can be reliably separated.

If reliable separation is not possible, retain the original measurements and explicitly communicate the limitation.

Do not mislabel prompt-to-stroke latency as pure cognitive recall time.

### Acceptance criteria

The tutor recognizes when a skill is accurate but not yet automatic, and recommends appropriate reinforcement rather than treating every correct answer as equivalent.

## 8. Phase 19: Improve Lapwing instructional intelligence

### Objective

Make StenoOverlay better at teaching stenography theory, not merely displaying dictionary outlines.

The tutor should increasingly understand relationships between words, chords, sounds, and theory concepts.

A dictionary describes how a word can be written. A theory curriculum helps explain why.

### Implementation priorities

Expand the existing Lapwing provider incrementally with:

- Initial consonant mappings.
- Final consonant mappings.
- Common vowel patterns.
- Initial and final consonant clusters.
- Phonetic word families.
- Common briefs.
- Inflections.
- Prefixes and suffixes.
- Multistroke construction.
- Relevant exceptions and irregular outlines.

Use existing bundled resources where appropriate.

Do not invent Lapwing rules or assume that every dictionary entry can be explained through a simple phonetic decomposition.

Verify theory mappings and respect source licenses before incorporating external curriculum content.

### Instructional behavior

When introducing a new concept:

1. Explain the relevant pattern briefly.
2. Demonstrate an outline.
3. Provide guided practice.
4. Reduce assistance.
5. Introduce related unfamiliar material.
6. Verify independent application.
7. Revisit the concept later.

Explanations should be concise enough to remain useful within short practice sessions.

### Dictionary awareness

Continue using the existing dictionary library and validation infrastructure.

Respect:

- Personal preferred outlines.
- Valid alternative outlines.
- Dictionary priorities.
- Dictionary revisions.
- Context-sensitive translation limitations.

The tutor should not unnecessarily force the student to abandon a valid personal brief.

### Acceptance criteria

The tutor can introduce a verified theory concept, generate relevant exercises, reduce assistance as proficiency develops, and test whether the student applies the concept to new material.

## 9. Phase 20: Student bottleneck report

### Objective

Improve the dashboard so it helps the student understand what is limiting progress.

The primary questions remain:

- Am I improving?
- What is holding me back?
- What should I practice next?
- Why is the tutor recommending this?

### Proposed observations

Where supported by evidence, display useful findings about:

- Recurring key omissions and additions.
- Frequently confused chords.
- Weak phonetic patterns.
- Slow independent recall.
- Physical chord formation variability.
- Cross-hand coordination patterns.
- Multistroke hesitation.
- Hint dependence.
- Retention and regression.
- Transfer to unfamiliar words.

### Example findings

- Your recent final-T errors occur primarily in complete words rather than isolated key drills.
- Your accuracy on initial PW has improved, but independent response times remain inconsistent.
- You can copy these outlines accurately but have not yet demonstrated reliable unassisted recall.
- Your previously practiced vowel patterns remain accurate after several days away.

These statements must be generated from actual student observations.

Include sample sizes, relevant context, and appropriate uncertainty.

Avoid attractive but unsupported numerical precision.

Do not fabricate a percentage breakdown of cognitive versus physical bottlenecks when the underlying measurements cannot support that distinction.

### Presentation priorities

Keep the floating practice overlay compact.

Put detailed analysis into the existing Practice Progress interface or an appropriate dedicated detail view.

Prefer a small number of useful findings over a large collection of charts that do not inform instruction.

Make recommendations actionable by allowing the student to start a relevant exercise.

### Acceptance criteria

The student can inspect meaningful observations about their current performance and understand how those observations influence the next recommended exercise.

## 10. Future direction: Learn how to teach this particular student

The eventual goal is for StenoOverlay to understand not only the student's stenography proficiency, but also which instructional approaches are most effective for him.

Do not implement an elaborate teaching-strategy optimization engine yet.

Preserve practical information about instructional interventions so that future development can evaluate their relationship to:

- Subsequent independent accuracy.
- Recall latency.
- Retention.
- Transfer to unfamiliar material.
- Practice duration.
- Assistance requirements.

Our real student's practice history is the authoritative source for evaluating educational effectiveness.

Synthetic students may be used for targeted regression tests and verifying expected algorithmic behavior. Do not build large-scale synthetic student training systems or optimize the tutor's instructional strategies against invented learning behavior.

We have a real student available to validate the software. Prioritize learning from that student.

## 11. Real-student validation

The owner will continue practicing with StenoOverlay and provide feedback.

Where practical, make it easy to investigate:

- Whether introductory material progresses too slowly or too quickly.
- Whether adaptive exercises feel relevant to recent weaknesses.
- Whether assistance is introduced or withdrawn appropriately.
- Whether difficult concepts receive sufficient instruction.
- Whether successful skills are unnecessarily repeated.
- Whether physical timing observations are reliable.
- Whether previously learned material is retained.
- Whether practice transfers to actual writing.

Do not require owner feedback before completing independently testable engineering work.

However, clearly distinguish algorithmic correctness from demonstrated educational effectiveness.

## 12. Scope restrictions

StenoOverlay is permanently a single-student application.

Do not spend this development cycle on:

- Multi-user support.
- Account management.
- Administrative infrastructure.
- Enterprise database hardening.
- Elaborate migration systems.
- Community marketplaces.
- Premature cross-platform development.
- Cloud infrastructure.
- External AI services.
- Large-scale synthetic learning experiments.
- Additional firmware development.
- Extensive speculative documentation.

Keep the existing SQLite event history, replayable learner model, modular learning architecture, basic backup functionality, and useful regression tests.

## 13. Execution priorities

If available development resources are limited, prioritize:

1. Independent skill progression and better beginner pacing.
2. Intelligent assistance and independent recall.
3. Improved diagnostics and verified skill transfer.
4. Trustworthy physical telemetry analysis.
5. Personalized fluency measurements.
6. Richer Lapwing theory instruction.
7. Actionable bottleneck reporting.

The phase numbers define logical checkpoints, not a requirement to introduce unnecessary complexity.

If existing implementations already satisfy a requirement, verify them and move forward rather than rewriting them.

If a proposed feature requires extensive speculative engineering, prefer a smaller functional implementation that can be refined using actual student practice.

## 14. Definition of success

At the end of this development cycle, StenoOverlay should be better at answering:

- What does the student already know?
- What is the student currently learning?
- What specific difficulty is preventing further improvement?
- What evidence supports that conclusion?
- Which instructional activity should address that difficulty?
- Did the activity improve subsequent performance?
- Has the improvement transferred to unfamiliar material?
- Has the improvement persisted over time?

The goal is not more software for its own sake.

The goal is a tutor that increasingly understands its one student and helps him become a capable, fluent stenographer.

Begin by reviewing the current main branch, then continue autonomous phased development. Commit and push each completed phase remotely and provide concise implementation and validation summaries.
