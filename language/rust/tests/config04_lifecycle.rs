include!("support/config04_lifecycle.rs");

#[test]
fn preflight_lifecycle_cleanup_and_borrowed_resources() {
    let document = lifecycle_document(true);
    let raw = serde_json::to_vec(&document).unwrap();
    let bindings = LifecycleBindings::new(Flags::default());
    let (_, report) = config::assemble(&raw, &bindings, &options()).expect("lifecycle assembly");
    assert_eq!(bindings.opens.load(Ordering::SeqCst), 2);
    assert_eq!(bindings.closes.load(Ordering::SeqCst), 0);
    for _ in 0..4 {
        assert!(report.release().is_empty());
    }
    assert_eq!(bindings.closes.load(Ordering::SeqCst), 2);
    let events = bindings.events.lock().unwrap().clone();
    let tail = &events[events.len() - 4..];
    assert_eq!(
        tail,
        &[
            "cleanup:memory.vector.v1".to_string(),
            "cleanup:middleware.pii-redaction.v1".to_string(),
            "close:calendar.other.v1".to_string(),
            "close:calendar.remote.v1".to_string(),
        ]
    );

    let borrowed_doc = lifecycle_document(false);
    let borrowed_raw = serde_json::to_vec(&borrowed_doc).unwrap();
    let mut flags = Flags::default();
    flags.borrowed_remote = true;
    let borrowed = LifecycleBindings::new(flags);
    let (_, borrowed_report) =
        config::assemble(&borrowed_raw, &borrowed, &options()).expect("borrowed assembly");
    assert!(borrowed_report.release().is_empty());
    assert_eq!(borrowed.opens.load(Ordering::SeqCst), 1);
    assert_eq!(borrowed.closes.load(Ordering::SeqCst), 1);
    assert!(!borrowed
        .events
        .lock()
        .unwrap()
        .iter()
        .any(|event| event == "close:calendar.remote.v1"));

    for failure in [
        "server", "identity", "capability", "model", "tool", "policy",
        "extension-plan", "extension-verify", "extension-lifecycle", "ceiling",
    ] {
        let mut doc = lifecycle_document(true);
        let mut flags = Flags::default();
        let mut assembled_options = options();
        match failure {
            "server" => flags.absent_other = true,
            "identity" => flags.wrong_id_other = true,
            "capability" => flags.empty_caps_other = true,
            "model" => flags.model_fail = true,
            "tool" => flags.tool_fail = true,
            "policy" => flags.policy_fail = true,
            "extension-plan" => flags.fail_plan = true,
            "extension-verify" => flags.fail_verify = true,
            "extension-lifecycle" => flags.no_lifecycle = true,
            "ceiling" => {
                doc["agent"]["limits"] = json!({"maxSteps": 20});
                assembled_options.max_steps_ceiling = Some(4);
            }
            _ => unreachable!(),
        }
        let raw = serde_json::to_vec(&doc).unwrap();
        let bindings = LifecycleBindings::new(flags);
        let result = config::assemble(&raw, &bindings, &assembled_options);
        assert!(result.is_err(), "preflight failure accepted: {failure}");
        assert_eq!(bindings.opens.load(Ordering::SeqCst), 0, "{failure}");
        assert_eq!(bindings.closes.load(Ordering::SeqCst), 0, "{failure}");
        assert!(bindings.events.lock().unwrap().is_empty(), "{failure} side effects");
    }
}

#[test]
fn partial_open_cleanup_failure_and_timeout_are_bounded_and_idempotent() {
    let doc = lifecycle_document(false);
    let raw = serde_json::to_vec(&doc).unwrap();

    let mut flags = Flags::default();
    flags.partial_other = true;
    let partial = LifecycleBindings::new(flags);
    let error = config::assemble(&raw, &partial, &options()).err().expect("partial open must fail");
    assert_eq!(error.diagnostics[0].code, "CONFIG_BINDING_UNRESOLVED");
    assert_eq!(partial.opens.load(Ordering::SeqCst), 2);
    assert_eq!(partial.closes.load(Ordering::SeqCst), 2);

    let mut flags = Flags::default();
    flags.remote_close_fail = true;
    let cleanup = LifecycleBindings::new(flags);
    let (_, report) = config::assemble(&raw, &cleanup, &options()).expect("cleanup failure assembly");
    let first = report.release();
    assert!(has_code(&first, "CONFIG_CLEANUP_FAILED"));
    let second = report.release();
    assert!(has_code(&second, "CONFIG_CLEANUP_FAILED"));
    assert_eq!(cleanup.remote_close_calls.load(Ordering::SeqCst), 1);

    let mut flags = Flags::default();
    flags.remote_close_sleep = true;
    let timeout = LifecycleBindings::new(flags);
    let (_, timeout_report) =
        config::assemble(&raw, &timeout, &options()).expect("timeout assembly");
    let diagnostics = timeout_report.release_with_timeout(Duration::from_millis(20));
    assert!(has_code(&diagnostics, "CONFIG_CLEANUP_INCOMPLETE"));
    assert_eq!(timeout.remote_close_calls.load(Ordering::SeqCst), 1);
}
