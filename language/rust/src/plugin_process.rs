use std::fmt;
use std::io::{BufRead, BufReader, Read};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, TrySendError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

#[cfg(windows)]
use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};

use serde_json::{json, Value};

#[path = "plugin_process_writer.rs"]
mod writer;
use writer::ProcessWriter;

pub const PROTOCOL_VERSION: i64 = 1;
pub const CONTROL_SERVICE: &str = "host.control";
pub const HEALTH_METHOD: &str = "health";
pub const SHUTDOWN_METHOD: &str = "shutdown";
pub const CANCEL_METHOD: &str = "cancel";
pub const DEFAULT_TOKEN_ENV: &str = "PRAXOVELA_PLUGIN_TOKEN";

#[derive(Debug, Clone)]
pub struct ProcessError {
    pub code: String,
    pub message: String,
}

impl ProcessError {
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
        }
    }
}

impl fmt::Display for ProcessError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for ProcessError {}

#[derive(Debug, Clone)]
pub struct ProcessConfig {
    pub plugin_id: String,
    pub path: String,
    pub args: Vec<String>,
    pub dir: Option<String>,
    pub env: Option<Vec<(String, String)>>,
    pub token: String,
    pub token_env_var: String,
    pub start_timeout: Duration,
    pub invoke_timeout: Duration,
    pub grace_period: Duration,
    pub max_frame: usize,
}

impl ProcessConfig {
    pub fn new(plugin_id: impl Into<String>, path: impl Into<String>) -> Self {
        Self {
            plugin_id: plugin_id.into(),
            path: path.into(),
            args: Vec::new(),
            dir: None,
            env: None,
            token: String::new(),
            token_env_var: DEFAULT_TOKEN_ENV.to_string(),
            start_timeout: Duration::from_secs(10),
            invoke_timeout: Duration::from_secs(30),
            grace_period: Duration::from_secs(5),
            max_frame: 8 << 20,
        }
    }
}

pub struct ProcessHost {
    config: ProcessConfig,
    token: String,
    child: Option<Child>,
    writer: Option<ProcessWriter>,
    responses: Option<Receiver<Option<String>>>,
    stderr: Arc<Mutex<String>>,
    sequence: u64,
    active: bool,
    #[cfg(windows)]
    job: Option<OwnedHandle>,
}

impl ProcessHost {
    pub fn new(config: ProcessConfig) -> Result<Self, ProcessError> {
        if config.plugin_id.is_empty() {
            return Err(ProcessError::new(
                "INVALID_REQUEST",
                "plugin: PluginID is required",
            ));
        }
        if config.path.is_empty() {
            return Err(ProcessError::new(
                "INVALID_REQUEST",
                "plugin: path is required",
            ));
        }
        let token = if config.token.is_empty() {
            random_token()
        } else {
            config.token.clone()
        };
        Ok(Self {
            config,
            token,
            child: None,
            writer: None,
            responses: None,
            stderr: Arc::new(Mutex::new(String::new())),
            sequence: 0,
            active: false,
            #[cfg(windows)]
            job: None,
        })
    }

    pub fn plugin_id(&self) -> &str {
        &self.config.plugin_id
    }

    pub fn is_active(&self) -> bool {
        self.active
    }

    pub fn stderr_text(&self) -> String {
        self.stderr
            .lock()
            .map(|value| value.clone())
            .unwrap_or_default()
    }

