const std = @import("std");
const json = @import("../json.zig");
const strict = @import("strict_json.zig");
const spec = @import("spec.zig");

const Allocator = std.mem.Allocator;

pub const Diagnostic = struct {
    stage: []const u8,
    code: []const u8,
    path: []const u8 = "",
    message: []const u8 = "",
};

pub const ValidationResult = struct {
    document: ?json.Json = null,
    diagnostics: []Diagnostic = &.{},
};

pub fn diag(allocator: Allocator, stage: []const u8, code: []const u8, path: []const u8, message: []const u8) Diagnostic {
    _ = allocator;
    return .{
        .stage = stage,
        .code = code,
        .path = path,
        .message = message,
    };
}

fn appendDiag(list: *std.array_list.Managed(Diagnostic), stage: []const u8, code: []const u8, path: []const u8, message: []const u8) void {
    list.append(.{ .stage = stage, .code = code, .path = path, .message = message }) catch {};
}

fn textAt(node: json.Json, key: []const u8) []const u8 {
    return json.string(node, key) orelse "";
}

fn has(node: json.Json, key: []const u8) bool {
    return json.get(node, key) != null;
}

fn nonEmptyString(value: ?json.Json) bool {
    const item = value orelse return false;
    return item == .string and item.string.len > 0;
}

fn isDigits(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |ch| {
        if (ch < '0' or ch > '9') return false;
    }
    return true;
}

fn isSemverText(text: []const u8) bool {
    var parts = std.mem.splitScalar(u8, text, '.');
    var count: usize = 0;
    while (parts.next()) |part| {
        count += 1;
        if (!isDigits(part)) return false;
    }
    return count == 3;
}

fn lowerAlnumDash(text: []const u8, first_letter: bool, first_lower: bool) bool {
    if (text.len == 0) return false;
    const c0 = text[0];
    if (first_letter) {
        if (c0 < 'a' or c0 > 'z') return false;
    } else if (first_lower) {
        if (!((c0 >= 'a' and c0 <= 'z') or (c0 >= '0' and c0 <= '9'))) return false;
    }
    for (text) |ch| {
        if (!((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or ch == '-')) return false;
    }
    return true;
}

fn versionedId(text: []const u8, extension_id: bool) bool {
    var list = std.array_list.Managed([]const u8).init(std.heap.page_allocator);
    defer list.deinit();
    var parts = std.mem.splitScalar(u8, text, '.');
    while (parts.next()) |part| list.append(part) catch return false;
    const min_parts: usize = if (extension_id) 3 else 2;
    if (list.items.len < min_parts) return false;
    const last = list.items[list.items.len - 1];
    if (last.len < 2 or last[0] != 'v' or !isDigits(last[1..])) return false;
    if (!lowerAlnumDash(list.items[0], true, false)) return false;
    for (list.items[1 .. list.items.len - 1]) |part| {
        if (!lowerAlnumDash(part, false, true)) return false;
    }
    return true;
}

fn envName(text: []const u8) bool {
    if (text.len == 0) return false;
    const c0 = text[0];
    if (!((c0 >= 'A' and c0 <= 'Z') or (c0 >= 'a' and c0 <= 'z') or c0 == '_')) return false;
    for (text) |ch| {
        if (!((ch >= 'A' and ch <= 'Z') or (ch >= 'a' and ch <= 'z') or
            (ch >= '0' and ch <= '9') or ch == '_')) return false;
    }
    return true;
}

fn requirementId(text: []const u8) bool {
    if (text.len == 0) return false;
    const c0 = text[0];
    if (!((c0 >= 'a' and c0 <= 'z') or (c0 >= '0' and c0 <= '9'))) return false;
    for (text) |ch| {
        if (!((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or ch == '.' or ch == '-')) return false;
    }
    return true;
}

fn validHttpBaseUrl(value: []const u8) bool {
    var rest: []const u8 = "";
    if (std.mem.startsWith(u8, value, "http://")) {
        rest = value[7..];
    } else if (std.mem.startsWith(u8, value, "https://")) {
        rest = value[8..];
    } else return false;
    for (value) |ch| {
        if (ch <= 0x20 or ch == 0x7F) return false;
    }
    var end = rest.len;
    for (rest, 0..) |ch, i| {
        if (ch == '/' or ch == '?' or ch == '#') {
            end = i;
            break;
        }
    }
    return end > 0;
}

pub fn isPortableInt(value: ?json.Json, min_value: i64) bool {
    const item = value orelse return false;
    if (item != .integer) return false;
    return item.integer >= min_value and item.integer <= spec.MAX_PORTABLE_INT;
}

fn uniqueNonEmptyStrings(values: json.Json) bool {
    if (values != .array or values.array.items.len == 0) return false;
    for (values.array.items, 0..) |item, index| {
        if (item != .string or item.string.len == 0) return false;
        for (values.array.items[0..index]) |prior| {
            if (prior == .string and std.mem.eql(u8, prior.string, item.string)) return false;
        }
    }
    return true;
}

fn allowedKey(key: []const u8, allowed: []const []const u8) bool {
    for (allowed) |candidate| {
        if (std.mem.eql(u8, candidate, key)) return true;
    }
    return false;
}

fn checkKeys(
    allocator: Allocator,
    obj: json.Json,
    allowed: []const []const u8,
    required: []const []const u8,
    path: []const u8,
    list: *std.array_list.Managed(Diagnostic),
) void {
    if (obj != .object) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "expected object");
        return;
    }
    for (required) |key| {
        if (!has(obj, key)) {
            const full = std.fmt.allocPrint(allocator, "{s}.{s}", .{ path, key }) catch path;
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", full, "required field is missing");
        }
    }
    var iterator = obj.object.iterator();
    while (iterator.next()) |entry| {
        if (!allowedKey(entry.key_ptr.*, allowed)) {
            const full = std.fmt.allocPrint(allocator, "{s}.{s}", .{ path, entry.key_ptr.* }) catch path;
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", full, "unknown field");
        }
    }
}

