import XCTest
@testable import PraxoCore

final class KelivelaTests: XCTestCase {
    final class FakeTransport: ProviderTransport {
        var requests: [ProviderHTTPRequest] = []
        var files: [String: String] = [:]
        var closed = false
        var denied = false
        var failOperation = false

        func send(_ request: ProviderHTTPRequest) throws -> ProviderHTTPResponse {
            requests.append(request)
            let url = request.url
            if denied {
                return ProviderHTTPResponse(
                    statusCode: 403,
                    body: "{\"error\":{\"code\":\"PERMISSION_DENIED\",\"message\":\"denied\"}}")
            }
            if request.method == "POST" && url.hasSuffix("/sandboxes") {
                return ProviderHTTPResponse(
                    statusCode: 201,
                    body: "{\"id\":\"sbx-1\",\"state\":\"creating\"}")
            }
            if request.method == "GET" && url.hasSuffix("/sandboxes/sbx-1") {
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: closed
                        ? "{\"id\":\"sbx-1\",\"state\":\"closed\"}"
                        : "{\"id\":\"sbx-1\",\"state\":\"ready\"}")
            }
            if request.method == "POST" && url.hasSuffix("/sandboxes/sbx-3/attach") {
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: "{\"id\":\"sbx-3\",\"state\":\"ready\"}")
            }
            if request.method == "PUT" && url.hasSuffix("/files?path=notes.txt") {
                let payload = try Json.parse(request.body) as? [String: Any]
                files["notes.txt"] = payload?["contentBase64"] as? String
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: "{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"size\":5,\"version\":\"1\"}")
            }
            if request.method == "GET" && url.hasSuffix("/files?path=notes.txt") {
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: "{\"path\":\"notes.txt\",\"contentBase64\":\"\(files["notes.txt"] ?? "")\"}")
            }
            if request.method == "GET" && url.hasSuffix("/entries?path=") {
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: "{\"entries\":[{\"path\":\"notes.txt\",\"name\":\"notes.txt\",\"size\":5,\"isDir\":false}]}")
            }
            if request.method == "DELETE" && url.hasSuffix("/files?path=notes.txt") {
                files.removeValue(forKey: "notes.txt")
                return ProviderHTTPResponse(statusCode: 204, body: "")
            }
            if request.method == "POST" && url.hasSuffix("/operations") {
                return ProviderHTTPResponse(
                    statusCode: 201,
                    body: "{\"id\":\"op-1\",\"state\":\"queued\"}")
            }
            if request.method == "GET" && url.hasSuffix("/operations/op-1") {
                if failOperation {
                    return ProviderHTTPResponse(
                        statusCode: 200,
                        body: "{\"id\":\"op-1\",\"state\":\"failed\",\"error\":{\"code\":\"UNAVAILABLE\"}}")
                }
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: "{\"id\":\"op-1\",\"state\":\"succeeded\",\"exitCode\":0,\"stdout\":\"ok\",\"stderr\":\"\"}")
            }
            if request.method == "POST" && url.hasSuffix("/close") {
                closed = true
                return ProviderHTTPResponse(
                    statusCode: 200,
                    body: "{\"id\":\"sbx-1\",\"state\":\"closing\"}")
            }
            throw PraxoError("TEST", "unexpected \(request.method) \(url)")
        }
    }

    private func config(_ transport: FakeTransport,
                        cleanup: String = "destroy") -> KelivelaConfig {
        KelivelaConfig(
            endpoint: "https://kelivela.test",
            token: "token",
            templateID: "reference",
            templateVersion: "1",
            cleanup: cleanup,
            transport: transport,
            idempotencyKey: { "test-key" })
    }

    func testOpenToolsAndClose() throws {
        let transport = FakeTransport()
        let session = try KelivelaSession.open(config(transport),
                                               idempotencyKey: "create-1")
        XCTAssertEqual(session.id, "sbx-1")
        let tools = session.tools()
        XCTAssertEqual(tools.count, 5)
        func tool(_ name: String) -> Tool {
            tools.first { $0.name == name }!
        }

        let written = try tool("fs.write").invoke([
            "path": "notes.txt", "content": "hello",
        ]) as? [String: Any]
        XCTAssertEqual(written?["version"] as? String, "1")
        let read = try tool("fs.read").invoke([
            "path": "notes.txt",
        ]) as? [String: Any]
        XCTAssertEqual(read?["content"] as? String, "hello")
        let listed = try tool("fs.list").invoke([:]) as? [String: Any]
        XCTAssertEqual((listed?["entries"] as? [Any])?.count, 1)
        let executed = try tool("fs.execute").invoke([
            "command": ["echo", "ok"] as [Any],
        ]) as? [String: Any]
        XCTAssertEqual(executed?["stdout"] as? String, "ok")
        _ = try tool("fs.delete").invoke(["path": "notes.txt"])
        XCTAssertNil(transport.files["notes.txt"])
        let closed = try session.close()
        XCTAssertEqual(closed["state"] as? String, "closed")

        let create = transport.requests.first {
            $0.method == "POST" && $0.url.hasSuffix("/sandboxes")
        }!
        XCTAssertEqual(create.headers["Idempotency-Key"], "create-1")
        XCTAssertEqual(create.headers["Authorization"], "Bearer token")
        let payload = try Json.parse(create.body) as? [String: Any]
        XCTAssertEqual(payload?["templateId"] as? String, "reference")
        XCTAssertEqual(payload?["templateVersion"] as? String, "1")
        XCTAssertEqual((payload?["capabilities"] as? [Any])?.count, 3)
        let requirements = payload?["requirements"] as? [String: Any]
        XCTAssertEqual(requirements?["network"] as? String, "deny")

        let submit = transport.requests.first {
            $0.method == "POST" && $0.url.hasSuffix("/operations")
        }!
        XCTAssertEqual(submit.headers["Idempotency-Key"], "test-key")
        let closeRequest = transport.requests.first {
            $0.method == "POST" && $0.url.hasSuffix("/close")
        }!
        XCTAssertEqual(closeRequest.headers["Idempotency-Key"], "test-key")
    }

    func testAttachAndDetach() throws {
        let transport = FakeTransport()
        let session = try KelivelaSession.attach(config(transport, cleanup: "detach"),
                                                 sandboxID: "sbx-3")
        XCTAssertEqual(session.id, "sbx-3")
        let before = transport.requests.count
        _ = try session.close()
        XCTAssertEqual(transport.requests.count, before)
    }

    func testDeniedAndInvalid() throws {
        let deniedTransport = FakeTransport()
        deniedTransport.denied = true
        XCTAssertThrowsError(try KelivelaSession.open(
            config(deniedTransport), idempotencyKey: "key")) { error in
            XCTAssertEqual((error as? PraxoError)?.code,
                           "KELIVELA_PERMISSION_DENIED")
        }
        let invalid = KelivelaConfig(
            endpoint: "http://example.com",
            token: "token",
            templateID: "reference",
            templateVersion: "1",
            transport: FakeTransport())
        XCTAssertThrowsError(try KelivelaSession.open(
            invalid, idempotencyKey: "key")) { error in
            XCTAssertEqual((error as? PraxoError)?.code,
                           "KELIVELA_INVALID_CONFIG")
        }
    }

    func testOperationFailure() throws {
        let transport = FakeTransport()
        let session = try KelivelaSession.open(config(transport),
                                               idempotencyKey: "create-1")
        transport.failOperation = true
        XCTAssertThrowsError(try session.execute(["false"])) { error in
            XCTAssertEqual((error as? PraxoError)?.code,
                           "KELIVELA_OPERATION_FAILED")
        }
    }
}
