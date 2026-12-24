use std::collections::HashSet;
use std::sync::OnceLock;

use regex::Regex;
use serde_json::{Map, Value};

use super::diagnostics::{diag, Diagnostic};

const API_VERSION: &str = "praxo.config/v1";
const MAX_PORTABLE_INT: f64 = 2147483647.0;

fn semver() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[0-9]+\.[0-9]+\.[0-9]+$").unwrap())
}

fn env_name() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[A-Za-z_][A-Za-z0-9_]*$").unwrap())
}

fn requirement_id() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[a-z0-9][a-z0-9.-]*$").unwrap())
}

fn extension_id() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$").unwrap()
    })
}

fn mcp_id() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$").unwrap()
    })
}

fn is_portable_integer(value: &Value, min: f64) -> bool {
    if let Some(number) = value.as_u64() {
        return number >= min as u64 && (number as f64) <= MAX_PORTABLE_INT;
    }
    if let Some(number) = value.as_i64() {
        return number >= min as i64 && (number as f64) <= MAX_PORTABLE_INT;
    }
    value
        .as_f64()
        .map(|number| {
            number.is_finite() && number.fract() == 0.0 && number >= min && number <= MAX_PORTABLE_INT
        })
        .unwrap_or(false)
}

fn unknown(map: &Map<String, Value>, allowed: &[&str], path: &str, out: &mut Vec<Diagnostic>) {
    for key in map.keys() {
        if !allowed.contains(&key.as_str()) {
            let location = if path.is_empty() {
                vec![key.clone()]
            } else {
                vec![path.to_string(), key.clone()]
            };
            out.push(diag(
                "schema",
                "CONFIG_SCHEMA_INVALID",
                location,
                "unknown field",
            ));
        }
    }
}

fn add(out: &mut Vec<Diagnostic>, path: &[&str], message: &str) {
    out.push(diag(
        "schema",
        "CONFIG_SCHEMA_INVALID",
        path.iter().map(|item| item.to_string()).collect(),
        message,
    ));
}

fn non_empty_string(value: Option<&Value>) -> bool {
    value.and_then(Value::as_str).map(|s| !s.is_empty()).unwrap_or(false)
}

fn string_array_unique(values: &[Value]) -> bool {
    let mut seen = HashSet::new();
    values.iter().all(|item| {
        item.as_str()
            .map(|text| !text.is_empty() && seen.insert(text.to_string()))
            .unwrap_or(false)
    })
}

