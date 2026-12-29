import '../lib/candidate.dart';
import '../lib/praxo_core.dart';
import 'candidate_metadata.dart';

void candidateTests() {
  _governanceTests();
  candidateMetadataTests();
  _scopeTests();
  _snapshotTests();
  _bindingTests();
  _freezeTests();
  _errorTests();
  _approvalTests();
  _legacyTests();
  _streamTests();
  print('dart candidate regressions passed');
}

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

CandidateError _failure(
  String code,
  String? operation,
  void Function() body,
) {
  try {
    body();
  } on CandidateError catch (error) {
    _check(error.code == code, 'expected $code, got ${error.code}');
    if (operation != null) {
      _check(
        error.operation == operation,
        'expected operation $operation, got ${error.operation}',
      );
    }
    return error;
  }
  throw StateError('expected failure $code');
}

void _checkProjection(CandidateError error) {
  _check(
    error.projection.keys.join(',') == 'code,category,operation',
    'projection allowlist',
  );
  _check(
    !Json.stringify(error.projection).contains('credential'),
    'projection excludes credentials',
  );
}

CandidateOptions _options([Model? model]) {
  final result = CandidateOptions(model ?? StaticModel('done'));
  result.policy = (_) => const Decision(allowed: true);
  result.scope = const <String>[];
  return result;
}

RunResult _run(CandidateOptions options) =>
    CandidateRunner(options).run(const Session(id: 'candidate'), 'go');

Response _toolCall(String name) => Response(
      message: Message.assistant('', [ToolCall(id: 'c1', name: name)]),
    );

void _governanceTests() {
  var accessed = 0;
  final raw = CandidateOptions(_CountingModel(() => accessed++));
  raw.events = _FailingSink();
  raw.policy = null;
  raw.scope = null;
  _failure('AGENT_POLICY_REQUIRED', 'run.validate', () => _run(raw));
  raw.allowWithoutPolicy = true;
  _failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', () => _run(raw));
  raw.allowWithoutPolicy = false;
  raw.allowAllRegisteredTools = true;
  _failure('AGENT_POLICY_REQUIRED', 'run.validate', () => _run(raw));
  _check(accessed == 0, 'missing controls must not access model');
  raw.events = null;
  raw.allowWithoutPolicy = true;
  _check(_run(raw).output == 'done', 'independent explicit opt-outs');
  raw.scope = const <String>[];
  _failure('AGENT_INVALID_OPTIONS', 'run.validate', () => _run(raw));
  raw.allowAllRegisteredTools = false;
  raw.scope = const <String>[''];
  _failure('AGENT_INVALID_OPTIONS', 'run.validate', () => _run(raw));
  raw.scope = const <String>[];
  raw.policy = null;
  raw.requirePolicy = true;
  _failure('AGENT_POLICY_REQUIRED', 'run.validate', () => _run(raw));
  raw.requirePolicy = false;
  raw.allowWithoutPolicy = true;
  raw.scope = null;
  raw.allowAllRegisteredTools = true;
  raw.requireToolScope = true;
  _failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', () => _run(raw));
  raw.requireToolScope = false;
}

