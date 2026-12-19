package com.axisvela.praxo.tool;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.model.ToolSpec;

import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Registry {
    private final Map<String, Tool> tools = new LinkedHashMap<>();

    public synchronized void register(Tool tool) {
        tools.put(tool.name(), tool);
    }

    public synchronized Tool get(String name) {
        Tool tool = tools.get(name);
        if (tool == null) {
            throw PraxoException.toolNotFound("tool not found: " + name);
        }
        return tool;
    }

    public synchronized List<ToolSpec> specs() {
        List<ToolSpec> out = new ArrayList<>();
        for (Tool tool : tools.values()) {
            out.add(specOf(tool));
        }
        out.sort((left, right) ->
                compareCodePoints(left.name(), right.name()));
        return out;
    }

    private static int compareCodePoints(String left, String right) {
        int leftIndex = 0;
        int rightIndex = 0;
        while (leftIndex < left.length() && rightIndex < right.length()) {
            int leftPoint = left.codePointAt(leftIndex);
            int rightPoint = right.codePointAt(rightIndex);
            if (leftPoint != rightPoint) {
                return Integer.compare(leftPoint, rightPoint);
            }
            leftIndex += Character.charCount(leftPoint);
            rightIndex += Character.charCount(rightPoint);
        }
        return Integer.compare(
                left.length() - leftIndex, right.length() - rightIndex);
    }

    private static ToolSpec specOf(Tool tool) {
        if (tool instanceof SpecProvider provider) {
            return provider.spec();
        }
        try {
            Method method = tool.getClass().getMethod("spec");
            Object value = method.invoke(tool);
            if (value instanceof ToolSpec spec) {
                return spec;
            }
        } catch (ReflectiveOperationException | RuntimeException ignored) {
            // A tool without a spec() method uses the default name/description.
        }
        return new ToolSpec(tool.name(), tool.description());
    }

    public synchronized int size() {
        return tools.size();
    }
}
