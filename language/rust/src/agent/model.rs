use crate::errors::{PraxoError, Result};
use crate::middleware::ModelHandler;
use crate::model::{Request, Response};

use super::Agent;

impl Agent {
    pub(super) fn generate(&self, request: &Request) -> Result<Response> {
        let model = self.options.model.clone();
        self.generate_with_handler(request, Box::new(move |req| model.generate(req)))
    }

    fn generate_with_handler(
        &self,
        request: &Request,
        mut handler: ModelHandler,
    ) -> Result<Response> {
        for middleware in self.model_middleware.iter().rev() {
            handler = middleware(handler);
        }
        handler(request)
    }

    pub(super) fn generate_stream(
        &self,
        request: &Request,
        on_delta: &mut dyn FnMut(&str) -> Result<()>,
    ) -> Result<Response> {
        let model = self.options.streaming_model.clone().ok_or_else(|| {
            PraxoError::new("AGENT_STREAM", "agent: model does not support streaming")
        })?;
        if self.model_middleware.is_empty() {
            return model.generate_stream(request, on_delta);
        }
        std::thread::scope(|scope| {
            let (sender, receiver) = std::sync::mpsc::channel();
            scope.spawn(move || {
                let requests = sender.clone();
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    self.generate_with_handler(
                        request,
                        Box::new(move |req| {
                            let (reply, answer) = std::sync::mpsc::sync_channel(0);
                            requests
                                .send(StreamEvent::Generate(req.clone(), reply))
                                .map_err(|_| {
                                    PraxoError::new("AGENT_STREAM", "agent: stream receiver closed")
                                })?;
                            answer.recv().map_err(|_| {
                                PraxoError::new("AGENT_STREAM", "agent: stream receiver closed")
                            })?
                        }),
                    )
                }));
                let _ = sender.send(StreamEvent::Finished(result));
            });
            let mut callback_error: Option<PraxoError> = None;
            loop {
                match receiver.recv().expect("stream worker completion") {
                    StreamEvent::Generate(request, reply) => {
                        let result = match &callback_error {
                            Some(error) => Err(error.clone()),
                            None => model.generate_stream(&request, &mut |delta| {
                                if let Some(error) = &callback_error {
                                    return Err(error.clone());
                                }
                                let result = on_delta(delta);
                                if let Err(error) = &result {
                                    callback_error = Some(error.clone());
                                }
                                result
                            }),
                        };
                        let _ = reply.send(callback_error.clone().map_or(result, Err));
                    }
                    StreamEvent::Finished(result) => {
                        let result =
                            result.unwrap_or_else(|panic| std::panic::resume_unwind(panic));
                        return callback_error.map_or(result, Err);
                    }
                }
            }
        })
    }
}

enum StreamEvent {
    Generate(Request, std::sync::mpsc::SyncSender<Result<Response>>),
    Finished(std::thread::Result<Result<Response>>),
}
