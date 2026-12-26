const std = @import("std");
const agent = @import("agent.zig");
const candidate = @import("candidate.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const schema = @import("contract04/schema.zig");
const strict = @import("contract04/strict_json.zig");
const portable = @import("contract04/portable.zig");
const legacy_config = @import("portable_shared_config.zig");
const legacy_validation = @import("portable_shared_validation.zig");
const support = @import("spec04_support.zig");

const Allocator = std.mem.Allocator;

const ToolHost = struct {
    effects: *i64 = undefined,
    fn invoke(ctx: *anyopaque, args: json.Json) anyerror!json.Json {
        _ = args;
        const self: *ToolHost = @ptrCast(@alignCast(ctx));
        self.effects.* += 1;
        return .{ .string = "ok" };
    }
};

const ModelHost = struct {
    model_value: agent.Model,
    fn make(ctx: *anyopaque, _: []const u8, _: []const u8, _: portable.ModelHints) anyerror!agent.Model {
        const self: *ModelHost = @ptrCast(@alignCast(ctx));
        return self.model_value;
    }
};

const PolicyHost = struct {
    deny_tools: bool = false,
    fn allow(ctx: *anyopaque, _: models.Action) models.Decision {
        const self: *PolicyHost = @ptrCast(@alignCast(ctx));
        if (self.deny_tools) return .{ .allowed = false, .reason = "denied" };
        return .{ .allowed = true };
    }
    fn make(ctx: *anyopaque, _: []const u8) anyerror!agent.PolicyFn {
        _ = ctx;
        return allow;
    }
};

const TestInstaller = struct {
    fn plan(_: *anyopaque, id: []const u8, _: json.Json) anyerror!portable.ExtensionPlan {
        return .{ .id = id, .version = "1.0.0", .digest = "test" };
    }
    fn verify(_: *anyopaque, _: portable.ExtensionPlan) anyerror!bool {
        return true;
    }
    fn install(_: *anyopaque, allocator: Allocator, _: portable.ExtensionPlan) anyerror!?*anyopaque {
        const ptr = try allocator.create(u8);
        ptr.* = 1;
        return @ptrCast(ptr);
    }
    fn activate(_: *anyopaque, _: *anyopaque) anyerror!void {}
    fn cleanup(_: *anyopaque, resource: *anyopaque) anyerror!void {
        _ = resource;
    }
    fn installer(context: *anyopaque) portable.ExtensionInstaller {
        return .{
            .plan_ctx = context,
            .plan_fn = plan,
            .verify_ctx = context,
            .verify_fn = verify,
            .install_ctx = context,
            .install_fn = install,
            .activate_ctx = context,
            .activate_fn = activate,
            .cleanup_ctx = context,
            .cleanup_fn = cleanup,
        };
    }
};

const McpHost = struct {
    id: []const u8 = "",
    binding: []const u8 = "",
    capabilities: []const []const u8 = &.{ "tools.list", "tools.call", "tools.read" },
    absent: bool = false,
    mismatch_binding: ?[]const u8 = null,
    override_caps: ?[]const []const u8 = null,

    fn plan(ctx: *anyopaque, id: []const u8, binding: []const u8) anyerror!?portable.McpPlan {
        const self: *McpHost = @ptrCast(@alignCast(ctx));
        if (self.absent) return error.McpAbsent;
        return .{
            .id = if (self.id.len > 0) self.id else id,
            .binding = self.mismatch_binding orelse (if (self.binding.len > 0) self.binding else binding),
            .capabilities = self.override_caps orelse self.capabilities,
        };
    }
};

fn testBindings(
    tool_host: *ToolHost,
    model_host: *ModelHost,
    policy_host: *PolicyHost,
    installer_host: *u8,
    mcp_host: *McpHost,
) portable.Bindings {
    return .{
        .model_ctx = model_host,
        .model_fn = ModelHost.make,
        .tool_ctx = tool_host,
        .tool_fn = struct {
            fn make(ctx: *anyopaque, name: []const u8, _: []const u8) anyerror!agent.Tool {
                return .{
                    .ctx = ctx,
                    .name = name,
                    .description = name,
                    .invokeFn = ToolHost.invoke,
                };
            }
        }.make,
        .policy_ctx = policy_host,
        .policy_fn = PolicyHost.make,
        .capabilities = &.{"final-tool-reauthorization"},
        .mcp_ctx = mcp_host,
        .mcp_planner_fn = McpHost.plan,
        .supports_extension_ctx = installer_host,
        .supports_extension_fn = struct {
            fn supported(_: *anyopaque, _: []const u8) bool {
                return true;
            }
        }.supported,
        .installer = TestInstaller.installer(installer_host),
    };
}

fn minimal04(allocator: Allocator, tools: []const []const u8) !json.Json {
    var model = std.json.ObjectMap.empty;
    try model.put(allocator, "adapter", .{ .string = "fixture" });
    try model.put(allocator, "model", .{ .string = "fixture" });
    var policy = std.json.ObjectMap.empty;
    try policy.put(allocator, "mode", .{ .string = "required" });
    try policy.put(allocator, "binding", .{ .string = "policy.read.v1" });
    var scope = std.json.ObjectMap.empty;
    try scope.put(allocator, "mode", .{ .string = "all-registered" });
    var governance = std.json.ObjectMap.empty;
    try governance.put(allocator, "policy", .{ .object = policy });
    try governance.put(allocator, "toolScope", .{ .object = scope });
    var tool_defs = std.json.Array.init(allocator);
    for (tools) |name| {
        var def = std.json.ObjectMap.empty;
        try def.put(allocator, "name", .{ .string = name });
        try def.put(allocator, "binding", .{ .string = try std.fmt.allocPrint(allocator, "tool.{s}.v1", .{name}) });
        try tool_defs.append(.{ .object = def });
    }
    var agent_node = std.json.ObjectMap.empty;
    try agent_node.put(allocator, "model", .{ .object = model });
    try agent_node.put(allocator, "governance", .{ .object = governance });
    try agent_node.put(allocator, "tools", .{ .array = tool_defs });
    var doc = std.json.ObjectMap.empty;
    try doc.put(allocator, "apiVersion", .{ .string = "praxo.config/v1" });
    try doc.put(allocator, "contractVersion", .{ .string = "0.4.0" });
    try doc.put(allocator, "agent", .{ .object = agent_node });
    return .{ .object = doc };
}

pub fn minimal04Text(allocator: Allocator, tools: []const []const u8) ![]u8 {
    return json.stringify(allocator, try minimal04(allocator, tools));
}

fn oneToolModel(allocator: Allocator, tool_name: []const u8) !*support.ScriptModel {
    const script_text = try std.fmt.allocPrint(
        allocator,
        "[{{\"toolCalls\":[{{\"id\":\"c1\",\"name\":\"{s}\",\"arguments\":{{\"text\":\"hello\"}}}}]}},{{\"content\":\"done\"}}]",
        .{tool_name},
    );
    const script = try json.parse(allocator, script_text);
    return support.ScriptModel.init(allocator, script);
}

fn runManifest(allocator: Allocator, spec_root: []const u8) !void {
    const manifest = try support.configManifestFixture(allocator, spec_root);
    var count: usize = 0;
    var behavioral: usize = 0;
    for (json.array(manifest, "cases")) |item| {
        const file = json.string(item, "file") orelse "";
        const path = try std.fmt.allocPrint(allocator, "portable-config/{s}", .{file});
        const raw = try support.readSpecFile(allocator, spec_root, path);
        const promoted = try support.promote04(allocator, raw);
        const allow_no_policy = json.boolean(item, "hostAllowNoPolicy", false);
        const validation = schema.parseAndValidate(allocator, promoted, allow_no_policy);
        const diagnostics = validation.diagnostics;
        const valid_expected = json.boolean(item, "valid", false);
        const is_valid = validation.document != null and diagnostics.len == 0;
        if (is_valid != valid_expected) {
            std.debug.print("manifest {s}: valid mismatch diagnostics={d}\n", .{ file, diagnostics.len });
            if (diagnostics.len > 0) std.debug.print("  first={s}/{s}\n", .{ diagnostics[0].stage, diagnostics[0].code });
        }
        try support.check(is_valid == valid_expected, file);
        for (json.array(item, "expect")) |expected| {
            const stage = json.string(expected, "stage") orelse "";
            const code = json.string(expected, "code") orelse "";
            var found = false;
            for (diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.stage, stage) and std.mem.eql(u8, diagnostic.code, code)) found = true;
            }
            try support.checkFmt(found, "{s} missing {s}/{s}", .{ file, stage, code });
        }
        if (is_valid) {
            var effects: i64 = 0;
            var tool_host = ToolHost{ .effects = &effects };
            const static_model = try support.StaticModel.init(allocator, "done");
            var model_host = ModelHost{ .model_value = static_model.model() };
            var policy_host = PolicyHost{};
            var installer_host: u8 = 0;
            var mcp_host = McpHost{};
            const bindings = testBindings(&tool_host, &model_host, &policy_host, &installer_host, &mcp_host);
            const assembled = portable.assembleBytes(allocator, promoted, bindings, .{ .host_allow_no_policy = allow_no_policy });
            const handle = switch (assembled) {
                .ok => |value| value,
                .failed => |failure| {
                    std.debug.print("manifest valid {s} assembly failed {s}\n", .{ file, failure.primaryCode() });
                    return error.UnexpectedAssemblyFailure;
                },
            };
            const outcome = try handle.run(allocator, .{ .id = "manifest" }, "go");
            switch (outcome) {
                .ok => |result| try support.check(std.mem.eql(u8, result.output, "done"), file),
                .failed => |failure| {
                    std.debug.print("manifest valid {s} run failed {s}\n", .{ file, failure.code });
                    return error.UnexpectedRunFailure;
                },
            }
            _ = handle.close();

            const document = validation.document.?;
            const agent_node = json.get(document, "agent") orelse continue;
            var declared = std.array_list.Managed([]const u8).init(allocator);
            for (json.array(agent_node, "tools")) |tool_def| {
                try declared.append(json.string(tool_def, "name") orelse "");
            }
            const governance = json.get(agent_node, "governance") orelse continue;
            const scope_node = json.get(governance, "toolScope") orelse continue;
            const mode = json.string(scope_node, "mode") orelse "";
            var allowed = std.array_list.Managed([]const u8).init(allocator);
            if (std.mem.eql(u8, mode, "named")) {
                for (json.array(scope_node, "names")) |name| {
                    if (name == .string) try allowed.append(name.string);
                }
            } else if (std.mem.eql(u8, mode, "none")) {
            } else {
                for (declared.items) |name| try allowed.append(name);
            }
            if (allowed.items.len > 0) {
                const policy_node = json.get(governance, "policy") orelse support.objectEmpty();
                var binding_id = json.string(policy_node, "binding") orelse "policy.read.v1";
                if (binding_id.len == 0) binding_id = "policy.read.v1";
                for ([_]bool{ false, true }) |deny| {
                    var doc_copy = try json.clone(allocator, document);
                    var policy_obj = std.json.ObjectMap.empty;
                    try policy_obj.put(allocator, "mode", .{ .string = "required" });
                    try policy_obj.put(allocator, "binding", .{ .string = binding_id });
                    var gov_patch = std.json.ObjectMap.empty;
                    try gov_patch.put(allocator, "policy", .{ .object = policy_obj });
                    var agent_patch = std.json.ObjectMap.empty;
                    try agent_patch.put(allocator, "governance", .{ .object = gov_patch });
                    var patch = std.json.ObjectMap.empty;
                    try patch.put(allocator, "agent", .{ .object = agent_patch });
                    try strict.mergeObject(allocator, &doc_copy, .{ .object = patch });
                    const doc_text = try json.stringify(allocator, doc_copy);
                    var run_effects: i64 = 0;
                    var run_tool_host = ToolHost{ .effects = &run_effects };
                    var run_policy_host = PolicyHost{ .deny_tools = deny };
                    var run_model_host = ModelHost{ .model_value = (try oneToolModel(allocator, allowed.items[0])).model() };
                    var run_installer: u8 = 0;
                    var run_mcp = McpHost{};
                    const run_bindings = testBindings(&run_tool_host, &run_model_host, &run_policy_host, &run_installer, &run_mcp);
                    const run_assembled = portable.assembleBytes(allocator, doc_text, run_bindings, .{});
                    const run_handle = switch (run_assembled) {
                        .ok => |value| value,
                        .failed => return error.UnexpectedAllowDenyAssembly,
                    };
                    const run_outcome = try run_handle.run(allocator, .{ .id = "allow-deny" }, "go");
                    var code: []const u8 = "";
                    switch (run_outcome) {
                        .ok => {},
                        .failed => |failure| code = failure.code,
                    }
                    try support.check(run_effects == (if (deny) @as(i64, 0) else @as(i64, 1)), "manifest real allow/deny effects");
                    if (deny) {
                        try support.check(std.mem.eql(u8, code, "AGENT_POLICY_DENIED"), "manifest allow/deny denial code");
                    } else {
                        try support.check(code.len == 0, "manifest allow/deny allowed");
                    }
                    _ = run_handle.close();
                    behavioral += 1;
                }
            }
        }
        count += 1;
    }
    try support.check(count == 40, "manifest case count");
    std.debug.print("SPEC04 config manifest={d} behavioral-runs={d} passed\n", .{ count, behavioral });
}

