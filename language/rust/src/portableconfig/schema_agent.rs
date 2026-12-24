use std::collections::HashSet;

use serde_json::{Map, Value};

use super::diagnostics::{diag, Diagnostic, MAX_PORTABLE_INT};
use super::schema::{regexes, unknown};

pub(super) fn agent_schema_diagnostics(agent: &Map<String, Value>, out: &mut Vec<Diagnostic>) {
    let add = |out: &mut Vec<Diagnostic>, path: Vec<String>, message: &str| {
        out.push(diag("schema", "CONFIG_SCHEMA_INVALID", path, message));
    };
    let (_, _, requirement, _) = regexes();
    if let Some(tools) = agent.get("tools") {
        match tools.as_array() {
            None => add(&mut *out, vec!["agent".into(), "tools".into()], "tools must be an array"),
            Some(tools) => {
                for (index, item) in tools.iter().enumerate() {
                    let entry = match item.as_object() {
                        Some(entry) => entry,
                        None => {
                            add(
                                &mut *out,
                                vec!["agent".into(), "tools".into(), index.to_string()],
                                "tool entry must be an object",
                            );
                            continue;
                        }
                    };
                    let index_text = index.to_string();
                    unknown(
                        entry,
                        &["name", "binding"],
                        &["agent", "tools", index_text.as_str()],
                        &mut *out,
                    );
                    if entry
                        .get("name")
                        .and_then(Value::as_str)
                        .map_or(true, str::is_empty)
                    {
                        add(
                            &mut *out,
                            vec![
                                "agent".into(),
                                "tools".into(),
                                index.to_string(),
                                "name".into(),
                            ],
                            "tool name is required",
                        );
                    }
                    if entry
                        .get("binding")
                        .and_then(Value::as_str)
                        .map_or(true, str::is_empty)
                    {
                        add(
                            &mut *out,
                            vec![
                                "agent".into(),
                                "tools".into(),
                                index.to_string(),
                                "binding".into(),
                            ],
                            "tool binding is required",
                        );
                    }
                }
            }
        }
    }
    if let Some(limits) = agent.get("limits") {
        match limits.as_object() {
            None => add(
                &mut *out,
                vec!["agent".into(), "limits".into()],
                "limits must be an object",
            ),
            Some(limits) => {
                unknown(limits, &["maxSteps"], &["agent", "limits"], &mut *out);
                if let Some(max_steps) = limits.get("maxSteps") {
                    let valid = max_steps
                        .as_i64()
                        .map(|value| (1..=MAX_PORTABLE_INT).contains(&value))
                        .unwrap_or(false);
                    if !valid {
                        add(
                            &mut *out,
                            vec!["agent".into(), "limits".into(), "maxSteps".into()],
                            "maxSteps is outside the portable range",
                        );
                    }
                }
            }
        }
    }
    if let Some(requirements) = agent.get("requirements") {
        match requirements.as_array() {
            None => add(
                &mut *out,
                vec!["agent".into(), "requirements".into()],
                "requirements must be an array",
            ),
            Some(requirements) => {
                let mut seen = HashSet::new();
                for (index, item) in requirements.iter().enumerate() {
                    let valid = item
                        .as_str()
                        .map(|value| requirement.is_match(value))
                        .unwrap_or(false);
                    if !valid {
                        add(
                            &mut *out,
                            vec![
                                "agent".into(),
                                "requirements".into(),
                                index.to_string(),
                            ],
                            "invalid capability identifier",
                        );
                        continue;
                    }
                    if !seen.insert(item.as_str().unwrap().to_string()) {
                        add(
                            &mut *out,
                            vec![
                                "agent".into(),
                                "requirements".into(),
                                index.to_string(),
                            ],
                            "duplicate capability identifier",
                        );
                    }
                }
            }
        }
    }
}

