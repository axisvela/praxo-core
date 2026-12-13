package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.util.Json;

import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

final class PortableJson {
    private static final int MAX_INPUT_BYTES = 1 << 20;
    private static final int MAX_DEPTH = 64;

    private PortableJson() {
    }

    static Map<String, Object> parse(byte[] data) {
        if (data.length > MAX_INPUT_BYTES) {
            throw failure("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit");
        }
        String text;
        try {
            text = StandardCharsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(data))
                    .toString();
        } catch (CharacterCodingException error) {
            throw failure("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8");
        }
        if (hasDuplicateKeys(text)) {
            throw failure("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key");
        }
        Object value;
        try {
            value = Json.parse(text);
        } catch (IllegalArgumentException error) {
            String message = error.getMessage() == null ? "" : error.getMessage();
            String code = message.contains("trailing") ? "CONFIG_JSON_TRAILING" : "CONFIG_JSON_INVALID";
            throw failure(code, "configuration is not valid JSON");
        }
        if (!(value instanceof Map<?, ?> map)) {
            throw failure("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object");
        }
        @SuppressWarnings("unchecked")
        Map<String, Object> document = (Map<String, Object>) map;
        return document;
    }

    static boolean hasNull(Object value) {
        if (value == null) {
            return true;
        }
        if (value instanceof Map<?, ?> map) {
            return map.values().stream().anyMatch(PortableJson::hasNull);
        }
        if (value instanceof List<?> list) {
            return list.stream().anyMatch(PortableJson::hasNull);
        }
        return false;
    }

    private static PortableConfigException failure(String code, String message) {
        return new PortableConfigException(List.of(
                new PortableDiagnostic("parse", code, List.of(), message)));
    }

    private static boolean hasDuplicateKeys(String text) {
        record Context(boolean object, Set<String> keys, boolean[] expectKey) {
        }
        Deque<Context> stack = new ArrayDeque<>();
        int index = 0;
        while (index < text.length()) {
            char character = text.charAt(index);
            if (character == '"') {
                int start = index;
                int end = index + 1;
                while (end < text.length()) {
                    if (text.charAt(end) == '\\') {
                        end += 2;
                        continue;
                    }
                    if (text.charAt(end) == '"') {
                        break;
                    }
                    end++;
                }
                if (end >= text.length()) {
                    return false;
                }
                Object decoded;
                try {
                    decoded = Json.parse(text.substring(start, end + 1));
                } catch (IllegalArgumentException error) {
                    return false;
                }
                index = end + 1;
                Context top = stack.peek();
                if (top != null && top.object() && top.expectKey()[0]) {
                    int next = index;
                    while (next < text.length() && Character.isWhitespace(text.charAt(next))) {
                        next++;
                    }
                    if (next < text.length() && text.charAt(next) == ':') {
                        if (!top.keys().add((String) decoded)) {
                            return true;
                        }
                        top.expectKey()[0] = false;
                    }
                }
                continue;
            }
            switch (character) {
                case '{' -> stack.push(new Context(true, new HashSet<>(), new boolean[] { true }));
                case '[' -> stack.push(new Context(false, new HashSet<>(), new boolean[] { false }));
                case '}', ']' -> {
                    if (!stack.isEmpty()) {
                        stack.pop();
                    }
                }
                case ',' -> {
                    Context top = stack.peek();
                    if (top != null && top.object()) {
                        top.expectKey()[0] = true;
                    }
                }
                default -> {
                }
            }
            if (stack.size() > MAX_DEPTH) {
                throw failure("CONFIG_JSON_TOO_DEEP", "configuration exceeds the nesting limit");
            }
            index++;
        }
        return false;
    }
}