pub(crate) fn schema_diagnostics(document: &Value) -> Vec<Diagnostic> {
    let mut out = Vec::new();
    let Some(root) = document.as_object() else {
        return out;
    };
    unknown(
        root,
        &["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"],
        "",
        &mut out,
    );
    if root.get("apiVersion").and_then(Value::as_str) != Some(API_VERSION) {
        add(&mut out, &["apiVersion"], "unsupported apiVersion");
    }
    if root
        .get("contractVersion")
        .and_then(Value::as_str)
        .map_or(true, |value| !semver().is_match(value))
    {
        add(&mut out, &["contractVersion"], "invalid contractVersion");
    }
    let Some(agent) = root.get("agent").and_then(Value::as_object) else {
        add(&mut out, &["agent"], "agent is required");
        return out;
    };
    unknown(
        agent,
        &["model", "governance", "tools", "limits", "requirements"],
        "agent",
        &mut out,
    );
    match agent.get("model").and_then(Value::as_object) {
        None => add(&mut out, &["agent", "model"], "model is required"),
        Some(model) => {
            unknown(
                model,
                &["adapter", "model", "baseUrl", "credentials", "timeoutMs"],
                "agent.model",
                &mut out,
            );
            if !non_empty_string(model.get("adapter")) {
                add(&mut out, &["agent", "model", "adapter"], "adapter is required");
            }
            if !non_empty_string(model.get("model")) {
                add(&mut out, &["agent", "model", "model"], "model is required");
            }
            if let Some(base) = model.get("baseUrl") {
                let valid = base
                    .as_str()
                    .map(|value| value.starts_with("http://") || value.starts_with("https://"))
                    .unwrap_or(false);
                if !valid {
                    add(&mut out, &["agent", "model", "baseUrl"], "invalid baseUrl");
                }
            }
            if let Some(credentials) = model.get("credentials") {
                match credentials.as_object() {
                    None => add(
                        &mut out,
                        &["agent", "model", "credentials"],
                        "credentials must be an object",
                    ),
                    Some(credentials) => {
                        unknown(credentials, &["apiKeyEnv"], "agent.model.credentials", &mut out);
                        let valid = credentials
                            .get("apiKeyEnv")
                            .and_then(Value::as_str)
                            .map(|value| env_name().is_match(value))
                            .unwrap_or(false);
                        if !valid {
                            add(
                                &mut out,
                                &["agent", "model", "credentials", "apiKeyEnv"],
                                "invalid apiKeyEnv",
                            );
                        }
                    }
                }
            }
            if let Some(timeout) = model.get("timeoutMs") {
                if !is_portable_integer(timeout, 1.0) {
                    add(
                        &mut out,
                        &["agent", "model", "timeoutMs"],
                        "timeoutMs outside range",
                    );
                }
            }
        }
    }
    match agent.get("governance").and_then(Value::as_object) {
        None => add(&mut out, &["agent", "governance"], "governance is required"),
        Some(governance) => {
            unknown(governance, &["policy", "toolScope"], "agent.governance", &mut out);
            if let Some(policy) = governance.get("policy") {
                match policy.as_object() {
                    None => add(
                        &mut out,
                        &["agent", "governance", "policy"],
                        "policy must be an object",
                    ),
                    Some(policy) => {
                        unknown(
                            policy,
                            &["mode", "binding"],
                            "agent.governance.policy",
                            &mut out,
                        );
                        let mode = policy.get("mode").and_then(Value::as_str);
                        if !matches!(mode, Some("required" | "none")) {
                            add(
                                &mut out,
                                &["agent", "governance", "policy", "mode"],
                                "unsupported policy mode",
                            );
                        }
                        if mode == Some("required") {
                            if !non_empty_string(policy.get("binding")) {
                                add(
                                    &mut out,
                                    &["agent", "governance", "policy", "binding"],
                                    "required policy needs a binding",
                                );
                            }
                        } else if policy.contains_key("binding") {
                            add(
                                &mut out,
                                &["agent", "governance", "policy", "binding"],
                                "binding is not allowed without required policy",
                            );
                        }
                    }
                }
            }
            match governance.get("toolScope").and_then(Value::as_object) {
                None => add(
                    &mut out,
                    &["agent", "governance", "toolScope"],
                    "toolScope is required",
                ),
                Some(scope) => {
                    unknown(
                        scope,
                        &["mode", "names"],
                        "agent.governance.toolScope",
                        &mut out,
                    );
                    let mode = scope.get("mode").and_then(Value::as_str);
                    if !matches!(mode, Some("none" | "named" | "all-registered")) {
                        add(
                            &mut out,
                            &["agent", "governance", "toolScope", "mode"],
                            "unsupported tool scope mode",
                        );
                    }
                    if mode == Some("named") {
                        let valid = scope
                            .get("names")
                            .and_then(Value::as_array)
                            .map(|names| !names.is_empty() && string_array_unique(names))
                            .unwrap_or(false);
                        if !valid {
                            add(
                                &mut out,
                                &["agent", "governance", "toolScope", "names"],
                                "named scope needs unique non-empty names",
                            );
                        }
                    } else if scope.contains_key("names") {
                        add(
                            &mut out,
                            &["agent", "governance", "toolScope", "names"],
                            "names are only allowed for named scope",
                        );
                    }
                }
            }
        }
    }
    if let Some(tools) = agent.get("tools") {
        match tools.as_array() {
            None => add(&mut out, &["agent", "tools"], "tools must be an array"),
            Some(tools) => {
                for item in tools {
                    match item.as_object() {
                        None => add(&mut out, &["agent", "tools"], "tool must be an object"),
                        Some(entry) => {
                            unknown(entry, &["name", "binding"], "agent.tools", &mut out);
                            if !non_empty_string(entry.get("name")) {
                                add(&mut out, &["agent", "tools", "name"], "tool name required");
                            }
                            if !non_empty_string(entry.get("binding")) {
                                add(&mut out, &["agent", "tools", "binding"], "tool binding required");
                            }
                        }
                    }
                }
            }
        }
    }
    if let Some(limits) = agent.get("limits") {
        match limits.as_object() {
            None => add(&mut out, &["agent", "limits"], "limits must be an object"),
            Some(limits) => {
                unknown(limits, &["maxSteps"], "agent.limits", &mut out);
                if let Some(max_steps) = limits.get("maxSteps") {
                    if !is_portable_integer(max_steps, 1.0) {
                        add(
                            &mut out,
                            &["agent", "limits", "maxSteps"],
                            "maxSteps outside range",
                        );
                    }
                }
            }
        }
    }
    if let Some(requirements) = agent.get("requirements") {
        match requirements.as_array() {
            None => add(&mut out, &["agent", "requirements"], "requirements must be an array"),
            Some(requirements) => {
                let mut seen = HashSet::new();
                for item in requirements {
                    let valid = item
                        .as_str()
                        .map(|value| requirement_id().is_match(value) && seen.insert(value.to_string()))
                        .unwrap_or(false);
                    if !valid {
                        add(
                            &mut out,
                            &["agent", "requirements"],
                            "invalid or duplicate requirement",
                        );
                    }
                }
            }
        }
    }
    extensions_schema(root, &mut out);
    mcp_servers_schema(root, &mut out);
    out
}

