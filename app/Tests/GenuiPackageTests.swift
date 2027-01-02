import GenuiKit
import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// The app's wiring to GenuiKit: its `dsh-ui` fences come from MarkdownText, are read by the package, and draw in the
/// app's colours and face.
final class GenuiPackageTests: XCTestCase {
    func testMarkdownRoutesDshUiFencesToGenui() {
        let blocks = Block.parse("Hello\n\n```dsh-ui\n{\"items\":[]}\n```\n\n```swift\nlet x = 1\n```\n\n```dsh-ui>\n{\"items\":[]}\n```")
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[0], .paragraph("Hello"))
        XCTAssertEqual(blocks[1], .genui("{\"items\":[]}"))
        XCTAssertEqual(blocks[2], .code(CodeInfo(code: "let x = 1", language: "swift", open: false)))
        XCTAssertEqual(blocks[3], .genui("{\"items\":[]}"))
    }

    func testMarkdownKeepsAnOpenFenceAsGenui() {
        let blocks = Block.parse("```dsh-ui\n{\"items\":[{\"type\":\"text\",")
        XCTAssertEqual(blocks, [.genui("{\"items\":[{\"type\":\"text\",")])
    }

    func testPackageReadsABlockWithWave2Components() {
        let raw = #"{"items":[{"type":"divider","label":"Details"},{"type":"progress","value":72,"label":"Disk"},{"type":"steps","current":1,"steps":[{"title":"Build"},{"title":"Test"}]},{"type":"carousel"}]}"#
        guard case .spec(let spec) = GenuiFence.parse(raw) else { return XCTFail("Expected a spec") }
        XCTAssertEqual(spec.items.count, 4)
        guard case .divider(let divider) = spec.items[0].body else { return XCTFail("divider") }
        XCTAssertEqual(divider.label, "Details")
        guard case .progress(let progress) = spec.items[1].body else { return XCTFail("progress") }
        XCTAssertEqual(progress.value, 72)
        guard case .steps(let steps) = spec.items[2].body else { return XCTFail("steps") }
        XCTAssertEqual(steps.current, 1)
        guard case .unsupported(let type) = spec.items[3].body else { return XCTFail("placeholder") }
        XCTAssertEqual(type, "carousel")
    }

    @MainActor
    func testABlockDrawsInTheAppTheme() throws {
        let raw = """
        {"title":"Wired","items":[
          {"type":"hero","title":"A quiet month","value":"99.96%","delta":"+0.02%","spark":[1,2,3]},
          {"type":"progress","label":"Disk","value":72,"target":80,"valueLabel":"72%"},
          {"type":"timeline","items":[{"time":"09:12","title":"Alert"}]},
          {"type":"callout","tone":"info","content":"Drawn through GenuiKit"}
        ]}
        """
        let renderer = ImageRenderer(content: GenuiView(raw: raw, theme: .pim).frame(width: 390).padding(16))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
        let attachment = XCTAttachment(image: image)
        attachment.name = "GenuiKit in the app theme"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testMarkdownDrawsADshUiBlock() throws {
        let source = "Before\n\n```dsh-ui\n{\"items\":[{\"type\":\"steps\",\"current\":1,\"steps\":[{\"title\":\"Build\"},{\"title\":\"Test\"}]}]}\n```\n\nAfter"
        let renderer = ImageRenderer(content: MarkdownText(source).frame(width: 390).padding(16))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertGreaterThan(image.size.height, 0)
    }

    /// A block press lands as the person's own message: the web plugin's `[genui-action]` text, no files, steering into
    /// the run under way, and the press id as the request id so a retry is taken once.
    @MainActor
    func testSenderSendsAnActionAsThePersonMessage() async throws {
        let sender = SessionSender()
        let action = GenuiAction(name: "approve", payload: GenuiPayloadBuilder.button(label: "Approve"))
        let recorder = DeliveryRecorder()
        let outcome = await sender.handler(deliver: recorder.closure)(action)
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertEqual(recorder.calls.first?.text, "[genui-action] approve\nlabel: Approve")
        XCTAssertEqual(recorder.calls.first?.files.count, 0)
        XCTAssertEqual(recorder.calls.first?.requestId, action.id.uuidString)
        XCTAssertEqual(recorder.calls.first?.after, false)
        // The faint pending bubble stays until the transcript shows the message.
        XCTAssertEqual(sender.pending.map(\.id), [action.id.uuidString])
        XCTAssertEqual(sender.pending.first?.text, "[genui-action] approve\nlabel: Approve")
        sender.sawInputs(1)
        XCTAssertTrue(sender.pending.isEmpty)
    }

    /// The form payload is the plugin's own act text: answers and fields line by line, nested values flattened, then
    /// the counts.
    @MainActor
    func testSenderSendsTheSubmitGoldenVector() async {
        let sender = SessionSender()
        let payload = GenuiPayloadBuilder.submit(
            answers: [
                .init("size", .string("M")),
                .init("extras", .array([.string("Breakfast"), .string("Late checkout")])),
            ],
            fields: [
                .init("guest", .string("Ada Lovelace")),
                .init("notes", .string("line1\nline2")),
            ],
            total: 2,
            answered: 2
        )
        let action = GenuiAction(name: "book", payload: payload)
        let recorder = DeliveryRecorder()
        _ = await sender.act(action, deliver: recorder.closure)
        let expected = [
            "[genui-action] book",
            "answers.size: M",
            "answers.extras: [\"Breakfast\",\"Late checkout\"]",
            "fields.guest: Ada Lovelace",
            "fields.notes: \"line1\\nline2\"",
            "total: 2",
            "answered: 2",
        ].joined(separator: "\n")
        XCTAssertEqual(recorder.calls.first?.text, expected)
    }

    /// A failed send takes its bubble back and hands the block a short failure line; Retry hands the same action (same
    /// id) back, so the request id does not change.
    @MainActor
    func testSenderFailureAndRetryReuseThePressID() async {
        struct Offline: LocalizedError {
            var errorDescription: String? { "The network is offline." }
        }
        let sender = SessionSender()
        let action = GenuiAction(name: "submit", payload: GenuiPayloadBuilder.submit(answers: [.init("size", .string("M"))], total: 1, answered: 1))
        let recorder = DeliveryRecorder()
        recorder.failure = Offline()
        let failed = await sender.act(action, deliver: recorder.closure)
        XCTAssertEqual(failed, .failed("The network is offline."))
        XCTAssertTrue(sender.pending.isEmpty)
        recorder.failure = nil
        let retried = await sender.act(action, deliver: recorder.closure)
        XCTAssertEqual(retried, .sent)
        XCTAssertEqual(recorder.calls.map(\.requestId), [action.id.uuidString, action.id.uuidString])
        XCTAssertEqual(sender.pending.map(\.id), [action.id.uuidString])
    }

    /// Quick sends each keep their own place in the transcript: the first leaves when one input is there, the second
    /// only when the transcript has both.
    @MainActor
    func testPendingBubblesClearInOrder() async throws {
        let sender = SessionSender()
        let recorder = DeliveryRecorder()
        try await sender.send(text: "one", requestId: "a", after: false, deliver: recorder.closure)
        try await sender.send(text: "two", requestId: "b", after: false, deliver: recorder.closure)
        XCTAssertEqual(recorder.calls.map(\.text), ["one", "two"])
        XCTAssertEqual(sender.pending.map(\.id), ["a", "b"])
        XCTAssertEqual(sender.pending.map(\.after), [0, 1])
        sender.sawInputs(1)
        XCTAssertEqual(sender.pending.map(\.id), ["b"])
        sender.sawInputs(2)
        XCTAssertTrue(sender.pending.isEmpty)
    }

    /// A workspace file link is honest about Pim having no file viewer: its press says so; an invalid target does
    /// nothing.
    @MainActor
    func testFileLinkSaysItCannotOpen() {
        let links = GenuiLinks()
        links.open(.file(path: "src/app.ts", line: 12))
        XCTAssertEqual(links.unopened, "src/app.ts")
        links.unopened = nil
        links.open(.invalid)
        XCTAssertNil(links.unopened)
    }

    @MainActor
    func testInteractionBlockDrawsInTheAppTheme() throws {
        let raw = """
        {"items":[
          {"type":"text","content":"Pick one"},
          {"type":"choices","prompt":"Which?","items":[{"label":"A"},{"label":"B"}],"submit":"Use this","action":"choose"},
          {"type":"row","items":[{"type":"button","label":"Approve","action":"approve"},{"type":"button","label":"Reject","tone":"ghost","action":"reject"}]},
          {"type":"input","id":"guest","label":"Guest","value":"Ada"}
        ]}
        """
        let renderer = ImageRenderer(content: GenuiView(raw: raw, theme: .pim, itemID: "item-1", fenceIndex: 0).frame(width: 390).padding(16))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Interaction block in the app theme"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Records what a sender hands its delivery closure, so a test can read the message, files, request id and flag.
@MainActor
private final class DeliveryRecorder {
    struct Call {
        let text: String
        let files: [Attachment]
        let requestId: String
        let after: Bool
    }

    var calls: [Call] = []
    var failure: Error?

    var closure: @MainActor @Sendable (String, [Attachment], String, Bool) async throws -> Void {
        { [weak self] text, files, requestId, after in
            guard let self else { return }
            calls.append(Call(text: text, files: files, requestId: requestId, after: after))
            if let failure { throw failure }
        }
    }
}
