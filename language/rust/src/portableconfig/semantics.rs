use std::collections::HashSet;

use serde_json::Value;

use super::diagnostics::{diag, Diagnostic};
use super::parsing::binding_safe;

pub(crate) fn semantic_diagnostics(document: &Value, allow_no_policy: bool) -> Vec<Diagnostic> {
    let mut out = Vec::new();
    let add = |out: &mut Vec<Diagnostic>, code: &str, path: Vec<String>, message: &str| {
        out.push(diag("semantics", code, path, message));
    };
    let root = match document.as_object() {
        Some(root) => root,
        None => return out,
    };
    let agent = root.get("agent").and_then(Value::as_object).cloned().unwrap_or_default();
    let governance = agent
        .get("governance")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let policy = governance.get("policy").and_then(Value::as_object);
    match policy {
        None => add(
            &mut out,
            "CONFIG_POLICY_REQUIRED",
            vec!["agent".into(), "governance".into(), "policy".into()],
            "policy must be explicitly configured or explicitly opted out",
        ),
        Some(policy) => {
            if policy.get("mode").and_then(Value::as_str) == Some("none") && !allow_no_policy {
                add(
                    &mut out,
                    "CONFIG_POLICY_NOT_PERMITTED",
                    vec![
                        "agent".into(),
                        "governance".into(),
                        "policy".into(),
                        "mode".into(),
                    ],
                    "no-policy mode requires a trusted host opt-in",
                );
            }
            if let Some(binding) = policy.get("binding").and_then(Value::as_str) {
                if !binding.is_empty() && !binding_safe(binding) {
                    add(
                        &mut out,
                        "CONFIG_BINDING_INVALID",
                        vec![
                            "agent".into(),
                            "governance".into(),
                            "policy".into(),
                            "binding".into(),
                        ],
                        "binding must be a stable identifier, not a URL or path",
                    );
                }
            }
        }
    }
    let mut declared = HashSet::new();
    let mut duplicates = HashSet::new();
    let tools = agent.get("tools").and_then(Value::as_array).cloned().unwrap_or_default();
    for (index, item) in tools.iter().enumerate() {
        let entry = match item.as_object() {
            Some(entry) => entry,
            None => continue,
        };
        if let Some(name) = entry.get("name").and_then(Value::as_str) {
            if !declared.insert(name.to_string()) {
                duplicates.insert(name.to_string());
            }
        }
        if let Some(binding) = entry.get("binding").and_then(Value::as_str) {
            if !binding.is_empty() && !binding_safe(binding) {
                add(
                    &mut out,
                    "CONFIG_BINDING_INVALID",
                    vec![
                        "agent".into(),
                        "tools".into(),
                        index.to_string(),
                        "binding".into(),
                    ],
                    "binding must be a stable identifier, not a URL or path",
                );
            }
        }
    }
    let mut duplicate_names: Vec<String> = duplicates.into_iter().collect();
    duplicate_names.sort();
    for _name in duplicate_names {
        add(
            &mut out,
            "CONFIG_DUPLICATE_TOOL",
            vec!["agent".into(), "tools".into()],
            "duplicate tool name",
        );
    }
    if let Some(scope) = governance.get("toolScope").and_then(Value::as_object) {
        if scope.get("mode").and_then(Value::as_str) == Some("named") {
            if let Some(names) = scope.get("names").and_then(Value::as_array) {
                for (index, name) in names.iter().enumerate() {
                    if let Some(name) = name.as_str() {
                        if !declared.contains(name) {
                            add(
                                &mut out,
                                "CONFIG_SCOPE_UNKNOWN_TOOL",
                                vec![
                                    "agent".into(),
                                    "governance".into(),
                                    "toolScope".into(),
                                    "names".into(),
                                    index.to_string(),
                                ],
                                "named scope references an undeclared tool",
                            );
                        }
                    }
                }
            }
        }
    }
    let mut seen_extensions = HashSet::new();
    let mut duplicate_extension = false;
    if let Some(extensions) = root.get("extensions").and_then(Value::as_array) {
        for item in extensions {
            if let Some(id) = item.get("id").and_then(Value::as_str) {
                if !seen_extensions.insert(id.to_string()) {
                    duplicate_extension = true;
                }
            }
        }
    }
    if duplicate_extension {
        add(
            &mut out,
            "CONFIG_DUPLICATE_EXTENSION",
            vec!["extensions".into()],
            "duplicate extension id",
        );
    }
    let mut seen_servers = HashSet::new();
    let mut duplicate_server = false;
    if let Some(servers) = root.get("mcpServers").and_then(Value::as_array) {
        for (index, item) in servers.iter().enumerate() {
            let entry = match item.as_object() {
                Some(entry) => entry,
                None => continue,
            };
            if let Some(id) = entry.get("id").and_then(Value::as_str) {
                if !seen_servers.insert(id.to_string()) {
                    duplicate_server = true;
                }
            }
            if let Some(binding) = entry.get("binding").and_then(Value::as_str) {
                if !binding.is_empty() && !binding_safe(binding) {
                    add(
                        &mut out,
                        "CONFIG_BINDING_INVALID",
                        vec![
                            "mcpServers".into(),
                            index.to_string(),
                            "binding".into(),
                        ],
                        "binding must be a stable identifier, not a URL or path",
                    );
                }
            }
        }
    }
    if duplicate_server {
        add(
            &mut out,
            "CONFIG_DUPLICATE_MCP_SERVER",
            vec!["mcpServers".into()],
            "duplicate MCP server id",
        );
    }
    out
}
