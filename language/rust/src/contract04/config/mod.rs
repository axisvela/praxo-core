mod assembly;
mod bindings;
mod diagnostics;
mod digest;
mod lifecycle;
mod mcp;
pub(crate) mod parse;
mod schema;
mod semantics;

pub use assembly::{assemble, load, load_with_report, validate};
pub use bindings::{
    AssemblyOptions, AssemblyReport, Bindings, ExtensionInstance, ExtensionLifecycle, ExtensionPlan,
    InstallExtensionError, MCPPlan, MCPServerBinding, MCPTransport, McpResolveError, OpenTransport,
    OpenTransportError,
};
pub use diagnostics::{decision_for_code, ConfigAssemblyError, Diagnostic};
pub use parse::{load_document, MAX_INPUT_BYTES};

pub const CONTRACT_VERSION: &str = "0.4.0";
pub const API_VERSION: &str = "praxo.config/v1";