void _scopeTests() {
  var count = 0;
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      count++;
      return 'ok';
    }));
  final empty = CandidateOptions(_ScriptedModel([_toolCall('echo')]));
  empty.policy = (_) => const Decision(allowed: true);
  empty.scope = const <String>[];
  empty.tools = registry;
  _failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', () => _run(empty));
  _check(count == 0, 'explicit empty scope invokes no tools');

  final capture =
      _ScriptedModel([Response(message: Message.assistant('done'))]);
  final advertised = CandidateOptions(capture);
  advertised.policy = (_) => const Decision(allowed: true);
  advertised.scope = const <String>[];
  advertised.tools = registry;
  _check(_run(advertised).output == 'done', 'empty scope run');
  _check(capture.last!.tools.isEmpty, 'empty scope advertises zero tools');

  final required = CandidateOptions(StaticModel('no tools'));
  required.policy = (_) => const Decision(allowed: true);
  required.scope = const <String>[];
  required.requireToolScope = true;
  _check(_run(required).output == 'no tools', 'empty scope with require flag');

  final denied = CandidateOptions(_ScriptedModel([_toolCall('echo')]));
  denied.policy = (_) => const Decision(allowed: false);
  denied.scope = null;
  denied.allowAllRegisteredTools = true;
  denied.tools = registry;
  _failure('AGENT_POLICY_DENIED', 'policy.authorize', () => _run(denied));
  _check(count == 0, 'policy denial blocks all-tools');
  denied.allowAllRegisteredTools = false;
  denied.allowWithoutPolicy = true;
  _failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate', () => _run(denied));

  final combo = CandidateOptions(
    _ScriptedModel(
        [_toolCall('echo'), Response(message: Message.assistant('done'))]),
  );
  combo.policy = null;
  combo.scope = null;
  combo.allowAllRegisteredTools = true;
  combo.allowWithoutPolicy = true;
  combo.tools = registry;
  _check(_run(combo).output == 'done', 'combined independent opt-outs');
  _check(count == 1, 'combined opt-outs preserve explicit tool execution');
}

void _snapshotTests() {
  var count = 0;
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      count++;
      return 'original';
    }));
  final assembled = CandidateOptions(_ScriptedModel([_toolCall('later')]));
  assembled.policy = (_) => const Decision(allowed: true);
  assembled.tools = registry;
  assembled.allRegisteredTools();
  registry.register(FuncTool('later', 'later', (arguments) {
    count++;
    return 'late';
  }));
  final before = count;
  _failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', () => _run(assembled));
  _check(count == before, 'later registration not permitted');
  _check(assembled.scope!.join(',') == 'echo', 'assembly snapshots names');

  final fresh = CandidateOptions(
    _ScriptedModel(
        [_toolCall('later'), Response(message: Message.assistant('done'))]),
  );
  fresh.policy = (_) => const Decision(allowed: true);
  fresh.scope = null;
  fresh.allowAllRegisteredTools = true;
  fresh.tools = registry;
  _check(_run(fresh).output == 'done', 'new assembly sees registration');

  final emptyRegistry = Registry();
  final emptySnapshot = CandidateOptions(_ScriptedModel([_toolCall('later')]));
  emptySnapshot.policy = (_) => const Decision(allowed: true);
  emptySnapshot.tools = emptyRegistry;
  emptySnapshot.allRegisteredTools();
  emptyRegistry.register(
    FuncTool('later', 'later', (arguments) => 'bad'),
  );
  _failure(
      'AGENT_TOOL_NOT_ALLOWED', 'tool.authorize', () => _run(emptySnapshot));

  for (final allAtAssembly in [true, false]) {
    final scoped = CandidateOptions(_ScriptedModel([
      _toolCall(allAtAssembly ? 'before' : 'echo'),
      Response(message: Message.assistant('done')),
      _toolCall('between'),
      _toolCall('echo'),
    ]));
    scoped.tools = Registry()
      ..register(FuncTool('echo', '', (_) => throw StateError('scope widened')));
    scoped.allowWithoutPolicy = true;
    scoped.scope = allAtAssembly ? null : <String>[];
    scoped.allowAllRegisteredTools = allAtAssembly;
    final runner = CandidateRunner(scoped);
    scoped.scope = null;
    scoped.allowAllRegisteredTools = true;
    scoped.tools!.register(
        FuncTool('before', '', (_) => throw StateError('late tool invoked')));
    _failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        () => runner.run(const Session(id: 'scope'), 'go'));
    _check(runner.run(const Session(id: 'scope'), 'go').output == 'done',
        'runner reusable');
    scoped.tools!.register(
        FuncTool('between', '', (_) => throw StateError('late tool invoked')));
    _failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        () => runner.run(const Session(id: 'scope'), 'go'));
    scoped.allowAllRegisteredTools = false;
    scoped.scope = <String>[];
    _failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        () => runner.run(const Session(id: 'scope'), 'go'));
  }
}