fn join(allocator: Allocator, base: []const u8, seg: []const u8) []const u8 {
    return std.fmt.allocPrint(allocator, "{s}.{s}", .{ base, seg }) catch base;
}

fn indexJoin(allocator: Allocator, base: []const u8, index: usize) []const u8 {
    return std.fmt.allocPrint(allocator, "{s}[{d}]", .{ base, index }) catch base;
}

fn checkModel(allocator: Allocator, model: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    const path = "agent.model";
    if (model != .object) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "model must be an object");
        return;
    }
    checkKeys(allocator, model, &.{ "adapter", "model", "baseUrl", "credentials", "timeoutMs" }, &.{ "adapter", "model" }, path, list);
    for ([_][]const u8{ "adapter", "model" }) |field| {
        if (!nonEmptyString(json.get(model, field))) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, field), "must be a non-empty string");
        }
    }
    if (json.get(model, "baseUrl")) |base| {
        if (base != .string or !validHttpBaseUrl(base.string)) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "baseUrl"), "baseUrl must be an HTTP(S) URI");
        }
    }
    if (json.get(model, "credentials")) |credentials| {
        const cred_path = join(allocator, path, "credentials");
        if (credentials != .object) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", cred_path, "credentials must be an object");
        } else {
            checkKeys(allocator, credentials, &.{"apiKeyEnv"}, &.{"apiKeyEnv"}, cred_path, list);
            const env = json.get(credentials, "apiKeyEnv");
            if (env == null or env.? != .string or !envName(env.?.string)) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, cred_path, "apiKeyEnv"), "apiKeyEnv must be an environment variable name");
            }
        }
    }
    if (has(model, "timeoutMs") and !isPortableInt(json.get(model, "timeoutMs"), 1)) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "timeoutMs"), "timeoutMs is outside the portable range");
    }
}

fn checkPolicy(allocator: Allocator, policy: json.Json, path: []const u8, list: *std.array_list.Managed(Diagnostic)) void {
    if (policy != .object) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "policy must be an object");
        return;
    }
    checkKeys(allocator, policy, &.{ "mode", "binding" }, &.{"mode"}, path, list);
    const mode = json.get(policy, "mode");
    const is_required = mode != null and mode.? == .string and std.mem.eql(u8, mode.?.string, "required");
    const is_none = mode != null and mode.? == .string and std.mem.eql(u8, mode.?.string, "none");
    if (!is_required and !is_none) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "mode"), "unsupported policy mode");
    }
    if (has(policy, "binding") and !nonEmptyString(json.get(policy, "binding"))) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "binding"), "binding must be a non-empty string");
    }
    if (is_required and !has(policy, "binding")) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "binding"), "required policy needs a binding");
    } else if (!is_required and has(policy, "binding")) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "binding"), "binding is not permitted for this policy mode");
    }
}

