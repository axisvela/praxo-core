pub mod adapters;
pub mod agent;
pub mod checkpoint;
pub mod classify;
pub mod conformance;
pub mod context;
pub mod delegation;
pub mod errors;
pub mod event;
pub mod execution;
pub mod hitl;
pub mod jsonschema;
pub mod memory;
pub mod middleware;
pub mod model;
pub mod plugin;
pub mod plugin_process;
pub mod policy;
#[allow(dead_code)]
pub(crate) mod portableconfig;
mod regex_profile;
pub mod retriever;
pub(crate) mod http_budget;
pub mod stream;
pub mod tool;
pub mod toolcall;

pub use adapters::{harmovela, mcp, openai_compat, otel};
pub use classify::{classify_error, ErrorClass};

pub const SDK_VERSION: &str = "0.24.0";
pub const SPEC_VERSION: &str = "0.3.0";
