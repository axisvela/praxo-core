import '../../lib/praxo_core.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError('governance: $message');
}

String targetOf(Action action) =>
    action.arguments?['target']?.toString() ?? '';

Decision permissiveRecord(Action action) {
  if (action.kind == 'model.generate') return const Decision(allowed: true);
  if (action.kind == 'tool.invoke' && action.toolName == 'record') {
    return const Decision(allowed: true);
  }
  return const Decision(reason: 'child may only record');
}

Decision parentBlocked(Action action) {
  if (action.kind == 'model.generate') return const Decision(allowed: true);
  if (action.kind != 'tool.invoke' || action.toolName != 'record') {
    return const Decision(reason: 'parent tool is not allowed');
  }
  if (targetOf(action) == 'blocked') return const Decision(reason: 'blocked target');
  return const Decision(allowed: true);
}

Decision parentDeniesTools(Action action) {
  if (action.kind == 'model.generate') return const Decision(allowed: true);
  return const Decision(reason: 'parent denies tools');
}

Action recordAction(String target) => Action(
      kind: 'tool.invoke',
      sessionId: 'governance-child',
      toolName: 'record',
      arguments: {'target': target},
    );

Contract04Delegation makeManager({
  int children = 4,
  int models = 4,
  int tools = 4,
  Iterable<Decision Function(Action)> policies = const [],
}) =>
    Contract04Delegation(
      maxDepth: 1,
      limits: {'childRuns': children, 'modelCalls': models, 'toolCalls': tools},
      tools: const ['record', 'write'],
      delegable: const ['record'],
      ceiling: const ['record', 'write'],
      policies: policies,
    );

void main() {
  final scopeManager = makeManager(children: 2, models: 2, tools: 2);
  check(
      scopeManager.admit(
                  parent: scopeManager.root,
                  tools: const ['write'],
                  identity: 'escape')
              .outcome ==
          'scope-denied',
      'child scope narrowing');
  final scopeChild = scopeManager.admit(
      parent: scopeManager.root,
      tools: const ['record'],
      identity: 'child');
  check(scopeChild.outcome == 'admitted' && scopeChild.parent != null,
      'child admission');
  check(scopeManager.effects == 0, 'scope denial has zero effects');

  final composed = makeManager(policies: [parentDeniesTools]);
  final composedChild = composed.admit(
      parent: composed.root,
      tools: const ['record'],
      identity: 'child',
      policy: permissiveRecord);
  check(composedChild.outcome == 'admitted' && composedChild.parent != null,
      'composed child admission');
  check(
      composed.call(composedChild.parent, 'toolCalls',
              tool: 'record', action: recordAction('sibling')) ==
          'policy-denied',
      'parent/child policy composition');
  check(composed.effects == 0, 'policy composition has zero effects');

  final budget = makeManager(children: 2, models: 2, tools: 1);
  final first = budget.admit(
      parent: budget.root, tools: const ['record'], identity: 'first');
  final second = budget.admit(
      parent: budget.root, tools: const ['record'], identity: 'second');
  check(first.outcome == 'admitted' && second.outcome == 'admitted',
      'sibling admissions');
  check(
      budget.call(first.parent, 'toolCalls',
              tool: 'record', action: recordAction('sibling')) ==
          'dispatched',
      'first sibling dispatch');
  check(
      budget.call(second.parent, 'toolCalls',
              tool: 'record', action: recordAction('sibling')) ==
          'budget-denied',
      'shared sibling budget');
  check(budget.effects == 1 && budget.consumed['toolCalls'] == 1,
      'sibling budget preserves single effect');

  final limited = makeManager(children: 1, models: 2, tools: 2);
  check(
      limited.admit(
                  parent: limited.root,
                  tools: const ['record'],
                  identity: 'first')
              .outcome ==
          'admitted',
      'first child');
  check(
      limited.admit(
                  parent: limited.root,
                  tools: const ['record'],
                  identity: 'second')
              .outcome ==
          'budget-denied',
      'child count limit');

  final depth = makeManager(children: 4, models: 2, tools: 2);
  final depthChild = depth.admit(
      parent: depth.root, tools: const ['record'], identity: 'child');
  check(depthChild.outcome == 'admitted' && depthChild.parent != null,
      'depth child');
  check(
      depth.admit(
                  parent: depthChild.parent,
                  tools: const ['record'],
                  identity: 'grandchild')
              .outcome ==
          'depth-denied',
      'depth limit');

  final cancel = makeManager(children: 2, models: 2, tools: 2);
  final cancelChild = cancel.admit(
      parent: cancel.root, tools: const ['record'], identity: 'child');
  check(cancelChild.outcome == 'admitted' && cancelChild.parent != null,
      'cancel child');
  check(cancel.cancel(cancelChild.parent) == 'cancelled', 'cancellation');
  check(
      cancel.call(cancelChild.parent, 'toolCalls',
              tool: 'record', action: recordAction('cancel')) ==
          'cancelled',
      'cancellation blocks later calls');
  check(cancel.effects == 0, 'cancellation has zero effects');

  final edited = makeManager(policies: [parentBlocked]);
  final editChild = edited.admit(
      parent: edited.root,
      tools: const ['record'],
      identity: 'edit',
      policy: permissiveRecord);
  check(editChild.outcome == 'admitted' && editChild.parent != null,
      'edit child');
  check(
      edited.call(editChild.parent, 'toolCalls',
              tool: 'record', action: recordAction('blocked')) ==
          'policy-denied',
      'final-argument reauthorization');
  check(edited.effects == 0,
      'final-argument reauthorization has zero effects');

  print('Dart advanced delegation governance: 6/6 passed');
}