fn checkToolScope(allocator: Allocator, scope: json.Json, path: []const u8, list: *std.array_list.Managed(Diagnostic)) void {
    if (scope != .object) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "toolScope must be an object");
        return;
    }
    checkKeys(allocator, scope, &.{ "mode", "names" }, &.{"mode"}, path, list);
    const mode = if (json.get(scope, "mode")) |m| (if (m == .string) m.string else "") else "";
    const known_mode = std.mem.eql(u8, mode, "none") or std.mem.eql(u8, mode, "named") or std.mem.eql(u8, mode, "all-registered");
    if (!known_mode) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "mode"), "unsupported tool scope mode");
    }
    if (has(scope, "names") and !uniqueNonEmptyStrings(json.get(scope, "names").?)) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "names"), "names must be a non-empty unique string array");
    }
    if (std.mem.eql(u8, mode, "named") and !has(scope, "names")) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "names"), "named scope requires names");
    } else if (!std.mem.eql(u8, mode, "named") and has(scope, "names")) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, path, "names"), "names are not permitted for this scope mode");
    }
}

fn checkTools(allocator: Allocator, tools: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    const path = "agent.tools";
    if (tools != .array) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "tools must be an array");
        return;
    }
    for (tools.array.items, 0..) |tool, index| {
        const entry_path = indexJoin(allocator, path, index);
        if (tool != .object) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", entry_path, "tool entry must be an object");
            continue;
        }
        checkKeys(allocator, tool, &.{ "name", "binding" }, &.{ "name", "binding" }, entry_path, list);
        for ([_][]const u8{ "name", "binding" }) |field| {
            if (!nonEmptyString(json.get(tool, field))) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, field), "must be a non-empty string");
            }
        }
    }
}

fn checkGovernance(allocator: Allocator, governance: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    const path = "agent.governance";
    if (governance != .object) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "governance must be an object");
        return;
    }
    checkKeys(allocator, governance, &.{ "policy", "toolScope" }, &.{"toolScope"}, path, list);
    if (json.get(governance, "policy")) |policy| {
        checkPolicy(allocator, policy, join(allocator, path, "policy"), list);
    }
    if (json.get(governance, "toolScope")) |scope| {
        checkToolScope(allocator, scope, join(allocator, path, "toolScope"), list);
    }
}

fn checkAgent(allocator: Allocator, agent: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    const path = "agent";
    if (agent != .object) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "agent must be an object");
        return;
    }
    checkKeys(allocator, agent, &.{ "model", "governance", "tools", "limits", "requirements" }, &.{ "model", "governance" }, path, list);
    if (json.get(agent, "model")) |model| checkModel(allocator, model, list);
    if (json.get(agent, "governance")) |governance| checkGovernance(allocator, governance, list);
    if (json.get(agent, "tools")) |tools| checkTools(allocator, tools, list);
    if (json.get(agent, "limits")) |limits| {
        const limit_path = join(allocator, path, "limits");
        if (limits != .object) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", limit_path, "limits must be an object");
        } else {
            checkKeys(allocator, limits, &.{"maxSteps"}, &.{}, limit_path, list);
            if (has(limits, "maxSteps") and !isPortableInt(json.get(limits, "maxSteps"), 1)) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, limit_path, "maxSteps"), "maxSteps is outside the portable range");
            }
        }
    }
    if (json.get(agent, "requirements")) |requirements| {
        const req_path = join(allocator, path, "requirements");
        if (requirements != .array) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", req_path, "requirements must be an array");
        } else {
            for (requirements.array.items, 0..) |item, index| {
                var duplicate = false;
                if (item == .string) {
                    for (requirements.array.items[0..index]) |prior| {
                        if (prior == .string and std.mem.eql(u8, prior.string, item.string)) duplicate = true;
                    }
                }
                if (item != .string or !requirementId(item.string) or duplicate) {
                    appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", indexJoin(allocator, req_path, index), "invalid capability identifier");
                }
            }
        }
    }
}

