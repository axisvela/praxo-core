use std::io::{BufRead, BufReader};
use std::time::Duration;

use serde_json::{json, Map, Value};

use super::parse_stream;
use crate::errors::{PraxoError, Result};
use crate::http_budget::{
    read_bounded_string, BoundedReader, ERROR_LIMIT, RESPONSE_LIMIT, STREAM_LIMIT,
};
use crate::model::{
    Message, Model, Request, Response, StreamingModel, ToolCall, Usage, ROLE_ASSISTANT,
    ROLE_TOOL,
};

pub const DEFAULT_BASE_URL: &str = "https://api.openai.com/v1";

#[derive(Debug, Clone)]
pub struct OpenAICompatConfig {
    pub base_url: String,
    pub api_key: String,
    pub model: String,
    pub timeout_secs: u64,
    pub include_usage: bool,
}

impl Default for OpenAICompatConfig {
    fn default() -> Self {
        Self {
            base_url: DEFAULT_BASE_URL.to_string(),
            api_key: String::new(),
            model: String::new(),
            timeout_secs: 60,
            include_usage: true,
        }
    }
}

pub trait OpenAICompatTransport: Send + Sync {
    fn send_json(
        &self,
        url: &str,
        headers: &[(&str, String)],
        payload: &Value,
    ) -> Result<Value>;

    fn send_stream(
        &self,
        url: &str,
        headers: &[(&str, String)],
        payload: &Value,
    ) -> Result<Box<dyn BufRead + Send>>;
}

pub struct OpenAICompatible<T: OpenAICompatTransport> {
    config: OpenAICompatConfig,
    transport: T,
}

impl<T: OpenAICompatTransport> OpenAICompatible<T> {
    pub fn new(config: OpenAICompatConfig, transport: T) -> Self {
        Self { config, transport }
    }

    pub fn transport(&self) -> &T {
        &self.transport
    }

    pub fn generate(&self, request: &Request) -> Result<Response> {
        self.validate(request)?;
        let payload = self.payload(request, false);
        let data = self
            .transport
            .send_json(&self.endpoint(), &self.headers(), &payload)?;
        parse_response(&data)
    }

