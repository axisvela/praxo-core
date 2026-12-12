const std = @import("std");
const portable = @import("portable_config.zig");

fn acceptsDemo(identifier: []const u8) bool {
    return std.mem.eql(u8, identifier, "acme.demo.v1");
}

fn expectPortable(
    allocator: std.mem.Allocator,
    text: []const u8,
    known: ?portable.ExtensionKnown,
    status: portable.PortableStatus,
    code: []const u8,
) !void {
    const checked = portable.validate(allocator, text, known);
    try std.testing.expectEqual(status, checked.status);
    try std.testing.expectEqualStrings(code, checked.report.code);
}

test "portable config" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const valid =
        \\{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}
    ;
    const loaded = portable.load(allocator, valid, null);
    try std.testing.expectEqual(portable.PortableStatus.ok, loaded.status);
    try std.testing.expectEqualStrings("openai:gpt-5", loaded.config.modelId);
    try std.testing.expectEqualStrings("info", loaded.config.logLevel);
    try std.testing.expectEqualStrings("react", loaded.config.profileMode);
    try std.testing.expect(portable.allowsTool(loaded.config, "catalog.lookup"));
    try std.testing.expect(!portable.allowsTool(loaded.config, "catalog.delete"));

    const extension_config =
        \\{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}
    ;
    const accepted = portable.validate(allocator, extension_config, acceptsDemo);
    try std.testing.expectEqual(portable.PortableStatus.ok, accepted.status);
    try expectPortable(allocator, extension_config, null, .invalidSemantics, "INVALID_SEMANTICS");

    try expectPortable(allocator, "{\"localId\":\"a\"}x", null, .invalidJson, "INVALID_JSON");
    try expectPortable(allocator, "{\"localId\":\"a\",\"localId\":\"b\",\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"}}", null, .invalidJson, "INVALID_JSON");
    try expectPortable(allocator, "{\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"}}", null, .invalidSchema, "INVALID_SCHEMA");
    try expectPortable(allocator, "{\"localId\":\"a\",\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},\"tools\":[{\"name\":\"bad/name\"}]}", null, .invalidSchema, "INVALID_SCHEMA");
    try expectPortable(allocator, "{\"localId\":\"a\",\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},\"tools\":[{\"name\":\"t\"},{\"name\":\"t\"}]}", null, .invalidSchema, "INVALID_SCHEMA");
    try expectPortable(allocator, "{\"localId\":\"a\",\"core_config_version\":\"1.0\",\"app\":{\"name\":\"a\"},\"model\":{\"id\":\"m\"}}", null, .invalidSemantics, "INVALID_SEMANTICS");
    try expectPortable(allocator, "{\"localId\":\"a\",\"core_config_version\":\"1.0\",\"app\":{\"name\":\"A\"},\"model\":{\"id\":\"m\"},\"extensions\":[{\"id\":\"acme\"}]}", acceptsDemo, .invalidSchema, "INVALID_SCHEMA");
}
