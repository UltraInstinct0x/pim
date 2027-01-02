import XCTest
@testable import Roam

/// Subagent archive: what the plugin's agent list carries (the new shape and an older plugin's), which subagents
/// count as finished (what Archive all takes), and the route addresses the client builds for the archive routes.
final class AgentArchiveTests: XCTestCase {
    private func list(_ json: String) throws -> AgentList {
        try JSONDecoder().decode(AgentList.self, from: Data(json.utf8))
    }

    func testAgentListCarriesActiveAndArchivedSubagents() throws {
        let raw = """
        {"agents":[{"id":"2","name":"scout","state":"idle","doing":null,"touchedAt":1700000000000}],
         "archived":[{"id":"3","name":"old","state":"stopped","doing":null,"touchedAt":1699999999000},
                     {"id":"4","name":"brief","state":"failed","doing":null,"touchedAt":1699999998000}],
         "canArchive":true}
        """
        let parsed = try list(raw)
        XCTAssertEqual(parsed.agents.map(\.name), ["scout"])
        XCTAssertEqual(parsed.archivedAgents.map(\.name), ["old", "brief"])
        XCTAssertTrue(parsed.canArchiveAgents)
        XCTAssertEqual(parsed.finished.map(\.name), ["scout"])
    }

    func testOlderPluginSendsNoArchiveAndOffersNoArchiveActions() throws {
        let raw = #"{"agents":[{"id":"2","name":"scout","state":"idle","doing":null,"touchedAt":1700000000000}]}"#
        let parsed = try list(raw)
        XCTAssertEqual(parsed.agents.map(\.name), ["scout"])
        XCTAssertTrue(parsed.archivedAgents.isEmpty)
        XCTAssertFalse(parsed.canArchiveAgents)
        // Nothing is hidden behind an Archived fold, and no route is called.
        XCTAssertTrue(AgentList().agents.isEmpty)
    }

    func testFinishedIsWhatArchiveAllTakes() {
        func agent(_ state: Agent.State, touchedAt: Double = 1_700_000_000_000) -> Agent {
            Agent(id: "2", name: "s", state: state, doing: nil, touchedAt: touchedAt)
        }
        XCTAssertFalse(agent(.working).isFinished)
        XCTAssertTrue(agent(.failed).isFinished)
        XCTAssertTrue(agent(.stopped).isFinished)
        XCTAssertTrue(agent(.idle).isFinished, "idle after activity is done")
        XCTAssertFalse(agent(.idle, touchedAt: 0).isFinished, "idle with no activity yet is still starting")
    }

    func testFinishedLeavesOutArchivedAndWorkingOnes() throws {
        let raw = """
        {"agents":[{"id":"2","name":"busy","state":"working","doing":{"tools":["bash"],"since":1},"touchedAt":1700000000000},
                   {"id":"3","name":"done","state":"idle","doing":null,"touchedAt":1700000000000},
                   {"id":"4","name":"broke","state":"failed","doing":null,"touchedAt":1700000000000}],
         "archived":[{"id":"5","name":"old","state":"stopped","doing":null,"touchedAt":1700000000000}],
         "canArchive":true}
        """
        let parsed = try list(raw)
        XCTAssertEqual(parsed.finished.map(\.name), ["done", "broke"])
        XCTAssertEqual(parsed.archivedAgents.map(\.name), ["old"])
    }

    func testArchiveRoutesAreAddressedUnderThePlugin() {
        let origin = URL(string: "http://127.0.0.1:9")!
        XCTAssertEqual(
            PiClient.route(origin: origin, path: "sessions/s1/agents/2/archive")?.absoluteString,
            "http://127.0.0.1:9/x/khosla.ios/sessions/s1/agents/2/archive"
        )
        XCTAssertEqual(
            PiClient.route(origin: origin, path: "sessions/s1/agents/archive-all")?.absoluteString,
            "http://127.0.0.1:9/x/khosla.ios/sessions/s1/agents/archive-all"
        )
        // A conversation id that is not one path part never builds an address.
        XCTAssertNil(PiClient.route(origin: origin, path: "sessions/s1/agents/../archive"))
        XCTAssertNil(PiClient.route(origin: origin, path: "sessions/s1/agents/a/b/archive"))
    }
}
