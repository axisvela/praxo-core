import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif
import XCTest
@testable import PraxoCore

private func isBooleanNumber(_ number: NSNumber) -> Bool {
#if canImport(CoreFoundation)
    return CFGetTypeID(number) == CFBooleanGetTypeID()
#else
    return String(cString: number.objCType) == "c"
#endif
}

private final class BooleanArgumentPolicy: PolicyHook {
    var toolCalls = 0

    func authorize(_ action: Action) -> Decision {
        guard action.kind == "tool.invoke" else { return Decision(allowed: true) }
        toolCalls += 1
        let values = action.arguments?["values"] as? [Any]
        let number = values?.first as? NSNumber
        return Decision(allowed: number.map(isBooleanNumber) ?? false)
    }
}

private struct BooleanArgumentModel: Model {
    func generate(_ request: Request) throws -> Response {
        if request.messages.last?.role == Roles.tool {
            return Response(message: Message.assistant("done"))
        }
        return Response(message: Message.assistant("", toolCalls: [
            ToolCall(id: "1", name: "write", arguments: ["values": [true]])
        ]))
    }
}

final class JsonEqualityTests: XCTestCase {
    func testStringifyRejectsUnsupportedValuesWithoutException() throws {
        for value: Any in [Date(), ["nested": Date()], [Double.infinity]] {
            XCTAssertThrowsError(try Json.stringify(value)) { error in
                XCTAssertTrue(error is JsonError)
            }
        }
        for text in ["null", "true", "1", "\"text\"", "[]", "{}"] {
            XCTAssertEqual(try Json.stringify(Json.parse(text)), text)
        }
    }

    func testBooleanAndNumberScalarsAreDistinct() throws {
        for (boolean, number) in [("true", "1"), ("false", "0")] {
            let booleanValue = try Json.parse(boolean)
            let numberValue = try Json.parse(number)
            XCTAssertFalse(Json.equals(booleanValue, numberValue))
            XCTAssertFalse(Json.equals(numberValue, booleanValue))
            XCTAssertTrue(Json.equals(booleanValue, try Json.parse(boolean)))
            XCTAssertTrue(Json.equals(numberValue, try Json.parse(number + ".0")))
        }
        XCTAssertFalse(Json.equals(true, 1))
        XCTAssertFalse(Json.equals(false, 0))
        XCTAssertTrue(Json.equals(true, try Json.parse("true")))
    }

    func testNestedBooleansAndNumbersAreDistinct() throws {
        let boolean = try Json.parse("{\"values\":[{\"flag\":true},false]}")
        let number = try Json.parse("{\"values\":[{\"flag\":1},0]}")
        XCTAssertFalse(Json.equals(boolean, number))
        XCTAssertFalse(Json.equals(number, boolean))
        XCTAssertTrue(Json.equals(boolean, try Json.parse("{\"values\":[{\"flag\":true},false]}")))
    }

    func testFinalNumericReplacementIsDeniedWithoutEffects() throws {
        for edit in [false, true] {
            for changed in [false, true] {
                var effects = 0
                let policy = BooleanArgumentPolicy()
                let registry = ToolRegistry()
                registry.register(FuncTool("write", "write") { _ in
                    effects += 1
                    return "written"
                })
                let options = AgentOptions(BooleanArgumentModel())
                options.tools = registry
                options.policy = policy
                options.allowedTools = ["write"]
                let replacement: [String: Any] = ["values": [changed ? (1 as Any) : (true as Any)]]
                if edit {
                    options.interruptOn = ["write"]
                    options.onInterruptDecision = { _ in
                        InterruptDecision(action: INTERRUPT_EDIT, arguments: replacement)
                    }
                } else {
                    options.middleware = [ToolMiddleware(beforeTool: { _, _, call in
                        var updated = call
                        updated.arguments = replacement
                        return updated
                    })]
                }
                let agent = try Agent(options)
                if changed {
                    XCTAssertThrowsError(try agent.run(Session(id: "deny"), "write")) { error in
                        XCTAssertEqual((error as? PraxoError)?.code, "AGENT_POLICY_DENIED")
                    }
                    XCTAssertEqual(effects, 0)
                    XCTAssertEqual(policy.toolCalls, 2)
                } else {
                    XCTAssertEqual(try agent.run(Session(id: "allow"), "write").output, "done")
                    XCTAssertEqual(effects, 1)
                    XCTAssertEqual(policy.toolCalls, 1)
                }
            }
        }
    }
}
