#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(WinSDK)
import WinSDK
#endif
import Foundation
import PraxoCore

let praxoSpecVersion = "0.2.0"

let requiredGroups: Set<String> = [
    "agent-loop", "checkpoint", "context", "event", "jsonschema",
    "memory", "middleware", "plugin", "policy", "stream", "toolcall",
]

func repoRoot() -> String? {
    var current = FileManager.default.currentDirectoryPath
    while true {
        if FileManager.default.fileExists(atPath: current + "/spec/SPEC_VERSION") {
            return current
        }
        let parent = URL(fileURLWithPath: current).deletingLastPathComponent().path
        if parent == current {
            return nil
        }
        current = parent
    }
}

func check(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw JsonError.invalid(message)
    }
}

func runToolcall(_ input: Any?, _ expect: Any?) throws {
    let operation = Json.string(input, "operation") ?? ""
    let content = Json.string(input, "content") ?? ""
    if operation == "strip" {
        let got = ToolCallParser.stripMarkup(content)
        try check(got == (Json.string(expect, "text") ?? ""), "strip: got \(got)")
        return
    }
    let call = ToolCallParser.parse(content)
    if Json.bool(expect, "nil") {
        try check(call == nil, "expected nil")
        return
    }
    guard let call = call else {
        throw JsonError.invalid("expected a tool call")
    }
    try check(call.name == (Json.string(expect, "name") ?? ""), "name: got \(call.name)")
    let expected = Json.get(expect, "input") as? [String: Any] ?? [:]
    try check(Json.equals(call.input, expected), "input mismatch")
}

func runJsonSchema(_ input: Any?, _ expect: Any?) throws {
    let errors = JsonSchema.validate(Json.get(input, "schema"), Json.get(input, "data"))
    let paths = errors.map(\.path).sorted()
    let expected = Json.array(expect, "errorPaths").compactMap { $0 as? String }.sorted()
    try check(errors.isEmpty == Json.bool(expect, "valid"), "valid mismatch")
    try check(paths == expected, "errorPaths: got \(paths)")
}

func runPlugin(_ input: Any?, _ expect: Any?) throws {
    let raw = Json.string(input, "raw") ?? (try? Json.stringify(Json.get(input, "manifest") ?? [:])) ?? "{}"
    let manifest: PluginManifest?
    do {
        manifest = try Plugin.parseManifest(raw)
    } catch {
        manifest = nil
    }
    try check((manifest != nil) == Json.bool(expect, "valid"), "valid mismatch")
    guard let manifest = manifest else {
        return
    }
    if let id = Json.string(expect, "id") {
        try check(manifest.id == id, "id: got \(manifest.id)")
    }
    if let kind = Json.string(expect, "kind") {
        try check(manifest.kind == kind, "kind: got \(manifest.kind)")
    }
}

func runVector(_ group: String, _ vector: Any?) throws {
    let input = Json.get(vector, "input")
    let expect = Json.get(vector, "expect")
    switch group {
    case "toolcall":
        try runToolcall(input, expect)
    case "jsonschema":
        try runJsonSchema(input, expect)
    case "plugin":
        try runPlugin(input, expect)
    case "memory":
        try runMemory(input, expect)
    case "event":
        try runEvent(input, expect)
    case "stream":
        try runStream(expect)
    case "checkpoint":
        try runCheckpoint(input, expect)
    case "policy":
        try runPolicy(input, expect)
    case "context":
        try runContext(input, expect)
    case "middleware":
        try runMiddleware(input, expect)
    case "agent-loop":
        try runAgentLoop(input, expect)
    default:
        throw JsonError.invalid("no runner for group \(group)")
    }
}

func contractVectors(_ root: String) -> String? {
    let spec = root + "/spec"
    guard let data = FileManager.default.contents(atPath: spec + "/contract-versions.json"),
          let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let schema = catalog["schema"] as? Int, schema == 1,
          let versions = catalog["versions"] as? [String: Any],
          let activeText = try? String(contentsOfFile: spec + "/SPEC_VERSION", encoding: .utf8),
          let entry = versions[praxoSpecVersion] as? [String: Any],
          let status = entry["status"] as? String, status == "active" || status == "supported",
          let directory = entry["vectors"] as? String, !directory.isEmpty,
          !directory.hasPrefix("/"), !directory.contains("..") else {
        return nil
    }
    let active = activeText.trimmingCharacters(in: .whitespacesAndNewlines)
    let selected = versions
        .filter { (($0.value as? [String: Any])?["status"] as? String) == "active" }
        .keys.sorted()
    if selected != [active] {
        return nil
    }
    let vectors = spec + "/" + directory
    guard FileManager.default.fileExists(atPath: vectors + "/toolcall.json") else {
        return nil
    }
    return vectors
}

func runAll() -> [String] {
    guard let root = repoRoot() else {
        return ["cannot find repository root"]
    }
    let version = praxoSpecVersion
    guard let vectorDir = contractVectors(root) else {
        return ["invalid contract catalog or vectors"]
    }
    guard let files = try? FileManager.default.contentsOfDirectory(atPath: vectorDir) else {
        return ["cannot read spec/vectors"]
    }
    var failures: [String] = []
    var seen: [String: String] = [:]
    var found = Set<String>()
    for file in files.filter({ $0.hasSuffix(".json") }).sorted() {
        let name = String(file.dropLast(5))
        let path = vectorDir + "/" + file
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8),
              let parsed = try? Json.parse(raw),
              let object = parsed as? [String: Any] else {
            failures.append("\(name): invalid vector file")
            continue
        }
        let group = object["group"] as? String ?? ""
        if !requiredGroups.contains(group) {
            failures.append("\(name): unknown group")
            continue
        }
        found.insert(group)
        if (object["specVersion"] as? String) != version {
            failures.append("\(name): specVersion mismatch")
        }
        if name != group {
            failures.append("\(name): group mismatch")
        }
        let vectors = Json.array(object, "vectors")
        if vectors.isEmpty {
            failures.append("\(name): empty vector group")
        }
        for vector in vectors {
            let id = Json.string(vector, "id") ?? ""
            if let previous = seen[id] {
                failures.append("\(group)/\(id): duplicate id with \(previous)")
            }
            seen[id] = group
            do {
                try runVector(group, vector)
            } catch {
                failures.append("\(group)/\(id): \(error)")
            }
        }
    }
    for required in requiredGroups.sorted() where !found.contains(required) {
        failures.append("missing required group: \(required)")
    }
    return failures
}

let failures = runAll()
if failures.isEmpty {
    print("all spec vectors passed")
    exit(0)
}
for failure in failures {
    fputs(failure + "\n", stderr)
}
exit(1)
