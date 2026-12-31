import '../agent.dart';
import '../correlation.dart';
import '../errors.dart';
import '../execution.dart';
import '../hitl.dart';
import '../json.dart';
import '../lifecycle.dart';
import '../models.dart';
import '../runtime.dart';
import 'errors.dart';
import 'options.dart';

class CandidateRunner {
  static int _runSequence = 0;

  final CandidateOptions options;
  _CandidateRegistry? _assemblyRegistry;
  List<String> _assemblyScope = const <String>[];
  Object? _assemblyError;

  CandidateRunner(this.options) {
    try {
      final tools = options.tools;
      _assemblyRegistry = tools == null ? null : _CandidateRegistry(tools);
      _assemblyScope = List<String>.unmodifiable(
          options.allowAllRegisteredTools && options.scope == null
              ? _assemblyRegistry?.specs().map((spec) => spec.name) ??
                  <String>[]
              : <String>[]);
    } catch (error) {
      if (error is! Exception && error is! Error) rethrow;
      _assemblyError = error;
    }
  }

  RunResult run(Session session, String prompt) {
    final plan = Boundary.call('run.validate', () => _snapshot());
    final runId =
        'run-${DateTime.now().millisecondsSinceEpoch}-${++_runSequence}';
    return withExecutionCorrelation(
      runId,
      session.id,
      () => withLifecycleObserver(options.lifecycleObserver,
          () => lifecycleScope('run', 'run.execute',
              () => _execute(plan, session, prompt, runId))),
    );
  }

  _Plan _snapshot() {
    final source = options;
    if (source.policy == null &&
        (!source.allowWithoutPolicy || source.requirePolicy)) {
      throw const CandidateError(
          'AGENT_POLICY_REQUIRED', 'configuration', 'run.validate');
    }
    if (source.scope == null &&
        (!source.allowAllRegisteredTools || source.requireToolScope)) {
      throw const CandidateError(
          'AGENT_TOOL_SCOPE_REQUIRED', 'configuration', 'run.validate');
    }
    if (source.allowAllRegisteredTools && source.scope != null) {
      throw const CandidateError(
          'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate');
    }
    final explicit = source.scope;
    if (explicit != null) {
      for (final name in explicit) {
        if (name.isEmpty) {
          throw const CandidateError(
              'AGENT_INVALID_OPTIONS', 'configuration', 'run.validate');
        }
      }
    }
    final deadline = source.deadline;
    if (deadline != null && deadline <= Duration.zero) {
      throw const CandidateError(
          'AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute');
    }
    final assemblyError = _assemblyError;
    if (assemblyError != null) throw assemblyError;
    final registry = _assemblyRegistry;
    final allowed = explicit != null
        ? List<String>.unmodifiable(explicit)
        : _assemblyScope;
    final onDelta = source.onDelta;
    final onStream = source.onStream;
    return _Plan(
      model: source.model,
      registry: registry,
      allowed: allowed,
      policy: source.policy,
      events: source.events,
      systemPrompt: source.systemPrompt,
      context: source.context,
      maxSteps: source.maxSteps,
      maxTokens: source.maxTokens,
      toolChoice: source.toolChoice,
      interruptOn: List<String>.unmodifiable(source.interruptOn),
      onInterruptDecision: source.onInterruptDecision,
      onInterrupt: source.onInterrupt,
      middleware: List<CandidateMiddleware>.unmodifiable(source.middleware),
      modelMiddleware:
          List<CandidateModelMiddleware>.unmodifiable(source.modelMiddleware),
      cancellation: source.cancellation,
      onToolResult: source.onToolResult,
      maxParallelTools: source.maxParallelTools > 0 ? source.maxParallelTools : 1,
      onDelta: onDelta == null
          ? null
          : (delta) {
              _checkDeadline();
              Boundary.call('stream.deliver', () => onDelta(delta));
            },
      onStream: onStream == null
          ? null
          : (StreamPart part) =>
              Boundary.call('stream.deliver', () => onStream(part)),
      deadline: deadline,
      outcomeLedger: source.outcomeLedger,
    );
  }

