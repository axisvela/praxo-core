use std::collections::HashSet;

use serde_json::Value;

use super::diagnostics::{diag, Diagnostic};

fn has_duplicate_keys(text: &str) -> bool {
    struct Context {
        object: bool,
        keys: HashSet<String>,
        expect_key: bool,
    }
    let bytes = text.as_bytes();
    let mut stack: Vec<Context> = Vec::new();
    let mut index = 0;
    while index < bytes.len() {
        match bytes[index] {
            b'"' => {
                let start = index;
                let mut end = index + 1;
                while end < bytes.len() {
                    if bytes[end] == b'\\' {
                        end += 2;
                        continue;
                    }
                    if bytes[end] == b'"' {
                        break;
                    }
                    end += 1;
                }
                if end >= bytes.len() {
                    return false;
                }
                let decoded: String = match serde_json::from_str(&text[start..=end]) {
                    Ok(value) => value,
                    Err(_) => return false,
                };
                index = end + 1;
                if let Some(top) = stack.last_mut() {
                    if top.object && top.expect_key {
                        let mut next = index;
                        while next < bytes.len() && bytes[next].is_ascii_whitespace() {
                            next += 1;
                        }
                        if next < bytes.len() && bytes[next] == b':' {
                            if !top.keys.insert(decoded) {
                                return true;
                            }
                            top.expect_key = false;
                        }
                    }
                }
                continue;
            }
            b'{' => stack.push(Context {
                object: true,
                keys: HashSet::new(),
                expect_key: true,
            }),
            b'[' => stack.push(Context {
                object: false,
                keys: HashSet::new(),
                expect_key: false,
            }),
            b'}' | b']' => {
                stack.pop();
            }
            b',' => {
                if let Some(top) = stack.last_mut() {
                    if top.object {
                        top.expect_key = true;
                    }
                }
            }
            _ => {}
        }
        index += 1;
    }
    false
}

pub(crate) fn parse_document(data: &[u8]) -> std::result::Result<Value, Diagnostic> {
    if data.len() > (1 << 20) {
        return Err(diag(
            "parse",
            "CONFIG_JSON_TOO_LARGE",
            Vec::new(),
            "configuration exceeds the input limit",
        ));
    }
    let text = std::str::from_utf8(data).map_err(|_| {
        diag(
            "parse",
            "CONFIG_JSON_INVALID_UTF8",
            Vec::new(),
            "input is not valid UTF-8",
        )
    })?;
    if has_duplicate_keys(text) {
        return Err(diag(
            "parse",
            "CONFIG_JSON_DUPLICATE_KEY",
            Vec::new(),
            "duplicate JSON object key",
        ));
    }
    let value: Value = serde_json::from_str(text).map_err(|error| {
        let trailing = error.to_string().contains("trailing characters");
        diag(
            "parse",
            if trailing {
                "CONFIG_JSON_TRAILING"
            } else {
                "CONFIG_JSON_INVALID"
            },
            Vec::new(),
            "configuration is not valid JSON",
        )
    })?;
    if !value.is_object() {
        return Err(diag(
            "parse",
            "CONFIG_JSON_NOT_OBJECT",
            Vec::new(),
            "configuration must be a JSON object",
        ));
    }
    Ok(value)
}

pub(crate) fn has_null(value: &Value) -> bool {
    match value {
        Value::Null => true,
        Value::Array(items) => items.iter().any(has_null),
        Value::Object(map) => map.values().any(has_null),
        _ => false,
    }
}

pub(crate) fn binding_safe(value: &str) -> bool {
    !value.is_empty()
        && !value.starts_with('.')
        && !value.contains("://")
        && !value.contains('/')
        && !value.contains('\\')
        && !value.contains(' ')
        && !value.contains('\t')
        && !value.contains('\n')
}
