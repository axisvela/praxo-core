use serde_json::{json, Map, Value};

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Ref {
    pub source: String,
    pub kind: String,
    pub id: String,
    pub version: String,
    pub verified: bool,
}

impl Ref {
    pub fn new(source: impl Into<String>, kind: impl Into<String>, id: impl Into<String>) -> Self {
        Self {
            source: source.into(),
            kind: kind.into(),
            id: id.into(),
            version: String::new(),
            verified: false,
        }
    }

    pub fn with_version(mut self, version: impl Into<String>) -> Self {
        self.version = version.into();
        self
    }

    pub fn with_verified(mut self, verified: bool) -> Self {
        self.verified = verified;
        self
    }

    pub fn to_value(&self) -> Value {
        let mut out = Map::new();
        out.insert("source".to_string(), json!(self.source));
        out.insert("type".to_string(), json!(self.kind));
        out.insert("id".to_string(), json!(self.id));
        if !self.version.is_empty() {
            out.insert("version".to_string(), json!(self.version));
        }
        out.insert("verified".to_string(), json!(self.verified));
        Value::Object(out)
    }

    pub fn to_projected_value(&self) -> Value {
        let mut out = Map::new();
        out.insert("source".to_string(), json!(self.source));
        out.insert("type".to_string(), json!(self.kind));
        out.insert("id".to_string(), json!(self.id));
        if !self.version.is_empty() {
            out.insert("version".to_string(), json!(self.version));
        }
        Value::Object(out)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct CausalLink {
    pub kind: String,
    pub target: Ref,
}

impl CausalLink {
    pub fn new(kind: impl Into<String>, target: Ref) -> Self {
        Self {
            kind: kind.into(),
            target,
        }
    }

    pub fn to_value(&self) -> Value {
        json!({"type": self.kind, "target": self.target.to_value()})
    }

    pub fn to_projected_value(&self) -> Value {
        json!({"type": self.kind, "target": self.target.to_projected_value()})
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Snapshot {
    pub run_id: String,
    pub root_run_id: String,
    pub parent_run_id: String,
    pub action_id: String,
    pub attempt_id: String,
    pub session_id: String,
    pub scope_ref: Option<Ref>,
    pub correlation_ref: Option<Ref>,
    pub session_ref: Option<Ref>,
    pub process_ref: Option<Ref>,
    pub checkpoint_ref: Option<Ref>,
    pub domain_refs: Vec<Ref>,
    pub causal_links: Vec<CausalLink>,
}

impl Snapshot {
    pub fn to_value(&self) -> Value {
        let mut out = Map::new();
        put_text(&mut out, "runId", &self.run_id);
        put_text(&mut out, "rootRunId", &self.root_run_id);
        put_text(&mut out, "parentRunId", &self.parent_run_id);
        put_text(&mut out, "actionId", &self.action_id);
        put_text(&mut out, "attemptId", &self.attempt_id);
        put_text(&mut out, "sessionId", &self.session_id);
        put_ref(&mut out, "scopeRef", &self.scope_ref);
        put_ref(&mut out, "correlationRef", &self.correlation_ref);
        put_ref(&mut out, "sessionRef", &self.session_ref);
        put_ref(&mut out, "processRef", &self.process_ref);
        put_ref(&mut out, "checkpointRef", &self.checkpoint_ref);
        if !self.domain_refs.is_empty() {
            out.insert(
                "domainRefs".to_string(),
                Value::Array(self.domain_refs.iter().map(Ref::to_value).collect()),
            );
        }
        if !self.causal_links.is_empty() {
            out.insert(
                "causalLinks".to_string(),
                Value::Array(self.causal_links.iter().map(CausalLink::to_value).collect()),
            );
        }
        Value::Object(out)
    }
}

fn put_text(out: &mut Map<String, Value>, key: &str, value: &str) {
    if !value.is_empty() {
        out.insert(key.to_string(), Value::String(value.to_string()));
    }
}

fn put_ref(out: &mut Map<String, Value>, key: &str, value: &Option<Ref>) {
    if let Some(value) = value {
        out.insert(key.to_string(), value.to_value());
    }
}

fn put_projected_ref(out: &mut Map<String, Value>, key: &str, value: &Option<Ref>) {
    if let Some(value) = value {
        out.insert(key.to_string(), value.to_projected_value());
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ProjectionOptions {
    pub include_scope_ref: bool,
    pub include_domain_refs: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Projection {
    pub spec_version: String,
    pub run_id: String,
    pub root_run_id: String,
    pub parent_run_id: String,
    pub action_id: String,
    pub attempt_id: String,
    pub session_id: String,
    pub scope_ref: Option<Ref>,
    pub correlation_ref: Option<Ref>,
    pub session_ref: Option<Ref>,
    pub process_ref: Option<Ref>,
    pub checkpoint_ref: Option<Ref>,
    pub domain_refs: Vec<Ref>,
    pub causal_links: Vec<CausalLink>,
}

impl Projection {
    pub fn to_value(&self) -> Value {
        let mut out = Map::new();
        out.insert("specVersion".to_string(), json!(self.spec_version));
        put_text(&mut out, "runId", &self.run_id);
        put_text(&mut out, "rootRunId", &self.root_run_id);
        put_text(&mut out, "parentRunId", &self.parent_run_id);
        put_text(&mut out, "actionId", &self.action_id);
        put_text(&mut out, "attemptId", &self.attempt_id);
        put_text(&mut out, "sessionId", &self.session_id);
        put_projected_ref(&mut out, "scopeRef", &self.scope_ref);
        put_projected_ref(&mut out, "correlationRef", &self.correlation_ref);
        put_projected_ref(&mut out, "sessionRef", &self.session_ref);
        put_projected_ref(&mut out, "processRef", &self.process_ref);
        put_projected_ref(&mut out, "checkpointRef", &self.checkpoint_ref);
        if !self.domain_refs.is_empty() {
            out.insert(
                "domainRefs".to_string(),
                Value::Array(
                    self.domain_refs
                        .iter()
                        .map(Ref::to_projected_value)
                        .collect(),
                ),
            );
        }
        if !self.causal_links.is_empty() {
            out.insert(
                "causalLinks".to_string(),
                Value::Array(
                    self.causal_links
                        .iter()
                        .map(CausalLink::to_projected_value)
                        .collect(),
                ),
            );
        }
        Value::Object(out)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HostContext {
    pub scope_ref: Option<Ref>,
    pub correlation_ref: Option<Ref>,
    pub session_ref: Option<Ref>,
    pub process_ref: Option<Ref>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct RetryInput {
    pub effect_certainty: String,
    pub idempotent: bool,
    pub has_idempotency_key: bool,
    pub reconciled: bool,
    pub effect_confirmed_absent: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct RetryDecision {
    pub allow_retry: bool,
    pub reason: String,
}

impl RetryDecision {
    pub fn to_value(&self) -> Value {
        json!({"allowRetry": self.allow_retry, "reason": self.reason})
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Envelope {
    pub kind: String,
    pub version: String,
    pub run_id: String,
    pub root_run_id: String,
    pub session_id: String,
    pub correlation_ref: Option<Ref>,
    pub session_ref: Option<Ref>,
    pub process_ref: Option<Ref>,
    pub checkpoint_ref: Option<Ref>,
    pub domain_refs: Vec<Ref>,
    pub causal_links: Vec<CausalLink>,
}

impl Envelope {
    pub fn to_value(&self) -> Value {
        let mut out = Map::new();
        out.insert("kind".to_string(), json!(self.kind));
        out.insert("version".to_string(), json!(self.version));
        out.insert("runId".to_string(), json!(self.run_id));
        out.insert("rootRunId".to_string(), json!(self.root_run_id));
        if !self.session_id.is_empty() {
            out.insert("sessionId".to_string(), json!(self.session_id));
        }
        put_projected_ref(&mut out, "correlationRef", &self.correlation_ref);
        put_projected_ref(&mut out, "sessionRef", &self.session_ref);
        put_projected_ref(&mut out, "processRef", &self.process_ref);
        put_projected_ref(&mut out, "checkpointRef", &self.checkpoint_ref);
        if !self.domain_refs.is_empty() {
            out.insert(
                "domainRefs".to_string(),
                Value::Array(
                    self.domain_refs
                        .iter()
                        .map(Ref::to_projected_value)
                        .collect(),
                ),
            );
        }
        if !self.causal_links.is_empty() {
            out.insert(
                "causalLinks".to_string(),
                Value::Array(
                    self.causal_links
                        .iter()
                        .map(CausalLink::to_projected_value)
                        .collect(),
                ),
            );
        }
        Value::Object(out)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct TraceParent {
    pub version: String,
    pub trace_id: String,
    pub span_id: String,
    pub flags: String,
    pub sampled: bool,
}

impl TraceParent {
    pub fn to_value(&self) -> Value {
        json!({
            "version": self.version,
            "traceId": self.trace_id,
            "spanId": self.span_id,
            "flags": self.flags,
            "sampled": self.sampled,
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct TraceStateMember {
    pub key: String,
    pub value: String,
}

impl TraceStateMember {
    pub fn to_value(&self) -> Value {
        json!({"key": self.key, "value": self.value})
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Observation {
    pub trace_id: String,
    pub span_id: String,
    pub flags: String,
    pub sampled: bool,
    pub trace_state: Option<String>,
}

impl Observation {
    pub fn to_value(&self) -> Value {
        json!({
            "traceId": self.trace_id,
            "spanId": self.span_id,
            "flags": self.flags,
            "sampled": self.sampled,
            "tracestate": self.trace_state,
        })
    }
}
