# Pim roadmap — bring Pi Roam to SwiftUI, not the other way around

> **Direction:** preserve Pi's philosophy: a small, fluid, user-directed interface whose capabilities and presentation can grow with Pi Roam. Pim is a thin native control and rendering surface for the Pi you already run, not a new agent platform. Invest primarily in the reusable declarative SwiftUI port ([GenuiKit](https://github.com/UltraInstinct0x/genui-swift)); minimize bespoke Pim feature work and ongoing Mac/build/test cost.

Planning baseline: 2 January 2027 · [main b6b45bd](https://github.com/UltraInstinct0x/pim/commit/b6b45bddd98529a475632f27441e75fb39e97e76) · plugin 0.9.0, native project 0.8.0. This revision incorporates the owner's [Chief review / working-session notes](https://github.com/UltraInstinct0x/pim/pull/25#issuecomment-8293943162). It is a proposed plan, not a product or release promise. The roadmap replaces the earlier broad F0–F4 plan before it is adopted; do not treat old checklist numbering as existing live goals.

## 1. Product philosophy and scope

- **Roam is the product.** Pi owns agents, sessions, workspaces, tools, documents, permissions, orchestration and app capabilities. Pim displays and operates them. Use the existing Pi contracts, Markdown documents, Home layout, Apps catalog and native navigation rather than an independent scheduler, database, cloud relay or task system.
- **Fluid UI is the leverage.** The host declares the content/application; native SwiftUI renders an approved vocabulary, recovers safely from unknown components, and sends explicit user actions back to the appropriate Pi context. Make a new supported App usable without an app-specific native release when the declarative contract can express it. Do not download or execute arbitrary Swift/JS.
- **GenuiKit is the rendering investment.** Keep the portable reader, limits, themes, native components and state semantics in the independently pinned library. Pim supplies host context, authorized data/action adapters and platform presentation. No forked copies of its model/renderer.
- **Keep useful web fallback.** Existing app pages, unsupported controls/entry types and high-cost specialized renderers can open in the real Pi Roam page. A missing native component may be an explicit fallback, not a separate feature project.
- **Enough native, not everything native.** Port high-value interactions and common fluid surfaces first. Solve the owner's concrete bugs/needs rather than chasing component counts, dashboard features or broad platform parity. Do not expand this roadmap because an agent can generate code.
- **Low resource cost by default.** Headless/Pi Coding first, Mac on demand; minimal targeted verification, reusable dependencies, bounded runtime memory, I/O, caches, views and background activity. Safety, user consent, authorization, drafts and data integrity do not become optional to meet a resource metric.

## 2. Existing foundation — keep what works

These facts describe the current fork at the baseline; merged code is not a claim of device verification.

| Capability | Landed / known state |
| --- | --- |
| Goals and swarm | Pi's Markdown documents, GoalsView, chief, steps and questions, multi-host navigation and read-only [Board](docs/board.md) (#6). The owner's orchestrators already use Architect/Developer/Reviewer roles, subagents and project workspace knowledge. Do not build another orchestrator. |
| Composer and model | Docked one-capsule composer, small provider/model mark when at rest, picker in writing state, editable inline composer, per-session draft text/quote storage, provider marks (#4, #9, #24). Preserve this UX; verify the owner's text/file draft persistence requirement across leaving/relaunch rather than adding new composer controls. |
| Transcript | Inline subagent thread cards, Markdown/selection/Copy/Quote parity, inline tags and plugin notices (#16, #17, #19, #21, #22, #24). Owner reports subagent reports still consume too much vertical space. |
| Native rich rendering | Inline Pele diagrams (#11), sandboxed one-time-frame HTML widget cards (#7, #18), external [GenuiKit](https://github.com/UltraInstinct0x/genui-swift) exact 0.1.1 in app/project.yml (25 of 62 native types). Chief confirms package 0.2.0 / c641274, wave 3 (31 of 62). |
| Apps and web | Apps pushed as a two-column grid, native back navigation into PiPage (#8); upstream web 0.9.0, Pim App/PWA, alerts and phone route (#10). Newly installed apps still require PiPage for their actual face; no general native declarative App support yet. |
| iOS Home widget | Home summary only, small/medium, reduced App Group snapshot, token-free/privacy-sensitive/atomic storage (#5, #13). No session-widget source picker or arbitrary HTML execution in WidgetKit. |
| Security | Independent plugin and Swift audits (#14 and #13); permission checks, attachment/send scope, alerts/revocation and privacy protections. Maintain those boundaries with every new action/media path. |
| Known device evidence | #23 widget viewport/margin/corner fix was open at baseline; #24 merged with 30 native checks reported, actual-device long press/selection still pending. Reuse its existing evidence; validate the relevant changes once at the next approved Apple checkpoint. |

Keep the plugin ID `khosla.ios`, versioned/capability-negotiated behavior, old-host fallback and upstream attribution. Keep exact package pinning separate from plugin/native version streams.

## 3. How development happens — already inside Pi

Pim Goals are Markdown documents in the appropriate Pi Roam session/workspace, not a new task-store. `documents.ts` exposes document summaries, progress and checked steps; `steps-of.ts` recognizes Markdown checkboxes; `setStep` checks the current line and text and requires write authorization. The app's GoalsView.plan asks Pi to write an ordered, short checklist. This repo file is the durable roadmap; it is not automatically synced into a Pi document.

- Chief/orchestrator owns the current wave and the shared document. Seed **only active IDs** into the relevant session Goal, with short acceptance steps, dependencies and exact file ownership. Existing Architect, Developer and Reviewer profiles do the work. Chief reads project knowledge, coordinates, handles blockers, reviews integration and is accountable for quality, security and Pi philosophy. No duplicate GitHub issue/Beads/task database; no new scheduler.
- Give each independent agent one small goal, baseline SHA, branch/worktree (where available), permitted scope, verification class, budget and next handoff. Reuse a compatible dependency installation/cache and Git object database; isolate mutable build outputs. One owner for shared schema/package pins and integration. Work on independent code/read/review in parallel; serialize heavy operations. Stop idle/nested redundant workers rather than scaling by default.
- One coordinator writes shared Goal status; workers report commit/PR and evidence. Keep checkbox labels/IDs stable and refresh before checking a line; the existing API is not a distributed task lock. Distinguish implementation done, review, blocked and native-pending. Do not claim an unrun device check passed.
- Every change receives independent review, including security boundary review where applicable, using actual diff/tool evidence rather than reviewer assertions (consistent with Chief notes). Use the existing model/effort guidance in the project workspace: smaller effort for lookup/triage, development/review at the appropriate effort, max only for exceptional consultation or debugging. Model names, roles and credentials are orchestrator configuration, not hard-coded in product source.
- Do not add agent tooling or CI infrastructure just for this roadmap. Prefer a short repo/local playbook based on the actual working method, and a small change-aware command plan if repeatedly needed.

A copy-ready Goal prompt for current Pim flow:

```text
Make this a goal: [ID] <one outcome from ROADMAP.md>.
Use the existing project workspace/session and its knowledge. Write a short
Markdown checklist; put dependent steps under their prerequisite. Chief owns
the goal; assign one scoped worktree/branch per independent task.
Report actual commands/results, SHA/PR, risk/security review, blockers and
RAM/disk cost for heavy steps. Check off only accepted evidence.
No unnecessary full suite, Mac, simulator, dependency download or new service.
```

## 4. Verify less, with better evidence

| Tier | Work | Minimum justified verification |
| --- | --- | --- |
| V0 | Docs, comments, non-runtime edits | Diff/link/checklist inspection only; no builds, tests or simulator. |
| V1 | Parser/DTO/reducer/contract fixtures, focused web logic, pure Swift | Source review and affected existing small cases/typecheck/compile on a suitable headless toolchain. Reuse compact upstream fixtures. Add a regression only if an invariant or a bug changes. |
| V2 | Pi contracts, auth, actions, persistence, media and resource boundaries | Focused positive/negative or malformed/permission/retry/host cases; use the existing disposable Pi harness when actual Pi semantics cannot be validated from fixtures. Run broader shared-boundary coverage once for an integrated change, not every worker PR. |
| V3 | SwiftUI/WebKit/device interaction, entitlements, lifecycle, native integration | Headless implementation/review, then one approved integrated Apple compile and narrow representative smoke for the changed behavior. A simulator only if indispensable; real device for meaningful gesture/WebKit/OS behavior. |

The current README requires a Mac running Pi Roam and documents Node >=26.15.1, Pi packages and `npm test`; Apps target 1.12, plugin peer ^1.11.0. **Headless coding is not an unsupported claim that the live Pi runtime or SwiftUI can run on Linux.** Probe installed capabilities; pure Foundation targets can be made portable when useful. Current `app/Tests/run.sh` is macOS `xcrun swiftc`, simulator-free. GenuiKit owns the portable parser/state checks when available; Pim must not duplicate them. Use existing checks, no new heavyweight stack, no simulator UI matrix by default.

**Mac discipline:** one approved job at a time; before using Apple tools, check for active xcodebuild jobs (e.g. `pgrep -lf xcodebuild`) and owner availability. Never use the Mac while the owner is gaming or otherwise needs it. Prefer incremental generic compilation without booting simulators; group the actual issues into one checkpoint. If a simulator is necessary, shut down the one used at the end (all only on an owner-approved dedicated simulator session); do not disrupt unrelated running devices. No remote access/start, signing, installs, profile changes or deploy without owner approval. Reuse compatible build outputs, not per-agent DerivedData. No repeating a passing check on an unchanged relevant revision without a reason.

A PR's evidence is scope + tier + exact command/result/SHA or documented omission, reviewer/security outcome and residual risk. Preserve valuable existing tests; avoid test proliferation, snapshots kept on every pass and duplicate full suites. Unavailable required native evidence = native-pending. Unvalidated high-risk permission/media/write changes are blocked or isolated, never shipped as verified.

## 5. Work packages — the small, high-value path

IDs are stable within the revised plan. P0 = needed for the selected native/contract slice or data correctness; P1 = owner-requested next slice; P2 = conditional experiment/maintenance. **No broad milestone dependency blocks a small useful patch.** Only the relevant contracts are prerequisites. Do not assign every item concurrently; start with F3-03, F3-06 and research for F3-08. The principal expansion is the declarative surface, not general product management.

### F0 — Begin with the existing workflow, not a new subsystem

- [ ] F0-01 (P0) — Capture the lean workflow in one active Pi Goal.
    - Use the Chief/project workspace and the existing Architect/Developer/Reviewer flow; no new product feature. Briefly document how to seed IDs, isolate files/worktrees, report evidence and limit heavy jobs. Audit what is already available on headless coding hosts. Acceptance (V0/V1): the next real change is coordinated through existing Pim Goals; a named blocker or missing capability is visible, not replaced by a new service. Do not prevent F3 implementation while documenting.
- [ ] F0-02 (P0) — Establish a practical resource baseline.
    - Measure before adding a framework: current headless job footprint, one compatible dependency installation, repo/worktree/build SSD bytes, active existing app/resource scenario. Set an explicit host-specific reserve for RAM/SSD and cap expensive jobs; start at one heavy job per small host and one Apple job globally. No mandatory automated metrics service. Acceptance (V1 plus V3 deferred): measured inputs and simple operating limits with exact hardware/workload/SHA, or pending real-device measurements. Stop/pause on pressure; no user-cache/data destruction.

### F1 — Correctness at the seam, only as needed

- [ ] F1-05 (P0) — Preserve composer and durable drafts.
    - Check existing session/global composer UX: provider/model mark at rest, picker only while writing, quote chip easy to edit/remove, inline composer remains editable. Verify text, quote and file draft across session switch, app relaunch and failed send. Current Cache is account-scoped and OS-evictable; make unsent draft durability explicit if a gap exists, separate from evictable snapshot quota. Preserve legacy draft restore and protect user data. Acceptance (V2 + targeted V3 if behavior changes): no lost unsent draft or phantom send; minimal fix only on proven gap.
- [ ] F1-06 (P0) — Safe action and identity contract.
    - Build on PiClient requestId and existing authorization, correct host/session/agent identity, steer vs follow-up; show pending/acknowledged/failed/ambiguous, never auto-resend an ambiguous/destructive action. Check old-server/unsupported capabilities and stale auth; do not duplicate the Pi action engine. Acceptance (V2): targeted lost-response/deduplication/wrong-host/denied cases for new affected actions, existing successful flow unchanged. Required before enabling new remote submits/bridge actions.
- [ ] F1-07 (P1) — Small plugin parity gaps that unblock real Roam use.
    - Check actual upstream plugin contracts/inventory for structured `howaboua.ask` forms, agent-profiles when starting a session in Pim, and AnswerFoot reaction hooks (`howaboua.reactions`). Port the smallest reused data/action adapter; use native generic forms only where supported, otherwise Open in Pi Roam. Preserve existing notice rendering and never show private agent instructions. Acceptance (V2): real supported form submits once to its originating authorized question; session profile binds as Roam does; reactions routed to the correct answer where available. Split into independently scoped changes; no invented plugin API or blanket plugin port.

### F2 — Resource guardrails in the existing app

- [ ] F2-01 (P1) — Bound the expensive paths identified by measurement.
    - Current SessionsModel refreshes Home and documents together every 3s working/10s idle; documents.ts scans up to 80 recent sessions plus places and fans out to whole Markdown; GoalsView polls an open document at 4s. SessionView keeps a recent transcript/live versions and writes changed snapshots; Cache uses per-account cachesDirectory; diagrams reuse a JSContext/NSCache; widgets use nonpersistent WKWebViews.
    - Start with the biggest observed cost: decouple or coalesce goal refresh from Home, bounded document reads, refresh only changed/open data if Pi supports it, avoid full-transcript writes every streaming change or allocation of offscreen rich views. Set measured byte/count/LRU caps for disposable snapshots/diagram cache; never evict unsent data. Keep cancellation on host switch/logout/background and stale status truthful. Older history pagination is optional only if the recent window creates a real user problem.
    - Acceptance (V1/V2 + focused V3 if changed native lifecycle): same synthetic active/idle/multi-session workflow shows bounded/lower requests, disk writes and retained render objects; no stale or unauthorized data. No broad resource rewrite or all-host dashboard.

### F3 — The core product work: native, fluid Roam surfaces

- [ ] F3-03 (P0) — Integrate GenuiKit 0.2.0 as the reusable renderer.
    - Verify Chief's reported exact tag/revision c641274, release/API compatibility and package pin; update Pim 0.1.1 to 0.2.0 in one small integration PR if confirmed. Preserve the currently integrated 25 native types; after the verified 0.2.0 upgrade, the target is 31 of 62 native types (six additional wave-3 types). Verify those additions and preserve named safe fallbacks, shared Genui theme, streaming semantics and package ownership. Reader/state/remaining components live in [genui-swift ROADMAP](https://github.com/UltraInstinct0x/genui-swift/pull/3), not copied into Pim.
    - Acceptance (V1, batched V3): focused affected fixture/compile at pin, one native sample of charts/cards and fallback. No full test matrix per component; do not block display-only update on unfinished interaction work.
- [ ] F3-04 (P1) — Genui actions with the minimum host adapter.
    - Depends: F1-06 and relevant GenuiKit interaction release. Follow the existing project design, upstream actText golden vectors and actual `[genui-action]` protocol. GenuiKit owns field/local state and controls; Pim supplies host/session/agent scoped explicit sender and acknowledgement. No action from render/composition; malformed/disabled/stale or unauthorized controls don't submit; action payload stays bounded. If the host cannot handle a control, display fallback.
    - Acceptance (V2 + focused V3): one real answer containing interactive choice/form works end-to-end with a single accepted action on current destination. No duplicate package parser or state runtime in Pim. Finish only useful interactions; the 31 types still unsupported after the proposed 0.2.0 upgrade need not all become native.
- [ ] F3-05 (P1) — Show host-generated images in the conversation.
    - Chief reports successful Grok Tools generated JPEG not shown in Pim. Read the architect's typed image/media design in project workspace. Add minimal authorized typed references (Item.images / step detail / featuredImages as agreed with actual contract), bounded binary read on the correct Pi host, MIME + raster verification, no redirect/cross-host auth leak. In conversation render a compact gallery below the step summary even if Steps collapsed (proposed <=280pt thumbnail, four cells + count, explicit zoom viewer); load visible user-requested/host-generated artifact only when policy allows. Markdown remote images remain intentionally link-only, no uncontrolled media fetch. Bounded memory cache only for previews, not disk mirror.
    - Acceptance (V2 + V3): one actual or disposable host-generated image appears in correct transcript/step with meaningful fallback; malformed MIME, oversize, redirect, no read permission and wrong host are rejected; scrolling multiple images stays bounded. No provider integration added to Pim.
- [ ] F3-06 (P1, in progress per Chief) — Compact subagent reports.
    - Use existing Item authorKind/conversation/outcome and AgentsBar. Replace bulky individual report cards with one flat compact report row (roughly 28–32pt visual, >=44pt hit area); consecutive 2+ reports grouped into one summary, e.g. “3 subagent reports · 1 failed”. Expand to report rows, then correct transcript/Open agent. Running agents stay in AgentsBar; distinguish agent report from the owner's message; preserve individual failures and content.
    - Acceptance (V1 + queued V3): fixture grouping/order and failure summary; one narrow device flow for collapse/open/agent navigation + accessibility. Do not preload full child transcript just to draw a summary. Reuse any in-progress branch; no parallel implementation of same row.
- [ ] F3-08 (P0 product spike) — Native declarative App faces, starting with Board.
    - **The strategic experiment.** Pi Roam's Apps catalog/PiPage already provides a fallback. Read the Chief's declarative-app research and the existing [read-only Board](docs/board.md); propose the smallest versioned/capability-gated face schema: existing Genui nodes wherever possible, a bounded data-only binding (e.g. `{"$":"path"}`), named permitted actions, one explicit host route such as proposed GET apps/:app/face. The Board face may need one narrow reusable board component and an open action; do not introduce arbitrary expressions/code, general scripting, custom per-app native types by default, new task database or unrestricted cross-host commands. Data/actions always obey actual Pi read/write permissions and current host/workspace.
    - Phase 0: sketch schema and limits using a real Board model; implement one read-only native Board face with native back/action route, fallback PiPage on older/unsupported host. Keep the app/plugin source in control of face data. Validate a second genuinely useful listed App using **the same native vocabulary and zero additional app-specific Swift types**; do not hardcode app IDs to fake the result.
    - Stop/go (V1/V2 + one combined V3): if both faces stay meaningfully native, accessible, dynamic and light, generalize only the proven contract; otherwise keep Board/other Apps in PiPage or add a narrow existing renderer component. Do not build a second app SDK/runtime for speculative parity. Owner approves expansion after the spike, not before.
- [ ] F3-07 (P1) — Session widget visibility and opt-in source selection.
    - Existing view-only WidgetCard only follows pi.send; current WidgetKit is Home summary. Read the project widget design first. Phase 1: display authorized eligible session widgets in Pim; propose a minimal declared manifest (`pi-widget-manifest`) + data snapshot (`pi.state` where supported), source discovery and explicit AppIntentConfiguration source selection for eligible iOS Home widgets. Use constrained native GenuiWidgetView subset in Shared, privacy-reduced token-free App Group snapshot, no executable HTML/JS in WidgetKit; reject unsupported content/fallback. Scope to actual permissions, handle removed/unavailable source and stale state. Do not fetch every widget merely to list it.
    - Phase 2 only if needed and safe: scoped audited pi.state/presence/send bridge in existing sandboxed card, one-use frame URLs, origin/frame/version checks, bounded validated messages, owner intent for sends; no credentials or broad widget scripting authority. Otherwise stay display-only/Open in Pi Roam.
    - Acceptance (V2 + batched V3): a session widget is discoverable, rendered in Pim, explicitly selected as eligible Home widget source, refresh/tap/privacy/revocation behave correctly within iOS limits. Separate native-pending source selection from portable manifest checks; no live-activity or always-on delivery promise.

### F4 — One small integrated checkpoint, then stop

- [ ] F4-03 (P0 release gate) — Close the selected candidate on one owner-approved Apple session.
    - Reconcile #23 viewport fix and #24 quote/selection actual-device gap, plus the **changed features only** selected above. Exact plugin/native/Genui pin and integrated SHA, one incremental generic build where possible, narrow real-device smoke (goal/agent route, quote/selection, changed rich views/actions, image/widget source only if included). Capture targeted diagnostic failure evidence; stop used simulator at end. Keep older host/PiPage fallback and existing PWA Web Push/native best-effort limits.
    - Acceptance (V3): real build/result and device observations, measured app RAM/cache/disk and unknowns, no unresolved safety/data-loss/high-risk regression. If unavailable, leave native-pending; do not ship or claim success. Preserve upstream synchronization/licensing and simple rollout/rollback.

## 6. Resource budgets — calibrate, do not invent a benchmark

| Cost | Development/product policy |
| --- | --- |
| Mac/simulator | Ordinary docs, portable parser, plugin and source review should use headless hosts; target no Mac/simulator for those tasks. One heavy Apple job, zero simulator boots unless genuinely needed. Track native reservations/boots and reason per wave. |
| Test/build time | No build for docs-only diff; reuse relevant successful evidence + exact SHA; avoid redundant full suites/clean builds. Record total costly minutes before/after the first wave; reduce repeats, not important boundary coverage. |
| Dev RAM/SSD | One compatible dependency/toolchain cache per host, one Git object database/worktrees where possible, separate mutable outputs. One heavy job per small host, light concurrency only based on aggregate pressure; measure peak process-tree RSS and incremental disk, reserve actual headroom. No model/runtimes/assets/downloads without need and owner consent. |
| App RAM | Baseline normal Home, one chat, streaming, many Goals and rich images/views; cap simultaneously resident costly renderers and cache byte/count. Memory pressure cancels/evicts disposable work; no monotonic retained growth after repeated navigation. Measure real device app + WebKit footprint where available; don't assert an arbitrary absolute device budget until measured. |
| App SSD and I/O | Document per-host/global cache byte/count limits after measuring; evict disposable snapshots, not unsent drafts or explicitly saved media. Do not persist entire growing transcripts/generated images. Measure cache growth, disk writes and network requests against same workload; choose simplest proven reduction. |
| Product correctness | No lost unsent drafts, duplicate accepted actions, wrong-host execution, permission regressions or exposed credentials. Explicit unknown/fallback, bounded payload, safe media and stale-state visibility. |

Targets are **proposed and measured against the actual environment before using as gates**. No change is justified solely by increasing component coverage, reducing test count, introducing metrics infrastructure, or meeting unsupported numeric ceilings. Use local/synthetic measurements only, with no production content/credentials or telemetry by default.

## 7. Next work and what to defer

**First coding wave (Chief assigns based on existing work, no new scheduler):**
1. F3-03 — verify/pin GenuiKit 0.2.0 (small, independent release integration).
2. F3-06 — finish the already in-progress compact subagent report UX (one owner).
3. F3-08 — Architect spike: precise Board face contract and stop/go criteria; no generic SDK expansion. Then F3-04 with the GenuiKit interaction wave and F1-06 boundary as needed.
4. F3-05 — typed native generated images; F1-07 structured questions/profiles/reactions in separate small changes. F3-07 widget source selection waits for the agreed manifests/action/read contract. Apply F0/F1/F2 guardrails to each actual change, not a separate long foundation project.
5. F4-03 — a batched native checkpoint for the chosen, ready changes.

**Defer by default:** new global attention inbox/dashboard, board v2 task tracker, Beads, second scheduler, full transcript database/search/backfill, remote media autoplay, native push relay/APNs/Live Activities, separate Android/desktop rewrite, broad CI grid, full renderer coverage, app-specific native views for each listed app, and speculative product infrastructure. Reopen only with a real owner use case and a clear Pi-native cheaper route.

**Stop rule:** once supported Roam answers, agent actions and a meaningful declarative App face work in Pim, the owner should be able to leave Pim largely alone and benefit from improvements on the Pi/GenuiKit side. Chief records evidence in the active Pi Goal documents and links the merged revision here only when accepted. Review the roadmap again only for a real blocker or change in Pi contract, not an arbitrary calendar milestone.
