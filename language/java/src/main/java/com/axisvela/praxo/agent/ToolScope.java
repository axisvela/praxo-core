package com.axisvela.praxo.agent;

import java.util.List;

public final class ToolScope {
    public enum Mode {
        UNSPECIFIED,
        NONE,
        NAMED,
        ALL_REGISTERED
    }

    public final Mode mode;
    public final List<String> names;

    public ToolScope(Mode mode, List<String> names) {
        this.mode = mode;
        this.names = names == null ? List.of() : List.copyOf(names);
    }

    public static ToolScope none() {
        return new ToolScope(Mode.NONE, List.of());
    }

    public static ToolScope named(String... names) {
        return new ToolScope(Mode.NAMED, List.of(names));
    }

    public static ToolScope allRegistered() {
        return new ToolScope(Mode.ALL_REGISTERED, List.of());
    }
}