    pub fn generate_stream(
        &self,
        request: &Request,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<Response> {
        self.validate(request)?;
        let payload = self.payload(request, true);
        let reader = self
            .transport
            .send_stream(&self.endpoint(), &self.headers(), &payload)?;
        parse_stream(reader, on_delta)
    }

    fn validate(&self, request: &Request) -> Result<()> {
        if request
            .model
            .as_deref()
            .unwrap_or(&self.config.model)
            .is_empty()
        {
            return Err(PraxoError::new(
                "MODEL_CONFIG",
                "openai-compatible: model is required",
            ));
        }
        Ok(())
    }

    fn endpoint(&self) -> String {
        let base = self.config.base_url.trim_end_matches('/');
        if base.ends_with("/chat/completions") {
            base.to_string()
        } else {
            format!("{base}/chat/completions")
        }
    }

    fn headers(&self) -> Vec<(&'static str, String)> {
        let mut headers = Vec::new();
        if !self.config.api_key.is_empty() {
            headers.push(("Authorization", format!("Bearer {}", self.config.api_key)));
        }
        headers.push(("Content-Type", "application/json".to_string()));
        headers
    }

    fn payload(&self, request: &Request, stream: bool) -> Value {
        let mut body = Map::new();
        body.insert(
            "model".to_string(),
            json!(request
                .model
                .clone()
                .unwrap_or_else(|| self.config.model.clone())),
        );
        body.insert(
            "messages".to_string(),
            Value::Array(build_messages(&request.messages)),
        );
        if !request.tools.is_empty() {
            let tools = request
                .tools
                .iter()
                .map(|spec| {
                    json!({
                        "type": "function",
                        "function": {
                            "name": spec.name,
                            "description": spec.description,
                            "parameters": spec.parameters.clone().unwrap_or_else(|| {
                                json!({"type": "object", "properties": {}})
                                    .as_object()
                                    .cloned()
                                    .unwrap()
                            }),
                        }
                    })
                })
                .collect::<Vec<_>>();
            body.insert("tools".to_string(), Value::Array(tools));
            if let Some(choice) = &request.tool_choice {
                body.insert("tool_choice".to_string(), json!(choice));
            }
        }
        if let Some(format) = &request.response_format {
            if let Some(schema) = &format.schema {
                let name = format
                    .name
                    .clone()
                    .unwrap_or_else(|| "response".to_string());
                body.insert(
                    "response_format".to_string(),
                    json!({
                        "type": "json_schema",
                        "json_schema": {"name": name, "schema": schema},
                    }),
                );
            }
        }
        if request.temperature != 0.0 {
            body.insert("temperature".to_string(), json!(request.temperature));
        }
        body.insert("stream".to_string(), json!(stream));
        if stream && self.config.include_usage {
            body.insert(
                "stream_options".to_string(),
                json!({"include_usage": true}),
            );
        }
        Value::Object(body)
    }
}

impl<T: OpenAICompatTransport> Model for OpenAICompatible<T> {
    fn generate(&self, request: &Request) -> Result<Response> {
        OpenAICompatible::generate(self, request)
    }
}

impl<T: OpenAICompatTransport> StreamingModel for OpenAICompatible<T> {
    fn generate_stream(
        &self,
        request: &Request,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<Response> {
        OpenAICompatible::generate_stream(self, request, on_delta)
    }
}

pub struct UreqTransport {
    agent: ureq::Agent,
}

impl UreqTransport {
    pub fn new(timeout_secs: u64) -> Self {
        let agent = ureq::AgentBuilder::new()
            .timeout(Duration::from_secs(timeout_secs))
            .redirects(0)
            .build();
        Self { agent }
    }
}

impl OpenAICompatTransport for UreqTransport {
    fn send_json(
        &self,
        url: &str,
        headers: &[(&str, String)],
        payload: &Value,
    ) -> Result<Value> {
        let mut request = self.agent.post(url);
        for (key, value) in headers {
            request = request.set(*key, value.as_str());
        }
        match request.send_json(payload.clone()) {
            Ok(response) => {
                let text = read_bounded_string(response.into_reader(), RESPONSE_LIMIT)
                    .map_err(|error| {
                        PraxoError::new(
                            "MODEL_HTTP",
                            format!("openai-compatible: {error}"),
                        )
                    })?;
                serde_json::from_str(&text).map_err(|error| {
                    PraxoError::new("PROVIDER_JSON", format!("openai-compatible: {error}"))
                })
            }
            Err(ureq::Error::Status(code, response)) => {
                let body = read_bounded_string(response.into_reader(), ERROR_LIMIT)
                    .unwrap_or_else(|error| error.to_string());
                Err(PraxoError::new(
                    "MODEL_HTTP",
                    format!("openai-compatible: {code}: {body}"),
                ))
            }
            Err(error) => Err(PraxoError::new(
                "MODEL_HTTP",
                format!("openai-compatible: {error}"),
            )),
        }
    }

