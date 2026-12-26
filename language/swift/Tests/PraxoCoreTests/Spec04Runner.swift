import Foundation
@testable import PraxoCore
#if !PRAXO_NO_XCTEST
import XCTest
#endif

enum Spec04Suites {
    static func runAll() throws -> String {
        let governance = try governance04Tests()
        let config = try configuration04Tests()
        let lifecycle = try lifecycle04Tests()
        let mcp = try mcp04Tests()
        let traces = try delegation04Tests()
        let agent = try delegationAgent04Tests()
        let summary = "SPEC04-SWIFT-PASS governance=\(governance) " +
            "manifest=\(config.manifest) scenarios=\(config.scenarios) " +
            "traces=\(traces) realAgent=\(agent) concurrency=1 MCP=\(mcp)"
        print(summary)
        print("config lifecycle/strictness tests=\(lifecycle)")
        print("legacy-isolation=1")
        print("token=spec04-swift-all-suites-passed")
        return summary
    }
}

#if !PRAXO_NO_XCTEST
final class Spec04XCTests: XCTestCase {
    func testSpec04Fixtures() throws {
        try fixtureInventory04()
    }

    func testSpec04Governance() throws {
        _ = try governance04Tests()
    }

    func testSpec04Configuration() throws {
        let result = try configuration04Tests()
        XCTAssertEqual(result.manifest, 40)
        XCTAssertEqual(result.scenarios, 8)
    }

    func testSpec04Lifecycle() throws {
        XCTAssertEqual(try lifecycle04Tests(), 8)
    }

    func testSpec04Mcp() throws {
        XCTAssertEqual(try mcp04Tests(), 10)
    }

    func testSpec04Delegation() throws {
        XCTAssertEqual(try delegation04Tests(), 17)
    }

    func testSpec04DelegationAgent() throws {
        XCTAssertGreaterThan(try delegationAgent04Tests(), 0)
    }
}
#endif
