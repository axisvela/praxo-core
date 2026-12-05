use std::cell::RefCell;
use std::rc::Rc;
use std::sync::{Arc, Mutex};

use praxo_core::agent::{Agent, AgentOptions, Session};
use praxo_core::errors::{PraxoError, Result};
use praxo_core::middleware::{fallback_with_content, ModelHandler, ModelMiddleware};
use praxo_core::model::{Message, Model, Request, Response, StreamingModel};

struct RecordingModel {
    trace: Arc<Mutex<Vec<String>>>,
    failure: bool,
    caller: std::thread::ThreadId,
}

impl RecordingModel {
    fn response(&self, request: &Request, mode: &str) -> Result<Response> {
        assert_eq!(std::thread::current().id(), self.caller);
        self.trace.lock().unwrap().push(mode.to_string());
        if self.failure {
            return Err(PraxoError::new("MODEL_FAILURE", "provider failed"));
        }
        Ok(Response {
            message: Message::assistant(
                request.messages.last().unwrap().content.clone().unwrap(),
                Vec::new(),
            ),
            ..Response::default()
        })
    }
}

impl Model for RecordingModel {
    fn generate(&self, request: &Request) -> Result<Response> {
        self.response(request, "generate")
    }
}

impl StreamingModel for RecordingModel {
    fn generate_stream(
        &self,
        request: &Request,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<Response> {
        let response = self.response(request, "stream")?;
        on_delta("first")?;
        self.trace.lock().unwrap().push("acknowledged".to_string());
        on_delta("second")?;
        Ok(response)
    }
}

fn wrapper(name: &'static str, trace: Arc<Mutex<Vec<String>>>) -> ModelMiddleware {
    Box::new(move |next| {
        let trace = trace.clone();
        Box::new(move |request| {
            trace.lock().unwrap().push(format!("{name}:before"));
            let mut request = request.clone();
            request
                .messages
                .last_mut()
                .unwrap()
                .content
                .as_mut()
                .unwrap()
                .push_str(name);
            let mut response = next(&request)?;
            trace.lock().unwrap().push(format!("{name}:after"));
            response.message.content.as_mut().unwrap().push_str(name);
            Ok(response)
        })
    })
}

fn options(trace: Arc<Mutex<Vec<String>>>, failure: bool) -> AgentOptions {
    let model = Arc::new(RecordingModel {
        trace,
        failure,
        caller: std::thread::current().id(),
    });
    let mut options = AgentOptions::legacy(model.clone());
    options.streaming_model = Some(model);
    options
}

#[test]
fn streaming_and_generate_share_wrapper_order_and_edits() {
    for streaming in [false, true] {
        let trace = Arc::new(Mutex::new(Vec::new()));
        let mut options = options(trace.clone(), false);
        options.model_middleware = vec![wrapper("A", trace.clone()), wrapper("B", trace.clone())];
        let agent = Agent::new(options).unwrap();
        let deltas = Rc::new(RefCell::new(Vec::new()));
        let callback_deltas = deltas.clone();
        let caller = std::thread::current().id();
        let mut callback = move |delta: &str| {
            assert_eq!(std::thread::current().id(), caller);
            callback_deltas.borrow_mut().push(delta.to_string());
            Ok(())
        };
        let session = Session::new("session");
        let result = if streaming {
            agent.run_stream(&session, "prompt", &mut callback)
        } else {
            agent.run(&session, "prompt")
        }
        .unwrap();
        assert_eq!(result.output, "promptABBA");
        let expected = if streaming {
            vec![
                "A:before",
                "B:before",
                "stream",
                "acknowledged",
                "B:after",
                "A:after",
            ]
        } else {
            vec!["A:before", "B:before", "generate", "B:after", "A:after"]
        };
        assert_eq!(*trace.lock().unwrap(), expected);
        assert_eq!(
            *deltas.borrow(),
            if streaming {
                vec!["first", "second"]
            } else {
                vec![]
            }
        );
    }
}

#[test]
fn stream_wrapper_can_short_circuit_without_calling_either_model_path() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace.clone(), false);
    options.model_middleware.push(Box::new(|_| {
        Box::new(|_| {
            Ok(Response {
                message: Message::assistant("cached", Vec::new()),
                ..Response::default()
            })
        })
    }));
    let result = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            panic!("unexpected delta")
        })
        .unwrap();
    assert_eq!(result.output, "cached");
    assert!(trace.lock().unwrap().is_empty());
}

