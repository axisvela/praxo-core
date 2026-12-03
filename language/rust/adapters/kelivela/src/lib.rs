use kelivela_open::{
    APIError, Client, CreateSandboxRequest, Controls, FileEntry, Operation, Sandbox,
    SubmitOperationRequest,
};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::tool::Tool;
use serde_json::{json, Map, Value};
use std::sync::Arc;
use std::time::Duration;

#[derive(Clone, Debug)]
pub struct Config {
    pub endpoint: String,
    pub token: String,
    pub template_id: String,
    pub template_version: String,
    pub ttl_seconds: i64,
    pub capabilities: Vec<String>,
    pub network: String,
    pub isolation: String,
    pub cleanup: String,
}

impl Config {
    pub fn new(endpoint: &str, token: &str, template_id: &str, template_version: &str) -> Self {
        Self {
            endpoint: endpoint.to_string(),
            token: token.to_string(),
            template_id: template_id.to_string(),
            template_version: template_version.to_string(),
            ttl_seconds: 60,
            capabilities: vec![
                "files.read".into(),
                "files.write".into(),
                "commands.execute".into(),
            ],
            network: "deny".into(),
            isolation: "none".into(),
            cleanup: "destroy".into(),
        }
    }

    pub fn validate(&self) -> Result<()> {
        if !(self.endpoint.starts_with("https://") || self.endpoint.starts_with("http://127.")
            || self.endpoint.starts_with("http://localhost"))
        {
            return Err(PraxoError::new(
                "KELIVELA_INVALID_CONFIG",
                "endpoint must use https or loopback http",
            ));
        }
        if self.token.is_empty() || self.template_id.is_empty() || self.template_version.is_empty() {
            return Err(PraxoError::new(
                "KELIVELA_INVALID_CONFIG",
                "token, template id and version are required",
            ));
        }
        if self.cleanup != "destroy" && self.cleanup != "detach" {
            return Err(PraxoError::new(
                "KELIVELA_INVALID_CONFIG",
                "cleanup must be destroy or detach",
            ));
        }
        Ok(())
    }
}

pub struct Session {
    client: Client,
    sandbox: Sandbox,
    cleanup: String,
}

impl Session {
    pub fn id(&self) -> &str {
        &self.sandbox.id
    }

    pub fn read(&self, path: &str) -> Result<Vec<u8>> {
        self.client
            .read_file(&self.sandbox.id, path)
            .map(|(data, _)| data)
            .map_err(map_error)
    }

    pub fn write(&self, path: &str, data: &[u8]) -> Result<FileEntry> {
        self.client
            .write_file(&self.sandbox.id, path, data, "")
            .map_err(map_error)
    }

    pub fn list(&self, path: &str) -> Result<Vec<FileEntry>> {
        self.client
            .list_entries(&self.sandbox.id, path)
            .map_err(map_error)
    }

    pub fn delete(&self, path: &str, recursive: bool) -> Result<()> {
        self.client
            .delete_file(&self.sandbox.id, path, recursive)
            .map_err(map_error)
    }

    pub fn execute(
        &self,
        argv: &[String],
        cwd: Option<String>,
        timeout_ms: i64,
    ) -> Result<Operation> {
        if argv.is_empty() {
            return Err(PraxoError::new("KELIVELA_INVALID_ARGUMENT", "argv is required"));
        }
        let operation = self
            .client
            .submit_operation(
                &self.sandbox.id,
                &uuid(),
                &SubmitOperationRequest {
                    kind: "command".into(),
                    argv: argv.to_vec(),
                    dir: cwd.filter(|value| !value.is_empty()),
                    timeout_ms: Some(timeout_ms),
                    max_output_bytes: None,
                },
            )
            .map_err(map_error)?;
        let operation = self
            .client
            .wait_operation(&operation.id, Duration::from_millis((timeout_ms + 5000) as u64))
            .map_err(map_error)?;
        if operation.state != "succeeded" {
            return Err(PraxoError::new(
                "KELIVELA_OPERATION_FAILED",
                format!("operation ended {}", operation.state),
            ));
        }
        Ok(operation)
    }

    pub fn close(&self) -> Result<Sandbox> {
        if self.cleanup == "detach" {
            return Ok(self.sandbox.clone());
        }
        self.client
            .close_sandbox(&self.sandbox.id, &uuid())
            .map_err(map_error)?;
        self.client
            .wait_sandbox_closed(&self.sandbox.id, Duration::from_secs(30))
            .map_err(map_error)
    }

    pub fn tools(self: &Arc<Self>) -> Vec<Arc<dyn Tool>> {
        vec![
            Arc::new(ReadTool(Arc::clone(self))),
            Arc::new(WriteTool(Arc::clone(self))),
            Arc::new(ListTool(Arc::clone(self))),
            Arc::new(DeleteTool(Arc::clone(self))),
            Arc::new(ExecuteTool(Arc::clone(self))),
        ]
    }
}

