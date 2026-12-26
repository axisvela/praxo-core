const std = @import("std");
const spec04 = @import("spec04_test.zig");
const agent = @import("agent.zig");
const config = @import("portable_shared_config.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const validation = @import("portable_shared_validation.zig");

const proposal_root = "../../spec/portable-config";

fn readFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.Io.Threaded.global_single_threaded.io(),
        path, allocator, .limited(validation.shared_max_input_bytes));
}

fn proposalPath(allocator: std.mem.Allocator, file: []const u8) ![]u8 {
    return std.fmt.allocPrint(allocator, "{s}/{s}", .{ proposal_root, file });
}

fn testFixtureManifest(allocator: std.mem.Allocator) !void {
    for ([_][]const u8{ "fixtures/manifest.json", "fixtures/mcp-manifest.json" }) |manifest_file| {
        const manifest_path = try proposalPath(allocator, manifest_file);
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

var testPolicyContext: u8 = 0;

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
        .policy_ctx = @ptrCast(&testPolicyContext),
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

const HintCapture = struct {
    model: *ScriptedModel,
    hints: config.ModelHints = .{},
    used: bool = false,

    fn factory(ctx: *anyopaque, _: []const u8, _: []const u8,
        hints: config.ModelHints) anyerror!agent.Model {
        const self: *HintCapture = @ptrCast(@alignCast(ctx));
        self.hints = hints;
        self.used = true;
        return .{ .ctx = self.model, .generateFn = ScriptedModel.generate };
    }
};

const EventKind = enum { plan, install, activate, cleanup };
const RecordedEvent = struct { kind: EventKind, id: []const u8 };

const ExtensionRecorder = struct {
    events: [16]RecordedEvent = undefined,
    count: usize = 0,
    fail_plan_id: ?[]const u8 = null,
    mismatch: bool = false,
    fail_install: bool = false,
    fail_activate: bool = false,
    fail_install_id: ?[]const u8 = null,

    fn plan(ctx: *anyopaque, id: []const u8,
        _: ?json.Json) anyerror!config.ExtensionPlan {
        const self: *ExtensionRecorder = @ptrCast(@alignCast(ctx));
        if (self.fail_plan_id) |fail| {
            if (std.mem.eql(u8, fail, id)) return error.PlanFailed;
        }
        self.record(.plan, id);
        return .{
            .id = if (self.mismatch) "wrong.id.v1" else id,
            .version = "1.0.0",
            .digest = "sha256:test",
        };
    }

    fn install(ctx: *anyopaque, plan_value: config.ExtensionPlan) anyerror!void {
        const self: *ExtensionRecorder = @ptrCast(@alignCast(ctx));
        self.record(.install, plan_value.id);
        if (self.fail_install) return error.InstallFailed;
        if (self.fail_install_id) |fail| {
            if (std.mem.eql(u8, fail, plan_value.id)) return error.InstallFailed;
        }
    }

    fn activate(ctx: *anyopaque, plan_value: config.ExtensionPlan) anyerror!void {
        const self: *ExtensionRecorder = @ptrCast(@alignCast(ctx));
        self.record(.activate, plan_value.id);
        if (self.fail_activate) return error.ActivateFailed;
    }

    fn cleanup(ctx: *anyopaque, plan_value: config.ExtensionPlan) anyerror!void {
        const self: *ExtensionRecorder = @ptrCast(@alignCast(ctx));
        self.record(.cleanup, plan_value.id);
    }

    fn hasEvent(self: *ExtensionRecorder, kind: EventKind, id: []const u8) bool {
        for (self.events[0..self.count]) |event| {
            if (event.kind == kind and std.mem.eql(u8, event.id, id)) return true;
        }
        return false;
    }

    fn record(self: *ExtensionRecorder, kind: EventKind, id: []const u8) void {
        if (self.count < self.events.len) {
            self.events[self.count] = .{ .kind = kind, .id = id };
            self.count += 1;
        }
    }
};

const FallbackState = struct {
    resolved: usize = 0,

    fn supported(_: *anyopaque, _: []const u8) bool {
        return true;
    }

    fn resolve(ctx: *anyopaque, _: []const u8, _: ?json.Json) bool {
        const self: *FallbackState = @ptrCast(@alignCast(ctx));
        self.resolved += 1;
        return true;
    }
};

fn attachInstaller(bindings: *config.Bindings, recorder: *ExtensionRecorder) void {
    bindings.extension_plan_ctx = recorder;
    bindings.extension_plan_fn = ExtensionRecorder.plan;
    bindings.extension_install_ctx = recorder;
    bindings.extension_install_fn = ExtensionRecorder.install;
    bindings.extension_activate_ctx = recorder;
    bindings.extension_activate_fn = ExtensionRecorder.activate;
    bindings.extension_cleanup_ctx = recorder;
    bindings.extension_cleanup_fn = ExtensionRecorder.cleanup;
}

fn expectDiagnosticCode(loaded: config.LoadResult, code: []const u8) !void {
    switch (loaded) {
        .ok => return error.UnexpectedSuccess,
        .diagnostics => |diagnostics| {
            try std.testing.expectEqualStrings(code, diagnostics[0].code);
        },
    }
}

fn testModelHintsForwarded(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator,
        try proposalPath(allocator, "example.catalog-read.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    var capture = HintCapture{ .model = model };
    var bindings = exampleBindings(model, &tool, policyFactory);
    bindings.model_hints_ctx = &capture;
    bindings.model_hints_fn = HintCapture.factory;
    _ = switch (try config.load(allocator, text, bindings, .{})) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    try std.testing.expect(capture.used);
    try std.testing.expectEqualStrings("https://models.example.com/v1",
        capture.hints.base_url);
    try std.testing.expectEqualStrings("PRAXO_API_KEY", capture.hints.credential_env);
    try std.testing.expectEqual(@as(i64, 30000), capture.hints.timeout_ms);
}

fn testExtensionInstallerOrder(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator,
        try proposalPath(allocator, "valid/with-extensions.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    var recorder = ExtensionRecorder{};
    var bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&bindings, &recorder);
    _ = switch (try config.load(allocator, text, bindings, .{})) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    const expected = [_]RecordedEvent{
        .{ .kind = .plan, .id = "middleware.pii-redaction.v1" },
        .{ .kind = .plan, .id = "memory.vector.v1" },
        .{ .kind = .install, .id = "middleware.pii-redaction.v1" },
        .{ .kind = .activate, .id = "middleware.pii-redaction.v1" },
        .{ .kind = .install, .id = "memory.vector.v1" },
        .{ .kind = .activate, .id = "memory.vector.v1" },
    };
    try std.testing.expectEqual(expected.len, recorder.count);
    for (expected, 0..) |want, index| {
        try std.testing.expectEqual(want.kind, recorder.events[index].kind);
        try std.testing.expectEqualStrings(want.id, recorder.events[index].id);
    }
}

fn testExtensionFailureCleanup(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator,
        try proposalPath(allocator, "valid/with-extensions.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    var recorder = ExtensionRecorder{ .fail_install_id = "memory.vector.v1" };
    var bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&bindings, &recorder);
    try expectDiagnosticCode(try config.load(allocator, text, bindings, .{}),
        "CONFIG_EXTENSION_UNRESOLVED");
    try std.testing.expect(recorder.hasEvent(.cleanup, "middleware.pii-redaction.v1"));
}

fn testExtensionRequiredOptional(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator,
        try proposalPath(allocator, "valid/with-extensions.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};

    var required_recorder = ExtensionRecorder{
        .fail_plan_id = "middleware.pii-redaction.v1",
    };
    var required_bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&required_bindings, &required_recorder);
    try expectDiagnosticCode(try config.load(allocator, text, required_bindings, .{}),
        "CONFIG_EXTENSION_UNSUPPORTED");

    var optional_recorder = ExtensionRecorder{ .fail_plan_id = "memory.vector.v1" };
    var optional_bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&optional_bindings, &optional_recorder);
    _ = switch (try config.load(allocator, text, optional_bindings, .{})) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    try std.testing.expectEqual(@as(usize, 3), optional_recorder.count);
    try std.testing.expectEqualStrings("middleware.pii-redaction.v1",
        optional_recorder.events[0].id);

    var mismatch_recorder = ExtensionRecorder{ .mismatch = true };
    var mismatch_bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&mismatch_bindings, &mismatch_recorder);
    try expectDiagnosticCode(try config.load(allocator, text, mismatch_bindings, .{}),
        "CONFIG_EXTENSION_UNRESOLVED");

    var install_recorder = ExtensionRecorder{ .fail_install = true };
    var install_bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&install_bindings, &install_recorder);
    try expectDiagnosticCode(try config.load(allocator, text, install_bindings, .{}),
        "CONFIG_EXTENSION_UNRESOLVED");

    var activate_recorder = ExtensionRecorder{ .fail_activate = true };
    var activate_bindings = exampleBindings(model, &tool, policyFactory);
    attachInstaller(&activate_bindings, &activate_recorder);
    try expectDiagnosticCode(try config.load(allocator, text, activate_bindings, .{}),
        "CONFIG_EXTENSION_UNRESOLVED");
}

