const std = @import("std");
const agent = @import("../agent.zig");
const candidate = @import("../candidate.zig");
const json = @import("../json.zig");
const models = @import("../models.zig");
const schema = @import("schema.zig");
const strict = @import("strict_json.zig");
const spec = @import("spec.zig");
const sync = @import("sync.zig");

const Allocator = std.mem.Allocator;

pub const Diagnostic = schema.Diagnostic;

pub const ModelHints = struct {
    base_url: []const u8 = "",
    credential_env: []const u8 = "",
    timeout_ms: i64 = 0,
};

pub const ModelFactory = *const fn (
    ctx: *anyopaque,
    adapter: []const u8,
    model: []const u8,
    hints: ModelHints,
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

pub const CapabilityCheck = *const fn (ctx: *anyopaque, capability: []const u8) bool;

pub const ExtensionSupport = *const fn (ctx: *anyopaque, id: []const u8) bool;

pub const ExtensionPlan = struct {
    id: []const u8,
    version: []const u8 = "1.0.0",
    digest: []const u8 = "",
};

pub const ExtensionPlanFn = *const fn (ctx: *anyopaque, id: []const u8, config: json.Json) anyerror!ExtensionPlan;
pub const ExtensionVerifyFn = *const fn (ctx: *anyopaque, plan: ExtensionPlan) anyerror!bool;
pub const ExtensionInstallFn = *const fn (ctx: *anyopaque, allocator: Allocator, plan: ExtensionPlan) anyerror!?*anyopaque;
pub const ExtensionActivateFn = *const fn (ctx: *anyopaque, resource: *anyopaque) anyerror!void;
pub const ExtensionCleanupFn = *const fn (ctx: *anyopaque, resource: *anyopaque) anyerror!void;

pub const ExtensionInstaller = struct {
    plan_ctx: ?*anyopaque = null,
    plan_fn: ?ExtensionPlanFn = null,
    verify_ctx: ?*anyopaque = null,
    verify_fn: ?ExtensionVerifyFn = null,
    install_ctx: ?*anyopaque = null,
    install_fn: ?ExtensionInstallFn = null,
    activate_ctx: ?*anyopaque = null,
    activate_fn: ?ExtensionActivateFn = null,
    cleanup_ctx: ?*anyopaque = null,
    cleanup_fn: ?ExtensionCleanupFn = null,

    pub fn isComplete(self: ExtensionInstaller) bool {
        return self.plan_fn != null and self.verify_fn != null and self.install_fn != null and
            self.activate_fn != null and self.cleanup_fn != null;
    }
};

pub const McpOpenFn = *const fn (
    ctx: *anyopaque,
    allocator: Allocator,
    resource_out: *?*anyopaque,
    partial_out: *?*anyopaque,
) anyerror!void;

pub const McpCloseFn = *const fn (ctx: *anyopaque, resource: *anyopaque) anyerror!void;

pub const McpPlan = struct {
    id: []const u8 = "",
    binding: []const u8 = "",
    capabilities: []const []const u8 = &.{},
    open_ctx: ?*anyopaque = null,
    open_fn: ?McpOpenFn = null,
    close_ctx: ?*anyopaque = null,
    close_fn: ?McpCloseFn = null,
    borrowed: ?*anyopaque = null,
};

pub const McpPlannerFn = *const fn (ctx: *anyopaque, id: []const u8, binding: []const u8) anyerror!?McpPlan;

pub const McpServerEntry = struct {
    key: []const u8,
    plan: McpPlan,
};

pub const Bindings = struct {
    model_ctx: ?*anyopaque = null,
    model_fn: ?ModelFactory = null,
    tool_ctx: ?*anyopaque = null,
    tool_fn: ?ToolFactory = null,
    policy_ctx: ?*anyopaque = null,
    policy_fn: ?PolicyFactory = null,
    capabilities: []const []const u8 = &.{"final-tool-reauthorization"},
    supports_capability_ctx: ?*anyopaque = null,
    supports_capability_fn: ?CapabilityCheck = null,
    mcp_ctx: ?*anyopaque = null,
    mcp_planner_fn: ?McpPlannerFn = null,
    mcp_servers: []const McpServerEntry = &.{},
    supports_extension_ctx: ?*anyopaque = null,
    supports_extension_fn: ?ExtensionSupport = null,
    installer: ?ExtensionInstaller = null,
};

pub const Failure = struct {
    diagnostics: []const Diagnostic = &.{},
    cleanup_diagnostics: []const Diagnostic = &.{},
    report: ?*Report = null,

    pub fn primaryCode(self: Failure) []const u8 {
        return if (self.diagnostics.len > 0) self.diagnostics[0].code else "";
    }
};

pub const Report = struct {
    skipped_mcp_servers: []const []const u8 = &.{},
    mcp_servers: []const []const u8 = &.{},
    skipped_extensions: []const []const u8 = &.{},
    extensions: []const []const u8 = &.{},
    revision: []const u8 = "",
};

const Lease = struct {
    mutex: sync.Mutex = .{},
    close_ctx: ?*anyopaque = null,
    close_fn: ?McpCloseFn = null,
    cleanup_timeout_ms: i64,
    resource: ?*anyopaque = null,
    open_error: ?anyerror = null,
    open_finished: bool = false,
    release_requested: bool = false,
    close_started: bool = false,
    close_finished: bool = false,
    close_error: ?anyerror = null,
    close_thread: ?std.Thread = null,
};

const LeaseCloseResult = enum { ok, failed, incomplete };

fn leaseCloseThread(lease: *Lease, resource: ?*anyopaque) void {
    var close_error: ?anyerror = null;
    if (resource != null) {
        if (lease.close_fn) |close_fn| {
            close_fn(lease.close_ctx orelse undefined, resource.?) catch |err| {
                close_error = err;
            };
        }
    }
    lease.mutex.lock();
    lease.close_error = close_error;
    lease.close_finished = true;
    lease.mutex.unlock();
}

fn startCloseLocked(lease: *Lease) void {
    if (!lease.release_requested or !lease.open_finished or lease.close_started) return;
    lease.close_started = true;
    if (lease.resource == null) {
        lease.close_finished = true;
        return;
    }
    if (lease.close_fn == null) {
        lease.close_finished = true;
        return;
    }
    const thread = std.Thread.spawn(.{}, leaseCloseThread, .{ lease, lease.resource }) catch {
        leaseCloseThread(lease, lease.resource);
        return;
    };
    lease.close_thread = thread;
}

fn leaseReleaseBounded(lease: *Lease) LeaseCloseResult {
    lease.mutex.lock();
    lease.release_requested = true;
    startCloseLocked(lease);
    lease.mutex.unlock();
    const deadline = sync.nowMs() + lease.cleanup_timeout_ms;
    while (true) {
        lease.mutex.lock();
        const finished = lease.close_finished;
        const started = lease.close_started;
        const err = lease.close_error;
        lease.mutex.unlock();
        if (finished) return if (err != null) .failed else .ok;
        if (sync.nowMs() >= deadline) return .incomplete;
        _ = started;
        sync.sleepMs(1);
    }
}

const LifetimeEntry = struct {
    path: []const u8,
    lease: ?*Lease = null,
    attempted: bool = false,
};

const Lifetime = struct {
    allocator: Allocator,
    cleanup_timeout_ms: i64,
    entries: std.array_list.Managed(LifetimeEntry),
    released: bool = false,
    release_cache: []const Diagnostic = &.{},
    mutex: sync.Mutex = .{},

    fn init(allocator: Allocator, cleanup_timeout_ms: i64) Lifetime {
        return .{
            .allocator = allocator,
            .cleanup_timeout_ms = cleanup_timeout_ms,
            .entries = std.array_list.Managed(LifetimeEntry).init(allocator),
        };
    }

    fn openOwned(
        self: *Lifetime,
        path: []const u8,
        open_timeout_ms: i64,
        open_ctx: ?*anyopaque,
        open_fn: *const fn (ctx: ?*anyopaque, allocator: Allocator, resource_out: *?*anyopaque, partial_out: *?*anyopaque) anyerror!void,
        close_ctx: ?*anyopaque,
        close_fn: ?McpCloseFn,
    ) !void {
        const lease = try self.allocator.create(Lease);
        lease.* = .{ .close_ctx = close_ctx, .close_fn = close_fn, .cleanup_timeout_ms = self.cleanup_timeout_ms };
        try self.entries.append(.{ .path = path, .lease = lease });
        const thread = std.Thread.spawn(.{}, leaseOpenThread, .{ lease, open_ctx, open_fn }) catch {
            leaseOpenThread(lease, open_ctx, open_fn);
            return error.OpenFailed;
        };
        const deadline = sync.nowMs() + open_timeout_ms;
        while (true) {
            lease.mutex.lock();
            const finished = lease.open_finished;
            const open_err = lease.open_error;
            const resource = lease.resource;
            lease.mutex.unlock();
            if (finished) {
                thread.join();
                if (open_err != null or resource == null) {
                    lease.mutex.lock();
                    lease.release_requested = true;
                    startCloseLocked(lease);
                    lease.mutex.unlock();
                    return error.OpenFailed;
                }
                return;
            }
            if (sync.nowMs() >= deadline) {
                lease.mutex.lock();
                lease.release_requested = true;
                lease.mutex.unlock();
                thread.detach();
                return error.OpenTimeout;
            }
            sync.sleepMs(1);
        }
    }

    fn release(self: *Lifetime) []const Diagnostic {
        self.mutex.lock();
        if (self.released) {
            const cache = self.release_cache;
            self.mutex.unlock();
            return cache;
        }
        self.released = true;
        self.mutex.unlock();
        var diagnostics = std.array_list.Managed(Diagnostic).init(self.allocator);
        var index = self.entries.items.len;
        while (index > 0) {
            index -= 1;
            const entry = &self.entries.items[index];
            if (entry.attempted or entry.lease == null) continue;
            entry.attempted = true;
            const result = leaseReleaseBounded(entry.lease.?);
            switch (result) {
                .ok => {},
                .failed => diagnostics.append(.{ .stage = "binding", .code = "CONFIG_CLEANUP_FAILED", .path = entry.path, .message = "candidate resource cleanup failed" }) catch {},
                .incomplete => diagnostics.append(.{ .stage = "binding", .code = "CONFIG_CLEANUP_INCOMPLETE", .path = entry.path, .message = "candidate resource cleanup did not complete" }) catch {},
            }
        }
        self.release_cache = diagnostics.toOwnedSlice() catch &.{};
        return self.release_cache;
    }
};

fn leaseOpenThread(
    lease: *Lease,
    open_ctx: ?*anyopaque,
    open_fn: *const fn (ctx: ?*anyopaque, allocator: Allocator, resource_out: *?*anyopaque, partial_out: *?*anyopaque) anyerror!void,
) void {
    var resource: ?*anyopaque = null;
    var partial: ?*anyopaque = null;
    var open_err: ?anyerror = null;
    open_fn(open_ctx, std.heap.smp_allocator, &resource, &partial) catch |err| {
        open_err = err;
    };
    lease.mutex.lock();
    if (open_err != null) {
        lease.resource = partial;
        lease.open_error = open_err;
        lease.release_requested = true;
    } else {
        lease.resource = resource;
        lease.open_error = null;
    }
    lease.open_finished = true;
    startCloseLocked(lease);
    lease.mutex.unlock();
}

const McpEntry = struct {
    id: []const u8,
    path: []const u8,
    plan: McpPlan,
};

const ExtensionEntry = struct {
    plan: ExtensionPlan,
};

pub const AssemblyHandle = struct {
    allocator: Allocator,
    candidate_instance: *candidate.Candidate,
    lifetime: *Lifetime,
    report: *Report,
    revision: []const u8,
    definition_digest: []const u8,
    closed: bool = false,
    mutex: sync.Mutex = .{},

    pub fn run(self: *AssemblyHandle, allocator: Allocator, session: models.Session, prompt: []const u8) !candidate.Outcome {
        self.mutex.lock();
        const is_closed = self.closed;
        self.mutex.unlock();
        if (is_closed) {
            return .{ .failed = .{
                .code = "AGENT_INVALID_OPTIONS",
                .category = "configuration",
                .operation = "run.validate",
            } };
        }
        return self.candidate_instance.run(allocator, session, prompt);
    }

    pub fn close(self: *AssemblyHandle) []const Diagnostic {
        self.mutex.lock();
        self.closed = true;
        self.mutex.unlock();
        return self.lifetime.release();
    }

    pub fn release(self: *AssemblyHandle) []const Diagnostic {
        return self.close();
    }

    pub fn dispose(self: *AssemblyHandle) []const Diagnostic {
        return self.close();
    }
};

pub const AssemblyResult = union(enum) {
    ok: *AssemblyHandle,
    failed: Failure,
};

fn makeFailure(allocator: Allocator, stage: []const u8, code: []const u8, path: []const u8, message: []const u8) Failure {
    const list = allocator.alloc(Diagnostic, 1) catch return .{};
    list[0] = .{ .stage = stage, .code = code, .path = path, .message = message };
    return .{ .diagnostics = list };
}

fn containsString(values: []const []const u8, target: []const u8) bool {
    for (values) |value| {
        if (std.mem.eql(u8, value, target)) return true;
    }
    return false;
}

fn strOf(node: json.Json, key: []const u8) []const u8 {
    return json.string(node, key) orelse "";
}

fn isObject(node: json.Json) bool {
    return node == .object;
}

const McpExtensionAdapter = struct {
    ctx: ?*anyopaque,
    func: *const fn (ctx: ?*anyopaque, allocator: Allocator, resource_out: *?*anyopaque, partial_out: *?*anyopaque) anyerror!void,
};

const PlanState = struct {
    allocator: Allocator,
    model: ?agent.Model = null,
    registry: ?*agent.Registry = null,
    policy: ?agent.PolicyFn = null,
    policy_ctx: ?*anyopaque = null,
    scope_names: []const []const u8 = &.{},
    max_steps: i64 = 8,
    mcp_entries: []const McpEntry = &.{},
    extensions: []const ExtensionEntry = &.{},
    installer: ?ExtensionInstaller = null,
    effective_no_policy: bool = false,
    report: *Report,
};

fn toolArray(agent_node: json.Json) []const json.Json {
    const tools = json.get(agent_node, "tools") orelse return &.{};
    if (tools != .array) return &.{};
    return tools.array.items;
}

fn preflightMcp(
    allocator: Allocator,
    document: json.Json,
    bindings: Bindings,
    report: *Report,
) union(enum) { ok: []const McpEntry, failed: Failure } {
    var entries = std.array_list.Managed(McpEntry).init(allocator);
    var servers = std.array_list.Managed([]const u8).init(allocator);
    var skipped = std.array_list.Managed([]const u8).init(allocator);
    const servers_node = json.get(document, "mcpServers") orelse {
        report.mcp_servers = &.{};
        report.skipped_mcp_servers = &.{};
        return .{ .ok = &.{} };
    };
    if (servers_node != .array) return .{ .ok = &.{} };
    for (servers_node.array.items, 0..) |raw_server, index| {
        if (raw_server != .object) continue;
        const id = strOf(raw_server, "id");
        const binding_id = strOf(raw_server, "binding");
        const required = json.boolean(raw_server, "required", true);
        const path = std.fmt.allocPrint(allocator, "mcpServers[{d}]", .{index}) catch "mcpServers";
        var plan: ?McpPlan = null;
        var absent = false;
        if (bindings.mcp_planner_fn) |planner| {
            if (planner(bindings.mcp_ctx orelse undefined, id, binding_id)) |resolved_plan| {
                plan = resolved_plan;
            } else |err| {
                if (err == error.McpAbsent) {
                    absent = true;
                } else {
                    return .{ .failed = makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", path, "MCP binding could not be resolved") };
                }
            }
            if (plan == null) absent = true;
        } else {
            var found: ?McpPlan = null;
            for (bindings.mcp_servers) |entry| {
                if (std.mem.eql(u8, entry.key, binding_id)) {
                    found = entry.plan;
                    break;
                }
            }
            if (found == null) {
                for (bindings.mcp_servers) |entry| {
                    if (std.mem.eql(u8, entry.key, id)) {
                        found = entry.plan;
                        break;
                    }
                }
            }
            if (found == null) absent = true else plan = found;
        }
        if (absent) {
            if (required) {
                return .{ .failed = makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", path, "required MCP binding is absent") };
            }
            skipped.append(id) catch {};
            continue;
        }
        const resolved = plan orelse {
            return .{ .failed = makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", path, "MCP binding is absent") };
        };
        if (!std.mem.eql(u8, resolved.id, id) or !std.mem.eql(u8, resolved.binding, binding_id)) {
            return .{ .failed = makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", path, "MCP binding identity mismatch") };
        }
        if (json.get(raw_server, "capabilities")) |caps| {
            if (caps == .array) {
                for (caps.array.items) |cap| {
                    if (cap != .string) continue;
                    if (!containsString(resolved.capabilities, cap.string)) {
                        const cap_path = std.fmt.allocPrint(allocator, "{s}.capabilities", .{path}) catch path;
                        return .{ .failed = makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", cap_path, "MCP capability is unsupported") };
                    }
                }
            }
        }
        entries.append(.{ .id = id, .path = path, .plan = resolved }) catch {};
        servers.append(id) catch {};
    }
    report.mcp_servers = servers.toOwnedSlice() catch &.{};
    report.skipped_mcp_servers = skipped.toOwnedSlice() catch &.{};
    return .{ .ok = entries.toOwnedSlice() catch &.{} };
}

fn extensionSupported(id: []const u8, bindings: Bindings) bool {
    if (bindings.supports_extension_fn) |check| {
        return check(bindings.supports_extension_ctx orelse undefined, id);
    }
    return bindings.installer != null;
}

fn preflightExtensions(
    allocator: Allocator,
    document: json.Json,
    bindings: Bindings,
    report: *Report,
) union(enum) { ok: []const ExtensionEntry, failed: Failure } {
    var items = std.array_list.Managed(ExtensionEntry).init(allocator);
    var activated = std.array_list.Managed([]const u8).init(allocator);
    var skipped = std.array_list.Managed([]const u8).init(allocator);
    const extensions_node = json.get(document, "extensions") orelse {
        report.extensions = &.{};
        report.skipped_extensions = &.{};
        return .{ .ok = &.{} };
    };
    if (extensions_node != .array) return .{ .ok = &.{} };
    const installer_opt = bindings.installer;
    for (extensions_node.array.items) |raw_ext| {
        if (raw_ext != .object) continue;
        const id = strOf(raw_ext, "id");
        const required = json.boolean(raw_ext, "required", true);
        if (!extensionSupported(id, bindings)) {
            if (required) {
                return .{ .failed = makeFailure(allocator, "semantics", "CONFIG_EXTENSION_UNSUPPORTED", "extensions", "required extension is unsupported") };
            }
            skipped.append(id) catch {};
            continue;
        }
        const installer = installer_opt orelse {
            return .{ .failed = makeFailure(allocator, "binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", "extensions", "extension lifecycle is unsupported") };
        };
        if (!installer.isComplete()) {
            return .{ .failed = makeFailure(allocator, "binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", "extensions", "extension lifecycle is incomplete") };
        }
        var config_node = json.get(raw_ext, "config") orelse json.Json{ .object = std.json.ObjectMap.empty };
        if (config_node != .object) config_node = .{ .object = std.json.ObjectMap.empty };
        const config_copy = json.clone(allocator, config_node) catch config_node;
        const plan_fn = installer.plan_fn.?;
        const plan = plan_fn(installer.plan_ctx orelse undefined, id, config_copy) catch {
            if (required) {
                return .{ .failed = makeFailure(allocator, "semantics", "CONFIG_EXTENSION_UNSUPPORTED", "extensions", "required extension plan failed") };
            }
            skipped.append(id) catch {};
            continue;
        };
        if (!std.mem.eql(u8, plan.id, id)) {
            return .{ .failed = makeFailure(allocator, "binding", "CONFIG_EXTENSION_UNRESOLVED", "extensions", "extension plan identity mismatch") };
        }
        const verify_fn = installer.verify_fn.?;
        const verified = verify_fn(installer.verify_ctx orelse undefined, plan) catch false;
        if (!verified) {
            return .{ .failed = makeFailure(allocator, "binding", "CONFIG_EXTENSION_UNRESOLVED", "extensions", "extension verification failed") };
        }
        items.append(.{ .plan = plan }) catch {};
        activated.append(id) catch {};
    }
    report.extensions = activated.toOwnedSlice() catch &.{};
    report.skipped_extensions = skipped.toOwnedSlice() catch &.{};
    return .{ .ok = items.toOwnedSlice() catch &.{} };
}

const ExtensionOpenCtx = struct {
    installer: ExtensionInstaller,
    plan: ExtensionPlan,
};

fn extensionOpen(
    ctx: ?*anyopaque,
    allocator: Allocator,
    resource_out: *?*anyopaque,
    partial_out: *?*anyopaque,
) anyerror!void {
    const self: *ExtensionOpenCtx = @ptrCast(@alignCast(ctx.?));
    const resource = (self.installer.install_fn.?)(self.installer.install_ctx orelse undefined, allocator, self.plan) catch |err| {
        return err;
    };
    if (resource == null) return error.NoOwnedResource;
    (self.installer.activate_fn.?)(self.installer.activate_ctx orelse undefined, resource.?) catch |err| {
        partial_out.* = resource;
        return err;
    };
    resource_out.* = resource;
}

const McpOpenCtx = struct {
    plan: McpPlan,
};

fn mcpOpen(
    ctx: ?*anyopaque,
    allocator: Allocator,
    resource_out: *?*anyopaque,
    partial_out: *?*anyopaque,
) anyerror!void {
    const self: *McpOpenCtx = @ptrCast(@alignCast(ctx.?));
    const open_fn = self.plan.open_fn orelse return;
    try open_fn(self.plan.open_ctx orelse undefined, allocator, resource_out, partial_out);
}

fn mcpCloseAdapter(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
    const self: *McpOpenCtx = @ptrCast(@alignCast(ctx));
    const close_fn = self.plan.close_fn orelse return;
    try close_fn(self.plan.close_ctx orelse undefined, resource);
}

fn extensionCleanupAdapter(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
    const self: *ExtensionOpenCtx = @ptrCast(@alignCast(ctx));
    try (self.installer.cleanup_fn.?)(self.installer.cleanup_ctx orelse undefined, resource);
}

fn mcpOpenCtxOpen(
    ctx: ?*anyopaque,
    allocator: Allocator,
    resource_out: *?*anyopaque,
    partial_out: *?*anyopaque,
) anyerror!void {
    return mcpOpen(ctx, allocator, resource_out, partial_out);
}

fn extOpenCtxOpen(
    ctx: ?*anyopaque,
    allocator: Allocator,
    resource_out: *?*anyopaque,
    partial_out: *?*anyopaque,
) anyerror!void {
    return extensionOpen(ctx, allocator, resource_out, partial_out);
}

pub const AssembleOptions = struct {
    host_allow_no_policy: bool = false,
    allow_no_policy: bool = false,
    installed_contract: ?[]const u8 = null,
    max_steps_ceiling: i64 = 0,
    open_timeout_ms: i64 = 5000,
    cleanup_timeout_ms: i64 = 1000,
};

pub fn assembleBytes(allocator: Allocator, bytes: []const u8, bindings: Bindings, options: AssembleOptions) AssemblyResult {
    if (options.open_timeout_ms <= 0 or options.cleanup_timeout_ms <= 0) {
        return .{ .failed = makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "", "candidate preparation bounds are unavailable") };
    }
    if (bytes.len > spec.MAX_INPUT_BYTES) {
        return .{ .failed = makeFailure(allocator, "parse", "CONFIG_JSON_TOO_LARGE", "config", "input limit exceeded") };
    }
    const revision = strict.sha256HexBytes(allocator, bytes) catch "";
    const report = allocator.create(Report) catch return .{ .failed = makeFailure(allocator, "binding", "CONFIG_ASSEMBLY_FAILED", "agent", "allocation failed") };
    report.* = .{ .revision = revision };
    const lifetime = allocator.create(Lifetime) catch return .{ .failed = makeFailure(allocator, "binding", "CONFIG_ASSEMBLY_FAILED", "agent", "allocation failed") };
    lifetime.* = Lifetime.init(allocator, options.cleanup_timeout_ms);

    return assembleWithReport(allocator, bytes, bindings, options, report, lifetime, revision);
}

fn failWithCleanup(allocator: Allocator, lifetime: *Lifetime, report: *Report, failure: Failure) AssemblyResult {
    const cleanup = lifetime.release();
    var combined = std.array_list.Managed(Diagnostic).init(allocator);
    for (failure.diagnostics) |item| combined.append(item) catch {};
    for (cleanup) |item| combined.append(item) catch {};
    return .{ .failed = .{
        .diagnostics = combined.toOwnedSlice() catch failure.diagnostics,
        .cleanup_diagnostics = cleanup,
        .report = report,
    } };
}

fn assembleWithReport(
    allocator: Allocator,
    bytes: []const u8,
    bindings: Bindings,
    options: AssembleOptions,
    report: *Report,
    lifetime: *Lifetime,
    revision: []const u8,
) AssemblyResult {
    const parsed = strict.parseStrictDocument(allocator, bytes);
    const document = switch (parsed) {
        .err => |info| {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "parse", info.code, "config", info.message));
        },
        .ok => |doc| doc,
    };
    const effective_no_policy = options.host_allow_no_policy or options.allow_no_policy;
    const diagnostics = schema.validateDocument(allocator, document, effective_no_policy);
    if (diagnostics.len > 0) {
        return failWithCleanup(allocator, lifetime, report, .{ .diagnostics = diagnostics, .report = report });
    }
    const expected_contract = options.installed_contract orelse spec.CONTRACT_VERSION;
    if (!std.mem.eql(u8, expected_contract, spec.CONTRACT_VERSION) or
        !std.mem.eql(u8, strOf(document, "contractVersion"), expected_contract))
    {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "semantics", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion", "execution contract is not supported by this implementation"));
    }
    const agent_node = json.get(document, "agent") orelse {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "schema", "CONFIG_SCHEMA_INVALID", "agent", "agent is required"));
    };
    const limits_node = json.get(agent_node, "limits") orelse json.Json{ .object = std.json.ObjectMap.empty };
    var max_steps: i64 = 8;
    if (schema.isPortableInt(json.get(limits_node, "maxSteps"), 1)) max_steps = json.get(limits_node, "maxSteps").?.integer;
    if (options.max_steps_ceiling != 0) {
        if (options.max_steps_ceiling < 1 or options.max_steps_ceiling > spec.MAX_PORTABLE_INT) {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "semantics", "CONFIG_HOST_LIMIT_INVALID", "agent.limits.maxSteps", "host step ceiling is invalid"));
        }
        if (max_steps > options.max_steps_ceiling) {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "semantics", "CONFIG_LIMIT_EXCEEDS_CEILING", "agent.limits.maxSteps", "configured maxSteps exceeds host ceiling"));
        }
    }

    const mcp_result = preflightMcp(allocator, document, bindings, report);
    const mcp_entries = switch (mcp_result) {
        .failed => |failure| return failWithCleanup(allocator, lifetime, report, failure),
        .ok => |entries| entries,
    };

    if (json.get(agent_node, "requirements")) |requirements| {
        if (requirements == .array) {
            for (requirements.array.items) |req| {
                if (req != .string) continue;
                var supported = containsString(bindings.capabilities, req.string);
                if (bindings.supports_capability_fn) |check| {
                    supported = check(bindings.supports_capability_ctx orelse undefined, req.string);
                }
                if (!supported) {
                    return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "semantics", "CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements", "required host capability is unsupported"));
                }
            }
        }
    }

    const ext_result = preflightExtensions(allocator, document, bindings, report);
    const extension_entries = switch (ext_result) {
        .failed => |failure| return failWithCleanup(allocator, lifetime, report, failure),
        .ok => |entries| entries,
    };

    var registry = agent.Registry.init(allocator);
    const declared = toolArray(agent_node);
    for (declared) |raw_tool| {
        if (raw_tool != .object) continue;
        const name = strOf(raw_tool, "name");
        const binding = strOf(raw_tool, "binding");
        const tool_fn = bindings.tool_fn orelse {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.tools", "tool binding factory is missing"));
        };
        const tool = tool_fn(bindings.tool_ctx orelse undefined, name, binding) catch {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.tools", "tool binding failed"));
        };
        if (!std.mem.eql(u8, tool.name, name)) {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.tools", "tool binding identity mismatch"));
        }
        registry.register(tool) catch {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.tools", "tool registration failed"));
        };
    }
    const registry_ptr = allocator.create(agent.Registry) catch {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_ASSEMBLY_FAILED", "agent", "allocation failed"));
    };
    registry_ptr.* = registry;

    const governance = json.get(agent_node, "governance") orelse json.Json{ .object = std.json.ObjectMap.empty };
    const policy_node = json.get(governance, "policy") orelse json.Json{ .object = std.json.ObjectMap.empty };
    const policy_mode = strOf(policy_node, "mode");
    var policy: ?agent.PolicyFn = null;
    if (std.mem.eql(u8, policy_mode, "required")) {
        const policy_fn = bindings.policy_fn orelse {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.governance.policy", "policy binding factory is missing"));
        };
        policy = policy_fn(bindings.policy_ctx orelse undefined, strOf(policy_node, "binding")) catch {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.governance.policy", "policy binding failed"));
        };
    } else if (!effective_no_policy) {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "semantics", "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy.mode", "no-policy mode requires a trusted host opt-in"));
    }

    const model_node = json.get(agent_node, "model") orelse json.Json{ .object = std.json.ObjectMap.empty };
    const model_fn = bindings.model_fn orelse {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.model", "model binding factory is missing"));
    };
    const credentials_node = json.get(model_node, "credentials") orelse json.Json{ .object = std.json.ObjectMap.empty };
    var hints = ModelHints{
        .base_url = strOf(model_node, "baseUrl"),
        .credential_env = if (isObject(credentials_node)) strOf(credentials_node, "apiKeyEnv") else "",
    };
    if (schema.isPortableInt(json.get(model_node, "timeoutMs"), 1)) hints.timeout_ms = json.get(model_node, "timeoutMs").?.integer;
    const model = model_fn(bindings.model_ctx orelse undefined, strOf(model_node, "adapter"), strOf(model_node, "model"), hints) catch {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", "agent.model", "model binding failed"));
    };

    const scope_node = json.get(governance, "toolScope") orelse json.Json{ .object = std.json.ObjectMap.empty };
    const scope_mode = strOf(scope_node, "mode");
    var scope_names = std.array_list.Managed([]const u8).init(allocator);
    if (std.mem.eql(u8, scope_mode, "named")) {
        for (json.array(scope_node, "names")) |name| {
            if (name == .string) scope_names.append(name.string) catch {};
        }
    } else if (std.mem.eql(u8, scope_mode, "all-registered")) {
        for (declared) |raw_tool| {
            if (raw_tool != .object) continue;
            scope_names.append(strOf(raw_tool, "name")) catch {};
        }
    }

    for (mcp_entries) |entry| {
        const plan = entry.plan;
        if (plan.open_fn == null) continue;
        const open_ctx = allocator.create(McpOpenCtx) catch {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", entry.path, "allocation failed"));
        };
        open_ctx.* = .{ .plan = plan };
        const close_ctx = if (plan.close_fn != null) @as(?*anyopaque, open_ctx) else null;
        lifetime.openOwned(entry.path, options.open_timeout_ms, open_ctx, mcpOpenCtxOpen, close_ctx, mcpCloseAdapter) catch {
            return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_BINDING_UNRESOLVED", entry.path, "candidate resource preparation failed"));
        };
    }

    if (bindings.installer) |installer| {
        for (extension_entries) |entry| {
            const ext_open_ctx = allocator.create(ExtensionOpenCtx) catch {
                return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_EXTENSION_UNRESOLVED", "extensions", "allocation failed"));
            };
            ext_open_ctx.* = .{ .installer = installer, .plan = entry.plan };
            lifetime.openOwned("extensions", options.open_timeout_ms, ext_open_ctx, extOpenCtxOpen, ext_open_ctx, extensionCleanupAdapter) catch {
                return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_EXTENSION_UNRESOLVED", "extensions", "extension activation failed"));
            };
        }
    }

    const candidate_options = candidate.Options{
        .model = model,
        .tools = registry_ptr,
        .policy = policy,
        .policy_ctx = bindings.policy_ctx,
        .max_steps = max_steps,
        .tool_scope = .{ .explicit = scope_names.items },
        .allow_all_registered_tools = false,
        .require_tool_scope = false,
        .allow_no_policy = policy == null,
        .require_policy = policy != null,
    };
    const candidate_instance = allocator.create(candidate.Candidate) catch {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_ASSEMBLY_FAILED", "agent", "allocation failed"));
    };
    candidate_instance.* = candidate.Candidate.init(allocator, candidate_options) catch {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_ASSEMBLY_FAILED", "agent", "governed assembly rejected resolved configuration"));
    };
    const digest_input = json.stringify(allocator, document) catch "";
    const digest = strict.sha256HexBytes(allocator, digest_input) catch "";
    const handle = allocator.create(AssemblyHandle) catch {
        return failWithCleanup(allocator, lifetime, report, makeFailure(allocator, "binding", "CONFIG_ASSEMBLY_FAILED", "agent", "allocation failed"));
    };
    handle.* = .{
        .allocator = allocator,
        .candidate_instance = candidate_instance,
        .lifetime = lifetime,
        .report = report,
        .revision = revision,
        .definition_digest = digest,
    };
    return .{ .ok = handle };
}

pub fn assemble(allocator: Allocator, text: []const u8, bindings: Bindings, options: AssembleOptions) AssemblyResult {
    return assembleBytes(allocator, text, bindings, options);
}
