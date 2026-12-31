package com.axisvela.praxo.correlation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Projection {
    public String specVersion = Correlation.SPEC_VERSION;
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

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("specVersion", specVersion);
        putString(out, "runId", runId);
        putString(out, "rootRunId", rootRunId);
        putString(out, "parentRunId", parentRunId);
        putString(out, "actionId", actionId);
        putString(out, "attemptId", attemptId);
        putString(out, "sessionId", sessionId);
        putProjectedRef(out, "scopeRef", scopeRef);
        putProjectedRef(out, "correlationRef", correlationRef);
        putProjectedRef(out, "sessionRef", sessionRef);
        putProjectedRef(out, "processRef", processRef);
        putProjectedRef(out, "checkpointRef", checkpointRef);
        if (domainRefs != null && !domainRefs.isEmpty()) {
            List<Object> refs = new ArrayList<>();
            for (Ref ref : domainRefs) {
                refs.add(ref.toProjectedMap());
            }
            out.put("domainRefs", refs);
        }
        if (causalLinks != null && !causalLinks.isEmpty()) {
            List<Object> links = new ArrayList<>();
            for (CausalLink link : causalLinks) {
                links.add(link.toProjectedMap());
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

    private static void putProjectedRef(
            Map<String, Object> out, String key, Ref ref) {
        if (ref != null) {
            out.put(key, ref.toProjectedMap());
        }
    }
}
