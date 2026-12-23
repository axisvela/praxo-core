const std = @import("std");
const json = @import("json.zig");

const Allocator = std.mem.Allocator;

pub const shared_api_version = "praxo.config/v1";
pub const shared_contract_version = "0.3.0";
pub const shared_default_max_steps = 8;
pub const shared_max_input_bytes = 1_048_576;
pub const shared_max_depth = 64;

pub const Diagnostic = struct {
    stage: []const u8,
    code: []const u8,
    path: []const u8,
};

pub const ParsedDocument = struct {
    root: ?json.Json = null,
    diagnostics: []Diagnostic = &.{},
};

fn diag(stage: []const u8, code: []const u8, path: []const u8) Diagnostic {
    return .{ .stage = stage, .code = code, .path = path };
}

fn scanStringEnd(text: []const u8, start: usize) ?usize {
    var index = start + 1;
    while (index < text.len) {
        if (text[index] == '\\') {
            if (index + 1 >= text.len) return null;
            index += 2;
        } else if (text[index] == '"') {
            return index + 1;
        } else {
            index += 1;
        }
    }
    return null;
}

fn jsonEnd(text: []const u8, start: usize) ?usize {
    var index = start;
    while (index < text.len and (text[index] == ' ' or text[index] == '\t' or
        text[index] == '\n' or text[index] == '\r')) {
        index += 1;
    }
    if (index >= text.len) return null;
    if (text[index] == '"') return scanStringEnd(text, index);
    if (text[index] == '{' or text[index] == '[') {
        var depth: usize = 0;
        while (index < text.len) {
            const ch = text[index];
            if (ch == '"') {
                index = scanStringEnd(text, index) orelse return null;
                continue;
            }
            if (ch == '{' or ch == '[') depth += 1;
            if (ch == '}' or ch == ']') {
                depth -= 1;
                if (depth == 0) return index + 1;
            }
            index += 1;
        }
        return null;
    }
    while (index < text.len and text[index] != ' ' and text[index] != '\t' and
        text[index] != '\n' and text[index] != '\r' and text[index] != ',' and
        text[index] != ']' and text[index] != '}') {
        index += 1;
    }
    return index;
}

fn preScan(text: []const u8) ?Diagnostic {
    if (text.len > shared_max_input_bytes) {
        return diag("parse", "CONFIG_INPUT_TOO_LARGE", "config");
    }
    if (!std.unicode.utf8ValidateSlice(text)) {
        return diag("parse", "CONFIG_JSON_INVALID_UTF8", "config");
    }
    if (jsonEnd(text, 0)) |end_index| {
        var rest = end_index;
        while (rest < text.len and (text[rest] == ' ' or text[rest] == '\t' or
            text[rest] == '\n' or text[rest] == '\r')) {
            rest += 1;
        }
        if (rest < text.len) return diag("parse", "CONFIG_JSON_TRAILING", "config");
    }
    var depth: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const ch = text[index];
        if (ch == '"') {
            index = scanStringEnd(text, index) orelse return diag("parse", "CONFIG_JSON_INVALID", "config");
            continue;
        }
        switch (ch) {
            '{', '[' => {
                depth += 1;
                if (depth > shared_max_depth) {
                    return diag("parse", "CONFIG_INPUT_TOO_DEEP", "config");
                }
            },
            '}', ']' => {
                if (depth > 0) depth -= 1;
            },
            else => {},
        }
        index += 1;
    }
    return null;
}

fn parseText(allocator: Allocator, text: []const u8) !ParsedDocument {
    if (preScan(text)) |diagnostic| {
        return .{ .diagnostics = try allocator.dupe(Diagnostic, &.{diagnostic}) };
    }
    const root = std.json.parseFromSliceLeaky(json.Json, allocator, text, .{
        .duplicate_field_behavior = .@"error",
    }) catch |err| {
        const code = if (err == error.DuplicateField)
            "CONFIG_JSON_DUPLICATE_KEY"
        else
            "CONFIG_JSON_INVALID";
        return .{ .diagnostics = try allocator.dupe(Diagnostic, &.{diag("parse", code, "config")}) };
    };
    if (root != .object) {
        return .{ .diagnostics = try allocator.dupe(Diagnostic, &.{
            diag("parse", "CONFIG_JSON_NOT_OBJECT", "config"),
        }) };
    }
    return .{ .root = root };
}