fn testExtensionFallback(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator,
        try proposalPath(allocator, "valid/with-extensions.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    var state = FallbackState{};
    var bindings = exampleBindings(model, &tool, policyFactory);
    bindings.extension_supported_ctx = &state;
    bindings.extension_supported_fn = FallbackState.supported;
    bindings.extension_resolve_ctx = &state;
    bindings.extension_resolve_fn = FallbackState.resolve;
    _ = switch (try config.load(allocator, text, bindings, .{})) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    try std.testing.expectEqual(@as(usize, 2), state.resolved);
}

const McpResolver = struct {
    matched: bool = false,

    fn resolve(ctx: *anyopaque, id: []const u8,
        binding: []const u8) anyerror!config.MCPServerBinding {
        const self: *McpResolver = @ptrCast(@alignCast(ctx));
        if (std.mem.eql(u8, id, "calendar.calendar-read.v1") and
            std.mem.eql(u8, binding, "calendar.remote.v1"))
        {
            self.matched = true;
            return .{
                .id = id,
                .binding = binding,
                .capabilities = &.{ "tools.list", "tools.call" },
            };
        }
        return .{};
    }
};

fn testMcpBinding(allocator: std.mem.Allocator) !void {
    const text = try readFile(allocator,
        try proposalPath(allocator, "valid/with-mcp-servers.json"));
    const model = try exampleModel(allocator);
    var tool = CountTool{};
    const missing = exampleBindings(model, &tool, policyFactory);
    try expectDiagnosticCode(try config.load(allocator, text, missing, .{}),
        "CONFIG_BINDING_UNRESOLVED");

    var resolver = McpResolver{};
    var resolved = exampleBindings(model, &tool, policyFactory);
    resolved.mcp_ctx = &resolver;
    resolved.mcp_fn = McpResolver.resolve;
    _ = switch (try config.load(allocator, text, resolved, .{})) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
    try std.testing.expect(resolver.matched);

    const optional = try std.mem.replaceOwned(u8, allocator, text,
        "\"required\": true", "\"required\": false");
    var optional_tool = CountTool{};
    const optional_bindings = exampleBindings(model, &optional_tool, policyFactory);
    _ = switch (try config.load(allocator, optional, optional_bindings, .{})) {
        .ok => |value| value,
        .diagnostics => return error.UnexpectedDiagnostics,
    };
}

test "spec04 native suite" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try spec04.runAll(arena.allocator(), "../../spec");
}

test "portable shared config" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try testFixtureManifest(allocator);
    try testMcpBinding(allocator);
    try testLoadAndRun(allocator);
    try testPolicyDenial(allocator);
    try testInvalidDoesNotBind(allocator);
    try testContractAndCeiling(allocator);
    try testInputBounds(allocator);
    try testModelHintsForwarded(allocator);
    try testExtensionInstallerOrder(allocator);
    try testExtensionFailureCleanup(allocator);
    try testExtensionRequiredOptional(allocator);
    try testExtensionFallback(allocator);
}
