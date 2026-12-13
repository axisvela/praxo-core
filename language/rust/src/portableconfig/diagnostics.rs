pub(crate) const API_VERSION: &str = "praxo.config/v1";
pub(crate) const MAX_PORTABLE_INT: i64 = 2147483647;

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Diagnostic {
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
