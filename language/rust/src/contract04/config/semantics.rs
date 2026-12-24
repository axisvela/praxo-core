use std::collections::HashSet;

use serde_json::{Map, Value};

use super::diagnostics::{diag, Diagnostic};
use super::parse::binding_safe;

fn strings_vec(items: &[&str]) -> Vec<String> {
    items.iter().map(|item| item.to_string()).collect()
}

pub(crate) fn semantic_diagnostics(document: &Value, host_allow_no_policy: bool) -> Vec<Diagnostic> {
    let mut out = Vec::new();
    let empty = Map::new();
    let root = document.as_object().unwrap_or(&empty);
    let agent = root.get("agent").and_then(Value::as_object).unwrap_or(&empty);
    let governance = agent
        .get("governance")
        .and_then(Value::as_object)
        .unwrap_or(&empty);
    let policy_value = governance.get("policy").cloned().unwrap_or(Value::Null);
    let policy = policy_value.as_object();
    if policy_value.is_null() {
        out.push(diag(
            "semantics",
            "CONFIG_POLICY_REQUIRED",
            strings_vec(&["agent", "governance", "policy"]),
            "policy must be explicitly configured or explicitly opted out",
        ));
    }
    if let Some(policy) = policy {
        if policy.get("mode").and_then(Value::as_str) == Some("none") && !host_allow_no_policy {
            out.push(diag(
                "semantics",
                "CONFIG_POLICY_NOT_PERMITTED",
                strings_vec(&["agent", "governance", "policy", "mode"]),
                "no-policy mode requires a trusted host opt-in",
            ));
        }
        if let Some(binding) = policy.get("binding").and_then(Value::as_str) {
            if !binding_safe(binding) {
                out.push(diag(
                    "semantics",
                    "CONFIG_BINDING_INVALID",
                    strings_vec(&["agent", "governance", "policy", "binding"]),
                    "binding must be a stable identifier, not a URL or path",
                ));
            }
        }
    }
    let mut declared = HashSet::new();
    let mut duplicates = HashSet::new();
    let tools = agent
        .get("tools")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    for (index, item) in tools.iter().enumerate() {
        let Some(entry) = item.as_object() else {
            continue;
        };
        if let Some(name) = entry.get("name").and_then(Value::as_str) {
            if !declared.insert(name.to_string()) {
                duplicates.insert(name.to_string());
            }
        }
        if let Some(binding) = entry.get("binding").and_then(Value::as_str) {
            if !binding_safe(binding) {
                out.push(diag(
                    "semantics",
                    "CONFIG_BINDING_INVALID",
                    vec![
                        "agent".into(),
                        "tools".into(),
                        index.to_string(),
                        "binding".into(),
                    ],
                    "binding must be a stable identifier, not a URL or path",
                ));
            }
        }
    }
    let mut duplicate_names: Vec<String> = duplicates.into_iter().collect();
    duplicate_names.sort();
    for _name in duplicate_names {
        out.push(diag(
            "semantics",
            "CONFIG_DUPLICATE_TOOL",
            strings_vec(&["agent", "tools"]),
            "duplicate tool name",
        ));
    }
    if let Some(scope) = governance.get("toolScope").and_then(Value::as_object) {
        if scope.get("mode").and_then(Value::as_str) == Some("named") {
            if let Some(names) = scope.get("names").and_then(Value::as_array) {
                for (index, name) in names.iter().enumerate() {
                    if let Some(name) = name.as_str() {
                        if !declared.contains(name) {
                            out.push(diag(
                                "semantics",
                                "CONFIG_SCOPE_UNKNOWN_TOOL",
                                vec![
                                    "agent".into(),
                                    "governance".into(),
                                    "toolScope".into(),
                                    "names".into(),
                                    index.to_string(),
                                ],
                                "named scope references an undeclared tool",
                            ));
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
        out.push(diag(
            "semantics",
            "CONFIG_DUPLICATE_EXTENSION",
            strings_vec(&["extensions"]),
            "duplicate extension id",
        ));
    }
    let mut seen_servers = HashSet::new();
    let mut duplicate_server = false;
    if let Some(servers) = root.get("mcpServers").and_then(Value::as_array) {
        for (index, item) in servers.iter().enumerate() {
            let Some(entry) = item.as_object() else {
                continue;
            };
            if let Some(id) = entry.get("id").and_then(Value::as_str) {
                if !seen_servers.insert(id.to_string()) {
                    duplicate_server = true;
                }
            }
            if let Some(binding) = entry.get("binding").and_then(Value::as_str) {
                if !binding.is_empty() && !binding_safe(binding) {
                    out.push(diag(
                        "semantics",
                        "CONFIG_BINDING_INVALID",
                        vec!["mcpServers".into(), index.to_string(), "binding".into()],
                        "binding must be a stable identifier, not a URL or path",
                    ));
                }
            }
        }
    }
    if duplicate_server {
        out.push(diag(
            "semantics",
            "CONFIG_DUPLICATE_MCP_SERVER",
            strings_vec(&["mcpServers"]),
            "duplicate MCP server id",
        ));
    }
    out
}
