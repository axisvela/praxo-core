use std::sync::Arc;

use serde_json::{Map, Value};

use crate::agent::{Agent, AgentOptions, CancellationToken, ToolScope, ToolScopeMode};
use crate::policy::Hook;
use crate::tool::Registry;

use super::bindings::{
    AssemblyOptions, AssemblyReport, Bindings, CloseAction, ExtensionInstance, ExtensionLifecycle,
    ExtensionPlan,
};
use super::diagnostics::{diag, sort_diagnostics, Diagnostic};
use super::lifecycle::{Lifetime, ResourceLease};
use super::mcp::{open_mcp_transports, resolve_mcp};
use super::parse::load_document;
use super::schema::schema_diagnostics;
use super::semantics::semantic_diagnostics;
use super::{ConfigAssemblyError, CONTRACT_VERSION};

const MAX_PORTABLE_INT: i64 = 2147483647;

pub fn validate(data: &[u8], host_allow_no_policy: bool) -> Vec<Diagnostic> {
    let document = match load_document(data) {
        Ok(document) => document,
        Err(error) => return vec![error],
    };
    let mut diagnostics = schema_diagnostics(&document);
    diagnostics.extend(semantic_diagnostics(&document, host_allow_no_policy));
    sort_diagnostics(&mut diagnostics);
    diagnostics
}

fn rejection(diagnostics: Vec<Diagnostic>) -> ConfigAssemblyError {
    ConfigAssemblyError {
        diagnostics,
        report: AssemblyReport::default(),
    }
}

fn one(code: &str, stage: &str, path: &[&str], message: &str) -> Diagnostic {
    diag(
        stage,
        code,
        path.iter().map(|item| item.to_string()).collect(),
        message,
    )
}

fn tool_scope(governance: &Map<String, Value>, declared: &[String]) -> ToolScope {
    let scope = governance.get("toolScope").and_then(Value::as_object);
    match scope.and_then(|value| value.get("mode")).and_then(Value::as_str) {
        Some("named") => {
            let names = scope
                .and_then(|value| value.get("names"))
                .and_then(Value::as_array)
                .map(|items| {
                    items
                        .iter()
                        .filter_map(Value::as_str)
                        .map(str::to_string)
                        .collect()
                })
                .unwrap_or_default();
            ToolScope {
                mode: ToolScopeMode::Named,
                names,
            }
        }
        Some("all-registered") if !declared.is_empty() => ToolScope {
            mode: ToolScopeMode::Named,
            names: declared.to_vec(),
        },
        _ => ToolScope {
            mode: ToolScopeMode::None,
            names: Vec::new(),
        },
    }
}

fn extension_closer(
    lifecycle: Arc<dyn ExtensionLifecycle>,
    instance: ExtensionInstance,
) -> Arc<CloseAction> {
    Arc::new(move || {
        lifecycle
            .cleanup(&instance)
            .map_err(|error| error.message)
    })
}

fn spawn_extension_work(
    lease: ResourceLease,
    lifecycle: Arc<dyn ExtensionLifecycle>,
    plan: ExtensionPlan,
) {
    std::thread::spawn(move || match lifecycle.install(&plan) {
        Ok(instance) => {
            lease.attach_closer(extension_closer(lifecycle.clone(), instance.clone()));
            match lifecycle.activate(&instance) {
                Ok(()) => lease.finish(true),
                Err(_) => lease.finish(false),
            }
        }
        Err(error) => {
            if let Some(instance) = error.instance {
                lease.attach_closer(extension_closer(lifecycle, instance));
            }
            lease.finish(false);
        }
    });
}