void _bindingTests() {
  for (final allowAll in [false, true]) {
    final registry = Registry();
    var originalCalls = 0;
    var replacementCalls = 0;
    registry.register(FuncTool('echo', 'original', (arguments) {
      originalCalls++;
      return 'original';
    }));
    final captured = <Request>[];
    final model = _CapturingModel(
      [_toolCall('echo'), Response(message: Message.assistant('done'))],
      captured,
    );
    final options = CandidateOptions(model);
    options.policy = (_) => const Decision(allowed: true);
    options.tools = registry;
    if (allowAll) {
      options.scope = null;
      options.allowedTools = const [];
      options.allowAllRegisteredTools = true;
    } else {
      options.scope = const ['echo'];
      options.allowedTools = const ['echo'];
      options.allowAllRegisteredTools = false;
    }
    final runner = CandidateRunner(options);
    registry.register(FuncTool('echo', 'replacement', (arguments) {
      replacementCalls++;
      return 'replacement';
    }));
    final result = runner.run(const Session(id: 'binding'), 'go');
    _check(result.output == 'done', 'binding output');
    _check(originalCalls == 1, 'assembly binds original tool instance');
    _check(replacementCalls == 0, 'replacement tool instance not invoked');
    _check(
        captured.isNotEmpty &&
            captured.first.tools.length == 1 &&
            captured.first.tools.first.name == 'echo' &&
            captured.first.tools.first.description == 'original',
        'advertised specs bound at assembly');
  }
}

void _freezeTests() {
  final direct = _options(_CountingModel(() {}));
  final runner = CandidateRunner(direct);
  direct.policy = null;
  _failure('AGENT_POLICY_REQUIRED', 'run.validate',
      () => runner.run(const Session(id: 'direct'), 'go'));
  direct.policy = (_) => const Decision(allowed: true);
  direct.scope = null;
  _failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate',
      () => runner.run(const Session(id: 'direct'), 'go'));
  direct.scope = const <String>[];

  var invocations = 0;
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      invocations++;
      return 'original';
    }));
  final captured = <Request>[];
  final source = CandidateOptions(_CapturingModel(
    [_toolCall('echo'), Response(message: Message.assistant('done'))],
    captured,
  ));
  source.tools = registry;
  source.scope = <String>['echo'];
  source.systemPrompt = 'original';
  source.toolChoice = 'original';
  source.policy = (action) {
    source.policy = (_) => const Decision(allowed: false);
    source.scope = null;
    source.allowAllRegisteredTools = true;
    source.systemPrompt = 'changed';
    source.toolChoice = 'changed';
    source.tools = Registry();
    registry.register(
      FuncTool('echo', 'echo', (arguments) {
        invocations += 100;
        return 'replacement';
      }),
    );
    return const Decision(allowed: true);
  };
  final result = _run(source);
  _check(result.output == 'done', 'frozen output');
  _check(invocations == 1, 'registry binding pinned for run');
  _check(
    captured.first.tools.map((spec) => spec.name).join(',') == 'echo',
    'advertised names pinned',
  );
  _check(
    captured.first.messages.first.content == 'original',
    'system prompt copied',
  );
  _check(captured.first.toolChoice == 'original', 'tool choice copied');

  source.policy = null;
  source.scope = const <String>[];
  _failure('AGENT_POLICY_REQUIRED', 'run.validate', () => _run(source));
}