  RunResult _execute(
      _Plan plan, Session session, String prompt, String runId) {
    final deadline = plan.deadline;
    if (deadline == null) return _executeRun(plan, session, prompt, runId);
    return withDeadlineContext(
        deadline, () => _executeRun(plan, session, prompt, runId));
  }

  RunResult _executeRun(
      _Plan plan, Session session, String prompt, String runId) {
    final maxSteps = plan.maxSteps > 0 ? plan.maxSteps : 8;
    final messages = <Message>[...session.messages];
    if (plan.systemPrompt.isNotEmpty) {
      messages.insert(0, Message.text(roleSystem, plan.systemPrompt));
    }
    messages.add(Message.text(roleUser, prompt));
    var usage = const Usage();
    var suppressFailureEvent = false;
    var afterRunInvoked = false;
    final entered = <CandidateMiddleware>[];
    final extraSecondary = <Object>[];
    try {
      _checkDeadline();
      for (final middleware in plan.middleware) {
        entered.add(middleware);
        final before = middleware.beforeRun;
        if (before != null) {
          Boundary.call('hook.invoke', () => before(runId, prompt));
        }
      }
      _emitStream(plan, runId, session.id, 'values', 0,
          {'prompt': prompt, 'messages': messages.length});
      _emit(plan, 'run.started', session.id, runId);
      for (var step = 1; step <= maxSteps; step++) {
        _checkAborted(plan);
        final response = lifecycleScope('modelAction', 'model.generate', () {
        _authorize(plan, Action(kind: 'model.generate', sessionId: session.id));
        _checkDeadline();
        final context = plan.context;
        if (context != null) {
          final (compacted, ok) = context.compact(messages);
          if (!ok) {
            throw const CandidateError(
                'AGENT_CONTEXT_BUDGET', 'resource', 'context.prepare');
          }
          messages
            ..clear()
            ..addAll(compacted);
        }
        final request = Request(
          messages: messages,
          tools: _advertisedTools(plan),
          toolChoice: plan.toolChoice,
        );
        final onDelta = plan.onDelta;
        final kind = onDelta != null ? 'stream' : 'generate';
        final chain = _modelChain(plan);
        final Response response;
        if (kind == 'stream') {
          response = Boundary.call(
              'model.stream', () => chain(kind, request, onDelta));
        } else {
          response = Boundary.call(
              'model.generate', () => chain(kind, request, null));
        }
        _checkAborted(plan);
        return response;
        });
        _emitStream(plan, runId, session.id, 'messages', step, response.message);
        usage = usage.plus(response.usage);
        if (plan.maxTokens > 0 &&
            usage.inputTokens + usage.outputTokens > plan.maxTokens) {
          throw const CandidateError(
              'AGENT_MAX_TOKENS', 'resource', 'run.execute');
        }
        final message = response.message;
        final calls = message.toolCalls;
        if (calls.isEmpty) {
          messages.add(message);
          final result = RunResult(
            runId: runId,
            output: message.content ?? '',
            steps: step,
            usage: usage,
          );
          afterRunInvoked = true;
          final cleanupErrors = _afterRun(entered, result, null);
          if (cleanupErrors.isNotEmpty) {
            extraSecondary.addAll(cleanupErrors.skip(1));
            throw cleanupErrors.first;
          }
          _checkAborted(plan);
          _emitStream(plan, runId, session.id, 'checkpoint', result.steps, result);
          suppressFailureEvent = true;
          _emit(plan, 'run.completed', session.id, runId);
          try {
            _recordOutcome(plan, runId, session.id, 'succeeded', 'OK');
          } catch (_) {
            // Ledger failures never replace a completed result.
          }
          return result;
        }
        final (toolMessages, effectiveCalls) = _invokeTools(
            plan, calls, runId, session.id, step, messages.length);
        messages.add(Message(
          role: message.role,
          content: message.content,
          contentBlocks: message.contentBlocks,
          toolCalls: effectiveCalls,
          toolId: message.toolId,
        ));
        messages.addAll(toolMessages);
      }
      throw const CandidateError('AGENT_MAX_STEPS', 'resource', 'run.execute');
    } catch (error) {
      var primary = error;
      Object? deadlineSource;
      if (deadlineExpired() && !_isDeadlineLike(error)) {
        primary = const DeadlineExceededError();
        deadlineSource = error;
      }
      final classified = Boundary.classify(primary, 'run.execute');
      for (final secondary in secondaryErrors(error)) {
        attachSecondary(classified, secondary);
      }
      if (deadlineSource != null) {
        attachSecondary(classified, deadlineSource);
      }
      for (final secondary in extraSecondary) {
        attachSecondary(classified, secondary);
      }
      if (!afterRunInvoked) {
        afterRunInvoked = true;
        final cleanupErrors = _afterRun(entered, null, classified);
        for (final cleanupError in cleanupErrors) {
          attachSecondary(classified, cleanupError);
        }
      }
      if (!suppressFailureEvent) {
        if (classified.code == 'AGENT_CANCELLED') {
          try {
            _emitStream(plan, runId, session.id, 'values', 0, {
              'status': 'cancelled',
              'reason': 'AGENT_CANCELLED',
            });
          } catch (reportingError) {
            attachSecondary(classified, reportingError);
          }
        }
        try {
          _emit(plan, 'run.failed', session.id, runId, classified.projection);
        } catch (reportingError) {
          attachSecondary(classified, reportingError);
        }
      }
      try {
        final cancelled = classified.code == 'AGENT_CANCELLED';
        _recordOutcome(
          plan,
          runId,
          session.id,
          cancelled ? 'cancelled' : 'failed',
          classified.code,
        );
      } catch (ledgerError) {
        attachSecondary(classified, ledgerError);
      }
      if (identical(classified, error)) rethrow;
      throw classified;
    }
  }

