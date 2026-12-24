use std::any::Any;
use std::fmt;
use std::sync::Arc;
use std::time::Duration;

use serde_json::Value;

use crate::agent::CancellationToken;
use crate::errors::Result as PraxoResult;
use crate::model::Model;
use crate::policy::Hook;
use crate::tool::Tool;

use super::diagnostics::Diagnostic;
use super::lifecycle::Lifetime;

pub(crate) type CloseAction = dyn Fn() -> std::result::Result<(), String> + Send + Sync;

pub type ExtensionInstance = Arc<dyn Any + Send + Sync>;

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

#[derive(Debug)]
pub struct InstallExtensionError {
    pub instance: Option<ExtensionInstance>,
    pub message: String,
}

impl InstallExtensionError {
    pub fn failed(message: impl Into<String>) -> Self {
        Self {
            instance: None,
            message: message.into(),
        }
    }

    pub fn partial(instance: ExtensionInstance, message: impl Into<String>) -> Self {
        Self {
            instance: Some(instance),
            message: message.into(),
        }
    }
}

pub trait ExtensionLifecycle: Send + Sync {
    fn plan(&self, id: &str, config: &Value) -> PraxoResult<ExtensionPlan>;
    fn verify(&self, plan: &ExtensionPlan) -> PraxoResult<()>;
    fn install(
        &self,
        plan: &ExtensionPlan,
    ) -> std::result::Result<ExtensionInstance, InstallExtensionError>;
    fn activate(&self, instance: &ExtensionInstance) -> PraxoResult<()>;
    fn cleanup(&self, instance: &ExtensionInstance) -> PraxoResult<()>;
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MCPServerBinding {
    pub id: String,
    pub binding: String,
    pub capabilities: Vec<String>,
}

pub trait MCPTransport: Send + Sync {
    fn close(&self) -> std::result::Result<(), String>;
}

pub struct OpenTransportError {
    pub transport: Option<Arc<dyn MCPTransport>>,
    pub message: String,
}

impl fmt::Debug for OpenTransportError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("OpenTransportError")
            .field("has_transport", &self.transport.is_some())
            .field("message", &self.message)
            .finish()
    }
}

impl OpenTransportError {
    pub fn failed(message: impl Into<String>) -> Self {
        Self {
            transport: None,
            message: message.into(),
        }
    }

    pub fn partial(transport: Arc<dyn MCPTransport>, message: impl Into<String>) -> Self {
        Self {
            transport: Some(transport),
            message: message.into(),
        }
    }
}

pub type OpenTransport =
    dyn Fn() -> std::result::Result<Arc<dyn MCPTransport>, OpenTransportError> + Send + Sync;

pub struct MCPPlan {
    pub binding: MCPServerBinding,
    pub open: Option<Arc<OpenTransport>>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum McpResolveError {
    Absent,
    Failed,
}

pub trait Bindings: Send + Sync {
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
    fn mcp_server(
        &self,
        _id: &str,
        _binding: &str,
    ) -> std::result::Result<MCPServerBinding, McpResolveError> {
        Err(McpResolveError::Absent)
    }
    fn plan_mcp_server(
        &self,
        id: &str,
        binding: &str,
    ) -> std::result::Result<MCPPlan, McpResolveError> {
        self.mcp_server(id, binding).map(|server| MCPPlan {
            binding: server,
            open: None,
        })
    }
    fn supports_extension(&self, _id: &str) -> bool {
        false
    }
    fn extension_lifecycle(&self) -> Option<Arc<dyn ExtensionLifecycle>> {
        None
    }
}

#[derive(Clone)]
pub struct AssemblyOptions {
    pub host_allow_no_policy: bool,
    pub max_steps_ceiling: Option<i64>,
    pub open_timeout: Duration,
    pub cleanup_timeout: Duration,
    pub cancellation: Option<CancellationToken>,
}

impl Default for AssemblyOptions {
    fn default() -> Self {
        Self {
            host_allow_no_policy: false,
            max_steps_ceiling: None,
            open_timeout: Duration::from_secs(5),
            cleanup_timeout: Duration::from_secs(1),
            cancellation: None,
        }
    }
}

#[derive(Clone, Default)]
pub struct AssemblyReport {
    pub extensions: Vec<String>,
    pub skipped_extensions: Vec<String>,
    pub mcp_servers: Vec<String>,
    pub skipped_mcp_servers: Vec<String>,
    pub revision: String,
    pub(crate) lifetime: Option<Lifetime>,
}

impl fmt::Debug for AssemblyReport {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AssemblyReport")
            .field("extensions", &self.extensions)
            .field("skipped_extensions", &self.skipped_extensions)
            .field("mcp_servers", &self.mcp_servers)
            .field("skipped_mcp_servers", &self.skipped_mcp_servers)
            .field("revision", &self.revision)
            .finish()
    }
}

impl AssemblyReport {
    pub fn has_release(&self) -> bool {
        self.lifetime.is_some()
    }

    pub fn release(&self) -> Vec<Diagnostic> {
        match &self.lifetime {
            Some(lifetime) => lifetime.release(lifetime.cleanup_timeout()),
            None => Vec::new(),
        }
    }

    pub fn release_with_timeout(&self, timeout: Duration) -> Vec<Diagnostic> {
        match &self.lifetime {
            Some(lifetime) => lifetime.release(timeout),
            None => Vec::new(),
        }
    }
}
