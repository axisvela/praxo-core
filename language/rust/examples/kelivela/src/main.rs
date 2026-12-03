use praxo_kelivela::{open, Config};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::error::Error;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex};

struct State {
    files: HashMap<String, Vec<u8>>,
    closed: bool,
}

fn main() -> Result<(), Box<dyn Error>> {
    let state = Arc::new(Mutex::new(State {
        files: HashMap::new(),
        closed: false,
    }));
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let port = listener.local_addr()?.port();
    let shared = Arc::clone(&state);
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let _ = handle(stream, &shared);
        }
    });

    let config = Config::new(
        &format!("http://127.0.0.1:{port}"),
        "demo-token",
        "rust",
        "1.80",
    );
    let session = open(&config, "open-demo")?;
    session.write("notes.txt", b"hello from KELIVELA")?;
    let data = session.read("notes.txt")?;
    if data != b"hello from KELIVELA" {
        return Err("unexpected file content".into());
    }
    let entries = session.list("")?;
    if entries.len() != 1 || entries[0].name != "notes.txt" {
        return Err("unexpected entries".into());
    }
    let argv = vec!["sh".to_string(), "-c".to_string(), "printf ok".to_string()];
    let operation = session.execute(&argv, None, 3000)?;
    if operation.stdout != "ok\n" {
        return Err("unexpected command output".into());
    }
    session.close()?;
    if !state.lock().unwrap().closed {
        return Err("close was not confirmed".into());
    }
    println!("kelivela example: ok");
    Ok(())
}

fn handle(mut stream: TcpStream, state: &Arc<Mutex<State>>) -> std::io::Result<()> {
    let mut buffer = Vec::new();
    let mut chunk = [0u8; 4096];
    let header_end;
    loop {
        let read = stream.read(&mut chunk)?;
        if read == 0 {
            return Ok(());
        }
        buffer.extend_from_slice(&chunk[..read]);
        if let Some(index) = find(&buffer, b"\r\n\r\n") {
            header_end = index + 4;
            break;
        }
    }
    let headers = String::from_utf8_lossy(&buffer[..header_end]).to_string();
    let mut lines = headers.lines();
    let request = lines.next().unwrap_or("");
    let mut parts = request.split_whitespace();
    let method = parts.next().unwrap_or("");
    let target = parts.next().unwrap_or("");
    let mut length = 0usize;
    for line in lines {
        if let Some(value) = line.to_ascii_lowercase().strip_prefix("content-length:") {
            length = value.trim().parse().unwrap_or(0);
        }
    }
    while buffer.len() < header_end + length {
        let read = stream.read(&mut chunk)?;
        if read == 0 {
            break;
        }
        buffer.extend_from_slice(&chunk[..read]);
    }
    let body = &buffer[header_end..(header_end + length).min(buffer.len())];
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let target_path = query
        .split('&')
        .find_map(|pair| pair.strip_prefix("path="))
        .unwrap_or("")
        .to_string();
    let mut guard = state.lock().unwrap();
    let response = match (method, path) {
        ("POST", "/sandbox/v1/sandboxes") => (
            201,
            json!({"id": "sbx-demo", "state": "creating"}),
        ),
        ("GET", "/sandbox/v1/sandboxes/sbx-demo") => (
            200,
            json!({"id": "sbx-demo", "state": if guard.closed { "closed" } else { "ready" }}),
        ),
        ("PUT", "/sandbox/v1/sandboxes/sbx-demo/files") => {
            let value: Value = serde_json::from_slice(body).unwrap_or(Value::Null);
            let encoded = value.get("contentBase64").and_then(Value::as_str).unwrap_or("");
            let data = decode(encoded);
            guard.files.insert(target_path.clone(), data.clone());
            (
                200,
                json!({"path": target_path, "name": target_path, "size": data.len()}),
            )
        }
        ("GET", "/sandbox/v1/sandboxes/sbx-demo/files") => {
            let data = guard.files.get(&target_path).cloned().unwrap_or_default();
            (
                200,
                json!({"path": target_path, "contentBase64": encode(&data)}),
            )
        }
        ("GET", "/sandbox/v1/sandboxes/sbx-demo/entries") => {
            let entries: Vec<Value> = guard
                .files
                .iter()
                .map(|(name, data)| json!({"path": name, "name": name, "size": data.len()}))
                .collect();
            (200, json!({"entries": entries}))
        }
        ("DELETE", _) => {
            guard.files.remove(&target_path);
            (204, Value::Null)
        }
        ("POST", "/sandbox/v1/sandboxes/sbx-demo/operations") => (
            202,
            json!({"id": "op-demo", "state": "queued"}),
        ),
        ("GET", "/sandbox/v1/operations/op-demo") => (
            200,
            json!({"id": "op-demo", "state": "succeeded", "exitCode": 0, "stdout": "ok\n"}),
        ),
        ("POST", "/sandbox/v1/sandboxes/sbx-demo/close") => {
            guard.closed = true;
            (200, json!({"id": "sbx-demo", "state": "closed"}))
        }
        _ => (
            404,
            json!({"error": {"code": "NOT_FOUND", "message": "missing"}}),
        ),
    };
    drop(guard);
    write_response(&mut stream, response.0, &response.1)?;
    Ok(())
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|window| window == needle)
}

fn encode(data: &[u8]) -> String {
    const TABLE: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let value = (chunk[0] as u32) << 16
            | (*chunk.get(1).unwrap_or(&0) as u32) << 8
            | *chunk.get(2).unwrap_or(&0) as u32;
        out.push(TABLE[((value >> 18) & 63) as usize] as char);
        out.push(TABLE[((value >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 { TABLE[((value >> 6) & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[(value & 63) as usize] as char } else { '=' });
    }
    out
}

fn decode(text: &str) -> Vec<u8> {
    let mut out = Vec::new();
    let mut buffer = 0u32;
    let mut bits = 0;
    for byte in text.bytes() {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            _ => continue,
        } as u32;
        buffer = (buffer << 6) | value;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buffer >> bits) as u8);
        }
    }
    out
}

fn write_response(stream: &mut TcpStream, status: u16, body: &Value) -> std::io::Result<()> {
    let text = if body.is_null() { String::new() } else { body.to_string() };
    write!(
        stream,
        "HTTP/1.1 {status} OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{text}",
        text.len()
    )?;
    stream.flush()
}
