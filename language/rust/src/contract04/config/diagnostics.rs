use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Diagnostic {
    pub stage: String,
    pub code: String,
    pub path: Vec<String>,
    pub message: String,
}

pub(crate) fn diag(stage: &str, code: &str, path: Vec<String>, message: &str) -> Diagnostic {
    Diagnostic {
        stage: stage.to_string(),
        code: code.to_string(),
        path,
        message: message.to_string(),
    }
}

pub(crate) fn stage_rank(stage: &str) -> u8 {
    match stage {
        "parse" => 0,
        "schema" => 1,
        "semantics" => 2,
        "binding" => 3,
        _ => 4,
    }
}

pub(crate) fn sort_diagnostics(items: &mut [Diagnostic]) {
    items.sort_by(|left, right| {
        stage_rank(&left.stage)
            .cmp(&stage_rank(&right.stage))
            .then_with(|| left.path.cmp(&right.path))
            .then_with(|| left.code.cmp(&right.code))
    });
}

pub(crate) fn cleanup_diagnostic(code: &str, path: &[String]) -> Diagnostic {
    diag(
        "binding",
        code,
        path.to_vec(),
        "candidate resource cleanup did not complete successfully",
    )
}

pub fn decision_for_code(code: &str) -> Option<&'static str> {
    match code {
        "CONFIG_CONTRACT_UNSUPPORTED" => Some("contract-denied"),
        "CONFIG_CAPABILITY_UNSUPPORTED" => Some("capability-denied"),
        "CONFIG_BINDING_UNRESOLVED" => Some("binding-denied"),
        "CONFIG_SCHEMA_INVALID" => Some("schema-denied"),
        _ => None,
    }
}

#[derive(Debug)]
pub struct ConfigAssemblyError {
    pub diagnostics: Vec<Diagnostic>,
    pub report: super::AssemblyReport,
}

impl ConfigAssemblyError {
    pub fn codes(&self) -> Vec<&str> {
        self.diagnostics.iter().map(|item| item.code.as_str()).collect()
    }

    pub fn has(&self, stage: &str, code: &str) -> bool {
        self.diagnostics
            .iter()
            .any(|item| item.stage == stage && item.code == code)
    }

    pub fn decision(&self) -> &'static str {
        for item in &self.diagnostics {
            if let Some(decision) = decision_for_code(&item.code) {
                return decision;
            }
        }
        "denied"
    }
}

impl fmt::Display for ConfigAssemblyError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let codes: Vec<&str> = self.diagnostics.iter().map(|item| item.code.as_str()).collect();
        write!(f, "portable configuration rejected: {}", codes.join(", "))
    }
}

impl std::error::Error for ConfigAssemblyError {}
