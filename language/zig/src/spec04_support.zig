const std = @import("std");
const agent = @import("agent.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");
const strict = @import("contract04/strict_json.zig");

const Allocator = std.mem.Allocator;

pub const GOVERNANCE_FIXTURE_FILE = "governance.json";
pub const CONFIGURATION_FIXTURE_FILE = "configuration.json";
pub const CONFIG_MANIFEST_FIXTURE_FILE = "config-manifest.json";
pub const DELEGATION_FIXTURE_FILE = "delegation.json";

pub fn check(condition: bool, message: []const u8) !void {
    if (!condition) {
        std.debug.print("SPEC04 check failed: {s}\n", .{message});
        return error.Spec04CheckFailed;
    }
}

pub fn checkFmt(condition: bool, comptime format: []const u8, args: anytype) !void {
    if (!condition) {
        std.debug.print("SPEC04 check failed: " ++ format ++ "\n", args);
        return error.Spec04CheckFailed;
    }
}

pub fn join(allocator: Allocator, parts: []const []const u8) ![]const u8 {
    return std.fs.path.join(allocator, parts);
}

pub fn readFile(allocator: Allocator, path: []const u8, limit: usize) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.Io.Threaded.global_single_threaded.io(), path, allocator, .limited(limit));
}

pub fn readSpecFile(allocator: Allocator, spec_root: []const u8, relative: []const u8) ![]u8 {
    const path = try join(allocator, &.{ spec_root, relative });
    return readFile(allocator, path, 4 * 1024 * 1024);
}

pub fn fixture(allocator: Allocator, spec_root: []const u8, name: []const u8) !json.Json {
    const relative = try std.fmt.allocPrint(allocator, "contract-0.4.0/{s}", .{name});
    const text = try readSpecFile(allocator, spec_root, relative);
    return json.parse(allocator, text);
}

pub fn governanceFixture(allocator: Allocator, spec_root: []const u8) !json.Json {
    return fixture(allocator, spec_root, GOVERNANCE_FIXTURE_FILE);
}

pub fn configurationFixture(allocator: Allocator, spec_root: []const u8) !json.Json {
    return fixture(allocator, spec_root, CONFIGURATION_FIXTURE_FILE);
}

pub fn configManifestFixture(allocator: Allocator, spec_root: []const u8) !json.Json {
    return fixture(allocator, spec_root, CONFIG_MANIFEST_FIXTURE_FILE);
}

pub fn delegationFixture(allocator: Allocator, spec_root: []const u8) !json.Json {
    return fixture(allocator, spec_root, DELEGATION_FIXTURE_FILE);
}

pub fn promote04(allocator: Allocator, text: []const u8) ![]u8 {
    return strict.replaceBytes(allocator, text, "\"contractVersion\": \"0.3.0\"", "\"contractVersion\": \"0.4.0\"");
}

pub fn copy(allocator: Allocator, value: json.Json) !json.Json {
    return json.clone(allocator, value);
}

pub fn merge(allocator: Allocator, target: *json.Json, patch: json.Json) !void {
    return strict.mergeObject(allocator, target, patch);
}

pub fn strArray(allocator: Allocator, node: json.Json, key: []const u8) ![]const []const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    if (json.get(node, key)) |value| {
        if (value == .array) {
            for (value.array.items) |item| {
                if (item == .string) try out.append(item.string);
            }
        }
    }
    return out.toOwnedSlice();
}

pub fn stringOr(node: json.Json, key: []const u8, fallback: []const u8) []const u8 {
    return json.string(node, key) orelse fallback;
}

pub fn has(node: json.Json, key: []const u8) bool {
    return json.get(node, key) != null;
}

pub fn objectEmpty() json.Json {
    return .{ .object = std.json.ObjectMap.empty };
}

pub fn cloneToolCall(allocator: Allocator, call: models.ToolCall) !models.ToolCall {
    return .{
        .id = try allocator.dupe(u8, call.id),
        .name = try allocator.dupe(u8, call.name),
        .arguments = try json.clone(allocator, call.arguments),
    };
}

pub const ScriptStep = struct {
    content: []const u8,
    tool_calls: []const models.ToolCall,
};

