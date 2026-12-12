use std::collections::HashSet;
use std::sync::Arc;

use regex::Regex;
use serde_json::{Map, Value};

use crate::agent::{Agent, AgentOptions, ToolScope, ToolScopeMode};
use crate::errors::Result as PraxoResult;
use crate::model::Model;
use crate::policy::Hook;
use crate::tool::{Registry, Tool};

const API_VERSION: &str = "praxo.config/v1";
const MAX_PORTABLE_INT: i64 = 2147483647;

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Diagnostic {
    pub stage: String,
    pub code: String,
    pub path: Vec<String>,
    pub message: String,
}

fn diag(stage: &str, code: &str, path: Vec<String>, message: &str) -> Diagnostic {
    Diagnostic {
        stage: stage.to_string(),
        code: code.to_string(),
        path,
        message: message.to_string(),
    }
}

pub(crate) trait Bindings {
    fn model(&self, adapter: &str, name: &str) -> PraxoResult<Arc<dyn Model>>;
    fn tool(&self, name: &str, binding: &str) -> PraxoResult<Arc<dyn Tool>>;
    fn policy(&self, binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>>;
    fn supports_capability(&self, id: &str) -> bool;
    fn supports_extension(&self, _id: &str) -> bool {
        false
    }
    fn extension(&self, _id: &str, _config: &Value) -> PraxoResult<()> {
        Ok(())
    }
}

#[derive(Debug, Default)]
pub(crate) struct AssemblyReport {
    pub extensions: Vec<String>,
    pub skipped_extensions: Vec<String>,
}

fn regexes() -> (Regex, Regex, Regex, Regex) {
    (
        Regex::new(r"^[0-9]+\.[0-9]+\.[0-9]+$").unwrap(),
        Regex::new(r"^[A-Za-z_][A-Za-z0-9_]*$").unwrap(),
        Regex::new(r"^[a-z0-9][a-z0-9.-]*$").unwrap(),
        Regex::new(r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$").unwrap(),
    )
}

fn has_duplicate_keys(text: &str) -> bool {
    struct Context {
        object: bool,
        keys: HashSet<String>,
        expect_key: bool,
    }
    let bytes = text.as_bytes();
    let mut stack: Vec<Context> = Vec::new();
    let mut index = 0;
    while index < bytes.len() {
        match bytes[index] {
            b'"' => {
                let start = index;
                let mut end = index + 1;
                while end < bytes.len() {
                    if bytes[end] == b'\\' {
                        end += 2;
                        continue;
                    }
                    if bytes[end] == b'"' {
                        break;
                    }
                    end += 1;
                }
                if end >= bytes.len() {
                    return false;
                }
                let decoded: String = match serde_json::from_str(&text[start..=end]) {
                    Ok(value) => value,
                    Err(_) => return false,
                };
                index = end + 1;
                if let Some(top) = stack.last_mut() {
                    if top.object && top.expect_key {
                        let mut next = index;
                        while next < bytes.len() && bytes[next].is_ascii_whitespace() {
                            next += 1;
                        }
                        if next < bytes.len() && bytes[next] == b':' {
                            if !top.keys.insert(decoded) {
                                return true;
                            }
                            top.expect_key = false;
                        }
                    }
                }
                continue;
            }
            b'{' => stack.push(Context {
                object: true,
                keys: HashSet::new(),
                expect_key: true,
            }),
            b'[' => stack.push(Context {
                object: false,
                keys: HashSet::new(),
                expect_key: false,
            }),
            b'}' | b']' => {
                stack.pop();
            }
            b',' => {
                if let Some(top) = stack.last_mut() {
                    if top.object {
                        top.expect_key = true;
                    }
                }
            }
            _ => {}
        }
        index += 1;
    }
    false
}

fn parse_document(data: &[u8]) -> std::result::Result<Value, Diagnostic> {
    let text = std::str::from_utf8(data).map_err(|_| {
        diag(
            "parse",
            "CONFIG_JSON_INVALID_UTF8",
            Vec::new(),
            "input is not valid UTF-8",
        )
    })?;
    if has_duplicate_keys(text) {
        return Err(diag(
            "parse",
            "CONFIG_JSON_DUPLICATE_KEY",
            Vec::new(),
            "duplicate JSON object key",
        ));
    }
    let value: Value = serde_json::from_str(text).map_err(|error| {
        let trailing = error.to_string().contains("trailing characters");
        diag(
            "parse",
            if trailing {
                "CONFIG_JSON_TRAILING"
            } else {
                "CONFIG_JSON_INVALID"
            },
            Vec::new(),
            "configuration is not valid JSON",
        )
    })?;
    if !value.is_object() {
        return Err(diag(
            "parse",
            "CONFIG_JSON_NOT_OBJECT",
            Vec::new(),
            "configuration must be a JSON object",
        ));
    }
    Ok(value)
}

fn has_null(value: &Value) -> bool {
    match value {
        Value::Null => true,
        Value::Array(items) => items.iter().any(has_null),
        Value::Object(map) => map.values().any(has_null),
        _ => false,
    }
}

fn binding_safe(value: &str) -> bool {
    !value.is_empty()
        && !value.starts_with('.')
        && !value.contains("://")
        && !value.contains('/')
        && !value.contains('\\')
        && !value.contains(' ')
        && !value.contains('\t')
        && !value.contains('\n')
}

fn unknown(map: &Map<String, Value>, allowed: &[&str], path: &[&str], out: &mut Vec<Diagnostic>) {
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

fn schema_diagnostics(document: &Value) -> Vec<Diagnostic> {
    let (semver, env_name, requirement, extension_id) = regexes();
    let mut out = Vec::new();
    let add = |out: &mut Vec<Diagnostic>, path: Vec<String>, message: &str| {
        out.push(diag("schema", "CONFIG_SCHEMA_INVALID", path, message));
    };
    let root = match document.as_object() {
        Some(root) => root,
        None => return out,
    };
    unknown(root, &["apiVersion", "contractVersion", "agent", "extensions"], &[], &mut out);
    if has_null(document) {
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
    if let Some(tools) = agent.get("tools") {
        match tools.as_array() {
            None => add(&mut out, vec!["agent".into(), "tools".into()], "tools must be an array"),
            Some(tools) => {
                for (index, item) in tools.iter().enumerate() {
                    let entry = match item.as_object() {
                        Some(entry) => entry,
                        None => {
                            add(
                                &mut out,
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
                        &mut out,
                    );
                    if entry
                        .get("name")
                        .and_then(Value::as_str)
                        .map_or(true, str::is_empty)
                    {
                        add(
                            &mut out,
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
                            &mut out,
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
                &mut out,
                vec!["agent".into(), "limits".into()],
                "limits must be an object",
            ),
            Some(limits) => {
                unknown(limits, &["maxSteps"], &["agent", "limits"], &mut out);
                if let Some(max_steps) = limits.get("maxSteps") {
                    let valid = max_steps
                        .as_i64()
                        .map(|value| (1..=MAX_PORTABLE_INT).contains(&value))
                        .unwrap_or(false);
                    if !valid {
                        add(
                            &mut out,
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
                &mut out,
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
                            &mut out,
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
                            &mut out,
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
    if let Some(extensions) = root.get("extensions") {
        match extensions.as_array() {
            None => add(
                &mut out,
                vec!["extensions".into()],
                "extensions must be an array",
            ),
            Some(extensions) => {
                for (index, item) in extensions.iter().enumerate() {
                    let entry = match item.as_object() {
                        Some(entry) => entry,
                        None => {
                            add(
                                &mut out,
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
                        &mut out,
                    );
                    let valid = entry
                        .get("id")
                        .and_then(Value::as_str)
                        .map(|value| extension_id.is_match(value))
                        .unwrap_or(false);
                    if !valid {
                        add(
                            &mut out,
                            vec!["extensions".into(), index.to_string(), "id".into()],
                            "extension id must be a versioned stable identifier",
                        );
                    }
                    if let Some(required) = entry.get("required") {
                        if !required.is_boolean() {
                            add(
                                &mut out,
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
                                &mut out,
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
    out
}

fn semantic_diagnostics(document: &Value, allow_no_policy: bool) -> Vec<Diagnostic> {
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
    out
}

pub(crate) fn validate(
    data: &[u8],
    allow_no_policy: bool,
) -> std::result::Result<Value, Vec<Diagnostic>> {
    let document = match parse_document(data) {
        Ok(document) => document,
        Err(diagnostic) => return Err(vec![diagnostic]),
    };
    let mut diagnostics = schema_diagnostics(&document);
    diagnostics.extend(semantic_diagnostics(&document, allow_no_policy));
    diagnostics.sort_by(|left, right| {
        let stage = |value: &str| match value {
            "parse" => 0,
            "schema" => 1,
            "semantics" => 2,
            "binding" => 3,
            _ => 4,
        };
        stage(&left.stage)
            .cmp(&stage(&right.stage))
            .then_with(|| left.path.join(".").cmp(&right.path.join(".")))
            .then_with(|| left.code.cmp(&right.code))
    });
    if diagnostics.is_empty() {
        Ok(document)
    } else {
        Err(diagnostics)
    }
}

fn tool_scope(governance: &Map<String, Value>) -> ToolScope {
    let scope = governance.get("toolScope").and_then(Value::as_object);
    match scope.and_then(|scope| scope.get("mode")).and_then(Value::as_str) {
        Some("none") => ToolScope {
            mode: ToolScopeMode::None,
            names: Vec::new(),
        },
        Some("named") => ToolScope {
            mode: ToolScopeMode::Named,
            names: scope
                .and_then(|scope| scope.get("names"))
                .and_then(Value::as_array)
                .map(|names| {
                    names
                        .iter()
                        .filter_map(Value::as_str)
                        .map(str::to_string)
                        .collect()
                })
                .unwrap_or_default(),
        },
        _ => ToolScope {
            mode: ToolScopeMode::AllRegistered,
            names: Vec::new(),
        },
    }
}

pub(crate) fn load_with_report<B: Bindings>(
    data: &[u8],
    bindings: &B,
    allow_no_policy: bool,
    max_steps_ceiling: Option<usize>,
) -> std::result::Result<(Agent, AssemblyReport), Vec<Diagnostic>> {
    let document = validate(data, allow_no_policy)?;
    let root = document.as_object().cloned().unwrap_or_default();
    let agent_spec = root
        .get("agent")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let mut report = AssemblyReport::default();

    if let Some(requirements) = agent_spec.get("requirements").and_then(Value::as_array) {
        for requirement in requirements.iter().filter_map(Value::as_str) {
            if !bindings.supports_capability(requirement) {
                return Err(vec![diag(
                    "semantics",
                    "CONFIG_CAPABILITY_UNSUPPORTED",
                    vec!["agent".into(), "requirements".into()],
                    "mandatory capability is not supported by the selected implementation",
                )]);
            }
        }
    }
    if let Some(extensions) = root.get("extensions").and_then(Value::as_array) {
        for extension in extensions {
            let spec = match extension.as_object() {
                Some(spec) => spec,
                None => continue,
            };
            let id = spec.get("id").and_then(Value::as_str).unwrap_or_default();
            let required = spec.get("required").and_then(Value::as_bool).unwrap_or(true);
            if !bindings.supports_extension(id) {
                if required {
                    return Err(vec![diag(
                        "semantics",
                        "CONFIG_EXTENSION_UNSUPPORTED",
                        vec!["extensions".into()],
                        "required extension is not supported by the selected implementation",
                    )]);
                }
                report.skipped_extensions.push(id.to_string());
                continue;
            }
            let config = spec.get("config").cloned().unwrap_or(Value::Object(Map::new()));
            if bindings.extension(id, &config).is_err() {
                return Err(vec![diag(
                    "semantics",
                    "CONFIG_EXTENSION_UNRESOLVED",
                    vec!["extensions".into()],
                    "extension binding is not supplied by the host",
                )]);
            }
            report.extensions.push(id.to_string());
        }
    }

    let model_spec = agent_spec.get("model").and_then(Value::as_object);
    let model = bindings
        .model(
            model_spec.and_then(|spec| spec.get("adapter")).and_then(Value::as_str).unwrap_or_default(),
            model_spec.and_then(|spec| spec.get("model")).and_then(Value::as_str).unwrap_or_default(),
        )
        .map_err(|_| {
            vec![diag(
                "semantics",
                "CONFIG_BINDING_UNRESOLVED",
                vec!["agent".into(), "model".into()],
                "model binding is not supplied by the host",
            )]
        })?;
    let mut registry = Registry::new();
    if let Some(tools) = agent_spec.get("tools").and_then(Value::as_array) {
        for item in tools {
            let entry = match item.as_object() {
                Some(entry) => entry,
                None => continue,
            };
            let name = entry.get("name").and_then(Value::as_str).unwrap_or_default();
            let binding = entry.get("binding").and_then(Value::as_str).unwrap_or_default();
            let tool = bindings.tool(name, binding).map_err(|_| {
                vec![diag(
                    "semantics",
                    "CONFIG_BINDING_UNRESOLVED",
                    vec!["agent".into(), "tools".into()],
                    "declared tool binding is not supplied by the host",
                )]
            })?;
            if tool.name() != name {
                return Err(vec![diag(
                    "semantics",
                    "CONFIG_BINDING_UNRESOLVED",
                    vec!["agent".into(), "tools".into()],
                    "declared tool binding is not supplied by the host",
                )]);
            }
            registry.register(tool);
        }
    }
    let governance = agent_spec
        .get("governance")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let policy_spec = governance.get("policy").and_then(Value::as_object);
    let policy = if policy_spec.and_then(|spec| spec.get("mode")).and_then(Value::as_str) == Some("required")
    {
        let hook = bindings
            .policy(
                policy_spec
                    .and_then(|spec| spec.get("binding"))
                    .and_then(Value::as_str)
                    .unwrap_or_default(),
            )
            .map_err(|_| {
                vec![diag(
                    "semantics",
                    "CONFIG_BINDING_UNRESOLVED",
                    vec!["agent".into(), "governance".into(), "policy".into()],
                    "policy binding is not supplied by the host",
                )]
            })?;
        if hook.is_none() {
            return Err(vec![diag(
                "semantics",
                "CONFIG_BINDING_UNRESOLVED",
                vec!["agent".into(), "governance".into(), "policy".into()],
                "policy binding is not supplied by the host",
            )]);
        }
        hook
    } else {
        None
    };

    let mut options = AgentOptions::new(model);
    options.tools = Some(Arc::new(registry));
    options.policy = policy;
    options.scope = Some(tool_scope(&governance));
    options.allow_no_policy = policy_spec
        .and_then(|spec| spec.get("mode"))
        .and_then(Value::as_str)
        == Some("none");
    let effective_max_steps = agent_spec
        .get("limits")
        .and_then(Value::as_object)
        .and_then(|limits| limits.get("maxSteps"))
        .and_then(Value::as_i64)
        .unwrap_or(8);
    if let Some(ceiling) = max_steps_ceiling {
        if effective_max_steps as usize > ceiling {
            return Err(vec![diag(
                "semantics",
                "CONFIG_LIMIT_EXCEEDS_CEILING",
                vec!["agent".into(), "limits".into(), "maxSteps".into()],
                "maxSteps exceeds the host ceiling",
            )]);
        }
    }
    options.max_steps = effective_max_steps as usize;
    let agent = Agent::new(options).map_err(|_| {
        vec![diag(
            "semantics",
            "CONFIG_ASSEMBLY_FAILED",
            vec!["agent".into()],
            "governed assembly rejected the resolved configuration",
        )]
    })?;
    Ok((agent, report))
}

pub(crate) fn load<B: Bindings>(
    data: &[u8],
    bindings: &B,
    allow_no_policy: bool,
    max_steps_ceiling: Option<usize>,
) -> std::result::Result<Agent, Vec<Diagnostic>> {
    load_with_report(data, bindings, allow_no_policy, max_steps_ceiling).map(|(agent, _)| agent)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::{HashMap, VecDeque};
    use std::path::PathBuf;
    use std::sync::Mutex;

    use crate::errors::PraxoError;
    use crate::model::{Message, Request, Response, ToolCall};

    fn proposal_root() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../spec/proposals/portable-config")
    }

    fn read(name: &str) -> Vec<u8> {
        std::fs::read(proposal_root().join(name)).expect("fixture")
    }

    fn codes(diagnostics: &[Diagnostic]) -> HashSet<String> {
        diagnostics
            .iter()
            .map(|item| format!("{}/{}", item.stage, item.code))
            .collect()
    }

    struct ScriptModel {
        responses: Mutex<VecDeque<Response>>,
    }

    impl ScriptModel {
        fn new(responses: Vec<Response>) -> Self {
            Self {
                responses: Mutex::new(responses.into()),
            }
        }
    }

    impl Model for ScriptModel {
        fn generate(&self, _request: &Request) -> PraxoResult<Response> {
            self.responses
                .lock()
                .unwrap()
                .pop_front()
                .ok_or_else(|| PraxoError::new("TEST", "no scripted response"))
        }
    }

    struct RecordingTool {
        name: String,
        description: String,
        calls: Arc<Mutex<usize>>,
    }

    impl Tool for RecordingTool {
        fn name(&self) -> &str {
            &self.name
        }

        fn description(&self) -> &str {
            &self.description
        }

        fn invoke(&self, _args: &Map<String, Value>) -> PraxoResult<Value> {
            *self.calls.lock().unwrap() += 1;
            Ok(Value::Object(Map::new()))
        }
    }

    struct AllowPolicy;
    struct DenyToolPolicy;

    impl Hook for AllowPolicy {
        fn authorize(&self, _action: &crate::policy::Action) -> PraxoResult<crate::policy::Decision> {
            Ok(crate::policy::Decision::allow("ok"))
        }
    }

    impl Hook for DenyToolPolicy {
        fn authorize(&self, action: &crate::policy::Action) -> PraxoResult<crate::policy::Decision> {
            if action.kind == "tool.invoke" {
                Ok(crate::policy::Decision::deny("tool denied"))
            } else {
                Ok(crate::policy::Decision::allow("ok"))
            }
        }
    }

    struct TestBindings {
        model: Arc<dyn Model>,
        tools: HashMap<String, Arc<dyn Tool>>,
        policy: Option<Arc<dyn Hook>>,
        capabilities: HashSet<String>,
        extensions: HashSet<String>,
    }

    impl Bindings for TestBindings {
        fn model(&self, _adapter: &str, _name: &str) -> PraxoResult<Arc<dyn Model>> {
            Ok(self.model.clone())
        }

        fn tool(&self, name: &str, _binding: &str) -> PraxoResult<Arc<dyn Tool>> {
            self.tools
                .get(name)
                .cloned()
                .ok_or_else(|| PraxoError::new("TEST", "unknown tool"))
        }

        fn policy(&self, _binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>> {
            Ok(self.policy.clone())
        }

        fn supports_capability(&self, id: &str) -> bool {
            self.capabilities.contains(id)
        }

        fn supports_extension(&self, id: &str) -> bool {
            self.extensions.contains(id)
        }
    }

    fn content(text: &str) -> Response {
        Response {
            message: Message::assistant(text, Vec::new()),
            usage: Default::default(),
            finish_reason: None,
        }
    }

    fn tool_call(name: &str) -> Response {
        Response {
            message: Message::assistant(
                "",
                vec![ToolCall {
                    id: "c1".into(),
                    name: name.into(),
                    arguments: Map::new(),
                }],
            ),
            usage: Default::default(),
            finish_reason: None,
        }
    }

    fn bindings(
        responses: Vec<Response>,
        tools: HashMap<String, Arc<dyn Tool>>,
        policy: Arc<dyn Hook>,
        capabilities: &[&str],
        extensions: &[&str],
    ) -> TestBindings {
        TestBindings {
            model: Arc::new(ScriptModel::new(responses)),
            tools,
            policy: Some(policy),
            capabilities: capabilities.iter().map(|item| item.to_string()).collect(),
            extensions: extensions.iter().map(|item| item.to_string()).collect(),
        }
    }

    #[test]
    fn validator_matches_shared_manifest() {
        let manifest: Value =
            serde_json::from_slice(&read("fixtures/manifest.json")).expect("manifest");
        for case in manifest["cases"].as_array().expect("cases") {
            let file = case["file"].as_str().expect("file");
            let valid = case["valid"].as_bool().expect("valid");
            let allow = case["hostAllowNoPolicy"].as_bool().unwrap_or(false);
            let result = validate(&read(file), allow);
            assert_eq!(result.is_ok(), valid, "{file}: {result:?}");
            if let Err(diagnostics) = result {
                let found = codes(&diagnostics);
                for expected in case["expect"].as_array().into_iter().flatten() {
                    let key = format!(
                        "{}/{}",
                        expected["stage"].as_str().unwrap(),
                        expected["code"].as_str().unwrap()
                    );
                    assert!(found.contains(&key), "{file}: {diagnostics:?}");
                }
            }
        }
    }

    #[test]
    fn load_executes_declared_tool_once() {
        let calls = Arc::new(Mutex::new(0));
        let tool = Arc::new(RecordingTool {
            name: "catalog.lookup".into(),
            description: "catalog.lookup".into(),
            calls: calls.clone(),
        });
        let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
        tools.insert("catalog.lookup".into(), tool);
        let bindings = bindings(
            vec![tool_call("catalog.lookup"), content("done")],
            tools,
            Arc::new(AllowPolicy),
            &["final-tool-reauthorization"],
            &[],
        );
        let agent = load(
            &read("example.catalog-read.json"),
            &bindings,
            false,
            None,
        )
        .expect("load");
        let result = agent.run(&crate::agent::Session::new("s"), "go").expect("run");
        assert_eq!(result.output, "done");
        assert_eq!(*calls.lock().unwrap(), 1);
    }

    #[test]
    fn default_max_steps_respects_host_ceiling() {
        let calls = Arc::new(Mutex::new(0));
        let tool = Arc::new(RecordingTool {
            name: "catalog.lookup".into(),
            description: "catalog.lookup".into(),
            calls: calls.clone(),
        });
        let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
        tools.insert("catalog.lookup".into(), tool);
        let bindings = bindings(
            vec![content("done")],
            tools,
            Arc::new(AllowPolicy),
            &["final-tool-reauthorization"],
            &[],
        );
        let mut config: Value =
            serde_json::from_slice(&read("example.catalog-read.json")).expect("config");
        config["agent"]
            .as_object_mut()
            .expect("agent")
            .remove("limits");
        let encoded = serde_json::to_vec(&config).expect("encode");
        let diagnostics = match load(&encoded, &bindings, false, Some(4)) {
            Ok(_) => panic!("expected the effective maxSteps ceiling"),
            Err(diagnostics) => diagnostics,
        };
        assert!(codes(&diagnostics).contains("semantics/CONFIG_LIMIT_EXCEEDS_CEILING"));
    }

    #[test]
    fn policy_denial_has_zero_effects() {
        let calls = Arc::new(Mutex::new(0));
        let tool = Arc::new(RecordingTool {
            name: "catalog.lookup".into(),
            description: "catalog.lookup".into(),
            calls: calls.clone(),
        });
        let mut tools: HashMap<String, Arc<dyn Tool>> = HashMap::new();
        tools.insert("catalog.lookup".into(), tool);
        let bindings = bindings(
            vec![tool_call("catalog.lookup"), content("done")],
            tools,
            Arc::new(DenyToolPolicy),
            &["final-tool-reauthorization"],
            &[],
        );
        let agent = load(
            &read("example.catalog-read.json"),
            &bindings,
            false,
            None,
        )
        .expect("load");
        assert!(agent.run(&crate::agent::Session::new("s"), "go").is_err());
        assert_eq!(*calls.lock().unwrap(), 0);
    }

    #[test]
    fn required_extension_rejects_without_binding() {
        let bindings = bindings(
            vec![content("done")],
            HashMap::new(),
            Arc::new(AllowPolicy),
            &[],
            &[],
        );
        let error = match load(&read("valid/with-extensions.json"), &bindings, false, None) {
            Ok(_) => panic!("expected unsupported extension"),
            Err(error) => error,
        };
        assert!(codes(&error).contains("semantics/CONFIG_EXTENSION_UNSUPPORTED"));
    }

    #[test]
    fn optional_extension_is_skipped() {
        let bindings = bindings(
            vec![content("done")],
            HashMap::new(),
            Arc::new(AllowPolicy),
            &[],
            &["middleware.pii-redaction.v1"],
        );
        let (_, report) = load_with_report(&read("valid/with-extensions.json"), &bindings, false, None)
            .expect("load");
        assert_eq!(report.extensions, vec!["middleware.pii-redaction.v1"]);
        assert_eq!(report.skipped_extensions, vec!["memory.vector.v1"]);
    }

    #[test]
    fn required_extension_resolves() {
        let bindings = bindings(
            vec![content("done")],
            HashMap::new(),
            Arc::new(AllowPolicy),
            &[],
            &["middleware.pii-redaction.v1", "memory.vector.v1"],
        );
        let (_, report) = load_with_report(&read("valid/with-extensions.json"), &bindings, false, None)
            .expect("load");
        assert!(report.skipped_extensions.is_empty());
        assert!(report.extensions.contains(&"memory.vector.v1".to_string()));
    }
}
