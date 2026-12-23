import 'errors.dart';
import 'execution.dart';
import 'hitl.dart';
import 'json.dart';
import 'models.dart';
import 'runtime.dart';

/// A model adapter that generates responses for requests.
abstract class Model {
  /// Handles generate().
  Response generate(Request request);
}

/// The StreamingModel API.
abstract class StreamingModel implements Model {
  /// Handles generateStream().
  Response generateStream(Request request, void Function(String) onDelta);
}

/// A callable tool exposed to the agent.
abstract class Tool {
  /// Returns the name value.
  String get name;
  /// Returns the description value.
  String get description;
  /// Handles invoke().
  dynamic invoke(Map<String, dynamic> arguments);
}

/// Exposes a registry-visible tool specification.
abstract class SpecProvider {
  /// Returns the tool specification.
  ToolSpec get spec;
}

/// The FuncTool API.
class FuncTool implements Tool {
  @override
  final String name;
  @override
  final String description;
  /// Handles Function().
  final dynamic Function(Map<String, dynamic>) function;

  /// Creates a FuncTool instance.
  FuncTool(this.name, this.description, this.function);

  @override
  dynamic invoke(Map<String, dynamic> arguments) => function(arguments);
}

/// The Registry API.
class Registry {
  final Map<String, Tool> _tools = {};

  /// Handles register().
  void register(Tool tool) {
    _tools[tool.name] = tool;
  }

  /// Handles get().
  Tool get(String name) {
    final tool = _tools[name];
    if (tool == null) {
      throw PraxoError('TOOL_NOT_FOUND', 'tool not found: $name');
    }
    return tool;
  }

  /// Handles specs().
  List<ToolSpec> specs() {
    final specs = _tools.values
        .map((tool) => tool is SpecProvider
            ? (tool as SpecProvider).spec
            : ToolSpec(name: tool.name, description: tool.description))
        .toList();
    specs.sort((a, b) => a.name.compareTo(b.name));
    return specs;
  }
}

/// The StaticModel API.
class StaticModel implements Model {
  /// The content value.
  final String content;

  /// Creates a StaticModel instance.
  StaticModel(this.content);

  @override
  Response generate(Request request) =>
      Response(message: Message.assistant(content));
}

/// Options controlling the agent loop.
class AgentOptions {
  /// The model value.
  final Model model;
  /// The tools value.
  Registry? tools;
  /// The events value.
  EventSink? events;
  /// Handles Function().
  Decision Function(Action action)? policy;
  /// The systemPrompt value.
  String systemPrompt;
  /// The context value.
  ContextBudget? context;
  /// The maxSteps value.
  int maxSteps;
  /// The maxTokens value.
  int maxTokens;
  /// The toolChoice value.
  String? toolChoice;
  /// The allowedTools value.
  List<String> allowedTools;
  /// Whether all tools are hidden for this assembly.
  bool disableTools;
  /// The interruptOn value.
  List<String> interruptOn;
  /// The onInterruptDecision value.
  InterruptHandler? onInterruptDecision;
  /// The onInterrupt value.
  InterruptApproval? onInterrupt;
  /// The requirePolicy value.
  bool requirePolicy;
  /// The requireToolScope value.
  bool requireToolScope;
  /// Handles Function().
  void Function(String)? onDelta;
  /// Handles typed run-stream projections.
  StreamHandler? onStream;
  /// Optional execution deadline bounding this run.
  Duration? deadline;
  /// Optional terminal outcome ledger for this run.
  OutcomeLedger? outcomeLedger;

  /// Creates a AgentOptions instance.
  AgentOptions(
    this.model, {
    this.tools,
    this.events,
    this.policy,
    this.systemPrompt = '',
    this.context,
    this.maxSteps = 8,
    this.maxTokens = 0,
    this.toolChoice,
    this.allowedTools = const [],
    this.disableTools = false,
    this.interruptOn = const [],
    this.onInterruptDecision,
    this.onInterrupt,
    this.requirePolicy = false,
    this.requireToolScope = false,
    this.onDelta,
    this.onStream,
    this.deadline,
    this.outcomeLedger,
  });
}

