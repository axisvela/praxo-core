const std = @import("std");
const spec04 = @import("spec04_test.zig");
const conformance = @import("conformance.zig");

export fn praxo_zig_spec04_run(spec_root: [*:0]const u8) c_int {
    const root = std.mem.span(spec_root);
    spec04.runAllWithRoot(root) catch |err| {
        std.debug.print("SPEC04 ZIG suite failed: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}

export fn praxo_zig_conformance_run_local() c_int {
    const passed = conformance.runVectors(std.heap.page_allocator) catch |err| {
        std.debug.print("conformance failed: {s}\n", .{@errorName(err)});
        return 1;
    };
    return if (passed) 0 else 1;
}
