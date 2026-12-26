const std = @import("std");
const governance = @import("spec04_governance.zig");
const configuration = @import("spec04_configuration.zig");
const lifecycle = @import("spec04_lifecycle.zig");
const delegation = @import("spec04_delegation.zig");
const delegation_agent = @import("spec04_delegation_agent.zig");
const spec = @import("contract04/spec.zig");

pub fn runAll(allocator: std.mem.Allocator, spec_root: []const u8) !void {
    std.debug.print("SPEC04 ZIG module={s} specRoot={s} sdk={s} spec={s}\n", .{
        @src().file,
        spec_root,
        spec.SDK_VERSION,
        spec.SPEC_VERSION,
    });
    try governance.runGovernanceSuite(allocator, spec_root);
    try configuration.runConfigurationSuite(allocator, spec_root);
    try lifecycle.runLifecycleSuite(allocator, spec_root);
    try delegation.runDelegationSuite(allocator, spec_root);
    try delegation_agent.runDelegationAgentSuite(allocator, spec_root);
    std.debug.print("SPEC04-ZIG-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 config lifecycle/strictness tests=8 legacy-isolation=1 token=spec04-zig-all-suites-passed\n", .{});
}

pub fn runAllWithRoot(spec_root: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    try runAll(arena.allocator(), spec_root);
}
