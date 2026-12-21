use std::sync::{Arc, OnceLock};

use regex::Regex;
use serde_json::{Map, Value};

use crate::errors::{PraxoError, Result};
use crate::event::{Event, Sink};
use crate::middleware::{Middleware, MiddlewareToolCall, ModelCall, ToolResult};
use crate::model::{ContentBlock, Message, Request, ToolCall};

const PII_REDACTION_MAX_DEPTH: usize = 32;
const PII_REDACTION_MAX_NODES: usize = 4096;
const PII_REDACTION_MAX_STRING_BYTES: usize = 1 << 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PiiFieldPolicy {
    Keep,
    Drop,
    Reject,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PiiBlockPolicy {
    pub image_url: PiiFieldPolicy,
    pub data: PiiFieldPolicy,
}

impl Default for PiiBlockPolicy {
    fn default() -> Self {
        Self {
            image_url: PiiFieldPolicy::Keep,
            data: PiiFieldPolicy::Keep,
        }
    }
}

impl PiiBlockPolicy {
    pub fn new(image_url: PiiFieldPolicy, data: PiiFieldPolicy) -> Self {
        Self { image_url, data }
    }
}

fn apply_block_field(
    value: Option<&str>,
    field: &str,
    policy: PiiFieldPolicy,
) -> Result<Option<String>> {
    let Some(value) = value else {
        return Ok(None);
    };
    if value.is_empty() {
        return Ok(Some(value.to_string()));
    }
    match policy {
        PiiFieldPolicy::Keep => Ok(Some(value.to_string())),
        PiiFieldPolicy::Drop => Ok(None),
        PiiFieldPolicy::Reject => Err(PraxoError::policy(format!(
            "pii: {field} content block rejected"
        ))),
    }
}

pub struct PiiRule {
    pub name: String,
    pub pattern: Regex,
    pub replacement: String,
}

impl PiiRule {
    pub fn new(name: &str, pattern: &str, replacement: &str) -> Self {
        Self {
            name: name.to_string(),
            pattern: Regex::new(pattern).expect("valid regex"),
            replacement: replacement.to_string(),
        }
    }
}

pub fn default_pii_rules() -> Vec<PiiRule> {
    vec![
        PiiRule::new(
            "email",
            r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}",
            "[REDACTED:email]",
        ),
        PiiRule::new("ssn", r"\b\d{3}-\d{2}-\d{4}\b", "[REDACTED:ssn]"),
        PiiRule::new(
            "credit_card",
            r"\b(?:\d{4}[ -]?){3}\d{4}\b",
            "[REDACTED:credit_card]",
        ),
        PiiRule::new(
            "phone",
            r"\b(?:\+?1[-. ]?)?\(?\d{3}\)?[-. ]?\d{3}[-. ]?\d{4}\b",
            "[REDACTED:phone]",
        ),
    ]
}

pub struct PiiRedactor {
    rules: Vec<PiiRule>,
}

impl PiiRedactor {
    pub fn new(rules: Vec<PiiRule>) -> Self {
        Self { rules }
    }

    pub fn defaults() -> Self {
        Self::new(default_pii_rules())
    }

    pub fn redact(&self, text: &str) -> String {
        let mut out = text.to_string();
        for rule in &self.rules {
            let replacement = if rule.replacement.is_empty() {
                "[REDACTED]"
            } else {
                &rule.replacement
            };
            out = rule.pattern.replace_all(&out, replacement).to_string();
        }
        out
    }

    pub fn redact_value(&self, value: &Value) -> Value {
        match value {
            Value::String(text) => Value::String(self.redact(text)),
            Value::Array(items) => {
                Value::Array(items.iter().map(|item| self.redact_value(item)).collect())
            }
            Value::Object(map) => {
                let mut out = Map::new();
                for (key, item) in map {
                    out.insert(key.clone(), self.redact_value(item));
                }
                Value::Object(out)
            }
            other => other.clone(),
        }
    }

