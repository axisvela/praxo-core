part of 'agent.dart';

extension _AgentGovernance on Agent {
  (ToolCall, bool, dynamic) _applyInterrupt(
      ToolCall call, String runId, String sessionId) {
    if (!options.interruptOn.contains(call.name)) return (call, false, null);
    if (options.onInterruptDecision == null && options.onInterrupt == null) {
      throw PraxoError('AGENT_INTERRUPT_UNHANDLED',
          'agent: approval handler not configured: ${call.name}');
    }
    final snapshot = _copyCall(call);
    _emit('tool.interrupt', sessionId, runId, {
      'name': snapshot.name,
      'arguments': _copyArguments(snapshot.arguments),
    });
    final interrupt = Interrupt(
        runId: runId, sessionId: sessionId, call: _copyCall(snapshot));
    final handler = options.onInterruptDecision;
    if (handler != null) {
      final decision = handler(interrupt);
      _ensureApprovalCallUnchanged(call, snapshot, interrupt);
      switch (decision.action) {
        case interruptApprove:
          return (_copyCall(snapshot), false, null);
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
                arguments: _copyArguments(arguments)),
            false,
            null
          );
        case interruptReject:
          throw PraxoError('AGENT_APPROVAL_DENIED',
              'agent: tool call denied by approval: ${snapshot.name}: ${decision.reason}');
        case interruptRespond:
          return (_copyCall(snapshot), true, decision.response);
        default:
          throw PraxoError('AGENT_INTERRUPT_DECISION_INVALID',
              'agent: invalid interrupt decision: ${decision.action}');
      }
    }
    final approved = options.onInterrupt!(interrupt);
    _ensureApprovalCallUnchanged(call, snapshot, interrupt);
    if (!approved) {
      throw PraxoError('AGENT_APPROVAL_DENIED',
          'agent: tool call denied by approval: ${snapshot.name}');
    }
    return (_copyCall(snapshot), false, null);
  }

  void _ensureApprovalCallUnchanged(
      ToolCall call, ToolCall snapshot, Interrupt interrupt) {
    if (call.id != snapshot.id ||
        call.name != snapshot.name ||
        !Json.equals(call.arguments, snapshot.arguments) ||
        interrupt.call.id != snapshot.id ||
        interrupt.call.name != snapshot.name ||
        !Json.equals(interrupt.call.arguments, snapshot.arguments)) {
      throw PraxoError('AGENT_APPROVAL_DENIED',
          'agent: tool call denied by approval: ${snapshot.name}: arguments changed after approval');
    }
  }

  ToolCall _copyCall(ToolCall call) => ToolCall(
      id: call.id, name: call.name, arguments: _copyArguments(call.arguments));

  Map<String, dynamic> _copyArguments(Map<String, dynamic> arguments) =>
      Json.parse(Json.stringify(arguments)) as Map<String, dynamic>;

  bool _toolAllowed(String name) =>
      !options.disableTools &&
      (options.allowedTools.isEmpty || options.allowedTools.contains(name));

  List<ToolSpec> _advertisedTools() {
    if (options.disableTools) return const [];
    final specs = options.tools?.specs() ?? const <ToolSpec>[];
    if (options.allowedTools.isEmpty) return specs;
    return specs
        .where((tool) => options.allowedTools.contains(tool.name))
        .toList();
  }

  void _authorize(Action action) {
    final policy = options.policy;
    if (policy == null) return;
    lifecycleScope('policy', 'policy.authorize', () {
      final Decision decision;
      try {
        decision = policy(Action(
            kind: action.kind,
            toolName: action.toolName,
            sessionId: action.sessionId,
            arguments: _copyArguments(action.arguments ?? {})));
      } on PraxoError {
        rethrow;
      } on Object {
        throw const PraxoError('POLICY_ERROR', 'policy backend unavailable');
      }
      if (!decision.allowed) {
        throw PraxoError('AGENT_POLICY_DENIED',
            'agent: ${action.kind} denied: ${decision.reason}');
      }
    });
  }
}
