use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

use praxo_core::agent::{
    LifecycleEvent, LifecycleKind, LifecycleOutcome, LifecyclePhase,
};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::harmovela::{HttpRequest, HttpResponse, Transport};
use praxo_core::otel::{
    Lifecycle, LifecycleOptions, SpanContext, SpanLink, W3cPropagator,
};
use serde_json::Value;

#[derive(Clone)]
struct Capture {
    fail: bool,
    requests: Arc<Mutex<Vec<HttpRequest>>>,
}

impl Capture {
    fn ok() -> Self {
        Self {
            fail: false,
            requests: Arc::new(Mutex::new(Vec::new())),
        }
    }

    fn requests(&self) -> Vec<HttpRequest> {
        self.requests.lock().expect("requests").clone()
    }
}

impl Transport for Capture {
    fn send(&self, request: &HttpRequest) -> Result<HttpResponse> {
        self.requests
            .lock()
            .expect("requests")
            .push(request.clone());
        if self.fail {
            return Err(PraxoError::new("OTEL_HTTP", "collector down"));
        }
        Ok(HttpResponse {
            status: 200,
            body: String::new(),
        })
    }
}

fn trace_spans(requests: &[HttpRequest]) -> Vec<Value> {
    let mut spans = Vec::new();
    for request in requests {
        if !request.url.ends_with("/v1/traces") {
            continue;
        }
        let payload: Value = serde_json::from_str(&request.body).expect("payload");
        spans.push(payload["resourceSpans"][0]["scopeSpans"][0]["spans"][0].clone());
    }
    spans
}

#[test]
fn w3c_propagation_and_span_links() {
    let propagator = W3cPropagator::new();
    let remote = SpanContext::new(
        "0123456789abcdef0123456789abcdef",
        "0123456789abcdef",
    )
    .with_flags("01")
    .with_trace_state("vendor=value");
    let headers = propagator.inject(&remote).expect("inject");
    assert_eq!(
        headers.get("traceparent").map(String::as_str),
        Some("00-0123456789abcdef0123456789abcdef-0123456789abcdef-01")
    );
    assert_eq!(
        headers.get("tracestate").map(String::as_str),
        Some("vendor=value")
    );
    assert!(!headers.contains_key("baggage"));

    let mut inbound = BTreeMap::new();
    inbound.insert(
        "Traceparent".to_string(),
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00".to_string(),
    );
    inbound.insert("Tracestate".to_string(), "vendor=value".to_string());
    inbound.insert("baggage".to_string(), "tenant=secret".to_string());
    let decoded = propagator
        .extract(&inbound)
        .expect("decode")
        .expect("context");
    assert!(!decoded.sampled());
    assert_eq!(decoded.trace_id, remote.trace_id);
    assert_eq!(decoded.trace_state, "vendor=value");
    assert!(propagator
        .extract(&BTreeMap::from([("other".to_string(), "x".to_string())]))
        .expect("absent")
        .is_none());

    for invalid in [
        BTreeMap::from([(
            "traceparent".to_string(),
            "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01".to_string(),
        )]),
        BTreeMap::from([(
            "traceparent".to_string(),
            "00-00000000000000000000000000000000-0123456789abcdef-01".to_string(),
        )]),
        BTreeMap::from([(
            "traceparent".to_string(),
            "00-0123456789abcdef0123456789abcdef-0000000000000000-01".to_string(),
        )]),
        BTreeMap::from([
            (
                "traceparent".to_string(),
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01".to_string(),
            ),
            ("tracestate".to_string(), "vendor=one,vendor=two".to_string()),
        ]),
    ] {
        let error = propagator.extract(&invalid).expect_err("invalid");
        assert_eq!(error.code, "AGENT_CORRELATION_INVALID");
    }

    let capture = Capture::ok();
    let mut options = LifecycleOptions::default();
    options.endpoint = "http://otel.test/v1/traces".to_string();
    options.metrics_endpoint = "http://otel.test/v1/metrics".to_string();
    options.parent = Some(remote.clone());
    options.links = Some(Box::new(move |_event| {
        vec![SpanLink::from_ids(
            "0123456789abcdef0123456789abcdef",
            "0123456789abcdef",
        )]
    }));
    let lifecycle =
        Lifecycle::from_options(options, Arc::new(capture.clone())).expect("lifecycle");
    let started = std::time::SystemTime::now();
    lifecycle.observe_lifecycle(&LifecycleEvent::new(
        LifecycleKind::Run,
        LifecyclePhase::Start,
        "run-link",
    ));
    lifecycle.observe_lifecycle(
        &LifecycleEvent::new(LifecycleKind::Run, LifecyclePhase::End, "run-link")
            .at(started + std::time::Duration::from_millis(2))
            .outcome(LifecycleOutcome::Completed),
    );
    let spans = trace_spans(&capture.requests());
    assert_eq!(spans.len(), 1);
    let span = &spans[0];
    assert_eq!(span["traceId"], serde_json::json!(remote.trace_id));
    assert_eq!(span["parentSpanId"], serde_json::json!("0123456789abcdef"));
    let link = &span["links"][0];
    assert_eq!(
        link["traceId"],
        serde_json::json!("0123456789abcdef0123456789abcdef")
    );
    assert_eq!(link["spanId"], serde_json::json!("0123456789abcdef"));
}

#[test]
fn lifecycle_mode_validation_and_non_blocking_export() {
    let mut options = LifecycleOptions::default();
    options.mode = "legacy".to_string();
    let error = match Lifecycle::from_options(options, Arc::new(Capture::ok())) {
        Ok(_) => panic!("expected invalid mode"),
        Err(error) => error,
    };
    assert!(error.message.contains("lifecycle-v1"));

    let mut capture = Capture::ok();
    capture.fail = true;
    let mut options = LifecycleOptions::default();
    options.endpoint = "http://otel.test/v1/traces".to_string();
    options.metrics_endpoint = "http://otel.test/v1/metrics".to_string();
    let lifecycle =
        Lifecycle::from_options(options, Arc::new(capture)).expect("lifecycle");
    let now = std::time::SystemTime::now();
    lifecycle.observe_lifecycle(&LifecycleEvent::new(
        LifecycleKind::Run,
        LifecyclePhase::Start,
        "run-fail",
    ));
    lifecycle.observe_lifecycle(
        &LifecycleEvent::new(LifecycleKind::Run, LifecyclePhase::End, "run-fail")
            .at(now + std::time::Duration::from_millis(1))
            .outcome(LifecycleOutcome::Failed),
    );
}