pub fn open(config: &Config, idempotency_key: &str) -> Result<Arc<Session>> {
    config.validate()?;
    if idempotency_key.is_empty() {
        return Err(PraxoError::new(
            "KELIVELA_INVALID_ARGUMENT",
            "idempotencyKey is required",
        ));
    }
    let client = Client::new(&config.endpoint, &config.token);
    let mut sandbox = client
        .create_sandbox(
            idempotency_key,
            &CreateSandboxRequest {
                template_id: config.template_id.clone(),
                template_version: config.template_version.clone(),
                ttl_seconds: config.ttl_seconds,
                capabilities: config.capabilities.clone(),
                requirements: Controls {
                    network: config.network.clone(),
                    isolation: config.isolation.clone(),
                },
            },
        )
        .map_err(map_error)?;
    sandbox = client
        .wait_sandbox(&sandbox.id, Duration::from_secs(30))
        .map_err(map_error)?;
    if sandbox.state != "ready" {
        return Err(PraxoError::new(
            "KELIVELA_UNAVAILABLE",
            format!("sandbox is {}", sandbox.state),
        ));
    }
    Ok(Arc::new(Session {
        client,
        sandbox,
        cleanup: config.cleanup.clone(),
    }))
}

pub fn attach(config: &Config, sandbox_id: &str) -> Result<Arc<Session>> {
    config.validate()?;
    let client = Client::new(&config.endpoint, &config.token);
    let sandbox = client.attach_sandbox(sandbox_id).map_err(map_error)?;
    Ok(Arc::new(Session {
        client,
        sandbox,
        cleanup: config.cleanup.clone(),
    }))
}

struct ReadTool(Arc<Session>);
struct WriteTool(Arc<Session>);
struct ListTool(Arc<Session>);
struct DeleteTool(Arc<Session>);
struct ExecuteTool(Arc<Session>);

impl Tool for ReadTool {
    fn name(&self) -> &str { "fs.read" }
    fn description(&self) -> &str { "Read a UTF-8 file from the remote sandbox." }
    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        let path = string_arg(args, "path")?;
        let data = self.0.read(&path)?;
        Ok(json!({"path": path, "content": String::from_utf8_lossy(&data), "bytes": data.len()}))
    }
}

impl Tool for WriteTool {
    fn name(&self) -> &str { "fs.write" }
    fn description(&self) -> &str { "Write a UTF-8 file in the remote sandbox." }
    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        let path = string_arg(args, "path")?;
        let data = string_arg(args, "content")?;
        let entry = self.0.write(&path, data.as_bytes())?;
        Ok(json!({"path": entry.path, "size": entry.size, "version": entry.version}))
    }
}

impl Tool for ListTool {
    fn name(&self) -> &str { "fs.list" }
    fn description(&self) -> &str { "List files in a remote sandbox directory." }
    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        let path = args.get("path").and_then(Value::as_str).unwrap_or("");
        let entries = self.0.list(path)?;
        let items: Vec<Value> = entries.iter().map(|entry| json!({
            "path": entry.path, "name": entry.name, "size": entry.size, "isDir": entry.is_dir,
        })).collect();
        Ok(json!({"entries": items}))
    }
}

impl Tool for DeleteTool {
    fn name(&self) -> &str { "fs.delete" }
    fn description(&self) -> &str { "Delete a file or directory in the remote sandbox." }
    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        let path = string_arg(args, "path")?;
        let recursive = args.get("recursive").and_then(Value::as_bool).unwrap_or(false);
        self.0.delete(&path, recursive)?;
        Ok(json!({"path": path, "status": "deleted"}))
    }
}

impl Tool for ExecuteTool {
    fn name(&self) -> &str { "fs.execute" }
    fn description(&self) -> &str { "Execute a command in the remote sandbox." }
    fn invoke(&self, args: &Map<String, Value>) -> Result<Value> {
        let argv: Vec<String> = args.get("command").and_then(Value::as_array)
            .map(|items| items.iter().filter_map(Value::as_str).map(str::to_string).collect())
            .unwrap_or_default();
        let cwd = args.get("cwd").and_then(Value::as_str).map(str::to_string);
        let timeout = args.get("timeoutMs").and_then(Value::as_i64).unwrap_or(30000);
        let operation = self.0.execute(&argv, cwd, timeout)?;
        Ok(json!({
            "exitCode": operation.exit_code.unwrap_or(0),
            "stdout": operation.stdout,
            "stderr": operation.stderr,
        }))
    }
}

fn string_arg(args: &Map<String, Value>, key: &str) -> Result<String> {
    args.get(key).and_then(Value::as_str).map(str::to_string)
        .ok_or_else(|| PraxoError::new("KELIVELA_INVALID_ARGUMENT", format!("{key} is required")))
}

fn map_error(error: APIError) -> PraxoError {
    let code = match error.code.as_str() {
        "NOT_FOUND" => "KELIVELA_NOT_FOUND",
        "PERMISSION_DENIED" => "KELIVELA_PERMISSION_DENIED",
        "DEADLINE_EXCEEDED" => "KELIVELA_DEADLINE_EXCEEDED",
        _ => "KELIVELA_ERROR",
    };
    PraxoError::new(code, error.to_string())
}

fn uuid() -> String {
    use std::time::{SystemTime, UNIX_EPOCH};
    let nanos = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos();
    format!("{nanos:x}")
}