#[test]
fn stream_propagates_wrapper_errors_before_and_after_generation() {
    for after in [false, true] {
        let trace = Arc::new(Mutex::new(Vec::new()));
        let mut options = options(trace.clone(), false);
        options.model_middleware.push(Box::new(move |next| {
            Box::new(move |request| {
                if after {
                    next(request)?;
                }
                Err(PraxoError::new("WRAPPER_FAILURE", "wrapper failed"))
            })
        }));
        let mut deltas = Vec::new();
        let error = Agent::new(options)
            .unwrap()
            .run_stream(&Session::new("session"), "prompt", &mut |delta| {
                deltas.push(delta.to_string());
                Ok(())
            })
            .unwrap_err();
        assert_eq!(error.code, "WRAPPER_FAILURE");
        assert_eq!(error.message, "wrapper failed");
        assert_eq!(
            *trace.lock().unwrap(),
            if after {
                vec!["stream", "acknowledged"]
            } else {
                vec![]
            }
        );
        assert_eq!(deltas.len(), if after { 2 } else { 0 });
    }
}

#[test]
fn stream_model_errors_reach_wrappers_without_implicit_nonstream_fallback() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace.clone(), true);
    let observed = Arc::new(Mutex::new(None));
    let seen = observed.clone();
    options.model_middleware.push(Box::new(move |next| {
        let seen = seen.clone();
        Box::new(move |request| {
            let error = next(request).unwrap_err();
            *seen.lock().unwrap() = Some(error.code);
            Err(error)
        })
    }));
    let error = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            panic!("unexpected delta")
        })
        .unwrap_err();
    assert_eq!(error.code, "MODEL_FAILURE");
    assert_eq!(error.message, "provider failed");
    assert_eq!(*observed.lock().unwrap(), Some("MODEL_FAILURE"));
    assert_eq!(*trace.lock().unwrap(), vec!["stream"]);
}

#[test]
fn callback_error_survives_wrapper_recovery_and_repeated_next_calls() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace.clone(), false);
    let errors = Arc::new(Mutex::new(Vec::new()));
    let seen = errors.clone();
    options.model_middleware.push(Box::new(move |next| {
        let seen = seen.clone();
        Box::new(move |request| {
            for _ in 0..2 {
                let error = next(request).unwrap_err();
                seen.lock().unwrap().push((error.code, error.message));
            }
            Ok(Response {
                message: Message::assistant("recovered", Vec::new()),
                ..Response::default()
            })
        })
    }));
    let mut callbacks = 0;
    let error = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            callbacks += 1;
            Err(PraxoError::new("CALLBACK_FAILURE", "consumer stopped"))
        })
        .unwrap_err();
    assert_eq!(error.code, "CALLBACK_FAILURE");
    assert_eq!(error.message, "consumer stopped");
    assert_eq!(callbacks, 1);
    assert_eq!(
        *errors.lock().unwrap(),
        vec![
            ("CALLBACK_FAILURE", "consumer stopped".to_string()),
            ("CALLBACK_FAILURE", "consumer stopped".to_string()),
        ]
    );
    assert_eq!(*trace.lock().unwrap(), vec!["stream"]);
}

#[test]
fn explicit_fallback_runs_for_stream_provider_failure() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace.clone(), true);
    options
        .model_middleware
        .push(fallback_with_content("fallback".to_string()));
    let result = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            panic!("unexpected delta")
        })
        .unwrap();
    assert_eq!(result.output, "fallback");
    assert_eq!(*trace.lock().unwrap(), vec!["stream"]);
}

#[test]
fn missing_streaming_model_does_not_use_generate() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace.clone(), false);
    options.streaming_model = None;
    let error = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            panic!("unexpected delta")
        })
        .unwrap_err();
    assert_eq!(error.code, "AGENT_STREAM");
    assert!(trace.lock().unwrap().is_empty());
}

#[test]
fn stream_wrapper_panic_unwinds_without_waiting_for_deltas() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace, false);
    options
        .model_middleware
        .push(Box::new(|_| panic!("wrapper panic")));
    let agent = Agent::new(options).unwrap();
    let panic = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        agent.run_stream(&Session::new("session"), "prompt", &mut |_| Ok(()))
    }))
    .unwrap_err();
    assert_eq!(panic.downcast_ref::<&str>(), Some(&"wrapper panic"));
}

#[test]
fn callback_panic_disconnects_the_worker_and_unwinds() {
    for wrapped in [false, true] {
        let trace = Arc::new(Mutex::new(Vec::new()));
        let mut options = options(trace.clone(), false);
        if wrapped {
            options.model_middleware.push(wrapper("A", trace.clone()));
        }
        let agent = Agent::new(options).unwrap();
        let panic = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            agent.run_stream(&Session::new("session"), "prompt", &mut |_| {
                panic!("callback panic")
            })
        }))
        .unwrap_err();
        assert_eq!(panic.downcast_ref::<&str>(), Some(&"callback panic"));
        assert_eq!(
            *trace.lock().unwrap(),
            if wrapped {
                vec!["A:before", "stream"]
            } else {
                vec!["stream"]
            }
        );
    }
}

