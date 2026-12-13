const std = @import("std");
const agent = @import("agent.zig");
const config = @import("portable_shared_config.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const validation = @import("portable_shared_validation.zig");

const proposal_root = "../../spec/proposals/portable-config";

fn readFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.Io.Threaded.global_single_threaded.io(),
        path, allocator, .limited(validation.shared_max_input_bytes));
}

fn proposalPath(allocator: std.mem.Allocator, file: []const u8) ![]u8 {
    return std.fmt.allocPrint(allocator, "{s}/{s}", .{ proposal_root, file });
}

fn testFixtureManifest(allocator: std.mem.Allocator) !void {
    const manifest_path = try proposalPath(allocator, "fixtures/manifest.json");
    const manifest = try json.parse(allocator, try readFile(allocator, manifest_path));
    for (json.array(manifest, "cases")) |entry| {
        const file = validation.textAt(entry, "file");
        const path = try proposalPath(allocator, file);
        const text = try readFile(allocator, path);
        const allow = json.boolean(entry, "hostAllowNoPolicy", false);
        const diagnostics = try validation.validateText(allocator, text, allow);
        if (json.boolean(entry, "valid", false)) {
            if (diagnostics.len != 0) {
                std.debug.print("valid {s}: {s}/{s}\n", .{
                    file, diagnostics[0].stage, diagnostics[0].code,
                });
            }
            try std.testing.expectEqual(@as(usize, 0), diagnostics.len);
        } else {
            try std.testing.expect(diagnostics.len > 0);
            for (json.array(entry, "expect")) |expected| {
                const stage = validation.textAt(expected, "stage");
                const code = validation.textAt(expected, "code");
                var found = false;
                for (diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.stage, stage) and
                        std.mem.eql(u8, diagnostic.code, code)) found = true;
                }
                try std.testing.expect(found);
            }
        }
    }
}

const ScriptedModel = struct {
    steps: []const models.Message,
    index: usize = 0,

    fn generate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
        const self: *ScriptedModel = @ptrCast(@alignCast(ctx));
        const step = self.steps[self.index];
        self.index += 1;
        return .{ .message = step };
    }
};

const CountTool = struct {
    calls: usize = 0,

    fn invoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
        const self: *CountTool = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        return .{ .bool = true };
    }
};

fn allowPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = true };
}

fn denyPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = false, .reason = "denied" };
}

fn modelFactory(ctx: *anyopaque, _: []const u8, _: []const u8) anyerror!agent.Model {
    const self: *ScriptedModel = @ptrCast(@alignCast(ctx));
    return .{ .ctx = self, .generateFn = ScriptedModel.generate };
}

fn toolFactory(ctx: *anyopaque, name: []const u8, _: []const u8) anyerror!agent.Tool {
    const self: *CountTool = @ptrCast(@alignCast(ctx));
    return .{ .ctx = self, .name = name, .description = "lookup", .invokeFn = CountTool.invoke };
}

fn policyFactory(_: *anyopaque, _: []const u8) anyerror!agent.PolicyFn {
    return allowPolicy;
}

fn denyFactory(_: *anyopaque, _: []const u8) anyerror!agent.PolicyFn {
    return denyPolicy;
}

fn exampleModel(allocator: std.mem.Allocator) !*ScriptedModel {
    const calls = try allocator.alloc(models.ToolCall, 1);
    calls[0] = .{ .id = "call-1", .name = "catalog.lookup", .arguments = .{ .object = .empty } };
    const steps = try allocator.alloc(models.Message, 2);
    steps[0] = .{ .role = models.ASSISTANT, .content = "", .tool_calls = calls };
    steps[1] = .{ .role = models.ASSISTANT, .content = "done" };
    const state = try allocator.create(ScriptedModel);
    state.* = .{ .steps = steps };
    return state;
}

fn exampleBindings(model: *ScriptedModel, tool: *CountTool,
    policy: config.PolicyFactory) config.Bindings {
    return .{
        .model_ctx = model,
        .model_fn = modelFactory,
        .tool_ctx = tool,
        .tool_fn = toolFactory,
        .policy_ctx = null,
        .policy_fn = policy,
        .capabilities = &.{"final-tool-reauthorization"},
    };
}

