include!("support/config04_lifecycle.rs");

#[test]
fn revision_and_frozen_tool_identity_survive_assembly() {
    let doc = lifecycle_document(false);
    let raw = serde_json::to_vec(&doc).unwrap();
    let mut flags = Flags::default();
    flags.model_fail = false;
    let bindings = LifecycleBindings::new(flags);
    let bindings = LifecycleBindings {
        model: Some(Arc::new(ScriptedModel {
            calls: AtomicUsize::new(0),
        })),
        ..bindings
    };
    let (agent, report) = config::assemble(&raw, &bindings, &options()).expect("frozen assembly");
    assert_eq!(report.revision.len(), 64);
    let run = agent.run(&Session::new("frozen"), "go").expect("frozen run");
    assert_eq!(run.output, "done");
    assert_eq!(bindings.tool_calls.load(Ordering::SeqCst), 1);
    assert!(report.release().is_empty());
    let other = LifecycleBindings::new(Flags::default());
    let (_, again) = config::assemble(&raw, &other, &options()).expect("stable revision");
    assert_eq!(again.revision, report.revision);
    let modified = String::from_utf8(raw).unwrap().replace("example-model", "other-model");
    let (_, changed) =
        config::assemble(modified.as_bytes(), &other, &options()).expect("changed revision");
    assert_ne!(changed.revision, report.revision);
    assert!(changed.release().is_empty());
}