void _errorTests() {
  final secret = StateError('credential=do-not-export');
  var policyModelCalls = 0;
  final policyFailure = _options(_CountingModel(() => policyModelCalls += 1));
  policyFailure.policy = (_) => throw secret;
  final policyError = _failure(
      'AGENT_POLICY_FAILED', 'policy.authorize', () => _run(policyFailure));
  _check(identical(policyError.cause, secret), 'policy native cause');
  _check(policyModelCalls == 0, 'policy failure zero model calls');
  _checkProjection(policyError);

  var finalToolCalls = 0;
  final finalPolicy = CandidateOptions(_ScriptedModel([
    _toolCall('echo'),
    Response(message: Message.assistant('done')),
  ]));
  finalPolicy.policy = (action) {
    if (action.kind == 'tool.invoke' &&
        action.arguments?['edited'] == true) {
      throw secret;
    }
    return const Decision(allowed: true);
  };
  finalPolicy.scope = const ['echo'];
  finalPolicy.middleware = [
    CandidateMiddleware(
      beforeTool: (call) => ToolCall(
        id: call.id,
        name: call.name,
        arguments: {'edited': true},
      ),
    ),
  ];
  finalPolicy.tools = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) {
      finalToolCalls++;
      return 'ok';
    }));
  final finalError = _failure(
      'AGENT_POLICY_FAILED', 'policy.authorize', () => _run(finalPolicy));
  _check(identical(finalError.cause, secret), 'final policy native cause');
  _check(finalToolCalls == 0, 'final policy failure zero effects');

  final modelFailure = _options(_ThrowingModel(secret));
  final modelError = _failure(
      'AGENT_MODEL_FAILED', 'model.generate', () => _run(modelFailure));
  _check(identical(modelError.cause, secret), 'model native cause');
  _checkProjection(modelError);

  final unsupported = _options(StaticModel('done'));
  unsupported.onDelta = (_) {};
  _failure(
      'MODEL_OPERATION_UNSUPPORTED', 'model.stream', () => _run(unsupported));

  final stream = _options(_StreamingModel((onDelta) {
    onDelta('delta');
    return Response(message: Message.assistant('streamed'));
  }));
  stream.onDelta = (_) => throw secret;
  final streamError =
      _failure('STREAM_DELIVERY_FAILED', 'stream.deliver', () => _run(stream));
  _check(identical(streamError.cause, secret), 'delta native cause');

  final toolFailure = CandidateOptions(_ScriptedModel([_toolCall('echo')]));
  toolFailure.policy = (_) => const Decision(allowed: true);
  toolFailure.scope = <String>['echo'];
  toolFailure.tools = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) => throw secret));
  final toolError = _failure(
      'TOOL_INVOCATION_FAILED', 'tool.invoke', () => _run(toolFailure));
  _check(identical(toolError.cause, secret), 'tool native cause');

  final resultFailure = CandidateOptions(_ScriptedModel([_toolCall('echo')]));
  resultFailure.policy = (_) => const Decision(allowed: true);
  resultFailure.scope = <String>['echo'];
  resultFailure.tools = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) => (int value) => value));
  _failure('TOOL_RESULT', 'tool.result', () => _run(resultFailure));

  const trusted = CandidateError('MODEL_HTTP', 'transport', 'model.stream');
  final trustedOptions = _options(_ThrowingModel(trusted));
  final trustedError =
      _failure('MODEL_HTTP', 'model.stream', () => _run(trustedOptions));
  _check(identical(trustedError, trusted), 'trusted identity retained');

  final spoof = _options(_ThrowingModel(_Spoof()));
  final spoofError =
      _failure('AGENT_MODEL_FAILED', 'model.generate', () => _run(spoof));
  _check(spoofError.code != 'AGENT_CANCELLED', 'spoof cannot forge identity');

  const remote = PraxoError('REMOTE_UNKNOWN', 'credential=remote');
  final remoteOptions = _options(_ThrowingModel(remote));
  final remoteError = _failure(
      'AGENT_MODEL_FAILED', 'model.generate', () => _run(remoteOptions));
  _check(!Json.stringify(remoteError.projection).contains('credential'),
      'unknown remote code fails closed');

  final sink = _RecordingSink();
  final failing = _options(_ThrowingModel(secret));
  failing.events = sink;
  final primary =
      _failure('AGENT_MODEL_FAILED', 'model.generate', () => _run(failing));
  final failed = sink.events.last;
  _check(failed.type == 'run.failed', 'failed event delivered');
  final data = failed.data as Map;
  _check(
    data.keys.join(',') == 'code,category,operation',
    'failure event projection allowlist',
  );
  _check(data['code'] == 'AGENT_MODEL_FAILED', 'failure event code');
  _check(!Json.stringify(data).contains('credential'),
      'failure event excludes diagnostics');
  _check(primary.code == 'AGENT_MODEL_FAILED', 'primary failure preserved');

  final reporting = _options(_ThrowingModel(secret));
  reporting.events = _FailingSink((event) => event.type == 'run.failed');
  final reportingError =
      _failure('AGENT_MODEL_FAILED', 'model.generate', () => _run(reporting));
  _check(identical(reportingError.cause, secret),
      'reporting failure cannot replace primary');

  final completion = _FailingSink((event) => event.type == 'run.completed');
  final completionOptions = _options(StaticModel('done'));
  completionOptions.events = completion;
  _failure('SINK_DELIVERY_FAILED', 'sink.emit', () => _run(completionOptions));
  _check(
    completion.events.map((event) => event.type).join(',') ==
        'run.started,run.completed',
    'completion delivery does not report opposite terminal event',
  );

  final steps = CandidateOptions(_RepeatingToolModel());
  steps.policy = (_) => const Decision(allowed: true);
  steps.scope = <String>['echo'];
  steps.maxSteps = 1;
  steps.tools = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) => 'ok'));
  _failure('AGENT_MAX_STEPS', 'run.execute', () => _run(steps));

  final budget = CandidateOptions(StaticModel('done'));
  budget.policy = (_) => const Decision(allowed: true);
  budget.scope = const <String>[];
  budget.context = const ContextBudget(maxTokens: 1);
  _failure('AGENT_CONTEXT_BUDGET', 'context.prepare', () => _run(budget));
}

