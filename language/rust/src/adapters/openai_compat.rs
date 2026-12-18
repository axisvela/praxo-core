use std::collections::BTreeMap;
use std::io::BufRead;

use crate::errors::{PraxoError, Result};
use crate::model::{Message, Response, ToolCall, Usage};

const MAX_TOOL_CALLS: usize = 1024;
const MAX_TOOL_METADATA_BYTES: usize = 8 << 20;

#[derive(Clone, Copy)]
struct StreamLimits {
    max_tool_calls: usize,
    max_tool_metadata_bytes: usize,
}

impl Default for StreamLimits {
    fn default() -> Self {
        Self {
            max_tool_calls: MAX_TOOL_CALLS,
            max_tool_metadata_bytes: MAX_TOOL_METADATA_BYTES,
        }
    }
}

#[derive(Default)]
struct CallState {
    id: String,
    name: String,
    arguments: String,
}

fn measured_usage(parsed: &serde_json::Value, previous: Usage) -> Option<Usage> {
    let object = parsed.as_object()?;
    if !object.contains_key("prompt_tokens") && !object.contains_key("completion_tokens") {
        return None;
    }
    Some(Usage {
        input_tokens: object
            .get("prompt_tokens")
            .and_then(serde_json::Value::as_i64)
            .unwrap_or(previous.input_tokens),
        output_tokens: object
            .get("completion_tokens")
            .and_then(serde_json::Value::as_i64)
            .unwrap_or(previous.output_tokens),
        cached_tokens: object
            .get("prompt_tokens_details")
            .and_then(|details| details.get("cached_tokens"))
            .and_then(serde_json::Value::as_i64)
            .unwrap_or(previous.cached_tokens),
        measured: true,
    })
}

fn add_tool_bytes(total: &mut usize, amount: usize, limit: usize) -> Result<()> {
    let next = total.checked_add(amount).ok_or_else(|| {
        PraxoError::new(
            "MODEL_STREAM",
            "openai-compatible: tool metadata exceeds limit",
        )
    })?;
    if next > limit {
        return Err(PraxoError::new(
            "MODEL_STREAM",
            "openai-compatible: tool metadata exceeds limit",
        ));
    }
    *total = next;
    Ok(())
}

pub fn parse_stream<R: BufRead>(
    reader: R,
    on_delta: &mut dyn FnMut(&str) -> Result<()>,
) -> Result<Response> {
    parse_stream_with_limits(reader, on_delta, StreamLimits::default())
}

fn parse_stream_with_limits<R: BufRead>(
    reader: R,
    on_delta: &mut dyn FnMut(&str) -> Result<()>,
    limits: StreamLimits,
) -> Result<Response> {
    use serde_json::{Map, Value};

    let mut content = String::new();
    let mut finish_reason = None;
    let mut done = false;
    let mut calls: BTreeMap<u64, CallState> = BTreeMap::new();
    let mut tool_bytes = 0usize;
    let mut usage = Usage::unmeasured();
    for line in reader.lines() {
        let line = line.map_err(|error| PraxoError::new("MODEL_STREAM", error.to_string()))?;
        let Some(data) = line.trim().strip_prefix("data:") else {
            continue;
        };
        let data = data.trim();
        if data == "[DONE]" {
            done = true;
            break;
        }
        let chunk: Value = serde_json::from_str(data).map_err(|_| {
            PraxoError::new("MODEL_STREAM", "openai-compatible: invalid stream chunk")
        })?;
        if let Some(parsed) = chunk.get("usage").filter(|value| !value.is_null()) {
            if let Some(next) = measured_usage(parsed, usage) {
                usage = next;
            }
        }
        let choice = &chunk["choices"][0];
        if let Some(reason) = choice["finish_reason"].as_str() {
            finish_reason = Some(reason.to_string());
        }
        if let Some(delta) = choice["delta"]["content"].as_str() {
            if !delta.is_empty() {
                content.push_str(delta);
                on_delta(delta)?;
            }
        }
        if let Some(entries) = choice["delta"]["tool_calls"].as_array() {
            for entry in entries {
                let index = match entry.get("index") {
                    Some(value) => value.as_u64().ok_or_else(|| {
                        PraxoError::new(
                            "MODEL_STREAM",
                            "openai-compatible: invalid tool call index",
                        )
                    })?,
                    None => calls.len() as u64,
                };
                if index >= limits.max_tool_calls as u64 {
                    return Err(PraxoError::new(
                        "MODEL_STREAM",
                        "openai-compatible: tool call index out of range",
                    ));
                }
                if !calls.contains_key(&index) && calls.len() >= limits.max_tool_calls {
                    return Err(PraxoError::new(
                        "MODEL_STREAM",
                        "openai-compatible: stream exceeds tool call limit",
                    ));
                }
                let state = calls.entry(index).or_default();
                if state.id.is_empty() {
                    if let Some(id) = entry["id"].as_str() {
                        if !id.is_empty() {
                            add_tool_bytes(
                                &mut tool_bytes,
                                id.len(),
                                limits.max_tool_metadata_bytes,
                            )?;
                            state.id = id.to_string();
                        }
                    }
                }
                if state.name.is_empty() {
                    if let Some(name) = entry["function"]["name"].as_str() {
                        if !name.is_empty() {
                            add_tool_bytes(
                                &mut tool_bytes,
                                name.len(),
                                limits.max_tool_metadata_bytes,
                            )?;
                            state.name = name.to_string();
                        }
                    }
                }
                if let Some(args) = entry["function"]["arguments"].as_str() {
                    add_tool_bytes(
                        &mut tool_bytes,
                        args.len(),
                        limits.max_tool_metadata_bytes,
                    )?;
                    state.arguments.push_str(args);
                }
            }
        }
    }
    if !done && finish_reason.is_none() {
        return Err(PraxoError::new(
            "MODEL_STREAM",
            "openai-compatible: stream ended before completion",
        ));
    }
    let mut tool_calls = Vec::new();
    for state in calls.into_values() {
        if state.name.is_empty() {
            continue;
        }
        let arguments = if state.arguments.trim().is_empty() {
            Map::new()
        } else {
            serde_json::from_str::<Map<String, Value>>(&state.arguments).map_err(|error| {
                PraxoError::new(
                    "MODEL_STREAM",
                    format!("openai-compatible: invalid tool arguments: {error}"),
                )
            })?
        };
        tool_calls.push(ToolCall {
            id: state.id,
            name: state.name,
            arguments,
        });
    }
    Ok(Response {
        message: Message::assistant(content, tool_calls),
        usage,
        finish_reason,
    })
}

#[cfg(feature = "http-ureq")]
pub use http::{OpenAICompatConfig, OpenAICompatTransport, OpenAICompatible, UreqTransport};

#[cfg(feature = "http-ureq")]
mod http;
