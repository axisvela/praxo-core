use std::io::Cursor;
use std::sync::{Arc, Mutex};

use serde_json::json;

use super::super::StreamLimits;
use super::*;
use crate::model::{Request, ToolSpec};

struct FakeTransport {
    response: Value,
    payloads: Arc<Mutex<Vec<Value>>>,
    stream: Option<String>,
}

impl OpenAICompatTransport for FakeTransport {
    fn send_json(
        &self,
        _url: &str,
        _headers: &[(&str, String)],
        payload: &Value,
    ) -> Result<Value> {
        self.payloads.lock().unwrap().push(payload.clone());
        Ok(self.response.clone())
    }

    fn send_stream(
        &self,
        _url: &str,
        _headers: &[(&str, String)],
        payload: &Value,
    ) -> Result<Box<dyn BufRead + Send>> {
        self.payloads.lock().unwrap().push(payload.clone());
        Ok(Box::new(Cursor::new(
            self.stream.clone().unwrap_or_default().into_bytes(),
        )))
    }
}

fn config() -> OpenAICompatConfig {
    OpenAICompatConfig {
        base_url: "http://localhost:11434/v1".to_string(),
        api_key: String::new(),
        model: "qwen3.5:4b".to_string(),
        timeout_secs: 60,
        include_usage: true,
    }
}

#[test]
fn generate_maps_tool_calls_and_usage() {
    let payloads = Arc::new(Mutex::new(Vec::new()));
    let transport = FakeTransport {
        response: json!({
            "choices": [{
                "message": {
                    "role": "assistant",
                    "content": null,
                    "tool_calls": [{
                        "id": "call-1",
                        "function": {"name": "get_time", "arguments": "{\"zone\":\"utc\"}"}
                    }]
                },
                "finish_reason": "tool_calls"
            }],
            "usage": {"prompt_tokens": 7, "completion_tokens": 3}
        }),
        payloads: payloads.clone(),
        stream: None,
    };
    let model = OpenAICompatible::new(config(), transport);
    let mut request = Request::default();
    request.tools.push(ToolSpec {
        name: "get_time".to_string(),
        description: "Get the time.".to_string(),
        parameters: Some(
            json!({"type": "object", "properties": {}})
                .as_object()
                .cloned()
                .unwrap(),
        ),
        risk: None,
    });

    let response = model.generate(&request).expect("generate");

    assert_eq!(response.message.tool_calls.len(), 1);
    assert_eq!(response.message.tool_calls[0].name, "get_time");
    assert_eq!(response.message.tool_calls[0].arguments["zone"], "utc");
    assert_eq!(response.usage.input_tokens, 7);
    assert_eq!(response.usage.output_tokens, 3);
    let payload = payloads.lock().unwrap().remove(0);
    assert_eq!(
        payload["tools"][0]["function"]["parameters"]["type"],
        "object"
    );
}

#[test]
fn generate_stream_reports_deltas() {
    let payloads = Arc::new(Mutex::new(Vec::new()));
    let transport = FakeTransport {
        response: json!({}),
        payloads: payloads.clone(),
        stream: Some(
            "data: {\"choices\":[{\"delta\":{\"content\":\"hel\"}}]}\n\
             data: {\"choices\":[{\"delta\":{\"content\":\"lo\"}}]}\n\
             data: [DONE]\n"
                .to_string(),
        ),
    };
    let model = OpenAICompatible::new(config(), transport);
    let mut deltas = Vec::new();
    let response = model
        .generate_stream(&Request::default(), &mut |delta| {
            deltas.push(delta.to_string());
            Ok(())
        })
        .expect("stream");

    assert_eq!(deltas, vec!["hel", "lo"]);
    assert_eq!(response.message.content.as_deref(), Some("hello"));
}

#[test]
fn generate_stream_accumulates_tool_calls() {
    let chunks = vec![
        json!({"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call-1","function":{"name":"get_time","arguments":"{\"zone\":"}}]}}]}),
        json!({"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"utc\"}"}}]},"finish_reason":"tool_calls"}]}),
        json!({"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":2}}),
    ];
    let mut stream = String::new();
    for chunk in chunks {
        stream.push_str("data: ");
        stream.push_str(&chunk.to_string());
        stream.push('\n');
    }
    stream.push_str("data: [DONE]\n");
    let transport = FakeTransport {
        response: json!({}),
        payloads: Arc::new(Mutex::new(Vec::new())),
        stream: Some(stream),
    };
    let model = OpenAICompatible::new(config(), transport);
    let response = model
        .generate_stream(&Request::default(), &mut |_| Ok(()))
        .expect("stream");

    assert_eq!(response.message.tool_calls.len(), 1);
    assert_eq!(response.message.tool_calls[0].id, "call-1");
    assert_eq!(response.message.tool_calls[0].name, "get_time");
    assert_eq!(response.message.tool_calls[0].arguments["zone"], "utc");
    assert_eq!(response.usage.input_tokens, 5);
    assert_eq!(response.usage.output_tokens, 2);
    assert!(response.usage.measured);
}