    pub fn start(&mut self) -> Result<(), ProcessError> {
        if self.child.is_some() {
            return Err(ProcessError::new(
                "INVALID_REQUEST",
                "plugin: host already started",
            ));
        }
        if self
            .writer
            .as_ref()
            .is_some_and(|writer| !writer.is_finished())
        {
            return Err(ProcessError::new(
                "INTERNAL",
                "plugin: request writer is still stopping",
            ));
        }
        self.writer = None;
        let mut command = Command::new(&self.config.path);
        command
            .args(&self.config.args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        if let Some(dir) = &self.config.dir {
            command.current_dir(dir);
        }
        command.env_clear();
        if let Some(env) = &self.config.env {
            for (key, value) in env {
                command.env(key, value);
            }
        }
        command.env(&self.config.token_env_var, &self.token);
        #[cfg(unix)]
        {
            use std::os::unix::process::CommandExt;
            command.process_group(0);
        }
        let mut child = command.spawn().map_err(|error| {
            ProcessError::new("INTERNAL", format!("plugin: spawn failed: {error}"))
        })?;
        #[cfg(windows)]
        {
            self.job = create_job_for_child(&child);
        }
        let stdin = child
            .stdin
            .take()
            .ok_or_else(|| ProcessError::new("INTERNAL", "plugin: child stdin unavailable"))?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| ProcessError::new("INTERNAL", "plugin: child stdout unavailable"))?;
        let stderr = child
            .stderr
            .take()
            .ok_or_else(|| ProcessError::new("INTERNAL", "plugin: child stderr unavailable"))?;
        let (sender, receiver) = mpsc::sync_channel(64);
        let max_frame = self.config.max_frame;
        thread::spawn(move || {
            let mut reader = BufReader::new(stdout);
            loop {
                let mut line = String::new();
                match reader
                    .by_ref()
                    .take(max_frame as u64 + 2)
                    .read_line(&mut line)
                {
                    Ok(0) => break,
                    Ok(_) => {
                        if line.len() > max_frame + 1 {
                            break;
                        }
                        if let Err(TrySendError::Full(_)) | Err(TrySendError::Disconnected(_)) =
                            sender.try_send(Some(line.trim_end().to_string()))
                        {
                            break;
                        }
                    }
                    Err(_) => break,
                }
            }
            let _ = sender.try_send(None);
        });
        let captured = Arc::clone(&self.stderr);
        thread::spawn(move || {
            let mut reader = BufReader::new(stderr);
            let mut buffer = [0u8; 4096];
            loop {
                match reader.read(&mut buffer) {
                    Ok(0) => break,
                    Ok(count) => {
                        if let Ok(mut text) = captured.lock() {
                            if text.len() < 16 << 10 {
                                let remaining = (16 << 10) - text.len();
                                text.push_str(&String::from_utf8_lossy(
                                    &buffer[..count.min(remaining)],
                                ));
                            }
                        }
                    }
                    Err(_) => break,
                }
            }
        });
        self.child = Some(child);
        self.writer = Some(ProcessWriter::new(stdin));
        self.responses = Some(receiver);
        let timeout = self.config.start_timeout;
        if let Err(error) = self.call(CONTROL_SERVICE, HEALTH_METHOD, &[], timeout) {
            self.terminate_child();
            return Err(error);
        }
        self.active = true;
        Ok(())
    }

    pub fn invoke(
        &mut self,
        service: &str,
        method: &str,
        payload: &[u8],
    ) -> Result<Vec<u8>, ProcessError> {
        self.invoke_with_timeout(service, method, payload, self.config.invoke_timeout)
    }

    pub fn invoke_with_timeout(
        &mut self,
        service: &str,
        method: &str,
        payload: &[u8],
        timeout: Duration,
    ) -> Result<Vec<u8>, ProcessError> {
        if !self.active {
            return Err(ProcessError::new(
                "NOT_ACTIVE",
                "plugin: host is not active",
            ));
        }
        self.call(service, method, payload, timeout)
    }

    pub fn stop(&mut self) {
        if self.child.is_none() {
            return;
        }
        if self.active {
            let timeout = self.config.grace_period;
            let _ = self.call(CONTROL_SERVICE, SHUTDOWN_METHOD, &[], timeout);
        }
        self.active = false;
        self.terminate_child();
    }

