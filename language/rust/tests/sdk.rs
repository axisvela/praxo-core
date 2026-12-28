use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};
use std::sync::{Arc, Mutex};

use praxo_core::agent::{
    Agent, AgentOptions, CancellationToken, RunResult, Session, ToolScope, ToolScopeMode,
};
use praxo_core::checkpoint::Allowlist;
use praxo_core::context::{estimate_tokens, ContextBudget};
use praxo_core::event::{Event, Sink};
use praxo_core::jsonschema::Schema;
use praxo_core::middleware::{
    CallLimitMiddleware, Middleware, MiddlewareToolCall, ModelCall, PiiBlockPolicy, PiiFieldPolicy,
    PiiMiddleware, PiiRedactedSink, PiiRedactor,
    RunState, StructuredOutput,
};
use praxo_core::model::{
    Message, Model, Request, Response, StreamingModel, ToolCall, ToolSpec, Usage,
};
use praxo_core::plugin::parse_manifest;
use praxo_core::policy::{Action, Decision, Hook, PathChecker, PathGrant};
use praxo_core::tool::{gateway_tools, FuncTool, Gateway, GatewayInfo, Registry, Tool};
use serde_json::{json, Map, Value};
use std::io::Cursor;

struct ScriptedModel {
    responses: Mutex<Vec<Response>>,
}

impl ScriptedModel {
    fn new(responses: Vec<Response>) -> Self {
        Self {
            responses: Mutex::new(responses),
        }
    }
}

impl Model for ScriptedModel {
    fn generate(&self, _request: &Request) -> praxo_core::errors::Result<Response> {
        let mut responses = self.responses.lock().expect("script");
        if responses.is_empty() {
            return Err(praxo_core::errors::PraxoError::new(
                "SCRIPT",
                "script exhausted",
            ));
        }
        Ok(responses.remove(0))
    }
}

struct RecordingSink {
    types: Mutex<Vec<String>>,
}

impl Sink for RecordingSink {
    fn emit(&self, event: &Event) -> praxo_core::errors::Result<()> {
        self.types.lock().expect("sink").push(event.kind.clone());
        Ok(())
    }
}

struct FailingSink {
    types: Mutex<Vec<String>>,
}

impl Sink for FailingSink {
    fn emit(&self, event: &Event) -> praxo_core::errors::Result<()> {
        self.types.lock().expect("sink").push(event.kind.clone());
        if event.kind == "run.started" {
            return Err(praxo_core::errors::PraxoError::new(
                "SINK_FAILED",
                "sink unavailable",
            ));
        }
        Ok(())
    }
}

struct CollectSink {
    ids: Arc<Mutex<std::collections::HashSet<String>>>,
}

impl Sink for CollectSink {
    fn emit(&self, event: &Event) -> praxo_core::errors::Result<()> {
        if event.kind == "run.started" {
            let run_id = event.run_id.clone().unwrap_or_default();
            assert!(self.ids.lock().expect("ids").insert(run_id));
        }
        Ok(())
    }
}

struct AlwaysModel;

impl Model for AlwaysModel {
    fn generate(&self, _request: &Request) -> praxo_core::errors::Result<Response> {
        Ok(done_response())
    }
}

#[test]
fn agent_runs_tool_then_final() {
    let tool_call = ToolCall {
        id: "c1".to_string(),
        name: "echo".to_string(),
        arguments: Map::from_iter([("text".to_string(), json!("hi"))]),
    };
    let model = Arc::new(ScriptedModel::new(vec![
        Response {
            message: Message::assistant("", vec![tool_call]),
            usage: Usage::default(),
            finish_reason: None,
        },
        Response {
            message: Message::assistant("done", Vec::new()),
            usage: Usage::default(),
            finish_reason: None,
        },
    ]));
    let mut registry = Registry::new();
    registry.register(Arc::new(FuncTool::new("echo", "Echo", |args| {
        Ok(Value::Object(args.clone()))
    })));
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
    });
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(registry));
    options.events = Some(sink.clone());
    let result = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert_eq!(result.output, "done");
    assert_eq!(result.steps, 2);
    assert_eq!(
        *sink.types.lock().expect("sink"),
        vec!["run.started", "tool.call", "run.completed"]
    );
}

#[test]
fn context_budget_compacts() {
    let mut messages = vec![Message::text("system", "sys")];
    for index in 0..10 {
        messages.push(Message::text("user", format!("message {index}")));
    }
    let budget = ContextBudget::new(30, 2);
    let (out, ok) = budget.compact(&messages);
    assert!(ok);
    assert!(estimate_tokens(&out) <= 30);
    assert!(out.iter().any(|message| message
        .content
        .as_deref()
        .unwrap_or("")
        .contains("context compacted")));
}

#[test]
fn context_budget_fails_closed() {
    let budget = ContextBudget::new(3, 0);
    let messages = vec![Message::text("system", "x".repeat(1000))];
    let (out, ok) = budget.compact(&messages);
    assert!(!ok);
    assert!(out.is_empty());
}

#[test]
fn call_limit_model_and_tool_fail_closed() {
    let middleware = CallLimitMiddleware::new(1, 1);
    middleware
        .before_run(&RunState {
            run_id: "r1".into(),
            prompt: "go".into(),
        })
        .expect("run");
    let mut model = ModelCall {
        run_id: "r1".into(),
        session_id: "s1".into(),
        request: Request::of(vec![]),
        skip: false,
        response: None,
    };
    middleware.before_model(&mut model).expect("first model");
    assert!(middleware.before_model(&mut model).is_err());
    let mut tool = MiddlewareToolCall {
        run_id: "r1".into(),
        session_id: "s1".into(),
        call: ToolCall {
            id: "c1".into(),
            name: "echo".into(),
            arguments: Map::new(),
        },
        skip: false,
        result: None,
        error: None,
    };
    middleware.before_tool(&mut tool).expect("first tool");
    assert!(middleware.before_tool(&mut tool).is_err());
}

#[test]
fn call_limit_state_is_isolated_by_run() {
    let middleware = CallLimitMiddleware::new(1, 0);
    middleware
        .before_run(&RunState {
            run_id: "a".into(),
            prompt: "go".into(),
        })
        .expect("run a");
    middleware
        .before_run(&RunState {
            run_id: "b".into(),
            prompt: "go".into(),
        })
        .expect("run b");
    let mut first = ModelCall {
        run_id: "a".into(),
        session_id: "s1".into(),
        request: Request::of(vec![]),
        skip: false,
        response: None,
    };
    let mut second = ModelCall {
        run_id: "b".into(),
        session_id: "s1".into(),
        request: Request::of(vec![]),
        skip: false,
        response: None,
    };
    middleware.before_model(&mut first).expect("first run");
    middleware.before_model(&mut second).expect("second run");
}