fn stream_with(chunks: Vec<Value>) -> String {
    let mut stream = String::new();
    for chunk in chunks {
        stream.push_str("data: ");
        stream.push_str(&chunk.to_string());
        stream.push('\n');
    }
    stream.push_str("data: [DONE]\n");
    stream
}

fn parse_with(stream: String, limits: StreamLimits) -> Result<Response> {
    let mut deltas = Vec::new();
    super::super::parse_stream_with_limits(
        Cursor::new(stream),
        &mut |delta| {
            deltas.push(delta.to_string());
            Ok(())
        },
        limits,
    )
}

#[test]
fn stream_requests_usage_and_tracks_measured_zero_and_missing() {
    let payloads = Arc::new(Mutex::new(Vec::new()));
    let transport = FakeTransport {
        response: json!({}),
        payloads: payloads.clone(),
        stream: Some(
            "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\
             data: {\"choices\":[],\"usage\":{\"prompt_tokens\":0,\"completion_tokens\":0}}\n\
             data: [DONE]\n"
                .to_string(),
        ),
    };
    let model = OpenAICompatible::new(config(), transport);
    let response = model
        .generate_stream(&Request::default(), &mut |_| Ok(()))
        .expect("stream");
    assert!(response.usage.measured);
    assert_eq!(response.usage.input_tokens, 0);
    assert_eq!(response.usage.output_tokens, 0);
    let payload = payloads.lock().unwrap().remove(0);
    assert_eq!(payload["stream"], true);
    assert_eq!(payload["stream_options"], json!({"include_usage": true}));
}

#[test]
fn stream_without_requested_usage_is_unknown() {
    let payloads = Arc::new(Mutex::new(Vec::new()));
    let transport = FakeTransport {
        response: json!({}),
        payloads: payloads.clone(),
        stream: Some(
            "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"},\"finish_reason\":\"stop\"}]}\n\
             data: [DONE]\n"
                .to_string(),
        ),
    };
    let mut cfg = config();
    cfg.include_usage = false;
    let model = OpenAICompatible::new(cfg, transport);
    let response = model
        .generate_stream(&Request::default(), &mut |_| Ok(()))
        .expect("stream");
    assert!(!response.usage.measured);
    assert_eq!(response.usage.input_tokens, 0);
    assert_eq!(response.usage.output_tokens, 0);
    let payload = payloads.lock().unwrap().remove(0);
    assert!(payload.get("stream_options").is_none());
}

#[test]
fn non_stream_usage_distinguishes_missing_and_zero() {
    let missing = OpenAICompatible::new(
        config(),
        FakeTransport {
            response: json!({"choices": [{"message": {"content": "hi"}}]}),
            payloads: Arc::new(Mutex::new(Vec::new())),
            stream: None,
        },
    )
    .generate(&Request::default())
    .expect("generate");
    assert!(!missing.usage.measured);
    let zero = OpenAICompatible::new(
        config(),
        FakeTransport {
            response: json!({
                "choices": [{"message": {"content": "hi"}}],
                "usage": {"prompt_tokens": 0, "completion_tokens": 0}
            }),
            payloads: Arc::new(Mutex::new(Vec::new())),
            stream: None,
        },
    )
    .generate(&Request::default())
    .expect("generate");
    assert!(zero.usage.measured);
    assert_eq!(zero.usage.output_tokens, 0);
    for usage in [
        json!({"prompt_tokens": 3}),
        json!({"completion_tokens": 3}),
        json!({"prompt_tokens": -1, "completion_tokens": 2}),
        json!({"prompt_tokens": true, "completion_tokens": 2}),
        json!({"prompt_tokens": 3.5, "completion_tokens": 2}),
    ] {
        let response = OpenAICompatible::new(
            config(),
            FakeTransport {
                response: json!({
                    "choices": [{"message": {"content": "hi"}}],
                    "usage": usage
                }),
                payloads: Arc::new(Mutex::new(Vec::new())),
                stream: None,
            },
        )
        .generate(&Request::default())
        .expect("generate");
        assert!(!response.usage.measured, "partial/invalid usage: {usage}");
    }
}

