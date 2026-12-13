use std::collections::HashSet;

use crate::errors::{PraxoError, Result};
use crate::policy::Action;

use super::types::{AgentOptions, CancellationToken, ToolScope, ToolScopeMode};
use super::Agent;

pub(super) fn resolve_governed(options: &AgentOptions) -> Result<HashSet<String>> {
    if options.policy.is_none() && !options.allow_no_policy {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "agent: policy required unless explicitly allowed absent",
        ));
    }
    if options.require_policy && options.allow_no_policy {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "agent: require policy conflicts with allow no policy",
        ));
    }
    if options.scope.is_some() && !options.allowed_tools.is_empty() {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "agent: legacy allowed_tools and scope must not be combined",
        ));
    }
    let scope = options.scope.clone().or_else(|| {
        if options.allowed_tools.is_empty() {
            None
        } else {
            Some(ToolScope {
                mode: ToolScopeMode::Named,
                names: options.allowed_tools.clone(),
            })
        }
    });
    let Some(scope) = scope else {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "agent: explicit tool scope required",
        ));
    };
    match scope.mode {
        ToolScopeMode::None => Ok(HashSet::new()),
        ToolScopeMode::Named => {
            if scope.names.is_empty() {
                return Err(PraxoError::new(
                    "AGENT_INVALID_OPTIONS",
                    "agent: named scope requires at least one name",
                ));
            }
            let Some(tools) = &options.tools else {
                return Err(PraxoError::new(
                    "AGENT_INVALID_OPTIONS",
                    "agent: named scope requires a tool registry",
                ));
            };
            let registered: HashSet<String> =
                tools.specs().into_iter().map(|spec| spec.name).collect();
            for name in &scope.names {
                if !registered.contains(name) {
                    return Err(PraxoError::new(
                        "AGENT_INVALID_OPTIONS",
                        format!("agent: scoped tool {name:?} is not registered"),
                    ));
                }
            }
            Ok(scope.names.into_iter().collect())
        }
        ToolScopeMode::AllRegistered => Ok(options
            .tools
            .as_ref()
            .map(|tools| tools.specs().into_iter().map(|spec| spec.name).collect())
            .unwrap_or_default()),
        ToolScopeMode::Unspecified => Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "agent: explicit tool scope required",
        )),
    }
}

impl Agent {
    pub(super) fn throw_if_cancelled(&self) -> Result<()> {
        if self
            .options
            .cancellation
            .as_ref()
            .is_some_and(CancellationToken::is_cancelled)
        {
            return Err(PraxoError::new("AGENT_CANCELLED", "agent: cancelled"));
        }
        Ok(())
    }

    pub(super) fn authorize(&self, action: &Action) -> Result<()> {
        let Some(policy) = &self.options.policy else {
            return Ok(());
        };
        let decision = policy.authorize(action)?;
        if !decision.allowed {
            return Err(PraxoError::new(
                "AGENT_POLICY_DENIED",
                format!("agent: {} denied: {}", action.kind, decision.reason),
            ));
        }
        Ok(())
    }
}
