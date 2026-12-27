package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.tool.SpecProvider;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

final class Contract04Support {
    private Contract04Support() {}

    static Contract04.ConfigurationError failure(String code, String... path) {
        return error("binding", code, path);
    }

    static Contract04.ConfigurationError error(String stage, String code, String... path) {
        return new Contract04.ConfigurationError(List.of(new Contract04.Diagnostic(stage, code, List.of(path))), null);
    }

    static Map<String, Object> parse(byte[] data) {
        if (data == null) throw error("parse", "CONFIG_JSON_INVALID");
        try { return PortableJson.parse(data); }
        catch (PortableConfigException error) { throw translate(error.diagnostics()); }
    }

    static Contract04.ConfigurationError translate(List<PortableDiagnostic> diagnostics) {
        return new Contract04.ConfigurationError(diagnostics.stream().map(d ->
                new Contract04.Diagnostic(d.stage(), d.code(), d.path())).toList(), null);
    }

    static Map<String, Object> map(Object value) {
        Map<String, Object> map = PortableValidator.map(value);
        return map == null ? Map.of() : map;
    }

    static List<Object> list(Object value) {
        List<Object> list = PortableValidator.list(value);
        return list == null ? List.of() : list;
    }

    static String text(Object value) { return PortableValidator.string(value); }

    static Object copy(Object value) { return Json.parse(Json.stringify(value)); }

    static Map<String, Object> copyMap(Map<String, Object> value) {
        return value == null ? null : Json.asObject(copy(value));
    }

    static ToolSpec spec(ToolSpec value) {
        return new ToolSpec(value.name(), value.description(), copyMap(value.parameters()), value.risk());
    }

    static Request request(Request value) {
        List<Message> messages = value.messages().stream().map(m -> Message.fromWire(copy(m.toWire()))).toList();
        return new Request(value.model(), new ArrayList<>(messages), value.tools().stream().map(Contract04Support::spec).toList(),
                value.toolChoice(), value.responseFormat() == null ? null : new com.axisvela.praxo.model.ResponseFormat(
                        value.responseFormat().name(), copyMap(value.responseFormat().schema())),
                value.cacheHint(), value.temperature());
    }

    static Tool freeze(Tool source) {
        String name = source.name(), description = source.description();
        ToolSpec descriptor = spec(source instanceof SpecProvider provider ? provider.spec() : new ToolSpec(name, description));
        if (!name.equals(descriptor.name())) throw new Contract04.DelegationError("input-denied");
        class Frozen implements Tool, SpecProvider {
            public String name() { return name; }
            public String description() { return description; }
            public Object invoke(Map<String, Object> args) throws Exception { return source.invoke(args); }
            public ToolSpec spec() { return Contract04Support.spec(descriptor); }
        }
        return new Frozen();
    }
}
