import XCTest
@testable import Roam

/// Threads sheet's data: the plugin's richer thread list and an older plugin's agent list, Pi's groups and the
/// capsule's words, previews stripped to plain text, and the other agents derived from the loaded chat.
final class ThreadsTests: XCTestCase {
    private func list(_ json: String) throws -> ThreadList {
        try JSONDecoder().decode(ThreadList.self, from: Data(json.utf8))
    }

    private func item(_ json: String) throws -> Item {
        try JSONDecoder().decode(Item.self, from: Data(json.utf8))
    }

    private func thread(
        _ conversation: String,
        _ name: String,
        _ state: AgentThread.State,
        touchedAt: Double = 1_700_000_000_000,
        forked: Bool? = nil,
        model: ModelChoice? = nil,
        failedReason: String? = nil
    ) -> AgentThread {
        AgentThread(
            conversation: conversation,
            name: name,
            state: state,
            doing: nil,
            touchedAt: touchedAt,
            forked: forked,
            model: model,
            failedReason: failedReason
        )
    }

    func testThreadListCarriesMainModelThreadsArchiveAndExtras() throws {
        let raw = """
        {"main":"1",
         "mainModel":{"provider":"openrouter","model":"m1","thinking":"off"},
         "threads":[
           {"conversation":"2","name":"reviewer","state":"working","doing":{"tools":["bash"],"since":1700000000000,"rounds":2},"touchedAt":1700000000500,"forked":true,"model":{"provider":"openrouter","model":"m2","thinking":"high"}},
           {"conversation":"3","name":"scout","state":"failed","doing":null,"touchedAt":1700000000000,"forked":false,"model":{"provider":"openrouter","model":"m1","thinking":"off"},"failedReason":"The model's answer failed"}
         ],
         "archived":[
           {"conversation":"4","name":"old","state":"stopped","doing":null,"touchedAt":1699999999000,"forked":false,"model":null}
         ],
         "canArchive":true}
        """
        let parsed = try list(raw)
        XCTAssertEqual(parsed.main, "1")
        XCTAssertEqual(parsed.mainModel?.model, "m1")
        XCTAssertEqual(parsed.threads.map(\.name), ["reviewer", "scout"])
        XCTAssertEqual(parsed.threads[0].group, .running)
        XCTAssertEqual(parsed.threads[1].group, .failed)
        XCTAssertEqual(parsed.threads[1].failedReason, "The model's answer failed")
        XCTAssertEqual(parsed.threads[0].modelLabel(main: parsed.mainModel), "m2")
        XCTAssertNil(parsed.threads[1].modelLabel(main: parsed.mainModel), "the main model is not repeated")
        XCTAssertEqual(parsed.archivedThreads.map(\.name), ["old"])
        XCTAssertTrue(parsed.canArchiveThreads)
        XCTAssertEqual(parsed.finished.map(\.name), ["scout"])
        XCTAssertEqual(parsed.working.map(\.name), ["reviewer"])
        XCTAssertEqual(parsed.failed.map(\.name), ["scout"])
    }

    func testOlderPluginAgentListFillsThreadListWithoutExtrasOrArchiveActions() throws {
        let raw = #"{"agents":[{"id":"2","name":"scout","state":"idle","doing":null,"touchedAt":1700000000000}]}"#
        let legacy = try JSONDecoder().decode(AgentList.self, from: Data(raw.utf8))
        let parsed = ThreadList(legacy: legacy)
        XCTAssertTrue(parsed.threads.map(\.name) == ["scout"])
        XCTAssertEqual(parsed.threads[0].conversation, "2")
        XCTAssertNil(parsed.threads[0].forked)
        XCTAssertNil(parsed.threads[0].model)
        XCTAssertNil(parsed.threads[0].failedReason)
        XCTAssertNil(parsed.main)
        XCTAssertNil(parsed.mainModel)
        XCTAssertTrue(parsed.archivedThreads.isEmpty)
        XCTAssertFalse(parsed.canArchiveThreads)
        XCTAssertTrue(ThreadList().threads.isEmpty)
    }

