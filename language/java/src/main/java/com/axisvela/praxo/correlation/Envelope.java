package com.axisvela.praxo.correlation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Envelope {
    public String kind = Correlation.PROPAGATION_KIND;
    public String version = Correlation.PROPAGATION_VERSION;
    public String runId = "";
    public String rootRunId = "";
    public String sessionId = "";
    public Ref correlationRef;
    public Ref sessionRef;
    public Ref processRef;
    public Ref checkpointRef;
    public List<Ref> domainRefs = new ArrayList<>();
    public List<CausalLink> causalLinks = new ArrayList<>();

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("kind", kind);
        out.put("version", version);
        out.put("runId", runId);
        out.put("rootRunId", rootRunId);
        if (!sessionId.isEmpty()) {
            out.put("sessionId", sessionId);
        }
        putProjectedRef(out, "correlationRef", correlationRef);
        putProjectedRef(out, "sessionRef", sessionRef);
        putProjectedRef(out, "processRef", processRef);
        putProjectedRef(out, "checkpointRef", checkpointRef);
        if (!domainRefs.isEmpty()) {
            List<Object> refs = new ArrayList<>();
            for (Ref ref : domainRefs) {
                refs.add(ref.toProjectedMap());
            }
            out.put("domainRefs", refs);
        }
        if (!causalLinks.isEmpty()) {
            List<Object> links = new ArrayList<>();
            for (CausalLink link : causalLinks) {
                links.add(link.toProjectedMap());
            }
            out.put("causalLinks", links);
        }
        return out;
    }

    private static void putProjectedRef(
            Map<String, Object> out, String key, Ref ref) {
        if (ref != null) {
            out.put(key, ref.toProjectedMap());
        }
    }
}