fn runScenarios(allocator: Allocator, spec_root: []const u8) !void {
    const fixture = try support.configurationFixture(allocator, spec_root);
    const base_document = json.get(fixture, "document") orelse return error.MissingDocument;
    const base_binding = json.get(fixture, "binding") orelse return error.MissingBinding;
    const binding_id = json.string(base_binding, "id") orelse "";
    const binding_caps = try support.strArray(allocator, base_binding, "capabilities");
    var scenarios: usize = 0;
    for (json.array(fixture, "cases")) |item| {
        var document = try json.clone(allocator, base_document);
        const base_servers = json.array(document, "mcpServers");
        try support.check(base_servers.len > 0, "configuration server fixture");
        var server = try json.clone(allocator, base_servers[0]);
        if (json.get(item, "required")) |required| {
            try server.object.put(allocator, "required", required);
        }
        if (json.get(item, "inlineCommand")) |command| {
            try server.object.put(allocator, "command", command);
        }
        var new_servers = std.json.Array.init(allocator);
        try new_servers.append(server);
        try document.object.put(allocator, "mcpServers", .{ .array = new_servers });
        const mode = json.string(item, "bindings") orelse "";
        var mcp_host = McpHost{
            .id = binding_id,
            .capabilities = binding_caps,
            .absent = std.mem.eql(u8, mode, "absent"),
        };
        if (std.mem.eql(u8, mode, "mismatched")) {
            mcp_host.mismatch_binding = "mcp.other.v1";
        } else if (std.mem.eql(u8, mode, "missing-capability")) {
            mcp_host.override_caps = &.{"tools.list"};
        }
        var effects: i64 = 0;
        var tool_host = ToolHost{ .effects = &effects };
        const static_model = try support.StaticModel.init(allocator, "done");
        var model_host = ModelHost{ .model_value = static_model.model() };
        var policy_host = PolicyHost{};
        var installer_host: u8 = 0;
        var bindings = testBindings(&tool_host, &model_host, &policy_host, &installer_host, &mcp_host);
        if (json.get(item, "hostCapabilities")) |caps| {
            var list = std.array_list.Managed([]const u8).init(allocator);
            if (caps == .array) {
                for (caps.array.items) |cap| {
                    if (cap == .string) try list.append(cap.string);
                }
            }
            bindings.capabilities = try list.toOwnedSlice();
        }
        const installed = json.string(item, "installedContract");
        const doc_text = try json.stringify(allocator, document);
        var decision: []const u8 = "accepted";
        var skipped = std.array_list.Managed([]const u8).init(allocator);
        const assembled = portable.assembleBytes(allocator, doc_text, bindings, .{ .installed_contract = installed });
        switch (assembled) {
            .ok => |handle| {
                for (handle.report.skipped_mcp_servers) |server_id| try skipped.append(server_id);
                _ = handle.close();
            },
            .failed => |failure| {
                const code = failure.primaryCode();
                if (std.mem.eql(u8, code, "CONFIG_SCHEMA_INVALID")) {
                    decision = "schema-denied";
                } else if (std.mem.eql(u8, code, "CONFIG_CONTRACT_UNSUPPORTED")) {
                    decision = "contract-denied";
                } else if (std.mem.eql(u8, code, "CONFIG_CAPABILITY_UNSUPPORTED")) {
                    decision = "capability-denied";
                } else {
                    decision = "binding-denied";
                }
            },
        }
        var observed = std.json.ObjectMap.empty;
        try observed.put(allocator, "decision", .{ .string = decision });
        var skipped_values = std.json.Array.init(allocator);
        for (skipped.items) |server_id| try skipped_values.append(.{ .string = server_id });
        try observed.put(allocator, "skipped", .{ .array = skipped_values });
        const expected = json.get(item, "expect") orelse return error.MissingExpect;
        const case_id = json.string(item, "id") orelse "";
        if (!json.equals(.{ .object = observed }, expected)) {
            std.debug.print("scenario {s} mismatch decision={s} skipped={d}\n", .{ case_id, decision, skipped.items.len });
            return error.ScenarioMismatch;
        }
        scenarios += 1;
    }
    try support.check(scenarios == 8, "configuration scenario count");
    std.debug.print("SPEC04 config scenarios={d} passed\n", .{scenarios});
}

