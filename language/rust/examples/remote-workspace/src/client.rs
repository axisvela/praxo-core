use crate::base64_codec::{base64_decode, base64_encode};
use serde_json::{json, Value};
use std::fmt;
use std::process;
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const TERMINAL: [&str; 4] = ["succeeded", "failed", "canceled", "outcome_unknown"];

#[derive(Debug)]
pub(crate) struct RemoteError {
    pub(crate) code: String,
    message: String,
}

impl RemoteError {
    pub(crate) fn new(code: &str, message: impl Into<String>) -> Self {
        Self {
            code: code.to_string(),
            message: message.into(),
        }
    }
}

impl fmt::Display for RemoteError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "remote workspace: {}: {}", self.code, self.message)
    }
}

impl std::error::Error for RemoteError {}

#[derive(Clone)]
pub(crate) struct Config {
    endpoint: String,
    session_mode: String,
    session_id: String,
    ttl: f64,
    cleanup: String,
    files: String,
    execute: bool,
    network: String,
    command_timeout: f64,
    max_output_bytes: i64,
}

impl Config {
    pub(crate) fn new(endpoint: &str) -> Self {
        Self {
            endpoint: endpoint.to_string(),
            session_mode: "create".to_string(),
            session_id: String::new(),
            ttl: 60.0,
            cleanup: "destroy".to_string(),
            files: "read-write".to_string(),
            execute: true,
            network: "deny".to_string(),
            command_timeout: 30.0,
            max_output_bytes: 1 << 20,
        }
    }

    pub(crate) fn validate(&self) -> Result<(), RemoteError> {
        validate_endpoint(&self.endpoint)?;
        if self.session_mode != "create" && self.session_mode != "attach" {
            return Err(RemoteError::new("INVALID_ARGUMENT", "unsupported session mode"));
        }
        if self.session_mode == "create" && !self.session_id.is_empty() {
            return Err(RemoteError::new("INVALID_ARGUMENT", "create mode must not set a session id"));
        }
        if self.session_mode == "attach" && self.session_id.is_empty() {
            return Err(RemoteError::new("INVALID_ARGUMENT", "attach mode requires a session id"));
        }
        if !(self.ttl > 0.0 && self.ttl <= 86400.0) {
            return Err(RemoteError::new("INVALID_ARGUMENT", "ttl is out of range"));
        }
        if self.cleanup != "destroy" && self.cleanup != "detach" {
            return Err(RemoteError::new("INVALID_ARGUMENT", "unsupported cleanup"));
        }
        if self.session_mode == "create" && self.cleanup != "destroy" {
            return Err(RemoteError::new("INVALID_ARGUMENT", "created sessions must be destroyed"));
        }
        if self.files != "read" && self.files != "read-write" {
            return Err(RemoteError::new("INVALID_ARGUMENT", "unsupported files mode"));
        }
        if self.network != "deny" {
            return Err(RemoteError::new("INVALID_ARGUMENT", "only network deny is supported"));
        }
        if !(self.command_timeout > 0.0 && self.command_timeout <= 3600.0) {
            return Err(RemoteError::new("INVALID_ARGUMENT", "command timeout is out of range"));
        }
        if !(self.max_output_bytes > 0 && self.max_output_bytes <= 16 << 20) {
            return Err(RemoteError::new("INVALID_ARGUMENT", "max output bytes is out of range"));
        }
        Ok(())
    }
}

fn validate_endpoint(endpoint: &str) -> Result<(), RemoteError> {
    let (scheme, rest) = endpoint
        .split_once("://")
        .ok_or_else(|| RemoteError::new("INVALID_ARGUMENT", "endpoint is not a valid URL"))?;
    if scheme != "http" && scheme != "https" {
        return Err(RemoteError::new("INVALID_ARGUMENT", "unsupported endpoint scheme"));
    }
    let authority = rest.split('/').next().unwrap_or("");
    if authority.is_empty() {
        return Err(RemoteError::new("INVALID_ARGUMENT", "endpoint host is required"));
    }
    if authority.contains('@') || authority.contains('?') || authority.contains('#') {
        return Err(RemoteError::new(
            "INVALID_ARGUMENT",
            "endpoint must not embed credentials, query, or fragment",
        ));
    }
    let host = if authority.starts_with('[') {
        authority[1..].split(']').next().unwrap_or("")
    } else {
        authority.split(':').next().unwrap_or("")
    };
    if scheme == "http" && !is_loopback(host) {
        return Err(RemoteError::new("INVALID_ARGUMENT", "plain http is limited to loopback"));
    }
    Ok(())
}

