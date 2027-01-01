const std = @import("std");
const json = @import("json.zig");
const corr = @import("correlation/mod.zig");
const rv = @import("correlation/runner_vectors.zig");
const rc = @import("correlation/runner_cor.zig");

const Allocator = std.mem.Allocator;

fn readFile(allocator: Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.Io.Threaded.global_single_threaded.io(), path, allocator, .limited(1024 * 1024));
}

fn findContract(allocator: Allocator) ![]const u8 {
    const candidates = [_][]const u8{
        "spec/contract-0.5.0",
        "../../spec/contract-0.5.0",
        "../spec/contract-0.5.0",
        "../../../spec/contract-0.5.0",
        "contract-0.5.0",
    };
    for (candidates) |candidate| {
        const probe = try std.fmt.allocPrint(allocator, "{s}/correlation.json", .{candidate});
        if (readFile(allocator, probe)) |_| {
            return candidate;
        } else |err| {
            if (err != error.FileNotFound) return err;
        }
    }
    return error.ContractNotFound;
}

fn runVectorFile(allocator: Allocator, contract: []const u8, name: []const u8) !usize {
    const path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ contract, name });
    const text = try readFile(allocator, path);
    const fixture = try json.parse(allocator, text);
    if (!std.mem.eql(u8, json.string(fixture, "specVersion") orelse "", corr.SpecVersion)) {
        return error.InvalidFixture;
    }
    const cases = json.array(fixture, "cases");
    if (cases.len == 0) return error.InvalidFixture;
    var seen = std.StringHashMap(void).init(allocator);
    for (cases) |case| {
        const id = json.string(case, "id") orelse return error.InvalidFixture;
        if (seen.contains(id)) return error.DuplicateCaseId;
        try seen.put(id, {});
        const expected = json.get(case, "expect") orelse return error.InvalidFixture;
        const actual = try rv.executeCase(allocator, case);
        if (!json.equals(actual, expected)) {
            std.debug.print("vector case {s} failed: expected {s} got {s}\n", .{
                id,
                try json.stringify(allocator, expected),
                try json.stringify(allocator, actual),
            });
            return error.VectorMismatch;
        }
    }
    return cases.len;
}

fn runCorFile(allocator: Allocator, contract: []const u8) !usize {
    const path = try std.fmt.allocPrint(allocator, "{s}/cor.json", .{contract});
    const text = try readFile(allocator, path);
    const fixture = try json.parse(allocator, text);
    if (!std.mem.eql(u8, json.string(fixture, "specVersion") orelse "", corr.SpecVersion)) {
        return error.InvalidFixture;
    }
    const cases = json.array(fixture, "cases");
    if (cases.len == 0) return error.InvalidFixture;
    for (cases) |case| {
        const id = json.string(case, "id") orelse return error.InvalidFixture;
        const scenario = json.string(case, "scenario") orelse return error.InvalidFixture;
        const input = json.get(case, "input") orelse json.Json{ .object = .empty };
        const expected = json.get(case, "expect") orelse return error.InvalidFixture;
        const actual = try rc.runScenario(allocator, scenario, input);
        if (!json.equals(actual, expected)) {
            std.debug.print("cor case {s} failed: expected {s} got {s}\n", .{
                id,
                try json.stringify(allocator, expected),
                try json.stringify(allocator, actual),
            });
            return error.CorMismatch;
        }
    }
    return cases.len;
}

test "SPEC 0.5.0 correlation vectors and cor scenarios" {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const contract = try findContract(allocator);
    var vectors: usize = 0;
    vectors += try runVectorFile(allocator, contract, "correlation.json");
    vectors += try runVectorFile(allocator, contract, "propagation.json");
    vectors += try runVectorFile(allocator, contract, "mapping.json");
    const cores = try runCorFile(allocator, contract);
    if (vectors != 56 or cores != 24) return error.UnexpectedFixtureCounts;
    std.debug.print("SPEC05-ZIG-PASS vectors={d} cor={d}\n", .{ vectors, cores });
}
