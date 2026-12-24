use std::fmt;

use serde::de::{self, MapAccess, SeqAccess, Visitor};
use serde::{Deserialize, Deserializer};
use serde_json::{Map, Number, Value};

use super::diagnostics::{diag, Diagnostic};

pub const MAX_INPUT_BYTES: usize = 1 << 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum JsonParseKind {
    TooLarge,
    Utf8,
    DuplicateKey,
    Trailing,
    Invalid,
}

struct StrictValue(Value);

impl<'de> Deserialize<'de> for StrictValue {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        struct StrictVisitor;

        impl<'de> Visitor<'de> for StrictVisitor {
            type Value = StrictValue;

            fn expecting(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
                formatter.write_str("a JSON value")
            }

            fn visit_bool<E>(self, value: bool) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::Bool(value)))
            }

            fn visit_i64<E>(self, value: i64) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::Number(value.into())))
            }

            fn visit_u64<E>(self, value: u64) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::Number(value.into())))
            }

            fn visit_f64<E>(self, value: f64) -> Result<Self::Value, E>
            where
                E: de::Error,
            {
                let number = Number::from_f64(value)
                    .ok_or_else(|| E::custom("non-finite numbers are not allowed"))?;
                Ok(StrictValue(Value::Number(number)))
            }

            fn visit_str<E>(self, value: &str) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::String(value.to_string())))
            }

            fn visit_string<E>(self, value: String) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::String(value)))
            }

            fn visit_unit<E>(self) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::Null))
            }

            fn visit_none<E>(self) -> Result<Self::Value, E> {
                Ok(StrictValue(Value::Null))
            }

            fn visit_seq<A>(self, mut seq: A) -> Result<Self::Value, A::Error>
            where
                A: SeqAccess<'de>,
            {
                let mut items = Vec::new();
                while let Some(item) = seq.next_element::<StrictValue>()? {
                    items.push(item.0);
                }
                Ok(StrictValue(Value::Array(items)))
            }

            fn visit_map<A>(self, mut map: A) -> Result<Self::Value, A::Error>
            where
                A: MapAccess<'de>,
            {
                let mut out = Map::new();
                while let Some(key) = map.next_key::<String>()? {
                    if out.contains_key(&key) {
                        return Err(de::Error::custom("duplicate JSON object key"));
                    }
                    let value = map.next_value::<StrictValue>()?;
                    out.insert(key, value.0);
                }
                Ok(StrictValue(Value::Object(out)))
            }
        }

        deserializer.deserialize_any(StrictVisitor)
    }
}

pub(crate) fn parse_strict_json(data: &[u8]) -> std::result::Result<Value, JsonParseKind> {
    if data.len() > MAX_INPUT_BYTES {
        return Err(JsonParseKind::TooLarge);
    }
    let text = std::str::from_utf8(data).map_err(|_| JsonParseKind::Utf8)?;
    let mut deserializer = serde_json::Deserializer::from_str(text);
    let value = StrictValue::deserialize(&mut deserializer).map_err(|error| {
        let message = error.to_string();
        if message.contains("duplicate JSON object key") {
            JsonParseKind::DuplicateKey
        } else if message.contains("trailing characters") {
            JsonParseKind::Trailing
        } else {
            JsonParseKind::Invalid
        }
    })?;
    deserializer.end().map_err(|error| {
        if error.to_string().contains("trailing characters") {
            JsonParseKind::Trailing
        } else {
            JsonParseKind::Invalid
        }
    })?;
    Ok(value.0)
}

pub fn load_document(data: &[u8]) -> std::result::Result<Value, Diagnostic> {
    let value = parse_strict_json(data).map_err(|kind| {
        let (code, message) = match kind {
            JsonParseKind::TooLarge => {
                ("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit")
            }
            JsonParseKind::Utf8 => ("CONFIG_JSON_INVALID_UTF8", "input is not valid UTF-8"),
            JsonParseKind::DuplicateKey => {
                ("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key")
            }
            JsonParseKind::Trailing => ("CONFIG_JSON_TRAILING", "trailing data after JSON object"),
            JsonParseKind::Invalid => ("CONFIG_JSON_INVALID", "configuration is not valid JSON"),
        };
        diag("parse", code, Vec::new(), message)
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
