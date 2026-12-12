import XCTest
@testable import PraxoCore

final class PortableConfigTests: XCTestCase {
    private let valid = #"{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}"#

    private let extensionConfig = #"{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}"#

    private func acceptsDemo(_ identifier: String) -> Bool {
        identifier == "acme.demo.v1"
    }

    private func expect(
        _ text: String,
        _ status: PortableConfig.Status,
        _ code: String,
        known: PortableConfig.Known? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let (gotStatus, report) = PortableConfig.validate(text, known: known)
        XCTAssertEqual(gotStatus, status, report.code, file: file, line: line)
        XCTAssertEqual(report.code, code, file: file, line: line)
    }

    func testValidLoad() {
        let (status, config, report) = PortableConfig.load(valid)
        XCTAssertEqual(status, .ok, report.code)
        XCTAssertEqual(config.modelId, "openai:gpt-5")
        XCTAssertEqual(config.logLevel, "info")
        XCTAssertEqual(config.profileMode, "react")
        XCTAssertTrue(PortableConfig.allowsTool(config, "catalog.lookup"))
        XCTAssertFalse(PortableConfig.allowsTool(config, "catalog.delete"))
    }

    func testExtensionKnown() {
        let (status, report) = PortableConfig.validate(extensionConfig, known: acceptsDemo)
        XCTAssertEqual(status, .ok, report.code)
        expect(extensionConfig, .invalidSemantics, "INVALID_SEMANTICS")
    }

    func testInvalidCases() {
        expect(#"{"localId":"a"}x"#, .invalidJson, "INVALID_JSON")
        expect(
            #"{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}"#,
            .invalidJson,
            "INVALID_JSON"
        )
        expect(
            #"{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}"#,
            .invalidSchema,
            "INVALID_SCHEMA"
        )
        expect(
            #"{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}"#,
            .invalidSchema,
            "INVALID_SCHEMA"
        )
        expect(
            #"{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}"#,
            .invalidSchema,
            "INVALID_SCHEMA"
        )
        expect(
            #"{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}"#,
            .invalidSemantics,
            "INVALID_SEMANTICS"
        )
        expect(
            #"{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}"#,
            .invalidSchema,
            "INVALID_SCHEMA",
            known: acceptsDemo
        )
    }
}
