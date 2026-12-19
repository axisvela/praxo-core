using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Praxo.Core;

public sealed record ValidationError(string Path, string Message);

public static class JsonSchema
{
    public static List<ValidationError> Validate(JsonNode? schema, JsonNode? data)
    {
        if (schema != null)
        {
            ValidateSchemaShape(schema);
        }
        var errors = new List<ValidationError>();
        Visit(schema as JsonObject ?? new JsonObject(), data, "$", errors);
        return errors;
    }

    private static void ValidateSchemaShape(JsonNode schema)
    {
        if (schema is not JsonObject root)
        {
            throw new ArgumentException("schema must be an object");
        }
        foreach (var keyword in new[] { "type", "pattern", "description" })
        {
            var value = root[keyword];
            if (value != null && !IsString(value))
            {
                throw new ArgumentException($"invalid schema {keyword}");
            }
        }
        if (root["properties"] is { } properties)
        {
            if (properties is not JsonObject propertyMap)
            {
                throw new ArgumentException("invalid schema properties");
            }
            foreach (var pair in propertyMap)
            {
                if (pair.Value == null)
                {
                    continue;
                }
                ValidateSchemaShape(pair.Value);
            }
        }
        if (root["items"] is { } items)
        {
            ValidateSchemaShape(items);
        }
        if (root["required"] is { } required)
        {
            if (required is not JsonArray names || names.Any(name => name == null || !IsString(name)))
            {
                throw new ArgumentException("invalid schema required");
            }
        }
        if (root["enum"] is { } choices && choices is not JsonArray)
        {
            throw new ArgumentException("invalid schema enum");
        }
        foreach (var keyword in new[] { "minLength", "maxLength" })
        {
            if (root[keyword] is { } value && (value is not JsonValue scalar
                || !scalar.TryGetValue<double>(out var length)
                || !double.IsFinite(length) || Math.Floor(length) != length))
            {
                throw new ArgumentException($"invalid schema {keyword}");
            }
        }
        foreach (var keyword in new[] { "minimum", "maximum" })
        {
            if (root[keyword] is { } value && (value is not JsonValue scalar
                || !scalar.TryGetValue<double>(out var number)
                || !double.IsFinite(number)))
            {
                throw new ArgumentException($"invalid schema {keyword}");
            }
        }
    }

    private static bool IsString(JsonNode value)
        => value is JsonValue scalar && scalar.GetValueKind() == JsonValueKind.String;

    private static bool IsNumber(JsonNode value)
        => value is JsonValue scalar && scalar.GetValueKind() == JsonValueKind.Number;

    private static void Visit(JsonObject schema, JsonNode? data, string path, List<ValidationError> errors)
    {
        var kind = Json.GetString(schema, "type") ?? "";
        if (data == null)
        {
            if (kind.Length > 0)
            {
                errors.Add(new ValidationError(path, $"expected {kind}, got null"));
            }
            else
            {
                CheckEnum(schema, data, path, errors);
            }
            return;
        }

        switch (kind)
        {
            case "object":
                if (VisitObject(schema, data, path, errors))
                {
                    CheckEnum(schema, data, path, errors);
                }
                break;
            case "array":
                if (VisitArray(schema, data, path, errors))
                {
                    CheckEnum(schema, data, path, errors);
                }
                break;
            case "string":
                if (VisitString(schema, data, path, errors))
                {
                    CheckEnum(schema, data, path, errors);
                }
                break;
            case "number":
            case "integer":
                if (VisitNumber(schema, kind, data, path, errors))
                {
                    CheckEnum(schema, data, path, errors);
                }
                break;
            case "boolean":
                if (VisitBoolean(schema, data, path, errors))
                {
                    CheckEnum(schema, data, path, errors);
                }
                break;
            case "":
                CheckEnum(schema, data, path, errors);
                break;
        }
    }

    private static bool VisitObject(JsonObject schema, JsonNode? data, string path, List<ValidationError> errors)
    {
        if (data is not JsonObject obj)
        {
            errors.Add(new ValidationError(path, "expected object"));
            return false;
        }
        foreach (var required in Json.Array(Json.Get(schema, "required")))
        {
            var name = required is JsonValue value && value.TryGetValue<string>(out var text) ? text : null;
            if (name != null && !obj.ContainsKey(name))
            {
                errors.Add(new ValidationError($"{path}.{name}", "required field missing"));
            }
        }
        if (Json.Get(schema, "properties") is JsonObject properties)
        {
            foreach (var pair in properties)
            {
                if (pair.Value == null || !obj.TryGetPropertyValue(pair.Key, out var value))
                {
                    continue;
                }
                Visit(pair.Value as JsonObject ?? new JsonObject(), value, $"{path}.{pair.Key}", errors);
            }
        }
        return true;
    }

