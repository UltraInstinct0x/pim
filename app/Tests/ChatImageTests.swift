import SwiftUI
import UIKit
import XCTest
@testable import Roam

/// Chat pictures: a shared flight cancelled by another picture's access denial is a retryable failure for a view that
/// still stands (never a silent spinner on an id that doesn't reload), an answer with only pictures hides Copy and
/// Quote, and the tiles and fallback draw.
@MainActor
final class ChatImageTests: XCTestCase {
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

    func testCancelledFlightIsRetryableUnlessTheViewItselfWasCancelled() {
        // A tile whose own task is cancelled (it scrolled away) shows nothing and keeps its state for next appear.
        XCTAssertNil(chatImageFailure(of: CancellationError(), taskCancelled: true))
        XCTAssertNil(chatImageFailure(of: ImageLoadError.missing, taskCancelled: true))
        // The shared flight was cancelled by another picture's denial (or a sign-out): the tile still stands, so it
        // shows the retryable fallback instead of staying on its spinner.
        XCTAssertEqual(chatImageFailure(of: CancellationError(), taskCancelled: false), .retryable("Couldn’t load this picture."))
        // A denial or a missing picture is its own fallback.
        XCTAssertEqual(chatImageFailure(of: ImageLoadError.denied, taskCancelled: false), .denied)
        XCTAssertEqual(chatImageFailure(of: ImageLoadError.missing, taskCancelled: false), .missing)
        XCTAssertEqual(chatImageFailure(of: ImageLoadError.unsupported("no"), taskCancelled: false), .unsupported("no"))
        XCTAssertEqual(chatImageFailure(of: PiError.signedOut, taskCancelled: false), .denied)
        let other = chatImageFailure(of: URLError(.notConnectedToInternet), taskCancelled: false)
        guard case .retryable = other else {
            XCTFail("an unexpected error is retryable, got \(String(describing: other))")
            return
        }
    }

    func testAnswerFootHidesCopyAndQuoteWithoutWords() {
        XCTAssertFalse(AnswerFoot.hasWords(""))
        XCTAssertFalse(AnswerFoot.hasWords("  \n "))
        XCTAssertTrue(AnswerFoot.hasWords("Here it is"))
        let (model, cache) = makeModel()
        defer { cache.clear() }
        let at = 1_700_000_000_000.0
        let withWords = draw(AnswerFoot(text: "An answer", at: at, draftKey: "s1", source: "Pi · 14:05").environment(model).padding(16))
        let pictureOnly = draw(AnswerFoot(text: "", at: at, draftKey: "s1", source: "Pi · 14:05").environment(model).padding(16))
        // Copy and Quote are two 32 pt buttons: an image-only answer keeps its time without them.
        XCTAssertNotNil(withWords)
        XCTAssertNotNil(pictureOnly)
        XCTAssertGreaterThan(withWords?.size.width ?? 0, (pictureOnly?.size.width ?? 0) + 50)
        // An answer with neither words nor a time draws nothing to fail on.
        let empty = ImageRenderer(content: AnswerFoot(text: "", draftKey: "s1").environment(model).padding(16))
        empty.scale = 2
        XCTAssertTrue(empty.uiImage == nil || (empty.uiImage?.size.height ?? 0) < (pictureOnly?.size.height ?? 0))
    }

    func testTilesFallbackAndGridDraw() {
        let (model, cache) = makeModel()
        defer { cache.clear() }
        let picture = TranscriptImage(
            id: "e-10-0-2", mime: "image/png", width: 12, height: 8, name: "two.png",
            source: .entry(entry: 10, message: 0, part: 2)
        )
        draw(ChatImageFallback(error: .retryable("x")) {}.frame(width: 280, height: 160).environment(model), named: "image-fallback")
        draw(ChatImageGrid(images: [picture], session: "s1").environment(model), named: "image-grid-one")
        let many = (1...5).map { index in
            TranscriptImage(id: "e-10-0-\(index)", mime: "image/png", source: .entry(entry: 10, message: 0, part: index))
        }
        draw(ChatImageGrid(images: many, session: "s1").frame(width: 320).environment(model), named: "image-grid-five")
    }
}