#[test]
fn call_limit_releases_failed_run() {
    let middleware = CallLimitMiddleware::new(1, 1);
    middleware
        .before_run(&RunState {
            run_id: "failed".into(),
            prompt: "go".into(),
        })
        .expect("run");
    let mut call = ModelCall {
        run_id: "failed".into(),
        session_id: "s1".into(),
        request: Request::of(vec![]),
        skip: false,
        response: None,
    };
    middleware.before_model(&mut call).expect("first model");
    middleware
        .after_run(
            None,
            Some(&praxo_core::errors::PraxoError::new(
                "RUN_FAILED",
                "run failed",
            )),
        )
        .expect("cleanup");
    middleware.before_model(&mut call).expect("released");
}

#[test]
fn concurrent_run_ids_are_unique() {
    let ids = Arc::new(Mutex::new(std::collections::HashSet::new()));
    let mut handles = Vec::new();
    for _ in 0..64 {
        let ids = ids.clone();
        handles.push(std::thread::spawn(move || {
            let mut options = AgentOptions::legacy(Arc::new(AlwaysModel));
            options.events = Some(Arc::new(CollectSink { ids }));
            Agent::new(options)
                .expect("agent")
                .run(&Session::new("s1"), "go")
                .expect("run");
        }));
    }
    for handle in handles {
        handle.join().expect("join");
    }
    assert_eq!(ids.lock().expect("ids").len(), 64);
}

#[test]
fn pii_redacts_email() {
    let redactor = PiiRedactor::defaults();
    assert_eq!(redactor.redact("a@b.com"), "[REDACTED:email]");
}

#[test]
fn pii_redacts_tool_call_history() {
    let mut original = Map::new();
    original.insert("email".into(), json!("a@b.com"));
    original.insert("nested".into(), json!({"ssn": "123-45-6789"}));
    let middleware = PiiMiddleware::new(PiiRedactor::defaults());
    let mut call = ModelCall {
        run_id: "r1".into(),
        session_id: "s1".into(),
        request: Request::of(vec![Message::assistant(
            "",
            vec![ToolCall {
                id: "call-1".into(),
                name: "lookup".into(),
                arguments: original.clone(),
            }],
        )]),
        skip: false,
        response: None,
    };
    middleware.before_model(&mut call).unwrap();
    let redacted = &call.request.messages[0].tool_calls[0].arguments;
    assert_eq!(redacted["email"], json!("[REDACTED:email]"));
    assert_eq!(redacted["nested"]["ssn"], json!("[REDACTED:ssn]"));
    assert_eq!(original["email"], json!("a@b.com"));
}

#[test]
fn pii_block_policy_and_redacted_sink() {
    let message = Message {
        role: "user".into(),
        content: Some("a@b.com".into()),
        content_blocks: vec![praxo_core::model::ContentBlock {
            kind: "image".into(),
            text: Some("a@b.com".into()),
            image_url: Some("https://example.com/a.png?sig=secret".into()),
            data: Some("base64data".into()),
        }],
        tool_calls: vec![],
        tool_id: None,
    };
    let mut call = ModelCall {
        run_id: "r1".into(),
        session_id: "s1".into(),
        request: Request::of(vec![message]),
        skip: false,
        response: None,
    };
    let rejecting = PiiMiddleware::with_block_policy(
        PiiRedactor::defaults(),
        PiiBlockPolicy::new(PiiFieldPolicy::Drop, PiiFieldPolicy::Reject),
    );
    let error = rejecting.before_model(&mut call).unwrap_err();
    assert_eq!(error.code, "POLICY_ERROR");
    assert_eq!(
        call.request.messages[0].content_blocks[0].image_url.as_deref(),
        Some("https://example.com/a.png?sig=secret")
    );

    let message = Message {
        role: "user".into(),
        content: Some("a@b.com".into()),
        content_blocks: vec![praxo_core::model::ContentBlock {
            kind: "image".into(),
            text: Some("a@b.com".into()),
            image_url: Some("https://example.com/a.png?sig=secret".into()),
            data: Some("base64data".into()),
        }],
        tool_calls: vec![],
        tool_id: None,
    };
    let mut drop_call = ModelCall {
        run_id: "r1".into(),
        session_id: "s1".into(),
        request: Request::of(vec![message]),
        skip: false,
        response: None,
    };
    PiiMiddleware::with_block_policy(
        PiiRedactor::defaults(),
        PiiBlockPolicy::new(PiiFieldPolicy::Drop, PiiFieldPolicy::Keep),
    )
    .before_model(&mut drop_call)
    .unwrap();
    let block = &drop_call.request.messages[0].content_blocks[0];
    assert!(block.image_url.is_none());
    assert_eq!(block.data.as_deref(), Some("base64data"));
    assert_eq!(block.text.as_deref(), Some("[REDACTED:email]"));

    struct CaptureSink {
        event: Mutex<Option<Event>>,
    }
    impl Sink for CaptureSink {
        fn emit(&self, event: &Event) -> praxo_core::errors::Result<()> {
            *self.event.lock().expect("sink") = Some(event.clone());
            Ok(())
        }
    }
    let capture = Arc::new(CaptureSink {
        event: Mutex::new(None),
    });
    let sink = PiiRedactedSink::new(capture.clone(), PiiRedactor::defaults());
    let mut data = Map::new();
    data.insert("email".into(), json!("a@b.com"));
    let event = Event::new("tool", "s1").run("r1").data(data);
    sink.emit(&event).unwrap();
    assert_eq!(
        event.data.as_ref().unwrap()["email"],
        json!("a@b.com")
    );
    let delivered = capture.event.lock().unwrap().clone().unwrap();
    assert_eq!(
        delivered.data.as_ref().unwrap()["email"],
        json!("[REDACTED:email]")
    );
}

#[test]
fn pii_redacted_sink_rejects_bounded_event_data() {
    struct CountingSink {
        calls: Mutex<usize>,
    }
    impl Sink for CountingSink {
        fn emit(&self, _event: &Event) -> praxo_core::errors::Result<()> {
            *self.calls.lock().expect("calls") += 1;
            Ok(())
        }
    }
    let mut deep = json!({"email": "a@b.com"});
    for _ in 0..34 {
        let mut wrapper = Map::new();
        wrapper.insert("nested".into(), deep);
        deep = Value::Object(wrapper);
    }
    let mut many_data = Map::new();
    many_data.insert(
        "items".into(),
        Value::Array((0..4096).map(|_| json!("x")).collect()),
    );
    let many = Value::Object(many_data);
    let mut large_data = Map::new();
    large_data.insert("value".into(), json!("x".repeat((1 << 20) + 1)));
    let large = Value::Object(large_data);
    for data in [deep, many, large] {
        let sink = Arc::new(CountingSink {
            calls: Mutex::new(0),
        });
        let wrapped = PiiRedactedSink::new(sink.clone(), PiiRedactor::defaults());
        let event = Event::new("tool", "s1").run("r1").data(
            data.as_object().expect("data").clone(),
        );
        let error = wrapped.emit(&event).expect_err("expected bounded error");
        assert_eq!(error.code, "POLICY_ERROR");
        assert_eq!(*sink.calls.lock().expect("calls"), 0);
    }
}

