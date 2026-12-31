package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;

public final class Ref {
    public String source = "";
    public String type = "";
    public String id = "";
    public String version = "";
    public boolean verified;

    public Ref() {
    }

    public Ref(String source, String type, String id) {
        this(source, type, id, "", false);
    }

    public Ref(String source, String type, String id, String version) {
        this(source, type, id, version, false);
    }

    public Ref(String source, String type, String id, String version, boolean verified) {
        this.source = source == null ? "" : source;
        this.type = type == null ? "" : type;
        this.id = id == null ? "" : id;
        this.version = version == null ? "" : version;
        this.verified = verified;
    }

    public Ref copy() {
        return new Ref(source, type, id, version, verified);
    }

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("source", source);
        out.put("type", type);
        out.put("id", id);
        if (!version.isEmpty()) {
            out.put("version", version);
        }
        out.put("verified", verified);
        return out;
    }

    public Map<String, Object> toProjectedMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("source", source);
        out.put("type", type);
        out.put("id", id);
        if (!version.isEmpty()) {
            out.put("version", version);
        }
        return out;
    }

    @Override
    public boolean equals(Object other) {
        if (!(other instanceof Ref ref)) {
            return false;
        }
        return verified == ref.verified
                && Objects.equals(source, ref.source)
                && Objects.equals(type, ref.type)
                && Objects.equals(id, ref.id)
                && Objects.equals(version, ref.version);
    }

    @Override
    public int hashCode() {
        return Objects.hash(source, type, id, version, verified);
    }

    @Override
    public String toString() {
        return "Ref{" + source + ":" + type + ":" + id + "}";
    }
}
