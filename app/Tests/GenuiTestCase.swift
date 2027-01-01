import XCTest
@testable import Roam

/// Shared helpers: fixtures are the genui plugin's own component examples (`components.ts`), kept as JSON files.
class GenuiTestCase: XCTestCase {
    /// A fixture's text, from the test bundle.
    func fixture(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let bundle = Bundle(for: GenuiTestCase.self)
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json"), "Missing fixture \(name).json", file: file, line: line)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// A block read as a spec, failing the test when the app would not draw it.
    func decode(_ raw: String, settled: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws -> GenuiSpec {
        guard case .spec(let spec) = GenuiFence.parse(raw, settled: settled) else {
            XCTFail("Not a spec: \(GenuiFence.parse(raw, settled: settled))", file: file, line: line)
            throw GenuiFailure(message: "not a spec")
        }
        return spec
    }

    func decode(fixture name: String, file: StaticString = #filePath, line: UInt = #line) throws -> GenuiSpec {
        try decode(try fixture(name), file: file, line: line)
    }
}