  bool _isDeadlineLike(Object error) =>
      error is PraxoError && error.code == 'AGENT_DEADLINE_EXCEEDED';

  void _recordOutcome(
    _Plan plan,
    String runId,
    String sessionId,
    String state,
    String reason,
  ) {
    final ledger = plan.outcomeLedger;
    if (ledger == null) return;
    ledger.recordOutcome(OutcomeRecord(
      runId: runId,
      sessionId: sessionId,
      state: state,
      reason: reason,
      effectCertainty: 'unknown',
      retryAuthorized: false,
    ));
  }

  CandidateModelHandler _modelChain(_Plan plan) {
    CandidateModelHandler chain = (kind, request, onDelta) {
      final model = plan.model;
      if (kind == 'stream') {
        if (model is! StreamingModel || onDelta == null) {
          throw const CandidateError(
              'MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream');
        }
        return model is LifecycleAttemptModel
            ? model.generateStream(request, onDelta)
            : modelAttempt(() => model.generateStream(request, onDelta),
                streaming: true);
      }
      return model is LifecycleAttemptModel
          ? model.generate(request)
          : modelAttempt(() => model.generate(request));
    };
    final entries = plan.modelMiddleware;
    for (var index = entries.length - 1; index >= 0; index--) {
      final middleware = entries[index];
      final next = chain;
      chain = (kind, request, onDelta) =>
          middleware(kind, request, onDelta, next);
    }
    return chain;
  }

  void _checkDeadline() {
    if (deadlineExpired()) {
      throw const DeadlineExceededError();
    }
  }

  void _checkAborted(_Plan plan) {
    _checkDeadline();
    _checkCancelled(plan);
  }

  void _checkCancelled(_Plan plan) {
    final cancellation = plan.cancellation;
    if (cancellation == null) return;
    if (cancellation()) {
      throw const CandidateError(
          'AGENT_CANCELLED', 'lifecycle', 'run.execute');
    }
  }