pub fn assemble(
    data: &[u8],
    bindings: &dyn Bindings,
    options: &AssemblyOptions,
) -> std::result::Result<(Agent, AssemblyReport), ConfigAssemblyError> {
    if options.open_timeout.is_zero() || options.cleanup_timeout.is_zero() {
        return Err(rejection(vec![one(
            "CONFIG_BINDING_UNRESOLVED",
            "binding",
            &[],
            "candidate preparation bounds are unavailable",
        )]));
    }
    if options
        .cancellation
        .as_ref()
        .is_some_and(CancellationToken::is_cancelled)
    {
        return Err(rejection(vec![one(
            "CONFIG_BINDING_UNRESOLVED",
            "binding",
            &[],
            "candidate preparation was canceled",
        )]));
    }
    let snapshot = data.to_vec();
    let validation = validate(&snapshot, options.host_allow_no_policy);
    if !validation.is_empty() {
        return Err(rejection(validation));
    }
    let document = load_document(&snapshot).map_err(|error| rejection(vec![error]))?;
    let root = document.as_object().cloned().unwrap_or_default();
    let mut report = AssemblyReport::default();
    report.revision = super::digest::sha256_hex(&snapshot);

    if root.get("contractVersion").and_then(Value::as_str) != Some(CONTRACT_VERSION) {
        return Err(rejection(vec![one(
            "CONFIG_CONTRACT_UNSUPPORTED",
            "semantics",
            &["contractVersion"],
            "execution contract is not supported by this implementation",
        )]));
    }
    let agent_spec = root
        .get("agent")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let effective_max_steps = agent_spec
        .get("limits")
        .and_then(Value::as_object)
        .and_then(|limits| limits.get("maxSteps"))
        .and_then(Value::as_i64)
        .unwrap_or(8);
    if let Some(ceiling) = options.max_steps_ceiling {
        if ceiling < 0 || ceiling > MAX_PORTABLE_INT {
            return Err(rejection(vec![one(
                "CONFIG_HOST_LIMIT_INVALID",
                "semantics",
                &["agent", "limits", "maxSteps"],
                "host ceiling is outside the supported range",
            )]));
        }
        if ceiling > 0 && effective_max_steps > ceiling {
            return Err(rejection(vec![one(
                "CONFIG_LIMIT_EXCEEDS_CEILING",
                "semantics",
                &["agent", "limits", "maxSteps"],
                "maxSteps exceeds the host ceiling",
            )]));
        }
    }

    let lifetime = Lifetime::new(options.cleanup_timeout);
    let planned_mcp = match resolve_mcp(&root, bindings, &mut report) {
        Ok(planned) => planned,
        Err(diagnostics) => return Err(rejection(diagnostics)),
    };
    if let Some(requirements) = agent_spec.get("requirements").and_then(Value::as_array) {
        for requirement in requirements.iter().filter_map(Value::as_str) {
            if !bindings.supports_capability(requirement) {
                return Err(rejection(vec![one(
                    "CONFIG_CAPABILITY_UNSUPPORTED",
                    "semantics",
                    &["agent", "requirements"],
                    "mandatory capability is not supported by the selected implementation",
                )]));
            }
        }
    }

    let mut ext_lifecycle: Option<Arc<dyn ExtensionLifecycle>> = None;
    let mut planned_extensions: Vec<ExtensionPlan> = Vec::new();
    let mut extension_ids: Vec<String> = Vec::new();
    if let Some(extensions) = root.get("extensions").and_then(Value::as_array) {
        for item in extensions {
            let Some(spec) = item.as_object() else {
                continue;
            };
            let id = spec.get("id").and_then(Value::as_str).unwrap_or_default();
            let required = spec
                .get("required")
                .and_then(Value::as_bool)
                .unwrap_or(true);
            let config = spec
                .get("config")
                .cloned()
                .unwrap_or(Value::Object(Map::new()));
            if !bindings.supports_extension(id) {
                if required {
                    return Err(rejection(vec![one(
                        "CONFIG_EXTENSION_UNSUPPORTED",
                        "semantics",
                        &["extensions"],
                        "required extension is not supported by the selected implementation",
                    )]));
                }
                report.skipped_extensions.push(id.to_string());
                continue;
            }
            if ext_lifecycle.is_none() {
                ext_lifecycle = bindings.extension_lifecycle();
            }
            let Some(lifecycle) = ext_lifecycle.clone() else {
                return Err(rejection(vec![one(
                    "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED",
                    "binding",
                    &["extensions"],
                    "candidate extension requires planning, verification and owned cleanup",
                )]));
            };
            match lifecycle.plan(id, &config) {
                Ok(plan) => {
                    if plan.id != id || lifecycle.verify(&plan).is_err() {
                        return Err(rejection(vec![one(
                            "CONFIG_EXTENSION_UNRESOLVED",
                            "binding",
                            &["extensions"],
                            "extension plan or digest verification failed",
                        )]));
                    }
                    planned_extensions.push(plan);
                    extension_ids.push(id.to_string());
                }
                Err(_) => {
                    if required {
                        return Err(rejection(vec![one(
                            "CONFIG_EXTENSION_UNSUPPORTED",
                            "semantics",
                            &["extensions"],
                            "required extension is not supported by the selected implementation",
                        )]));
                    }
                    report.skipped_extensions.push(id.to_string());
                }
            }
        }
    }

    let agent = build_agent(
        &agent_spec,
        bindings,
        options,
        effective_max_steps as usize,
    )?;
    if let Err(primary) = open_mcp_transports(
        &planned_mcp,
        &lifetime,
        options.open_timeout,
        options.cancellation.as_ref(),
    ) {
        let diagnostics = lifetime.fail(&mut report, primary);
        return Err(ConfigAssemblyError {
            diagnostics,
            report,
        });
    }

    for (index, plan) in planned_extensions.iter().enumerate() {
        if options
            .cancellation
            .as_ref()
            .is_some_and(CancellationToken::is_cancelled)
        {
            let primary = one(
                "CONFIG_BINDING_UNRESOLVED",
                "binding",
                &["extensions"],
                "candidate preparation was canceled",
            );
            let diagnostics = lifetime.fail(&mut report, primary);
            return Err(ConfigAssemblyError {
                diagnostics,
                report,
            });
        }
        if let Some(lifecycle) = ext_lifecycle.clone() {
            let lease = lifetime.add_lease(vec!["extensions".to_string()]);
            spawn_extension_work(lease.clone(), lifecycle, plan.clone());
            if lease.wait_finished(options.open_timeout) != Some(true) {
                let primary = one(
                    "CONFIG_EXTENSION_UNRESOLVED",
                    "binding",
                    &["extensions"],
                    "extension installation or activation failed",
                );
                let diagnostics = lifetime.fail(&mut report, primary);
                return Err(ConfigAssemblyError {
                    diagnostics,
                    report,
                });
            }
        }
        report.extensions.push(extension_ids[index].clone());
    }

    lifetime.attach(&mut report);
    Ok((agent, report))
}