#[test]
fn structured_output_validates_and_repairs() {
    let output = StructuredOutput::new(
        json!({
            "type": "object",
            "properties": {"value": {"type": "integer"}},
            "required": ["value"]
        })
        .as_object()
        .expect("schema")
        .clone(),
    )
    .with_repairs(1)
    .with_repairer(|_, _| Ok("{\"value\":2}".to_string()));
    let mut result = praxo_core::agent::RunResult {
        run_id: "r1".to_string(),
        output: "{\"value\":\"bad\"}".to_string(),
        steps: 0,
        usage: Usage::default(),
    };
    output.apply(&mut result).expect("repair");
    assert_eq!(result.output, "{\"value\":2}");
}

#[test]
fn plugin_rejects_unknown_fields() {
    let manifest = json!({
        "schemaVersion": 1,
        "id": "com.example.echo",
        "version": "1.0.0",
        "kind": "tool.provider.v1",
        "entrypoint": {"type": "process", "command": "echo"},
        "protocol": "jsonrpc-2",
        "capabilities": [],
        "permissions": {},
        "limits": {},
        "health": {},
        "isolation": "process"
    });
    assert!(parse_manifest(&manifest.to_string()).is_ok());
    let mut invalid = manifest;
    invalid["extra"] = json!(true);
    assert!(parse_manifest(&invalid.to_string()).is_err());
}

#[test]
fn path_checker_denies_traversal() {
    let base = std::env::temp_dir().join(format!(
        "praxo-rust-policy-{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
    ));
    std::fs::create_dir_all(base.join("root")).expect("root");
    let checker = PathChecker::new(vec![PathGrant {
        root: base.join("root").to_string_lossy().to_string(),
        access: "readwrite".to_string(),
    }])
    .expect("checker");
    assert!(checker.allowed(&base.join("root/a.txt").to_string_lossy(), "read"));
    assert!(!checker.allowed(&base.join("outside/a.txt").to_string_lossy(), "read"));
    let _ = std::fs::remove_dir_all(base);
}

#[test]
fn checkpoint_round_trips() {
    let allow = Allowlist::new();
    allow
        .register("spec.payload", || json!({}))
        .expect("register");
    let data = allow
        .marshal("spec.payload", json!({"value": "x"}))
        .expect("marshal");
    assert_eq!(
        allow.unmarshal(&data).expect("unmarshal"),
        json!({"value": "x"})
    );
}

struct RecordingGateway {
    calls: Mutex<Vec<(String, String)>>,
}

impl Gateway for RecordingGateway {
    fn execute(
        &self,
        name: &str,
        input: &Map<String, Value>,
        token: &str,
    ) -> praxo_core::errors::Result<Value> {
        self.calls
            .lock()
            .expect("gateway")
            .push((name.to_string(), token.to_string()));
        Ok(json!({"name": name, "input": input}))
    }

    fn list_tools(&self) -> Vec<GatewayInfo> {
        vec![
            GatewayInfo {
                name: "z.tool".to_string(),
                description: "last".to_string(),
                risk: "low".to_string(),
            },
            GatewayInfo {
                name: "a.tool".to_string(),
                description: "first".to_string(),
                risk: "high".to_string(),
            },
        ]
    }
}

#[test]
fn gateway_tools_are_sorted_and_dispatch() {
    let gateway = Arc::new(RecordingGateway {
        calls: Mutex::new(Vec::new()),
    });
    let tools = gateway_tools(gateway.clone());
    assert_eq!(tools.len(), 2);
    assert_eq!(tools[0].name(), "a.tool");
    assert_eq!(tools[1].name(), "z.tool");
    let value = tools[0]
        .invoke(&Map::from_iter([("x".to_string(), json!(1))]))
        .expect("invoke");
    assert_eq!(value["name"], json!("a.tool"));
    assert_eq!(
        gateway.calls.lock().expect("calls").as_slice(),
        &[("a.tool".to_string(), String::new())]
    );
}

#[test]
fn registry_uses_tool_spec_provider() {
    struct SpecTool;

    impl Tool for SpecTool {
        fn name(&self) -> &str {
            "named"
        }

        fn description(&self) -> &str {
            "Named tool."
        }

        fn invoke(&self, _args: &Map<String, Value>) -> praxo_core::errors::Result<Value> {
            Ok(Value::Null)
        }

        fn spec(&self) -> ToolSpec {
            ToolSpec {
                name: self.name().to_string(),
                description: self.description().to_string(),
                parameters: Some(Map::from_iter([("type".to_string(), json!("object"))])),
                risk: Some("read".to_string()),
            }
        }
    }

    let mut registry = Registry::new();
    registry.register(Arc::new(SpecTool));
    registry.register(Arc::new(FuncTool::new("fallback", "Fallback", |_| {
        Ok(Value::Null)
    })));
    let specs = registry.specs();
    assert_eq!(specs.len(), 2);
    assert_eq!(specs[0].name, "fallback");
    assert_eq!(specs[0].parameters, None);
    assert_eq!(specs[1].name, "named");
    assert_eq!(
        specs[1].parameters,
        Some(Map::from_iter([("type".to_string(), json!("object"))]))
    );
    assert_eq!(specs[1].risk.as_deref(), Some("read"));
}

#[test]
fn schema_parses_and_validates() {
    let schema = Schema::from_json(
        r#"{"type":"object","required":["path"],"properties":{"path":{"type":"string","minLength":1}}}"#,
    )
    .expect("schema");
    assert!(schema.validate(&json!({"path": "a"})).is_empty());
    assert_eq!(
        schema.validate(&json!({"path": ""}))[0].message,
        "min length 1, got 0"
    );
    assert!(Schema::from_json("[]").is_err());
    assert!(Schema::from_json("not json").is_err());
    for raw in [
        r#"{"type":42}"#,
        r#"{"required":true}"#,
        r#"{"properties":[]}"#,
        r#"{"items":false}"#,
        r#"{"minimum":"x"}"#,
        r#"{"minLength":1.5}"#,
        r#"{"properties":{"absent":{"type":42}}}"#,
    ] {
        assert!(Schema::from_json(raw).is_err(), "{raw}");
    }
}

