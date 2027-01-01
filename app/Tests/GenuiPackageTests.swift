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
        let raw = #"{"items":[{"type":"divider","label":"Details"},{"type":"progress","value":72,"label":"Disk"},{"type":"steps","current":1,"steps":[{"title":"Build"},{"title":"Test"}]},{"type":"chart","data":[]}]}"#
        guard case .spec(let spec) = GenuiFence.parse(raw) else { return XCTFail("Expected a spec") }
        XCTAssertEqual(spec.items.count, 4)
        guard case .divider(let divider) = spec.items[0].body else { return XCTFail("divider") }
        XCTAssertEqual(divider.label, "Details")
        guard case .progress(let progress) = spec.items[1].body else { return XCTFail("progress") }
        XCTAssertEqual(progress.value, 72)
        guard case .steps(let steps) = spec.items[2].body else { return XCTFail("steps") }
        XCTAssertEqual(steps.current, 1)
        guard case .unsupported(let type) = spec.items[3].body else { return XCTFail("placeholder") }
        XCTAssertEqual(type, "chart")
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
}
