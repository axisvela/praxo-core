import Foundation
import PraxoCore

final class FakeTransport: ProviderTransport {
    func send(_ request: ProviderHTTPRequest) throws -> ProviderHTTPResponse {
        let body = "{\"path\":\"notes.txt\",\"contentBase64\":\"aGVsbG8gZnJvbSBLEUxJVkVMQQ==\"}"
        return ProviderHTTPResponse(statusCode: 200, body: body)
    }
}

let config = KelivelaConfig(
    endpoint: "http://127.0.0.1:18080",
    token: "demo-token",
    templateID: "swift",
    templateVersion: "6",
    transport: FakeTransport())
let session = KelivelaSession(
    config: config,
    id: "sbx-demo",
    sandbox: ["id": "sbx-demo", "state": "ready"])
let content = try session.read("notes.txt")
precondition(content == "hello from KELIVELA", "read")
precondition(session.tools().count == 5, "tool surface")
print("kelivela example: ok")