fn extensions_schema(root: &Map<String, Value>, out: &mut Vec<Diagnostic>) {
    let Some(extensions) = root.get("extensions") else {
        return;
    };
    let Some(extensions) = extensions.as_array() else {
        add(out, &["extensions"], "extensions must be an array");
        return;
    };
    for item in extensions {
        let Some(entry) = item.as_object() else {
            add(out, &["extensions"], "extension must be an object");
            continue;
        };
        unknown(entry, &["id", "required", "config"], "extensions", out);
        let valid_id = entry
            .get("id")
            .and_then(Value::as_str)
            .map(|value| extension_id().is_match(value))
            .unwrap_or(false);
        if !valid_id {
            add(out, &["extensions", "id"], "invalid extension id");
        }
        if let Some(required) = entry.get("required") {
            if !required.is_boolean() {
                add(out, &["extensions", "required"], "required must be a boolean");
            }
        }
        if let Some(config) = entry.get("config") {
            if !config.is_object() {
                add(out, &["extensions", "config"], "config must be an object");
            }
        }
    }
}

fn mcp_servers_schema(root: &Map<String, Value>, out: &mut Vec<Diagnostic>) {
    let Some(servers) = root.get("mcpServers") else {
        return;
    };
    let Some(servers) = servers.as_array() else {
        add(out, &["mcpServers"], "mcpServers must be an array");
        return;
    };
    for item in servers {
        let Some(entry) = item.as_object() else {
            add(out, &["mcpServers"], "MCP server must be an object");
            continue;
        };
        unknown(
            entry,
            &["id", "transport", "required", "capabilities", "binding"],
            "mcpServers",
            out,
        );
        let valid_id = entry
            .get("id")
            .and_then(Value::as_str)
            .map(|value| mcp_id().is_match(value))
            .unwrap_or(false);
        if !valid_id {
            add(out, &["mcpServers", "id"], "invalid MCP server id");
        }
        if entry.get("transport").and_then(Value::as_str) != Some("host-bound") {
            add(out, &["mcpServers", "transport"], "transport must be host-bound");
        }
        if let Some(required) = entry.get("required") {
            if !required.is_boolean() {
                add(out, &["mcpServers", "required"], "required must be a boolean");
            }
        }
        if !non_empty_string(entry.get("binding")) {
            add(out, &["mcpServers", "binding"], "binding is required");
        }
        if let Some(capabilities) = entry.get("capabilities") {
            match capabilities.as_array() {
                None => add(out, &["mcpServers", "capabilities"], "capabilities must be an array"),
                Some(capabilities) => {
                    let mut seen = HashSet::new();
                    for capability in capabilities {
                        let value = capability.as_str();
                        let valid = matches!(
                            value,
                            Some("tools.list" | "tools.call" | "tools.read")
                        ) && seen.insert(value.unwrap_or_default().to_string());
                        if !valid {
                            add(
                                out,
                                &["mcpServers", "capabilities"],
                                "unsupported or duplicate capability",
                            );
                        }
                    }
                }
            }
        }
    }
}