/// The Agent API.
class Agent {
  static int _runSequence = 0;

  /// The options value.
  final AgentOptions options;

  /// Creates a Agent instance.
  Agent(this.options) {
    if (options.requirePolicy && options.policy == null) {
      throw const PraxoError(
          'AGENT_INVALID_OPTIONS', 'agent: require policy: policy is required');
    }
    if (options.requireToolScope && options.allowedTools.isEmpty) {
      throw const PraxoError('AGENT_INVALID_OPTIONS',
          'agent: require tool scope: allowedTools must not be empty');
    }
  }

  /// Handles run().
  RunResult run(Session session, String prompt) {
    final deadline = options.deadline;
    if (deadline != null && deadline <= Duration.zero) {
      throw const DeadlineExceededError();
    }
    if (deadline == null) return _runInContext(session, prompt);
    return withDeadlineContext(deadline, () => _runInContext(session, prompt));
  }

  RunResult _runInContext(Session session, String prompt) {
    final maxSteps = options.maxSteps > 0 ? options.maxSteps : 8;
    final runId =
        'run-${DateTime.now().millisecondsSinceEpoch}-${++_runSequence}';
    final ledger = options.outcomeLedger;
    final messages = <Message>[...session.messages];
    if (options.systemPrompt.isNotEmpty) {
      messages.insert(0, Message.text(roleSystem, options.systemPrompt));
    }
    messages.add(Message.text(roleUser, prompt));
    var usage = const Usage();
    try {
      _checkDeadline();
      _emitStream(runId, session.id, 'values', 0,
          {'prompt': prompt, 'messages': messages.length});
      _emit('run.started', session.id, runId);
      for (var step = 1; step <= maxSteps; step++) {
        _checkDeadline();
        _authorize(Action(kind: 'model.generate', sessionId: session.id));
        _checkDeadline();
        if (options.context != null) {
          final (compacted, ok) = options.context!.compact(messages);
          if (!ok) {
            throw const PraxoError('AGENT_CONTEXT_BUDGET', 'context budget');
          }
          messages
            ..clear()
            ..addAll(compacted);
        }
        _checkDeadline();
        final request = Request(
          messages: messages,
          tools: _advertisedTools(),
          toolChoice: options.toolChoice,
        );
        final Response response;
        if (options.onDelta != null) {
          final model = options.model;
          if (model is! StreamingModel) {
            throw const PraxoError(
                'AGENT_STREAM', 'agent: model does not support streaming');
          }
          final onDelta = options.onDelta!;
          response = model.generateStream(request, (delta) {
            _checkDeadline();
            onDelta(delta);
          });
        } else {
          response = options.model.generate(request);
        }
        _checkDeadline();
        final message = response.message;
        _emitStream(runId, session.id, 'messages', step, message);
        usage = usage.plus(response.usage);
        if (options.maxTokens > 0 &&
            usage.inputTokens + usage.outputTokens > options.maxTokens) {
          throw const PraxoError('AGENT_MAX_TOKENS', 'token budget');
        }
        messages.add(message);
        if (message.toolCalls.isEmpty) {
          _checkDeadline();
          final result = RunResult(
            runId: runId,
            output: message.content ?? '',
            steps: step,
            usage: usage,
          );
          _emitStream(runId, session.id, 'checkpoint', result.steps, result);
          _emit('run.completed', session.id, runId);
          try {
            _recordOutcome(ledger, runId, session.id, 'succeeded', 'OK');
          } catch (_) {
            // Ledger failures never replace a completed result.
          }
          return result;
        }
        for (final call in message.toolCalls) {
          _checkDeadline();
          final (toolMessage, toolName) =
              _invokeTool(call, runId, session.id, step);
          _checkDeadline();
          messages.add(toolMessage);
          _emitStream(runId, session.id, 'updates', step, {
            'messages': messages.length,
            'tool': toolName,
          });
        }
      }
      throw const PraxoError('AGENT_MAX_STEPS', 'maximum steps');
    } catch (error) {
      var finalError = error;
      if (deadlineExpired() && !_isDeadlineLike(finalError)) {
        final deadlineError = const DeadlineExceededError();
        attachSecondary(deadlineError, finalError);
        for (final secondary in secondaryErrors(finalError)) {
          attachSecondary(deadlineError, secondary);
        }
        finalError = deadlineError;
      }
      try {
        _emit('run.failed', session.id, runId, {
          'error': finalError.toString(),
        });
      } catch (reportingError) {
        attachSecondary(finalError, reportingError);
      }
      try {
        final state = finalError is PraxoError &&
                finalError.code == 'AGENT_CANCELLED'
            ? 'cancelled'
            : 'failed';
        final reason = finalError is PraxoError && finalError.code.isNotEmpty
            ? finalError.code
            : 'EXECUTION_INTERNAL';
        _recordOutcome(ledger, runId, session.id, state, reason);
      } catch (ledgerError) {
        attachSecondary(finalError, ledgerError);
      }
      if (identical(finalError, error)) {
        rethrow;
      }
      throw finalError;
    }
  }