    fn call(
        &mut self,
        service: &str,
        method: &str,
        payload: &[u8],
        timeout: Duration,
    ) -> Result<Vec<u8>, ProcessError> {
        let deadline = Instant::now() + timeout;
        self.sequence += 1;
        let id = format!("req-{}", self.sequence);
        let frame = json!({
            "id": id,
            "version": PROTOCOL_VERSION,
            "plugin_id": self.config.plugin_id,
            "service": service,
            "method": method,
            "token": self.token,
            "payload": encode_base64(payload),
        });
        let encoded = serde_json::to_vec(&frame)
            .map_err(|error| ProcessError::new("INTERNAL", error.to_string()))?;
        if encoded.len() + 1 > self.config.max_frame {
            return Err(ProcessError::new(
                "INVALID_REQUEST",
                "plugin: request frame too large",
            ));
        }
        let writer = self
            .writer
            .as_ref()
            .ok_or_else(|| ProcessError::new("INTERNAL", "plugin: process is closed"))?;
        if let Err(error) = writer.write(encoded, deadline) {
            self.terminate_child();
            return Err(error);
        }
        let receiver = self
            .responses
            .as_ref()
            .ok_or_else(|| ProcessError::new("INTERNAL", "plugin: process is closed"))?;
        loop {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                self.send_cancel(&id);
                self.terminate_child();
                return Err(ProcessError::new("TIMEOUT", "plugin: invocation timed out"));
            }
            match receiver.recv_timeout(remaining) {
                Ok(Some(line)) => {
                    if let Some(result) = self.parse_response(&line, &id) {
                        return result;
                    }
                }
                Ok(None) => {
                    let detail = self.stderr_text();
                    self.terminate_child();
                    return Err(ProcessError::new(
                        "INTERNAL",
                        if detail.is_empty() {
                            "plugin: process exited".to_string()
                        } else {
                            detail.chars().take(512).collect()
                        },
                    ));
                }
                Err(RecvTimeoutError::Timeout) => {
                    self.send_cancel(&id);
                    self.terminate_child();
                    return Err(ProcessError::new("TIMEOUT", "plugin: invocation timed out"));
                }
                Err(RecvTimeoutError::Disconnected) => {
                    self.terminate_child();
                    return Err(ProcessError::new("INTERNAL", "plugin: process exited"));
                }
            }
        }
    }

    fn parse_response(&self, line: &str, id: &str) -> Option<Result<Vec<u8>, ProcessError>> {
        if line.len() > self.config.max_frame {
            return Some(Err(ProcessError::new(
                "INTERNAL",
                "plugin: response frame too large",
            )));
        }
        let value: Value = match serde_json::from_str(line) {
            Ok(value) => value,
            Err(_) => return None,
        };
        if value.get("id").and_then(Value::as_str) != Some(id) {
            return None;
        }
        if value.get("ok").and_then(Value::as_bool) != Some(true) {
            let code = value
                .get("code")
                .and_then(Value::as_str)
                .unwrap_or("INTERNAL");
            let message = value.get("message").and_then(Value::as_str).unwrap_or("");
            return Some(Err(ProcessError::new(normalize_code(code), message)));
        }
        let payload = value.get("payload").and_then(Value::as_str).unwrap_or("");
        Some(decode_base64(payload).map_err(|error| ProcessError::new("INTERNAL", error)))
    }

    fn send_cancel(&mut self, id: &str) {
        let frame = json!({
            "id": id,
            "version": PROTOCOL_VERSION,
            "plugin_id": self.config.plugin_id,
            "service": CONTROL_SERVICE,
            "method": CANCEL_METHOD,
            "token": self.token,
        });
        if let (Some(writer), Ok(encoded)) = (self.writer.as_ref(), serde_json::to_vec(&frame)) {
            writer.try_write(encoded);
        }
    }

    fn terminate_child(&mut self) {
        self.active = false;
        #[cfg(windows)]
        let job_terminated = terminate_job(self.job.take());
        #[cfg(not(windows))]
        let job_terminated = false;
        if let Some(mut child) = self.child.take() {
            if !job_terminated {
                terminate_process_tree(&child);
            }
            let _ = child.kill();
            let _ = child.wait();
        }
        if let Some(writer) = self.writer.as_mut() {
            writer.shutdown(self.config.grace_period);
        }
        self.responses = None;
    }
}

impl Drop for ProcessHost {
    fn drop(&mut self) {
        if self.child.is_some() {
            self.stop();
        }
    }
}

fn normalize_code(code: &str) -> &'static str {
    match code {
        "CAPABILITY_DENIED" => "CAPABILITY_DENIED",
        "NOT_ACTIVE" => "NOT_ACTIVE",
        "NOT_FOUND" => "NOT_FOUND",
        "INVALID_REQUEST" => "INVALID_REQUEST",
        "TIMEOUT" => "TIMEOUT",
        "CANCELED" => "CANCELED",
        _ => "INTERNAL",
    }
}

fn random_token() -> String {
    let mut buffer = [0u8; 32];
    if let Err(error) = fill_os_random(&mut buffer) {
        panic!("praxo: plugin token entropy unavailable: {error}");
    }
    let mut out = String::with_capacity(buffer.len() * 2);
    for byte in buffer {
        out.push(char::from_digit((byte >> 4) as u32, 16).unwrap_or('0'));
        out.push(char::from_digit((byte & 0xf) as u32, 16).unwrap_or('0'));
    }
    out
}

#[cfg(unix)]
fn fill_os_random(buffer: &mut [u8]) -> std::io::Result<()> {
    use std::io::Read;
    let mut file = std::fs::File::open("/dev/urandom")?;
    file.read_exact(buffer)
}