fn checkExtensions(allocator: Allocator, extensions: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    const path = "extensions";
    if (extensions != .array) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "extensions must be an array");
        return;
    }
    for (extensions.array.items, 0..) |item, index| {
        const entry_path = indexJoin(allocator, path, index);
        if (item != .object) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", entry_path, "extension entry must be an object");
            continue;
        }
        checkKeys(allocator, item, &.{ "id", "required", "config" }, &.{"id"}, entry_path, list);
        const id = json.get(item, "id");
        if (id == null or id.? != .string or !versionedId(id.?.string, true)) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "id"), "extension id must be a versioned stable identifier");
        }
        if (json.get(item, "required")) |required| {
            if (required != .bool) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "required"), "required must be a boolean");
            }
        }
        if (json.get(item, "config")) |config| {
            if (config != .object) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "config"), "extension config must be a JSON object");
            }
        }
    }
}

fn checkMcpServers(allocator: Allocator, servers: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    const path = "mcpServers";
    if (servers != .array) {
        appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", path, "mcpServers must be an array");
        return;
    }
    for (servers.array.items, 0..) |item, index| {
        const entry_path = indexJoin(allocator, path, index);
        if (item != .object) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", entry_path, "MCP server entry must be an object");
            continue;
        }
        checkKeys(allocator, item, &.{ "id", "transport", "required", "capabilities", "binding" }, &.{ "id", "transport", "binding" }, entry_path, list);
        const id = json.get(item, "id");
        if (id == null or id.? != .string or !versionedId(id.?.string, false)) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "id"), "invalid MCP server id");
        }
        const transport = json.get(item, "transport");
        if (transport == null or transport.? != .string or !std.mem.eql(u8, transport.?.string, "host-bound")) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "transport"), "transport must be host-bound");
        }
        if (json.get(item, "required")) |required| {
            if (required != .bool) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "required"), "required must be a boolean");
            }
        }
        if (!nonEmptyString(json.get(item, "binding"))) {
            appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "binding"), "binding must be a non-empty string");
        }
        if (json.get(item, "capabilities")) |caps| {
            var valid = caps == .array;
            if (valid) {
                for (caps.array.items, 0..) |cap_value, cap_index| {
                    if (cap_value != .string or
                        (!std.mem.eql(u8, cap_value.string, "tools.list") and
                        !std.mem.eql(u8, cap_value.string, "tools.call") and
                        !std.mem.eql(u8, cap_value.string, "tools.read")))
                    {
                        valid = false;
                        break;
                    }
                    for (caps.array.items[0..cap_index]) |prior| {
                        if (prior == .string and std.mem.eql(u8, prior.string, cap_value.string)) valid = false;
                    }
                }
            }
            if (!valid) {
                appendDiag(list, "schema", "CONFIG_SCHEMA_INVALID", join(allocator, entry_path, "capabilities"), "unsupported or duplicate MCP capability");
            }
        }
    }
}

pub fn schemaDiagnostics(allocator: Allocator, document: json.Json) []Diagnostic {
    var list = std.array_list.Managed(Diagnostic).init(allocator);
    if (document != .object) {
        appendDiag(&list, "schema", "CONFIG_SCHEMA_INVALID", "config", "configuration must be an object");
        return list.toOwnedSlice() catch &.{};
    }
    checkKeys(allocator, document, &.{ "apiVersion", "contractVersion", "agent", "extensions", "mcpServers" }, &.{ "apiVersion", "contractVersion", "agent" }, "config", &list);
    const api = json.get(document, "apiVersion");
    if (api == null or api.? != .string or !std.mem.eql(u8, api.?.string, spec.API_VERSION)) {
        appendDiag(&list, "schema", "CONFIG_SCHEMA_INVALID", "apiVersion", "unsupported apiVersion");
    }
    const contract = json.get(document, "contractVersion");
    if (contract == null or contract.? != .string or !isSemverText(contract.?.string)) {
        appendDiag(&list, "schema", "CONFIG_SCHEMA_INVALID", "contractVersion", "contractVersion must be a semantic version string");
    }
    if (json.get(document, "agent")) |agent| checkAgent(allocator, agent, &list);
    if (json.get(document, "extensions")) |extensions| checkExtensions(allocator, extensions, &list);
    if (json.get(document, "mcpServers")) |servers| checkMcpServers(allocator, servers, &list);
    return list.toOwnedSlice() catch &.{};
}

