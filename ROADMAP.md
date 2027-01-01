# Pim roadmap — Goals-driven, low-resource development

> **Mission:** make Pim the lightweight mobile control surface for Pi Roam and make Pim itself possible to develop through Pi Roam Coding and Pim Goals, with parallel agents, minimal hardware dependency and predictable resource use.
>
> Planning baseline: 2 January 2027 · [main b6b45bd](https://github.com/UltraInstinct0x/pim/commit/b6b45bddd98529a475632f27441e75fb39e97e76) · plugin 0.9.0 · native project 0.8.0 · proposed targets, not measured results.

## 1. The direction

**Optimize both sides of the product.** The person operating agents should not need a second, expensive orchestration platform. The agents developing Pim should not need their own Mac, simulator, heavyweight environment or exhaustive test run for each task. Development should work from small, independently reviewable Goals in Pi Roam; the phone should be sufficient to direct, interrupt, review and resume that work.

- Linux/headless-first development for contracts, plugin, web, fixtures and portable Swift logic. Prefer static inspection and existing focused evidence over repeated environments. Keep Apple-specific code as a thin, intentional boundary.
- **Simulator-free by default; Mac on demand.** Native compilation, entitlements, WebKit behavior, SwiftUI layout and iOS lifecycle still require appropriate Apple tooling. Batch genuinely native work into a small number of integrated checkpoints; never claim an unrun device check passed.
- **Pi-native, not another project manager.** Pi's sessions, workspaces, permissions, Markdown documents and goal checkboxes are authoritative during execution. Git is the durable code/review record. Pim's board is a projection, not a second scheduler or database.
- **Swarm by decomposition, not by spawning more agents.** Use parallelism for independent edits and analysis, serialize shared contracts, integration, builds and expensive operations. An idle agent or a running model with nothing to do is a cost.
- **Bound resources before adding features.** Prefer fewer requests, bounded pages, stable IDs, incremental rendering, narrow payloads, evictable caches and native views. Every new dependency, cache, persistent worker or polling loop must justify its RAM, SSD, network and maintenance cost.
- Privacy and correctness are non-negotiable: do not trade away authorization, host isolation, reliable sends, drafts or accessibility to hit a resource or testing target. Reuse the Pi API, preserve plugin identity `khosla.ios`, and keep existing clients usable across versions.

Development portability is not a promise of Pi Roam runtime portability. The current [README](README.md) documents a Mac running Pi Roam; a Linux host/runtime and its harness must be verified against the actual supported Pi release and package availability. Even if the live host remains a Mac, remote/headless agents can do most implementation and review without access to it. A browser/PWA is a useful functional reference, not an iOS simulator replacement for platform-specific behavior.

**Non-goals:** a parallel agent runtime, compulsory paid service, new control-plane database, autonomous device deployment, full native reproduction of every Pi view, always-on test grid, Docker/VM fleet for lightweight work, speculative cross-platform rewrite, or full renderer parity at the expense of performance.

## 2. What the fork already has and where to act

| Surface | Existing foundation | Next leverage point |
| --- | --- | --- |
| Pi-native Goals | [documents.ts](documents.ts), [steps-of.ts](steps-of.ts), [GoalsView](app/Sources/GoalsView.swift), web Goals; real Markdown documents with checkboxes, progress, next step and permission-checked edits | Use these today for coordinated development; improve bounded discovery and explicit blocked/dependency UX only where needed. |
| Swarm/mobile operations | Multi-host navigation, chief, subagent threads, tool steps, questions, read-only [board](docs/board.md) | Put goal, owner, agent, destination and waiting decisions together without additional runtime or full-transcript scans. |
| Plugin and delivery | TypeScript contracts, test harness, Apps/PWA, role protections; Node >=26.15.1 and Pi peer ^1.11.0; Apps target 1.12 | Confirm supported package/runtime matrix and reuse existing contract fixtures; don't turn every edit into a live Pi integration run. |
| Sync and storage | [sessions.ts](sessions.ts) recent-entry window and live versions, [SessionView](app/Sources/SessionView.swift) lazy stack, [Cache](app/Sources/Cache.swift) account-scoped atomic snapshots, existing request IDs | Page older history on demand, coalesce updates/writes, bound snapshots, keep unsent drafts durable and distinguish offline/stale/acknowledged state. |
| Goal discovery | [SessionsModel](app/Sources/SessionsModel.swift) refreshes Home and documents together, every 3s while working / 10s otherwise; documents scans up to 80 recent sessions plus places and reads their Markdown with Promise.all; DocumentScreen polls at 4s when active | Separate freshness of goal summaries from Home, cap concurrent reads, avoid rereading unchanged documents; show scope. This is a concrete swarm-scale cost, not merely a UI concern. |
| Rich rendering | Markdown, Pele diagrams, plugin notices, widget cards, [GenuiKit](https://github.com/UltraInstinct0x/genui-swift) exact 0.1.1 in [app/project.yml](app/project.yml) (25 of 62 components at that pin; package development has progressed) | Reuse pure parsers/fixtures, use a bounded diagram cache, keep offscreen WebViews out of memory and prioritize high-value native components over coverage count. |
| Mobile continuity | PWA Web Push, native best-effort background refresh, privacy-reduced WidgetKit snapshots | Maintain a zero-Mac web path where supported; avoid frequent background polling, expensive infrastructure and unproven delivery promises. |

Open at baseline: [#23](https://github.com/UltraInstinct0x/pim/pull/23) widget viewport/margin/corner fix; [#24](https://github.com/UltraInstinct0x/pim/pull/24) quote UX is merged with 30 passing native tests reported, but real-device long-press/selection remains to be checked. Neither warrants requiring every parallel agent to start a simulator. Reconcile both in the next appropriate Apple checkpoint; use existing evidence rather than starting over.

## 3. The Pim development loop

### 3.1 One goal, one accountable owner, one bounded change

A real Pim Goal is **a Pi Roam Markdown document**. GoalsView.plan asks Pi to create a session document with ordered checklist steps, with dependent steps nested where appropriate. The server's progressOf and linesOf recognize checklist lines, and setStep validates the line and its text before editing an authorized document. Goal IDs in this roadmap are durable identifiers for coordination, not API IDs or an already implemented dependency engine.

1. From Pim, create a Goal in the appropriate Pi workspace/session using the roadmap ID and the corresponding acceptance criteria. Use a small Markdown document per active wave or work package, not this whole file in every agent's context. Ask Pi to create the document and check it off as evidence arrives.
2. Chief/coordinator reads the document, resolves prerequisites, allocates a named agent/session, file scope, baseline SHA, verification tier and resource class. Agents may work in independent Pi Coding sessions; use only workspace/runtime capabilities actually available. Do not assume Pi supports automatic leases, arbitrary remote dispatch, document import/sync, or a dependency scheduler.
3. The owner agent reads only the relevant code and contracts, makes one coherent change in its branch/worktree, runs only the justified bounded verification, and returns the changed files, commit/PR, results and limitations to the goal session.
4. Chief integrates ready PRs in dependency order, resolves overlap, records evidence, and updates the live goal. Pending Mac checks stay visible as pending. The owner of a session can stop or redirect its agents using existing Pim actions.
5. For the next wave, reconcile against main; mirror milestone completion and evidence links into Git's roadmap at integration time. Do not maintain an independent live GitHub issue/Beads backlog for the same steps.

An example copy-ready prompt for the existing Goals flow (illustrative, not an extra roadmap checkbox):

```text
Make this a goal: [F0-02] Establish bounded worktree workflow.
Create a Markdown document here with a short ordered checklist.
Read ROADMAP.md and the minimum relevant files at the current base SHA.
State dependencies, file ownership, resource class and verification tier.
Assign independent work to Pi Coding sessions only if they do not conflict.
Use one worktree/branch per change; do not run Xcode, a simulator or a full
suite unless the verification policy requires it and the owner agrees.
Report the commit/PR, exact checks and results, unrun checks, blockers,
peak RAM/disk delta when applicable, and the next step.
Check off only accepted steps; do not claim native verification from Linux.
```

Example handoff shape (plain text in the goal/session, no new service):

```text
[F0-02] owner=<Pi session/agent> base=<SHA> branch=<ref>
depends=<IDs> owns=<paths> tier=<V0/V1/V2/V3> class=<light/heavy/apple>
state=<ready | claimed | blocked | review | native-pending | accepted>
result=<PR/commit> evidence=<command/result/SHA or reason not run>
resource=<peak RSS/process-tree where measured, disk delta, duration>
next=<decision or handoff>
```

**Concurrency rules.** Chief owns the active wave checklist and shared contract/integration changes. A worker owns only its declared files; cross-cutting changes or dependency pin changes need a new assignment first. Prefer separate small goal documents for independent agents; keep shared checklist line texts stable and refresh before updating (the existing API guards against stale line/text, not a task-lock protocol). One chief writes coordination status; workers report to it. No duplicate work, blind auto-retry, background services, uncontrolled nested swarms, auto-merge, shared writable build outputs, or force-pushes. A blocker goes to the chief, not to five replacement agents. The owner controls machines, signing, spending and releases.

### 3.2 Verification is risk-based, not a second product

| Tier | When | Smallest sufficient evidence |
| --- | --- | --- |
| V0 — inspect | Docs, comments, simple non-runtime edits | Read changed diff, check links/format and scope. No build, fixtures, live Pi or simulator. |
| V1 — portable focused | Pure data/schema/parser/formatting, web logic, bounded UI-independent change | Static reasoning + smallest relevant existing case/typecheck/compile or synthetic fixture on the headless host. A change to an invariant needs one targeted regression; reuse existing coverage rather than duplicate it. Browser functional check only if it adds evidence. |
| V2 — contract / correctness | API, authorization, write/send/retry, persistence, concurrency, cache eviction, new bridge | Relevant positive and negative cases on affected boundary, including the real disposable Pi harness when mock/fixture evidence cannot validate Pi permissions or semantics. Run the relevant subset first; run broader existing coverage once on the integrated candidate when shared contracts change. |
| V3 — Apple-specific | SwiftUI/UIKit/WebKit layout or interaction, entitlements, OS APIs, iOS lifecycle, signing, native dependency or project integration | Implement and review headlessly; group into a named Apple checkpoint, compile the combined candidate incrementally without booting a simulator where feasible, then check only the affected behavior on a representative real device or simulator when necessary. Run the relevant native tests if changed or if behavior cannot otherwise be verified. |

A diff touching Swift does not automatically require a full native suite; a portable Swift check does not certify an iOS build. V3 may also require V1/V2. Do not remove valuable existing tests simply to show a lower count. Add a test only when it protects a changed invariant, a regression or a boundary that inspection alone cannot establish. Prefer compact deterministic fixtures with clear assertions to UI automation, broad snapshots, duplicated cases or screen recordings. Long-running and flaky scenarios are opt-in/reproduced when warranted, not background jobs.

**Evidence and merge:** the PR records tier, reason, relevant checks and tested SHA, impact, unrun checks and residual risks. Reuse results only for the same revision or an unchanged relevant input with provenance. The integration owner runs a focused integrated check for interacting changes, not the entire suite after every cherry-pick. Low-risk native changes may be prepared/reviewed with a visible native-pending status; do not ship a native candidate before its required Apple gate, or merge an unvalidated high-risk auth/data/action change into the release path. If a required capability/test machine is unavailable, report blocked/native-pending and defer or isolate the change; do not substitute a green label. A full integrated regression/build is reserved for releases, shared-boundary changes, or a concrete regression requiring it.

**Apple checkpoint:** one owner, one compatible Xcode toolchain, one integrated SHA, one incremental generic iOS build where possible (no simulator boot), then a narrow device checklist. Reuse compatible build artifacts for that checkpoint; do not clean or download runtimes routinely. If a simulator is indispensable, use one installed supported runtime/device, stop it afterward, retain only useful diagnostics. Do not start a Mac job, access a remote machine, sign, deploy, install runtimes or change provisioning without owner approval. Record native build and device evidence separately. Physical-device review is preferred for gesture, keyboard, actual memory pressure, WebKit and notification issues that simulation cannot resolve. The existing `app/Tests/run.sh` uses xcrun swiftc on macOS without a simulator; a Linux equivalent is a proposed portability task, not a current command.

### 3.3 Resource policy for agents and build hosts

- Start on the existing Pi Coding host(s); use `git worktree` with one object database where the filesystem permits it, otherwise a minimal normal checkout. Keep branches and writes isolated. Reuse the existing compatible parent installation of Pi packages (documented in README) or a pinned dependency cache; use separate writable outputs, no shared writable node_modules mutations and no repeated installs per agent. Avoid copying the full toolchain, media, simulator runtimes or DerivedData for each task.
- Light jobs: reading, targeted edits, diff review, small fixture checks. Heavy jobs: dependency installation, real Pi harness, large compile/bundle/benchmark. Apple jobs: Xcode, signing and simulator/device. One heavy job per small host by default, one Apple checkpoint at a time. Choose light concurrency from measured peak process-tree memory, not the number of available agents. Reserve at least 20% RAM (or 2 GiB when feasible), and 15% SSD (or 10 GiB when feasible); owner may adjust for the actual host. Pause new heavy work under swap/memory pressure or insufficient disk. Never degrade the user's active Pi session to gain agent throughput.
- F0 measures actual host and toolchain; use available free-memory/pressure, disk and process metrics (`free`, `df`, `du`, `/usr/bin/time -v` where supported; macOS equivalents) before and after expensive work. Measure total job/process-tree cost when possible, not just one parent process. Record dependency footprint, scratch space and warm/cold timings. Cap build/test workers and use timeouts; do not hide failures with retries.
- Keep a single reusable small synthetic fixture corpus; fetch only required files; do not commit build products, DerivedData, simulator data, dependency trees, production transcripts, videos or screenshots by default. Use short-lived, bounded logs and on-demand failure artifacts. Retain result/command/SHA, not every raw log. Clean only known-owned completed worktrees/temp output after integration and review; never indiscriminately delete the user's cache, files, credentials, branches or device data. No automatic destructive cleanup.

## 4. Architecture and dependency order

| Boundary | Owns | Avoid |
| --- | --- | --- |
| Pi Roam | Workspaces, sessions, agent execution, documents, permissions, authoritative state | A second copy of Pi's state |
| Pim plugin / web | Small authenticated projections/actions, compatible web/PWA, bounded progress queries | Provider runtime duplication, unbounded fan-out, background orchestration worker |
| Portable Swift logic | Foundation-compatible DTOs, reductions, cursor/merge, cache policies, parser fixtures where practical | SwiftUI, WebKit, UIKit, device APIs in pure logic |
| iOS adapter | SwiftUI rendering, platform lifecycle, signing, Keychain, notifications and file presentation | Full parallel renderer or networking inside each view |
| GenuiKit | Independently pinned reusable parser/schema/layout/renderers, safe callbacks | Pi credentials, Pi session/network state, copied parser in Pim |

Work flows in waves; dependencies, not dates, determine readiness. A goal may be split into smaller PRs and separate Pi documents if necessary. **P0** protects the development foundation, user data or core swarm workflows; **P1** expands practical value; **P2** is an explicit go/no-go spike. All checklist items are proposed, not claims of completed work. Within each milestone, independence is conditional on the listed prerequisites and file ownership. Native confirmation can be a separate goal so that headless implementation does not wait on the Mac queue.

| Wave | Outcome | Critical prerequisites |
| --- | --- | --- |
| F0 — Bootstrap | Develop Pim through Pim, low-cost worktree and verification policy, known portability limits | Existing Goals + repository |
| F1 — Lean core | Bounded goal/session sync, storage and portable client logic | F0 contracts/resource baseline |
| F2 — Swarm control | Reliable mobile Goal-to-agent-to-PR loop | F0 coordination, F1 identity/freshness/delivery |
| F3 — Rich content | Render useful answers without bloating device memory or requiring continuous Mac access | F1 budgets, portable fixtures; F2 action safety |
| F4 — Continuity | Lightweight web/native release and installation | Integrated candidate gates |

## 5. F0 — Bootstrap: operate development through Pim

- [ ] F0-01 (P0) — Pilot a Goal-native swarm on Pim itself.
    - Owned surface: existing Goals/README, coordination playbook. No code required for the pilot. Create a real Pi session Goal from this roadmap; use the chief as coordinator and two independent scoped coding tasks if resources permit. Do not create an extra tracker.
    - Acceptance (V0): a user on Pim can see the active goal, inspect the assigned worker(s), ask/steer an agent, review evidence and see an accepted checkbox update; any missing support is recorded rather than faked. Produce the small repo-local coding playbook/AGENTS.md guidance after reviewing existing instructions. Record a conflict/blocker handoff.
- [ ] F0-02 (P0) — Reuse development environments and enforce a swarm resource budget.
    - Owned surface: development docs/scripts, Git worktree/bootstrap configuration. Baseline a small host's toolchain disk use, peak RAM, shared dependency footprint, and one vs two light agents when capacity allows. Propose repo-local non-destructive bootstrap and worktree workflow; expose maximum concurrent expensive jobs and ownership. Existing installs first; no new container layer or always-on process unless proven necessary.
    - Acceptance (V0/V1): independent edits/branches with no shared mutable outputs, one dependency install where compatible, predictable cleanup and bounded concurrency. Preserve a user's active worktree. Record actual measurements and resource class.
- [ ] F0-03 (P0) — Establish the Linux/headless capability matrix.
    - Owned surface: package.json, README and narrowly scoped portable tooling. Probe the declared Node/Pi version, existing harness package availability, TypeScript checks, web bundle and Swift compiler availability. Distinguish local Pi Roam runtime support, remote coding support, pure source/fixture validation and Apple-only APIs. Document the minimal reproducible invocation for each verified path; use a targeted runner/filter if available, not a new test framework.
    - Acceptance (V1): a fresh approved headless environment can perform at least source/fixture work without Xcode; each missing dependency or runtime is a named blocker with a manual fallback. Current repo test entry is `npm test` with Pi packages and Node; don't invent a verified Linux Pi install.
- [ ] F0-04 (P0) — Introduce a change-aware verification dispatcher.
    - Depends: F0-03. Owned surface: dev scripts and optional CI workflow. Map changed paths/contracts to V0/V1/V2/V3, make a compact command/report plan, allow explicit overrides with a recorded reason. Prefer one lightweight headless PR job with cancellation of obsolete runs and bounded artifacts, if compatible packages are available; Apple checks explicitly dispatched/queued, not mandatory per PR. Do not auto-install Xcode or start a simulator.
    - Acceptance (V1): doc-only changes run no build; plugin/pure changes select relevant checks; native boundary shows native-pending until the Apple checkpoint. Existing security/data-loss regressions still run when affected. Demonstrate the path on a doc change and a changed contract without launching unnecessary jobs.
- [ ] F0-05 (P0) — Record compatibility and establish measured budgets.
    - Depends: F0-02/F0-03. Owned surface: lightweight baseline/compatibility docs and explicit dependency pins. Separate plugin/native/GenuiKit versions; retain identity and old-client fallback. Record a reproducible synthetic scenario with one host, then several hosts/sessions, a large conversation, active/inactive goals, diagrams and widget content. Measure headless host cost first; actual iPhone counters at the next Apple checkpoint, not as a prerequisite for portable implementation.
    - Acceptance (V1 + queued V3): measured baseline plus a proposed ceiling, workload size and measurement method for each budget in section 10; missing iOS measurements marked pending. No heavyweight performance harness or telemetry.

**Exit:** at least one bounded Goal-driven change has been implemented/reviewed from a headless session; chief can allocate subsequent work without a Mac per agent. F0-01/02/03 are the initial independent lanes (coordinate docs ownership); F0-04/05 follow their inputs. The remaining waves can proceed without waiting for unrelated V3 evidence.

## 6. F1 — Lean core: portable logic, bounded I/O, safe persistence

- [ ] F1-01 (P0) — Separate portable model and policy code from Apple rendering.
    - Depends: F0-03. Start with `app/Shared/Models.swift`, SessionRules, PimLink, WidgetSnapshot and relevant PiClient route/delivery logic already compiled by `app/Tests/run.sh`. Inventory imports, actor/platform assumptions and file-protection APIs; move only truly reusable pure logic behind small seams. Keep Apple-only adapters in the app. Do not fork the models or create an unnecessary second Swift app.
    - Acceptance (V1): at least one meaningful pure model/reducer/route check runs with an available headless Swift toolchain or documented portable fixture check without an iOS SDK; unsupported pieces remain explicit. Share the same fixtures across languages where they validate a contract. Native wiring is queued for V3 once, not per refactor.
- [ ] F1-02 (P0) — Eliminate redundant goal-document discovery work.
    - Depends: F0-05. Owned surface: documents.ts, Goals API; coordinate SessionsModel changes with F1-04. Use authorized bounded summary discovery; limit simultaneous workspace/document reads, treat recent-session cap and omitted results honestly, reuse a Pi change signal/version only if supported, otherwise time-bounded on-demand refresh. Invalidate on the current document's change/check-off and membership changes; do not use stale cached privileges to allow reads or writes.
    - Acceptance (V2): one/many-session fixture demonstrates requests and peak work do not fan out unboundedly; unchanged goals are not reread on each Home refresh where supported; stale line/text, forbidden access and older goals have clear behavior. No server-side shadow goal database.
- [ ] F1-03 (P0) — Window transcript data and make history demand-driven.
    - Depends: F1-01 + F0-05. Owned surface: sessions.ts, transcript.ts, portable transcript reduction, client paging contract. Extend the existing recent-window/more and item/live versions with a bounded, validated cursor. Stable ordering and IDs, tool call/result boundary handling, deduplication of live/backfill, per-agent scope; older hosts remain recent-window only. Load earlier items only on request and evict offscreen in-memory pages without losing reading position.
    - Acceptance (V2): a small deterministic fixture covers interleaved live/backfill, cursor end and unauthorized scope; large synthetic transcript demonstrates bounded returned/retained entries and bytes. V3 only for scroll-anchor/device presentation.
- [ ] F1-04 (P0) — Coalesce updates, writes and per-host tasks.
    - Depends: F1-02 API shape + F1-01. Owned surface: SessionsModel, PiClient, SessionView lifecycle. Decouple Home from document refresh; refresh open goal on demand/known invalidation rather than blanket periodic documents load. Preserve live item versions; cancel inactive hosts and views, limit concurrent refreshes, back off offline, merge updates before redraw/serialization. Only update disk snapshots when changed and at controlled cadence; avoid whole-transcript writes for every streaming chunk.
    - Acceptance (V1/V2): synthetic active/idle/offline/reconnect and sign-out show bounded requests, cancellation and no stale host actions; demonstrate lower request/write counts versus baseline. V3 for actual background/foreground behavior.
- [ ] F1-05 (P0) — Bound caches and make unsent drafts durable.
    - Depends: F0-05, coordinate F1-04 cache interface. Owned surface: Cache.swift, SessionsModel drafts, cache policy. Existing cache folder is per-account and OS-evictable; separate durable protected unsent draft state from dispensable snapshots. Atomic migration, per-host/global byte+count caps, age/LRU eviction of disposable content, safe corrupted/missing-file recovery, no credential copies. Never evict an unsent draft silently; show a full-storage condition and let user decide. Clear only the requested account at logout as documented.
    - Acceptance (V2): small quota/migration/restart tests cover bounds, legacy quote restore, failed write, sign-out and host isolation. Report bytes before/after a synthetic many-session workload. V3 for data-protection and actual disk behavior if changed.
- [ ] F1-06 (P0) — Make delivery and host identity explicit.
    - Depends: F1-01/F1-04 interfaces. Owned surface: send/start contract, Composer, SessionActions and PiClient. Build on existing requestId deduplication; distinguish pending, acknowledged, failed and ambiguous send. Preserve text/quote/attachment draft until reliable acknowledgement; do not automatically repeat ambiguous/destructive actions. Confirm host/space/session/subagent and steer/follow-up intent; unknown, stale, offline and expired auth are distinct. Start-session idempotency must be verified separately.
    - Acceptance (V2): focused lost-response/retry and cross-host/role negative cases with existing Pi harness where necessary. No duplicate accepted sends or wrong-host actions; preserved drafts and visible pending outcome. V3 only for changed native UI/device behavior.

**Exit:** one bounded synthetic workload demonstrates less polling, fan-out and write amplification than baseline; old hosts remain usable, draft/send correctness holds, native adapter obligations are explicitly queued. F1-01/02/03/05 may be researched independently, but serialize shared model/API changes. Do not run a full harness separately for each related PR; chief schedules the integrated relevant cases.

## 7. F2 — Swarm control in Pim: observe, decide, resume

- [ ] F2-01 (P0) — Improve Goal discovery and handoff for active coding work.
    - Depends: F0-01, F1-02. Owned surface: GoalsView, Goals web, goal document summary. Prioritize a user's active wave/Goal and its owning session/space, show blocked or needs-review handoff notes from the document, and reopen the Pi session directly. If dependencies/ownership are not structured in the Pi contract, display plain notes, never infer or enforce a fake lock. Prefer short summaries and lazy document loading.
    - Acceptance (V1/V2): coordinator and worker see the same live checklist, can resume the correct session, and stale/unauthorized checkbox edits are rejected. Avoid scanning all histories for the status. V3 for native interaction only.
- [ ] F2-02 (P1) — Build a compact cross-host attention queue.
    - Depends: F1-02/F1-04/F1-06. Owned surface: Home/hosts/chief, bounded summary feed. Focus on questions, permission/decision requests, failures, unreviewed handoffs, active goals and agents that genuinely need the user. Key by host/session/agent/question; preserve freshness and actionable context. Render in the existing Home architecture; no global transcript prefetch, generic dashboard polling or invented status.
    - Acceptance (V2): two-host disposable scenario identifies the correct waiting agent/goal, opens the right context, accepts a scoped answer once, and returns without losing the user's selection. Show offline/stale honestly; no new unbounded request per row.
- [ ] F2-03 (P1) — Extend the existing board and session relationships.
    - Depends: F2-01/F1-03 contracts. Owned surface: board.ts/board web and corresponding native navigation. Read-only state projection remains the initial design; show Goal links, parent/subagent, review/waiting and archive status only where authoritative data exists. Add filtering and a direct action path into Pi. Avoid treating archive as success or converting the board into a second task CRUD store.
    - Acceptance (V1/V2): representative parallel work maps to its Pi sessions and goals with bounded data; archive and failure aren't confused; board updates are consistent with source facts. No extra scheduler. Optional Beads integration is deferred until a distinct need is established, never as a required workflow.
- [ ] F2-04 (P0) — Safe swarm actions and resource visibility.
    - Depends: F1-06/F2-02. Owned surface: chief, manage/messages, SessionActions and scoped batch UX. Reuse Pi permissions and user intent for answer/steer/stop/move/archive; preview exact affected targets, confirm destructive or costly actions, expose partial results. Show only trustworthy host/model usage or resource information actually available; missing metrics remain unknown. No autonomous cross-host authority, arbitrary shell-execution control or background spending.
    - Acceptance (V2): targeted owner/editor/viewer, wrong-host, stale and mixed-result cases, ideally through existing authorized disposable Pi harness. No cross-host credential or role leakage. One integrated V3 check for changed native action UX.

**Exit:** the maintainer can use Pim to select a Goal, inspect a small parallel Coding wave, respond to a blocker, read the agent's commit evidence and resume/accept the goal without operating a desktop UI. Native interaction evidence is separate from headless contract evidence. Test the real workflow once on a representative integrated candidate rather than scripted UI tests for every step.

## 8. F3 — High-value rendering without memory inflation

- [ ] F3-01 (P1) — Create a compact portable render contract.
    - Depends: F1-01/F0-05. Owned surface: existing Markdown/Genui fixtures and GenuiKit contract. Reuse synthetic examples from current tests; add small cases for streaming/unclosed fences, task lists, plugin notices, malformed blocks and safe fallback only where relevant. Separate parse/normalization from SwiftUI rendering where practical. Avoid duplicated suites and image snapshots per component.
    - Acceptance (V1): same input produces meaningful parse/fallback on the available portable path; no silent text loss. Produce a short list of native-only rendering differences for one V3 checkpoint.
- [ ] F3-02 (P1) — Bound diagram and WebView lifetimes.
    - Depends: F0-05/F1-04. Owned surface: DiagramView, WidgetCard, PiPage. Current Pele JSContext is serial and reused, NSCache is not explicitly cost-limited, widget WKWebViews are nonpersistent. Add measured cache cost/count ceilings, cancellation/coalescing of obsolete work, lazy render only near visible content, deterministic teardown/clear on pressure; cap expensive simultaneously resident rich views, use fallback/open-in-Pi for the rest. Keep sandbox, one-use frame URLs, navigation restrictions and credential isolation.
    - Acceptance (V1/V2 + V3): synthetic queue/cache policy shows bounded entries and no stale content; on device scroll through many rich answers and verify view/process memory settles, no clipping regression and fallback stays readable. Include #23 in the same native checkpoint if still applicable.
- [ ] F3-03 (P1) — Integrate the next verified GenuiKit release incrementally.
    - Depends: F3-01/F0-05. Owned surface: genui-swift package, pin and Pim adapter as separate coordinated changes. Prefer portable schema/parser work in the package; do not duplicate in Pim. Main had 31 components after wave 3 while Pim's 0.1.1 pin integrates 25. Review actual release/change set, exact pin, package size and dependency graph; prioritize charts/compare/cards/diagrams and safe fallback by user value, not count of 62.
    - Acceptance (V1 + V3): focused affected fixtures and package pin compatibility; native adapter built in a batched checkpoint. No unrelated package dependencies or unsupported remote media auto-load.
- [ ] F3-04 (P1) — Add useful interactions with strict action boundaries.
    - Depends: F1-06/F2-04/F3-03. Owned surface: Genui action adapter, widgets only where justified. Local form/accordion/tab first; verify upstream action protocol before enabling explicit submits. Correct current host/session/agent, bounded validated payload, disabled/stale state, no auto-submission on rendering, normal Pi permission and acknowledgement. HTML card remains display-only unless scoped sandbox/bridge can be made safe; fallback to Open in Pi Roam rather than building generic execution machinery.
    - Acceptance (V2 + V3): one supported action renders and submits once; replay, unauthorized/foreign-frame, expiry and malformed data can't act. Minimal focused device interaction review at the checkpoint. No load of arbitrary native code.

**Exit:** a useful set of transcript content renders or explicitly falls back; measured memory and disk stay within the agreed workload budget. GenuiKit and Pim remain independently pinned/evolvable. Don't make full component parity or screenshot automation a release gate.

## 9. F4 — Low-friction continuity and release

- [ ] F4-01 (P1) — Keep the web/PWA and remote development escape hatch useful.
    - Depends: F0-03 and relevant F2 capabilities. Owned surface: web/phone, README install path. Ensure core goals, questions, agent navigation and supported state-changing actions work through the existing web experience/fallback. Verify headless browser where applicable without demanding Chromium per agent; do not advertise unsupported Linux runtime. Document the actual host/connectivity/versions and small fork setup/update/rollback path; preserve attribution and identity.
    - Acceptance (V1/V2): one supported setup path on an authorized host, short user flow through Goals and answering a question, explicit offline/version mismatch states. No compulsory paid infrastructure.
- [ ] F4-02 (P1) — Make notifications and attachments conservative.
    - Depends: F1-04/F1-06. Owned surface: existing Web Push, native Notifier, WidgetKit and attachment flow. Reuse PWA notifications and best-effort iOS delivery; avoid poll loops for each agent, dedup and use privacy-reduced host-aware routing. Download/upload on explicit user intent, size limits, streaming where feasible, cleanup/retry/cancel; do not cache unbounded media or expose credentials.
    - Acceptance (V2 + V3 for platform behavior): correct host/deep link, revoke/logout, denied permission and oversized file cases; measure idle background cost. No instant native push SLA or relay commitment.
- [ ] F4-03 (P0 release gate) — Batch the first Apple checkpoint on a named candidate.
    - Depends: accepted portable/contract work for the selected candidate; can be scheduled earlier when native fixes justify it. Integrate/reconcile #23 and merged #24 where applicable. One owner-approved Apple session, incremental compile of the selected app + exact package pin, relevant native checks only, representative iPhone smoke: goal/check-off, correct agent question/send, quote/selection/keyboard, host switch, widget geometry and relevant lifecycle. Use physical device where it adds evidence; only boot a simulator if indispensable. Record real RAM/disk observations, changed behavior and remaining omissions.
    - Acceptance (V3): exact SHA, Xcode/iOS version, build outcome, focused device evidence, measurements and unresolved risk. No blocked critical issue or unverified native release. Don't repeat the full matrix for every non-native follow-up. A release, not each coding PR, is the natural point for broad integration evidence.
- [ ] F4-04 (P2 decision) — Expand only where the measured workflow demands it.
    - Depends: F4-03, owner decision. Consider native APNs/relay, Live Activities, iPad/landscape, wider platforms, deeper board integration and remaining GenuiKit families separately. Compare actual user value, added RAM/SSD/runtime/dependency cost and ongoing Mac requirement; prefer PWA/existing host page before duplicating native surfaces.
    - Acceptance (V0 decision): recorded go/no-go with an explicit resource and maintenance cost; no infrastructure, paid plan, signing/distribution or background process added by default.

## 10. Resource and quality scorecard

These are **initial engineering budgets to calibrate in F0-05**, not measurements, enforced limits today, or guarantees for every host/device. Capture version/SHA, workload, toolchain, hardware, OS, cold/warm state and sampling method; compare like with like. If an initial ceiling is infeasible, tune it with evidence and document why before adding features. Never reduce correctness or delete user data to satisfy a numeric budget.

| Measure | Proposed initial target / policy |
| --- | --- |
| Mac independence | >=80% of ordinary implementation/review work packages complete their headless evidence without Mac use; V3 work is tracked separately. Count both completed headless work and native-pending items, not merely PRs opened. |
| Simulator use | Zero boots for V0–V2 work; at most one simulator active per Apple checkpoint if one is actually needed. Record why each boot is necessary. |
| Verification work | Zero builds/tests for doc-only PRs; one relevant verification pass per changed boundary/candidate where possible; measure cumulative test/build minutes, reruns and Mac reservations per wave. Target at least 50% fewer repeated build/test minutes after the first measured baseline, not fewer safety cases. |
| Dev RAM | One heavy job per small host by default; reserve memory as in section 3.3, adjust concurrency from measured peak. Track peak job RSS/process tree plus aggregate host pressure. No sustained avoidable swapping. |
| Dev SSD | One compatible dependency cache/toolchain per host as feasible; no duplicate full checkout/build products per agent; measure incremental bytes per light worktree (initial target <=100 MiB excluding shared caches/toolchains and explicitly approved artifacts). Retain bounded failure logs only. |
| Plugin load | Bounded concurrent document reads (start at 4 simultaneous reads per host across overlapping refreshes, confirm with workload and prevent an unbounded queue), bounded page size and payload; no periodic scan of all goal documents just because agents are working. Measure request count, bytes, peak memory and latency for many sessions. |
| Product RAM | Aim for <=150 MiB app resident/physical-footprint target in reference normal use as measured on device; track WebKit subprocesses separately and total where measurable; use a fixed idle/home/session scenario and device model. After extended scrolling/streaming, no monotonic growth in retained views/cache/pages; target <=10% comparable-workload regression without justified trade-off. |
| Product SSD | Start with a 32 MiB per-host + 128 MiB global budget for evictable app-managed snapshot/render caches; count actual bytes, exclude protected unsent drafts/Keychain/install and explicitly requested downloads (track separately). Bounded migration and cache eviction; no unbounded persistent transcript mirror. |
| App/PWA footprint | Track installed native package size, plugin/dependency size, PWA cache/storage and downloaded media separately. Target <=10% increase versus comparable baseline without an approved, measured user-value justification. No automatic media downloads or large offline assets. |
| Product activity | Target at least 50% fewer idle Home/Goals requests and snapshot writes in comparable multi-host synthetic workload; no unnecessary work after switching host, dismissing rich view or signing out. Keep active streaming responsive. |
| Correctness / responsiveness | Zero lost unsent drafts, duplicate accepted sends, wrong-host actions or high-severity auth/data-loss findings in release evidence; no missing/duplicated history in relevant fixtures. Cached Home target <=1s on a chosen supported iPhone; report network separately. Unknown capabilities/fallbacks remain visible. |

Use existing OS tools and compact local measurements before introducing a profiler/performance dependency. For expensive comparisons use one shared synthetic workload, not multi-hour agent farms or production data. No telemetry by default, no transcript/credential-bearing logs sent off-host. Record exceptions with owner, rationale, ceiling, expiry and rollback.

## 11. First execution wave and maintenance

Start immediately with F0-01 (chief/Goal pilot), F0-02 (dev resource/worktree measurement), F0-03 (portable capability investigation). Choose two active light lanes plus the chief on a small host only if memory permits; reduce to one worker if necessary. F0-04 follows the capability report; F0-05 establishes budget/compatibility evidence. Next delegate F1-01 (portable boundary) and F1-02 (documents fan-out) in independent file scopes; prepare F1-05 cache policy after budgets. Then integrate F1-03/F1-04/F1-06 in the declared order. Defer additional features until the development loop works.

For every wave, chief should publish a short Goal update: accepted IDs + PRs, active owners, blockers, native-pending IDs, next dependencies, Pi/host resource cost, and any risky change awaiting owner review. A native-pending task is not a failed headless task; it is simply not yet native-verified. Keep release gates separate from worker progress. On release, record exact native/plugin/package versions and evidence, compare upstream on a dedicated integration branch, preserve upstream MIT attribution, and document rollback.

**Maintain this document as the master roadmap.** Live execution state belongs to the approved Pi Goal documents; only the integration owner mirrors completed goal IDs and evidence back to Git. Use stable checklist IDs and update checkmarks only after their stated acceptance criteria (including V3 when required) are satisfied on the integrated revision. If native evidence remains necessary, leave the relevant goal open and record the headless completion separately. Repo Markdown does not automatically become a Pi document; create/seed active goals through Pi's existing Markdown document flow. Keep the roadmap lean and amend it after measured results, not because an agent generated code.