pub(super) fn mcp_servers_schema_diagnostics(root: &Map<String, Value>, out: &mut Vec<Diagnostic>) {
    let add = |out: &mut Vec<Diagnostic>, path: Vec<String>, message: &str| {
        out.push(diag("schema", "CONFIG_SCHEMA_INVALID", path, message));
    };
    let mcp_id = regex::Regex::new(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$").unwrap();
    if let Some(servers) = root.get("mcpServers") {
        match servers.as_array() {
            None => add(
                &mut *out,
                vec!["mcpServers".into()],
                "mcpServers must be an array",
            ),
            Some(servers) => {
                for (index, item) in servers.iter().enumerate() {
                    let index_text = index.to_string();
                    let entry = match item.as_object() {
                        Some(entry) => entry,
                        None => {
                            add(
                                &mut *out,
                                vec!["mcpServers".into(), index_text.clone()],
                                "MCP server entry must be an object",
                            );
                            continue;
                        }
                    };
                    unknown(
                        entry,
                        &["id", "transport", "required", "capabilities", "binding"],
                        &["mcpServers", index_text.as_str()],
                        &mut *out,
                    );
                    let valid_id = entry
                        .get("id")
                        .and_then(Value::as_str)
                        .map(|value| mcp_id.is_match(value))
                        .unwrap_or(false);
                    if !valid_id {
                        add(
                            &mut *out,
                            vec![
                                "mcpServers".into(),
                                index_text.clone(),
                                "id".into(),
                            ],
                            "MCP server id must be a versioned stable identifier",
                        );
                    }
                    if entry.get("transport").and_then(Value::as_str) != Some("host-bound") {
                        add(
                            &mut *out,
                            vec![
                                "mcpServers".into(),
                                index_text.clone(),
                                "transport".into(),
                            ],
                            "only host-bound MCP transport is supported",
                        );
                    }
                    if let Some(required) = entry.get("required") {
                        if !required.is_boolean() {
                            add(
                                &mut *out,
                                vec![
                                    "mcpServers".into(),
                                    index_text.clone(),
                                    "required".into(),
                                ],
                                "required must be a boolean",
                            );
                        }
                    }
                    if entry
                        .get("binding")
                        .and_then(Value::as_str)
                        .map_or(true, str::is_empty)
                    {
                        add(
                            &mut *out,
                            vec![
                                "mcpServers".into(),
                                index_text.clone(),
                                "binding".into(),
                            ],
                            "MCP server binding is required",
                        );
                    }
                    if let Some(capabilities) = entry.get("capabilities") {
                        match capabilities.as_array() {
                            None => add(
                                &mut *out,
                                vec![
                                    "mcpServers".into(),
                                    index_text.clone(),
                                    "capabilities".into(),
                                ],
                                "capabilities must be an array",
                            ),
                            Some(capabilities) => {
                                let mut seen = HashSet::new();
                                for (cap_index, capability) in capabilities.iter().enumerate() {
                                    let value = capability.as_str();
                                    if !matches!(
                                        value,
                                        Some("tools.list" | "tools.call" | "tools.read")
                                    ) {
                                        add(
                                            &mut *out,
                                            vec![
                                                "mcpServers".into(),
                                                index_text.clone(),
                                                "capabilities".into(),
                                                cap_index.to_string(),
                                            ],
                                            "unsupported MCP capability",
                                        );
                                    } else if let Some(value) = value {
                                        if !seen.insert(value.to_string()) {
                                            add(
                                                &mut *out,
                                                vec![
                                                    "mcpServers".into(),
                                                    index_text.clone(),
                                                    "capabilities".into(),
                                                    cap_index.to_string(),
                                                ],
                                                "duplicate MCP capability",
                                            );
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

pub(super) fn extensions_schema_diagnostics(root: &Map<String, Value>, out: &mut Vec<Diagnostic>) {
    let add = |out: &mut Vec<Diagnostic>, path: Vec<String>, message: &str| {
        out.push(diag("schema", "CONFIG_SCHEMA_INVALID", path, message));
    };
    let (_, _, _, extension_id) = regexes();
    if let Some(extensions) = root.get("extensions") {
        match extensions.as_array() {
            None => add(
                &mut *out,
                vec!["extensions".into()],
                "extensions must be an array",
            ),
            Some(extensions) => {
                for (index, item) in extensions.iter().enumerate() {
                    let entry = match item.as_object() {
                        Some(entry) => entry,
                        None => {
                            add(
                                &mut *out,
                                vec!["extensions".into(), index.to_string()],
                                "extension entry must be an object",
                            );
                            continue;
                        }
                    };
                    let index_text = index.to_string();
                    unknown(
                        entry,
                        &["id", "required", "config"],
                        &["extensions", index_text.as_str()],
                        &mut *out,
                    );
                    let valid = entry
                        .get("id")
                        .and_then(Value::as_str)
                        .map(|value| extension_id.is_match(value))
                        .unwrap_or(false);
                    if !valid {
                        add(
                            &mut *out,
                            vec!["extensions".into(), index.to_string(), "id".into()],
                            "extension id must be a versioned stable identifier",
                        );
                    }
                    if let Some(required) = entry.get("required") {
                        if !required.is_boolean() {
                            add(
                                &mut *out,
                                vec![
                                    "extensions".into(),
                                    index.to_string(),
                                    "required".into(),
                                ],
                                "required must be a boolean",
                            );
                        }
                    }
                    if let Some(config) = entry.get("config") {
                        if !config.is_object() {
                            add(
                                &mut *out,
                                vec![
                                    "extensions".into(),
                                    index.to_string(),
                                    "config".into(),
                                ],
                                "extension config must be a JSON object",
                            );
                        }
                    }
                }
            }
        }
    }
}