fn bindingSafe(value: []const u8) bool {
    if (value.len == 0 or value[0] == '.') return false;
    if (std.mem.indexOf(u8, value, "://") != null) return false;
    for (value) |ch| {
        if (ch == '/' or ch == '\\' or ch == ' ' or ch == '\t' or ch == '\n') return false;
    }
    return true;
}

pub fn semanticDiagnostics(allocator: Allocator, document: json.Json, host_allow_no_policy: bool) []Diagnostic {
    var list = std.array_list.Managed(Diagnostic).init(allocator);
    const version = json.get(document, "contractVersion");
    if (version != null and version.? == .string and isSemverText(version.?.string) and
        !std.mem.eql(u8, version.?.string, spec.CONTRACT_VERSION))
    {
        appendDiag(&list, "semantics", "CONFIG_CONTRACT_UNSUPPORTED", "contractVersion", "execution contract must match the installed release");
    }
    const empty = json.Json{ .object = std.json.ObjectMap.empty };
    const agent = if (json.get(document, "agent")) |a| (if (a == .object) a else empty) else empty;
    const governance = if (json.get(agent, "governance")) |g| (if (g == .object) g else empty) else empty;
    const policy_value = json.get(governance, "policy");
    if (policy_value == null or policy_value.? == .null) {
        appendDiag(&list, "semantics", "CONFIG_POLICY_REQUIRED", "agent.governance.policy", "policy must be explicitly configured or explicitly opted out");
    }
    if (policy_value) |policy| {
        if (policy == .object) {
            const mode = json.get(policy, "mode");
            if (mode != null and mode.? == .string and std.mem.eql(u8, mode.?.string, "none") and !host_allow_no_policy) {
                appendDiag(&list, "semantics", "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy.mode", "no-policy mode requires a trusted host opt-in");
            }
            if (json.get(policy, "binding")) |binding| {
                if (binding == .string and binding.string.len > 0 and !bindingSafe(binding.string)) {
                    appendDiag(&list, "semantics", "CONFIG_BINDING_INVALID", "agent.governance.policy.binding", "binding must be a stable identifier, not a URL or path");
                }
            }
        }
    }
    var declared_tools = std.array_list.Managed([]const u8).init(allocator);
    defer declared_tools.deinit();
    var duplicate_tools = std.array_list.Managed([]const u8).init(allocator);
    defer duplicate_tools.deinit();
    if (json.get(agent, "tools")) |tools| {
        if (tools == .array) {
            for (tools.array.items, 0..) |item, index| {
                const entry = if (item == .object) item else empty;
                if (json.get(entry, "name")) |name_value| {
                    if (name_value == .string) {
                        var seen = false;
                        for (declared_tools.items) |existing| {
                            if (std.mem.eql(u8, existing, name_value.string)) seen = true;
                        }
                        if (seen) {
                            var already = false;
                            for (duplicate_tools.items) |existing| {
                                if (std.mem.eql(u8, existing, name_value.string)) already = true;
                            }
                            if (!already) duplicate_tools.append(name_value.string) catch {};
                        } else {
                            declared_tools.append(name_value.string) catch {};
                        }
                    }
                }
                if (json.get(entry, "binding")) |binding| {
                    if (binding == .string and !bindingSafe(binding.string)) {
                        const path = std.fmt.allocPrint(allocator, "agent.tools[{d}].binding", .{index}) catch "agent.tools";
                        appendDiag(&list, "semantics", "CONFIG_BINDING_INVALID", path, "binding must be a stable identifier, not a URL or path");
                    }
                }
            }
        }
    }
    for (duplicate_tools.items) |_| {
        appendDiag(&list, "semantics", "CONFIG_DUPLICATE_TOOL", "agent.tools", "duplicate tool name");
    }
    if (json.get(governance, "toolScope")) |scope| {
        if (scope == .object) {
            const mode = json.get(scope, "mode");
            if (mode != null and mode.? == .string and std.mem.eql(u8, mode.?.string, "named")) {
                if (json.get(scope, "names")) |names| {
                    if (names == .array) {
                        for (names.array.items, 0..) |name_value, index| {
                            if (name_value != .string) continue;
                            var found = false;
                            for (declared_tools.items) |decl| {
                                if (std.mem.eql(u8, decl, name_value.string)) found = true;
                            }
                            if (!found) {
                                const path = std.fmt.allocPrint(allocator, "agent.governance.toolScope.names[{d}]", .{index}) catch "agent.governance.toolScope.names";
                                appendDiag(&list, "semantics", "CONFIG_SCOPE_UNKNOWN_TOOL", path, "named scope references undeclared tool");
                            }
                        }
                    }
                }
            }
        }
    }
    var declared_extensions = std.array_list.Managed([]const u8).init(allocator);
    defer declared_extensions.deinit();
    var duplicate_extension = false;
    if (json.get(document, "extensions")) |extensions| {
        if (extensions == .array) {
            for (extensions.array.items) |item| {
                const entry = if (item == .object) item else empty;
                const id = json.get(entry, "id");
                if (id != null and id.? == .string) {
                    var seen = false;
                    for (declared_extensions.items) |existing| {
                        if (std.mem.eql(u8, existing, id.?.string)) seen = true;
                    }
                    if (seen) duplicate_extension = true else declared_extensions.append(id.?.string) catch {};
                }
            }
        }
    }
    if (duplicate_extension) {
        appendDiag(&list, "semantics", "CONFIG_DUPLICATE_EXTENSION", "extensions", "duplicate extension id");
    }
    var declared_servers = std.array_list.Managed([]const u8).init(allocator);
    defer declared_servers.deinit();
    var duplicate_server = false;
    if (json.get(document, "mcpServers")) |servers| {
        if (servers == .array) {
            for (servers.array.items, 0..) |item, index| {
                const entry = if (item == .object) item else empty;
                if (json.get(entry, "id")) |id| {
                    if (id == .string) {
                        var seen = false;
                        for (declared_servers.items) |existing| {
                            if (std.mem.eql(u8, existing, id.string)) seen = true;
                        }
                        if (seen) duplicate_server = true else declared_servers.append(id.string) catch {};
                    }
                }
                if (json.get(entry, "binding")) |binding| {
                    if (binding == .string and binding.string.len > 0 and !bindingSafe(binding.string)) {
                        const path = std.fmt.allocPrint(allocator, "mcpServers[{d}].binding", .{index}) catch "mcpServers";
                        appendDiag(&list, "semantics", "CONFIG_BINDING_INVALID", path, "binding must be a stable identifier, not a URL or path");
                    }
                }
            }
        }
    }
    if (duplicate_server) {
        appendDiag(&list, "semantics", "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers", "duplicate MCP server id");
    }
    return list.toOwnedSlice() catch &.{};
}

pub fn validateDocument(allocator: Allocator, document: json.Json, host_allow_no_policy: bool) []Diagnostic {
    const schema = schemaDiagnostics(allocator, document);
    if (schema.len > 0) return schema;
    return semanticDiagnostics(allocator, document, host_allow_no_policy);
}

pub fn parseAndValidate(allocator: Allocator, bytes: []const u8, host_allow_no_policy: bool) ValidationResult {
    const parsed = strict.parseStrictDocument(allocator, bytes);
    switch (parsed) {
        .err => |info| {
            const list = allocator.alloc(Diagnostic, 1) catch return .{};
            list[0] = .{ .stage = "parse", .code = info.code, .path = "config", .message = info.message };
            return .{ .diagnostics = list };
        },
        .ok => |document| {
            return .{ .document = document, .diagnostics = validateDocument(allocator, document, host_allow_no_policy) };
        },
    }
}

pub fn validateBytes(allocator: Allocator, bytes: []const u8, host_allow_no_policy: bool) []Diagnostic {
    const result = parseAndValidate(allocator, bytes, host_allow_no_policy);
    return result.diagnostics;
}
