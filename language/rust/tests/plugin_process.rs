use std::path::PathBuf;
use std::process::Command;
use std::time::{Duration, Instant};

use praxo_core::plugin_process::{ProcessConfig, ProcessHost};

fn fixture() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("tests")
        .join("fixtures")
        .join("process_plugin.py")
}

fn config() -> ProcessConfig {
    let mut config = ProcessConfig::new("com.example.echo", python());
    config.args = vec![fixture().to_string_lossy().to_string()];
    config.invoke_timeout = Duration::from_secs(2);
    config.grace_period = Duration::from_secs(2);
    config
}

fn python() -> String {
    static EXECUTABLE: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    EXECUTABLE
        .get_or_init(|| {
            let command = std::env::var("PYTHON").unwrap_or_else(|_| "python".to_string());
            let output = Command::new(command)
                .args(["-c", "import sys; print(sys.executable)"])
                .stdin(std::process::Stdio::null())
                .output()
                .expect("resolve test Python executable");
            assert!(output.status.success(), "test Python lookup failed");
            let path = String::from_utf8(output.stdout)
                .expect("test Python path must be UTF-8")
                .trim()
                .to_string();
            assert!(
                PathBuf::from(&path).is_absolute(),
                "test Python path must be absolute"
            );
            path
        })
        .clone()
}

#[test]
fn process_host_round_trip() {
    let mut host = ProcessHost::new(config()).unwrap();
    host.start().unwrap();
    assert!(host.is_active());
    let result = host
        .invoke("tool.provider", "echo", br#"{"text":"hi"}"#)
        .unwrap();
    assert_eq!(result, br#"{"text":"hi"}"#);
    host.stop();
    assert!(!host.is_active());
}

#[test]
fn process_host_maps_errors() {
    let mut host = ProcessHost::new(config()).unwrap();
    host.start().unwrap();
    let denied = host.invoke("tool.provider", "denied", &[]).unwrap_err();
    assert_eq!(denied.code, "CAPABILITY_DENIED");
    let missing = host.invoke("tool.provider", "missing", &[]).unwrap_err();
    assert_eq!(missing.code, "NOT_FOUND");
    host.stop();
}

#[test]
fn process_host_isolates_environment() {
    let mut host = ProcessHost::new(config()).unwrap();
    host.start().unwrap();
    assert!(host
        .invoke("tool.provider", "env", b"PATH")
        .unwrap()
        .is_empty());
    assert!(!host
        .invoke("tool.provider", "env", b"PRAXOVELA_PLUGIN_TOKEN")
        .unwrap()
        .is_empty());
    host.stop();

    let mut explicit = config();
    explicit.env = Some(vec![("PRAXO_TEST_ENV".to_string(), "replaced".to_string())]);
    let mut host = ProcessHost::new(explicit).unwrap();
    host.start().unwrap();
    assert_eq!(
        host.invoke("tool.provider", "env", b"PRAXO_TEST_ENV")
            .unwrap(),
        b"replaced"
    );
    assert!(host
        .invoke("tool.provider", "env", b"PATH")
        .unwrap()
        .is_empty());
    host.stop();
}

#[test]
fn process_host_rejects_before_start() {
    let mut host = ProcessHost::new(config()).unwrap();
    let error = host.invoke("tool.provider", "echo", &[]).unwrap_err();
    assert_eq!(error.code, "NOT_ACTIVE");
}

#[test]
fn process_host_cleans_up_failed_health_handshake() {
    let mut config = config();
    config.args.push("--health-error".to_string());
    let mut host = ProcessHost::new(config).unwrap();
    let first = host.start().unwrap_err();
    assert_eq!(first.code, "CAPABILITY_DENIED");
    assert!(!host.is_active());
    let second = host.start().unwrap_err();
    assert_eq!(second.code, "CAPABILITY_DENIED");
}

#[test]
fn process_host_times_out() {
    let mut config = config();
    config.invoke_timeout = Duration::from_millis(200);
    let mut host = ProcessHost::new(config).unwrap();
    host.start().unwrap();
    let error = host.invoke("tool.provider", "block", &[]).unwrap_err();
    assert_eq!(error.code, "TIMEOUT");
}

#[test]
fn process_host_backpressure_is_bounded() {
    if let Ok(case) = std::env::var("RUST_PROCESS_BACKPRESSURE_CASE") {
        let mut config = config();
        config.invoke_timeout = Duration::from_millis(200);
        config.grace_period = Duration::from_millis(200);
        if case == "inherited-stdin" {
            config.args.push(case.clone());
        } else if case == "request" {
            config.args.push("no-read".to_string());
        } else {
            config.plugin_id = "p".repeat(128 * 1024);
        }
        let mut host = ProcessHost::new(config).unwrap();
        host.start().unwrap();
        let start = Instant::now();
        let error = if case != "cancel" {
            host.invoke("tool.provider", "echo", &vec![b'x'; 2 * 1024 * 1024])
        } else {
            host.invoke("tool.provider", "block", &[])
        }
        .unwrap_err();
        assert_eq!(error.code, "TIMEOUT");
        assert!(!host.is_active());
        if case == "inherited-stdin" {
            match host.start() {
                Ok(()) => host.stop(),
                Err(error) => {
                    assert_eq!(error.code, "INTERNAL");
                    assert_eq!(error.message, "plugin: request writer is still stopping");
                }
            }
        }
        assert_eq!(
            host.invoke("tool.provider", "echo", &[]).unwrap_err().code,
            "NOT_ACTIVE"
        );
        host.stop();
        drop(host);
        assert!(start.elapsed() < Duration::from_secs(2));
        return;
    }
    for case in ["request", "cancel", "inherited-stdin"] {
        let mut worker = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "process_host_backpressure_is_bounded",
                "--nocapture",
            ])
            .env("RUST_PROCESS_BACKPRESSURE_CASE", case)
            .spawn()
            .unwrap();
        let deadline = Instant::now() + Duration::from_secs(5);
        loop {
            if let Some(status) = worker.try_wait().unwrap() {
                assert!(
                    status.success(),
                    "{case} regression worker failed: {status}"
                );
                break;
            }
            if Instant::now() >= deadline {
                let _ = worker.kill();
                let _ = worker.wait();
                panic!("{case} regression worker exceeded watchdog deadline");
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    }
}