fn is_loopback(host: &str) -> bool {
    host == "localhost" || host == "::1" || host == "[::1]" || host.starts_with("127.")
}

pub(crate) struct Client {
    base: String,
    token: String,
    agent: ureq::Agent,
}

impl Client {
    pub(crate) fn new(base: &str, token: &str) -> Self {
        Self {
            base: base.trim_end_matches('/').to_string(),
            token: token.to_string(),
            agent: ureq::AgentBuilder::new()
                .timeout(Duration::from_secs(10))
                .redirects(0)
                .build(),
        }
    }

    fn request(
        &self,
        method: &str,
        path: &str,
        query: Option<&[(&str, &str)]>,
        body: Option<&Value>,
        key: Option<&str>,
    ) -> Result<Value, RemoteError> {
        let mut url = format!("{}/workspace/v1{}", self.base, path);
        if let Some(items) = query {
            url.push('?');
            let pairs: Vec<String> = items
                .iter()
                .map(|(name, value)| format!("{}={}", encode(name), encode(value)))
                .collect();
            url.push_str(&pairs.join("&"));
        }
        let mut request = self.agent.request(method, &url);
        request = request.set("Authorization", &format!("Bearer {}", self.token));
        if let Some(value) = key {
            request = request.set("Idempotency-Key", value);
        }
        let response = match body {
            Some(value) => request.send_json(value.clone()),
            None => request.call(),
        };
        match response {
            Ok(response) => decode_response(response),
            Err(ureq::Error::Status(status, response)) => {
                let text = response.into_string().unwrap_or_default();
                Err(http_error(status, &text))
            }
            Err(error) => Err(RemoteError::new("UNAVAILABLE", error.to_string())),
        }
    }

    pub(crate) fn open(&self, config: &Config, idempotency_key: &str) -> Result<String, RemoteError> {
        config.validate()?;
        if config.session_mode == "attach" {
            let attached = self.request(
                "POST",
                &format!("/sessions/{}/attach", encode(&config.session_id)),
                None,
                None,
                None,
            )?;
            return Ok(text(&attached, "id"));
        }
        let mut capabilities = vec!["files.read".to_string()];
        if config.files == "read-write" {
            capabilities.push("files.write".to_string());
        }
        if config.execute {
            capabilities.push("commands.execute".to_string());
        }
        let body = json!({
            "idempotencyKey": idempotency_key,
            "ttlMs": (config.ttl * 1000.0) as i64,
            "capabilities": capabilities,
        });
        let created = self.create_session(&body)?;
        Ok(text(&created, "id"))
    }

    fn create_session(&self, body: &Value) -> Result<Value, RemoteError> {
        let key = text(body, "idempotencyKey");
        if key.is_empty() {
            return Err(RemoteError::new("INVALID_ARGUMENT", "idempotency key is required"));
        }
        self.request("POST", "/sessions", None, Some(body), Some(&key))
    }

    pub(crate) fn submit_command(&self, session_id: &str, body: &Value) -> Result<Value, RemoteError> {
        let key = text(body, "idempotencyKey");
        if key.is_empty() {
            return Err(RemoteError::new("INVALID_ARGUMENT", "idempotency key is required"));
        }
        self.request(
            "POST",
            &format!("/sessions/{}/operations", encode(session_id)),
            None,
            Some(body),
            Some(&key),
        )
    }

    fn get_operation(&self, id: &str) -> Result<Value, RemoteError> {
        self.request("GET", &format!("/operations/{}", encode(id)), None, None, None)
    }

    fn cancel(&self, id: &str, key: &str) -> Result<Value, RemoteError> {
        self.request(
            "POST",
            &format!("/operations/{}/cancel", encode(id)),
            None,
            None,
            Some(key),
        )
    }

    pub(crate) fn close_session(&self, id: &str, key: &str) -> Result<Value, RemoteError> {
        self.request(
            "POST",
            &format!("/sessions/{}/close", encode(id)),
            None,
            None,
            Some(key),
        )
    }

    pub(crate) fn read_file(&self, session_id: &str, path: &str) -> Result<(Vec<u8>, Value), RemoteError> {
        let payload = self.request(
            "GET",
            &format!("/sessions/{}/files", encode(session_id)),
            Some(&[("path", path)]),
            None,
            None,
        )?;
        let data = base64_decode(&text(&payload, "contentBase64"))?;
        Ok((data, payload))
    }