  List<Object> _afterRun(
    List<CandidateMiddleware> entered,
    Object? result,
    Object? error,
  ) {
    final errors = <Object>[];
    for (final middleware in entered) {
      final after = middleware.afterRun;
      if (after == null) continue;
      try {
        after(result, error);
      } catch (caught) {
        errors.add(caught);
      }
    }
    return errors;
  }

  (List<Message>, List<ToolCall>) _invokeTools(
    _Plan plan,
    List<ToolCall> calls,
    String runId,
    String sessionId,
    int step,
    int baseMessageCount,
  ) {
    if (plan.maxParallelTools > 1 && calls.length > 1) {
      return _invokeBatch(
          plan, calls, runId, sessionId, step, baseMessageCount);
    }
    final messages = <Message>[];
    final effective = <ToolCall>[];
    for (final call in calls) {
      _checkAborted(plan);
      final prepared = _prepareTool(plan, call, runId, sessionId, step);
      _ToolOutcome outcome;
      try {
        outcome = _executeTool(plan, prepared);
      } catch (error) {
        try {
          _emitStream(plan, runId, sessionId, 'tasks', step, {
            'status': 'end',
            'name': prepared.call.name,
            'result': null,
            'error': _streamErrorText(error),
          });
        } catch (reportingError) {
          attachSecondary(error, reportingError);
        }
        rethrow;
      }
      _emitStream(plan, runId, sessionId, 'tasks', step, {
        'status': 'end',
        'name': prepared.call.name,
        'result': outcome.value,
      });
      messages.add(Message.tool(outcome.encoded, prepared.call.id));
      effective.add(prepared.call);
      _emitStream(plan, runId, sessionId, 'updates', step, {
        'messages': baseMessageCount + 1 + messages.length,
        'tool': prepared.call.name,
      });
      _checkAborted(plan);
    }
    return (messages, effective);
  }

  (List<Message>, List<ToolCall>) _invokeBatch(
    _Plan plan,
    List<ToolCall> calls,
    String runId,
    String sessionId,
    int step,
    int baseMessageCount,
  ) {
    _checkAborted(plan);
    final prepared = <_PreparedTool>[];
    Object? failure;
    try {
    for (final call in calls) {
      _checkDeadline();
      prepared.add(_prepareTool(plan, call, runId, sessionId, step));
    }
    final messages = <Message>[];
    final effective = <ToolCall>[];
    CandidateError? firstError;
    for (final entry in prepared) {
      dynamic value;
      Object? error;
      _ToolOutcome? outcome;
      if (entry.skip) {
        outcome = _executeTool(plan, entry);
        value = outcome.value;
      } else {
        try {
          outcome = _executeTool(plan, entry);
          value = outcome.value;
        } catch (caught) {
          error = caught;
        }
      }
      Object? pendingSecondary;
      try {
        _emitStream(plan, runId, sessionId, 'tasks', step, {
          'status': 'end',
          'name': entry.call.name,
          'result': value,
          if (error != null) 'error': _streamErrorText(error),
        });
      } catch (reportingError) {
        if (firstError != null) {
          attachSecondary(firstError, reportingError);
          break;
        }
        if (error != null) {
          pendingSecondary = reportingError;
        } else {
          rethrow;
        }
      }
      final observer = plan.onToolResult;
      if (!entry.skip && observer != null) {
        try {
          observer(entry.call, value, error);
        } catch (observerError) {
          if (firstError != null) {
            attachSecondary(firstError, observerError);
          } else if (error != null) {
            pendingSecondary ??= observerError;
          }
        }
      }
      if (error != null) {
        if (firstError == null) {
          firstError = error is CandidateError
              ? error
              : Boundary.classify(error, 'tool.invoke');
          if (pendingSecondary != null) {
            attachSecondary(firstError, pendingSecondary);
          }
        } else if (pendingSecondary != null) {
          attachSecondary(firstError, pendingSecondary);
        }
        continue;
      }
      if (firstError != null) {
        if (pendingSecondary != null) {
          attachSecondary(firstError, pendingSecondary);
        }
        continue;
      }
      messages.add(Message.tool(outcome!.encoded, entry.call.id));
      effective.add(entry.call);
      try {
        _emitStream(plan, runId, sessionId, 'updates', step, {
          'messages': baseMessageCount + 1 + messages.length,
          'tool': entry.call.name,
        });
      } catch (reportingError) {
        if (firstError != null) {
          attachSecondary(firstError, reportingError);
          break;
        }
        rethrow;
      }
    }
    if (firstError != null) throw firstError;
    return (messages, effective);
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      for (final entry in prepared) {
        entry.lifecycle?.end(failure);
      }
    }
  }

