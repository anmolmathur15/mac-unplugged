# Milestone workflow

Resume from [roadmap](roadmap.md), [M0 evidence](milestones/M0.md), [M1](milestones/M1.md), [M2](milestones/M2.md) and [M3–M8 evidence](milestones/M3-M8.md). Work in one lead thread per milestone. Future sessions should locate the newest evidence file and confirm actual code before relying on its status.

1. Read AGENTS.md, [PRD](PRD.md), [metrics](metrics.md), relevant [parity rows](parity.md), ADRs and current milestone. Identify the user outcome and exclusions.
2. Trace the implementation using [architecture](architecture.md). Inspect existing changes and reproduce the starting behavior with synthetic inputs.
3. Identify blocking hardware, permission, schema, API and toolchain dependencies. Separate research that can proceed independently.
4. Write an implementation plan with observable acceptance examples, failure modes, scope and recovery.
5. Select the smallest useful set of [specialists](agent-orchestration.md). Reserve capacity for integration and review.
6. Agree interfaces, nullability, units, thread ownership, fixture expectations, exclusive files and reviewer inputs. Record cross-module decisions before parallel edits.
7. Dispatch independent tasks in parallel. Each worker returns evidence and gaps. Pause overlapping work and renegotiate paths through the lead.
8. Integrate changes. Inspect the complete result, protect user edits, and reconcile shared fixtures, exports and readers.
9. Run a focused check such as `./scripts/check-fast.sh UsageReportTests` for the change. Use [full verification](testing.md) once at integration or after a material fix. Classify setup, pre-existing and introduced failures separately. Fix introduced failures before proceeding.
10. Launch the packaged synthetic demo, inspect relevant interactions and compare displayed values with fixtures. Record device-only checks separately.
11. Give a fresh independent reviewer the actual change, specification, evidence and known limits. Ask for reproducible findings on correctness, upgrades, privacy, accessibility and overhead.
12. Resolve findings, repeat affected checks and request another review for material changes. Record any intentionally deferred issue and rationale.
13. Update the active milestone, ADRs, roadmap, parity, metrics, README and release notes where affected. Keep changelogs limited to behavior actually delivered.
14. Report files changed, results, uncertainties, blockers and next action. Do not commit, publish, message others or use release credentials unless authorized.

## Handoff record

Use `docs/milestones/M<number>.md`. Include status and date, requirement IDs, decisions, changed files, commands and observed results, fixture/demo/hardware/distribution evidence, reviewer findings and resolution, outstanding risks and the next bounded task. Exclude personal data. A plan or configured workflow cannot serve as execution evidence.
