package com.axisvela.praxo.jsonschema;

import com.axisvela.praxo.util.Json;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.regex.PatternSyntaxException;

public final class JsonSchema {
    private JsonSchema() {
    }

    public static List<ValidationError> validate(
            Map<String, Object> schema, Object data) {
        validateSchemaShape(schema);
        List<ValidationError> errors = new ArrayList<>();
        visit(schema, data, "$", errors);
        return errors;
    }

    private static void validateSchemaShape(Map<String, Object> schema) {
        if (schema == null) {
            throw new IllegalArgumentException("schema must be an object");
        }
        for (String keyword : List.of("type", "pattern", "description")) {
            Object value = schema.get(keyword);
            if (value != null && !(value instanceof String)) {
                throw new IllegalArgumentException("invalid schema " + keyword);
            }
        }
        Object properties = schema.get("properties");
        if (properties != null) {
            if (!(properties instanceof Map<?, ?>)) {
                throw new IllegalArgumentException("invalid schema properties");
            }
            for (Object child : Json.asObject(properties).values()) {
                if (child == null) {
                    continue;
                }
                if (!(child instanceof Map<?, ?>)) {
                    throw new IllegalArgumentException("invalid schema property");
                }
                validateSchemaShape(Json.asObject(child));
            }
        }
        Object items = schema.get("items");
        if (items != null) {
            if (!(items instanceof Map<?, ?>)) {
                throw new IllegalArgumentException("invalid schema items");
            }
            validateSchemaShape(Json.asObject(items));
        }
        Object required = schema.get("required");
        if (required != null) {
            if (!(required instanceof List<?> list)) {
                throw new IllegalArgumentException("invalid schema required");
            }
            for (Object item : list) {
                if (!(item instanceof String)) {
                    throw new IllegalArgumentException("invalid schema required");
                }
            }
        }
        Object enumValues = schema.get("enum");
        if (enumValues != null && !(enumValues instanceof List<?>)) {
            throw new IllegalArgumentException("invalid schema enum");
        }
        for (String keyword : List.of("minLength", "maxLength")) {
            Object value = schema.get(keyword);
            if (value != null) {
                if (!(value instanceof Number)) {
                    throw new IllegalArgumentException("invalid schema " + keyword);
                }
                Json.integer(value);
            }
        }
        for (String keyword : List.of("minimum", "maximum")) {
            Object value = schema.get(keyword);
            if (value != null) {
                if (!(value instanceof Number)) {
                    throw new IllegalArgumentException("invalid schema " + keyword);
                }
                double number = Json.number(value);
                if (!Double.isFinite(number)) {
                    throw new IllegalArgumentException("invalid schema " + keyword);
                }
            }
        }
    }

    private static void visit(
            Map<String, Object> schema,
            Object data,
            String path,
            List<ValidationError> errors) {
        String type = schema.get("type") == null
                ? ""
                : Json.string(schema.get("type"));
        if (data == null) {
            if (!type.isEmpty()) {
                errors.add(new ValidationError(
                        path, "expected " + type + ", got null"));
            } else {
                checkEnum(schema, data, path, errors);
            }
            return;
        }
        switch (type) {
            case "object" -> visitObject(schema, data, path, errors);
            case "array" -> visitArray(schema, data, path, errors);
            case "string" -> visitString(schema, data, path, errors);
            case "number", "integer" -> visitNumber(schema, type, data, path, errors);
            case "boolean" -> visitBoolean(schema, data, path, errors);
            case "" -> checkEnum(schema, data, path, errors);
            default -> {
            }
        }
    }

    private static void visitObject(
            Map<String, Object> schema,
            Object data,
            String path,
            List<ValidationError> errors) {
        if (!(data instanceof Map<?, ?> object)) {
            errors.add(new ValidationError(path, "expected object"));
            return;
        }
        Object required = schema.get("required");
        if (required != null) {
            for (Object item : Json.asArray(required)) {
                String name = Json.string(item);
                if (!object.containsKey(name)) {
                    errors.add(new ValidationError(
                            path + "." + name, "required field missing"));
                }
            }
        }
        Object properties = schema.get("properties");
        if (properties != null) {
            Map<String, Object> propertyMap = Json.asObject(properties);
            for (Map.Entry<String, Object> entry : propertyMap.entrySet()) {
                if (object.containsKey(entry.getKey())) {
                    visit(Json.asObject(entry.getValue()),
                            object.get(entry.getKey()),
                            path + "." + entry.getKey(),
                            errors);
                }
            }
        }
        checkEnum(schema, data, path, errors);
    }