#[test]
fn explicit_fallback_cannot_hide_callback_failure() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let mut options = options(trace.clone(), false);
    options
        .model_middleware
        .push(fallback_with_content("fallback".to_string()));
    let error = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            Err(PraxoError::new("CALLBACK_FAILURE", "consumer stopped"))
        })
        .unwrap_err();
    assert_eq!(error.code, "CALLBACK_FAILURE");
    assert_eq!(error.message, "consumer stopped");
    assert_eq!(*trace.lock().unwrap(), vec!["stream"]);
}

#[test]
fn no_wrappers_streams_directly_on_the_caller_thread() {
    let trace = Arc::new(Mutex::new(Vec::new()));
    let agent = Agent::new(options(trace.clone(), false)).unwrap();
    let deltas = Rc::new(RefCell::new(Vec::new()));
    let caller = std::thread::current().id();
    let result = agent
        .run_stream(&Session::new("session"), "prompt", &mut |delta| {
            assert_eq!(std::thread::current().id(), caller);
            deltas.borrow_mut().push(delta.to_string());
            Ok(())
        })
        .unwrap();
    assert_eq!(result.output, "prompt");
    assert_eq!(*trace.lock().unwrap(), vec!["stream", "acknowledged"]);
    assert_eq!(*deltas.borrow(), vec!["first", "second"]);
}

#[test]
fn retained_next_after_completion_error_or_panic_cannot_enter_provider() {
    for outcome in ["success", "error", "panic"] {
        let trace = Arc::new(Mutex::new(Vec::new()));
        let retained: Arc<Mutex<Option<Arc<ModelHandler>>>> = Arc::new(Mutex::new(None));
        let saved = retained.clone();
        let mut options = options(trace.clone(), false);
        options.model_middleware.push(Box::new(move |next| {
            let next = Arc::new(next);
            *saved.lock().unwrap() = Some(next.clone());
            Box::new(move |request| next(request))
        }));
        let agent = Agent::new(options).unwrap();
        let mut callbacks = 0;
        let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            agent.run_stream(&Session::new("session"), "prompt", &mut |_| {
                callbacks += 1;
                match outcome {
                    "error" => Err(PraxoError::new("CALLBACK_FAILURE", "consumer stopped")),
                    "panic" => panic!("callback panic"),
                    _ => Ok(()),
                }
            })
        }));
        match outcome {
            "error" => assert_eq!(result.unwrap().unwrap_err().code, "CALLBACK_FAILURE"),
            "panic" => assert_eq!(
                result.unwrap_err().downcast_ref::<&str>(),
                Some(&"callback panic")
            ),
            _ => assert_eq!(result.unwrap().unwrap().output, "prompt"),
        }
        let before = trace.lock().unwrap().clone();
        let next = retained.lock().unwrap().take().unwrap();
        let error = next(&Request::default()).unwrap_err();
        assert_eq!(error.code, "AGENT_STREAM");
        assert_eq!(error.message, "agent: stream receiver closed");
        assert_eq!(*trace.lock().unwrap(), before);
        assert_eq!(callbacks, if outcome == "success" { 2 } else { 1 });
    }
}

struct IgnoringCallbackModel;

impl Model for IgnoringCallbackModel {
    fn generate(&self, _: &Request) -> Result<Response> {
        panic!("unexpected nonstream call")
    }
}

impl StreamingModel for IgnoringCallbackModel {
    fn generate_stream(
        &self,
        _: &Request,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<Response> {
        assert_eq!(on_delta("first").unwrap_err().code, "CALLBACK_FAILURE");
        assert_eq!(on_delta("second").unwrap_err().code, "CALLBACK_FAILURE");
        Ok(Response::default())
    }
}

#[test]
fn callback_error_survives_provider_ignoring_it() {
    let model = Arc::new(IgnoringCallbackModel);
    let mut options = AgentOptions::legacy(model.clone());
    options.streaming_model = Some(model);
    options.model_middleware.push(Box::new(|next| next));
    let mut callbacks = 0;
    let error = Agent::new(options)
        .unwrap()
        .run_stream(&Session::new("session"), "prompt", &mut |_| {
            callbacks += 1;
            Err(PraxoError::new("CALLBACK_FAILURE", "consumer stopped"))
        })
        .unwrap_err();
    assert_eq!(error.code, "CALLBACK_FAILURE");
    assert_eq!(error.message, "consumer stopped");
    assert_eq!(callbacks, 1);
}
