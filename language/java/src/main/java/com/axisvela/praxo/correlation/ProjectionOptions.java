package com.axisvela.praxo.correlation;

public final class ProjectionOptions {
    public boolean includeScopeRef;
    public boolean includeDomainRefs;

    public ProjectionOptions() {
    }

    public ProjectionOptions(boolean includeScopeRef, boolean includeDomainRefs) {
        this.includeScopeRef = includeScopeRef;
        this.includeDomainRefs = includeDomainRefs;
    }
}
