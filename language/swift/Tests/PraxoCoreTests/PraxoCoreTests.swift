import XCTest
@testable import PraxoCore

final class PraxoCoreTests: XCTestCase {
    func testToolCallJson() throws {
        let call = ToolCallParser.parse("{\"name\":\"echo\",\"input\":{\"text\":\"hi\"}}")
        XCTAssertNotNil(call)
        XCTAssertEqual(call?.name, "echo")
        XCTAssertEqual(call?.input["text"] as? String, "hi")
    }

    func testToolCallStrip() {
        let text = ToolCallParser.stripMarkup(
            "hello<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>world"
        )
        XCTAssertEqual(text, "helloworld")
    }

    func testJsonSchemaRequired() {
        let schema = try? Json.parse(
            "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"}},\"required\":[\"name\"]}"
        )
        let errors = JsonSchema.validate(schema, [String: Any]())
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.path, "$.name")
    }

    func testJsonSchemaSubsetParity() {
        let untyped = try? Json.parse(
            "{\"enum\":[\"a\",null,{\"x\":1},[1]]}"
        )
        XCTAssertEqual(JsonSchema.validate(untyped, "a").count, 0)
        XCTAssertEqual(JsonSchema.validate(untyped, NSNull()).count, 0)
        XCTAssertEqual(JsonSchema.validate(untyped, try? Json.parse("{\"x\":1.0}")).count, 0)
        XCTAssertEqual(JsonSchema.validate(untyped, try? Json.parse("[1.0]")).count, 0)
        XCTAssertEqual(JsonSchema.validate(untyped, "b").count, 1)
        XCTAssertEqual(JsonSchema.validate(try? Json.parse("{\"enum\":[]}"), "b").count, 0)
        XCTAssertEqual(JsonSchema.validate(
            try? Json.parse("{\"type\":\"number\",\"enum\":[1]}"), 1.0
        ).count, 0)
        XCTAssertEqual(JsonSchema.validate(
            try? Json.parse("{\"type\":\"number\",\"enum\":[1]}"), true
        ).count, 1)
        XCTAssertEqual(JsonSchema.validate(
            try? Json.parse("{\"type\":\"number\",\"enum\":[1]}"), "1"
        ).count, 1)
        XCTAssertEqual(JsonSchema.validate(
            try? Json.parse("{\"type\":\"number\",\"minimum\":1.5}"), 1
        ).count, 1)
        XCTAssertEqual(JsonSchema.validate(
            try? Json.parse("{\"type\":\"number\",\"minimum\":true}"), 0
        ).count, 1)
    }

    func testPluginManifest() throws {
        let manifest = try Plugin.parseManifest(
            "{\"schemaVersion\":1,\"id\":\"com.example.echo\",\"version\":\"1.0.0\",\"kind\":\"tool.provider.v1\",\"entrypoint\":{\"type\":\"process\",\"command\":\"echo\"},\"protocol\":\"jsonrpc-2\",\"capabilities\":[],\"permissions\":{},\"limits\":{},\"health\":{},\"isolation\":\"process\"}"
        )
        XCTAssertEqual(manifest.id, "com.example.echo")
    }
}
