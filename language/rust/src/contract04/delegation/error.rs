use std::fmt;

use crate::errors::PraxoError;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DelegationErrorKind {
    Input,
    Reset,
    Parent,
    Depth,
    Scope,
    Budget,
    PolicyDenied,
    PolicyError,
    Cancelled,
    Reservation,
    QueueFull,
    Unit,
    Identity,
    Execution,
}

#[derive(Debug, Clone)]
pub struct DelegationError {
    pub kind: DelegationErrorKind,
    pub message: String,
    pub(crate) source: Option<PraxoError>,
}

impl DelegationError {
    pub fn new(kind: DelegationErrorKind, message: impl Into<String>) -> Self {
        Self {
            kind,
            message: message.into(),
            source: None,
        }
    }

    pub fn reason(&self) -> &'static str {
        match self.kind {
            DelegationErrorKind::Input => "input-denied",
            DelegationErrorKind::Reset => "reset-denied",
            DelegationErrorKind::Parent => "parent-denied",
            DelegationErrorKind::Depth => "depth-denied",
            DelegationErrorKind::Scope => "scope-denied",
            DelegationErrorKind::Budget => "budget-denied",
            DelegationErrorKind::PolicyDenied => "policy-denied",
            DelegationErrorKind::PolicyError => "policy-error",
            DelegationErrorKind::Cancelled => "cancelled",
            DelegationErrorKind::Reservation => "reservation-denied",
            DelegationErrorKind::QueueFull => "queue-full",
            DelegationErrorKind::Unit => "unit-denied",
            DelegationErrorKind::Identity => "identity-denied",
            DelegationErrorKind::Execution => self
                .source
                .as_ref()
                .map(|error| error.code)
                .unwrap_or("execution-denied"),
        }
    }

    pub fn input() -> Self {
        Self::new(DelegationErrorKind::Input, "invalid delegation input")
    }

    pub fn reset() -> Self {
        Self::new(DelegationErrorKind::Reset, "delegation control reset denied")
    }

    pub fn parent() -> Self {
        Self::new(DelegationErrorKind::Parent, "unknown or foreign parent")
    }

    pub fn depth() -> Self {
        Self::new(DelegationErrorKind::Depth, "delegation depth limit reached")
    }

    pub fn scope(message: &str) -> Self {
        Self::new(DelegationErrorKind::Scope, message)
    }

    pub fn budget() -> Self {
        Self::new(DelegationErrorKind::Budget, "shared delegation budget exhausted")
    }

    pub fn policy_denied() -> Self {
        Self::new(DelegationErrorKind::PolicyDenied, "policy denied delegation operation")
    }

    pub fn policy_error(error: PraxoError) -> Self {
        let cancelled = error.code == "AGENT_CANCELLED";
        Self {
            kind: if cancelled {
                DelegationErrorKind::Cancelled
            } else {
                DelegationErrorKind::PolicyError
            },
            message: error.message.clone(),
            source: Some(error),
        }
    }

    pub fn execution(error: PraxoError) -> Self {
        if error.code == "AGENT_CANCELLED" || error.code == "AGENT_ABORTED" {
            return Self::new(DelegationErrorKind::Cancelled, error.message);
        }
        Self {
            message: error.message.clone(),
            kind: DelegationErrorKind::Execution,
            source: Some(error),
        }
    }

    pub fn cancelled() -> Self {
        Self::new(DelegationErrorKind::Cancelled, "delegation node is canceled")
    }

    pub fn reservation() -> Self {
        Self::new(DelegationErrorKind::Reservation, "reservation is no longer pending")
    }

    pub fn queue_full() -> Self {
        Self::new(DelegationErrorKind::QueueFull, "delegation queue capacity reached")
    }

    pub(crate) fn to_praxo(&self) -> PraxoError {
        if self.kind == DelegationErrorKind::PolicyError {
            return PraxoError::new("POLICY_ERROR", self.message.clone());
        }
        if let Some(source) = &self.source {
            return source.clone();
        }
        let code = match self.kind {
            DelegationErrorKind::Cancelled => "AGENT_CANCELLED",
            DelegationErrorKind::Budget => "DELEGATION_BUDGET_DENIED",
            DelegationErrorKind::Scope => "AGENT_TOOL_NOT_ALLOWED",
            DelegationErrorKind::PolicyDenied => "AGENT_POLICY_DENIED",
            DelegationErrorKind::PolicyError => "POLICY_ERROR",
            DelegationErrorKind::Depth => "DELEGATION_DEPTH_DENIED",
            DelegationErrorKind::Reset => "DELEGATION_RESET_DENIED",
            DelegationErrorKind::Parent => "DELEGATION_PARENT_DENIED",
            DelegationErrorKind::Reservation => "DELEGATION_RESERVATION_DENIED",
            DelegationErrorKind::Input => "DELEGATION_INPUT_DENIED",
            DelegationErrorKind::QueueFull => "DELEGATION_QUEUE_FULL",
            _ => "DELEGATION_DENIED",
        };
        PraxoError::new(code, self.message.clone())
    }
}

impl fmt::Display for DelegationError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.reason(), self.message)
    }
}

impl std::error::Error for DelegationError {}

impl From<DelegationError> for PraxoError {
    fn from(error: DelegationError) -> Self {
        error.to_praxo()
    }
}