#[test]
fn schema_counts_unicode_and_rejects_fractional_integers() {
    let integer = Schema::from_json(r#"{"type":"integer"}"#).expect("integer");
    assert!(integer.validate(&json!(2)).is_empty());
    assert_eq!(integer.validate(&json!(2.5)).len(), 1);
    let text = Schema::from_json(r#"{"type":"string","minLength":2,"maxLength":2}"#)
        .expect("string");
    assert!(text.validate(&json!("你好")).is_empty());
    assert_eq!(text.validate(&json!("你")).len(), 1);
}

#[test]
fn schema_enum_without_type_and_composite_values() {
    let schema = Schema::from_json(r#"{"enum":["a","b"]}"#).expect("enum");
    assert!(schema.validate(&json!("a")).is_empty());
    assert_eq!(schema.validate(&json!("c")).len(), 1);
    assert_eq!(schema.validate(&json!(1)).len(), 1);
    let allowed = Schema::from_json(r#"{"enum":[null,{"x":1},[true,2]]}"#)
        .expect("enum");
    assert!(allowed.validate(&json!(null)).is_empty());
    assert!(allowed.validate(&json!({"x": 1})).is_empty());
    assert!(allowed.validate(&json!([true, 2])).is_empty());
    assert_eq!(allowed.validate(&json!({"x": true})).len(), 1);
    assert_eq!(allowed.validate(&json!([1, 2])).len(), 1);
    let typed = Schema::from_json(r#"{"type":"string","enum":["a",null]}"#)
        .expect("typed");
    assert_eq!(typed.validate(&json!(null)).len(), 1);
    let numbers = Schema::from_json(r#"{"enum":[1]}"#).expect("numbers");
    assert!(numbers.validate(&json!(1)).is_empty());
    assert!(numbers.validate(&json!(1.0)).is_empty());
    assert_eq!(numbers.validate(&json!(true)).len(), 1);
    let number_type = Schema::from_json(r#"{"type":"number","enum":[1]}"#)
        .expect("number type");
    assert_eq!(number_type.validate(&json!(true)).len(), 1);
}

#[test]
fn schema_pattern_ascii_classes_and_anchors() {
    let word = Schema::from_json(r#"{"type":"string","pattern":"^\\w+$"}"#)
        .expect("word");
    assert!(word.validate(&json!("abc_1")).is_empty());
    assert_eq!(word.validate(&json!("café")).len(), 1);
    let digit = Schema::from_json(r#"{"type":"string","pattern":"^\\d+$"}"#)
        .expect("digit");
    assert!(digit.validate(&json!("123")).is_empty());
    assert_eq!(digit.validate(&json!("١٢٣")).len(), 1);
    let literal = Schema::from_json(r#"{"type":"string","pattern":"^é$"}"#)
        .expect("literal");
    assert!(literal.validate(&json!("é")).is_empty());
    assert_eq!(literal.validate(&json!("e")).len(), 1);
    let nonword = Schema::from_json(r#"{"type":"string","pattern":"^\\W+$"}"#)
        .expect("nonword");
    assert!(nonword.validate(&json!("é你")).is_empty());
    assert_eq!(nonword.validate(&json!("a")).len(), 1);
    let exact = Schema::from_json(r#"{"type":"string","pattern":"^a$"}"#)
        .expect("exact");
    assert!(exact.validate(&json!("a")).is_empty());
    assert_eq!(exact.validate(&json!("a\n")).len(), 1);
    assert_eq!(exact.validate(&json!("ba")).len(), 1);
    let suffix = Schema::from_json(r#"{"type":"string","pattern":"a$"}"#)
        .expect("suffix");
    assert!(suffix.validate(&json!("ba")).is_empty());
    assert_eq!(suffix.validate(&json!("a\n")).len(), 1);
    let prefix = Schema::from_json(r#"{"type":"string","pattern":"^a"}"#)
        .expect("prefix");
    assert!(prefix.validate(&json!("ab")).is_empty());
    assert_eq!(prefix.validate(&json!("ba")).len(), 1);
    let boundary = Schema::from_json(r#"{"type":"string","pattern":"^\\bfoo\\b$"}"#)
        .expect("boundary");
    assert!(boundary.validate(&json!("foo")).is_empty());
    assert_eq!(boundary.validate(&json!("éfoo")).len(), 1);
}

#[test]
fn schema_pattern_rejects_unsupported_syntax() {
    for pattern in [
        r"a(?=b)",
        r"(?<=a)b",
        r"(a)\1",
        r"a*+",
        r"(?i)a",
        r"\p{L}",
        r"(?P<name>a)",
    ] {
        let raw = json!({"type": "string", "pattern": pattern}).to_string();
        let schema = Schema::from_json(&raw).expect("schema");
        let errors = schema.validate(&json!("abc"));
        assert_eq!(errors.len(), 1, "{pattern}");
        assert!(errors[0].message.contains("invalid pattern"), "{pattern}");
    }
}


struct RecordingPolicy {
    actions: Mutex<Vec<Action>>,
    deny_tool: bool,
}

impl RecordingPolicy {
    fn new(deny_tool: bool) -> Self {
        Self {
            actions: Mutex::new(Vec::new()),
            deny_tool,
        }
    }

    fn actions(&self) -> Vec<Action> {
        self.actions.lock().expect("actions").clone()
    }
}

impl Hook for RecordingPolicy {
    fn authorize(&self, action: &Action) -> praxo_core::errors::Result<Decision> {
        self.actions.lock().expect("actions").push(action.clone());
        if self.deny_tool && action.kind == "tool.invoke" {
            return Ok(Decision::deny("blocked"));
        }
        Ok(Decision::allow("ok"))
    }
}

struct MutatingMiddleware {
    name: Option<String>,
    arguments: Option<Map<String, Value>>,
    before_tool_calls: AtomicUsize,
}

impl MutatingMiddleware {
    fn new(name: Option<&str>, arguments: Option<Map<String, Value>>) -> Self {
        Self {
            name: name.map(str::to_string),
            arguments,
            before_tool_calls: AtomicUsize::new(0),
        }
    }
}

impl Middleware for MutatingMiddleware {
    fn before_tool(&self, call: &mut MiddlewareToolCall) -> praxo_core::errors::Result<()> {
        self.before_tool_calls.fetch_add(1, Ordering::SeqCst);
        if let Some(name) = &self.name {
            call.call.name = name.clone();
        }
        if let Some(arguments) = &self.arguments {
            call.call.arguments = arguments.clone();
        }
        Ok(())
    }
}

fn tool_call_response(name: &str, arguments: Map<String, Value>) -> Response {
    Response {
        message: Message::assistant(
            "",
            vec![ToolCall {
                id: "c1".to_string(),
                name: name.to_string(),
                arguments,
            }],
        ),
        usage: Usage::default(),
        finish_reason: None,
    }
}

fn done_response() -> Response {
    Response {
        message: Message::assistant("done", Vec::new()),
        usage: Usage::default(),
        finish_reason: None,
    }
}

fn echo_registry(invoked: Arc<Mutex<Vec<Map<String, Value>>>>) -> Registry {
    let mut registry = Registry::new();
    let calls = invoked.clone();
    registry.register(Arc::new(FuncTool::new("echo", "Echo", move |args| {
        calls.lock().expect("calls").push(args.clone());
        Ok(Value::Object(args.clone()))
    })));
    registry
}

#[test]
fn final_arguments_are_reauthorized_and_executed() {
    let invoked = Arc::new(Mutex::new(Vec::new()));
    let model = Arc::new(ScriptedModel::new(vec![
        tool_call_response("echo", Map::from_iter([("text".to_string(), json!("hi"))])),
        done_response(),
    ]));
    let policy = Arc::new(RecordingPolicy::new(false));
    let middleware = MutatingMiddleware::new(
        None,
        Some(Map::from_iter([("text".to_string(), json!("mutated"))])),
    );
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(echo_registry(invoked.clone())));
    options.policy = Some(policy.clone());
    options.middleware.push(Box::new(middleware));
    let result = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert_eq!(result.output, "done");
    assert_eq!(
        invoked.lock().expect("calls").as_slice(),
        &[Map::from_iter([("text".to_string(), json!("mutated"))])]
    );
    let tool_actions: Vec<Action> = policy
        .actions()
        .into_iter()
        .filter(|action| action.kind == "tool.invoke")
        .collect();
    assert_eq!(tool_actions.len(), 2);
    assert_eq!(tool_actions[0].arguments.as_ref().unwrap()["text"], json!("hi"));
    assert_eq!(
        tool_actions[1].arguments.as_ref().unwrap()["text"],
        json!("mutated")
    );
}

#[test]
fn final_name_uses_final_tool_and_checks_allowlist() {
    let echo_invoked = Arc::new(Mutex::new(Vec::new()));
    let other_invoked = Arc::new(Mutex::new(Vec::new()));
    let mut registry = echo_registry(echo_invoked.clone());
    let other_calls = other_invoked.clone();
    registry.register(Arc::new(FuncTool::new("other", "Other", move |args| {
        other_calls.lock().expect("calls").push(args.clone());
        Ok(Value::Object(args.clone()))
    })));
    let model = Arc::new(ScriptedModel::new(vec![
        tool_call_response("echo", Map::from_iter([("text".to_string(), json!("hi"))])),
        done_response(),
    ]));
    let policy = Arc::new(RecordingPolicy::new(false));
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(registry));
    options.policy = Some(policy.clone());
    options
        .middleware
        .push(Box::new(MutatingMiddleware::new(Some("other"), None)));
    Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert!(echo_invoked.lock().expect("echo").is_empty());
    assert_eq!(other_invoked.lock().expect("other").len(), 1);
    let names: Vec<String> = policy
        .actions()
        .into_iter()
        .filter(|action| action.kind == "tool.invoke")
        .map(|action| action.tool_name.unwrap_or_default())
        .collect();
    assert_eq!(names, vec!["echo".to_string(), "other".to_string()]);

    let denied_model = Arc::new(ScriptedModel::new(vec![
        tool_call_response("echo", Map::new()),
        done_response(),
    ]));
    let mut denied = AgentOptions::legacy(denied_model);
    denied.tools = Some(Arc::new(echo_registry(Arc::new(Mutex::new(Vec::new())))));
    denied.allowed_tools = vec!["echo".to_string()];
    denied
        .middleware
        .push(Box::new(MutatingMiddleware::new(Some("other"), None)));
    let error = Agent::new(denied)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("denied");
    assert_eq!(error.code, "AGENT_TOOL_NOT_ALLOWED");
}

#[test]
fn unchanged_tool_is_authorized_once() {
    let model = Arc::new(ScriptedModel::new(vec![
        tool_call_response("echo", Map::from_iter([("text".to_string(), json!("hi"))])),
        done_response(),
    ]));
    let policy = Arc::new(RecordingPolicy::new(false));
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(echo_registry(Arc::new(Mutex::new(Vec::new())))));
    options.policy = Some(policy.clone());
    options
        .middleware
        .push(Box::new(MutatingMiddleware::new(None, None)));
    Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    let count = policy
        .actions()
        .into_iter()
        .filter(|action| action.kind == "tool.invoke")
        .count();
    assert_eq!(count, 1);
}

#[test]
fn initial_denial_precedes_middleware_and_effect() {
    let invoked = Arc::new(Mutex::new(Vec::new()));
    let model = Arc::new(ScriptedModel::new(vec![
        tool_call_response("echo", Map::new()),
        done_response(),
    ]));
    let policy = Arc::new(RecordingPolicy::new(true));
    let middleware = Arc::new(MutatingMiddleware::new(Some("other"), None));
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(echo_registry(invoked.clone())));
    options.policy = Some(policy);
    options.middleware.push(Box::new(SharedMiddleware(middleware.clone())));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("denied");
    assert_eq!(error.code, "AGENT_POLICY_DENIED");
    assert_eq!(middleware.before_tool_calls.load(Ordering::SeqCst), 0);
    assert!(invoked.lock().expect("calls").is_empty());
}

struct SharedMiddleware(Arc<MutatingMiddleware>);

impl Middleware for SharedMiddleware {
    fn before_tool(&self, call: &mut MiddlewareToolCall) -> praxo_core::errors::Result<()> {
        self.0.before_tool(call)
    }
}


type BeforeHook = Box<dyn Fn(&RunState) -> praxo_core::errors::Result<()> + Send + Sync>;
type AfterHook = Box<
    dyn Fn(
            Option<&mut RunResult>,
            Option<&praxo_core::errors::PraxoError>,
        ) -> praxo_core::errors::Result<()>
        + Send
        + Sync,
>;

struct LifecycleMiddleware {
    before: Option<BeforeHook>,
    after: Option<AfterHook>,
}

impl LifecycleMiddleware {
    fn new(before: Option<BeforeHook>, after: Option<AfterHook>) -> Self {
        Self { before, after }
    }
}

impl Middleware for LifecycleMiddleware {
    fn before_run(&self, state: &RunState) -> praxo_core::errors::Result<()> {
        if let Some(hook) = &self.before {
            hook(state)?;
        }
        Ok(())
    }

    fn after_run(
        &self,
        result: Option<&mut RunResult>,
        error: Option<&praxo_core::errors::PraxoError>,
    ) -> praxo_core::errors::Result<()> {
        if let Some(hook) = &self.after {
            hook(result, error)?;
        }
        Ok(())
    }
}

#[test]
fn startup_failure_cleans_entered_without_events() {
    let calls = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
    });
    let first_calls = calls.clone();
    let first = LifecycleMiddleware::new(
        Some(Box::new(move |_| {
            first_calls.lock().expect("calls").push("first.before".to_string());
            Ok(())
        })),
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("first.after".to_string());
                Ok(())
            }
        })),
    );
    let second_calls = calls.clone();
    let second = LifecycleMiddleware::new(
        Some(Box::new(move |_| {
            second_calls
                .lock()
                .expect("calls")
                .push("second.before".to_string());
            Err(praxo_core::errors::PraxoError::new(
                "STARTUP_FAILED",
                "startup failed",
            ))
        })),
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("second.after".to_string());
                Ok(())
            }
        })),
    );
    let third_calls = calls.clone();
    let third = LifecycleMiddleware::new(
        Some(Box::new(move |_| {
            third_calls.lock().expect("calls").push("third.before".to_string());
            Ok(())
        })),
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("third.after".to_string());
                Ok(())
            }
        })),
    );
    let model = Arc::new(ScriptedModel::new(vec![done_response()]));
    let mut options = AgentOptions::legacy(model);
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(first));
    options.middleware.push(Box::new(second));
    options.middleware.push(Box::new(third));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("startup failure");
    assert_eq!(error.code, "STARTUP_FAILED");
    assert_eq!(
        calls.lock().expect("calls").as_slice(),
        &[
            "first.before".to_string(),
            "second.before".to_string(),
            "first.after".to_string(),
            "second.after".to_string(),
        ]
    );
    assert!(sink.types.lock().expect("sink").is_empty());
}

