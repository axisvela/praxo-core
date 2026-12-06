import '../agent.dart';
import '../hitl.dart';
import '../json.dart';
import '../models.dart';
import '../runtime.dart';
import 'errors.dart';
import 'options.dart';

class CandidateRunner {
  static int _runSequence = 0;

  final CandidateOptions options;

  CandidateRunner(this.options);

  RunResult run(Session session, String prompt) {
    final plan = Boundary.call('run.validate', () => _snapshot());
    return _execute(plan, session, prompt);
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
    final registry =
        source.tools == null ? null : _CandidateRegistry(source.tools!);
    final allowed = explicit != null
        ? List<String>.unmodifiable(explicit)
        : List<String>.unmodifiable(registry == null
            ? const <String>[]
            : registry.specs().map((spec) => spec.name));
    final onDelta = source.onDelta;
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
      onDelta: onDelta == null
          ? null
          : (delta) => Boundary.call('stream.deliver', () => onDelta(delta)),
    );
  }

  RunResult _execute(_Plan plan, Session session, String prompt) {
    final maxSteps = plan.maxSteps > 0 ? plan.maxSteps : 8;
    final runId =
        'run-${DateTime.now().millisecondsSinceEpoch}-${++_runSequence}';
    final messages = <Message>[...session.messages];
    if (plan.systemPrompt.isNotEmpty) {
      messages.insert(0, Message.text(roleSystem, plan.systemPrompt));
    }
    messages.add(Message.text(roleUser, prompt));
    var usage = const Usage();
    var suppressFailureEvent = false;
    try {
      _emit(plan, 'run.started', session.id, runId);
      for (var step = 1; step <= maxSteps; step++) {
        _authorize(plan, Action(kind: 'model.generate', sessionId: session.id));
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
        final Response response;
        final onDelta = plan.onDelta;
        if (onDelta != null) {
          response = Boundary.call('model.stream', () {
            final model = plan.model;
            if (model is! StreamingModel) {
              throw const CandidateError(
                  'MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream');
            }
            return model.generateStream(request, onDelta);
          });
        } else {
          response = Boundary.call(
            'model.generate',
            () => plan.model.generate(request),
          );
        }
        usage = usage.plus(response.usage);
        if (plan.maxTokens > 0 &&
            usage.inputTokens + usage.outputTokens > plan.maxTokens) {
          throw const CandidateError(
              'AGENT_MAX_TOKENS', 'resource', 'run.execute');
        }
        final message = response.message;
        messages.add(message);
        if (message.toolCalls.isEmpty) {
          final result = RunResult(
            runId: runId,
            output: message.content ?? '',
            steps: step,
            usage: usage,
          );
          suppressFailureEvent = true;
          _emit(plan, 'run.completed', session.id, runId);
          return result;
        }
        for (final call in message.toolCalls) {
          messages.add(_invokeTool(plan, call, runId, session.id));
        }
      }
      throw const CandidateError('AGENT_MAX_STEPS', 'resource', 'run.execute');
    } catch (error) {
      final classified = Boundary.classify(error, 'run.execute');
      if (!suppressFailureEvent) {
        try {
          _emit(plan, 'run.failed', session.id, runId, classified.projection);
        } catch (_) {
          // Failure reporting must not replace the primary failure.
        }
      }
      if (identical(classified, error)) rethrow;
      throw classified;
    }
  }

  Message _invokeTool(
    _Plan plan,
    ToolCall call,
    String runId,
    String sessionId,
  ) {
    final originalName = call.name;
    final originalArguments =
        Json.parse(Json.stringify(call.arguments)) as Map<String, dynamic>;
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
        arguments: originalArguments,
      ),
    );
    final registry = plan.registry;
    if (registry == null) {
      throw const CandidateError('TOOL_NOT_FOUND', 'tool', 'tool.resolve');
    }
    final (active, skip, result) =
        _applyInterrupt(plan, call, runId, sessionId);
    if (skip) {
      return Message.tool(Json.stringify(result), active.id);
    }
    if (!_toolAllowed(plan, active.name)) {
      throw const CandidateError(
          'AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
    }
    final resolvedArguments =
        Json.parse(Json.stringify(active.arguments)) as Map<String, dynamic>;
    if (active.name != originalName ||
        !Json.equals(resolvedArguments, originalArguments)) {
      _authorize(
        plan,
        Action(
          kind: 'tool.invoke',
          sessionId: sessionId,
          toolName: active.name,
          arguments: Json.parse(Json.stringify(resolvedArguments))
              as Map<String, dynamic>,
        ),
      );
    }
    final tool = Boundary.call('tool.resolve', () => registry.get(active.name));
    _emit(plan, 'tool.call', sessionId, runId, {
      'name': active.name,
      'arguments':
          Json.parse(Json.stringify(resolvedArguments)) as Map<String, dynamic>,
    });
    final value = Boundary.call(
      'tool.invoke',
      () => tool.invoke(resolvedArguments),
    );
    final encoded = Boundary.call('tool.result', () => Json.stringify(value));
    return Message.tool(encoded, active.id);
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
    final interrupt = Interrupt(
      runId: runId,
      sessionId: sessionId,
      call: call,
    );
    final handler = plan.onInterruptDecision;
    if (handler != null) {
      final decision = Boundary.call('hook.invoke', () => handler(interrupt));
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
              id: call.id,
              name: call.name,
              arguments: Map<String, dynamic>.from(arguments),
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
    if (!approved) {
      throw const CandidateError(
          'AGENT_APPROVAL_DENIED', 'governance', 'approval.decide');
    }
    return (call, false, null);
  }

  void _authorize(_Plan plan, Action action) {
    final policy = plan.policy;
    if (policy == null) return;
    final decision = Boundary.call('policy.authorize', () => policy(action));
    if (!decision.allowed) {
      throw const CandidateError(
          'AGENT_POLICY_DENIED', 'governance', 'policy.authorize');
    }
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
  final void Function(String)? onDelta;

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
    required this.onDelta,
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