fn contains(values: []const []const u8, target: []const u8) bool {
    for (values) |value| {
        if (std.mem.eql(u8, value, target)) return true;
    }
    return false;
}

fn onlyKeys(node: json.Json, allowed: []const []const u8) bool {
    if (node != .object) return false;
    var iterator = node.object.iterator();
    while (iterator.next()) |entry| {
        if (!contains(allowed, entry.key_ptr.*)) return false;
    }
    return true;
}

pub fn textAt(node: json.Json, key: []const u8) []const u8 {
    return json.string(node, key) orelse "";
}

pub fn intAt(node: json.Json, key: []const u8) ?i64 {
    const value = json.get(node, key) orelse return null;
    return switch (value) {
        .integer => |number| number,
        .float => |number| blk: {
            if (!std.math.isFinite(number) or @trunc(number) != number) break :blk null;
            if (number < @as(f64, @floatFromInt(std.math.minInt(i64))) or
                number >= -@as(f64, @floatFromInt(std.math.minInt(i64)))) break :blk null;
            break :blk @intFromFloat(number);
        },
        else => null,
    };
}

fn isSemver(text: []const u8) bool {
    var parts = std.mem.splitScalar(u8, text, '.');
    var count: usize = 0;
    while (parts.next()) |part| {
        count += 1;
        if (part.len == 0) return false;
        for (part) |ch| {
            if (ch < '0' or ch > '9') return false;
        }
    }
    return count == 3;
}

fn validEnvName(text: []const u8) bool {
    if (text.len == 0) return false;
    const first = text[0];
    if (!((first >= 'A' and first <= 'Z') or (first >= 'a' and first <= 'z') or first == '_')) {
        return false;
    }
    for (text) |ch| {
        if (!((ch >= 'A' and ch <= 'Z') or (ch >= 'a' and ch <= 'z') or
            (ch >= '0' and ch <= '9') or ch == '_')) return false;
    }
    return true;
}