    func testGroupsFollowPiRoamAndTheCapsuleCountsWorkingAndFailed() {
        let starting = thread("1", "starter", .idle, touchedAt: 0)
        let working = thread("2", "busy", .working)
        let failed = thread("3", "broke", .failed)
        let done = thread("4", "done", .idle)
        let stopped = thread("5", "stopped", .stopped)
        let archived = thread("6", "old", .idle)

        XCTAssertEqual([starting.group, working.group, failed.group, done.group, stopped.group], [.running, .running, .failed, .done, .done])
        XCTAssertTrue(starting.isWorking)
        XCTAssertFalse(starting.isFinished, "idle before its first activity is still starting")
        XCTAssertTrue(stopped.isFinished)
        XCTAssertFalse(working.isFinished)

        var list = ThreadList()
        list.threads = [starting, failed, done]
        XCTAssertEqual(list.summary, "3 threads · 1 working · 1 failed")
        list.threads = [done]
        XCTAssertEqual(list.summary, "1 thread")
        list.threads = [working, done]
        XCTAssertEqual(list.summary, "2 threads · 1 working")
        let all = [starting, working, failed, done, stopped]
        XCTAssertEqual(ThreadList(threads: all, archived: [archived], canArchive: true).finished.map(\.name), ["broke", "done", "stopped"])
    }

    func testPreviewStripsMarkdownMarkersCollapsesSpaceAndCutsAt120() {
        let raw = """
        ## Findings
        - first &nbsp; item

        3. **third**
        > quoted
        ```
        code fence line
        ```
        """
        XCTAssertEqual(ThreadPreview.text(raw), "Findings first &nbsp; item **third** quoted code fence line")
        let long = String(repeating: "a", count: 130)
        let cut = ThreadPreview.text(long)
        XCTAssertEqual(cut.count, 120)
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertEqual(ThreadPreview.text("   \n  "), "")
    }

    func testOtherAgentsAreDerivedFromTheChatNewestFirstAndSkipListedThreads() throws {
        let items = [
            try item(###"{"kind":"input","id":"1","author":"Goku","mine":true,"authorKind":"person","text":"Mine","at":1000}"###),
            try item(###"{"kind":"input","id":"2","author":"Mac chief","mine":false,"authorKind":"agent","session":"s-mac","text":"## Status\nAll good","at":2000}"###),
            try item(###"{"kind":"input","id":"3","author":"bot Grok","mine":false,"authorKind":"agent","session":"s-bot","text":"Listening","at":3000}"###),
            try item(###"{"kind":"input","id":"4","author":"reviewer","mine":false,"authorKind":"subagent","conversation":"7","outcome":"answered","text":"Report","at":4000}"###),
            try item(###"{"kind":"input","id":"5","author":"Mac chief","mine":false,"authorKind":"agent","session":"s-mac","text":"- Newer note","at":5000}"###),
            try item(###"{"kind":"input","id":"6","author":"stray","mine":false,"authorKind":"conversation","conversation":"9","text":"From a conversation not listed","at":4500}"###),
            try item(###"{"kind":"input","id":"7","author":"Bots","mine":false,"authorKind":"plugin","plugin":true,"text":"Hidden","at":6000}"###),
        ]
        let threads = [thread("7", "reviewer", .idle)]
        let others = OtherAgents.derive(items: items, session: "s-current", threads: threads)
        XCTAssertEqual(others.map(\.name), ["Mac chief", "stray", "bot Grok"])
        XCTAssertEqual(others[0].preview, "Newer note", "the newest message per other sender wins, stripped to plain text")
        XCTAssertEqual(others[0].at, 5000)
        XCTAssertEqual(others[0].target, .session(id: "s-mac"))
        XCTAssertEqual(others[1].target, .conversation(session: "s-current", conversation: "9"))
        XCTAssertEqual(others[2].target, .session(id: "s-bot"))
        // A conversation the session lists as a thread is never repeated below it.
        XCTAssertFalse(others.contains { $0.target == .conversation(session: "s-current", conversation: "7") })
    }

    func testElapsedAndThreadsRoute() {
        let now = Date(timeIntervalSince1970: 1_700_000_100)
        XCTAssertEqual(ThreadCopy.elapsed(since: now.addingTimeInterval(-42).timeIntervalSince1970 * 1000, now: now), "0:42")
        XCTAssertEqual(ThreadCopy.elapsed(since: now.addingTimeInterval(-3_725).timeIntervalSince1970 * 1000, now: now), "1:02:05")

        let origin = URL(string: "http://127.0.0.1:9")!
        XCTAssertEqual(
            PiClient.route(origin: origin, path: "sessions/s1/threads")?.absoluteString,
            "http://127.0.0.1:9/x/khosla.ios/sessions/s1/threads"
        )
        XCTAssertNil(PiClient.route(origin: origin, path: "sessions/s1/../threads"))
    }
}