#[test]
fn startup_event_failure_runs_after_run() {
    let calls = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::new(FailingSink {
        types: Mutex::new(Vec::new()),
    });
    let after_calls = calls.clone();
    let middleware = LifecycleMiddleware::new(
        None,
        Some(Box::new(move |_, error| {
            after_calls
                .lock()
                .expect("calls")
                .push(error.map(|value| value.code.to_string()).unwrap_or_default());
            Ok(())
        })),
    );
    let model = Arc::new(ScriptedModel::new(vec![done_response()]));
    let mut options = AgentOptions::legacy(model);
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(middleware));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("sink failure");
    assert_eq!(error.code, "SINK_FAILED");
    assert_eq!(
        calls.lock().expect("calls").as_slice(),
        &["SINK_FAILED".to_string()]
    );
    assert_eq!(
        sink.types.lock().expect("sink").as_slice(),
        &["run.started".to_string(), "run.failed".to_string()]
    );
}

#[test]
fn after_run_continues_and_preserves_run_error() {
    let calls = Arc::new(Mutex::new(Vec::new()));
    let first = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("first.after".to_string());
                Err(praxo_core::errors::PraxoError::new(
                    "CLEANUP_FAILED",
                    "cleanup failed",
                ))
            }
        })),
    );
    let second = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("second.after".to_string());
                Ok(())
            }
        })),
    );
    let model = Arc::new(ScriptedModel::new(vec![]));
    let mut options = AgentOptions::legacy(model);
    options.middleware.push(Box::new(first));
    options.middleware.push(Box::new(second));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("run failure");
    assert_eq!(error.code, "SCRIPT");
    assert_eq!(
        calls.lock().expect("calls").as_slice(),
        &["first.after".to_string(), "second.after".to_string()]
    );
}