  _PreparedTool _prepareTool(
    _Plan plan,
    ToolCall sourceCall,
    String runId,
    String sessionId,
    int step,
  ) {
    final span = LifecycleSpan('toolAction', 'tool.invoke');
    try {
      final entry = span.run(
          () => _prepareToolBody(plan, sourceCall, runId, sessionId, step));
      entry.lifecycle = span;
      return entry;
    } catch (error) {
      span.end(error);
      rethrow;
    }
  }

  _PreparedTool _prepareToolBody(
    _Plan plan,
    ToolCall sourceCall,
    String runId,
    String sessionId,
    int step,
  ) {
    _checkDeadline();
    final call = _copyCall(sourceCall);
    final originalName = call.name;
    final originalArguments = _copyArguments(call.arguments);
    if (!_toolAllowed(plan, originalName)) {
      throw const CandidateError(
          'AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
    }
    _authorize(
      plan,
      Action(
        kind: 'tool.invoke',
        sessionId: sessionId,
        toolName: originalName,
        arguments: _copyArguments(originalArguments),
      ),
    );
    var active = call;
    for (final middleware in plan.middleware) {
      final before = middleware.beforeTool;
      if (before != null) {
        active = Boundary.call(
            'middleware.invoke', () => before(_copyCall(active)));
      }
    }
    if (!_toolAllowed(plan, active.name)) {
      throw const CandidateError(
          'AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
    }
    final (resolved, skip, value) =
        _applyInterrupt(plan, active, runId, sessionId);
    if (skip) {
      return _PreparedTool(resolved, skip: true, value: value);
    }
    if (!_toolAllowed(plan, resolved.name)) {
      throw const CandidateError(
          'AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
    }
    final resolvedArguments = _copyArguments(resolved.arguments);
    if (resolved.name != originalName ||
        !Json.equals(resolvedArguments, originalArguments)) {
      _authorize(
        plan,
        Action(
          kind: 'tool.invoke',
          sessionId: sessionId,
          toolName: resolved.name,
          arguments: _copyArguments(resolvedArguments),
        ),
      );
    }
    _checkDeadline();
    final registry = plan.registry;
    if (registry == null) {
      throw const CandidateError('TOOL_NOT_FOUND', 'tool', 'tool.resolve');
    }
    final tool = Boundary.call('tool.resolve', () => registry.get(resolved.name));
    _checkDeadline();
    _emit(plan, 'tool.call', sessionId, runId, {
      'name': resolved.name,
      'arguments': _copyArguments(resolvedArguments),
    });
    _emitStream(plan, runId, sessionId, 'tasks', step, {
      'status': 'start',
      'name': resolved.name,
      'arguments': _copyArguments(resolvedArguments),
    });
    return _PreparedTool(resolved, tool: tool);
  }

  _ToolOutcome _executeTool(_Plan plan, _PreparedTool entry) {
    final span = entry.lifecycle;
    try {
      final outcome = span == null
          ? _executeToolBody(plan, entry)
          : span.run(() => _executeToolBody(plan, entry));
      span?.end();
      return outcome;
    } catch (error) {
      span?.end(error);
      rethrow;
    }
  }

  _ToolOutcome _executeToolBody(_Plan plan, _PreparedTool entry) {
    _checkDeadline();
    if (entry.skip) {
      final encoded = Boundary.call('tool.result', () => Json.stringify(entry.value));
      _checkDeadline();
      return _ToolOutcome(entry.value, encoded);
    }
    final value = lifecycleScope('toolAttempt', 'tool.invoke', () => Boundary.call(
      'tool.invoke',
      () {
        final result = entry.tool!.invoke(entry.call.arguments);
        _checkDeadline();
        return result;
      },
    ));
    _checkDeadline();
    final encoded = Boundary.call('tool.result', () => Json.stringify(value));
    return _ToolOutcome(value, encoded);
  }

  (ToolCall, bool, dynamic) _applyInterrupt(
    _Plan plan,
    ToolCall call,
    String runId,
    String sessionId,
  ) {
    if (!plan.interruptOn.contains(call.name)) {
      return (call, false, null);
    }
    if (plan.onInterruptDecision == null && plan.onInterrupt == null) {
      throw const CandidateError(
          'AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide');
    }
    _emit(plan, 'tool.interrupt', sessionId, runId, {
      'name': call.name,
      'arguments': call.arguments,
    });
    final snapshot = _copyCall(call);
    final interruptCall = _copyCall(call);
    final interrupt = Interrupt(
      runId: runId,
      sessionId: sessionId,
      call: interruptCall,
    );
    final handler = plan.onInterruptDecision;
    if (handler != null) {
      final decision = Boundary.call('hook.invoke', () => handler(interrupt));
      _ensureApprovalCallUnchanged(call, snapshot, interrupt, snapshot);
      switch (decision.action) {
        case interruptApprove:
          return (call, false, null);
        case interruptEdit:
          final arguments = decision.arguments;
          if (arguments == null) {
            throw const CandidateError('AGENT_INTERRUPT_DECISION_INVALID',
                'governance', 'approval.decide');
          }
          return (
            ToolCall(
              id: snapshot.id,
              name: snapshot.name,
              arguments: _copyArguments(Map<String, dynamic>.from(arguments)),
            ),
            false,
            null,
          );
        case interruptReject:
          throw const CandidateError(
              'AGENT_APPROVAL_DENIED', 'governance', 'approval.decide');
        case interruptRespond:
          return (call, true, decision.response);
        default:
          throw const CandidateError('AGENT_INTERRUPT_DECISION_INVALID',
              'governance', 'approval.decide');
      }
    }
    final approved = Boundary.call(
      'hook.invoke',
      () => plan.onInterrupt!(interrupt),
    );
    _ensureApprovalCallUnchanged(call, snapshot, interrupt, snapshot);
    if (!approved) {
      throw const CandidateError(
          'AGENT_APPROVAL_DENIED', 'governance', 'approval.decide');
    }
    return (call, false, null);
  }

  void _ensureApprovalCallUnchanged(
    ToolCall call,
    ToolCall snapshot,
    Interrupt interrupt,
    ToolCall interruptSnapshot,
  ) {
    final same = call.id == snapshot.id &&
        call.name == snapshot.name &&
        Json.equals(_copyArguments(call.arguments), snapshot.arguments) &&
        interrupt.call.id == interruptSnapshot.id &&
        interrupt.call.name == interruptSnapshot.name &&
        Json.equals(
            _copyArguments(interrupt.call.arguments), interruptSnapshot.arguments);
    if (!same) {
      throw const CandidateError(
          'AGENT_APPROVAL_DENIED', 'governance', 'approval.decide');
    }
  }

  void _authorize(_Plan plan, Action action) {
    final policy = plan.policy;
    if (policy == null) return;
    lifecycleScope('policy', 'policy.authorize', () {
    final decision = Boundary.call('policy.authorize', () => policy(action));
    if (!decision.allowed) {
      throw const CandidateError(
          'AGENT_POLICY_DENIED', 'governance', 'policy.authorize');
    }
    });
  }

  bool _toolAllowed(_Plan plan, String name) => plan.allowed.contains(name);

  List<ToolSpec> _advertisedTools(_Plan plan) {
    final specs = plan.registry?.specs() ?? const <ToolSpec>[];
    return specs.where((spec) => plan.allowed.contains(spec.name)).toList();
  }

  void _emit(
    _Plan plan,
    String type,
    String sessionId,
    String runId, [
    dynamic data,
  ]) {
    final sink = plan.events;
    if (sink == null) return;
    Boundary.call(
      'sink.emit',
      () => sink.emit(Event(
        type: type,
        sessionId: sessionId,
        runId: runId,
        data: data,
      )),
    );
  }

  void _emitStream(
    _Plan plan,
    String runId,
    String sessionId,
    String kind,
    int step,
    dynamic data,
  ) {
    final handler = plan.onStream;
    if (handler == null) return;
    handler(StreamPart(
      runId: runId,
      sessionId: sessionId,
      kind: kind,
      step: step,
      data: data,
      at: DateTime.now().toUtc().toIso8601String(),
    ));
  }

  String _streamErrorText(Object error) {
    if (error is CandidateError) {
      final cause = error.cause;
      if (cause != null) return cause.toString();
      return error.code;
    }
    return error.toString();
  }
}

ToolCall _copyCall(ToolCall call) => ToolCall(
      id: call.id,
      name: call.name,
      arguments: _copyArguments(call.arguments),
    );

Map<String, dynamic> _copyArguments(Map<String, dynamic> arguments) =>
    Json.parse(Json.stringify(arguments)) as Map<String, dynamic>;

class _PreparedTool {
  final ToolCall call;
  final Tool? tool;
  final bool skip;
  final dynamic value;
  LifecycleSpan? lifecycle;

  _PreparedTool(this.call, {this.tool, this.skip = false, this.value});
}

class _ToolOutcome {
  final dynamic value;
  final String encoded;

  const _ToolOutcome(this.value, this.encoded);
}

class _Plan {
  final Model model;
  final _CandidateRegistry? registry;
  final List<String> allowed;
  final Decision Function(Action action)? policy;
  final EventSink? events;
  final String systemPrompt;
  final ContextBudget? context;
  final int maxSteps;
  final int maxTokens;
  final String? toolChoice;
  final List<String> interruptOn;
  final InterruptHandler? onInterruptDecision;
  final InterruptApproval? onInterrupt;
  final List<CandidateMiddleware> middleware;
  final List<CandidateModelMiddleware> modelMiddleware;
  final bool Function()? cancellation;
  final void Function(ToolCall call, dynamic value, Object? error)? onToolResult;
  final int maxParallelTools;
  final void Function(String)? onDelta;
  final StreamHandler? onStream;
  final Duration? deadline;
  final OutcomeLedger? outcomeLedger;

  const _Plan({
    required this.model,
    required this.registry,
    required this.allowed,
    required this.policy,
    required this.events,
    required this.systemPrompt,
    required this.context,
    required this.maxSteps,
    required this.maxTokens,
    required this.toolChoice,
    required this.interruptOn,
    required this.onInterruptDecision,
    required this.onInterrupt,
    required this.middleware,
    required this.modelMiddleware,
    required this.cancellation,
    required this.onToolResult,
    required this.maxParallelTools,
    required this.onDelta,
    required this.onStream,
    required this.deadline,
    required this.outcomeLedger,
  });
}

class _CandidateRegistry {
  final Map<String, Tool> _tools = {};
  final List<ToolSpec> _specs;

  _CandidateRegistry(Registry source)
      : _specs = List<ToolSpec>.unmodifiable(source.specs()) {
    for (final spec in _specs) {
      _tools[spec.name] = source.get(spec.name);
    }
  }

  Tool get(String name) {
    final tool = _tools[name];
    if (tool == null) {
      throw CandidateError('TOOL_NOT_FOUND', 'tool', 'tool.resolve');
    }
    return tool;
  }

  List<ToolSpec> specs() => _specs;
}
