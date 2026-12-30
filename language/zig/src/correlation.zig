pub const ExecutionCorrelation = struct {
    run_id: []const u8,
    root_run_id: []const u8,
    parent_run_id: []const u8,
    session_id: []const u8,
};

threadlocal var current_correlation: ?ExecutionCorrelation = null;

const CorrelationScope = struct {
    previous: ?ExecutionCorrelation = null,
    entered: bool = false,

    pub fn deinit(self: *CorrelationScope) void {
        if (!self.entered) return;
        current_correlation = self.previous;
        self.entered = false;
    }
};

pub fn init(run_id: []const u8, session_id: []const u8) CorrelationScope {
    const parent = current_correlation;
    var value = ExecutionCorrelation{
        .run_id = run_id,
        .root_run_id = run_id,
        .parent_run_id = "",
        .session_id = session_id,
    };
    if (parent) |existing| {
        if (existing.run_id.len > 0) {
            value.root_run_id = if (existing.root_run_id.len > 0)
                existing.root_run_id
            else
                existing.run_id;
            value.parent_run_id = existing.run_id;
        }
    }
    current_correlation = value;
    return .{ .previous = parent, .entered = true };
}

pub fn currentCorrelation() ?ExecutionCorrelation {
    return current_correlation;
}