#[test]
fn cleanup_error_after_success_fails_closed() {
    let calls = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
    });
    let first = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("first.after".to_string());
                Err(praxo_core::errors::PraxoError::new(
                    "CLEANUP_FAILED",
                    "cleanup failed",
                ))
            }
        })),
    );
    let second = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("second.after".to_string());
                Ok(())
            }
        })),
    );
    let model = Arc::new(ScriptedModel::new(vec![done_response()]));
    let mut options = AgentOptions::legacy(model);
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(first));
    options.middleware.push(Box::new(second));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("cleanup failure");
    assert_eq!(error.code, "CLEANUP_FAILED");
    assert_eq!(
        calls.lock().expect("calls").as_slice(),
        &["first.after".to_string(), "second.after".to_string()]
    );
    assert_eq!(
        sink.types.lock().expect("sink").as_slice(),
        &["run.started".to_string(), "run.failed".to_string()]
    );
}


struct ParallelToolModel {
    step: Mutex<usize>,
    second_messages: Mutex<Vec<Message>>,
}

impl ParallelToolModel {
    fn new() -> Self {
        Self {
            step: Mutex::new(0),
            second_messages: Mutex::new(Vec::new()),
        }
    }
}

impl Model for ParallelToolModel {
    fn generate(&self, request: &Request) -> praxo_core::errors::Result<Response> {
        let mut step = self.step.lock().expect("step");
        if *step == 0 {
            *step = 1;
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![
                        ToolCall {
                            id: "a1".to_string(),
                            name: "a".to_string(),
                            arguments: Map::new(),
                        },
                        ToolCall {
                            id: "b1".to_string(),
                            name: "b".to_string(),
                            arguments: Map::new(),
                        },
                    ],
                ),
                usage: Usage::default(),
                finish_reason: None,
            });
        }
        *self.second_messages.lock().expect("messages") = request.messages.clone();
        Ok(done_response())
    }
}

fn wait_for_both(started: &AtomicUsize) {
    started.fetch_add(1, Ordering::SeqCst);
    let deadline = Instant::now() + Duration::from_secs(2);
    while started.load(Ordering::SeqCst) < 2 {
        if Instant::now() > deadline {
            panic!("tools did not start concurrently");
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

#[test]
fn parallel_tools_start_together_and_keep_result_order() {
    let started = Arc::new(AtomicUsize::new(0));
    let mut registry = Registry::new();
    let a_started = started.clone();
    registry.register(Arc::new(FuncTool::new("a", "A", move |_| {
        wait_for_both(&a_started);
        std::thread::sleep(Duration::from_millis(100));
        Ok(json!({"name": "a"}))
    })));
    let b_started = started.clone();
    registry.register(Arc::new(FuncTool::new("b", "B", move |_| {
        wait_for_both(&b_started);
        Ok(json!({"name": "b"}))
    })));
    let model = Arc::new(ParallelToolModel::new());
    let mut options = AgentOptions::legacy(model.clone());
    options.tools = Some(Arc::new(registry));
    options.max_parallel_tools = 2;
    let result = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert_eq!(result.output, "done");
    let names: Vec<String> = model
        .second_messages
        .lock()
        .expect("messages")
        .iter()
        .filter(|message| message.role == "tool")
        .map(|message| {
            let value: Value =
                serde_json::from_str(message.content.as_deref().unwrap_or("{}")).expect("json");
            value["name"].as_str().unwrap_or_default().to_string()
        })
        .collect();
    assert_eq!(names, vec!["a".to_string(), "b".to_string()]);
}


struct CancellingModel {
    token: CancellationToken,
}

impl Model for CancellingModel {
    fn generate(&self, _request: &Request) -> praxo_core::errors::Result<Response> {
        self.token.cancel();
        Ok(done_response())
    }
}

#[test]
fn model_cancellation_runs_after_run_and_emits_failed() {
    let token = CancellationToken::new();
    let calls = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
    });
    let after = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("after".to_string());
                Ok(())
            }
        })),
    );
    let mut options = AgentOptions::legacy(Arc::new(CancellingModel {
        token: token.clone(),
    }));
    options.cancellation = Some(token);
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(after));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("cancelled");
    assert_eq!(error.code, "AGENT_CANCELLED");
    assert_eq!(calls.lock().expect("calls").as_slice(), &["after".to_string()]);
    assert_eq!(
        sink.types.lock().expect("sink").as_slice(),
        &["run.started".to_string(), "run.failed".to_string()]
    );
}

struct CancellationToolModel;

impl Model for CancellationToolModel {
    fn generate(&self, request: &Request) -> praxo_core::errors::Result<Response> {
        if request.messages.len() == 1 {
            return Ok(Response {
                message: Message::assistant(
                    "",
                    vec![
                        ToolCall {
                            id: "c1".to_string(),
                            name: "cancel".to_string(),
                            arguments: Map::new(),
                        },
                        ToolCall {
                            id: "c2".to_string(),
                            name: "effect".to_string(),
                            arguments: Map::new(),
                        },
                    ],
                ),
                usage: Usage::default(),
                finish_reason: None,
            });
        }
        Ok(done_response())
    }
}

