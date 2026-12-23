const std = @import("std");
const agent = @import("agent.zig");
const json = @import("json.zig");
const validation = @import("portable_shared_validation.zig");

const Allocator = std.mem.Allocator;

pub const ModelFactory = *const fn (
    ctx: *anyopaque,
    adapter: []const u8,
    model: []const u8,
) anyerror!agent.Model;

pub const ToolFactory = *const fn (
    ctx: *anyopaque,
    name: []const u8,
    binding: []const u8,
) anyerror!agent.Tool;

pub const PolicyFactory = *const fn (
    ctx: *anyopaque,
    binding: []const u8,
) anyerror!agent.PolicyFn;

pub const ModelHints = struct {
    base_url: []const u8 = "",
    credential_env: []const u8 = "",
    timeout_ms: i64 = 0,
};

pub const ExtensionPlan = struct {
    id: []const u8,
    version: []const u8 = "",
    digest: []const u8 = "",
    permissions: []const []const u8 = &.{},
};

pub const ModelHintsFactory = *const fn (
    ctx: *anyopaque,
    adapter: []const u8,
    model: []const u8,
    hints: ModelHints,
) anyerror!agent.Model;

pub const ExtensionSupported = *const fn (ctx: *anyopaque, id: []const u8) bool;

pub const ExtensionResolve = *const fn (
    ctx: *anyopaque,
    id: []const u8,
    config: ?json.Json,
) bool;

pub const ExtensionPlanFactory = *const fn (
    ctx: *anyopaque,
    id: []const u8,
    config: ?json.Json,
) anyerror!ExtensionPlan;

pub const ExtensionInstall = *const fn (
    ctx: *anyopaque,
    plan: ExtensionPlan,
) anyerror!void;

pub const ExtensionActivate = *const fn (
    ctx: *anyopaque,
    plan: ExtensionPlan,
) anyerror!void;

pub const ExtensionCleanup = *const fn (
    ctx: *anyopaque,
    plan: ExtensionPlan,
) anyerror!void;

pub const MCPServerBinding = struct {
    id: []const u8 = "",
    binding: []const u8 = "",
    capabilities: []const []const u8 = &.{},
};

pub const MCPServerFactory = *const fn (
    ctx: *anyopaque,
    id: []const u8,
    binding: []const u8,
) anyerror!MCPServerBinding;

pub const Bindings = struct {
    model_ctx: ?*anyopaque,
    model_fn: ModelFactory,
    tool_ctx: ?*anyopaque,
    tool_fn: ToolFactory,
    policy_ctx: ?*anyopaque,
    policy_fn: PolicyFactory,
    capabilities: []const []const u8,
    model_hints_ctx: ?*anyopaque = null,
    model_hints_fn: ?ModelHintsFactory = null,
    extension_supported_ctx: ?*anyopaque = null,
    extension_supported_fn: ?ExtensionSupported = null,
    extension_resolve_ctx: ?*anyopaque = null,
    extension_resolve_fn: ?ExtensionResolve = null,
    extension_plan_ctx: ?*anyopaque = null,
    extension_plan_fn: ?ExtensionPlanFactory = null,
    extension_install_ctx: ?*anyopaque = null,
    extension_install_fn: ?ExtensionInstall = null,
    extension_activate_ctx: ?*anyopaque = null,
    extension_activate_fn: ?ExtensionActivate = null,
    extension_cleanup_ctx: ?*anyopaque = null,
    extension_cleanup_fn: ?ExtensionCleanup = null,
    mcp_ctx: ?*anyopaque = null,
    mcp_fn: ?MCPServerFactory = null,
};

pub const LoadOptions = struct {
    max_steps_ceiling: i64 = 0,
    host_allow_no_policy: bool = false,
};

pub const LoadResult = union(enum) {
    ok: agent.AgentOptions,
    diagnostics: []validation.Diagnostic,
};

fn fail(allocator: Allocator, stage: []const u8, code: []const u8,
    path: []const u8) !LoadResult {
    return .{ .diagnostics = try allocator.dupe(validation.Diagnostic, &.{
        .{ .stage = stage, .code = code, .path = path },
    }) };
}

fn modelHints(model_node: json.Json) ModelHints {
    var hints = ModelHints{};
    if (json.get(model_node, "baseUrl")) |value| {
        if (value == .string) hints.base_url = value.string;
    }
    if (json.get(model_node, "credentials")) |credentials| {
        if (json.get(credentials, "apiKeyEnv")) |value| {
            if (value == .string) hints.credential_env = value.string;
        }
    }
    if (validation.intAt(model_node, "timeoutMs")) |timeout| {
        hints.timeout_ms = timeout;
    }
    return hints;
}

fn failDiagnostic(allocator: Allocator, stage: []const u8, code: []const u8,
    path: []const u8) !?LoadResult {
    return try fail(allocator, stage, code, path);
}

