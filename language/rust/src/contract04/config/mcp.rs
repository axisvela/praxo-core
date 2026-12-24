use std::sync::Arc;
use std::time::Duration;

use serde_json::{Map, Value};

use crate::agent::CancellationToken;

use super::bindings::{AssemblyReport, Bindings, MCPPlan, McpResolveError};
use super::diagnostics::{diag, Diagnostic};
use super::lifecycle::{Lifetime, ResourceLease};

pub(crate) struct PlannedMcp {
    pub path: Vec<String>,
    pub plan: MCPPlan,
}

pub(crate) fn resolve_mcp(
    root: &Map<String, Value>,
    bindings: &dyn Bindings,
    report: &mut AssemblyReport,
) -> std::result::Result<Vec<PlannedMcp>, Vec<Diagnostic>> {
    let mut planned = Vec::new();
    let Some(servers) = root.get("mcpServers").and_then(Value::as_array) else {
        return Ok(planned);
    };
    for (index, item) in servers.iter().enumerate() {
        let Some(server) = item.as_object() else {
            continue;
        };
        let id = server.get("id").and_then(Value::as_str).unwrap_or_default();
        let binding = server
            .get("binding")
            .and_then(Value::as_str)
            .unwrap_or_default();
        let required = server
            .get("required")
            .and_then(Value::as_bool)
            .unwrap_or(true);
        let path = vec!["mcpServers".to_string(), index.to_string()];
        let resolved = bindings.plan_mcp_server(id, binding);
        let plan = match resolved {
            Err(McpResolveError::Absent) => {
                if required {
                    return Err(vec![diag(
                        "binding",
                        "CONFIG_BINDING_UNRESOLVED",
                        path,
                        "MCP server binding is not supplied by the host",
                    )]);
                }
                report.skipped_mcp_servers.push(id.to_string());
                continue;
            }
            Err(McpResolveError::Failed) => {
                return Err(vec![diag(
                    "binding",
                    "CONFIG_BINDING_UNRESOLVED",
                    path,
                    "MCP server binding resolver failed",
                )]);
            }
            Ok(plan) => plan,
        };
        if plan.binding.id != id || plan.binding.binding != binding {
            return Err(vec![diag(
                "binding",
                "CONFIG_BINDING_UNRESOLVED",
                path,
                "MCP server binding identity does not match declaration",
            )]);
        }
        let capabilities = plan.binding.capabilities.clone();
        let missing = server
            .get("capabilities")
            .and_then(Value::as_array)
            .map(|items| {
                items.iter().filter_map(Value::as_str).any(|capability| {
                    !capabilities.iter().any(|item| item == capability)
                })
            })
            .unwrap_or(false);
        if missing {
            let mut cap_path = path.clone();
            cap_path.push("capabilities".into());
            return Err(vec![diag(
                "binding",
                "CONFIG_BINDING_UNRESOLVED",
                cap_path,
                "MCP server capability is not supplied by the host",
            )]);
        }
        report.mcp_servers.push(id.to_string());
        planned.push(PlannedMcp { path, plan });
    }
    Ok(planned)
}

pub(crate) fn closer_for_transport(
    transport: Arc<dyn super::bindings::MCPTransport>,
) -> Arc<super::bindings::CloseAction> {
    Arc::new(move || transport.close())
}

pub(crate) fn open_mcp_transports(
    planned: &[PlannedMcp],
    lifetime: &Lifetime,
    open_timeout: Duration,
    cancellation: Option<&CancellationToken>,
) -> std::result::Result<(), Diagnostic> {
    for item in planned {
        if cancellation.is_some_and(CancellationToken::is_cancelled) {
            return Err(diag(
                "binding",
                "CONFIG_BINDING_UNRESOLVED",
                item.path.clone(),
                "candidate preparation was canceled",
            ));
        }
        let Some(open_fn) = &item.plan.open else {
            continue;
        };
        let lease = lifetime.add_lease(item.path.clone());
        spawn_transport_open(lease.clone(), open_fn.clone());
        match lease.wait_finished(open_timeout) {
            Some(true) => {}
            _ => {
                return Err(diag(
                    "binding",
                    "CONFIG_BINDING_UNRESOLVED",
                    item.path.clone(),
                    "candidate MCP transport preparation failed",
                ));
            }
        }
    }
    Ok(())
}

fn spawn_transport_open(lease: ResourceLease, open_fn: Arc<super::bindings::OpenTransport>) {
    std::thread::spawn(move || match open_fn() {
        Ok(transport) => {
            lease.attach_closer(closer_for_transport(transport));
            lease.finish(true);
        }
        Err(error) => {
            if let Some(transport) = error.transport {
                lease.attach_closer(closer_for_transport(transport));
            }
            lease.finish(false);
        }
    });
}
