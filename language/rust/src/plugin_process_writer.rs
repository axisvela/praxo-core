use std::io::Write;
use std::process::ChildStdin;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, SyncSender};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use super::ProcessError;

pub(super) struct ProcessWriter {
    sender: Option<SyncSender<Vec<u8>>>,
    results: Receiver<std::io::Result<()>>,
    worker: Option<JoinHandle<()>>,
}

impl ProcessWriter {
    pub(super) fn new(mut stdin: ChildStdin) -> Self {
        let (sender, frames) = mpsc::sync_channel::<Vec<u8>>(1);
        let (results, receiver) = mpsc::sync_channel(1);
        let worker = thread::spawn(move || {
            while let Ok(frame) = frames.recv() {
                let result = stdin
                    .write_all(&frame)
                    .and_then(|_| stdin.write_all(b"\n"))
                    .and_then(|_| stdin.flush());
                let failed = result.is_err();
                if results.try_send(result).is_err() || failed {
                    break;
                }
            }
        });
        Self {
            sender: Some(sender),
            results: receiver,
            worker: Some(worker),
        }
    }

    pub(super) fn write(&self, frame: Vec<u8>, deadline: Instant) -> Result<(), ProcessError> {
        let sender = self.sender.as_ref().ok_or_else(|| {
            ProcessError::new("INTERNAL", "plugin: request writer unavailable")
        })?;
        sender.try_send(frame).map_err(|error| {
            ProcessError::new(
                "INTERNAL",
                format!("plugin: request writer unavailable: {error}"),
            )
        })?;
        match self
            .results
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
        {
            Ok(result) => result.map_err(|error| ProcessError::new("INTERNAL", error.to_string())),
            Err(RecvTimeoutError::Timeout) => {
                Err(ProcessError::new("TIMEOUT", "plugin: invocation timed out"))
            }
            Err(RecvTimeoutError::Disconnected) => Err(ProcessError::new(
                "INTERNAL",
                "plugin: request writer exited",
            )),
        }
    }

    pub(super) fn try_write(&self, frame: Vec<u8>) {
        if let Some(sender) = self.sender.as_ref() {
            let _ = sender.try_send(frame);
        }
    }

    pub(super) fn close(&mut self) {
        self.sender.take();
    }

    pub(super) fn shutdown(&mut self, timeout: Duration) {
        self.close();
        let deadline = Instant::now() + timeout;
        while !self.is_finished() && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(1));
        }
        if self.is_finished() {
            if let Some(worker) = self.worker.take() {
                let _ = worker.join();
            }
        }
    }

    pub(super) fn is_finished(&self) -> bool {
        match self.worker.as_ref() {
            Some(worker) => worker.is_finished(),
            None => true,
        }
    }
}

impl Drop for ProcessWriter {
    fn drop(&mut self) {
        self.close();
        if let Some(worker) = self.worker.take() {
            if worker.is_finished() {
                let _ = worker.join();
            }
        }
    }
}