#[cfg(windows)]
fn fill_os_random(buffer: &mut [u8]) -> std::io::Result<()> {
    #[link(name = "advapi32")]
    extern "system" {
        fn SystemFunction036(buffer: *mut u8, length: u32) -> u8;
    }
    let length = u32::try_from(buffer.len())
        .map_err(|_| std::io::Error::from(std::io::ErrorKind::InvalidInput))?;
    // SAFETY: buffer and length describe a valid writable region owned by the caller.
    let ok = unsafe { SystemFunction036(buffer.as_mut_ptr(), length) };
    if ok != 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

#[cfg(not(any(unix, windows)))]
fn fill_os_random(_buffer: &mut [u8]) -> std::io::Result<()> {
    Err(std::io::Error::from(std::io::ErrorKind::Unsupported))
}

#[cfg(unix)]
fn terminate_process_tree(child: &Child) {
    extern "C" {
        fn kill(pid: i32, signal: i32) -> i32;
    }
    let pid = child.id();
    if let Ok(pid) = i32::try_from(pid) {
        // SAFETY: kill is called with a negative pid to signal the child's
        // process group, which the command joined at spawn.
        let _ = unsafe { kill(-pid, 9) };
    }
}

#[cfg(windows)]
fn terminate_process_tree(child: &Child) {
    let system_root = std::env::var_os("SystemRoot")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| std::path::PathBuf::from(r"C:\Windows"));
    let taskkill = system_root.join("System32").join("taskkill.exe");
    let program = if taskkill.is_file() {
        taskkill
    } else {
        std::path::PathBuf::from("taskkill")
    };
    let _ = Command::new(program)
        .args(["/PID", &child.id().to_string(), "/T", "/F"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

#[cfg(windows)]
fn create_job_for_child(child: &Child) -> Option<OwnedHandle> {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation,
        SetInformationJobObject, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
    };
    if child.as_raw_handle().is_null() {
        return None;
    }
    // SAFETY: handles are checked before use; all pointers reference local live data.
    unsafe {
        let raw = CreateJobObjectW(std::ptr::null(), std::ptr::null());
        if raw.is_null() {
            return None;
        }
        let mut info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = std::mem::zeroed();
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if SetInformationJobObject(
            raw,
            JobObjectExtendedLimitInformation,
            std::ptr::from_ref(&info).cast(),
            u32::try_from(std::mem::size_of_val(&info)).unwrap_or(u32::MAX),
        ) == 0
        {
            CloseHandle(raw);
            return None;
        }
        if AssignProcessToJobObject(raw, child.as_raw_handle()) == 0 {
            CloseHandle(raw);
            return None;
        }
        Some(OwnedHandle::from_raw_handle(raw))
    }
}

#[cfg(windows)]
fn terminate_job(job: Option<OwnedHandle>) -> bool {
    use windows_sys::Win32::System::JobObjects::TerminateJobObject;
    let Some(job) = job else {
        return false;
    };
    // SAFETY: the owned job handle is valid until dropped at the end of this scope.
    let terminated = unsafe { TerminateJobObject(job.as_raw_handle(), 1) } != 0;
    drop(job);
    terminated
}

#[cfg(not(any(unix, windows)))]
fn terminate_process_tree(_child: &Child) {}

const BASE64: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn encode_base64(input: &[u8]) -> String {
    let mut out = String::new();
    for chunk in input.chunks(3) {
        let first = chunk[0];
        let second = *chunk.get(1).unwrap_or(&0);
        let third = *chunk.get(2).unwrap_or(&0);
        out.push(BASE64[(first >> 2) as usize] as char);
        out.push(BASE64[(((first & 0x03) << 4) | (second >> 4)) as usize] as char);
        if chunk.len() > 1 {
            out.push(BASE64[(((second & 0x0f) << 2) | (third >> 6)) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(BASE64[(third & 0x3f) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

fn decode_base64(input: &str) -> Result<Vec<u8>, String> {
    let mut table = [255u8; 256];
    for (index, byte) in BASE64.iter().enumerate() {
        table[*byte as usize] = index as u8;
    }
    let mut out = Vec::new();
    let mut buffer = 0u32;
    let mut bits = 0u32;
    for byte in input.bytes() {
        if byte == b'=' {
            break;
        }
        let value = table[byte as usize];
        if value == 255 {
            return Err("plugin: invalid payload".to_string());
        }
        buffer = (buffer << 6) | value as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buffer >> bits) & 0xff) as u8);
        }
    }
    Ok(out)
}