    pub(crate) fn write_file(&self, session_id: &str, path: &str, data: &[u8]) -> Result<Value, RemoteError> {
        let body = json!({
            "contentBase64": base64_encode(data),
        });
        self.request(
            "PUT",
            &format!("/sessions/{}/files", encode(session_id)),
            Some(&[("path", path)]),
            Some(&body),
            None,
        )
    }

    pub(crate) fn delete_file(&self, session_id: &str, path: &str) -> Result<Value, RemoteError> {
        self.request(
            "DELETE",
            &format!("/sessions/{}/files", encode(session_id)),
            Some(&[("path", path)]),
            None,
            None,
        )
    }

    pub(crate) fn list_entries(&self, session_id: &str, path: &str) -> Result<Vec<Value>, RemoteError> {
        let payload = self.request(
            "GET",
            &format!("/sessions/{}/entries", encode(session_id)),
            Some(&[("path", path)]),
            None,
            None,
        )?;
        Ok(payload
            .get("entries")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default())
    }

    pub(crate) fn run(&self, session_id: &str, argv: Vec<String>) -> Result<Value, RemoteError> {
        if argv.is_empty() {
            return Err(RemoteError::new("INVALID_ARGUMENT", "argv is required"));
        }
        let body = json!({
            "idempotencyKey": operation_key("run"),
            "argv": argv,
            "timeoutMs": 30000,
            "maxOutputBytes": 1 << 20,
        });
        let mut operation = self.submit_command(session_id, &body)?;
        let deadline = Instant::now() + Duration::from_secs(35);
        while !terminal(&operation) {
            if Instant::now() > deadline {
                let _ = self.cancel(&text(&operation, "id"), &operation_key("cancel"));
                return Err(RemoteError::new(
                    "OUTCOME_UNKNOWN",
                    format!("command {} did not finish", text(&operation, "id")),
                ));
            }
            thread::sleep(Duration::from_millis(10));
            operation = self.get_operation(&text(&operation, "id"))?;
        }
        if text(&operation, "state") != "succeeded" {
            let code = operation
                .get("error")
                .and_then(|error| error.get("code"))
                .and_then(Value::as_str)
                .unwrap_or("UNAVAILABLE");
            return Err(RemoteError::new(code, format!("operation ended {}", text(&operation, "state"))));
        }
        Ok(operation)
    }
}

fn decode_response(response: ureq::Response) -> Result<Value, RemoteError> {
    let text = response
        .into_string()
        .map_err(|error| RemoteError::new("UNAVAILABLE", error.to_string()))?;
    if text.is_empty() {
        return Ok(json!({}));
    }
    serde_json::from_str(&text).map_err(|error| RemoteError::new("UNAVAILABLE", error.to_string()))
}

fn http_error(status: u16, body: &str) -> RemoteError {
    if let Ok(payload) = serde_json::from_str::<Value>(body) {
        if let Some(detail) = payload.get("error") {
            let code = detail.get("code").and_then(Value::as_str);
            if let Some(code) = code {
                let message = detail.get("message").and_then(Value::as_str).unwrap_or("");
                return RemoteError::new(code, message);
            }
        }
    }
    let code = match status {
        400 => "INVALID_ARGUMENT",
        401 => "UNAUTHENTICATED",
        403 => "PERMISSION_DENIED",
        404 => "NOT_FOUND",
        409 => "CONFLICT",
        422 => "CAPABILITY_UNSUPPORTED",
        429 => "RESOURCE_EXHAUSTED",
        503 => "UNAVAILABLE",
        504 => "DEADLINE_EXCEEDED",
        _ => "UNAVAILABLE",
    };
    RemoteError::new(code, format!("unexpected status {status}"))
}

pub(crate) fn text(value: &Value, key: &str) -> String {
    value
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string()
}

pub(crate) fn opt_text(value: &Value, key: &str) -> Option<String> {
    value.get(key).and_then(Value::as_str).map(str::to_string)
}

pub(crate) fn integer(value: &Value, key: &str) -> i64 {
    value.get(key).and_then(Value::as_i64).unwrap_or(0)
}

pub(crate) fn strings(value: &Value, key: &str) -> Vec<String> {
    value
        .get(key)
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(Value::as_str)
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

fn terminal(value: &Value) -> bool {
    TERMINAL.contains(&text(value, "state").as_str())
}

fn encode(value: &str) -> String {
    let mut out = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.' | b'~') {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn operation_key(prefix: &str) -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_nanos())
        .unwrap_or(0);
    format!("{prefix}-{}-{nanos}", process::id())
}