#[test]
fn tool_cancellation_stops_later_effects_and_runs_after_run() {
    let token = CancellationToken::new();
    let effects = Arc::new(AtomicUsize::new(0));
    let calls = Arc::new(Mutex::new(Vec::new()));
    let mut registry = Registry::new();
    let cancel_token = token.clone();
    registry.register(Arc::new(FuncTool::new("cancel", "Cancel", move |_| {
        cancel_token.cancel();
        Ok(Value::Null)
    })));
    let effect_count = effects.clone();
    registry.register(Arc::new(FuncTool::new("effect", "Effect", move |_| {
        effect_count.fetch_add(1, Ordering::SeqCst);
        Ok(Value::Null)
    })));
    let after = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("after".to_string());
                Ok(())
            }
        })),
    );
    let mut options = AgentOptions::legacy(Arc::new(CancellationToolModel));
    options.tools = Some(Arc::new(registry));
    options.max_parallel_tools = 1;
    options.cancellation = Some(token);
    options.middleware.push(Box::new(after));
    let error = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect_err("cancelled");
    assert_eq!(error.code, "AGENT_CANCELLED");
    assert_eq!(effects.load(Ordering::SeqCst), 0);
    assert_eq!(calls.lock().expect("calls").as_slice(), &["after".to_string()]);
}

struct StreamFailureModel;

impl Model for StreamFailureModel {
    fn generate(&self, _request: &Request) -> praxo_core::errors::Result<Response> {
        Ok(done_response())
    }
}

impl StreamingModel for StreamFailureModel {
    fn generate_stream(
        &self,
        _request: &Request,
        on_delta: &mut dyn FnMut(&str) -> praxo_core::errors::Result<()>,
    ) -> praxo_core::errors::Result<Response> {
        on_delta("x")?;
        Ok(done_response())
    }
}

#[test]
fn stream_callback_failure_aborts_run() {
    let calls = Arc::new(Mutex::new(Vec::new()));
    let sink = Arc::new(RecordingSink {
        types: Mutex::new(Vec::new()),
    });
    let model = Arc::new(StreamFailureModel);
    let after = LifecycleMiddleware::new(
        None,
        Some(Box::new({
            let calls = calls.clone();
            move |_, _| {
                calls.lock().expect("calls").push("after".to_string());
                Ok(())
            }
        })),
    );
    let mut options = AgentOptions::legacy(model.clone());
    options.streaming_model = Some(model);
    options.events = Some(sink.clone());
    options.middleware.push(Box::new(after));
    let error = Agent::new(options)
        .expect("agent")
        .run_stream(&Session::new("s1"), "go", &mut |_| {
            Err(praxo_core::errors::PraxoError::new(
                "CALLBACK",
                "callback failed",
            ))
        })
        .expect_err("callback failure");
    assert_eq!(error.code, "CALLBACK");
    assert_eq!(calls.lock().expect("calls").as_slice(), &["after".to_string()]);
    assert_eq!(
        sink.types.lock().expect("sink").as_slice(),
        &["run.started".to_string(), "run.failed".to_string()]
    );
}

#[test]
fn sse_stream_rejects_truncation_and_half_packets() {
    let truncated = "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n";
    let error = praxo_core::openai_compat::parse_stream(Cursor::new(truncated), &mut |_| Ok(()))
        .expect_err("truncated");
    assert_eq!(error.code, "MODEL_STREAM");
    let half = "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\ndata: {\"choices\"";
    let error = praxo_core::openai_compat::parse_stream(Cursor::new(half), &mut |_| Ok(()))
        .expect_err("half packet");
    assert_eq!(error.code, "MODEL_STREAM");
    let complete =
        "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\ndata: [DONE]\n\n";
    let response = praxo_core::openai_compat::parse_stream(Cursor::new(complete), &mut |_| Ok(()))
        .expect("complete");
    assert_eq!(response.message.content.as_deref(), Some("hi"));
}

struct NeverModel;

impl Model for NeverModel {
    fn generate(&self, _request: &Request) -> praxo_core::errors::Result<Response> {
        Err(praxo_core::errors::PraxoError::new("NO_MODEL", "not used"))
    }
}

#[test]
fn require_policy_rejects_missing_policy() {
    let mut options = AgentOptions::legacy(Arc::new(NeverModel));
    options.require_policy = true;
    let error = match Agent::new(options) {
        Ok(_) => panic!("policy required"),
        Err(error) => error,
    };
    assert_eq!(error.code, "AGENT_INVALID_OPTIONS");
    assert!(error.message.contains("require policy"));
}

#[test]
fn require_tool_scope_rejects_empty_scope() {
    let mut options = AgentOptions::legacy(Arc::new(NeverModel));
    options.require_tool_scope = true;
    let error = match Agent::new(options) {
        Ok(_) => panic!("scope required"),
        Err(error) => error,
    };
    assert_eq!(error.code, "AGENT_INVALID_OPTIONS");
    assert!(error.message.contains("require tool scope"));
}

type CorrelationLog = Arc<Mutex<Vec<praxo_core::execution::ExecutionCorrelation>>>;

fn record_correlation(log: &CorrelationLog) {
    let value = praxo_core::execution::current_correlation()
        .expect("correlation should be installed");
    log.lock().expect("correlation log").push(value);
}

struct CorrelationPolicy {
    seen: CorrelationLog,
}

impl Hook for CorrelationPolicy {
    fn authorize(&self, _action: &Action) -> praxo_core::errors::Result<Decision> {
        record_correlation(&self.seen);
        Ok(Decision::allow("ok"))
    }
}

struct CorrelationMiddleware {
    seen: CorrelationLog,
}

impl Middleware for CorrelationMiddleware {
    fn before_run(&self, _state: &RunState) -> praxo_core::errors::Result<()> {
        record_correlation(&self.seen);
        Ok(())
    }

    fn before_tool(
        &self,
        _call: &mut MiddlewareToolCall,
    ) -> praxo_core::errors::Result<()> {
        record_correlation(&self.seen);
        Ok(())
    }

    fn after_run(
        &self,
        _result: Option<&mut RunResult>,
        _error: Option<&praxo_core::errors::PraxoError>,
    ) -> praxo_core::errors::Result<()> {
        record_correlation(&self.seen);
        Ok(())
    }
}

struct CorrelationTool {
    seen: CorrelationLog,
}

impl Tool for CorrelationTool {
    fn name(&self) -> &str {
        "echo"
    }

    fn description(&self) -> &str {
        "Echo"
    }

    fn invoke(
        &self,
        args: &Map<String, Value>,
    ) -> praxo_core::errors::Result<Value> {
        record_correlation(&self.seen);
        Ok(Value::Object(args.clone()))
    }
}

struct CorrelationToolModel {
    seen: CorrelationLog,
    calls: Mutex<usize>,
}

