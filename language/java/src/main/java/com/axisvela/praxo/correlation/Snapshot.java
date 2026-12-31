package com.axisvela.praxo.correlation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Snapshot {
    public String runId = "";
    public String rootRunId = "";
    public String parentRunId = "";
    public String actionId = "";
    public String attemptId = "";
    public String sessionId = "";
    public Ref scopeRef;
    public Ref correlationRef;
    public Ref sessionRef;
    public Ref processRef;
    public Ref checkpointRef;
    public List<Ref> domainRefs = new ArrayList<>();
    public List<CausalLink> causalLinks = new ArrayList<>();

    public Snapshot() {
    }

    public Snapshot copy() {
        Snapshot out = new Snapshot();
        out.runId = runId;
        out.rootRunId = rootRunId;
        out.parentRunId = parentRunId;
        out.actionId = actionId;
        out.attemptId = attemptId;
        out.sessionId = sessionId;
        out.scopeRef = scopeRef == null ? null : scopeRef.copy();
        out.correlationRef = correlationRef == null ? null : correlationRef.copy();
        out.sessionRef = sessionRef == null ? null : sessionRef.copy();
        out.processRef = processRef == null ? null : processRef.copy();
        out.checkpointRef = checkpointRef == null ? null : checkpointRef.copy();
        out.domainRefs = new ArrayList<>();
        for (Ref ref : domainRefs == null ? List.<Ref>of() : domainRefs) {
            out.domainRefs.add(ref.copy());
        }
        out.causalLinks = new ArrayList<>();
        for (CausalLink link : causalLinks == null ? List.<CausalLink>of() : causalLinks) {
            out.causalLinks.add(link.copy());
        }
        return out;
    }

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        putString(out, "runId", runId);
        putString(out, "rootRunId", rootRunId);
        putString(out, "parentRunId", parentRunId);
        putString(out, "actionId", actionId);
        putString(out, "attemptId", attemptId);
        putString(out, "sessionId", sessionId);
        putRef(out, "scopeRef", scopeRef);
        putRef(out, "correlationRef", correlationRef);
        putRef(out, "sessionRef", sessionRef);
        putRef(out, "processRef", processRef);
        putRef(out, "checkpointRef", checkpointRef);
        if (domainRefs != null && !domainRefs.isEmpty()) {
            List<Object> refs = new ArrayList<>();
            for (Ref ref : domainRefs) {
                refs.add(ref.toMap());
            }
            out.put("domainRefs", refs);
        }
        if (causalLinks != null && !causalLinks.isEmpty()) {
            List<Object> links = new ArrayList<>();
            for (CausalLink link : causalLinks) {
                links.add(link.toMap());
            }
            out.put("causalLinks", links);
        }
        return out;
    }

    private static void putString(Map<String, Object> out, String key, String value) {
        if (value != null && !value.isEmpty()) {
            out.put(key, value);
        }
    }

    private static void putRef(Map<String, Object> out, String key, Ref ref) {
        if (ref != null) {
            out.put(key, ref.toMap());
        }
    }
}
