use std::collections::HashMap;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use super::lifecycle_payloads::{
    attempt_metrics_payload, run_metrics_payload, trace_payload, valid_context,
    LIFECYCLE_MODE,
};
use super::w3c::{SpanContext, SpanLink};
use crate::adapters::harmovela::{HttpRequest, StdTransport, Transport};
use crate::agent::{
    LifecycleEvent, LifecycleKind, LifecycleObserver, LifecyclePhase,
};
use crate::errors::{PraxoError, Result};

const DEFAULT_TRACE_ENDPOINT: &str = "http://127.0.0.1:4318/v1/traces";
const DEFAULT_METRICS_ENDPOINT: &str = "http://127.0.0.1:4318/v1/metrics";

pub struct LifecycleOptions {
    pub mode: String,
    pub endpoint: String,
    pub metrics_endpoint: String,
    pub service_name: String,
    pub include_correlation_ids: bool,
    pub emit_metrics: bool,
    pub parent: Option<SpanContext>,
    pub links: Option<Box<dyn Fn(&LifecycleEvent) -> Vec<SpanLink> + Send + Sync>>,
}

impl Default for LifecycleOptions {
    fn default() -> Self {
        Self {
            mode: LIFECYCLE_MODE.to_string(),
            endpoint: DEFAULT_TRACE_ENDPOINT.to_string(),
            metrics_endpoint: DEFAULT_METRICS_ENDPOINT.to_string(),
            service_name: "praxo-core".to_string(),
            include_correlation_ids: false,
            emit_metrics: true,
            parent: None,
            links: None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct SpanKey {
    kind: LifecycleKind,
    run_id: String,
    action_id: String,
    attempt_id: String,
}

struct ActiveSpan {
    trace_id: String,
    span_id: String,
    parent_span_id: String,
    started_at: SystemTime,
    links: Vec<SpanLink>,
}

pub struct Lifecycle {
    endpoint: String,
    metrics_endpoint: String,
    service_name: String,
    include_correlation_ids: bool,
    emit_metrics: bool,
    parent: Option<SpanContext>,
    links: Option<Box<dyn Fn(&LifecycleEvent) -> Vec<SpanLink> + Send + Sync>>,
    transport: Arc<dyn Transport>,
    active: Mutex<HashMap<SpanKey, ActiveSpan>>,
    sequence: AtomicU64,
}

impl Lifecycle {
    pub fn new(endpoint: impl Into<String>) -> Self {
        let endpoint = endpoint.into();
        let metrics_endpoint = derive_metrics_endpoint(&endpoint);
        Self {
            endpoint,
            metrics_endpoint,
            service_name: "praxo-core".to_string(),
            include_correlation_ids: false,
            emit_metrics: true,
            parent: None,
            links: None,
            transport: Arc::new(StdTransport),
            active: Mutex::new(HashMap::new()),
            sequence: AtomicU64::new(0),
        }
    }

    pub fn with_transport(
        endpoint: impl Into<String>,
        transport: Arc<dyn Transport>,
    ) -> Self {
        let endpoint = endpoint.into();
        let metrics_endpoint = derive_metrics_endpoint(&endpoint);
        Self {
            endpoint,
            metrics_endpoint,
            service_name: "praxo-core".to_string(),
            include_correlation_ids: false,
            emit_metrics: true,
            parent: None,
            links: None,
            transport,
            active: Mutex::new(HashMap::new()),
            sequence: AtomicU64::new(0),
        }
    }

    pub fn with_options(options: LifecycleOptions) -> Result<Self> {
        Self::from_options(options, Arc::new(StdTransport))
    }

    pub fn from_options(
        options: LifecycleOptions,
        transport: Arc<dyn Transport>,
    ) -> Result<Self> {
        let mode = if options.mode.is_empty() {
            LIFECYCLE_MODE.to_string()
        } else {
            options.mode.clone()
        };
        if mode != LIFECYCLE_MODE {
            return Err(PraxoError::new(
                "AGENT_INVALID_OPTIONS",
                "otel: lifecycle mode must be lifecycle-v1",
            ));
        }
        let endpoint = if options.endpoint.is_empty() {
            DEFAULT_TRACE_ENDPOINT.to_string()
        } else {
            options.endpoint
        };
        let metrics_endpoint = if options.metrics_endpoint.is_empty() {
            derive_metrics_endpoint(&endpoint)
        } else {
            options.metrics_endpoint
        };
        let service_name = if options.service_name.is_empty() {
            "praxo-core".to_string()
        } else {
            options.service_name
        };
        Ok(Self {
            endpoint,
            metrics_endpoint,
            service_name,
            include_correlation_ids: options.include_correlation_ids,
            emit_metrics: options.emit_metrics,
            parent: options.parent,
            links: options.links,
            transport,
            active: Mutex::new(HashMap::new()),
            sequence: AtomicU64::new(0),
        })
    }

    fn start(&self, event: &LifecycleEvent) {
        let key = span_key(event);
        let started_at = event_time(event.at);
        let parent = self.parent_for(&key, event);
        let valid_parent = parent.as_ref().is_some_and(valid_context);
        let trace_id = if valid_parent {
            parent.as_ref().expect("parent").trace_id.clone()
        } else {
            self.random_hex(16)
        };
        let span_id = self.random_hex(8);
        let parent_span_id = if valid_parent {
            parent.as_ref().expect("parent").span_id.clone()
        } else {
            String::new()
        };
        let links = self
            .links
            .as_ref()
            .map(|provider| {
                catch_unwind(AssertUnwindSafe(|| provider(event))).unwrap_or_default()
            })
            .unwrap_or_default();
        let span = ActiveSpan {
            trace_id,
            span_id,
            parent_span_id,
            started_at,
            links,
        };
        self.active.lock().expect("lifecycle spans").insert(key, span);
    }

    fn end(&self, event: &LifecycleEvent) {
        let key = span_key(event);
        let Some(span) = self.active.lock().expect("lifecycle spans").remove(&key) else {
            return;
        };
        let mut ended_at = event_time(event.at);
        if ended_at < span.started_at {
            ended_at = span.started_at;
        }
        let payload = trace_payload(
            &self.service_name,
            &span.trace_id,
            &span.span_id,
            &span.parent_span_id,
            span_name(event.kind),
            event,
            span.started_at,
            ended_at,
            &span.links,
            self.include_correlation_ids,
        );
        self.send(&self.endpoint, &payload);
        if !self.emit_metrics {
            return;
        }
        match event.kind {
            LifecycleKind::Run => {
                let payload = run_metrics_payload(
                    &self.service_name,
                    span.started_at,
                    ended_at,
                    event,
                );
                self.send(&self.metrics_endpoint, &payload);
            }
            LifecycleKind::ModelAttempt | LifecycleKind::ToolAttempt => {
                let payload = attempt_metrics_payload(&self.service_name, event);
                self.send(&self.metrics_endpoint, &payload);
            }
            _ => {}
        }
    }

    fn parent_for(
        &self,
        key: &SpanKey,
        event: &LifecycleEvent,
    ) -> Option<SpanContext> {
        if event.kind == LifecycleKind::Run {
            return self.parent.clone();
        }
        let mut candidates = Vec::new();
        match event.kind {
            LifecycleKind::ModelAttempt => candidates.push(SpanKey {
                kind: LifecycleKind::ModelAction,
                run_id: key.run_id.clone(),
                action_id: key.action_id.clone(),
                attempt_id: String::new(),
            }),
            LifecycleKind::ToolAttempt => candidates.push(SpanKey {
                kind: LifecycleKind::ToolAction,
                run_id: key.run_id.clone(),
                action_id: key.action_id.clone(),
                attempt_id: String::new(),
            }),
            LifecycleKind::Policy => {
                candidates.push(SpanKey {
                    kind: LifecycleKind::ModelAction,
                    run_id: key.run_id.clone(),
                    action_id: key.action_id.clone(),
                    attempt_id: String::new(),
                });
                candidates.push(SpanKey {
                    kind: LifecycleKind::ToolAction,
                    run_id: key.run_id.clone(),
                    action_id: key.action_id.clone(),
                    attempt_id: String::new(),
                });
                candidates.push(SpanKey {
                    kind: LifecycleKind::Run,
                    run_id: key.run_id.clone(),
                    action_id: String::new(),
                    attempt_id: String::new(),
                });
            }
            LifecycleKind::ModelAction | LifecycleKind::ToolAction => candidates.push(SpanKey {
                kind: LifecycleKind::Run,
                run_id: key.run_id.clone(),
                action_id: String::new(),
                attempt_id: String::new(),
            }),
            LifecycleKind::Run => {}
        }
        let active = self.active.lock().expect("lifecycle spans");
        for candidate in candidates {
            if let Some(span) = active.get(&candidate) {
                return Some(SpanContext::new(
                    span.trace_id.clone(),
                    span.span_id.clone(),
                ));
            }
        }
        None
    }

    fn random_hex(&self, bytes: usize) -> String {
        let sequence = self.sequence.fetch_add(1, Ordering::Relaxed) + 1;
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos() as u64;
        let mut state = sequence
            .wrapping_mul(0x9e3779b97f4a7c15)
            ^ nanos.rotate_left(17)
            ^ 0xbf58476d1ce4e5b9;
        let mut out = String::with_capacity(bytes * 2);
        for index in 0..bytes {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            let mut byte = ((state >> ((index % 8) * 8)) & 0xff) as u8;
            if byte == 0 {
                byte = 1;
            }
            out.push_str(&format!("{byte:02x}"));
        }
        out
    }

    fn send(&self, url: &str, payload: &serde_json::Value) {
        let Ok(body) = serde_json::to_string(payload) else {
            return;
        };
        let request = HttpRequest {
            method: "POST".to_string(),
            url: url.to_string(),
            headers: vec![("content-type".to_string(), "application/json".to_string())],
            body,
        };
        let _ = self.transport.send(&request);
    }

    pub fn observe_lifecycle(&self, event: &LifecycleEvent) {
        match event.phase {
            LifecyclePhase::Start => self.start(event),
            LifecyclePhase::End => self.end(event),
        }
    }
}

impl LifecycleObserver for Lifecycle {
    fn observe_lifecycle(&self, event: &LifecycleEvent) {
        Lifecycle::observe_lifecycle(self, event);
    }
}

fn span_key(event: &LifecycleEvent) -> SpanKey {
    let mut action_id = event.action_id.clone();
    let mut attempt_id = event.attempt_id.clone();
    if event.kind == LifecycleKind::Run {
        action_id.clear();
        attempt_id.clear();
    }
    if event.kind == LifecycleKind::ModelAction
        || event.kind == LifecycleKind::ToolAction
    {
        attempt_id.clear();
    }
    SpanKey {
        kind: event.kind,
        run_id: event.run_id.clone(),
        action_id,
        attempt_id,
    }
}

fn span_name(kind: LifecycleKind) -> &'static str {
    match kind {
        LifecycleKind::Run => "agent.run",
        LifecycleKind::Policy => "policy.evaluate",
        LifecycleKind::ModelAction => "model.generate",
        LifecycleKind::ModelAttempt => "model.attempt",
        LifecycleKind::ToolAction => "tool.invoke",
        LifecycleKind::ToolAttempt => "tool.attempt",
    }
}

fn event_time(at: SystemTime) -> SystemTime {
    if at == SystemTime::UNIX_EPOCH {
        SystemTime::now()
    } else {
        at
    }
}

fn derive_metrics_endpoint(endpoint: &str) -> String {
    endpoint
        .strip_suffix("/v1/traces")
        .map(|prefix| format!("{prefix}/v1/metrics"))
        .unwrap_or_else(|| DEFAULT_METRICS_ENDPOINT.to_string())
}
