import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// Subagent reports: consecutive reports fold into one row keyed by the first report, in order, and the folded row is
/// one 44 pt control at standard text size.
@MainActor
final class SubagentReportTests: XCTestCase {
    private func item(_ json: String) throws -> Item {
        try JSONDecoder().decode(Item.self, from: Data(json.utf8))
    }

    private func report(
        _ id: String,
        author: String = "scout",
        outcome: String? = "answered",
        missingTarget: Bool = false,
        text: String = "Report"
    ) throws -> Item {
        let conversation: String? = missingTarget ? nil : "c-\(id)"
        var fields = [
            #""kind":"input""#,
            #""id":"\#(id)""#,
            #""author":"\#(author)""#,
            #""mine":false"#,
            #""authorKind":"subagent""#,
            #""text":"\#(text)""#,
        ]
        if let outcome { fields.append(#""outcome":"\#(outcome)""#) }
        if let conversation { fields.append(#""conversation":"\#(conversation)""#) }
        return try item("{" + fields.joined(separator: ",") + "}")
    }

    private func makeModel() -> (SessionsModel, Cache) {
        let account = Account(origin: URL(string: "http://127.0.0.1:9")!, token: "test-token")
        let cache = Cache(account: account)
        return (SessionsModel(client: PiClient(account: account)), cache)
    }

    @MainActor
    @discardableResult
    private func draw(_ view: some View, named name: String? = nil, file: StaticString = #filePath, line: UInt = #line) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            XCTFail("Nothing was drawn", file: file, line: line)
            return nil
        }
        if let name {
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return image
    }

    func testThreeConsecutiveReportsFoldIntoOneRowKeyedByFirstReport() throws {
        let a = try report("r1", outcome: "failed")
        let b = try report("r2", outcome: "answered")
        let c = try report("r3", outcome: "answered")
        let rows = SubagentReports.rows([a, b, c])

        XCTAssertEqual(rows.count, 1)
        guard case .reports(let folded) = rows[0] else { return XCTFail("Expected one folded report row") }
        XCTAssertEqual(folded.map(\.id), ["r1", "r2", "r3"], "reports stay in order")
        XCTAssertEqual(rows[0].id, "reports:r1", "the run is keyed by its first report")
        XCTAssertTrue(rows[0].isReport)
        XCTAssertEqual(folded.subagentReportSummary, "3 subagent reports · 1 failed")

        let d = try report("r4", outcome: "stopped")
        let more = SubagentReports.rows([a, b, c, d])
        XCTAssertEqual(more.count, 1)
        XCTAssertEqual(more[0].id, rows[0].id, "a report arriving later keeps the run's identity")
        guard case .reports(let all) = more[0] else { return XCTFail("Expected one folded report row") }
        XCTAssertEqual(all.map(\.id), ["r1", "r2", "r3", "r4"])
        XCTAssertEqual(all.subagentReportSummary, "4 subagent reports · 1 failed · 1 stopped")
    }

    func testOtherItemsBreakRunsAndKeepTheirOrder() throws {
        let a = try report("r1")
        let b = try report("r2", outcome: "failed")
        let answer = try item(#"{"kind":"answer","id":"a1","text":"Done"}"#)
        let c = try report("r3", outcome: "stopped")
        let mine = try item(#"{"kind":"input","id":"u1","author":"Goku","mine":true,"authorKind":"person","text":"Hi"}"#)
        let other = try item(#"{"kind":"input","id":"g1","author":"Chief","mine":false,"authorKind":"agent","session":"s2","text":"From another session"}"#)
        let sibling = try item(#"{"kind":"input","id":"s1","author":"sibling","mine":false,"authorKind":"conversation","conversation":"c9","text":"From a sibling"}"#)

        let rows = SubagentReports.rows([a, b, answer, c, mine, other, sibling])
        XCTAssertEqual(rows.map(\.id), [
            "reports:r1",
            "item:a1",
            "reports:r3",
            "item:u1",
            "item:g1",
            "item:s1",
        ])
        guard case .reports(let first) = rows[0] else { return XCTFail("Expected the first two reports folded") }
        XCTAssertEqual(first.map(\.id), ["r1", "r2"])
        guard case .reports(let second) = rows[2] else { return XCTFail("Expected only the report after the answer") }
        XCTAssertEqual(second.map(\.id), ["r3"])

        // Another session's agent and a sibling conversation are not reports; they break a run.
        XCTAssertEqual(SubagentReports.rows([a, other, b]).count, 3)
        XCTAssertEqual(SubagentReports.rows([a, sibling, b]).count, 3)
    }

    func testMissingTargetsAndRepeatedAgentsStayReadableAndDistinct() throws {
        let a = try report("r1", author: "scout", outcome: "answered", missingTarget: true)
        let b = try report("r2", author: "scout", outcome: "stopped", missingTarget: true)
        XCTAssertTrue(SubagentReports.isReport(a), "a report with no conversation left still belongs to a run")
        XCTAssertTrue(SubagentReports.isReport(b))

        let rows = SubagentReports.rows([a, b])
        guard case .reports(let folded) = rows[0] else { return XCTFail("Expected the two reports folded") }
        XCTAssertEqual(folded.map(\.id), ["r1", "r2"], "repeated reports from one agent stay distinct")
        XCTAssertEqual(folded.subagentReportSummary, "2 subagent reports · 1 stopped")
    }

    func testOnlySubagentInputsFromOthersAreReports() throws {
        let input = try report("r1")
        let missingTarget = try report("r2", missingTarget: true)
        let mine = try item(#"{"kind":"input","id":"m1","author":"scout","mine":true,"authorKind":"subagent","conversation":"c1","text":"Mine"}"#)
        let agent = try item(#"{"kind":"input","id":"g1","author":"Chief","mine":false,"authorKind":"agent","session":"s2","text":"Agent"}"#)
        let conversation = try item(#"{"kind":"input","id":"s1","author":"sib","mine":false,"authorKind":"conversation","conversation":"c9","text":"Sibling"}"#)
        let plugin = try item(#"{"kind":"input","id":"p1","author":"bot","mine":false,"authorKind":"subagent","plugin":true,"text":"Plugin"}"#)
        let person = try item(#"{"kind":"input","id":"u1","author":"Goku","mine":false,"authorKind":"person","text":"Person"}"#)
        let answer = try item(#"{"kind":"answer","id":"a1","text":"Answered"}"#)

        XCTAssertTrue(SubagentReports.isReport(input))
        XCTAssertTrue(SubagentReports.isReport(missingTarget))
        for other in [mine, agent, conversation, plugin, person, answer] {
            XCTAssertFalse(SubagentReports.isReport(other), "not a subagent report: \(other.id)")
        }
    }

    func testSummaryWritesCountsAndOutcomesInWords() throws {
        let answered = try report("r1", outcome: "answered")
        let failed = try report("r2", outcome: "failed")
        let stopped = try report("r3", outcome: "stopped")
        let unknown = try report("r4", outcome: nil)

        XCTAssertEqual([answered, failed, answered].subagentReportSummary, "3 subagent reports · 1 failed")
        XCTAssertEqual([answered, answered].subagentReportSummary, "2 subagent reports")
        XCTAssertEqual([failed, failed].subagentReportSummary, "2 subagent reports · 2 failed")
        XCTAssertEqual([failed, stopped, unknown].subagentReportSummary, "3 subagent reports · 1 failed · 1 stopped")
        XCTAssertEqual([unknown].subagentReportSummary, "1 subagent report")
    }

    func testCollapsedReportRowsAreOne44PointControl() throws {
        let (model, cache) = makeModel()
        defer { cache.clear() }
        let a = try report("r1", outcome: "failed")
        let b = try report("r2", outcome: "answered")
        let c = try report("r3", outcome: "answered")

        let folded = SubagentReportsRow(reports: [a, b, c], session: "s1")
            .environment(model)
            .frame(width: 358)
        guard let foldedImage = draw(folded, named: "subagent-reports-folded") else { return }
        XCTAssertEqual(foldedImage.size.width, 358, accuracy: 1)
        XCTAssertEqual(foldedImage.size.height, 44, accuracy: 1, "three consecutive reports are one 44 pt control")

        let single = SubagentReportsRow(reports: [a], session: "s1")
            .environment(model)
            .frame(width: 358)
        guard let singleImage = draw(single, named: "subagent-report-single") else { return }
        XCTAssertEqual(singleImage.size.height, 44, accuracy: 1, "one report is one 44 pt control")

        // The folded title may wrap at large text sizes (or a narrow width) instead of keeping a fixed height.
        let narrow = SubagentReportsRow(reports: [a, b, c], session: "s1")
            .environment(model)
            .frame(width: 100)
        guard let narrowImage = draw(narrow, named: "subagent-reports-folded-narrow") else { return }
        XCTAssertGreaterThan(narrowImage.size.height, 44, "the row grows taller rather than clipping")
    }
}
