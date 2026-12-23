use regex::Regex;
use serde_json::{Map, Value};

use super::diagnostics::{diag, Diagnostic, API_VERSION, MAX_PORTABLE_INT};
use super::schema_agent::{
    agent_schema_diagnostics, extensions_schema_diagnostics, mcp_servers_schema_diagnostics,
};

pub(super) fn regexes() -> (Regex, Regex, Regex, Regex) {
    (
        Regex::new(r"^[0-9]+\.[0-9]+\.[0-9]+$").unwrap(),
        Regex::new(r"^[A-Za-z_][A-Za-z0-9_]*$").unwrap(),
        Regex::new(r"^[a-z0-9][a-z0-9.-]*$").unwrap(),
        Regex::new(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$").unwrap(),
    )
}

pub(super) fn unknown(map: &Map<String, Value>, allowed: &[&str], path: &[&str], out: &mut Vec<Diagnostic>) {
    for key in map.keys() {
        if !allowed.contains(&key.as_str()) {
            let mut location: Vec<String> = path.iter().map(|item| item.to_string()).collect();
            location.push(key.clone());
            out.push(diag(
                "schema",
                "CONFIG_SCHEMA_INVALID",
                location,
                "unknown field",
            ));
        }
    }
}

pub(crate) fn schema_diagnostics(document: &Value) -> Vec<Diagnostic> {
    let (semver, env_name, _requirement, _extension_id) = regexes();
    let mut out = Vec::new();
    let add = |out: &mut Vec<Diagnostic>, path: Vec<String>, message: &str| {
        out.push(diag("schema", "CONFIG_SCHEMA_INVALID", path, message));
    };
    let root = match document.as_object() {
        Some(root) => root,
        None => return out,
    };
    unknown(
        root,
        &["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"],
        &[],
        &mut out,
    );
    if super::parsing::has_null(document) {
        add(&mut out, Vec::new(), "null is not a supported value");
    }
    if root.get("apiVersion").and_then(Value::as_str) != Some(API_VERSION) {
        add(&mut out, vec!["apiVersion".into()], "unsupported apiVersion");
    }
    let contract = root.get("contractVersion").and_then(Value::as_str);
    if contract.map_or(true, |value| !semver.is_match(value)) {
        add(
            &mut out,
            vec!["contractVersion".into()],
            "contractVersion must be a semantic version",
        );
    }
    let agent = match root.get("agent").and_then(Value::as_object) {
        Some(agent) => agent,
        None => {
            add(&mut out, vec!["agent".into()], "agent is required");
            return out;
        }
    };
    unknown(
        agent,
        &["model", "governance", "tools", "limits", "requirements"],
        &["agent"],
        &mut out,
    );

    let model = agent.get("model").and_then(Value::as_object);
    if model.is_none() {
        add(&mut out, vec!["agent".into(), "model".into()], "model is required");
    }
    let model = model.cloned().unwrap_or_default();
    unknown(
        &model,
        &["adapter", "model", "baseUrl", "credentials", "timeoutMs"],
        &["agent", "model"],
        &mut out,
    );
    if model
        .get("adapter")
        .and_then(Value::as_str)
        .map_or(true, str::is_empty)
    {
        add(
            &mut out,
            vec!["agent".into(), "model".into(), "adapter".into()],
            "adapter is required",
        );
    }
    if model
        .get("model")
        .and_then(Value::as_str)
        .map_or(true, str::is_empty)
    {
        add(
            &mut out,
            vec!["agent".into(), "model".into(), "model".into()],
            "model is required",
        );
    }
    if let Some(base) = model.get("baseUrl") {
        let valid = base
            .as_str()
            .map(|value| value.starts_with("http://") || value.starts_with("https://"))
            .unwrap_or(false);
        if !valid {
            add(
                &mut out,
                vec!["agent".into(), "model".into(), "baseUrl".into()],
                "baseUrl must be an HTTP(S) URL",
            );
        }
    }
    if let Some(credentials) = model.get("credentials") {
        match credentials.as_object() {
            None => add(
                &mut out,
                vec!["agent".into(), "model".into(), "credentials".into()],
                "credentials must be an object",
            ),
            Some(credentials) => {
                unknown(
                    credentials,
                    &["apiKeyEnv"],
                    &["agent", "model", "credentials"],
                    &mut out,
                );
                let valid = credentials
                    .get("apiKeyEnv")
                    .and_then(Value::as_str)
                    .map(|value| env_name.is_match(value))
                    .unwrap_or(false);
                if !valid {
                    add(
                        &mut out,
                        vec![
                            "agent".into(),
                            "model".into(),
                            "credentials".into(),
                            "apiKeyEnv".into(),
                        ],
                        "apiKeyEnv must be an environment variable name",
                    );
                }
            }
        }
    }
    if let Some(timeout) = model.get("timeoutMs") {
        let valid = timeout
            .as_i64()
            .map(|value| (1..=MAX_PORTABLE_INT).contains(&value))
            .unwrap_or(false);
        if !valid {
            add(
                &mut out,
                vec!["agent".into(), "model".into(), "timeoutMs".into()],
                "timeoutMs is outside the portable range",
            );
        }
    }

    let governance = agent.get("governance").and_then(Value::as_object);
    if governance.is_none() {
        add(
            &mut out,
            vec!["agent".into(), "governance".into()],
            "governance is required",
        );
    }
    let governance = governance.cloned().unwrap_or_default();
    unknown(
        &governance,
        &["policy", "toolScope"],
        &["agent", "governance"],
        &mut out,
    );
    if let Some(policy) = governance.get("policy") {
        match policy.as_object() {
            None => add(
                &mut out,
                vec!["agent".into(), "governance".into(), "policy".into()],
                "policy must be an object",
            ),
            Some(policy) => {
                unknown(
                    policy,
                    &["mode", "binding"],
                    &["agent", "governance", "policy"],
                    &mut out,
                );
                match policy.get("mode").and_then(Value::as_str) {
                    Some("required") => {
                        let valid = policy
                            .get("binding")
                            .and_then(Value::as_str)
                            .map(|value| !value.is_empty())
                            .unwrap_or(false);
                        if !valid {
                            add(
                                &mut out,
                                vec![
                                    "agent".into(),
                                    "governance".into(),
                                    "policy".into(),
                                    "binding".into(),
                                ],
                                "required policy needs a binding",
                            );
                        }
                    }
                    Some("none") => {
                        let valid = policy
                            .get("binding")
                            .and_then(Value::as_str)
                            .map(|value| value.is_empty())
                            .unwrap_or(true);
                        if !valid {
                            add(
                                &mut out,
                                vec![
                                    "agent".into(),
                                    "governance".into(),
                                    "policy".into(),
                                    "binding".into(),
                                ],
                                "no-policy mode must not set a binding",
                            );
                        }
                    }
                    _ => add(
                        &mut out,
                        vec![
                            "agent".into(),
                            "governance".into(),
                            "policy".into(),
                            "mode".into(),
                        ],
                        "unsupported policy mode",
                    ),
                }
            }
        }
    }
    let scope = governance.get("toolScope").and_then(Value::as_object);
    if scope.is_none() {
        add(
            &mut out,
            vec!["agent".into(), "governance".into(), "toolScope".into()],
            "toolScope is required",
        );
    }
    let scope = scope.cloned().unwrap_or_default();
    unknown(
        &scope,
        &["mode", "names"],
        &["agent", "governance", "toolScope"],
        &mut out,
    );
    match scope.get("mode").and_then(Value::as_str) {
        Some("none") | Some("all-registered") => {
            if scope
                .get("names")
                .and_then(Value::as_array)
                .map(|names| !names.is_empty())
                .unwrap_or(false)
            {
                add(
                    &mut out,
                    vec![
                        "agent".into(),
                        "governance".into(),
                        "toolScope".into(),
                        "names".into(),
                    ],
                    "names are not valid for this scope mode",
                );
            }
        }
        Some("named") => {
            let valid = scope
                .get("names")
                .and_then(Value::as_array)
                .map(|names| {
                    !names.is_empty()
                        && names
                            .iter()
                            .all(|name| name.as_str().map(|text| !text.is_empty()).unwrap_or(false))
                })
                .unwrap_or(false);
            if !valid {
                add(
                    &mut out,
                    vec![
                        "agent".into(),
                        "governance".into(),
                        "toolScope".into(),
                        "names".into(),
                    ],
                    "named scope needs non-empty names",
                );
            }
        }
        _ => add(
            &mut out,
            vec![
                "agent".into(),
                "governance".into(),
                "toolScope".into(),
                "mode".into(),
            ],
            "unsupported tool scope mode",
        ),
    }
    agent_schema_diagnostics(agent, &mut out);
    extensions_schema_diagnostics(root, &mut out);
    mcp_servers_schema_diagnostics(root, &mut out);
    out
}