#[test]
fn stream_tool_budget_accepts_exact_boundary_and_rejects_over_budget() {
    let chunk = json!({
        "choices": [{
            "delta": {"tool_calls": [{
                "index": 0,
                "id": "abc",
                "function": {"name": "def", "arguments": "{}"}
            }]},
            "finish_reason": "tool_calls"
        }]
    });
    let limits = StreamLimits {
        max_tool_calls: 4,
        max_tool_metadata_bytes: 8,
    };
    let response = parse_with(stream_with(vec![chunk.clone()]), limits).expect("boundary");
    assert_eq!(response.message.tool_calls.len(), 1);
    assert_eq!(response.message.tool_calls[0].id, "abc");
    let error = parse_with(
        stream_with(vec![chunk]),
        StreamLimits {
            max_tool_calls: 4,
            max_tool_metadata_bytes: 7,
        },
    )
    .expect_err("over budget");
    assert_eq!(error.code, "MODEL_STREAM");
    assert!(error.message.contains("tool metadata exceeds limit"));
}

#[test]
fn stream_tool_budget_counts_ids_names_and_cumulative_arguments() {
    let id_error = super::super::parse_stream_with_limits(
        Cursor::new(stream_with(vec![json!({
            "choices": [{"delta": {"tool_calls": [{
                "index": 0,
                "id": "abcd",
                "function": {"name": "n", "arguments": ""}
            }]}, "finish_reason": "stop"}]
        })])),
        &mut |_| Ok(()),
        StreamLimits {
            max_tool_calls: 4,
            max_tool_metadata_bytes: 3,
        },
    )
    .expect_err("id budget");
    assert!(id_error.message.contains("tool metadata exceeds limit"));
    let name_error = super::super::parse_stream_with_limits(
        Cursor::new(stream_with(vec![json!({
            "choices": [{"delta": {"tool_calls": [{
                "index": 0,
                "id": "a",
                "function": {"name": "bcd", "arguments": ""}
            }]}, "finish_reason": "stop"}]
        })])),
        &mut |_| Ok(()),
        StreamLimits {
            max_tool_calls: 4,
            max_tool_metadata_bytes: 3,
        },
    )
    .expect_err("name budget");
    assert!(name_error.message.contains("tool metadata exceeds limit"));
    let args_error = parse_with(
        stream_with(vec![
            json!({"choices": [{"delta": {"tool_calls": [{
                "index": 0,
                "id": "a",
                "function": {"name": "b", "arguments": "12"}
            }]}}]}),
            json!({"choices": [{"delta": {"tool_calls": [{
                "index": 0,
                "function": {"arguments": "3"}
            }]}, "finish_reason": "stop"}]}),
        ]),
        StreamLimits {
            max_tool_calls: 4,
            max_tool_metadata_bytes: 4,
        },
    )
    .expect_err("cumulative args budget");
    assert!(args_error.message.contains("tool metadata exceeds limit"));
}

#[test]
fn stream_tool_index_boundary_sparse_and_out_of_range() {
    let call = |index: u64| {
        json!({"choices": [{"delta": {"tool_calls": [{
            "index": index,
            "id": format!("c{index}"),
            "function": {"name": "f", "arguments": "{}"}
        }]}, "finish_reason": "tool_calls"}]})
    };
    let boundary = parse_with(
        stream_with((0..4).map(call).collect()),
        StreamLimits {
            max_tool_calls: 4,
            max_tool_metadata_bytes: 1024,
        },
    )
    .expect("valid boundary");
    assert_eq!(boundary.message.tool_calls.len(), 4);
    let sparse = parse_with(
        stream_with(vec![call(1000)]),
        StreamLimits::default(),
    )
    .expect("sparse index");
    assert_eq!(sparse.message.tool_calls.len(), 1);
    assert_eq!(sparse.message.tool_calls[0].id, "c1000");
    let out_of_range = parse_with(
        stream_with(vec![call(4)]),
        StreamLimits {
            max_tool_calls: 4,
            max_tool_metadata_bytes: 1024,
        },
    )
    .expect_err("out of range");
    assert!(out_of_range.message.contains("index out of range"));
    let default_out_of_range =
        parse_with(stream_with(vec![call(1024)]), StreamLimits::default())
            .expect_err("default out of range");
    assert!(default_out_of_range
        .message
        .contains("index out of range"));
}

#[test]
fn stream_tool_rejects_invalid_index() {
    for index in [json!(-1), json!("0"), json!(1.5), json!(null)] {
        let stream = stream_with(vec![json!({
            "choices": [{"delta": {"tool_calls": [{
                "index": index,
                "id": "c1",
                "function": {"name": "f", "arguments": "{}"}
            }]}, "finish_reason": "stop"}]
        })]);
        let error = parse_with(stream, StreamLimits::default())
            .expect_err("invalid index");
        assert_eq!(error.code, "MODEL_STREAM");
        assert!(error.message.contains("invalid tool call index"));
    }
}