pub const ScriptModel = struct {
    allocator: Allocator,
    steps: []const ScriptStep,
    index: usize = 0,
    requests: std.array_list.Managed(models.Request),
    calls: usize = 0,
    last_request: ?models.Request = null,

    pub fn init(allocator: Allocator, script: json.Json) !*ScriptModel {
        var steps = std.array_list.Managed(ScriptStep).init(allocator);
        if (script == .array) {
            for (script.array.items) |item| {
                const content = json.string(item, "content") orelse "";
                var calls = std.array_list.Managed(models.ToolCall).init(allocator);
                for (json.array(item, "toolCalls")) |raw| {
                    try calls.append(.{
                        .id = try allocator.dupe(u8, json.string(raw, "id") orelse ""),
                        .name = try allocator.dupe(u8, json.string(raw, "name") orelse ""),
                        .arguments = try json.clone(allocator, json.get(raw, "arguments") orelse objectEmpty()),
                    });
                }
                try steps.append(.{
                    .content = try allocator.dupe(u8, content),
                    .tool_calls = try calls.toOwnedSlice(),
                });
            }
        }
        const self = try allocator.create(ScriptModel);
        self.* = .{
            .allocator = allocator,
            .steps = try steps.toOwnedSlice(),
            .requests = std.array_list.Managed(models.Request).init(allocator),
        };
        return self;
    }

    pub fn model(self: *ScriptModel) agent.Model {
        return .{ .ctx = self, .generateFn = generateFn };
    }

    pub fn generateFn(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *ScriptModel = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        try self.requests.append(request);
        self.last_request = request;
        if (self.index >= self.steps.len) return error.ScriptExhausted;
        const step = self.steps[self.index];
        self.index += 1;
        return .{ .message = .{
            .role = models.ASSISTANT,
            .content = step.content,
            .tool_calls = step.tool_calls,
        } };
    }
};

pub const RecordingSink = struct {
    allocator: Allocator,
    types: std.array_list.Managed([]const u8),

    pub fn init(allocator: Allocator) *RecordingSink {
        const self = allocator.create(RecordingSink) catch unreachable;
        self.* = .{ .allocator = allocator, .types = std.array_list.Managed([]const u8).init(allocator) };
        return self;
    }

    pub fn sink(self: *RecordingSink) runtime.EventSink {
        return .{ .ptr = self, .emitFn = emitFn };
    }

    fn emitFn(ctx: *anyopaque, event: models.Event) void {
        const self: *RecordingSink = @ptrCast(@alignCast(ctx));
        self.types.append(event.type) catch {};
    }
};

pub const StaticModel = struct {
    content: []const u8,

    pub fn init(allocator: Allocator, content: []const u8) !*StaticModel {
        const self = try allocator.create(StaticModel);
        self.* = .{ .content = content };
        return self;
    }

    pub fn model(self: *StaticModel) agent.Model {
        return .{ .ctx = self, .generateFn = generateFn };
    }

    fn generateFn(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
        const self: *StaticModel = @ptrCast(@alignCast(ctx));
        return .{ .message = .{ .role = models.ASSISTANT, .content = self.content } };
    }
};

pub fn allowPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = true };
}

pub fn denyToolsPolicy(_: *anyopaque, action: models.Action) models.Decision {
    return .{ .allowed = !std.mem.eql(u8, action.kind, "tool.invoke"), .reason = "denied" };
}

pub fn jsonArrayEquals(allocator: Allocator, values: []const json.Json, expected: json.Json) !bool {
    _ = allocator;
    if (expected != .array) return false;
    if (expected.array.items.len != values.len) return false;
    for (values, expected.array.items) |actual, wanted| {
        if (!json.equals(actual, wanted)) return false;
    }
    return true;
}

pub fn stringArrayJsonEquals(allocator: Allocator, values: []const []const u8, expected: json.Json) !bool {
    _ = allocator;
    if (expected != .array) return false;
    if (expected.array.items.len != values.len) return false;
    for (values, expected.array.items) |actual, wanted| {
        if (wanted != .string or !std.mem.eql(u8, actual, wanted.string)) return false;
    }
    return true;
}

pub fn makeStringArray(allocator: Allocator, values: []const []const u8) !json.Json {
    var array = std.json.Array.init(allocator);
    for (values) |value| try array.append(.{ .string = value });
    return .{ .array = array };
}
