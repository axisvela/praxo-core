use crate::base64_codec::base64_decode;
use crate::client::{integer, opt_text, strings, text, Client, Config, RemoteError};
use serde_json::{json, Value};
use std::fs;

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


pub(crate) fn run_cli() -> i32 {
    match run() {
        Ok(code) => code,
        Err(error) => {
            eprintln!("{error}");
            2
        }
    }
}