import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// Bots' jobs as the app reads and draws them: the wire shape with one broken job left out, the plugin's groups and
/// the session's own jobs, and consecutive bot notices folded into one row in a chat.
@MainActor
final class BotJobsTests: XCTestCase {
    private let wire = #"""
    {
      "available": true,
      "bots": [
        {"session":"b1","name":"Scout","about":"Watches CI"},
        {"session":"b2","name":"Gardener","about":"Beds"}
      ],
      "free": ["b1"],
      "jobs": [
        {"id":"j1","bot":"b1","botName":"Scout","title":"Dig the bed","state":"working","note":"Two beds","says":"","until":0,"from":null,"request":"","own":false,"paused":false,"made":1000,"updatedAt":5000},
        {"id":"j2","bot":"b2","botName":"Gardener","title":"Order timber","state":"waiting","note":"","says":"Which timber yard?","until":0,"from":"chat-1","request":"req-1","own":false,"paused":false,"made":1000,"updatedAt":6000},
        {"id":"j3","bot":"b2","botName":"Gardener","title":"Check seedlings","state":"sleeping","says":"Back after the night","until":9000,"updatedAt":7000},
        {"id":"j4","bot":"b1","botName":"Scout","title":"Look for ideas","state":"working","own":true,"paused":true,"updatedAt":8000},
        {"id":"j5","bot":"b1","botName":"Scout","title":"Old job","state":"done","says":"Done","updatedAt":2000},
        {"id":"j6","bot":"b2","botName":"Gardener","title":"Broken job","state":"failed","says":"It failed","updatedAt":2500},
        {"id":"broken","title":"Missing its bot and state"}
      ]
    }
    """#

    private func decoded() throws -> BotJobs {
        try JSONDecoder().decode(BotJobs.self, from: Data(wire.utf8))
    }

    private func item(_ json: String) throws -> Item {
        try JSONDecoder().decode(Item.self, from: Data(json.utf8))
    }

    @discardableResult
    private func draw(_ view: some View, named name: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> UIImage? {
        let renderer = ImageRenderer(content: view.frame(width: 358))
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            XCTFail("Nothing was drawn", file: file, line: line)
            return nil
        }
        XCTAssertGreaterThan(image.size.width, 0, file: file, line: line)
        XCTAssertGreaterThan(image.size.height, 0, file: file, line: line)
        if let name {
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return image
    }

    func testDecodesJobsAndLeavesOutBrokenOnes() throws {
        let page = try decoded()
        XCTAssertTrue(page.available)
        XCTAssertEqual(page.bots.map(\.name), ["Scout", "Gardener"])
        XCTAssertEqual(page.jobs.map(\.id), ["j1", "j2", "j3", "j4", "j5", "j6"])
        XCTAssertEqual(page.free, ["b1"])
        let waiting = page.jobs[1]
        XCTAssertEqual(waiting.state, .waiting)
        XCTAssertEqual(waiting.waitingQuestion, "Which timber yard?")
        XCTAssertEqual(waiting.request, "req-1")
        XCTAssertEqual(waiting.from, "chat-1")
        XCTAssertEqual(page.jobs[2].waitingQuestion, nil, "only a waiting job's words are a waiting question")
        XCTAssertEqual(page.jobs[2].until, 9000)
        XCTAssertTrue(page.jobs[3].isPaused)
        XCTAssertEqual(page.jobs[4].state.isEnded, true)
        XCTAssertEqual(page.jobs[5].state, .failed)
        XCTAssertEqual(page.botName("b2"), "Gardener")
        XCTAssertEqual(page.botName("gone"), "Bot")
    }

    func testJobBotNameFallsBackToTheBotListWhenMissingOrEmpty() throws {
        let json = #"""
        {"available":true,"bots":[{"session":"b1","name":"Scout"}],"free":[],"jobs":[
          {"id":"j1","bot":"b1","title":"No name","state":"working","updatedAt":1},
          {"id":"j2","bot":"b1","botName":"","title":"Empty name","state":"working","updatedAt":2},
          {"id":"j3","bot":"ghost","botName":"","title":"Unknown","state":"working","updatedAt":3}
        ]}
        """#
        let page = try JSONDecoder().decode(BotJobs.self, from: Data(json.utf8))
        XCTAssertNil(page.jobs[0].botName)
        XCTAssertEqual(page.botName(of: page.jobs[0]), "Scout")
        XCTAssertEqual(page.botName(of: page.jobs[1]), "Scout")
        XCTAssertEqual(page.botName(of: page.jobs[2]), "Bot")
    }

    func testSectionsRunWaitingWorkingSleepingEndedNewestFirst() throws {
        let page = try decoded()
        let sections = page.sections()
        XCTAssertEqual(sections.map(\.group), [.waiting, .working, .sleeping, .ended])
        XCTAssertEqual(sections.map { $0.jobs.map(\.id) }, [["j2"], ["j4", "j1"], ["j3"], ["j6", "j5"]])
        XCTAssertEqual(BotJobSection(group: .waiting, jobs: []).id, .waiting)
        // No jobs: no sections at all.
        XCTAssertTrue(BotJobs().sections().isEmpty)
    }

    func testSessionFilterKeepsItsBotAndJobsTakenOnInItsChat() throws {
        let page = try decoded()
        // b2's bot jobs plus the job taken on in chat-1, whose bot is b2: from is chat-1 and bot is b2.
        let b2 = page.sections(only: "b2")
        XCTAssertEqual(b2.flatMap(\.jobs).map(\.id), ["j2", "j3", "j6"])
        // b1's own jobs, never the job from chat-1.
        XCTAssertEqual(page.sections(only: "b1").flatMap(\.jobs).map(\.id), ["j4", "j1", "j5"])
        // A session that is not a bot and took on nothing has no jobs here.
        XCTAssertTrue(page.sections(only: "other").isEmpty)
        XCTAssertTrue(page.jobs[1].belongs(to: "chat-1"))
        XCTAssertFalse(page.jobs[1].belongs(to: "b1"))
    }

    func testUnavailablePageDecodesAsAnOlderPluginWouldLeaveIt() throws {
        let page = try JSONDecoder().decode(BotJobs.self, from: Data(#"{"available":false}"#.utf8))
        XCTAssertFalse(page.available)
        XCTAssertTrue(page.jobs.isEmpty)
        XCTAssertTrue(page.sections().isEmpty)
        let missing = try JSONDecoder().decode(BotJobs.self, from: Data("{}".utf8))
        XCTAssertTrue(missing.available, "an answer without the flag is taken as an available, empty page")
    }

    func testConsecutiveBotNoticesFoldIntoOneRowKeyedByFirst() throws {
        let n1 = try item(#"{"kind":"notice","id":"n1","icon":"bot","text":"Working on: Dig the bed"}"#)
        let n2 = try item(#"{"kind":"notice","id":"n2","icon":"bot","text":"Goku tagged me in Garden","detail":"Goku: hi"}"#)
        let n3 = try item(#"{"kind":"notice","id":"n3","icon":"bot","text":"It takes some time for itself"}"#)
        let rows = ChatRows.rows([n1, n2, n3])
        XCTAssertEqual(rows.count, 1)
        guard case .notices(let folded) = rows[0] else { return XCTFail("Expected one folded bot-notice row") }
        XCTAssertEqual(folded.map(\.id), ["n1", "n2", "n3"])
        XCTAssertEqual(rows[0].id, "notices:n1", "the run is keyed by its first notice")
        XCTAssertEqual(BotNoticesRow(notices: folded).summary, "3 bot notices")
        let more = try item(#"{"kind":"notice","id":"n4","icon":"bot","text":"Scout is here now"}"#)
        XCTAssertEqual(ChatRows.rows([n1, n2, n3, more])[0].id, rows[0].id, "a later notice keeps the run's identity")
        XCTAssertEqual(BotNoticesRow(notices: [n1]).summary, "1 bot notice")
    }

    func testOtherItemsAndOtherNoticesBreakBotNoticeRuns() throws {
        let a = try item(#"{"kind":"notice","id":"n1","icon":"bot","text":"One"}"#)
        let b = try item(#"{"kind":"notice","id":"n2","icon":"bot","text":"Two"}"#)
        let answer = try item(#"{"kind":"answer","id":"a1","text":"Done"}"#)
        let report = try item(#"{"kind":"notice","id":"r1","icon":"report","text":"It failed."}"#)
        let single = try item(#"{"kind":"notice","id":"n3","icon":"bot","text":"Alone"}"#)
        let subagent = try item(#"{"kind":"input","id":"s1","author":"scout","mine":false,"authorKind":"subagent","conversation":"c1","text":"Report"}"#)

        XCTAssertTrue(ChatRows.isBotNotice(a))
        XCTAssertFalse(ChatRows.isBotNotice(report))
        XCTAssertEqual(
            ChatRows.rows([a, b, answer, report, single, subagent, a, b]).map(\.id),
            ["notices:n1", "item:a1", "item:r1", "item:n3", "reports:s1", "notices:n1"],
        )
        // One bot notice stays the quiet NoticeRow item it was.
        guard case .item(let one) = ChatRows.rows([single])[0] else { return XCTFail("Expected the single notice as an item") }
        XCTAssertEqual(one.id, "n3")
        // A subagent report breaks a bot-notice run and a bot notice breaks a report run.
        let rows = ChatRows.rows([a, b, subagent, a, b])
        XCTAssertEqual(rows.map(\.id), ["notices:n1", "reports:s1", "notices:n1"])
    }

    func testFoldedBotNoticesDrawAsOne44PointControl() throws {
        let n1 = try item(#"{"kind":"notice","id":"n1","icon":"bot","text":"One"}"#)
        let n2 = try item(#"{"kind":"notice","id":"n2","icon":"bot","text":"Two"}"#)
        let n3 = try item(#"{"kind":"notice","id":"n3","icon":"bot","text":"Three"}"#)
        guard let image = draw(BotNoticesRow(notices: [n1, n2, n3]), named: "bot-notices-folded") else { return }
        XCTAssertEqual(image.size.width, 358, accuracy: 1)
        XCTAssertEqual(image.size.height, 44, accuracy: 1, "three consecutive bot notices are one 44 pt control")
    }

    func testEveryJobStateDrawsItsBadgeAndRow() throws {
        let page = try decoded()
        let samples = [
            page.jobs[0], page.jobs[1], page.jobs[2], page.jobs[4], page.jobs[5],
        ]
        XCTAssertEqual(samples.map(\.state), [.working, .waiting, .sleeping, .done, .failed])
        for job in samples {
            XCTAssertNotNil(draw(BotJobBadge(state: job.state), named: "job-badge-\(job.state.rawValue)"))
            XCTAssertNotNil(
                draw(BotJobRow(job: job, botName: page.botName(job.bot)).padding(12), named: "job-row-\(job.state.rawValue)")
            )
        }
        // Every state words itself; waiting stands out and a failure reads as one.
        XCTAssertEqual(BotJob.State.allCases.map(\.word), ["Working", "Sleeping", "Waiting", "Done", "Failed"])
        XCTAssertEqual(BotJobBadge(state: .waiting).tint, .orange)
        XCTAssertEqual(BotJobBadge(state: .failed).tint, .red)
    }
}