    private static void visitArray(
            Map<String, Object> schema,
            Object data,
            String path,
            List<ValidationError> errors) {
        if (!(data instanceof List<?> list)) {
            errors.add(new ValidationError(path, "expected array"));
            return;
        }
        Object items = schema.get("items");
        if (items != null) {
            Map<String, Object> itemSchema = Json.asObject(items);
            for (int index = 0; index < list.size(); index++) {
                visit(itemSchema, list.get(index),
                        path + "[" + index + "]", errors);
            }
        }
        checkEnum(schema, data, path, errors);
    }

    private static void visitString(
            Map<String, Object> schema,
            Object data,
            String path,
            List<ValidationError> errors) {
        if (!(data instanceof String text)) {
            errors.add(new ValidationError(path, "expected string"));
            return;
        }
        int length = text.codePointCount(0, text.length());
        int min = schema.get("minLength") == null
                ? 0 : Json.intValue(schema.get("minLength"));
        int max = schema.get("maxLength") == null
                ? 0 : Json.intValue(schema.get("maxLength"));
        if (min > 0 && length < min) {
            errors.add(new ValidationError(
                    path, "min length " + min + ", got " + length));
        }
        if (max > 0 && length > max) {
            errors.add(new ValidationError(
                    path, "max length " + max + ", got " + length));
        }
        Object pattern = schema.get("pattern");
        if (pattern != null && !Json.string(pattern).isEmpty()) {
            String source = Json.string(pattern);
            try {
                if (!PortablePattern.compile(source).matcher(text).find()) {
                    errors.add(new ValidationError(
                            path, "pattern '" + source + "' not matched"));
                }
            } catch (PatternSyntaxException error) {
                errors.add(new ValidationError(
                        path, "invalid pattern '" + source + "': " + error));
            }
        }
        checkEnum(schema, data, path, errors);
    }

    private static void visitNumber(
            Map<String, Object> schema,
            String type,
            Object data,
            String path,
            List<ValidationError> errors) {
        if (!(data instanceof Number number)) {
            errors.add(new ValidationError(path, "expected number"));
            return;
        }
        double value = number.doubleValue();
        if (type.equals("integer") && value != Math.rint(value)) {
            errors.add(new ValidationError(
                    path, "expected integer, got " + value));
            return;
        }
        checkEnum(schema, data, path, errors);
        double min = schema.get("minimum") == null
                ? 0 : Json.number(schema.get("minimum"));
        double max = schema.get("maximum") == null
                ? 0 : Json.number(schema.get("maximum"));
        if (min != 0 && value < min) {
            errors.add(new ValidationError(
                    path, "value " + value + " below minimum " + min));
        }
        if (max != 0 && value > max) {
            errors.add(new ValidationError(
                    path, "value " + value + " above maximum " + max));
        }
    }

    private static void visitBoolean(
            Map<String, Object> schema,
            Object data,
            String path,
            List<ValidationError> errors) {
        if (!(data instanceof Boolean)) {
            errors.add(new ValidationError(path, "expected boolean"));
            return;
        }
        checkEnum(schema, data, path, errors);
    }

    private static void checkEnum(
            Map<String, Object> schema,
            Object data,
            String path,
            List<ValidationError> errors) {
        Object raw = schema.get("enum");
        if (raw == null) {
            return;
        }
        List<Object> values = Json.asArray(raw);
        if (!values.isEmpty() && values.stream().noneMatch(item -> enumEquals(item, data))) {
            errors.add(new ValidationError(
                    path, "value not in enum: " + Json.stringify(values)));
        }
    }

    private static boolean enumEquals(Object item, Object data) {
        if (item == data) {
            return true;
        }
        if (item == null || data == null) {
            return false;
        }
        if (item instanceof Number left && data instanceof Number right) {
            double a = left.doubleValue();
            double b = right.doubleValue();
            return Double.isFinite(a) && Double.isFinite(b) && a == b;
        }
        if (item instanceof List<?> left && data instanceof List<?> right) {
            if (left.size() != right.size()) {
                return false;
            }
            for (int index = 0; index < left.size(); index++) {
                if (!enumEquals(left.get(index), right.get(index))) {
                    return false;
                }
            }
            return true;
        }
        if (item instanceof Map<?, ?> left && data instanceof Map<?, ?> right) {
            if (left.size() != right.size()) {
                return false;
            }
            for (Map.Entry<?, ?> entry : left.entrySet()) {
                if (!right.containsKey(entry.getKey())
                        || !enumEquals(entry.getValue(),
                                right.get(entry.getKey()))) {
                    return false;
                }
            }
            return true;
        }
        return Objects.equals(item, data);
    }

}
