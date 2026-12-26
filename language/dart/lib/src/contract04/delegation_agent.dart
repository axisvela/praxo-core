part of 'delegation.dart';

Map<String, dynamic> _copyArguments(Map<String, dynamic> value) =>
    Json.parse(Json.stringify(value)) as Map<String, dynamic>;

Never _reject(String outcome, String unit) {
  final code = switch (outcome) {
    'scope-denied' =>
      unit == 'childRuns' ? 'AGENT_INVALID_OPTIONS' : 'AGENT_TOOL_NOT_ALLOWED',
    'policy-denied' => 'AGENT_POLICY_DENIED',
    'policy-error' => 'POLICY_ERROR',
    'cancelled' => 'AGENT_CANCELLED',
    'budget-denied' => switch (unit) {
        'modelCalls' => 'AGENT_MODEL_CALL_LIMIT',
        'toolCalls' => 'AGENT_TOOL_CALL_LIMIT',
        _ => 'AGENT_INVALID_OPTIONS',
      },
    _ => 'AGENT_INVALID_OPTIONS',
  };
  throw PraxoError(code, 'governed delegation $outcome');
}

extension Contract04AgentExecution on Contract04Delegation {
  RunResult runAgent(
    Contract04Parent parent,
    Model model,
    Session session,
    String prompt, {
    InterruptHandler? onInterruptDecision,
    List<String> interruptOn = const [],
  }) {
    if (!_nodes.contains(parent)) _reject('parent-denied', 'childRuns');
    final tools = Registry();
    for (final name in parent.tools) {
      tools
          .register(_BudgetTool(this, parent, _registry.get(name), session.id));
    }
    final agent = Agent(AgentOptions(
      _BudgetModel(this, parent, model),
      tools: tools,
      allowedTools: parent.tools.toList(),
      disableTools: parent.tools.isEmpty,
      policy: (action) {
        final unit = action.kind == 'tool.invoke' ? 'toolCalls' : 'modelCalls';
        final result = _authorize(parent, unit, action.toolName, action);
        if (result != 'allowed') _reject(result, unit);
        return const Decision(allowed: true);
      },
      interruptOn: List.unmodifiable(interruptOn),
      onInterruptDecision: onInterruptDecision,
    ));
    return agent.run(session, prompt);
  }
}

class _BudgetModel implements Model {
  final Contract04Delegation manager;
  final Contract04Parent parent;
  final Model inner;
  _BudgetModel(this.manager, this.parent, this.inner);
  @override
  Response generate(Request request) {
    final result = manager.call(parent, 'modelCalls');
    if (result != 'dispatched') _reject(result, 'modelCalls');
    return inner.generate(request);
  }
}

class _BudgetTool implements Tool, SpecProvider {
  final Contract04Delegation manager;
  final Contract04Parent parent;
  final Tool inner;
  final String sessionId;
  final String _name;
  _BudgetTool(this.manager, this.parent, this.inner, this.sessionId)
      : _name = inner.name;
  @override
  String get name => _name;
  @override
  String get description => inner.description;
  @override
  ToolSpec get spec => inner is SpecProvider
      ? (inner as SpecProvider).spec
      : ToolSpec(name: name, description: description);
  @override
  dynamic invoke(Map<String, dynamic> arguments) {
    final snapshot = _copyArguments(arguments);
    final result = manager.call(parent, 'toolCalls',
        tool: name,
        action: Action(
            kind: 'tool.invoke',
            toolName: name,
            sessionId: sessionId,
            arguments: snapshot));
    if (result != 'dispatched') _reject(result, 'toolCalls');
    return inner.invoke(snapshot);
  }
}
