use std::cell::RefCell;
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crate::errors::{PraxoError, Result};

#[derive(Debug, Clone, Copy)]
struct DeadlineContext {
    at: Instant,
    owned: bool,
}

thread_local! {
    static DEADLINE: RefCell<Option<DeadlineContext>> = const { RefCell::new(None) };
}

pub struct DeadlineScope {
    previous: Option<DeadlineContext>,
}

impl Drop for DeadlineScope {
    fn drop(&mut self) {
        DEADLINE.with(|cell| *cell.borrow_mut() = self.previous);
    }
}

pub fn enter_deadline(timeout: Duration) -> DeadlineScope {
    let previous = DEADLINE.with(|cell| *cell.borrow());
    let next = if timeout.is_zero() {
        None
    } else {
        Some(DeadlineContext {
            at: Instant::now() + timeout,
            owned: true,
        })
    };
    DEADLINE.with(|cell| *cell.borrow_mut() = next);
    DeadlineScope { previous }
}

pub fn current_deadline() -> Option<Instant> {
    DEADLINE.with(|cell| cell.borrow().map(|context| context.at))
}

pub fn remaining_time() -> Option<Duration> {
    current_deadline().map(|deadline| deadline.saturating_duration_since(Instant::now()))
}

pub fn deadline_expired() -> bool {
    current_deadline().is_some_and(|deadline| Instant::now() >= deadline)
}

pub fn deadline_owned() -> bool {
    DEADLINE.with(|cell| cell.borrow().is_some_and(|context| context.owned))
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExecutionCorrelation {
    pub run_id: String,
    pub root_run_id: String,
    pub parent_run_id: String,
    pub session_id: String,
}

thread_local! {
    static CORRELATION: RefCell<Option<ExecutionCorrelation>> = const { RefCell::new(None) };
}

pub fn current_correlation() -> Option<ExecutionCorrelation> {
    CORRELATION.with(|cell| cell.borrow().clone())
}

pub(crate) struct CorrelationScope {
    previous: Option<ExecutionCorrelation>,
}

impl Drop for CorrelationScope {
    fn drop(&mut self) {
        let previous = self.previous.take();
        CORRELATION.with(|cell| *cell.borrow_mut() = previous);
    }
}

pub(crate) fn enter_correlation(run_id: &str, session_id: &str) -> CorrelationScope {
    let previous = CORRELATION.with(|cell| cell.borrow().clone());
    let mut correlation = ExecutionCorrelation {
        run_id: run_id.to_string(),
        root_run_id: run_id.to_string(),
        parent_run_id: String::new(),
        session_id: session_id.to_string(),
    };
    if let Some(parent) = &previous {
        if !parent.run_id.is_empty() {
            correlation.root_run_id = if parent.root_run_id.is_empty() {
                parent.run_id.clone()
            } else {
                parent.root_run_id.clone()
            };
            correlation.parent_run_id = parent.run_id.clone();
        }
    }
    CORRELATION.with(|cell| *cell.borrow_mut() = Some(correlation));
    CorrelationScope { previous }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OutcomeRecord {
    pub run_id: String,
    pub session_id: String,
    pub state: String,
    pub reason: String,
    pub effect_certainty: EffectCertainty,
    pub retry_authorized: bool,
}

pub trait OutcomeLedger: Send + Sync {
    fn record_outcome(&self, record: &OutcomeRecord) -> Result<()>;
}

#[derive(Default)]
pub struct MemoryOutcomeLedger {
    records: Mutex<Vec<OutcomeRecord>>,
}

impl MemoryOutcomeLedger {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn load_outcome(&self, run_id: &str) -> Option<OutcomeRecord> {
        self.records
            .lock()
            .expect("ledger")
            .iter()
            .rev()
            .find(|record| record.run_id == run_id)
            .cloned()
    }

    pub fn all_records(&self) -> Vec<OutcomeRecord> {
        self.records.lock().expect("ledger").clone()
    }
}

pub fn validate_outcome_record(record: &OutcomeRecord) -> Result<()> {
    if record.run_id.is_empty() {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "execution: outcome run id required",
        ));
    }
    if !matches!(record.state.as_str(), "succeeded" | "failed" | "cancelled") {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            format!("execution: invalid state: {}", record.state),
        ));
    }
    if record.reason.is_empty() {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "execution: reason code required",
        ));
    }
    if record.retry_authorized && record.effect_certainty == EffectCertainty::Unknown {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "execution: retry requires known effect certainty",
        ));
    }
    Ok(())
}