fn validRequirement(text: []const u8) bool {
    if (text.len == 0) return false;
    const first = text[0];
    if (!((first >= 'a' and first <= 'z') or (first >= '0' and first <= '9'))) return false;
    for (text) |ch| {
        if (!((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or
            ch == '.' or ch == '-')) return false;
    }
    return true;
}

fn isBindingText(text: []const u8) bool {
    if (text.len == 0) return false;
    if (std.mem.indexOf(u8, text, "://") != null) return false;
    if (text[0] == '/' or text[0] == '.') return false;
    return true;
}

fn extensionId(text: []const u8) bool {
    const last_dot = std.mem.lastIndexOfScalar(u8, text, '.') orelse return false;
    const last = text[last_dot + 1 ..];
    if (last.len < 2 or last[0] != 'v') return false;
    for (last[1..]) |ch| {
        if (ch < '0' or ch > '9') return false;
    }
    const prefix = text[0..last_dot];
    var parts = std.mem.splitScalar(u8, prefix, '.');
    var first = true;
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        if (first) {
            if (part[0] < 'a' or part[0] > 'z') return false;
            first = false;
        }
        for (part) |ch| {
            if (!((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or ch == '-')) {
                return false;
            }
        }
    }
    return !first;
}

fn schemaInvalid(list: *std.array_list.Managed(Diagnostic), path: []const u8) void {
    list.append(diag("schema", "CONFIG_SCHEMA_INVALID", path)) catch {};
}

fn checkModel(list: *std.array_list.Managed(Diagnostic), model: json.Json) void {
    if (!onlyKeys(model, &.{ "adapter", "model", "baseUrl", "credentials", "timeoutMs" })) {
        schemaInvalid(list, "agent.model");
        return;
    }
    if (textAt(model, "adapter").len == 0 or textAt(model, "model").len == 0) {
        schemaInvalid(list, "agent.model");
    }
    if (json.get(model, "baseUrl")) |value| {
        const url = switch (value) {
            .string => |text| text,
            else => "",
        };
        if (!std.mem.startsWith(u8, url, "http://") and
            !std.mem.startsWith(u8, url, "https://")) {
            schemaInvalid(list, "agent.model.baseUrl");
        }
    }
    if (json.get(model, "credentials")) |credentials| {
        if (!onlyKeys(credentials, &.{"apiKeyEnv"}) or
            !validEnvName(textAt(credentials, "apiKeyEnv"))) {
            schemaInvalid(list, "agent.model.credentials");
        }
    }
    if (json.get(model, "timeoutMs")) |_| {
        if (intAt(model, "timeoutMs")) |timeout| {
            if (timeout < 1 or timeout > 2_147_483_647) {
                schemaInvalid(list, "agent.model.timeoutMs");
            }
        } else {
            schemaInvalid(list, "agent.model.timeoutMs");
        }
    }
}

fn checkPolicy(list: *std.array_list.Managed(Diagnostic), policy: json.Json) void {
    if (!onlyKeys(policy, &.{ "mode", "binding" })) {
        schemaInvalid(list, "agent.governance.policy");
        return;
    }
    const mode = textAt(policy, "mode");
    if (std.mem.eql(u8, mode, "required")) {
        if (textAt(policy, "binding").len == 0) {
            schemaInvalid(list, "agent.governance.policy.binding");
        }
    } else if (std.mem.eql(u8, mode, "none")) {
        if (json.has(policy, "binding")) {
            schemaInvalid(list, "agent.governance.policy.binding");
        }
    } else {
        schemaInvalid(list, "agent.governance.policy.mode");
    }
}

fn checkToolScope(list: *std.array_list.Managed(Diagnostic), scope: json.Json) void {
    if (!onlyKeys(scope, &.{ "mode", "names" })) {
        schemaInvalid(list, "agent.governance.toolScope");
        return;
    }
    const mode = textAt(scope, "mode");
    if (std.mem.eql(u8, mode, "named")) {
        const names = json.array(scope, "names");
        if (names.len == 0) {
            schemaInvalid(list, "agent.governance.toolScope.names");
            return;
        }
        for (names, 0..) |name, index| {
            if (name != .string or name.string.len == 0) {
                schemaInvalid(list, "agent.governance.toolScope.names");
                return;
            }
            for (names[0..index]) |prior| {
                if (std.mem.eql(u8, prior.string, name.string)) {
                    schemaInvalid(list, "agent.governance.toolScope.names");
                    return;
                }
            }
        }
    } else if (std.mem.eql(u8, mode, "none") or std.mem.eql(u8, mode, "all-registered")) {
        if (json.has(scope, "names")) {
            schemaInvalid(list, "agent.governance.toolScope.names");
        }
    } else {
        schemaInvalid(list, "agent.governance.toolScope.mode");
    }
}

fn checkTools(list: *std.array_list.Managed(Diagnostic), tools: json.Json) void {
    if (tools != .array) {
        schemaInvalid(list, "agent.tools");
        return;
    }
    for (tools.array.items) |tool| {
        if (!onlyKeys(tool, &.{ "name", "binding" }) or
            textAt(tool, "name").len == 0 or textAt(tool, "binding").len == 0) {
            schemaInvalid(list, "agent.tools");
            return;
        }
    }
}

fn checkLimits(list: *std.array_list.Managed(Diagnostic), limits: json.Json) void {
    if (!onlyKeys(limits, &.{"maxSteps"})) {
        schemaInvalid(list, "agent.limits");
        return;
    }
    if (json.has(limits, "maxSteps")) {
        if (intAt(limits, "maxSteps")) |steps| {
            if (steps < 1 or steps > 2_147_483_647) {
                schemaInvalid(list, "agent.limits.maxSteps");
            }
        } else {
            schemaInvalid(list, "agent.limits.maxSteps");
        }
    }
}

fn checkExtensions(list: *std.array_list.Managed(Diagnostic), extensions: json.Json) void {
    if (extensions != .array) {
        schemaInvalid(list, "extensions");
        return;
    }
    for (extensions.array.items) |extension| {
        if (!onlyKeys(extension, &.{ "id", "required", "config" }) or
            !extensionId(textAt(extension, "id"))) {
            schemaInvalid(list, "extensions");
            return;
        }
        if (json.get(extension, "required")) |value| {
            if (value != .bool) schemaInvalid(list, "extensions[].required");
        }
        if (json.get(extension, "config")) |value| {
            if (value != .object) schemaInvalid(list, "extensions[].config");
        }
    }
}

fn checkMcpServers(list: *std.array_list.Managed(Diagnostic), servers: json.Json) void {
    if (servers != .array) {
        schemaInvalid(list, "mcpServers");
        return;
    }
    for (servers.array.items) |server| {
        if (!onlyKeys(server, &.{ "id", "transport", "required", "capabilities", "binding" })) {
            schemaInvalid(list, "mcpServers");
            return;
        }
        if (!extensionId(textAt(server, "id"))) {
            schemaInvalid(list, "mcpServers[].id");
            return;
        }
        if (!std.mem.eql(u8, textAt(server, "transport"), "host-bound")) {
            schemaInvalid(list, "mcpServers[].transport");
        }
        if (json.get(server, "required")) |value| {
            if (value != .bool) schemaInvalid(list, "mcpServers[].required");
        }
        if (textAt(server, "binding").len == 0) {
            schemaInvalid(list, "mcpServers[].binding");
        }
        if (json.get(server, "capabilities")) |capabilities| {
            if (capabilities != .array) {
                schemaInvalid(list, "mcpServers[].capabilities");
            } else {
                for (capabilities.array.items, 0..) |capability, index| {
                    if (capability != .string or
                        (!std.mem.eql(u8, capability.string, "tools.list") and
                        !std.mem.eql(u8, capability.string, "tools.call") and
                        !std.mem.eql(u8, capability.string, "tools.read")))
                    {
                        schemaInvalid(list, "mcpServers[].capabilities");
                    } else {
                        for (capabilities.array.items[0..index]) |prior| {
                            if (prior == .string and
                                std.mem.eql(u8, prior.string, capability.string))
                            {
                                schemaInvalid(list, "mcpServers[].capabilities");
                            }
                        }
                    }
                }
            }
        }
    }
}

fn schemaDocument(root: json.Json, list: *std.array_list.Managed(Diagnostic)) void {
    if (!onlyKeys(root, &.{ "apiVersion", "contractVersion", "agent", "extensions", "mcpServers" })) {
        schemaInvalid(list, "config");
        return;
    }
    if (!std.mem.eql(u8, textAt(root, "apiVersion"), shared_api_version)) {
        schemaInvalid(list, "apiVersion");
    }
    if (!isSemver(textAt(root, "contractVersion"))) {
        schemaInvalid(list, "contractVersion");
    }
    const agent = json.get(root, "agent") orelse {
        schemaInvalid(list, "agent");
        return;
    };
    if (agent != .object or !onlyKeys(agent, &.{ "model", "governance", "tools", "limits", "requirements" })) {
        schemaInvalid(list, "agent");
        return;
    }
    if (json.get(agent, "model")) |model| {
        if (model == .object) checkModel(list, model) else schemaInvalid(list, "agent.model");
    } else schemaInvalid(list, "agent.model");
    const governance = json.get(agent, "governance") orelse {
        schemaInvalid(list, "agent.governance");
        return;
    };
    if (governance != .object or !onlyKeys(governance, &.{ "policy", "toolScope" })) {
        schemaInvalid(list, "agent.governance");
    } else {
        if (json.get(governance, "policy")) |policy| {
            if (policy == .object) checkPolicy(list, policy) else schemaInvalid(list, "agent.governance.policy");
        }
        if (json.get(governance, "toolScope")) |scope| {
            if (scope == .object) checkToolScope(list, scope) else schemaInvalid(list, "agent.governance.toolScope");
        } else schemaInvalid(list, "agent.governance.toolScope");
    }
    if (json.get(agent, "tools")) |tools| checkTools(list, tools);
    if (json.get(agent, "limits")) |limits| {
        if (limits == .object) checkLimits(list, limits) else schemaInvalid(list, "agent.limits");
    }
    if (json.get(agent, "requirements")) |requirements| {
        if (requirements != .array) {
            schemaInvalid(list, "agent.requirements");
        } else {
            for (requirements.array.items, 0..) |requirement, index| {
                if (requirement != .string or !validRequirement(requirement.string)) {
                    schemaInvalid(list, "agent.requirements");
                    continue;
                }
                for (requirements.array.items[0..index]) |prior| {
                    if (prior == .string and std.mem.eql(u8, prior.string, requirement.string)) {
                        schemaInvalid(list, "agent.requirements");
                    }
                }
            }
        }
    }
    if (json.get(root, "extensions")) |extensions| checkExtensions(list, extensions);
    if (json.get(root, "mcpServers")) |servers| checkMcpServers(list, servers);
}

fn semanticsDocument(allocator: Allocator, root: json.Json, host_allow_no_policy: bool,
    list: *std.array_list.Managed(Diagnostic)) void {
    const agent = json.get(root, "agent") orelse return;
    const governance = json.get(agent, "governance") orelse return;
    if (json.get(governance, "policy")) |policy| {
        if (std.mem.eql(u8, textAt(policy, "mode"), "none") and !host_allow_no_policy) {
            list.append(diag("semantics", "CONFIG_POLICY_NOT_PERMITTED",
                "agent.governance.policy")) catch {};
        }
    } else {
        list.append(diag("semantics", "CONFIG_POLICY_REQUIRED",
            "agent.governance.policy")) catch {};
    }
    var names = std.array_list.Managed([]const u8).init(allocator);
    defer names.deinit();
    if (json.get(agent, "tools")) |tools| {
        for (tools.array.items) |tool| {
            const name = textAt(tool, "name");
            for (names.items) |prior| {
                if (std.mem.eql(u8, prior, name)) {
                    list.append(diag("semantics", "CONFIG_DUPLICATE_TOOL", "agent.tools")) catch {};
                }
            }
            names.append(name) catch {};
        }
    }
    if (json.get(governance, "toolScope")) |scope| {
        if (std.mem.eql(u8, textAt(scope, "mode"), "named")) {
            for (json.array(scope, "names")) |name| {
                var found = false;
                if (name == .string) {
                    for (names.items) |known| {
                        if (std.mem.eql(u8, known, name.string)) found = true;
                    }
                }
                if (!found) {
                    list.append(diag("semantics", "CONFIG_SCOPE_UNKNOWN_TOOL",
                        "agent.governance.toolScope.names")) catch {};
                }
            }
        }
    }
    if (json.get(governance, "policy")) |policy| {
        const binding = textAt(policy, "binding");
        if (binding.len > 0 and !isBindingText(binding)) {
            list.append(diag("semantics", "CONFIG_BINDING_INVALID", "binding")) catch {};
        }
    }
    if (json.get(agent, "tools")) |tools| {
        for (tools.array.items) |tool| {
            if (!isBindingText(textAt(tool, "binding"))) {
                list.append(diag("semantics", "CONFIG_BINDING_INVALID", "binding")) catch {};
            }
        }
    }
    if (json.get(root, "extensions")) |extensions| {
        for (extensions.array.items, 0..) |extension, index| {
            const identifier = textAt(extension, "id");
            for (extensions.array.items[0..index]) |prior| {
                if (std.mem.eql(u8, textAt(prior, "id"), identifier)) {
                    list.append(diag("semantics", "CONFIG_DUPLICATE_EXTENSION", "extensions")) catch {};
                }
            }
        }
    }
    if (json.get(root, "mcpServers")) |servers| {
        if (servers == .array) {
            var duplicate = false;
            for (servers.array.items, 0..) |server, index| {
                const identifier = textAt(server, "id");
                for (servers.array.items[0..index]) |prior| {
                    if (std.mem.eql(u8, textAt(prior, "id"), identifier)) {
                        duplicate = true;
                        break;
                    }
                }
                const binding = textAt(server, "binding");
                if (binding.len > 0 and !isBindingText(binding)) {
                    list.append(diag("semantics", "CONFIG_BINDING_INVALID", "mcpServers")) catch {};
                }
            }
            if (duplicate) {
                list.append(diag("semantics", "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers")) catch {};
            }
        }
    }
}

pub fn validateDocument(allocator: Allocator, root: json.Json,
    host_allow_no_policy: bool) ![]Diagnostic {
    var list = std.array_list.Managed(Diagnostic).init(allocator);
    schemaDocument(root, &list);
    if (list.items.len == 0) semanticsDocument(allocator, root, host_allow_no_policy, &list);
    return list.toOwnedSlice();
}

pub fn validateText(allocator: Allocator, text: []const u8,
    host_allow_no_policy: bool) ![]Diagnostic {
    const parsed = try parseText(allocator, text);
    if (parsed.diagnostics.len > 0) return parsed.diagnostics;
    return validateDocument(allocator, parsed.root.?, host_allow_no_policy);
}

pub fn parseTextPublic(allocator: Allocator, text: []const u8) !ParsedDocument {
    return parseText(allocator, text);
}

pub fn containsValue(values: []const []const u8, target: []const u8) bool {
    return contains(values, target);
}