impl Model for CorrelationToolModel {
    fn generate(
        &self,
        _request: &Request,
    ) -> praxo_core::errors::Result<Response> {
        record_correlation(&self.seen);
        let mut calls = self.calls.lock().expect("calls");
        *calls += 1;
        if *calls == 1 {
            Ok(Response {
                message: Message::assistant(
                    "",
                    vec![ToolCall {
                        id: "c1".to_string(),
                        name: "echo".to_string(),
                        arguments: Map::from_iter([("text".to_string(), json!("hi"))]),
                    }],
                ),
                usage: Usage::default(),
                finish_reason: None,
            })
        } else {
            Ok(done_response())
        }
    }
}

struct CorrelationModel {
    seen: CorrelationLog,
    after_child: CorrelationLog,
    child: Option<Arc<Agent>>,
    fail: bool,
}

impl Model for CorrelationModel {
    fn generate(
        &self,
        _request: &Request,
    ) -> praxo_core::errors::Result<Response> {
        record_correlation(&self.seen);
        if self.fail {
            return Err(praxo_core::errors::PraxoError::new(
                "MODEL_ERROR",
                "correlation failure",
            ));
        }
        if let Some(child) = &self.child {
            let _ = child.run(&Session::new("child-session"), "child");
            record_correlation(&self.after_child);
        }
        Ok(done_response())
    }
}

#[test]
fn correlation_visible_across_boundaries() {
    assert!(praxo_core::execution::current_correlation().is_none());
    let model_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let policy_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let middleware_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let tool_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let model = Arc::new(CorrelationToolModel {
        seen: model_seen.clone(),
        calls: Mutex::new(0),
    });
    let mut registry = Registry::new();
    registry.register(Arc::new(CorrelationTool {
        seen: tool_seen.clone(),
    }));
    let mut options = AgentOptions::legacy(model);
    options.tools = Some(Arc::new(registry));
    options.scope = Some(ToolScope {
        mode: ToolScopeMode::Named,
        names: vec!["echo".to_string()],
    });
    options.policy = Some(Arc::new(CorrelationPolicy {
        seen: policy_seen.clone(),
    }));
    options.middleware.push(Box::new(CorrelationMiddleware {
        seen: middleware_seen.clone(),
    }));
    let result = Agent::new(options)
        .expect("agent")
        .run(&Session::new("s1"), "go")
        .expect("run");
    assert!(praxo_core::execution::current_correlation().is_none());
    assert!(!model_seen.lock().expect("model").is_empty());
    assert!(!policy_seen.lock().expect("policy").is_empty());
    assert!(!middleware_seen.lock().expect("middleware").is_empty());
    assert!(!tool_seen.lock().expect("tool").is_empty());
    let expected = praxo_core::execution::ExecutionCorrelation {
        run_id: result.run_id.clone(),
        root_run_id: result.run_id.clone(),
        parent_run_id: String::new(),
        session_id: "s1".to_string(),
    };
    for log in [&model_seen, &policy_seen, &middleware_seen, &tool_seen] {
        for seen in log.lock().expect("log").iter() {
            assert_eq!(seen, &expected);
        }
    }
}

#[test]
fn correlation_nested_runs_and_error_restoration() {
    let child_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let child_after: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let child_model = Arc::new(CorrelationModel {
        seen: child_seen.clone(),
        after_child: child_after.clone(),
        child: None,
        fail: false,
    });
    let child = Arc::new(
        Agent::new(AgentOptions::legacy(child_model)).expect("child agent"),
    );
    let parent_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let parent_after: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let parent_model = Arc::new(CorrelationModel {
        seen: parent_seen.clone(),
        after_child: parent_after.clone(),
        child: Some(child),
        fail: false,
    });
    let parent_result = Agent::new(AgentOptions::legacy(parent_model))
        .expect("parent agent")
        .run(&Session::new("parent-session"), "go")
        .expect("parent run");
    assert!(praxo_core::execution::current_correlation().is_none());
    let parent_entry = parent_seen.lock().expect("parent seen")[0].clone();
    assert_eq!(parent_entry.run_id, parent_result.run_id);
    assert_eq!(parent_entry.root_run_id, parent_result.run_id);
    assert_eq!(parent_entry.parent_run_id, "");
    assert_eq!(parent_entry.session_id, "parent-session");
    assert_eq!(
        parent_after.lock().expect("parent after")[0],
        parent_entry
    );
    let child_entry = child_seen.lock().expect("child seen")[0].clone();
    assert_ne!(child_entry.run_id, parent_result.run_id);
    assert!(!child_entry.run_id.is_empty());
    assert_eq!(child_entry.root_run_id, parent_result.run_id);
    assert_eq!(child_entry.parent_run_id, parent_result.run_id);
    assert_eq!(child_entry.session_id, "child-session");

    let fail_model = Arc::new(CorrelationModel {
        seen: Arc::new(Mutex::new(Vec::new())),
        after_child: Arc::new(Mutex::new(Vec::new())),
        child: None,
        fail: true,
    });
    let error = Agent::new(AgentOptions::legacy(fail_model))
        .expect("fail agent")
        .run(&Session::new("s1"), "go")
        .expect_err("model failure");
    assert_eq!(error.code, "MODEL_ERROR");
    assert!(praxo_core::execution::current_correlation().is_none());
}

struct BlockingCorrelationModel {
    seen: CorrelationLog,
    ready: Arc<std::sync::Barrier>,
}

impl Model for BlockingCorrelationModel {
    fn generate(
        &self,
        _request: &Request,
    ) -> praxo_core::errors::Result<Response> {
        record_correlation(&self.seen);
        self.ready.wait();
        Ok(done_response())
    }
}

#[test]
fn concurrent_runs_keep_distinct_correlation() {
    let barrier = Arc::new(std::sync::Barrier::new(2));
    let first_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let second_seen: CorrelationLog = Arc::new(Mutex::new(Vec::new()));
    let first_model = Arc::new(BlockingCorrelationModel {
        seen: first_seen.clone(),
        ready: barrier.clone(),
    });
    let second_model = Arc::new(BlockingCorrelationModel {
        seen: second_seen.clone(),
        ready: barrier.clone(),
    });
    let first = std::thread::spawn(move || {
        let options = AgentOptions::legacy(first_model);
        Agent::new(options)
            .expect("first agent")
            .run(&Session::new("a"), "go")
            .expect("first run")
    });
    let second = std::thread::spawn(move || {
        let options = AgentOptions::legacy(second_model);
        Agent::new(options)
            .expect("second agent")
            .run(&Session::new("b"), "go")
            .expect("second run")
    });
    let first_result = first.join().expect("first join");
    let second_result = second.join().expect("second join");
    assert_ne!(first_result.run_id, second_result.run_id);
    let first_entry = first_seen.lock().expect("first")[0].clone();
    let second_entry = second_seen.lock().expect("second")[0].clone();
    assert_eq!(first_entry.run_id, first_result.run_id);
    assert_eq!(first_entry.session_id, "a");
    assert_eq!(first_entry.root_run_id, first_result.run_id);
    assert_eq!(second_entry.run_id, second_result.run_id);
    assert_eq!(second_entry.session_id, "b");
    assert_eq!(second_entry.root_run_id, second_result.run_id);
}