fn testLoadAndRun(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator, try proposalPath(allocator, "example.catalog-read.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    const bindings = exampleBindings(model, &tool, policyFactory);
    const loaded = try config.load(allocator, text, bindings, .{});
    const options = switch (loaded) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    try std.testing.expectEqual(@as(i64, 8), options.max_steps);
    try std.testing.expectEqual(@as(usize, 1), options.allowed_tools.len);
    const result = try agent.runAgent(allocator, options, .{ .id = "s" }, "go");
    try std.testing.expectEqualStrings("done", result.output);
    try std.testing.expectEqual(@as(usize, 1), tool.calls);
}

fn testPolicyDenial(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator, try proposalPath(allocator, "example.catalog-read.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    const loaded = try config.load(allocator, text, exampleBindings(model, &tool, denyFactory), .{});
    const options = switch (loaded) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    try std.testing.expectError(agent.AgentError.PolicyError,
        agent.runAgent(allocator, options, .{ .id = "s" }, "go"));
    try std.testing.expectEqual(@as(usize, 0), tool.calls);
}

fn testInvalidDoesNotBind(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator, try proposalPath(allocator, "semantics/named-undeclared-tool.json"));
    var binds: usize = 0;
    const bindings = config.Bindings{
        .model_ctx = &binds,
        .model_fn = struct {
            fn make(ctx: *anyopaque, _: []const u8, _: []const u8) anyerror!agent.Model {
                const count: *usize = @ptrCast(@alignCast(ctx));
                count.* += 1;
                return error.UnexpectedBinding;
            }
        }.make,
        .tool_ctx = null,
        .tool_fn = toolFactory,
        .policy_ctx = null,
        .policy_fn = policyFactory,
        .capabilities = &.{},
    };
    const loaded = try config.load(allocator, text, bindings, .{});
    switch (loaded) {
        .ok => return error.UnexpectedSuccess,
        .diagnostics => |diagnostics| {
            try std.testing.expectEqualStrings("CONFIG_SCOPE_UNKNOWN_TOOL", diagnostics[0].code);
        },
    }
    try std.testing.expectEqual(@as(usize, 0), binds);
}

fn testContractAndCeiling(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator, try proposalPath(allocator, "example.catalog-read.json"));
    const unsupported = try std.mem.replaceOwned(u8, allocator, text, "0.3.0", "9.9.9");
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    const bindings = exampleBindings(model, &tool, policyFactory);
    const bad = try config.load(allocator, unsupported, bindings, .{});
    switch (bad) {
        .ok => return error.UnexpectedSuccess,
        .diagnostics => |diagnostics| {
            try std.testing.expectEqualStrings("CONFIG_CONTRACT_UNSUPPORTED", diagnostics[0].code);
        },
    }
    const no_limits = try readFile(allocator, try proposalPath(allocator, "valid/all-registered.json"));
    const limited = try config.load(allocator, no_limits, bindings, .{ .max_steps_ceiling = 4 });
    switch (limited) {
        .ok => return error.UnexpectedSuccess,
        .diagnostics => |diagnostics| {
            try std.testing.expectEqualStrings("CONFIG_MAX_STEPS_CEILING", diagnostics[0].code);
        },
    }
}

fn testInputBounds(allocator: std.mem.Allocator) !void {
    const large = try allocator.alloc(u8, validation.shared_max_input_bytes + 1);
    @memset(large, ' ');
    const large_diagnostics = try validation.validateText(allocator, large, false);
    try std.testing.expectEqualStrings("CONFIG_INPUT_TOO_LARGE", large_diagnostics[0].code);
    const depth = validation.shared_max_depth + 1;
    const deep = try allocator.alloc(u8, depth * 2);
    @memset(deep[0..depth], '[');
    @memset(deep[depth..], ']');
    const deep_diagnostics = try validation.validateText(allocator, deep, false);
    try std.testing.expectEqualStrings("CONFIG_INPUT_TOO_DEEP", deep_diagnostics[0].code);
}

test "portable shared config" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try testFixtureManifest(allocator);
    try testLoadAndRun(allocator);
    try testPolicyDenial(allocator);
    try testInvalidDoesNotBind(allocator);
    try testContractAndCeiling(allocator);
    try testInputBounds(allocator);
}
