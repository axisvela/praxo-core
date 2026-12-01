use serde_json::{json, Value};
use std::fmt;
use std::fs;
use std::process;
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const TERMINAL: [&str; 4] = ["succeeded", "failed", "canceled", "outcome_unknown"];

#[derive(Debug)]
struct RemoteError {
    code: String,
    message: String,
}

impl RemoteError {
    fn new(code: &str, message: impl Into<String>) -> Self {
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
struct Config {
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
    fn new(endpoint: &str) -> Self {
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

    fn validate(&self) -> Result<(), RemoteError> {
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

fn base64_encode(data: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let first = chunk[0] as u32;
        let second = chunk.get(1).copied().unwrap_or(0) as u32;
        let third = chunk.get(2).copied().unwrap_or(0) as u32;
        out.push(TABLE[(first >> 2) as usize] as char);
        out.push(TABLE[(((first & 0x03) << 4) | (second >> 4)) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[(((second & 0x0f) << 2) | (third >> 6)) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(TABLE[(third & 0x3f) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

fn base64_decode(text: &str) -> Result<Vec<u8>, RemoteError> {
    fn value(byte: u8) -> Option<u32> {
        match byte {
            b'A'..=b'Z' => Some((byte - b'A') as u32),
            b'a'..=b'z' => Some((byte - b'a' + 26) as u32),
            b'0'..=b'9' => Some((byte - b'0' + 52) as u32),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    }
    let mut values = Vec::new();
    for byte in text.bytes() {
        if byte == b'=' {
            break;
        }
        if byte.is_ascii_whitespace() {
            continue;
        }
        let decoded = value(byte)
            .ok_or_else(|| RemoteError::new("INVALID_ARGUMENT", "contentBase64 is invalid"))?;
        values.push(decoded);
    }
    if values.len() % 4 == 1 {
        return Err(RemoteError::new("INVALID_ARGUMENT", "contentBase64 is invalid"));
    }
    let mut out = Vec::new();
    for chunk in values.chunks(4) {
        let mut combined = 0u32;
        for (index, item) in chunk.iter().enumerate() {
            combined |= item << (18 - index * 6);
        }
        out.push((combined >> 16) as u8);
        if chunk.len() > 2 {
            out.push((combined >> 8) as u8);
        }
        if chunk.len() > 3 {
            out.push(combined as u8);
        }
    }
    Ok(out)
}

fn is_loopback(host: &str) -> bool {
    host == "localhost" || host == "::1" || host == "[::1]" || host.starts_with("127.")
}

struct Client {
    base: String,
    token: String,
    agent: ureq::Agent,
}

impl Client {
    fn new(base: &str, token: &str) -> Self {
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

    fn open(&self, config: &Config, idempotency_key: &str) -> Result<String, RemoteError> {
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

    fn submit_command(&self, session_id: &str, body: &Value) -> Result<Value, RemoteError> {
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

    fn close_session(&self, id: &str, key: &str) -> Result<Value, RemoteError> {
        self.request(
            "POST",
            &format!("/sessions/{}/close", encode(id)),
            None,
            None,
            Some(key),
        )
    }

    fn read_file(&self, session_id: &str, path: &str) -> Result<(Vec<u8>, Value), RemoteError> {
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

    fn write_file(&self, session_id: &str, path: &str, data: &[u8]) -> Result<Value, RemoteError> {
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

    fn delete_file(&self, session_id: &str, path: &str) -> Result<Value, RemoteError> {
        self.request(
            "DELETE",
            &format!("/sessions/{}/files", encode(session_id)),
            Some(&[("path", path)]),
            None,
            None,
        )
    }

    fn list_entries(&self, session_id: &str, path: &str) -> Result<Vec<Value>, RemoteError> {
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

    fn run(&self, session_id: &str, argv: Vec<String>) -> Result<Value, RemoteError> {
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

fn text(value: &Value, key: &str) -> String {
    value
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string()
}

fn opt_text(value: &Value, key: &str) -> Option<String> {
    value.get(key).and_then(Value::as_str).map(str::to_string)
}

fn integer(value: &Value, key: &str) -> i64 {
    value.get(key).and_then(Value::as_i64).unwrap_or(0)
}

fn strings(value: &Value, key: &str) -> Vec<String> {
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

fn run_step(
    scenario_id: &str,
    step: &Value,
    client: &Client,
    session_id: &str,
) -> Result<(), String> {
    let operation = text(step, "op");
    let expected_error = opt_text(step, "errorCode");
    match operation.as_str() {
        "write" => {
            let data = base64_decode(&text(step, "contentBase64")).map_err(|error| error.to_string())?;
            let path = text(step, "path");
            if let Some(code) = expected_error {
                expect_error(&code, || client.write_file(session_id, &path, &data))?;
            } else {
                client
                    .write_file(session_id, &path, &data)
                    .map_err(|error| error.to_string())?;
            }
        }
        "read" => {
            let path = text(step, "path");
            if let Some(code) = expected_error {
                expect_error(&code, || client.read_file(session_id, &path).map(|(_, entry)| entry))?;
            } else {
                let (actual, _) = client
                    .read_file(session_id, &path)
                    .map_err(|error| error.to_string())?;
                let expected = base64_decode(&text(step, "contentBase64")).map_err(|error| error.to_string())?;
                if actual != expected {
                    return Err("file content differs".to_string());
                }
            }
        }
        "list" => {
            let entries = client
                .list_entries(session_id, &text(step, "path"))
                .map_err(|error| error.to_string())?;
            let paths: Vec<String> = entries.iter().map(|entry| text(entry, "path")).collect();
            if paths != strings(step, "paths") {
                return Err(format!("paths {paths:?} != {:?}", strings(step, "paths")));
            }
        }
        "delete" => {
            client
                .delete_file(session_id, &text(step, "path"))
                .map_err(|error| error.to_string())?;
        }
        "run" => {
            let result = client
                .run(session_id, strings(step, "argv"))
                .map_err(|error| error.to_string())?;
            let state = opt_text(step, "state").unwrap_or_else(|| "succeeded".to_string());
            if text(&result, "state") != state {
                return Err(format!("state {} != {state}", text(&result, "state")));
            }
            if step.get("exitCode").is_some() && integer(step, "exitCode") != integer(&result, "exitCode") {
                return Err("exit code differs".to_string());
            }
            if let Some(stdout) = opt_text(step, "stdout") {
                if text(&result, "stdout") != stdout {
                    return Err("stdout differs".to_string());
                }
            }
        }
        "idempotent" => {
            let body = json!({
                "idempotencyKey": format!("{scenario_id}-key"),
                "argv": strings(step, "argv"),
            });
            let first = client
                .submit_command(session_id, &body)
                .map_err(|error| error.to_string())?;
            let second = client
                .submit_command(session_id, &body)
                .map_err(|error| error.to_string())?;
            if text(&first, "id") != text(&second, "id") {
                return Err("idempotent operation id changed".to_string());
            }
        }
        _ => return Err(format!("unknown scenario operation {operation}")),
    }
    Ok(())
}

fn expect_error<F>(code: &str, action: F) -> Result<(), String>
where
    F: FnOnce() -> Result<Value, RemoteError>,
{
    match action() {
        Ok(_) => Err(format!("expected error {code}")),
        Err(error) if error.code == code => Ok(()),
        Err(error) => Err(format!("error {} != {code}", error.code)),
    }
}

fn run() -> Result<i32, String> {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 4 {
        return Err("usage: remote-workspace <baseUrl> <token> <scenarios.json>".to_string());
    }
    let contents = fs::read_to_string(&args[3]).map_err(|error| error.to_string())?;
    let fixture: Value = serde_json::from_str(&contents).map_err(|error| error.to_string())?;
    let client = Client::new(&args[1], &args[2]);
    let config = Config::new(&args[1]);
    config.validate().map_err(|error| error.to_string())?;
    let session = client
        .open(&config, "scenario-session")
        .map_err(|error| error.to_string())?;
    let mut failures = 0;
    if let Some(scenarios) = fixture.get("scenarios").and_then(Value::as_array) {
        for scenario in scenarios {
            let id = text(scenario, "id");
            let mut failed = false;
            if let Some(steps) = scenario.get("steps").and_then(Value::as_array) {
                for step in steps {
                    if let Err(error) = run_step(&id, step, &client, &session) {
                        println!("FAIL {id}: {error}");
                        failed = true;
                        break;
                    }
                }
            }
            if failed {
                failures += 1;
            } else {
                println!("PASS {id}");
            }
        }
    }
    let _ = client.close_session(&session, "scenario-close");
    Ok(if failures == 0 { 0 } else { 1 })
}

fn main() {
    match run() {
        Ok(code) => process::exit(code),
        Err(error) => {
            eprintln!("{error}");
            process::exit(2);
        }
    }
}