impl OutcomeLedger for MemoryOutcomeLedger {
    fn record_outcome(&self, record: &OutcomeRecord) -> Result<()> {
        validate_outcome_record(record)?;
        self.records.lock().expect("ledger").push(record.clone());
        Ok(())
    }
}

pub type SharedOutcomeLedger = Arc<dyn OutcomeLedger>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EffectCertainty {
    Committed,
    NoEffect,
    Unknown,
}

impl EffectCertainty {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Committed => "committed",
            Self::NoEffect => "no-effect",
            Self::Unknown => "unknown",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EffectAssessment {
    pub effect_certainty: EffectCertainty,
    pub retry_authorized: bool,
}

pub fn effects(
    effect_verified: bool,
    pre_effect_verified: bool,
    retry_safe: bool,
) -> Result<EffectAssessment> {
    if effect_verified && pre_effect_verified {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "execution: contradictory effect evidence",
        ));
    }
    let effect_certainty = if effect_verified {
        EffectCertainty::Committed
    } else if pre_effect_verified {
        EffectCertainty::NoEffect
    } else {
        EffectCertainty::Unknown
    };
    Ok(EffectAssessment {
        effect_certainty,
        retry_authorized: retry_safe && effect_certainty != EffectCertainty::Unknown,
    })
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExecutionOutcome {
    pub state: String,
    pub reason: String,
    pub effect_certainty: EffectCertainty,
    pub retry_authorized: bool,
}

pub fn outcome(
    state: &str,
    reason: &str,
    effect_verified: bool,
    pre_effect_verified: bool,
    retry_safe: bool,
) -> Result<ExecutionOutcome> {
    if !matches!(state, "succeeded" | "failed" | "cancelled") {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            format!("execution: invalid state: {state}"),
        ));
    }
    if reason.is_empty() {
        return Err(PraxoError::new(
            "AGENT_INVALID_OPTIONS",
            "execution: reason code required",
        ));
    }
    let assessment = effects(effect_verified, pre_effect_verified, retry_safe)?;
    Ok(ExecutionOutcome {
        state: state.to_string(),
        reason: reason.to_string(),
        effect_certainty: assessment.effect_certainty,
        retry_authorized: assessment.retry_authorized,
    })
}

pub fn metric_labels(labels: &BTreeMap<String, String>) -> Result<BTreeMap<String, String>> {
    for key in labels.keys() {
        if !matches!(key.as_str(), "code" | "category" | "operation") {
            return Err(PraxoError::new(
                "AGENT_INVALID_OPTIONS",
                format!("execution: unbounded metric label: {key}"),
            ));
        }
    }
    let mut out = BTreeMap::new();
    for field in ["code", "category", "operation"] {
        let value = labels.get(field).filter(|value| !value.is_empty()).ok_or_else(|| {
            PraxoError::new(
                "AGENT_INVALID_OPTIONS",
                format!("execution: missing metric label: {field}"),
            )
        })?;
        out.insert(field.to_string(), value.clone());
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn effects_require_explicit_evidence() {
        assert_eq!(effects(false, false, false).unwrap().effect_certainty, EffectCertainty::Unknown);
        assert!(!effects(false, false, true).unwrap().retry_authorized);
        assert_eq!(effects(true, false, false).unwrap().effect_certainty, EffectCertainty::Committed);
        assert_eq!(effects(false, true, false).unwrap().effect_certainty, EffectCertainty::NoEffect);
        assert!(effects(true, false, true).unwrap().retry_authorized);
        assert!(effects(true, true, false).is_err());
    }

    #[test]
    fn outcome_and_metrics_are_independent() {
        let value = outcome("failed", "AGENT_DEADLINE_EXCEEDED", true, false, true).unwrap();
        assert_eq!(value.effect_certainty, EffectCertainty::Committed);
        assert!(value.retry_authorized);
        assert!(outcome("invalid", "CODE", false, false, false).is_err());
        let mut labels = BTreeMap::new();
        labels.insert("code".into(), "AGENT_MAX_STEPS".into());
        labels.insert("category".into(), "resource".into());
        labels.insert("operation".into(), "run.execute".into());
        assert_eq!(metric_labels(&labels).unwrap(), labels);
        labels.insert("run_id".into(), "run-1".into());
        assert!(metric_labels(&labels).is_err());
    }
}