    private static bool VisitArray(JsonObject schema, JsonNode? data, string path, List<ValidationError> errors)
    {
        if (data is not JsonArray array)
        {
            errors.Add(new ValidationError(path, "expected array"));
            return false;
        }
        if (Json.Get(schema, "items") is JsonObject items)
        {
            for (var index = 0; index < array.Count; index++)
            {
                Visit(items, array[index], $"{path}[{index}]", errors);
            }
        }
        return true;
    }

    private static bool VisitString(JsonObject schema, JsonNode? data, string path, List<ValidationError> errors)
    {
        var text = data is JsonValue value && value.TryGetValue<string>(out var result) ? result : null;
        if (text == null)
        {
            errors.Add(new ValidationError(path, "expected string"));
            return false;
        }
        var length = text.EnumerateRunes().Count();
        var min = Json.GetInt(schema, "minLength");
        var max = Json.GetInt(schema, "maxLength");
        if (min > 0 && length < min)
        {
            errors.Add(new ValidationError(path, $"min length {min}, got {length}"));
        }
        if (max > 0 && length > max)
        {
            errors.Add(new ValidationError(path, $"max length {max}, got {length}"));
        }
        var pattern = Json.GetString(schema, "pattern");
        if (pattern != null)
        {
            try
            {
                if (!Regex.IsMatch(text, pattern))
                {
                    errors.Add(new ValidationError(path, $"pattern '{pattern}' not matched"));
                }
            }
            catch (ArgumentException ex)
            {
                errors.Add(new ValidationError(path, $"invalid pattern '{pattern}': {ex.Message}"));
            }
        }
        return true;
    }

    private static bool VisitNumber(JsonObject schema, string kind, JsonNode? data, string path, List<ValidationError> errors)
    {
        if (data is not JsonValue value || value.GetValueKind() != JsonValueKind.Number
            || !value.TryGetValue<double>(out var number))
        {
            errors.Add(new ValidationError(path, "expected number"));
            return false;
        }
        if (kind == "integer" && number % 1 != 0)
        {
            errors.Add(new ValidationError(path, $"expected integer, got {number}"));
            return false;
        }
        var minimum = Json.GetNumber(schema, "minimum");
        var maximum = Json.GetNumber(schema, "maximum");
        if (minimum != 0 && number < minimum)
        {
            errors.Add(new ValidationError(path, $"value {number} below minimum {minimum}"));
        }
        if (maximum != 0 && number > maximum)
        {
            errors.Add(new ValidationError(path, $"value {number} above maximum {maximum}"));
        }
        return true;
    }

    private static bool VisitBoolean(JsonObject schema, JsonNode? data, string path, List<ValidationError> errors)
    {
        if (data is not JsonValue value || value.GetValueKind() != JsonValueKind.True
            && value.GetValueKind() != JsonValueKind.False)
        {
            errors.Add(new ValidationError(path, "expected boolean"));
            return false;
        }
        return true;
    }

    private static void CheckEnum(JsonObject schema, JsonNode? data, string path, List<ValidationError> errors)
    {
        if (Json.Get(schema, "enum") is not JsonArray values || values.Count == 0)
        {
            return;
        }
        foreach (var value in values)
        {
            if (EnumEquals(value, data))
            {
                return;
            }
        }
        errors.Add(new ValidationError(path, "value not in enum"));
    }

    private static bool EnumEquals(JsonNode? left, JsonNode? right)
    {
        if (left == null || right == null)
        {
            return left == null && right == null;
        }
        if (left is JsonObject leftObject && right is JsonObject rightObject)
        {
            if (leftObject.Count != rightObject.Count)
            {
                return false;
            }
            foreach (var pair in leftObject)
            {
                if (!rightObject.TryGetPropertyValue(pair.Key, out var value)
                    || !EnumEquals(pair.Value, value))
                {
                    return false;
                }
            }
            return true;
        }
        if (left is JsonArray leftArray && right is JsonArray rightArray)
        {
            if (leftArray.Count != rightArray.Count)
            {
                return false;
            }
            for (var index = 0; index < leftArray.Count; index++)
            {
                if (!EnumEquals(leftArray[index], rightArray[index]))
                {
                    return false;
                }
            }
            return true;
        }
        if (left is JsonValue leftValue && right is JsonValue rightValue)
        {
            if (leftValue.GetValueKind() == JsonValueKind.Number
                && rightValue.GetValueKind() == JsonValueKind.Number)
            {
                return leftValue.TryGetValue<double>(out var leftNumber)
                    && rightValue.TryGetValue<double>(out var rightNumber)
                    && leftNumber == rightNumber;
            }
            if (leftValue.GetValueKind() == JsonValueKind.String
                && rightValue.GetValueKind() == JsonValueKind.String)
            {
                return leftValue.GetValue<string>() == rightValue.GetValue<string>();
            }
            if (leftValue.GetValueKind() is JsonValueKind.True or JsonValueKind.False
                && rightValue.GetValueKind() is JsonValueKind.True or JsonValueKind.False)
            {
                return leftValue.GetValueKind() == rightValue.GetValueKind();
            }
        }
        return Json.DeepEquals(left, right);
    }
}
