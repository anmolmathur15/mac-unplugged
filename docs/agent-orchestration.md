# Codex operating guide

The main orchestrator is the project default **gpt-6.3-astra / high**. It owns scope, architecture, tradeoffs, interface contracts, integration, verification and the final evidence report. Model and effort apply to new sessions subject to higher-priority settings. Do not silently substitute unavailable models.

## Roles

The [project profiles](../.codex/agents) define exact allocations and the limits of each assignment. Astra = gpt-6.3-astra, Sol = gpt-6.2-sol, Luna = gpt-6-luna, Terra = gpt-6.1-terra.

| Role | Model / effort | Ownership and proof |
|---|---|---|
| product-researcher | Astra high | Read-only. Dated citations, uncertainty, platform and acceptance checks |
| macos-architect | Astra high | Assigned ADRs and interfaces, actor isolation and recovery |
| battery-engineer | Astra high | Assigned collectors and math, derived vectors and hardware gaps |
| swiftui-designer | Astra medium | Assigned views and demo states, accessibility and screenshot evidence |
| database-engineer | Astra high | Assigned store, reader or migration, recovery matrix and query costs |
| qa-engineer | Sol high | Assigned tests and fixtures, reproducible failures and regression results |
| performance-engineer | Astra high | Benchmarks, measured overhead and uncertainty |
| independent-reviewer | Astra high | Read-only. Fresh findings with trigger, severity, paths, lines and missing tests |
| release-engineer | Sol medium | Assigned packaging and CI files, channel-specific readiness |
| documentation-specialist | Luna high | Assigned docs, checked links, evidence and remaining work |
| git | Terra high | Existing personal role only. Routine user-requested Git operations. Escalate conflicts to lead |

Codex [custom roles](https://learn.chatgpt.com/docs/agent-configuration/subagents) inherit parent permissions. The research and reviewer profiles explicitly prohibit mutations and disable shell, apps, plugins, memories and permission requests. They may require source excerpts and test results from the lead. Supply the actual change and context without a suggested verdict. For enforced local filesystem isolation use a separate read-only parent session, for example `codex --sandbox read-only`. Restrict connected tools independently. Role instructions alone cannot enforce an OS boundary.

## Dispatch

Apply the [development workflow](development-workflow.md). Run at most three children alongside the lead and respect any smaller runtime limit. Reuse an existing suitable worker. Give each a named scope, agreed interface, exclusive paths, prohibited actions, acceptance vectors and expected response. No recursive delegation by default. Freeze shared types before parallel edits. Workers preserve unrelated edits, coordinate ownership changes through the lead and report blocked assumptions immediately. The lead resolves conflicts, reruns integration checks and assigns review to someone independent of implementation.

A specialist report includes paths and decisions, input or reproduction, commands with results, unchecked behavior and risks. An unsupported claim is a review finding. Do not rely on agent completion status as test evidence.

## Skills and reuse

| Project skill | Use |
|---|---|
| $battery-metric-validation | Trace units from sensor to report and check independent arithmetic |
| $battery-session-testing | Reproduce lifecycle transitions, upgrades, rollback and old-reader behavior |
| $battery-performance-audit | Compare matched collector overhead and history cost |
| $feature-parity-audit | Reconcile vendor claims, tier differences and Mac evidence |
| $mac-unplugged-ui-review | Inspect synthetic dashboard, menu and accessibility |
| $mac-unplugged-release | Assemble local packaging and distribution readiness evidence |

Use the installed build-macos-apps skills for SwiftPM, build/run/debug, test triage, SwiftUI, view refactoring, AppKit, window management, Liquid Glass where available, telemetry, signing and packaging. Prefer the existing build script and demo-only Run action. Do not stop a user's recorder to relaunch a demo. Repository procedures add measurement and privacy context. No new MCP backend is needed.

## Hooks and activation

The [hook definitions](../.codex/hooks.json) invoke a [Python helper](../.codex/hooks/guard.py) from the Git root. Inspect **both** before using the CLI `/hooks` command to review and trust each definition. Recheck helper changes even if the command string stays unchanged. Until trusted these project hooks are skipped. No bypass or auto-trust is configured. See [official hook behavior](https://learn.chatgpt.com/docs/hooks).

- SessionStart stores a digest of source, tests, project definitions, executable bits and Git index entries per session under ignored .build/codex-checks. It does not collect personal history or shell output.
- PreToolUse examines Bash and patch inputs for explicit history mutations, explicit private staging, forced staging and destructive Git patterns. A match returns a denial. No positive authorization. Matching is heuristic. Aliases, indirect commands, broad staging and other tools can evade it. Review files independently.
- Stop compares the session baseline with current inputs and the last passing full-check digest. It warns once on change without matching evidence and on missing baseline. It never forces another turn. No build on edit. Another session's edits may produce a reminder. A prior pass is advisory, never proof of current hardware, documentation or toolchain state.
- PostToolUse would add per-command work and miss external edits. SubagentStop cannot assess the quality of evidence. Use the end comparison and the lead's review instead. No extra command rules, global settings or background processes.

For a new checkout open the trusted project in a fresh local Codex session. Inspect `/hooks` and the skills selector. Ask for the role by exact name. Validate with [testing](testing.md). The [audit](milestones/M0.md) distinguishes discovery, delegation and activation.