  void _checkDeadline() {
    if (deadlineExpired()) {
      throw const DeadlineExceededError();
    }
  }

  bool _isDeadlineLike(Object error) =>
      error is PraxoError && error.code == 'AGENT_DEADLINE_EXCEEDED';

  void _recordOutcome(
    OutcomeLedger? ledger,
    String runId,
    String sessionId,
    String state,
    String reason,
  ) {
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

  (Message, String) _invokeTool(
      ToolCall call, String runId, String sessionId, int step) {
    _checkDeadline();
    final originalName = call.name;
    final originalArguments =
        Json.parse(Json.stringify(call.arguments)) as Map<String, dynamic>;
    if (!_toolAllowed(originalName)) {
      throw const PraxoError('AGENT_TOOL_NOT_ALLOWED', 'tool not allowed');
    }
    _authorize(Action(
      kind: 'tool.invoke',
      sessionId: sessionId,
      toolName: originalName,
      arguments: originalArguments,
    ));
    _checkDeadline();
    final registry = options.tools;
    if (registry == null) {
      throw const PraxoError('TOOL_NOT_FOUND', 'tool is not registered');
    }
    final (active, skip, result) = _applyInterrupt(call, runId, sessionId);
    if (skip) {
      return (Message.tool(Json.stringify(result), active.id), active.name);
    }
    if (!_toolAllowed(active.name)) {
      throw const PraxoError('AGENT_TOOL_NOT_ALLOWED', 'tool not allowed');
    }
    final resolvedArguments =
        Json.parse(Json.stringify(active.arguments)) as Map<String, dynamic>;
    if (active.name != originalName ||
        !Json.equals(resolvedArguments, originalArguments)) {
      _authorize(Action(
        kind: 'tool.invoke',
        sessionId: sessionId,
        toolName: active.name,
        arguments:
            Json.parse(Json.stringify(resolvedArguments)) as Map<String, dynamic>,
      ));
    }
    _checkDeadline();
    final tool = registry.get(active.name);
    _emit('tool.call', sessionId, runId, {
      'name': active.name,
      'arguments':
          Json.parse(Json.stringify(resolvedArguments)) as Map<String, dynamic>,
    });
    _emitStream(runId, sessionId, 'tasks', step, {
      'status': 'start',
      'name': active.name,
      'arguments':
          Json.parse(Json.stringify(resolvedArguments)) as Map<String, dynamic>,
    });
    dynamic value;
    try {
      value = tool.invoke(resolvedArguments);
      _checkDeadline();
    } catch (error) {
      try {
        _emitStream(runId, sessionId, 'tasks', step, {
          'status': 'end',
          'name': active.name,
          'result': null,
          'error': error.toString(),
        });
      } catch (reportingError) {
        attachSecondary(error, reportingError);
      }
      rethrow;
    }
    _emitStream(runId, sessionId, 'tasks', step, {
      'status': 'end',
      'name': active.name,
      'result': value,
    });
    return (Message.tool(Json.stringify(value), active.id), active.name);
  }

  (ToolCall, bool, dynamic) _applyInterrupt(
    ToolCall call,
    String runId,
    String sessionId,
  ) {
    if (!options.interruptOn.contains(call.name)) {
      return (call, false, null);
    }
    if (options.onInterruptDecision == null && options.onInterrupt == null) {
      throw PraxoError('AGENT_INTERRUPT_UNHANDLED',
          'agent: approval handler not configured: ${call.name}');
    }
    _emit('tool.interrupt', sessionId, runId, {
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
    final handler = options.onInterruptDecision;
    if (handler != null) {
      final decision = handler(interrupt);
      _ensureApprovalCallUnchanged(call, snapshot, interrupt, snapshot);
      switch (decision.action) {
        case interruptApprove:
          return (call, false, null);
        case interruptEdit:
          final arguments = decision.arguments;
          if (arguments == null) {
            throw const PraxoError('AGENT_INTERRUPT_DECISION_INVALID',
                'agent: edit requires arguments');
          }
          return (
            ToolCall(
              id: snapshot.id,
              name: snapshot.name,
              arguments: _copyArguments(arguments),
            ),
            false,
            null,
          );
        case interruptReject:
          throw PraxoError(
            'AGENT_APPROVAL_DENIED',
            'agent: tool call denied by approval: ${snapshot.name}: '
                '${decision.reason}',
          );
        case interruptRespond:
          return (call, true, decision.response);
        default:
          throw PraxoError(
            'AGENT_INTERRUPT_DECISION_INVALID',
            'agent: invalid interrupt decision: ${decision.action}',
          );
      }
    }
    final approved = options.onInterrupt!(interrupt);
    _ensureApprovalCallUnchanged(call, snapshot, interrupt, snapshot);
    if (!approved) {
      throw PraxoError(
        'AGENT_APPROVAL_DENIED',
        'agent: tool call denied by approval: ${snapshot.name}',
      );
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
      throw PraxoError(
        'AGENT_APPROVAL_DENIED',
        'agent: tool call denied by approval: ${snapshot.name}: '
            'arguments changed after approval',
      );
    }
  }

  ToolCall _copyCall(ToolCall call) => ToolCall(
        id: call.id,
        name: call.name,
        arguments: _copyArguments(call.arguments),
      );

  Map<String, dynamic> _copyArguments(Map<String, dynamic> arguments) =>
      Json.parse(Json.stringify(arguments)) as Map<String, dynamic>;

  bool _toolAllowed(String name) =>
      !options.disableTools &&
      (options.allowedTools.isEmpty || options.allowedTools.contains(name));

  List<ToolSpec> _advertisedTools() {
    if (options.disableTools) return const <ToolSpec>[];
    final specs = options.tools?.specs() ?? const <ToolSpec>[];
    if (options.allowedTools.isEmpty) {
      return specs;
    }
    return specs
        .where((tool) => options.allowedTools.contains(tool.name))
        .toList();
  }

  void _authorize(Action action) {
    final policy = options.policy;
    if (policy == null) return;
    final decision = policy(action);
    if (!decision.allowed) {
      throw PraxoError(
        'AGENT_POLICY_DENIED',
        'agent: ${action.kind} denied: ${decision.reason}',
      );
    }
  }

  void _emit(String type, String sessionId, String runId, [dynamic data]) {
    options.events?.emit(Event(
      type: type,
      sessionId: sessionId,
      runId: runId,
      data: data,
    ));
  }

  void _emitStream(
      String runId, String sessionId, String kind, int step, dynamic data) {
    final handler = options.onStream;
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
}

/// Handles runAgent().
RunResult runAgent(AgentOptions options, Session session, String prompt) =>
    Agent(options).run(session, prompt);
