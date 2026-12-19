use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result};

#[derive(Debug, Clone, PartialEq)]
pub struct ValidationError {
    pub path: String,
    pub message: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Schema {
    value: Value,
}

impl Schema {
    pub fn from_json(raw: &str) -> Result<Self> {
        let value: Value = serde_json::from_str(raw)
            .map_err(|error| PraxoError::new("SCHEMA_INVALID", error.to_string()))?;
        if !value.is_object() {
            return Err(PraxoError::new(
                "SCHEMA_INVALID",
                "schema must be an object",
            ));
        }
        validate_shape(&value, 0)?;
        Ok(Self { value })
    }

    pub fn validate(&self, data: &Value) -> Vec<ValidationError> {
        validate(&self.value, data)
    }
}

fn validate_shape(schema: &Value, depth: usize) -> Result<()> {
    if depth > 64 {
        return Err(PraxoError::new("SCHEMA_INVALID", "schema nesting exceeds capacity"));
    }
    let object = schema
        .as_object()
        .ok_or_else(|| PraxoError::new("SCHEMA_INVALID", "schema must be an object"))?;
    for keyword in ["type", "pattern", "description"] {
        if let Some(value) = object.get(keyword) {
            if !value.is_null() && !value.is_string() {
                return Err(PraxoError::new(
                    "SCHEMA_INVALID",
                    format!("invalid schema {keyword}"),
                ));
            }
        }
    }
    if let Some(properties) = object.get("properties") {
        if !properties.is_null() {
            let map = properties.as_object().ok_or_else(|| {
                PraxoError::new("SCHEMA_INVALID", "invalid schema properties")
            })?;
            for child in map.values() {
                if !child.is_null() {
                    validate_shape(child, depth + 1)?;
                }
            }
        }
    }
    if let Some(items) = object.get("items") {
        if !items.is_null() {
            validate_shape(items, depth + 1)?;
        }
    }
    if let Some(required) = object.get("required") {
        if !required.is_null() {
            let list = required.as_array().ok_or_else(|| {
                PraxoError::new("SCHEMA_INVALID", "invalid schema required")
            })?;
            if !list.iter().all(Value::is_string) {
                return Err(PraxoError::new("SCHEMA_INVALID", "invalid schema required"));
            }
        }
    }
    if let Some(values) = object.get("enum") {
        if !values.is_null() && !values.is_array() {
            return Err(PraxoError::new("SCHEMA_INVALID", "invalid schema enum"));
        }
    }
    for keyword in ["minLength", "maxLength"] {
        if let Some(value) = object.get(keyword) {
            if !value.is_null() && value.as_i64().is_none() {
                return Err(PraxoError::new(
                    "SCHEMA_INVALID",
                    format!("invalid schema {keyword}"),
                ));
            }
        }
    }
    for keyword in ["minimum", "maximum"] {
        if let Some(value) = object.get(keyword) {
            if !value.is_null()
                && !value.as_f64().is_some_and(f64::is_finite)
            {
                return Err(PraxoError::new(
                    "SCHEMA_INVALID",
                    format!("invalid schema {keyword}"),
                ));
            }
        }
    }
    Ok(())
}

pub fn validate(schema: &Value, data: &Value) -> Vec<ValidationError> {
    let mut errors = Vec::new();
    let empty = Map::new();
    visit(schema.as_object().unwrap_or(&empty), data, "$", &mut errors);
    errors
}

fn visit(schema: &Map<String, Value>, data: &Value, path: &str, errors: &mut Vec<ValidationError>) {
    let kind = schema.get("type").and_then(Value::as_str).unwrap_or("");
    if data.is_null() {
        if !kind.is_empty() {
            errors.push(ValidationError {
                path: path.to_string(),
                message: format!("expected {kind}, got null"),
            });
        } else {
            check_enum(schema, data, path, errors);
        }
        return;
    }
    if kind.is_empty() {
        check_enum(schema, data, path, errors);
        return;
    }
    match kind {
        "object" => visit_object(schema, data, path, errors),
        "array" => visit_array(schema, data, path, errors),
        "string" => visit_string(schema, data, path, errors),
        "number" | "integer" => visit_number(schema, kind, data, path, errors),
        "boolean" => visit_boolean(schema, data, path, errors),
        _ => {}
    }
}

fn visit_object(
    schema: &Map<String, Value>,
    data: &Value,
    path: &str,
    errors: &mut Vec<ValidationError>,
) {
    let Some(object) = data.as_object() else {
        errors.push(ValidationError {
            path: path.to_string(),
            message: "expected object".to_string(),
        });
        return;
    };
    if let Some(required) = schema.get("required").and_then(Value::as_array) {
        for name in required.iter().filter_map(Value::as_str) {
            if !object.contains_key(name) {
                errors.push(ValidationError {
                    path: format!("{path}.{name}"),
                    message: "required field missing".to_string(),
                });
            }
        }
    }
    if let Some(properties) = schema.get("properties").and_then(Value::as_object) {
        for (key, child) in properties {
            if let Some(value) = object.get(key) {
                let empty = Map::new();
                visit(
                    child.as_object().unwrap_or(&empty),
                    value,
                    &format!("{path}.{key}"),
                    errors,
                );
            }
        }
    }
    check_enum(schema, data, path, errors);
}

fn visit_array(
    schema: &Map<String, Value>,
    data: &Value,
    path: &str,
    errors: &mut Vec<ValidationError>,
) {
    let Some(array) = data.as_array() else {
        errors.push(ValidationError {
            path: path.to_string(),
            message: "expected array".to_string(),
        });
        return;
    };
    if let Some(items) = schema.get("items").and_then(Value::as_object) {
        for (index, item) in array.iter().enumerate() {
            visit(items, item, &format!("{path}[{index}]"), errors);
        }
    }
    check_enum(schema, data, path, errors);
}

fn visit_string(
    schema: &Map<String, Value>,
    data: &Value,
    path: &str,
    errors: &mut Vec<ValidationError>,
) {
    let Some(text) = data.as_str() else {
        errors.push(ValidationError {
            path: path.to_string(),
            message: "expected string".to_string(),
        });
        return;
    };
    let length = text.chars().count();
    let min = schema.get("minLength").and_then(Value::as_u64).unwrap_or(0) as usize;
    let max = schema.get("maxLength").and_then(Value::as_u64).unwrap_or(0) as usize;
    if min > 0 && length < min {
        errors.push(ValidationError {
            path: path.to_string(),
            message: format!("min length {min}, got {length}"),
        });
    }
    if max > 0 && length > max {
        errors.push(ValidationError {
            path: path.to_string(),
            message: format!("max length {max}, got {length}"),
        });
    }
    if let Some(pattern) = schema.get("pattern").and_then(Value::as_str) {
        match crate::regex_profile::compile(pattern) {
            Ok(regex) => {
                if !regex.is_match(text) {
                    errors.push(ValidationError {
                        path: path.to_string(),
                        message: format!("pattern '{pattern}' not matched"),
                    });
                }
            }
            Err(error) => errors.push(ValidationError {
                path: path.to_string(),
                message: format!("invalid pattern '{pattern}': {error}"),
            }),
        }
    }
    check_enum(schema, data, path, errors);
}

fn visit_number(
    schema: &Map<String, Value>,
    kind: &str,
    data: &Value,
    path: &str,
    errors: &mut Vec<ValidationError>,
) {
    let Some(number) = data.as_f64() else {
        errors.push(ValidationError {
            path: path.to_string(),
            message: "expected number".to_string(),
        });
        return;
    };
    if kind == "integer" && number.fract() != 0.0 {
        errors.push(ValidationError {
            path: path.to_string(),
            message: format!("expected integer, got {number}"),
        });
        return;
    }
    check_enum(schema, data, path, errors);
    let minimum = schema.get("minimum").and_then(Value::as_f64).unwrap_or(0.0);
    let maximum = schema.get("maximum").and_then(Value::as_f64).unwrap_or(0.0);
    if minimum != 0.0 && number < minimum {
        errors.push(ValidationError {
            path: path.to_string(),
            message: format!("value {number} below minimum {minimum}"),
        });
    }
    if maximum != 0.0 && number > maximum {
        errors.push(ValidationError {
            path: path.to_string(),
            message: format!("value {number} above maximum {maximum}"),
        });
    }
}

fn visit_boolean(
    schema: &Map<String, Value>,
    data: &Value,
    path: &str,
    errors: &mut Vec<ValidationError>,
) {
    if !data.is_boolean() {
        errors.push(ValidationError {
            path: path.to_string(),
            message: "expected boolean".to_string(),
        });
        return;
    }
    check_enum(schema, data, path, errors);
}

fn enum_value_equal(left: &Value, right: &Value) -> bool {
    if left.is_number() && right.is_number() {
        if let (Some(a), Some(b)) = (left.as_f64(), right.as_f64()) {
            return a == b;
        }
    }
    match (left, right) {
        (Value::Array(left), Value::Array(right)) => {
            left.len() == right.len()
                && left
                    .iter()
                    .zip(right.iter())
                    .all(|(a, b)| enum_value_equal(a, b))
        }
        (Value::Object(left), Value::Object(right)) => {
            left.len() == right.len()
                && left.iter().all(|(key, value)| {
                    right
                        .get(key)
                        .is_some_and(|other| enum_value_equal(value, other))
                })
        }
        _ => left == right,
    }
}

fn check_enum(
    schema: &Map<String, Value>,
    data: &Value,
    path: &str,
    errors: &mut Vec<ValidationError>,
) {
    let Some(values) = schema.get("enum").and_then(Value::as_array) else {
        return;
    };
    if !values.is_empty()
        && !values.iter().any(|value| enum_value_equal(value, data))
    {
        errors.push(ValidationError {
            path: path.to_string(),
            message: format!("value not in enum: {values:?}"),
        });
    }
}
