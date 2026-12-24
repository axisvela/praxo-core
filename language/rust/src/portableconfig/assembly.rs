use std::sync::Arc;

use serde_json::{Map, Value};

use crate::agent::{Agent, AgentOptions, ToolScope, ToolScopeMode};
use crate::errors::Result as PraxoResult;
use crate::model::Model;
use crate::policy::Hook;
use crate::tool::{Registry, Tool};

use super::diagnostics::{diag, Diagnostic};
use super::validate;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ModelHints {
    pub base_url: Option<String>,
    pub credential_env: Option<String>,
    pub timeout_ms: Option<i64>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ExtensionPlan {
    pub id: String,
    pub version: String,
    pub digest: String,
    pub permissions: Vec<String>,
}

pub trait ExtensionInstaller {
    fn plan(&self, id: &str, config: &Value) -> PraxoResult<ExtensionPlan>;
    fn install(&self, plan: &ExtensionPlan) -> PraxoResult<()>;
    fn activate(&self, plan: &ExtensionPlan) -> PraxoResult<()>;
    /// Optional failure cleanup after a later extension fails.
    fn cleanup(&self, _plan: &ExtensionPlan) -> PraxoResult<()> {
        Ok(())
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MCPServerBinding {
    pub id: String,
    pub binding: String,
    pub capabilities: Vec<String>,
}

pub trait Bindings {
    fn model(&self, adapter: &str, name: &str) -> PraxoResult<Arc<dyn Model>>;
    fn model_with_hints(
        &self,
        adapter: &str,
        name: &str,
        _hints: &ModelHints,
    ) -> PraxoResult<Arc<dyn Model>> {
        self.model(adapter, name)
    }
    fn tool(&self, name: &str, binding: &str) -> PraxoResult<Arc<dyn Tool>>;
    fn policy(&self, binding: &str) -> PraxoResult<Option<Arc<dyn Hook>>>;
    fn supports_capability(&self, id: &str) -> bool;
    fn supports_extension(&self, _id: &str) -> bool {
        false
    }
    fn extension(&self, _id: &str, _config: &Value) -> PraxoResult<()> {
        Ok(())
    }
    fn extension_installer(&self) -> Option<&dyn ExtensionInstaller> {
        None
    }
    fn mcp_server(&self, _id: &str, _binding: &str) -> PraxoResult<Option<MCPServerBinding>> {
        Ok(None)
    }
}

#[derive(Debug, Default)]
pub struct AssemblyReport {
    pub extensions: Vec<String>,
    pub skipped_extensions: Vec<String>,
    pub mcp_servers: Vec<String>,
    pub skipped_mcp_servers: Vec<String>,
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

pub fn load_with_report<B: Bindings>(
    data: &[u8],
    bindings: &B,
    allow_no_policy: bool,
    max_steps_ceiling: Option<usize>,
) -> std::result::Result<(Agent, AssemblyReport), Vec<Diagnostic>> {
    let document = validate(data, allow_no_policy)?;
    if document.get("contractVersion").and_then(Value::as_str) != Some(super::SUPPORTED_CONTRACT) {
        return Err(vec![diag(
            "semantics",
            "CONFIG_CONTRACT_UNSUPPORTED",
            vec!["contractVersion".into()],
            "execution contract is not supported by this implementation",
        )]);
    }
    let root = document.as_object().cloned().unwrap_or_default();
    let agent_spec = root
        .get("agent")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let mut report = AssemblyReport::default();

    if let Some(servers) = root.get("mcpServers").and_then(Value::as_array) {
        for (index, item) in servers.iter().enumerate() {
            let spec = match item.as_object() {
                Some(spec) => spec,
                None => continue,
            };
            let id = spec.get("id").and_then(Value::as_str).unwrap_or_default();
            let binding = spec.get("binding").and_then(Value::as_str).unwrap_or_default();
            let required = spec.get("required").and_then(Value::as_bool).unwrap_or(true);
            let instance = bindings.mcp_server(id, binding).ok().flatten();
            let matched = instance.as_ref().map_or(false, |instance| {
                instance.id == id && instance.binding == binding
            });
            if !matched {
                if required {
                    return Err(vec![diag(
                        "binding",
                        "CONFIG_BINDING_UNRESOLVED",
                        vec!["mcpServers".into(), index.to_string()],
                        "MCP server binding is not supplied by the host",
                    )]);
                }
                report.skipped_mcp_servers.push(id.to_string());
                continue;
            }
            let instance = instance.expect("matched MCP binding");
            let missing_capability = spec
                .get("capabilities")
                .and_then(Value::as_array)
                .map(|capabilities| {
                    capabilities.iter().filter_map(Value::as_str).find(|capability| {
                        !instance.capabilities.iter().any(|item| item == capability)
                    })
                })
                .flatten();
            if missing_capability.is_some() {
                if required {
                    return Err(vec![diag(
                        "binding",
                        "CONFIG_BINDING_UNRESOLVED",
                        vec![
                            "mcpServers".into(),
                            index.to_string(),
                            "capabilities".into(),
                        ],
                        "MCP server capability is not supplied by the host",
                    )]);
                }
                report.skipped_mcp_servers.push(id.to_string());
                continue;
            }
            report.mcp_servers.push(id.to_string());
        }
    }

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
    let mut resolved_extensions: Vec<(String, Value)> = Vec::new();
    let mut extension_plans: Vec<ExtensionPlan> = Vec::new();
    if let Some(extensions) = root.get("extensions").and_then(Value::as_array) {
        for extension in extensions {
            let spec = match extension.as_object() {
                Some(spec) => spec,
                None => continue,
            };
            let id = spec.get("id").and_then(Value::as_str).unwrap_or_default();
            let required = spec.get("required").and_then(Value::as_bool).unwrap_or(true);
            let config = spec.get("config").cloned().unwrap_or(Value::Object(Map::new()));
            if let Some(installer) = bindings.extension_installer() {
                let plan = match installer.plan(id, &config) {
                    Ok(plan) => plan,
                    Err(_) => {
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
                };
                if plan.id != id {
                    return Err(vec![diag(
                        "semantics",
                        "CONFIG_EXTENSION_UNRESOLVED",
                        vec!["extensions".into()],
                        "extension plan does not match the declared identifier",
                    )]);
                }
                extension_plans.push(plan);
                resolved_extensions.push((id.to_string(), config));
                continue;
            }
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
            resolved_extensions.push((id.to_string(), config));
        }
    }

    let model_spec = agent_spec.get("model").and_then(Value::as_object);
    let credentials = model_spec
        .and_then(|spec| spec.get("credentials"))
        .and_then(Value::as_object);
    let hints = ModelHints {
        base_url: model_spec
            .and_then(|spec| spec.get("baseUrl"))
            .and_then(Value::as_str)
            .map(str::to_string),
        credential_env: credentials
            .and_then(|spec| spec.get("apiKeyEnv"))
            .and_then(Value::as_str)
            .map(str::to_string),
        timeout_ms: model_spec
            .and_then(|spec| spec.get("timeoutMs"))
            .and_then(Value::as_i64),
    };
    let model = bindings
        .model_with_hints(
            model_spec.and_then(|spec| spec.get("adapter")).and_then(Value::as_str).unwrap_or_default(),
            model_spec.and_then(|spec| spec.get("model")).and_then(Value::as_str).unwrap_or_default(),
            &hints,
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
    let mut activated: Vec<ExtensionPlan> = Vec::new();
    for (index, (id, config)) in resolved_extensions.iter().enumerate() {
        if let Some(installer) = bindings.extension_installer() {
            let plan = &extension_plans[index];
            if installer.install(plan).is_err() {
                cleanup_extensions(installer, &activated);
                return Err(vec![diag(
                    "semantics",
                    "CONFIG_EXTENSION_UNRESOLVED",
                    vec!["extensions".into()],
                    "extension installation or activation failed",
                )]);
            }
            if installer.activate(plan).is_err() {
                activated.push(plan.clone());
                cleanup_extensions(installer, &activated);
                return Err(vec![diag(
                    "semantics",
                    "CONFIG_EXTENSION_UNRESOLVED",
                    vec!["extensions".into()],
                    "extension installation or activation failed",
                )]);
            }
            activated.push(plan.clone());
        } else if bindings.extension(id, config).is_err() {
            return Err(vec![diag(
                "semantics",
                "CONFIG_EXTENSION_UNRESOLVED",
                vec!["extensions".into()],
                "extension binding is not supplied by the host",
            )]);
        }
        report.extensions.push(id.clone());
    }
    Ok((agent, report))
}

fn cleanup_extensions(installer: &dyn ExtensionInstaller, plans: &[ExtensionPlan]) {
    for plan in plans.iter().rev() {
        let _ = installer.cleanup(plan);
    }
}

pub fn load<B: Bindings>(
    data: &[u8],
    bindings: &B,
    allow_no_policy: bool,
    max_steps_ceiling: Option<usize>,
) -> std::result::Result<Agent, Vec<Diagnostic>> {
    load_with_report(data, bindings, allow_no_policy, max_steps_ceiling).map(|(agent, _)| agent)
}