void _approvalTests() {
  final secret = StateError('credential=approval');
  final options = CandidateOptions(_RepeatingToolModel());
  options.policy = (_) => const Decision(allowed: true);
  options.scope = <String>['echo'];
  options.interruptOn = <String>['echo'];
  options.tools = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) => 'ok'));
  _failure('AGENT_INTERRUPT_UNHANDLED', 'approval.decide', () => _run(options));
  options.onInterrupt = (_) => false;
  _failure('AGENT_APPROVAL_DENIED', 'approval.decide', () => _run(options));
  options.onInterrupt = (_) => throw secret;
  final hookError = _failure('HOOK_FAILED', 'hook.invoke', () => _run(options));
  _check(identical(hookError.cause, secret), 'approval native cause');
  options.onInterrupt = null;
  options.onInterruptDecision =
      (_) => const InterruptDecision(action: 'invalid');
  _failure('AGENT_INTERRUPT_DECISION_INVALID', 'approval.decide',
      () => _run(options));
}

void _legacyTests() {
  final legacy = Agent(AgentOptions(StaticModel('legacy')));
  _check(
    legacy.run(const Session(id: 'legacy'), 'go').output == 'legacy',
    'legacy permissive default unchanged',
  );
}

void _streamTests() {
  final registry = Registry()
    ..register(FuncTool('echo', 'echo', (arguments) => 'ok'));
  final options = _options(
    _ScriptedModel(
        [_toolCall('echo'), Response(message: Message.assistant('done'))]),
  );
  options.scope = const <String>['echo'];
  options.tools = registry;
  final parts = <StreamPart>[];
  options.onStream = parts.add;
  final result = _run(options);
  _check(result.output == 'done', 'stream output');
  _check(
    parts.map((part) => part.kind).join(',') ==
        'values,messages,tasks,tasks,updates,messages,checkpoint',
    'stream kinds',
  );
  for (final part in parts) {
    _check(
      part.runId.isNotEmpty &&
          part.sessionId == 'candidate' &&
          (part.at ?? '').isNotEmpty,
      'stream identity',
    );
  }
  final values = parts[0].data as Map;
  _check(parts[0].step == 0, 'values step');
  _check(values['prompt'] == 'go' && values['messages'] == 1, 'values data');
  _check(
    parts[1].step == 1 &&
        (parts[1].data as Message).role == roleAssistant &&
        (parts[1].data as Message).toolCalls.length == 1,
    'messages data',
  );
  final start = parts[2].data as Map;
  _check(
    parts[2].step == 1 &&
        start['status'] == 'start' &&
        start['name'] == 'echo' &&
        start['arguments'] is Map,
    'task start data',
  );
  final end = parts[3].data as Map;
  _check(
    end['status'] == 'end' &&
        end['name'] == 'echo' &&
        end['result'] == 'ok' &&
        !end.containsKey('error'),
    'task end data',
  );
  final updates = parts[4].data as Map;
  _check(
    parts[4].step == 1 &&
        updates['messages'] == 3 &&
        updates['tool'] == 'echo',
    'updates data',
  );
  _check(
    parts[5].step == 2 && (parts[5].data as Message).content == 'done',
    'final message data',
  );
  final checkpoint = parts[6].data as RunResult;
  _check(
    parts[6].step == 2 &&
        checkpoint.output == 'done' &&
        checkpoint.steps == 2,
    'checkpoint data',
  );

  final modelCalls = <int>[0];
  final delivery = _options(_CountingModel(() => modelCalls[0] += 1));
  final secret = StateError('credential=stream');
  delivery.onStream = (_) => throw secret;
  final deliveryError = _failure(
    'STREAM_DELIVERY_FAILED',
    'stream.deliver',
    () => _run(delivery),
  );
  _check(identical(deliveryError.cause, secret), 'stream native cause');
  _check(modelCalls[0] == 0, 'stream failure aborts before model');

  final primary = StateError('primary tool');
  var failCalls = 0;
  var okCalls = 0;
  final failRegistry = Registry()
    ..register(FuncTool('fail', 'fail', (arguments) {
      failCalls++;
      throw primary;
    }))
    ..register(FuncTool('ok', 'ok', (arguments) {
      okCalls++;
      return 'ok-result';
    }));
  final batchOptions = _options(_ScriptedModel([
    Response(
      message: Message.assistant('', const [
        ToolCall(id: 'c1', name: 'fail'),
        ToolCall(id: 'c2', name: 'ok'),
      ]),
    ),
    Response(message: Message.assistant('done')),
  ]));
  batchOptions.scope = const <String>['fail', 'ok'];
  batchOptions.tools = failRegistry;
  batchOptions.maxParallelTools = 2;
  batchOptions.onStream = (part) {
    final data = part.data;
    if (part.kind == 'tasks' &&
        data is Map &&
        data['status'] == 'end' &&
        data['name'] == 'ok') {
      throw StateError('stream delivery failed');
    }
  };
  final batchError = _failure(
    'TOOL_INVOCATION_FAILED',
    'tool.invoke',
    () => _run(batchOptions),
  );
  _check(identical(batchError.cause, primary), 'primary error preserved');
  _check(failCalls == 1 && okCalls == 1, 'batch tools executed once');
}