const PendingExtension = struct {
    id: []const u8,
    config: ?json.Json,
    plan: ?ExtensionPlan,
};

fn collectExtensions(allocator: Allocator, root: json.Json, bindings: Bindings,
    pending: *std.array_list.Managed(PendingExtension)) !?LoadResult {
    const extensions = json.get(root, "extensions") orelse return null;
    if (extensions != .array) return null;
    const use_installer = bindings.extension_plan_fn != null;
    const use_fallback = bindings.extension_supported_fn != null or
        bindings.extension_resolve_fn != null;
    if (!use_installer and !use_fallback) return null;
    for (extensions.array.items) |extension| {
        const identifier = validation.textAt(extension, "id");
        const required = json.boolean(extension, "required", true);
        const config = json.get(extension, "config");
        if (bindings.extension_plan_fn) |plan_fn| {
            const plan = plan_fn(bindings.extension_plan_ctx orelse undefined,
                identifier, config) catch {
                if (required) {
                    return try failDiagnostic(allocator, "semantics",
                        "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
                }
                continue;
            };
            if (!std.mem.eql(u8, plan.id, identifier)) {
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            }
            pending.append(.{ .id = identifier, .config = config, .plan = plan }) catch {
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            };
            continue;
        }
        const supported = if (bindings.extension_supported_fn) |supported_fn|
            supported_fn(bindings.extension_supported_ctx orelse undefined, identifier)
        else
            false;
        if (!supported) {
            if (required) {
                return try failDiagnostic(allocator, "semantics",
                    "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
            }
            continue;
        }
        pending.append(.{ .id = identifier, .config = config, .plan = null }) catch {
            return try failDiagnostic(allocator, "assembly",
                "CONFIG_EXTENSION_UNRESOLVED", "extensions");
        };
    }
    return null;
}

fn cleanupExtensions(bindings: Bindings, plans: []const ExtensionPlan) void {
    const cleanup_fn = bindings.extension_cleanup_fn orelse return;
    var index = plans.len;
    while (index > 0) {
        index -= 1;
        cleanup_fn(bindings.extension_cleanup_ctx orelse undefined,
            plans[index]) catch {};
    }
}

fn runExtensions(allocator: Allocator, bindings: Bindings,
    pending: []const PendingExtension) !?LoadResult {
    var activated = std.array_list.Managed(ExtensionPlan).init(allocator);
    for (pending) |entry| {
        if (entry.plan) |plan| {
            const install_fn = bindings.extension_install_fn orelse
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            install_fn(bindings.extension_install_ctx orelse undefined, plan) catch {
                cleanupExtensions(bindings, activated.items);
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            };
            const activate_fn = bindings.extension_activate_fn orelse
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            activate_fn(bindings.extension_activate_ctx orelse undefined, plan) catch {
                activated.append(plan) catch {};
                cleanupExtensions(bindings, activated.items);
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            };
            activated.append(plan) catch {};
        } else if (bindings.extension_resolve_fn) |resolve_fn| {
            if (!resolve_fn(bindings.extension_resolve_ctx orelse undefined,
                entry.id, entry.config)) {
                return try failDiagnostic(allocator, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            }
        }
    }
    return null;
}

pub fn load(allocator: Allocator, text: []const u8, bindings: Bindings,
    options: LoadOptions) !LoadResult {
    const parsed = try validation.parseTextPublic(allocator, text);
    if (parsed.diagnostics.len > 0) return .{ .diagnostics = parsed.diagnostics };
    const root = parsed.root.?;
    const checked = try validation.validateDocument(allocator, root, options.host_allow_no_policy);
    if (checked.len > 0) return .{ .diagnostics = checked };
    if (!std.mem.eql(u8, validation.textAt(root, "contractVersion"),
        validation.shared_contract_version)) {
        return fail(allocator, "assembly", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion");
    }
    const agent_node = json.get(root, "agent") orelse
        return fail(allocator, "assembly", "CONFIG_SCHEMA_INVALID", "agent");
    var steps: i64 = validation.shared_default_max_steps;
    if (json.get(agent_node, "limits")) |limits| {
        if (validation.intAt(limits, "maxSteps")) |value| steps = value;
    }
    if (options.max_steps_ceiling > 0 and steps > options.max_steps_ceiling) {
        return fail(allocator, "assembly", "CONFIG_MAX_STEPS_CEILING", "agent.limits.maxSteps");
    }
    if (json.get(agent_node, "requirements")) |requirements| {
        for (requirements.array.items) |requirement| {
            if (requirement != .string or
                !validation.containsValue(bindings.capabilities, requirement.string)) {
                return fail(allocator, "assembly", "CONFIG_CAPABILITY_UNSUPPORTED",
                    "agent.requirements");
            }
        }
    }
    if (json.get(root, "mcpServers")) |servers| {
        if (servers == .array) {
            for (servers.array.items) |server| {
                const identifier = validation.textAt(server, "id");
                const server_binding = validation.textAt(server, "binding");
                const required = json.boolean(server, "required", true);
                var instance = MCPServerBinding{};
                if (bindings.mcp_fn) |factory| {
                    instance = factory(bindings.mcp_ctx orelse undefined,
                        identifier, server_binding) catch MCPServerBinding{};
                }
                if (!std.mem.eql(u8, instance.id, identifier) or
                    !std.mem.eql(u8, instance.binding, server_binding))
                {
                    if (required) {
                        return fail(allocator, "binding", "CONFIG_BINDING_UNRESOLVED",
                            "mcpServers");
                    }
                    continue;
                }
                var missing = false;
                if (json.get(server, "capabilities")) |capabilities| {
                    for (capabilities.array.items) |capability| {
                        if (capability != .string or
                            !validation.containsValue(instance.capabilities, capability.string))
                        {
                            missing = true;
                            break;
                        }
                    }
                }
                if (missing) {
                    if (required) {
                        return fail(allocator, "binding", "CONFIG_BINDING_UNRESOLVED",
                            "mcpServers.capabilities");
                    }
                    continue;
                }
            }
        }
    }
    var pending_extensions = std.array_list.Managed(PendingExtension).init(allocator);
    if (try collectExtensions(allocator, root, bindings, &pending_extensions)) |result| {
        return result;
    }
    const model_node = json.get(agent_node, "model") orelse
        return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model");
    const adapter = validation.textAt(model_node, "adapter");
    const model_name = validation.textAt(model_node, "model");
    const model = if (bindings.model_hints_fn) |hints_fn|
        hints_fn(bindings.model_hints_ctx orelse undefined, adapter, model_name,
            modelHints(model_node)) catch {
            return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model");
        }
    else
        bindings.model_fn(bindings.model_ctx orelse undefined, adapter, model_name) catch {
            return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model");
        };
    var binding_by_name = std.StringHashMap([]const u8).init(allocator);
    var declared = std.array_list.Managed([]const u8).init(allocator);
    if (json.get(agent_node, "tools")) |tools| {
        for (tools.array.items) |tool| {
            const name = validation.textAt(tool, "name");
            declared.append(name) catch {};
            binding_by_name.put(name, validation.textAt(tool, "binding")) catch {};
        }
    }
    const governance = json.get(agent_node, "governance") orelse
        return fail(allocator, "assembly", "CONFIG_SCHEMA_INVALID", "agent.governance");
    const scope = json.get(governance, "toolScope") orelse
        return fail(allocator, "assembly", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope");
    const scope_mode = validation.textAt(scope, "mode");
    var allowed = std.array_list.Managed([]const u8).init(allocator);
    if (std.mem.eql(u8, scope_mode, "named")) {
        for (json.array(scope, "names")) |name| {
            if (name == .string) allowed.append(name.string) catch {};
        }
    } else if (std.mem.eql(u8, scope_mode, "all-registered")) {
        for (declared.items) |name| allowed.append(name) catch {};
    } else if (!std.mem.eql(u8, scope_mode, "none")) {
        return fail(allocator, "assembly", "CONFIG_SCHEMA_INVALID", "agent.governance.toolScope");
    }
    var registry = agent.Registry.init(allocator);
    for (allowed.items) |name| {
        const binding = binding_by_name.get(name) orelse "";
        const tool = bindings.tool_fn(bindings.tool_ctx orelse undefined, name, binding) catch {
            return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.tools");
        };
        if (!std.mem.eql(u8, tool.name, name)) {
            return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.tools");
        }
        registry.register(tool) catch {
            return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.tools");
        };
    }
    const registry_ptr = try allocator.create(agent.Registry);
    registry_ptr.* = registry;
    const policy_node = json.get(governance, "policy") orelse
        return fail(allocator, "assembly", "CONFIG_SCHEMA_INVALID", "agent.governance.policy");
    const policy_mode = validation.textAt(policy_node, "mode");
    var policy: ?agent.PolicyFn = null;
    if (std.mem.eql(u8, policy_mode, "required")) {
        policy = bindings.policy_fn(bindings.policy_ctx orelse undefined,
            validation.textAt(policy_node, "binding")) catch {
            return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED",
                "agent.governance.policy");
        };
    } else if (std.mem.eql(u8, policy_mode, "none") and !options.host_allow_no_policy) {
        return fail(allocator, "semantics", "CONFIG_POLICY_NOT_PERMITTED",
            "agent.governance.policy");
    }
    if (try runExtensions(allocator, bindings, pending_extensions.items)) |result| {
        return result;
    }
    return .{ .ok = agent.AgentOptions{
        .model = model,
        .tools = registry_ptr,
        .policy = policy,
        .policy_ctx = bindings.policy_ctx orelse undefined,
        .max_steps = steps,
        .allowed_tools = allowed.items,
        .require_policy = std.mem.eql(u8, policy_mode, "required"),
        .require_tool_scope = allowed.items.len > 0,
    } };
}
