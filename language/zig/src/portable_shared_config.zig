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

pub const Bindings = struct {
    model_ctx: ?*anyopaque,
    model_fn: ModelFactory,
    tool_ctx: ?*anyopaque,
    tool_fn: ToolFactory,
    policy_ctx: ?*anyopaque,
    policy_fn: PolicyFactory,
    capabilities: []const []const u8,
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
    const model_node = json.get(agent_node, "model") orelse
        return fail(allocator, "assembly", "CONFIG_BINDING_UNRESOLVED", "agent.model");
    const model = bindings.model_fn(bindings.model_ctx orelse undefined,
        validation.textAt(model_node, "adapter"), validation.textAt(model_node, "model")) catch {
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