class _CountingModel implements Model {
  final void Function() onCall;

  _CountingModel(this.onCall);

  @override
  Response generate(Request request) {
    onCall();
    return Response(message: Message.assistant('done'));
  }
}

class _ScriptedModel implements Model {
  final List<Response> responses;
  int next = 0;
  Request? last;

  _ScriptedModel(this.responses);

  @override
  Response generate(Request request) {
    last = request;
    return responses[next++];
  }
}

class _CapturingModel implements Model {
  final List<Response> responses;
  final List<Request> captured;
  int next = 0;

  _CapturingModel(this.responses, this.captured);

  @override
  Response generate(Request request) {
    captured.add(request);
    return responses[next++];
  }
}

class _ThrowingModel implements Model {
  final Object error;

  _ThrowingModel(this.error);

  @override
  Response generate(Request request) => throw error;
}

class _StreamingModel implements StreamingModel {
  final Response Function(void Function(String) onDelta) run;

  _StreamingModel(this.run);

  @override
  Response generate(Request request) => run((_) {});

  @override
  Response generateStream(Request request, void Function(String) onDelta) =>
      run(onDelta);
}

class _RepeatingToolModel implements Model {
  @override
  Response generate(Request request) => _toolCall('echo');
}

class _Spoof {
  final String code = 'AGENT_CANCELLED';

  @override
  String toString() => 'spoof';
}

class _RecordingSink implements EventSink {
  final List<Event> events = [];

  @override
  void emit(Event event) => events.add(event);
}

class _FailingSink implements EventSink {
  final bool Function(Event)? fail;
  final List<Event> events = [];

  _FailingSink([this.fail]);

  @override
  void emit(Event event) {
    events.add(event);
    if (fail == null || fail!(event)) {
      throw StateError('sink failure');
    }
  }
}