    fn send_stream(
        &self,
        url: &str,
        headers: &[(&str, String)],
        payload: &Value,
    ) -> Result<Box<dyn BufRead + Send>> {
        let mut request = self.agent.post(url);
        for (key, value) in headers {
            request = request.set(*key, value.as_str());
        }
        match request.send_json(payload.clone()) {
            Ok(response) => Ok(Box::new(BufReader::new(BoundedReader::new(
                response.into_reader(),
                STREAM_LIMIT,
            )))),
            Err(ureq::Error::Status(code, response)) => {
                let body = read_bounded_string(response.into_reader(), ERROR_LIMIT)
                    .unwrap_or_else(|error| error.to_string());
                Err(PraxoError::new(
                    "MODEL_HTTP",
                    format!("openai-compatible: {code}: {body}"),
                ))
            }
            Err(error) => Err(PraxoError::new(
                "MODEL_HTTP",
                format!("openai-compatible: {error}"),
            )),
        }
    }
}

impl OpenAICompatible<UreqTransport> {
    pub fn with_ureq(config: OpenAICompatConfig) -> Self {
        let transport = UreqTransport::new(config.timeout_secs);
        Self::new(config, transport)
    }
}

fn build_messages(messages: &[Message]) -> Vec<Value> {
    messages
        .iter()
        .map(|message| {
            let mut item = Map::new();
            item.insert("role".to_string(), json!(message.role));
            item.insert(
                "content".to_string(),
                message
                    .content
                    .clone()
                    .map(Value::String)
                    .unwrap_or(Value::Null),
            );
            if message.role == ROLE_TOOL {
                if let Some(tool_id) = &message.tool_id {
                    item.insert("tool_call_id".to_string(), json!(tool_id));
                }
            }
            if !message.tool_calls.is_empty() {
                let calls = message
                    .tool_calls
                    .iter()
                    .map(|call| {
                        json!({
                            "id": call.id,
                            "type": "function",
                            "function": {
                                "name": call.name,
                                "arguments": serde_json::to_string(&call.arguments)
                                    .unwrap_or_else(|_| "{}".to_string()),
                            },
                        })
                    })
                    .collect::<Vec<_>>();
                item.insert("tool_calls".to_string(), Value::Array(calls));
            }
            Value::Object(item)
        })
        .collect()
}

fn parse_response(data: &Value) -> Result<Response> {
    let choice = data
        .get("choices")
        .and_then(|value| value.get(0))
        .ok_or_else(|| {
            PraxoError::new("MODEL_RESPONSE", "openai-compatible: missing choices")
        })?;
    let message = choice.get("message").ok_or_else(|| {
        PraxoError::new("MODEL_RESPONSE", "openai-compatible: missing message")
    })?;
    let content = message
        .get("content")
        .and_then(|value| value.as_str())
        .map(|value| value.to_string());
    let mut tool_calls = Vec::new();
    if let Some(calls) = message.get("tool_calls").and_then(|value| value.as_array()) {
        for call in calls {
            let id = call
                .get("id")
                .and_then(|value| value.as_str())
                .unwrap_or_default()
                .to_string();
            let function = call.get("function").ok_or_else(|| {
                PraxoError::new(
                    "MODEL_RESPONSE",
                    "openai-compatible: tool call missing function",
                )
            })?;
            let name = function
                .get("name")
                .and_then(|value| value.as_str())
                .unwrap_or_default()
                .to_string();
            let arguments = parse_arguments(function.get("arguments"))?;
            tool_calls.push(ToolCall {
                id,
                name,
                arguments,
            });
        }
    }
    let usage = super::measured_usage(
        data.get("usage").unwrap_or(&Value::Null),
        Usage::unmeasured(),
    )
    .unwrap_or_else(Usage::unmeasured);
    let finish_reason = choice
        .get("finish_reason")
        .and_then(|value| value.as_str())
        .map(|value| value.to_string());
    Ok(Response {
        message: Message {
            role: ROLE_ASSISTANT.to_string(),
            content,
            content_blocks: Vec::new(),
            tool_calls,
            tool_id: None,
        },
        usage,
        finish_reason,
    })
}

fn parse_arguments(value: Option<&Value>) -> Result<Map<String, Value>> {
    match value {
        None | Some(Value::Null) => Ok(Map::new()),
        Some(Value::String(raw)) => {
            if raw.trim().is_empty() {
                return Ok(Map::new());
            }
            serde_json::from_str::<Map<String, Value>>(raw).map_err(|error| {
                PraxoError::new(
                    "MODEL_RESPONSE",
                    format!("openai-compatible: invalid tool arguments: {error}"),
                )
            })
        }
        Some(Value::Object(map)) => Ok(map.clone()),
        _ => Err(PraxoError::new(
            "MODEL_RESPONSE",
            "openai-compatible: invalid tool arguments",
        )),
    }
}

#[cfg(test)]
mod tests;
