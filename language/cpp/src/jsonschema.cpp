#include "praxo/jsonschema.hpp"

#include <cmath>
#include <limits>
#include <regex>
#include <stdexcept>

namespace praxo {

namespace {

void visit(const Json& schema, const Json& data, const std::string& path,
           std::vector<ValidationError>& errors);

void check_enum(const Json& schema, const Json& data, const std::string& path,
                std::vector<ValidationError>& errors) {
    if (!schema.contains("enum") || !schema.at("enum").is_array()) return;
    const auto& values = schema.at("enum").as_array();
    if (values.empty()) return;
    for (const auto& value : values) {
        if (value == data) return;
    }
    errors.push_back({path, "value not in enum"});
}

void visit_object(const Json& schema, const Json& data, const std::string& path,
                  std::vector<ValidationError>& errors) {
    if (!data.is_object()) {
        errors.push_back({path, "expected object"});
        return;
    }
    if (schema.contains("required") && schema.at("required").is_array()) {
        for (const auto& item : schema.at("required").as_array()) {
            if (!item.is_string()) continue;
            const std::string& name = item.as_string();
            if (!data.contains(name)) {
                errors.push_back({path + "." + name, "required field missing"});
            }
        }
    }
    if (schema.contains("properties") && schema.at("properties").is_object()) {
        for (const auto& [name, child] : schema.at("properties").as_object()) {
            if (data.contains(name)) {
                visit(child, data.at(name), path + "." + name, errors);
            }
        }
    }
    check_enum(schema, data, path, errors);
}

void visit_array(const Json& schema, const Json& data, const std::string& path,
                 std::vector<ValidationError>& errors) {
    if (!data.is_array()) {
        errors.push_back({path, "expected array"});
        return;
    }
    if (schema.contains("items")) {
        const Json& items = schema.at("items");
        for (std::size_t i = 0; i < data.as_array().size(); ++i) {
            visit(items, data.as_array()[i], path + "[" + std::to_string(i) + "]", errors);
        }
    }
    check_enum(schema, data, path, errors);
}

void visit_string(const Json& schema, const Json& data, const std::string& path,
                  std::vector<ValidationError>& errors) {
    if (!data.is_string()) {
        errors.push_back({path, "expected string"});
        return;
    }
    const std::string& text = data.as_string();
    std::size_t length = utf8_length(text);
    auto read_length = [&](const char* key) -> std::size_t {
        if (!schema.contains(key) || !schema.at(key).is_number()) return 0;
        double raw = schema.at(key).as_number();
        if (!std::isfinite(raw) || raw <= 0) return 0;
        double limit = static_cast<double>(std::numeric_limits<std::size_t>::max());
        if (raw >= limit) return std::numeric_limits<std::size_t>::max();
        return static_cast<std::size_t>(raw);
    };
    std::size_t min_length = read_length("minLength");
    std::size_t max_length = read_length("maxLength");
    if (min_length > 0 && length < min_length) {
        errors.push_back({path, "min length " + std::to_string(min_length) +
                                  ", got " + std::to_string(length)});
    }
    if (max_length > 0 && length > max_length) {
        errors.push_back({path, "max length " + std::to_string(max_length) +
                                  ", got " + std::to_string(length)});
    }
    if (schema.contains("pattern") && schema.at("pattern").is_string()) {
        try {
            std::regex pattern(schema.at("pattern").as_string());
            if (!std::regex_search(text, pattern)) {
                errors.push_back({path, "pattern '" + schema.at("pattern").as_string() +
                                          "' not matched"});
            }
        } catch (const std::regex_error&) {
            errors.push_back({path, "invalid pattern '" + schema.at("pattern").as_string() + "'"});
        }
    }
    check_enum(schema, data, path, errors);
}

void visit_number(const Json& schema, const std::string& kind, const Json& data,
                  const std::string& path, std::vector<ValidationError>& errors) {
    if (!data.is_number()) {
        errors.push_back({path, "expected number"});
        return;
    }
    double value = data.as_number();
    if (kind == "integer" && std::floor(value) != value) {
        errors.push_back({path, "expected integer"});
        return;
    }
    check_enum(schema, data, path, errors);
    if (schema.contains("minimum") && schema.at("minimum").is_number() &&
        schema.at("minimum").as_number() != 0 && value < schema.at("minimum").as_number()) {
        errors.push_back({path, "value below minimum"});
    }
    if (schema.contains("maximum") && schema.at("maximum").is_number() &&
        schema.at("maximum").as_number() != 0 && value > schema.at("maximum").as_number()) {
        errors.push_back({path, "value above maximum"});
    }
}

void visit_boolean(const Json& schema, const Json& data, const std::string& path,
                   std::vector<ValidationError>& errors) {
    if (!data.is_bool()) {
        errors.push_back({path, "expected boolean"});
        return;
    }
    check_enum(schema, data, path, errors);
}

void visit(const Json& schema, const Json& data, const std::string& path,
           std::vector<ValidationError>& errors) {
    std::string kind = schema.contains("type") && schema.at("type").is_string()
        ? schema.at("type").as_string() : "";
    if (data.is_null()) {
        if (!kind.empty()) {
            errors.push_back({path, "expected " + kind + ", got null"});
        } else {
            check_enum(schema, data, path, errors);
        }
        return;
    }
    if (kind == "object") visit_object(schema, data, path, errors);
    else if (kind == "array") visit_array(schema, data, path, errors);
    else if (kind == "string") visit_string(schema, data, path, errors);
    else if (kind == "number" || kind == "integer") visit_number(schema, kind, data, path, errors);
    else if (kind == "boolean") visit_boolean(schema, data, path, errors);
    else if (kind.empty()) check_enum(schema, data, path, errors);
}

void validate_shape(const Json& schema, int depth) {
    if (depth > 64) throw std::invalid_argument("schema nesting exceeds capacity");
    if (!schema.is_object()) throw std::invalid_argument("schema must be an object");
    for (const char* keyword : {"type", "pattern", "description"}) {
        if (schema.contains(keyword) && !schema.at(keyword).is_null()
                && !schema.at(keyword).is_string()) {
            throw std::invalid_argument(std::string("invalid schema ") + keyword);
        }
    }
    if (schema.contains("properties") && !schema.at("properties").is_null()) {
        if (!schema.at("properties").is_object()) {
            throw std::invalid_argument("invalid schema properties");
        }
        for (const auto& [name, child] : schema.at("properties").as_object()) {
            (void)name;
            if (!child.is_null()) validate_shape(child, depth + 1);
        }
    }
    if (schema.contains("items") && !schema.at("items").is_null()) {
        validate_shape(schema.at("items"), depth + 1);
    }
    if (schema.contains("required") && !schema.at("required").is_null()) {
        if (!schema.at("required").is_array()) {
            throw std::invalid_argument("invalid schema required");
        }
        for (const auto& item : schema.at("required").as_array()) {
            if (!item.is_string()) throw std::invalid_argument("invalid schema required");
        }
    }
    if (schema.contains("enum") && !schema.at("enum").is_null()
            && !schema.at("enum").is_array()) {
        throw std::invalid_argument("invalid schema enum");
    }
    for (const char* keyword : {"minLength", "maxLength"}) {
        if (schema.contains(keyword) && !schema.at(keyword).is_null()) {
            if (!schema.at(keyword).is_number()) {
                throw std::invalid_argument(std::string("invalid schema ") + keyword);
            }
            double value = schema.at(keyword).as_number();
            if (!std::isfinite(value) || std::floor(value) != value) {
                throw std::invalid_argument(std::string("invalid schema ") + keyword);
            }
        }
    }
    for (const char* keyword : {"minimum", "maximum"}) {
        if (schema.contains(keyword) && !schema.at(keyword).is_null()) {
            if (!schema.at(keyword).is_number()
                    || !std::isfinite(schema.at(keyword).as_number())) {
                throw std::invalid_argument(std::string("invalid schema ") + keyword);
            }
        }
    }
}

}  // namespace

std::vector<ValidationError> validate(const Json& schema, const Json& data) {
    validate_shape(schema, 0);
    std::vector<ValidationError> errors;
    visit(schema, data, "$", errors);
    return errors;
}

}  // namespace praxo