fn build_agent(
    agent_spec: &Map<String, Value>,
    bindings: &dyn Bindings,
    options: &AssemblyOptions,
    max_steps: usize,
) -> std::result::Result<Agent, ConfigAssemblyError> {
    let model_spec = agent_spec.get("model").and_then(Value::as_object);
    let credentials = model_spec
        .and_then(|spec| spec.get("credentials"))
        .and_then(Value::as_object);
    let hints = super::bindings::ModelHints {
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
    let adapter = model_spec
        .and_then(|spec| spec.get("adapter"))
        .and_then(Value::as_str)
        .unwrap_or_default();
    let name = model_spec
        .and_then(|spec| spec.get("model"))
        .and_then(Value::as_str)
        .unwrap_or_default();
    let model = bindings
        .model_with_hints(adapter, name, &hints)
        .map_err(|_| {
            rejection(vec![one(
                "CONFIG_BINDING_UNRESOLVED",
                "binding",
                &["agent", "model"],
                "model binding is not supplied by the host",
            )])
        })?;
    let mut registry = Registry::new();
    let mut declared = Vec::new();
    if let Some(tools) = agent_spec.get("tools").and_then(Value::as_array) {
        for item in tools {
            let entry = item.as_object().cloned().unwrap_or_default();
            let tool_name = entry
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or_default();
            let binding = entry
                .get("binding")
                .and_then(Value::as_str)
                .unwrap_or_default();
            let tool = bindings.tool(tool_name, binding).map_err(|_| {
                rejection(vec![one(
                    "CONFIG_BINDING_UNRESOLVED",
                    "binding",
                    &["agent", "tools"],
                    "declared tool binding is not supplied by the host",
                )])
            })?;
            if tool.name() != tool_name {
                return Err(rejection(vec![one(
                    "CONFIG_BINDING_UNRESOLVED",
                    "binding",
                    &["agent", "tools"],
                    "declared tool binding identity mismatch",
                )]));
            }
            declared.push(tool_name.to_string());
            registry.register(tool);
        }
    }
    let governance = agent_spec
        .get("governance")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let policy_spec = governance.get("policy").and_then(Value::as_object);
    let mode = policy_spec
        .and_then(|spec| spec.get("mode"))
        .and_then(Value::as_str);
    let policy: Option<Arc<dyn Hook>> = if mode == Some("required") {
        let policy_binding = policy_spec
            .and_then(|spec| spec.get("binding"))
            .and_then(Value::as_str)
            .unwrap_or_default();
        let hook = bindings.policy(policy_binding).map_err(|_| {
            rejection(vec![one(
                "CONFIG_BINDING_UNRESOLVED",
                "binding",
                &["agent", "governance", "policy"],
                "policy binding is not supplied by the host",
            )])
        })?;
        if hook.is_none() {
            return Err(rejection(vec![one(
                "CONFIG_BINDING_UNRESOLVED",
                "binding",
                &["agent", "governance", "policy"],
                "policy binding is not supplied by the host",
            )]));
        }
        hook
    } else {
        None
    };
    let mut agent_options = AgentOptions::new(model);
    agent_options.tools = Some(Arc::new(registry));
    agent_options.policy = policy;
    agent_options.scope = Some(tool_scope(&governance, &declared));
    agent_options.allow_no_policy = mode == Some("none");
    agent_options.max_steps = max_steps;
    agent_options.cancellation = options.cancellation.clone();
    Agent::new(agent_options).map_err(|_| {
        rejection(vec![one(
            "CONFIG_ASSEMBLY_FAILED",
            "binding",
            &["agent"],
            "governed assembly rejected the resolved configuration",
        )])
    })
}

pub fn load_with_report(
    data: &[u8],
    bindings: &dyn Bindings,
    host_allow_no_policy: bool,
    max_steps_ceiling: Option<i64>,
) -> std::result::Result<(Agent, AssemblyReport), ConfigAssemblyError> {
    assemble(
        data,
        bindings,
        &AssemblyOptions {
            host_allow_no_policy,
            max_steps_ceiling,
            ..AssemblyOptions::default()
        },
    )
}

pub fn load(
    data: &[u8],
    bindings: &dyn Bindings,
    host_allow_no_policy: bool,
    max_steps_ceiling: Option<i64>,
) -> std::result::Result<Agent, ConfigAssemblyError> {
    load_with_report(data, bindings, host_allow_no_policy, max_steps_ceiling)
        .map(|(agent, _)| agent)
}
