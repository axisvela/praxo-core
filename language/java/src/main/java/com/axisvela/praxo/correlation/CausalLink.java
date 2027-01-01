package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;

public final class CausalLink {
    public String type = "";
    public Ref target = new Ref();

    public CausalLink() {
    }

    public CausalLink(String type, Ref target) {
        this.type = type == null ? "" : type;
        this.target = target == null ? new Ref() : target;
    }

    public CausalLink copy() {
        return new CausalLink(type, target == null ? null : target.copy());
    }

    public Map<String, Object> toMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("type", type);
        out.put("target", target == null ? new Ref().toMap() : target.toMap());
        return out;
    }

    public Map<String, Object> toProjectedMap() {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("type", type);
        out.put("target", target == null
                ? new Ref().toProjectedMap() : target.toProjectedMap());
        return out;
    }

    @Override
    public boolean equals(Object other) {
        if (!(other instanceof CausalLink link)) {
            return false;
        }
        return Objects.equals(type, link.type) && Objects.equals(target, link.target);
    }

    @Override
    public int hashCode() {
        return Objects.hash(type, target);
    }
}
