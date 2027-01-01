import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// A rich answer, a user's quoted reply and a document draw through SwiftUI's rasteriser without a trap.
final class MarkdownRenderTests: XCTestCase {
    @MainActor
    private func draw(_ view: some View, file: StaticString = #filePath, line: UInt = #line) {
        let renderer = ImageRenderer(content: view.frame(width: 390).padding(16))
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            XCTFail("Nothing was drawn", file: file, line: line)
            return
        }
        XCTAssertGreaterThan(image.size.width, 0, file: file, line: line)
        XCTAssertGreaterThan(image.size.height, 0, file: file, line: line)
    }

    @MainActor
    func testRichAnswerDraws() {
        let markdown = """
        # Heading

        A paragraph with **bold**, *italic*, ~~gone~~, code, [web](https://example.com), [local](docs/a.md), \
        ![alt](https://example.com/a.png), <kbd>Cmd</kbd>, H<sub>2</sub>O and x<sup>2</sup>.

        > one
        > two
        >
        > - [ ] task
        > - [x] done
        >
        > > nested quote
        >
        > ~~~swift
        > let x = 1
        > ~~~

        - item
          - nested
            continuation

        3. three
        4. four

        | A | B | C |
        |:--|:--:|--:|
        | 1 | 2 | 3 |
        | - | - | - |

        ~~~swift
        let x = 1
        ~~~

        <details><summary>More</summary>

        Inside **details** with <mark>mark</mark> and <small>small</small>.

        </details>

        ---

        Title
        =====
        """
        draw(MarkdownText(markdown))
    }

    @MainActor
    func testUserQuoteAndDocumentDraw() {
        draw(UserBubbleText(text: "hello\n> quoted line\n> second line\nmy reply"))
        draw(MarkdownText("- [ ] open step\n- [x] done\n\nIntro\n\n> a quote", onStep: { _, _ in }))
    }
}
