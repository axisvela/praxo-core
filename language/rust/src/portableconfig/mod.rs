mod assembly;
mod diagnostics;
mod parsing;
mod schema;
mod schema_agent;
mod semantics;
#[cfg(test)]
mod tests;

use serde_json::Value;

use parsing::parse_document;
use schema::schema_diagnostics;
use semantics::semantic_diagnostics;

pub use assembly::{
    load, load_with_report, AssemblyReport, Bindings, ExtensionInstaller, ExtensionPlan,
    MCPServerBinding, ModelHints,
};
pub use diagnostics::Diagnostic;

pub const SUPPORTED_CONTRACT: &str = "0.3.0";

pub fn validate(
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