const LegacyModelHost = struct {
    calls: usize = 0,
    model_value: agent.Model = undefined,
    fn make(ctx: *anyopaque, _: []const u8, _: []const u8) anyerror!agent.Model {
        const self: *LegacyModelHost = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        return self.model_value;
    }
};

fn legacyIsolation(allocator: Allocator) !void {
    const minimal_text = try minimal04Text(allocator, &.{});
    const old_text = try std.mem.replaceOwned(u8, allocator, minimal_text, "0.4.0", "0.3.0");
    const old_diagnostics = try legacy_validation.validateText(allocator, old_text, false);
    try support.check(old_diagnostics.len == 0, "legacy 0.3.0 schema accepts 0.3.0 document");
    const legacy_static = try support.StaticModel.init(allocator, "done");
    var legacy_model = LegacyModelHost{ .model_value = legacy_static.model() };
    var tool_context: u8 = 0;
    const legacy_bindings = legacy_config.Bindings{
        .model_ctx = &legacy_model,
        .model_fn = LegacyModelHost.make,
        .tool_ctx = &tool_context,
        .tool_fn = struct {
            fn make(ctx: *anyopaque, name: []const u8, _: []const u8) anyerror!agent.Tool {
                return .{ .ctx = ctx, .name = name, .description = name, .invokeFn = ToolHost.invoke };
            }
        }.make,
        .policy_ctx = &tool_context,
        .policy_fn = struct {
            fn make(_: *anyopaque, _: []const u8) anyerror!agent.PolicyFn {
                return support.allowPolicy;
            }
        }.make,
        .capabilities = &.{"final-tool-reauthorization"},
    };
    const legacy_result = try legacy_config.load(allocator, old_text, legacy_bindings, .{});
    switch (legacy_result) {
        .ok => {},
        .diagnostics => |diagnostics| {
            std.debug.print("legacy 0.3.0 load rejected: {s}\n", .{if (diagnostics.len > 0) diagnostics[0].code else "none"});
            return error.LegacyAcceptedFailed;
        },
    }
    try support.check(legacy_model.calls == 1, "legacy 0.3.0 loader accepts 0.3.0 document");
    legacy_model.calls = 0;
    const rejected = try legacy_config.load(allocator, minimal_text, legacy_bindings, .{});
    var legacy_rejected = false;
    switch (rejected) {
        .ok => {},
        .diagnostics => |diagnostics| {
            for (diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, "CONFIG_CONTRACT_UNSUPPORTED")) legacy_rejected = true;
            }
        },
    }
    try support.check(legacy_rejected and legacy_model.calls == 0, "legacy 0.3.0 loader rejects 0.4.0 before model resolution");
    const new_diagnostics = schema.validateBytes(allocator, old_text, false);
    var new_rejected = false;
    for (new_diagnostics) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.code, "CONFIG_CONTRACT_UNSUPPORTED")) new_rejected = true;
    }
    try support.check(new_rejected, "new 0.4.0 loader rejects legacy contract");
    std.debug.print("SPEC04 legacy-0.3.0-isolation=1 passed\n", .{});
}

pub fn runConfigurationSuite(allocator: Allocator, spec_root: []const u8) !void {
    try runManifest(allocator, spec_root);
    try runScenarios(allocator, spec_root);
    try legacyIsolation(allocator);
}
