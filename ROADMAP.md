# Pim roadmap

> **Product direction:** a reliable, private mobile control surface for Pi Roam — see which agents need you, understand what they are doing, and intervene safely from anywhere.
>
> **Planning baseline:** 2 January 2027 · `main` at [`b6b45bd`](https://github.com/UltraInstinct0x/pim/commit/b6b45bddd98529a475632f27441e75fb39e97e76) · plugin 0.9.0 · proposed roadmap, not a release commitment.

This is a living, outcome-driven plan for this fork. The milestones are ordered by prerequisites, not calendar promises. An item is complete only when its acceptance criteria are met on an integrated revision; a merged PR alone is not proof of device behavior.

## 1. Product strategy

Pim should be the place to **operate** Pi Roam on a phone, not a second implementation of the Pi Roam runtime or a generic chat client.

| User job | Desired experience |
| --- | --- |
| Catch up | Open Pim and immediately know which host, space and session need attention, what changed, and how fresh the information is. |
| Intervene | Answer a question, steer or stop the right agent, select its model, attach a file and resume work without a desktop. |
| Understand | Read the same substantive answer, code, diagram, tool output, plugin contribution and subagent context available in Pi Roam. |
| Coordinate | Move between hosts, inspect goals and work, and supervise parallel agents from a single view without losing their individual context. |
| Trust | Know which identity and host an action uses, what it will change, whether it succeeded, and whether a response is live or cached. |

### Principles and scope

- **Native first, web when appropriate.** SwiftUI for frequent workflows and accessible, performant transcript content; use the host's actual Pi Roam page for specialized apps and unsupported features. Keep the Pi web app/PWA useful without requiring Xcode.
- **Pi is the source of truth.** Reuse its auth, role checks, session/space IDs, documents, events and plugin contracts. Do not invent a separate agent runtime, task database or cloud control plane.
- **Private by default.** Agents, files and conversations stay with their host. Keychain credentials never enter widget HTML, generated UI, logs or another host; remote media and external notification services must be deliberate, documented choices.
- **Stable across upgrades.** Version or negotiate capabilities, decode unknown content safely, keep the existing `khosla.ios` identity and preserve sign-ins/drafts when updating. Never imply an old server supports a new action.
- **Each fork change should earn its maintenance cost.** Prefer small, tested changes that can be contributed upstream when applicable; keep fork-specific product choices separate from upstream fixes.

**Not planned for this roadmap:** a proprietary inference backend, automatic agent execution on the phone, replacing Pi's permissions or agent orchestration, arbitrary downloaded native code, a public internet relay, or desktop-web feature parity at any cost. App Store distribution is a decision, not a promise.

## 2. Current foundation

The following describes the baseline, not a claim that all runtime paths are verified.

| Area | Landed / available at baseline | Remaining gap |
| --- | --- | --- |
| Hosts and app navigation | Multi-host sign-ins, per-host Home/Goals/All, versioned Home sections, Apps catalog and pushed Roam pages ([#1](https://github.com/UltraInstinct0x/pim/pull/1), [#8](https://github.com/UltraInstinct0x/pim/pull/8)). | Host health, capability discovery, recovery and global triage need stronger guarantees and tests. |
| Composer and chat | Compact tab accessory, provider marks, sender lines, inline subagent threads, Copy/Quote, persisted quote chips and selection tools ([#3](https://github.com/UltraInstinct0x/pim/pull/3), [#4](https://github.com/UltraInstinct0x/pim/pull/4), [#9](https://github.com/UltraInstinct0x/pim/pull/9), [#19](https://github.com/UltraInstinct0x/pim/pull/19), [#24](https://github.com/UltraInstinct0x/pim/pull/24)). | On-device quote gesture validation, reliable delivery and older transcript history. |
| Rendering | Markdown parity work, safe fallbacks, Pele diagrams, plugin notices and HTML widget cards ([#7](https://github.com/UltraInstinct0x/pim/pull/7), [#11](https://github.com/UltraInstinct0x/pim/pull/11), [#16](https://github.com/UltraInstinct0x/pim/pull/16), [#17](https://github.com/UltraInstinct0x/pim/pull/17), [#21](https://github.com/UltraInstinct0x/pim/pull/21), [#22](https://github.com/UltraInstinct0x/pim/pull/22)). | Real-device and streaming parity; widget bridge is display-only; remaining plugin entry types. |
| Generative UI | Independent [GenuiKit](https://github.com/UltraInstinct0x/genui-swift), exact `0.1.1` pin in [app/project.yml](app/project.yml), 25 of 62 native components in that integrated release ([#15](https://github.com/UltraInstinct0x/pim/pull/15)). | Package main already has 31 native components after wave 3; Pim needs a tested package upgrade. Interactive actions are not integrated. |
| Operational views | Goals, chief, live work/step detail, read-only session/space board ([#6](https://github.com/UltraInstinct0x/pim/pull/6), [board design](docs/board.md)). | Prioritization across hosts, clearer ownership/relationships, optional project task source. |
| Notifications and widgets | Native background refresh/local notifications, privacy-reduced WidgetKit snapshots; upstream web 0.9.0 and Web Push merged ([#5](https://github.com/UltraInstinct0x/pim/pull/5), [#10](https://github.com/UltraInstinct0x/pim/pull/10), [#13](https://github.com/UltraInstinct0x/pim/pull/13)). | Background delivery is best effort in native app; web push and native push are different paths. |
| Reliability and security | Role-check fixes, sign-in cleanup, bounded parsing, unit and test-harness coverage ([#14](https://github.com/UltraInstinct0x/pim/pull/14), [#20](https://github.com/UltraInstinct0x/pim/pull/20)). | No regular build/test workflow verified in Actions history at baseline; merged-tree verification and regression automation need to become mandatory. |

**Immediate integration item:** [#23](https://github.com/UltraInstinct0x/pim/pull/23) is open at the baseline. It fixes viewport scaling, collapsed body/child margins and clipped widget corners after #18, and needs integrated verification before closure. #24 is already merged; its PR reports 30 passing native tests and zero warnings, but explicitly leaves the real-device long-press/selection check open.

## 3. Delivery sequence

| Milestone | Outcome | Gate | Priority |
| --- | --- | --- | --- |
| M0 — Release readiness | A known-good, reproducible fork that can absorb parallel changes safely | All required integrated checks green; device smoke and compatibility baseline recorded | P0 |
| M1 — Reliable conversations | No lost drafts, duplicate sends, missing history or confusing reconnect state in supported scenarios | Main/subagent history, retry, recovery and host isolation scenarios pass | P0/P1 |
| M2 — Rich transcript and interactive UI | Native answers substantially match Pi Roam; supported controls work with explicit intent | Shared rendering corpus, safe interaction round-trip and fallback tests pass | P1 |
| M3 — Agent operations | Cross-host attention and project work can be triaged and acted on safely | Host-aware queue, board and scoped actions verified | P1 |
| M4 — Mobile continuity and adoption | Useful notifications, handoff and installation/update experience beyond a single phone | Delivery/privacy matrix and clean setup/upgrade validated | P1/P2 |

**P0** blocks a stable release. **P1** is a near-term candidate for the next appropriate milestone once prerequisites are satisfied. **P2** is an opportunity or spike, not a delivery commitment. The roadmap is not a sprint estimate. M0 produces a verified baseline candidate, not a claim that all subsequent P0 work has shipped. Do M0 first; independent items in later milestones can be prepared in parallel only when their contracts are defined. Do not merge a dependent change before its prerequisite.

## 4. M0 — Release readiness

Goal: establish a stable baseline before expanding the rendering and orchestration surface.

| ID | Priority | Work / acceptance criteria |
| --- | --- | --- |
| R0-01 | P0 | **Reconcile main and open fixes.** Review #23 against current main, resolve conflicts, verify the widget cases from the PR (with/without viewport metadata, own viewport scale, margin collapse, clipped corners, growth/shrink and tall content). Validate actual iPhone rendering in light/dark mode. Smoke-test #24 long press, selection Copy/Quote, editable/removable quote, failed send and legacy draft restore. No high-severity finding remains unhandled. |
| R0-02 | P0 | **Reproducible development and CI.** Specify supported Node/Pi Roam/Xcode versions, dependency bootstrap and test credentials using only disposable test data. Add required fast checks and full integration jobs: TypeScript typecheck, `pi-roam plugin check .`, `npm test`, web bundle, XcodeGen + simulator build, `RoamTests` and `app/Tests/run.sh`. Add a browser smoke and a simulator UI smoke against the disposable `test/demo.ts` environment. If the Pi packages or required Xcode are unavailable on hosted runners, use a dedicated trusted runner or document the blocked check and require equivalent reproducible evidence; never expose privileged runner credentials to untrusted PRs. |
| R0-03 | P0 | **Version and capability contract.** Review manifest compatibility: `package.json` declares Pi Roam ^1.11, fork Apps target 1.12, plugin/package report 0.9.0, native project reports 0.8.0. Define tested minimum and current combinations, separate plugin/native/package version streams, and a small authenticated version/capability response (or compatible extension of `ui`) with explicit behavior for hosts without it. Pin GenuiKit and keep Package.resolved tracked. No false enablement of unsupported actions. |
| R0-04 | P0 | **Security regression suite.** Extend existing tests with owner/editor/viewer/invitee/anonymous/removed person and cross-host cases for read, send, upload, frame, stop, question answer and management. Check stale credentials, expired/single-use tokens, malformed input, path and origin validation, data bounds and no secret-bearing logs. Preserve #13 and #14 protections. |
| R0-05 | P1 | **Release and documentation hygiene.** Write fork-specific setup/update/rollback instructions (currently README installation points at upstream), verified capabilities, native vs web limits, and release notes. Preserve upstream attribution, plugin ID, signing/team guidance and licenses. Review existing manifest warnings rather than hiding them. A clean install and an upgrade retain sign-in and supported drafts; rollback steps work against test data. |

**Exit evidence:** one tagged or otherwise identified candidate revision, dependency pins, all available required check results, an actual-device smoke checklist, known limitation list, and explicit exceptions for genuinely unavailable infrastructure. A release must not silently treat an unrun test as passing.

## 5. M1 — Reliable conversations and connection lifecycle

Goal: make interruption, reconnect and history retrieval predictable. Current `sessions.ts` returns a bounded recent window and uses item/live version long polling; `SessionView`, `PiClient`, `SessionsModel` and `Cache` already supply a base to extend.

| ID | Priority | Work / acceptance criteria |
| --- | --- | --- |
| R1-01 | P0 | **Cursor-based transcript history.** Add a bounded, authorized older-entry endpoint or backwards-compatible cursor to the existing transcript API, separate from live versions. Use stable entry ordering, opaque or validated cursor, explicit end-of-history, deduplication and grouping of tool call/result records across page boundaries. Main and subagent histories each work; new replies arriving during backfill do not duplicate or reorder visible items. Preserve scroll anchor when prepending; keep Jump to latest. Old servers retain today's recent-only behavior. |
| R1-02 | P0 | **Delivery state and retry.** Build on current `requestId` handling for starts/sends: pending → acknowledged, failed/retry, or ambiguous/unconfirmed. Verify server creation and submission deduplication separately (including an app restart or connection loss after acceptance). Retain message, quote and attachment draft until confirmed; never auto-resend a destructive or ambiguous action. Show destination host/session/subagent and steer-vs-follow-up intent. |
| R1-03 | P0 | **Host lifecycle and freshness.** Distinguish connecting, live, stale/offline, auth expired, permission denied and incompatible plugin. Cancel in-flight long polls when switching/signed out/backgrounded; use bounded backoff with jitter; renew from full state when necessary. Host-scoped caches, drafts, routes and notification identifiers never collide even with identical session IDs. Do not mark stale data as read or actionable; test sign-out during requests and a host disappearing while another works. |
| R1-04 | P1 | **Transcript usability and performance.** Keep reading position during streaming and history loads; make subagent threads independently scroll/load, and provide accessible collapse/open and clear failed-thread recovery. Measure cold cached launch, first visible answer, scrolling, repeated WebViews and 30-minute streaming against a synthetic large conversation; regressions caught by a repeatable benchmark. |
| R1-05 | P1 | **Search and attachments.** Add per-session search over loaded content first; extend to authorized server-side history only with bounded queries and a clear indication of search scope. Improve file preview, explicit download, upload progress/cancel/retry and share targets; verify host-bound URL resolution, file sizes and errors. Never trigger remote media simply by reading an answer. |

**Exit evidence:** end-to-end fixtures for history and concurrent updates; simulated dropped-response/reconnect tests; two-host collision and lifecycle tests; readable offline states; a real-device conversation smoke on the supported iOS versions. Gate M2/M3 action paths on R1-02/R1-03, not on every convenience feature in M1.

## 6. M2 — Render parity and safe interaction

Goal: answers retain their meaning and interact through the same authorized Pi pathways, without unrestricted WebViews or duplicating renderer internals across repos.

| ID | Priority | Work / acceptance criteria |
| --- | --- | --- |
| R2-01 | P1 | **Parity corpus.** Build a versioned, synthetic fixture set from Pi Roam/Elanor Markdown, plugin notices, Genui and widget examples. Test nested Markdown, tasks/line numbers, HTML inline tags, malformed/unclosed fences, mixed code/quotes/tables, streaming prefixes and final settlement. Add light/dark, Dynamic Type, VoiceOver and narrow phone screenshots/semantic assertions; verify text never silently disappears and unsupported content offers code or Open in Pi Roam. |
| R2-02 | P1 | **Integrate GenuiKit wave 3.** Verify package main's 31 components (blocks, chart, plot, entity/X/LinkedIn cards in addition to wave 2) against upstream fixtures. Publish/identify a tested package release in [genui-swift](https://github.com/UltraInstinct0x/genui-swift), pin that exact revision/version in Pim using a single integration PR, preserve its theme and streaming semantics, and re-run package + Pim tests. Do not copy the parser back into Pim. |
| R2-03 | P1 | **Complete high-value static renderers.** Prioritize media placeholders/link policy, carousel, compare, diagrams and chart/plot correctness over component-count vanity. Reuse the Pele diagram path through a host integration where applicable; provide safe local fallbacks without JavaScript evaluation of arbitrary model output. Treat maps, echart, scene3d and remote previews as spikes until privacy, dependency and accessibility costs are understood. Each supported component needs decoding, malformed-input and rendering evidence. |
| R2-04 | P1 | **Interactive Genui.** Implement local, non-mutating components first (tabs/accordion/popover, choices, inputs, slider, checkbox, etc.), then explicit submit/action handling through `GenuiActionHandler`. Verify the upstream `[genui-action]` protocol before implementing. Bind actions to the current host/session/agent, block unsupported or disabled actions, validate and cap arguments, never auto-submit on render/recomposition, track send acknowledgement and deduplication, and require normal Pi permissions. Prove a supported form/choice is rendered, edited, submitted once and reflected in the correct transcript; an unauthorized/stale action cannot execute. |
| R2-05 | P1 | **HTML widget interaction: phase 2.** Define an audited contract for `pi.state`, `pi.presence`, `pi.send` with the host's actual widget API. Retain one-use frame URLs, sandbox/CSP, nonpersistent storage and no injected Pi credentials. Scope any message bridge to the expected frame, version, host and operation, validate bounded payloads, require server-side read/send checks and a visible user action for submission. Integration tests cover foreign origin, replay, expiry, wrong version, malformed payload, restore/refresh and sign-out. If safe equivalence is not feasible, keep inline display-only and use Open in Pi Roam for interaction. |
| R2-06 | P1 | **Plugin entries and diagrams.** Extend notice coverage based on actual upstream renderers: start with Grok hosted results and links omitted from coordinator/bot notices; explicitly classify each new entry as native, safe fallback or intentionally invisible. Avoid showing internal agent instructions as user messages. Improve diagram first-paint placeholder, fit/zoom and handling of unsupported diagrams without weakening the no-network/no-script display boundary. |

**Exit evidence:** a published compatibility matrix with supported and fallback components (distinguish package support from Pim integration), fixture results, accessibility/device review, and security tests for every action/bridge. **No interactive release** until R0-04, R1-02 and R1-03 are satisfied. Component coverage is a consequence of user value, not the sole success metric.

## 7. M3 — Multi-agent operations

Goal: turn existing Hosts, Home, chief, Goals and the board into a useful mission-control workflow, while leaving orchestration in Pi.

| ID | Priority | Work / acceptance criteria |
| --- | --- | --- |
| R3-01 | P1 | **Cross-host Attention Inbox.** A native overview of authorized questions, failed runs, unread answers and work in progress, grouped/filterable by host/space; use host+session+question identity. Prioritize decisions and failures before status-only noise. Show offline/last-seen clearly and make a single tap reach the right question/thread; dismiss/mark-read only after corresponding host acknowledgement. Home layout remains server-defined within known native types. |
| R3-02 | P1 | **Session relationships and triage.** Distinguish person, agent, conversation, plugin and subagent senders. Expand agent state, current steps, parent/child navigation, failure reason and recovery. Any data not available in the supported contract remains unknown. Add quick filters and search for sessions, pinned work, goals, machine and state; avoid loading every full transcript just to populate a list. |
| R3-03 | P1 | **Board v2.** Start with the read-only board documented in [docs/board.md](docs/board.md): add a Home entry, filters, deep links and an explicit archive-backed Done view (archived is not automatically successful work). Validate mobile layout/keyboard/VoiceOver and consistency with Pi session marks. No writes from a derived status column; stop/move/archive only via existing authorized operations. |
| R3-04 | P2 | **Optional Beads project view.** Decide whether to expose project-local `bd` data as a separate board source after the session board is validated. If approved, probe supported structured export, read through a scoped authorized server adapter, bound output, handle missing tool/database and show its own source/freshness. Do not infer task status from sessions or execute arbitrary shell commands from UI. A read-only slice must pass isolation tests before considering write/manage. |
| R3-05 | P1 | **Scoped batch operations and approvals.** Improve existing message-all, stop, move, archive and chief controls: preview affected host/space/session counts and explicit destinations, confirm destructive/budget-impacting operations, surface partial outcomes per item and retry only failures. Agent questions/checkpoints should stay associated with their real host and session. Chief remains an ordinary Pi session with its existing scoped access; prompt instructions are not authorization. Do not add autonomous cross-host orchestration privileges. |
| R3-06 | P2 | **Activity and budget visibility.** Explore event timelines, tool progress, per-host/model usage and budget indicators only where Pi exposes trustworthy data with permissions. Distinguish measured from unavailable/estimated values; avoid pretending to enforce a spending cap unless the underlying system enforces it. Validate usefulness before building dashboards. |

**Exit evidence:** on two authorized hosts, a user can identify a waiting question, enter the correct subagent context, act once, see the outcome, and return to the original view without losing work. Board status matches source-of-truth facts. Mixed-result batch and forbidden-action cases are demonstrated.

## 8. M4 — Mobile continuity and adoption

Goal: users can install, safely connect and continue work away from the desktop, with honest platform limitations.

| ID | Priority | Work / acceptance criteria |
| --- | --- | --- |
| R4-01 | P1 | **Notification reliability and privacy.** Audit the existing PWA Web Push route (`alerts.ts`, `phone.ts`, `web/alerts.ts`) separately from native `Notifier.swift`. Test permissions, deduplication, proper question/failure/answer routing, host-specific logout/revocation, disabled alerts, privacy-safe lock-screen previews and rejected endpoint validation. No claim of instant native background push. |
| R4-02 | P2 | **Native push decision.** Investigate APNs provisioning, device-token lifecycle and credentials, per-host/privacy implications, cost and whether a relay is actually necessary. Compare local background refresh + PWA Web Push with an opt-in native push design. Only implement after owner approval of infrastructure and data flow; no raw conversation or auth token leaves the host in notification payloads. Test revoked/expired tokens, multiple hosts and notification tap. |
| R4-03 | P2 | **Live Activities / widgets.** Preserve the reduced privacy snapshot from #13 and token-free widget target. Explore a current-run or waiting-question Live Activity, host-aware deep links and useful widget configuration; expose stale/fresh states honestly. No frequent background polling promise, no raw answers/commands on lock screen, and verify behavior under free vs paid signing constraints. |
| R4-04 | P1 | **Install, share and upgrade.** Provide a clean fork install path, network/HTTPS and host diagnostics, explicit recovery for signing/expired links/version mismatch, and a Share Sheet for selected text/URLs/files into an explicitly chosen host/session (no automatic send or background execution). Validate upgrade and sign-out without leaking shared data. Document native and PWA paths independently. |
| R4-05 | P2 | **Platform breadth.** Assess iPad layout, landscape, larger type, keyboard and multi-window separately; current native target is iPhone/portrait. Prioritize PWA parity on Android before committing to a separate native Android app. Decide TestFlight/App Store feasibility only after audit of signing/distribution, permissions and upstream brand/licensing constraints. |

**Exit evidence:** independent clean-install and upgrade walkthrough, reliable notification deep links in the tested delivery modes, sign-out cleanup and no host identity ambiguity. Unavailable delivery/entitlement capabilities are explained without fake success. R4-01 can start earlier with M0; R4-02/03/05 require explicit go/no-go decisions.

## 9. Engineering model

| Boundary | Owns | Should not own |
| --- | --- | --- |
| Pi Roam / host | Session and workspace state, permissions, model execution, files, plugin semantics | A Pim-specific duplicate database of those objects |
| Pim plugin (TypeScript) | Authenticated mobile endpoints, capability negotiation, bounded projections of Pi data, board and PWA integration | Untrusted native code, bypassing Pi permissions, privileged actions via a renderer |
| Pim native (SwiftUI) | Host/session navigation, local presentation, drafts, lifecycle, input and delivery state | Authoritative agent state or credentials shared with generated content |
| GenuiKit | Reusable schema/decoder, layout, renderers and safe interaction callbacks | Pi-specific networking, session identity or authentication |
| Widget/diagram adapters | Scoped isolated rendering and bridge where explicitly supported | General-purpose JavaScript or cross-host command execution |

### Verification and merge policy

Every PR should document: problem/outcome; affected surfaces; dependency and capability changes; test **commands + results + tested SHA**; risks/fallbacks; screenshots for visual changes; any unrun check and why. Link the relevant roadmap ID and existing task/PR. For risky changes, have a reviewer independently verify before merge.

| Layer | Minimum verification for affected changes |
| --- | --- |
| Plugin contracts | `npm test` with Node/Pi Roam versions from the verified matrix, `pi-roam plugin check .`, TypeScript no-emit check, end-to-end read/write/refusal cases. Existing fixture files: `test/ios.test.ts`, `test/transcript.test.ts`, `test/widgets.test.ts`, `test/board.test.ts`, `test/diagram.test.ts`. |
| Native | `cd app && xcodegen generate`, `xcodebuild -project Roam.xcodeproj -scheme Roam -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO`, `xcodebuild test -project Roam.xcodeproj -scheme RoamTests -destination '<available supported simulator destination>'`; from repository root run `./app/Tests/run.sh`. |
| UI and real device | `RoamUITests` using disposable `test/demo.ts` environment; web smoke for Pim/board/catalog; iPhone smoke for send/quote/subagent/host switch/question, widget and notification paths changed. Actual device/signing/deployment requires maintainer approval; don't use a live host or personal data for automated tests. |
| GenuiKit | In the package repo: `swift test`, component/streaming fixture and renderer smoke coverage; in Pim: targeted package integration and complete native build/test with the pinned version. |

The expected target is enforced PR checks on the **combined** tree, not passing branch tests independently. Until automation exists, use the equivalent checks against the candidate merge revision; when blocked, do not merge P0/action-sensitive changes without a documented maintainer exception and remediation plan. Never share the same simulator or signing state across uncontrolled concurrent jobs.

### Upstream and release discipline

- Track `gvkhosla/pim` and the supported Pi Roam API separately. Compare upstream before each milestone candidate and when an upstream release changes contracts. Integrate upstream web/native changes on a dedicated merge branch; retain tested fork features and rerun the compatibility suite. Do not blindly merge parked/experimental lines.
- Keep changes independently reviewable: one capability/fix per PR when possible; split schema, native client and migration changes so old clients remain usable. Use separate branches for generic upstream contributions; credit upstream packages and preserve MIT notices.
- Native, plugin and GenuiKit releases can be independent; commit the compatibility matrix, exact dependency pins and release notes together. Tag a tested baseline. Make a rollback path explicit before changing persisted state, push registration or auth. Never require users to delete the app to update.
- Update roadmap state when the evidence changes, not just when code is generated. Public docs distinguish fork work from upstream work and native features from web features.

## 10. Quality targets and evidence

The following are proposed measurable targets, not existing benchmarks. Record fixture size, hardware/OS, warm/cold state and baseline measurements in M0; adjust budgets openly with evidence.

| Metric | Proposed target |
| --- | --- |
| Release health | Zero failing required checks and zero unresolved critical/high security or data-loss findings in a stable candidate. |
| Action correctness | Zero duplicate accepted sends or wrong-host actions across lost-response/retry/host-switch regression cases; every pending action has a visible outcome. |
| History correctness | No missing or duplicate items in concurrent pagination/live-update fixtures, including tool/group boundaries and subagent conversations. |
| Responsive reading | Cached Home visible within 1s on a reference supported iPhone (measure separately from network fetch); no more than 10% p95 regression in the registered large-transcript benchmark without explanation. |
| Render compatibility | All committed high-value fixtures render the expected meaning or an explicit safe fallback; track supported components and known divergences by family. |
| Privacy and scope | All negative permission, expired/revoked token, external-media and host isolation cases pass; no credentials in widget/notification/log fixtures. |
| Delivery visibility | Notification latency measured independently for web and native background modes; correct deep link and cleanup in every supported scenario. No hard SLA for OS-controlled background refresh. |

Keep measurements local/test-only unless users explicitly opt in to diagnostics. Never collect conversation content or credentials for telemetry.

## 11. First execution batch

These are the next proposed work packages, chosen to unblock the rest of the roadmap.

1. **R0-01** — close the #23 widget follow-up and finish #24 on-device validation on current main.
2. **R0-02** — reproducible CI/bootstrap and integrated merge checks; define what is possible in hosted CI versus trusted macOS infrastructure.
3. **R0-03 + R0-05** — publish the actual compatibility matrix and fix fork install/update documentation.
4. **R0-04** — run the authorization/privacy regressions and establish the release candidate evidence.
5. **R1-01** — design and implement version-compatible history pagination with stability tests.
6. **R1-02/R1-03** — harden send acknowledgements and host lifecycle; this unlocks interactive UI and cross-host control.
7. **R2-01/R2-02** — build the shared parity corpus and integrate the next verified GenuiKit release.

Before implementation, turn each roadmap ID into a small PR-sized task (existing task tracker/Beads or GitHub issues where enabled), record dependencies, and assign it. Avoid a second competing backlog. Keep a short list of decisions (native push infrastructure, Beads source, remote media policy, distribution) with owner and rationale before implementing any P2 work. Revisit milestone ordering when Pi Roam API changes or a P0 report arrives.

---

**Maintaining this file:** mark an item done only with a linked merged revision and acceptance-test evidence; add the status/date beside its ID or move it into release notes. Keep the next execution batch small, and update the baseline SHA and package versions when reviewing the roadmap.