    fn redact_event_value(
        &self,
        value: &Value,
        depth: usize,
        nodes: &mut usize,
    ) -> Result<Value> {
        if depth > PII_REDACTION_MAX_DEPTH {
            return Err(PraxoError::policy(
                "pii: event data exceeds redaction max depth",
            ));
        }
        if depth > 0 {
            *nodes += 1;
            if *nodes > PII_REDACTION_MAX_NODES {
                return Err(PraxoError::policy(
                    "pii: event data exceeds redaction max nodes",
                ));
            }
        }
        match value {
            Value::String(text) => {
                if text.len() > PII_REDACTION_MAX_STRING_BYTES {
                    return Err(PraxoError::policy(
                        "pii: event data exceeds redaction max string size",
                    ));
                }
                Ok(Value::String(self.redact(text)))
            }
            Value::Array(items) => {
                let mut out = Vec::with_capacity(items.len());
                for item in items {
                    out.push(self.redact_event_value(item, depth + 1, nodes)?);
                }
                Ok(Value::Array(out))
            }
            Value::Object(map) => {
                let mut out = Map::new();
                for (key, item) in map {
                    out.insert(
                        key.clone(),
                        self.redact_event_value(item, depth + 1, nodes)?,
                    );
                }
                Ok(Value::Object(out))
            }
            other => Ok(other.clone()),
        }
    }
}

pub struct PiiMiddleware {
    redactor: PiiRedactor,
    block_policy: PiiBlockPolicy,
}

impl PiiMiddleware {
    pub fn new(redactor: PiiRedactor) -> Self {
        Self {
            redactor,
            block_policy: PiiBlockPolicy::default(),
        }
    }

    pub fn with_block_policy(redactor: PiiRedactor, block_policy: PiiBlockPolicy) -> Self {
        Self {
            redactor,
            block_policy,
        }
    }
}

impl Middleware for PiiMiddleware {
    fn name(&self) -> &str {
        "pii"
    }

    fn before_model(&self, call: &mut ModelCall) -> Result<()> {
        let mut messages = Vec::with_capacity(call.request.messages.len());
        for message in &call.request.messages {
            let mut blocks = Vec::with_capacity(message.content_blocks.len());
            for block in &message.content_blocks {
                blocks.push(ContentBlock {
                    kind: block.kind.clone(),
                    text: Some(self.redactor.redact(block.text.as_deref().unwrap_or(""))),
                    image_url: apply_block_field(
                        block.image_url.as_deref(),
                        "image_url",
                        self.block_policy.image_url,
                    )?,
                    data: apply_block_field(
                        block.data.as_deref(),
                        "data",
                        self.block_policy.data,
                    )?,
                });
            }
            let tool_calls = message
                .tool_calls
                .iter()
                .map(|tool_call| ToolCall {
                    id: tool_call.id.clone(),
                    name: tool_call.name.clone(),
                    arguments: tool_call
                        .arguments
                        .iter()
                        .map(|(key, value)| (key.clone(), self.redactor.redact_value(value)))
                        .collect(),
                })
                .collect();
            messages.push(Message {
                role: message.role.clone(),
                content: Some(
                    self.redactor
                        .redact(message.content.as_deref().unwrap_or("")),
                ),
                content_blocks: blocks,
                tool_calls,
                tool_id: message.tool_id.clone(),
            });
        }
        call.request = Request {
            messages,
            ..call.request.clone()
        };
        Ok(())
    }

    fn after_tool(&self, _call: &MiddlewareToolCall, result: &mut ToolResult) -> Result<()> {
        result.value = self.redactor.redact_value(&result.value);
        Ok(())
    }
}

pub struct PiiRedactedSink {
    sink: Arc<dyn Sink>,
    redactor: PiiRedactor,
}

impl PiiRedactedSink {
    pub fn new(sink: Arc<dyn Sink>, redactor: PiiRedactor) -> Self {
        Self { sink, redactor }
    }
}

impl Sink for PiiRedactedSink {
    fn emit(&self, event: &Event) -> Result<()> {
        let mut copy = event.clone();
        if let Some(data) = &event.data {
            let mut redacted = Map::new();
            let mut nodes = 1usize;
            for (key, value) in data {
                redacted.insert(
                    key.clone(),
                    self.redactor.redact_event_value(value, 1, &mut nodes)?,
                );
            }
            copy.data = Some(redacted);
        }
        self.sink.emit(&copy)
    }
}

fn _unused() {
    let _ = OnceLock::<Regex>::new();
}
